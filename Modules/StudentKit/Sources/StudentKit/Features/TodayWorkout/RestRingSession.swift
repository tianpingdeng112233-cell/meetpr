import Analytics
import Foundation
import Observation

/// Both rings keep their own clock. Only the owner drives the shared activity and alerts.
@MainActor final class RestReminderOwnership {
  weak var current: RestRingSession?
  weak var coached: RestRingSession?
}

@MainActor @Observable
final class RestRingSession {
  enum Presentation: String, Identifiable {
    case firstSettings, settings, countdown
    var id: String { rawValue }
  }
  private(set) var model = RestRingModel()
  var settings = RestRingSettings()
  var presentation: Presentation?
  private(set) var clock: Date
  @ObservationIgnored var reminders = RestReminderOwnership()
  @ObservationIgnored private var readSettings: (() -> RestRingSettings)?
  @ObservationIgnored private var savedSettings: RestRingSettings?
  private var ownsReminders: Bool { reminders.current === self }
  private var foreground = true
  private var pendingBackgroundCompletion = false
  private var configuredStudent: UUID?
  private var persist: (RestRingSettings) -> Void = { _ in }
  private let controller: any RestTimerActivityControlling
  private let now: () -> Date
  private let feedback: (RestRingModel.Alert) -> Void
  private var ticker: Task<Void, Never>?
  @ObservationIgnored var capture: () -> StudentRecorder? = { Analytics.shared.student }
  @ObservationIgnored var context: () -> (UUID?, TodayWorkoutSetRowDraft?) = { (nil, nil) }
  private var activeTimer: (StudentRecorder, StudentProperties)?

  private func track(_ stage: String, extra: StudentProperties = [:]) {
    guard let recorder = activeTimer?.0 ?? capture() else { return }
    let (day, row) = context()
    var props = activeTimer?.1 ?? row?.eventContext(day: day) ?? [:]
    props["stage"] = .enumCase(stage)
    recorder.record(.timer, props.merging(extra) { _, updated in updated })
  }

  init(
    controller: any RestTimerActivityControlling,
    now: @escaping () -> Date = Date.init,
    feedback: @escaping (RestRingModel.Alert) -> Void = { _ in }
  ) {
    self.controller = controller
    self.now = now
    self.clock = now()
    self.feedback = feedback
  }

  func configure(student: UUID, preferences: any StudentRestTimerSettingsStoring) {
    guard configuredStudent != student || !editingSettings else { return }
    let read = { preferences.ringSettings(for: student) }
    let current = read()
    configure(student: student, settings: current, reload: true) { value in
      preferences.saveRingSettings(value, for: student)
    }
    readSettings = read
    savedSettings = current
  }

  private var editingSettings: Bool {
    presentation == .firstSettings || presentation == .settings
  }

  func refreshSettings() {
    guard !editingSettings else { return }
    guard let current = readSettings?(), current != savedSettings else { return }
    savedSettings = current
    settings = current
  }

  private func saveSettings() {
    savedSettings = settings
    persist(settings)
  }

  func configure(
    student: UUID, settings: RestRingSettings, reload: Bool = false,
    persist: @escaping (RestRingSettings) -> Void
  ) {
    guard configuredStudent != student else {
      if reload && !editingSettings {
        self.settings = settings
        self.persist = persist
        applyAlertSettings()
      }
      return
    }
    if configuredStudent != nil { end() }
    presentation = nil
    configuredStudent = student
    self.settings = settings
    self.persist = persist
    applyAlertSettings()
  }

  func updatePresentationContext(isTrainable: Bool, hasOtherPresentation: Bool) {
    guard isTrainable, !hasOtherPresentation else {
      if presentation == .firstSettings { dismiss() }
      return
    }
    refreshSettings()
    if settings.needsFirstSettings && presentation == nil { presentation = .firstSettings }
  }

  func firstSettingsDidAppear(launch: UpdateLaunch = .shared) {
    refreshSettings()
    guard presentation == .firstSettings, settings.needsFirstSettings else { return }
    // Only the automatic guide defers binding. Plans and update notes keep their priority.
    launch.defersPhoneBinding = true
    track("guide")
    settings.didPresentFirstSettings()
    saveSettings()
  }

  private func useRing() {
    refreshSettings()
    settings.useRing()
    saveSettings()
  }

  func tap() {
    if model.phase == .running { tick() }
    switch model.phase {
    case .idle: openSettings()
    case .running:
      track("open")
      presentation = .countdown
    case .done: end()
    }
  }

  func openSettings() {
    track("open")
    useRing()
    presentation = .settings
  }

  func dismiss() {
    if editingSettings {
      saveSettings()
      applyAlertSettings()
    }
    presentation = nil
  }

  func applyAlertSettings() {
    guard ownsReminders else { return }
    controller.setAlerts(sound: settings.sound, vibration: settings.vibration)
  }

  func start(
    seconds: @autoclosure () -> Int, exercise: String, triggeredBy set: TodayWorkoutSetRowDraft
  ) {
    if model.phase != .idle { end() }
    useRing()
    ticker?.cancel()
    clock = now()
    model.start(seconds: seconds(), exercise: exercise, at: clock, triggeringSetID: set.id)
    if let recorder = capture() {
      let (day, _) = context()
      var data = set.eventContext(day: day)
      data["operation_id"] = .id(UUID())
      data["kind"] = .enumCase(set.isAccessory ? "accessory" : "main")
      data["preset_sec"] = .int(
        set.isAccessory ? settings.accessorySeconds : settings.mainSeconds)
      activeTimer = (recorder, data)
      track("start", extra: ["start_sec": .int(model.totalSeconds)])
    }
    beginCountdown()
  }

  func restoreCountdown(end: Date, seconds: Int, exercise: String, setID: UUID) {
    refreshSettings()
    ticker?.cancel()
    clock = now()
    model.start(
      seconds: seconds, exercise: exercise,
      at: end.addingTimeInterval(-Double(seconds)), triggeringSetID: setID)
    beginCountdown()
  }

  func reclaimReminders() {
    refreshSettings()
    guard model.phase == .running, let end = model.endsAt, end > now() else { return }
    reminders.current = self
    pendingBackgroundCompletion = false
    applyAlertSettings()
    controller.setForeground(foreground)
    controller.start(endsAt: end, totalSeconds: model.totalSeconds)
  }

  private func beginCountdown() {
    reclaimReminders()
    // A short coach preset can already be inside the final ten seconds at check time.
    tick(allowFeedback: false)
    ticker = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        guard let self, self.model.phase != .idle else { return }
        self.tick()
      }
    }
  }

  func adjust(by delta: Int) {
    guard model.phase == .running else { return }
    clock = now()
    let before = model.remaining(at: clock)
    feedback(
      model.adjust(
        by: delta, at: clock, foreground: foreground && ownsReminders,
        vibration: settings.vibration, sound: settings.sound))
    let change = model.remaining(at: clock) - before
    if change != 0 {
      track(change > 0 ? "add" : "subtract", extra: ["delta_sec": .int(abs(change))])
    }
    if model.phase == .running, let endsAt = model.endsAt {
      if ownsReminders { controller.update(endsAt: endsAt, totalSeconds: model.totalSeconds) }
    } else {
      track("elapsed")
      activeTimer = nil
      releaseReminders()
      if presentation == .countdown { presentation = nil }
    }
  }

  private func releaseReminders() {
    guard ownsReminders else { return }
    reminders.current = nil
    controller.end()
  }

  func end() { end(reason: "stop") }

  func end(ifTriggeredBy setID: UUID) {
    if model.triggeringSetID == setID { end() }
  }

  private func end(reason: String) {
    if model.phase == .running, activeTimer != nil {
      track(model.remaining(at: now()) == 0 ? "elapsed" : reason)
    }
    activeTimer = nil
    ticker?.cancel()
    pendingBackgroundCompletion = false
    model.end()
    releaseReminders()
    if presentation == .countdown { presentation = nil }
  }

  func completeToday() {
    end(reason: "workout_end")
    dismiss()
  }

  func setForeground(_ active: Bool) {
    foreground = active
    // Consume any background expiry before enabling foreground effects.
    tick(allowFeedback: false)
    if ownsReminders { controller.setForeground(active) }
    if active && pendingBackgroundCompletion {
      pendingBackgroundCompletion = false
      releaseReminders()
    }
  }

  func tick(allowFeedback: Bool = true) {
    clock = now()
    let before = model.phase
    let alert = model.tick(
      at: clock, foreground: foreground && ownsReminders && allowFeedback,
      vibration: settings.vibration, sound: settings.sound)
    feedback(alert)
    if before == .running, model.phase != .running {
      if activeTimer != nil { track("elapsed") }
      activeTimer = nil
      if foreground { releaseReminders() } else { pendingBackgroundCompletion = true }
      if presentation == .countdown { presentation = nil }
    }
  }
}
