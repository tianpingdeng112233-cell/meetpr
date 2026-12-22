import Foundation

struct AnalyticsConfiguration: Sendable {
  let baseURL: URL
  let transport: EventTransport
  let accessTokenProvider: @Sendable () async -> String?
  let mode: AnalyticsMode
  let privacyNoticeConfirmed: Bool
  let appVersion: String
  let build: String
  let crashDirectory: URL
  var permit = CollectionPermit()
}

struct FrictionFeedbackContext: Sendable {
  let eventID: UUID
  let anonID: UUID
  let sessionID: UUID
}

actor AnalyticsCore {
  private let queue: EventQueueStore
  private let session: AnalyticsSessionStore
  private let now: @Sendable () -> Date
  private let installCrashCapture: @Sendable (URL, CrashContext) -> PendingCrash?
  private let updateCrashCapture: @Sendable (CrashContext) -> Void
  private var origin: EventOrigin?
  private var permit = CollectionPermit()
  private var mode: AnalyticsMode = .live
  private var collectionEnabled = true
  private var config: Task<Bool, Never>?
  private var lastScreen = AnalyticsScreen.dashboard
  private var flusher: EventFlusher?
  private var feedbackContexts: [UUID: AnalyticsSessionStore.Metadata] = [:]

  init(
    queue: EventQueueStore = EventQueueStore(),
    session: AnalyticsSessionStore = AnalyticsSessionStore(),
    now: @escaping @Sendable () -> Date = { Date() },
    installCrashCapture: @escaping @Sendable (URL, CrashContext) -> PendingCrash? = {
      CrashCapture.install(directory: $0, context: $1)
    },
    updateCrashCapture: @escaping @Sendable (CrashContext) -> Void = {
      CrashCapture.updateContext($0)
    }
  ) {
    self.queue = queue
    self.session = session
    self.now = now
    self.installCrashCapture = installCrashCapture
    self.updateCrashCapture = updateCrashCapture
  }

  func configure(_ configuration: AnalyticsConfiguration) async {
    origin = EventOrigin(appVersion: configuration.appVersion, build: configuration.build)
    permit = configuration.permit
    mode = configuration.mode
    guard case .live = configuration.mode, configuration.privacyNoticeConfirmed, permit.active
    else {
      collectionEnabled = false
      flusher = nil
      return
    }
    collectionEnabled = true
    let flusher = EventFlusher(
      queue: queue,
      baseURL: configuration.baseURL,
      transport: configuration.transport,
      accessTokenProvider: configuration.accessTokenProvider,
      session: session,
      appVersion: configuration.appVersion,
      build: configuration.build,
      privacyGateOpen: configuration.privacyNoticeConfirmed,
      permit: permit
    )
    self.flusher = flusher
    await queue.bind(to: permit)
    await flusher.start()
    let metadata = await session.current()
    guard permit.active, !Task.isCancelled else { return }
    let crashContext = CrashContext(
      anonID: metadata.anonID, sessionID: metadata.sessionID, screen: lastScreen)
    let installed = permit.capture {
      installCrashCapture(configuration.crashDirectory, crashContext)
    }
    if case .some(.some(let pendingCrash)) = installed {
      _ = await enqueue(
        .clientError,
        sessionID: pendingCrash.context.sessionID,
        props: [
          "domain": .enumCase(ClientErrorDomain.unknown),
          "code": .int(Int(pendingCrash.signalNumber)),
          "screen": .enumCase(pendingCrash.context.screen),
        ])
    }
  }

  func track(_ name: AnalyticsEvent, props: [String: AnalyticsValue]) async {
    guard permit.active, collectionEnabled, case .live = mode else { return }
    let metadata = await enqueue(name, props: props)
    if name == .screenView, case .enumCase(let rawScreen) = props["screen"],
      let screen = AnalyticsScreen(rawValue: rawScreen), let metadata
    {
      lastScreen = screen
      let context = CrashContext(
        anonID: metadata.anonID, sessionID: metadata.sessionID, screen: screen)
      _ = permit.capture { updateCrashCapture(context) }
      await flusher?.updateScreen(screen)
    }
    if name == .appOpen { await startCollection() }
  }

  func prepareFrictionFeedback(
    flow: AnalyticsFlow,
    fromScreen: AnalyticsScreen,
    trigger: FrictionTrigger
  ) async -> FrictionFeedbackContext? {
    guard permit.active, collectionEnabled, case .live = mode else { return nil }
    let eventID = UUID()
    guard
      let metadata = await enqueue(
        .frictionFeedback,
        eventID: eventID,
        props: [
          "flow": .enumCase(flow),
          "from_screen": .enumCase(fromScreen),
          "trigger": .enumCase(trigger),
        ])
    else { return nil }
    feedbackContexts[eventID] = metadata
    return FrictionFeedbackContext(
      eventID: eventID, anonID: metadata.anonID, sessionID: metadata.sessionID)
  }

  func submitFrictionText(
    eventID: UUID,
    flow: AnalyticsFlow,
    fromScreen: AnalyticsScreen,
    trigger: FrictionTrigger,
    text: String
  ) async {
    guard permit.active, collectionEnabled, case .live = mode else { return }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    let safeText = trimmed.feedbackLimit
    guard let metadata = feedbackContexts.removeValue(forKey: eventID), permit.active else {
      return
    }
    await queue.enqueue(
      FrictionFeedbackPayload(
        eventID: eventID,
        anonID: metadata.anonID,
        sessionID: metadata.sessionID,
        flow: flow,
        fromScreen: fromScreen,
        trigger: trigger,
        text: safeText,
        timestamp: now(), appVersion: origin?.appVersion, build: origin?.build
      ))
    await flusher?.flush()
  }

  func startCollection() async {
    guard permit.active, let flusher else { return }
    if config == nil { config = Task { await flusher.fetchConfig() } }
    collectionEnabled = await config?.value ?? false
    if collectionEnabled { await flusher.flush() }
  }

  func didEnterBackground() async {
    await session.didEnterBackground()
  }

  func willEnterForeground() async -> Bool {
    let before = await session.current().sessionID
    await session.willEnterForeground()
    let after = await session.current().sessionID
    let metadata = await session.current()
    _ = permit.capture {
      updateCrashCapture(
        CrashContext(
          anonID: metadata.anonID, sessionID: metadata.sessionID, screen: lastScreen))
    }
    await flusher?.flush()
    return before != after
  }

  private func enqueue(
    _ name: AnalyticsEvent,
    eventID: UUID = UUID(),
    sessionID: UUID? = nil,
    props: [String: AnalyticsValue]
  ) async -> AnalyticsSessionStore.Metadata? {
    guard name.propertyKeys.isSuperset(of: props.keys) else { return nil }
    guard permit.active, let propsData = try? JSONEncoder().encode(props), propsData.count <= 4_096
    else {
      return nil
    }
    let metadata = await session.next()
    guard permit.active else { return nil }
    let event = AnalyticsEnvelope(
      eventID: eventID,
      sessionID: sessionID ?? metadata.sessionID,
      seq: metadata.seq,
      name: name,
      props: props,
      schemaVersion: name == .studentAction ? 2 : 1,
      timestamp: now()
    )
    await queue.enqueue(event, origin: origin)

    return metadata
  }
}
