import Foundation

public final class Analytics: Sendable {
  public static let shared = Analytics()

  private let makeCore: (@Sendable () -> AnalyticsCore)?
  private let directory: URL
  private let runtime = AnalyticsRuntimeState()

  init(
    directory: URL = URL.documentsDirectory.appending(path: "analytics"),
    makeCore: (@Sendable () -> AnalyticsCore)? = nil
  ) {
    self.directory = directory
    self.makeCore = makeCore
  }

  public func prepare(mode: AnalyticsMode) {
    runtime.setMode(mode)
    if case .disabled = mode { runtime.removeCore() }
  }

  public func configure(
    baseURL: URL,
    transport: @escaping EventTransport,
    accessTokenProvider: @escaping @Sendable () async -> String?,
    mode: AnalyticsMode = .live,
    privacyNoticeConfirmed: Bool = false,
    owner: UUID = UUID(), account: UUID? = nil,
    requiresAccount: Bool = false,
    stillConsented: @escaping @Sendable () -> Bool = { true },
    appVersion: String? = nil,
    build: String? = nil
  ) {
    runtime.setMode(mode)
    runtime.removeCore()
    guard case .live = mode, privacyNoticeConfirmed, stillConsented() else {
      return
    }

    // Constructing AnalyticsCore creates the installation/session stores. Keep
    // that lazy so a runtime-disabled Demo never creates anon_id or queue files.
    let permit = CollectionPermit(
      owner: owner, account: account, requiresAccount: requiresAccount, consent: stillConsented)
    let directory = self.directory.appending(path: "v2/\(owner.uuidString)")
    let core =
      makeCore?()
      ?? AnalyticsCore(
        queue: EventQueueStore(directory: directory),
        session: AnalyticsSessionStore(keyPrefix: "meetpr.analytics.\(owner.uuidString)"))
    let info = Bundle.main.infoDictionary
    let resolvedVersion =
      appVersion ?? info?["CFBundleShortVersionString"] as? String ?? "unknown"
    let resolvedBuild = build ?? info?["CFBundleVersion"] as? String ?? "unknown"
    let crashDirectory = directory.appending(path: "crash-\(resolvedVersion)-\(resolvedBuild)")
    let task = Task {
      await core.configure(
        AnalyticsConfiguration(
          baseURL: baseURL,
          transport: permit.guardedTransport(transport),
          accessTokenProvider: accessTokenProvider,
          mode: mode,
          privacyNoticeConfirmed: privacyNoticeConfirmed,
          appVersion: resolvedVersion,
          build: resolvedBuild,
          crashDirectory: crashDirectory, permit: permit))
    }
    runtime.setCore(core, configurationTask: task, permit: permit)
    Task {
      await task.value
      await core.startCollection()
    }
  }

  public func track(_ name: AnalyticsEvent, props: [String: AnalyticsValue] = [:]) {
    guard let configured = runtime.configuredCore else { return }
    Task {
      await configured.configurationTask.value
      await configured.core.track(name, props: props)
    }
  }

  public func screen(_ screen: AnalyticsScreen) {
    track(.screenView, props: ["screen": .enumCase(screen)])
  }

  public func flow(
    _ flow: AnalyticsFlow,
    _ step: AnalyticsFlowStep,
    props: [String: AnalyticsValue] = [:]
  ) {
    guard step == .cancel else { return }
    var resolved = props
    resolved["flow"] = .enumCase(flow)
    if resolved["from_screen"] != nil {
      track(.flowCancel, props: resolved)
    }
  }

  public func submitFrictionText(
    eventID: UUID,
    flow: AnalyticsFlow,
    fromScreen: AnalyticsScreen,
    trigger: FrictionTrigger,
    text: String
  ) {
    guard let configured = runtime.configuredCore else { return }
    Task {
      await configured.configurationTask.value
      await configured.core.submitFrictionText(
        eventID: eventID,
        flow: flow,
        fromScreen: fromScreen,
        trigger: trigger,
        text: text
      )
    }
  }

  public var student: StudentRecorder? {
    runtime.configuredCore.map(recorder)
  }

  public func deliveryRecorder(for studentID: UUID) -> (UUID, StudentRecorder)? {
    guard let configured = runtime.configuredCore, configured.permit.account == studentID else {
      return nil
    }
    return (configured.permit.owner, recorder(configured))
  }

  private func recorder(_ configured: AnalyticsRuntimeState.ConfiguredCore) -> StudentRecorder {
    return StudentRecorder { [weak self, weak core = configured.core] name, props in
      guard let core, let current = self?.runtime.configuredCore, current.core === core else {
        return
      }
      Task {
        await current.configurationTask.value
        await core.track(name, props: props)
      }
    }
  }

  public var canCollect: Bool { runtime.configuredCore != nil }

  public func stopCollection(discardPending: Bool = false) {
    runtime.removeCore()
    if discardPending {
      // Consent is device-wide. Include old login and anonymous queues and crash markers.
      try? FileManager.default.removeItem(at: directory)
    }
  }

  public func didEnterBackground() {
    guard let configured = runtime.configuredCore else { return }
    Task {
      await configured.configurationTask.value
      await configured.core.didEnterBackground()
    }
  }

  public func willEnterForeground() {
    guard let configured = runtime.configuredCore else { return }
    Task {
      await configured.configurationTask.value
      if await configured.core.willEnterForeground() {
        await FrictionFeedbackController.shared.beginSession()
      }
    }
  }

  func prepareFrictionFeedback(
    flow: AnalyticsFlow,
    fromScreen: AnalyticsScreen,
    trigger: FrictionTrigger
  ) async -> FrictionFeedbackContext? {
    guard let configured = runtime.configuredCore else { return nil }
    await configured.configurationTask.value
    return await configured.core.prepareFrictionFeedback(
      flow: flow, fromScreen: fromScreen, trigger: trigger)
  }
}

private final class AnalyticsRuntimeState: @unchecked Sendable {
  struct ConfiguredCore: Sendable {
    let core: AnalyticsCore
    let permit: CollectionPermit
    let configurationTask: Task<Void, Never>
  }

  private let lock = NSLock()
  private var mode: AnalyticsMode = .disabled
  private var permit: CollectionPermit?
  private var core: AnalyticsCore?
  private var task: Task<Void, Never>?

  var configuredCore: ConfiguredCore? {
    lock.withLock {
      guard case .live = mode, let permit, permit.active, let core, let task else { return nil }
      return ConfiguredCore(core: core, permit: permit, configurationTask: task)
    }
  }

  func setMode(_ mode: AnalyticsMode) {
    lock.withLock { self.mode = mode }
  }

  func setCore(
    _ core: AnalyticsCore, configurationTask: Task<Void, Never>, permit: CollectionPermit
  ) {
    lock.withLock {
      self.permit = permit
      self.core = core
      task = configurationTask
    }
  }

  func removeCore() {
    let previous = lock.withLock {
      let previous = permit
      permit = nil
      task?.cancel()
      task = nil
      core = nil
      return previous
    }
    previous?.revoke()
  }
}
