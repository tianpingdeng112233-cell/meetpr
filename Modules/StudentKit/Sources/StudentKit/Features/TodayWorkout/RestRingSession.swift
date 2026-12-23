import Analytics
import Foundation
import Observation

@MainActor @Observable
final class RestRingSession {
  enum Presentation: String, Identifiable {
    case firstSettings, settings, countdown
    var id: String { rawValue }
  }
  private(set) var model = RestRingModel()
  var settings = RestRingSettings()
  var presentation: Presentation?
  private var hintIsVisible = false
  var showsHint: Bool { settings.showsHint || hintIsVisible }
  private(set) var clock: Date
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

  func configure(
    student: UUID, settings: RestRingSettings, persist: @escaping (RestRingSettings) -> Void
  ) {
    guard configuredStudent != student else { return }
    if configuredStudent != nil { end() }
    presentation = nil
    hintIsVisible = false
    configuredStudent = student
    self.settings = settings
    self.persist = persist
    applyAlertSettings()
  }

  func updatePresentationContext(isTrainable: Bool, hasOtherPresentation: Bool) {
    guard isTrainable, !hasOtherPresentation else {
      hintIsVisible = false
      if presentation == .firstSettings { presentation = nil }
      return
    }
    if settings.needsFirstSettings && presentation == nil { presentation = .firstSettings }
  }

  func firstSettingsDidAppear() {
    guard presentation == .firstSettings, settings.needsFirstSettings else { return }
    track("guide")
    settings.didPresentFirstSettings()
    persist(settings)
  }

  func hintDidAppear() {
    guard settings.showsHint, presentation == nil else { return }
    hintIsVisible = true
    settings.didPresentHint()
    persist(settings)
  }

  func hintDidDisappear() {
    hintIsVisible = false
  }

  private func useRing() {
    hintIsVisible = false
    settings.useRing()
    persist(settings)
  }

  func tap(seconds: Int, exercise: String) {
    useRing()
    tick()
    switch model.phase {
    case .idle: start(seconds: seconds, exercise: exercise)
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
    if presentation == .firstSettings || presentation == .settings {
      persist(settings)
      applyAlertSettings()
    }
    presentation = nil
  }

  func applyAlertSettings() {
    controller.setAlerts(sound: settings.sound, vibration: settings.vibration)
  }

  func start(seconds: Int, exercise: String, triggeredBy set: TodayWorkoutSetRowDraft? = nil) {
    if model.phase != .idle { end() }
    if set != nil { useRing() }
    ticker?.cancel()
    clock = now()
    model.start(seconds: seconds, exercise: exercise, at: clock, triggeringSetID: set?.id)
    if let recorder = capture() {
      let (day, current) = context()
      let row = set ?? current
      var data = row?.eventContext(day: day) ?? [:]
      data["operation_id"] = .id(UUID())
      data["plan_day_id"] = day.map(AnalyticsValue.id)
      data["offset_min"] = .int(TimeZone.current.secondsFromGMT() / 60)
      if let row {
        data["kind"] = .enumCase(row.isAccessory ? "accessory" : "main")
        data["preset_sec"] = .int(
          row.isAccessory ? settings.accessorySeconds : settings.mainSeconds)
      }
      activeTimer = (recorder, data)
      track("start", extra: ["start_sec": .int(model.totalSeconds)])
    }
    applyAlertSettings()
    if let endsAt = model.endsAt {
      controller.start(endsAt: endsAt, totalSeconds: model.totalSeconds)
    }
    // A short coach preset can already be inside the final ten seconds at check time.
    tick(allowFeedback: set == nil)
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
        by: delta, at: clock, foreground: foreground,
        vibration: settings.vibration, sound: settings.sound))
    let change = model.remaining(at: clock) - before
    if change != 0 {
      track(change > 0 ? "add" : "subtract", extra: ["delta_sec": .int(abs(change))])
    }
    if model.phase == .running, let endsAt = model.endsAt {
      controller.update(endsAt: endsAt, totalSeconds: model.totalSeconds)
    } else {
      track("elapsed")
      activeTimer = nil
      controller.end()
      if presentation == .countdown { presentation = nil }
    }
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
    controller.end()
    if presentation == .countdown { presentation = nil }
  }

  func completeToday() {
    end(reason: "workout_end")
    presentation = nil
  }

  func setForeground(_ active: Bool) {
    foreground = active
    // Consume any background expiry before enabling foreground effects.
    tick(allowFeedback: false)
    controller.setForeground(active)
    if active && pendingBackgroundCompletion {
      pendingBackgroundCompletion = false
      controller.end()
    }
  }

  func tick(allowFeedback: Bool = true) {
    clock = now()
    let before = model.phase
    let alert = model.tick(
      at: clock, foreground: foreground && allowFeedback,
      vibration: settings.vibration, sound: settings.sound)
    feedback(alert)
    if before == .running, model.phase != .running {
      if activeTimer != nil { track("elapsed") }
      activeTimer = nil
      if foreground { controller.end() } else { pendingBackgroundCompletion = true }
      if presentation == .countdown { presentation = nil }
    }
  }
}
