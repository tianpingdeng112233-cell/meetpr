import Analytics
import Foundation
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor
@Test(arguments: [false, true])
func restRingReleaseAfterOneSecondTapsOnce(running: Bool) throws {
  let clock = RingTestClock()
  let sample = EventSample()
  let session = RestRingSession(controller: RingActivitySpy(), now: { clock.date })
  session.capture = { sample.recorder }
  if running { session.start(seconds: 180, exercise: "Bench", triggeredBy: checkedSet()) }
  defer { session.end() }
  let overlay = RestTimerOverlay(
    session: session, available: true, hidden: false, hasOtherPresentation: false,
    seconds: 180, headerBottom: 0, dockTop: nil)
  let button = try overlay.inspect().find(viewWithAccessibilityIdentifier: "restRing.button")
  if running {
    #expect(try button.accessibilityLabel().string() == StudentStrings.localized(.restRingTimer))
  }
  let gesture = try button.highPriorityGesture(DragGesture.self)
  try gesture.callOnChanged(value: ringTouch(at: clock.date))
  clock.date.addTimeInterval(1)
  try gesture.callOnChanged(value: ringTouch(at: clock.date, x: 8))
  #expect(session.presentation == nil)
  try gesture.callOnEnded(value: ringTouch(at: clock.date, x: 8))
  #expect(session.presentation == (running ? .countdown : .settings))
  #expect(session.model.phase == (running ? .running : .idle))
  let stages = sample.props("timer").map { $0["stage"] }
  #expect(stages == (running ? [.enumCase("start"), .enumCase("open")] : [.enumCase("open")]))
}

@MainActor
@Test func restRingDragDoesNotOpenOrStartAnything() throws {
  let controller = RingActivitySpy()
  let session = RestRingSession(controller: controller)
  let overlay = RestTimerOverlay(
    session: session, available: true, hidden: false, hasOtherPresentation: false,
    seconds: 180, headerBottom: 0, dockTop: nil)
  let button = try overlay.inspect().find(viewWithAccessibilityIdentifier: "restRing.button")
  let gesture = try button.highPriorityGesture(DragGesture.self)
  let start = Date(timeIntervalSince1970: 1000)
  try gesture.callOnChanged(value: ringTouch(at: start))
  let drag = ringTouch(at: start.addingTimeInterval(1), x: 6, y: 6)
  try gesture.callOnChanged(value: drag)
  try gesture.callOnEnded(value: drag)
  #expect(session.presentation == nil)
  #expect(session.model.phase == .idle)
  #expect(controller.events.isEmpty)
}

private func ringTouch(at time: Date, x: CGFloat = 0, y: CGFloat = 0) -> DragGesture.Value {
  DragGesture.Value(
    time: time, location: CGPoint(x: x, y: y), startLocation: .zero, velocity: .zero)
}

@MainActor
@Test func restRingIdleTapOpensOnlySettings() throws {
  let controller = RingActivitySpy()
  let sample = EventSample()
  var alerts: [RestRingModel.Alert] = []
  let session = RestRingSession(
    controller: controller, feedback: { if $0 != .silent { alerts.append($0) } })
  session.capture = { sample.recorder }
  session.settings.mainSeconds = 225
  session.settings.didPresentFirstSettings()
  let overlay = RestTimerOverlay(
    session: session, available: true, hidden: false, hasOtherPresentation: false,
    seconds: 225, headerBottom: 0, dockTop: nil)
  let ring = try overlay.inspect().find(viewWithAccessibilityIdentifier: "restRing.button").button()
  #expect(try ring.accessibilityLabel().string() == StudentStrings.localized(.restRingSettings))
  #expect(try ring.accessibilityValue().string() == RestRingTime.text(225))
  try ring.tap()
  #expect(session.presentation == .settings)
  #expect(restRingCue(for: session.presentation) == nil)
  #expect(session.model.phase == .idle)
  #expect(session.model.endsAt == nil)
  #expect(controller.events.isEmpty)
  #expect(controller.alertChanges == 0)
  #expect(alerts.isEmpty)
  #expect(sample.props("timer").map { $0["stage"] } == [.enumCase("open")])
  session.dismiss()
  try expectOnlyIdleRing(session)
}

@MainActor
@Test func restRingActivityStartsUpdatesAndEndsThroughControllerSeam() {
  let clock = Date(timeIntervalSince1970: 1000)
  let controller = RingActivitySpy()
  let session = RestRingSession(controller: controller, now: { clock })
  session.start(seconds: 180, exercise: "Bench", triggeredBy: checkedSet())
  #expect(controller.events == [.start(clock.addingTimeInterval(180), 180)])
  session.adjust(by: 15)
  #expect(controller.events.last == .update(clock.addingTimeInterval(195), 180))
  session.end()
  #expect(controller.events.last == .end)
  session.start(seconds: 60, exercise: "Bench", triggeredBy: checkedSet())
  session.completeToday()
  #expect(controller.events.last == .end)
  #expect(session.model.phase == .idle)
}

@MainActor
@Test func backgroundExpiryKeepsNotificationUntilForegroundReturn() {
  let clock = RingTestClock()
  let controller = RingActivitySpy()
  let session = RestRingSession(controller: controller, now: { clock.date })
  session.start(seconds: 30, exercise: "Bench", triggeredBy: checkedSet())
  session.setForeground(false)
  clock.date = clock.date.addingTimeInterval(31)
  session.tick()
  #expect(session.model.phase == .done)
  #expect(controller.events.count == 1)
  session.setForeground(true)
  #expect(controller.events.last == .end)
}

@MainActor
@Test func restRingFirstSettingsWaitsForOtherPresentationToClose() throws {
  let session = RestRingSession(controller: RingActivitySpy())
  let sample = EventSample()
  session.capture = { sample.recorder }
  session.updatePresentationContext(isTrainable: true, hasOtherPresentation: true)
  #expect(session.presentation == nil)
  #expect(session.settings.needsFirstSettings)
  session.updatePresentationContext(isTrainable: true, hasOtherPresentation: false)
  #expect(session.presentation == .firstSettings)
  session.firstSettingsDidAppear()
  session.dismiss()
  #expect(!session.settings.needsFirstSettings)
  try expectOnlyIdleRing(session)
  session.updatePresentationContext(isTrainable: true, hasOtherPresentation: false)
  #expect(session.presentation == nil)
  #expect(sample.props("timer").map { $0["stage"] } == [.enumCase("guide")])
}

@MainActor
@Test(arguments: [false, true])
func restRingFirstCueLetsTheScrimSaveWithoutStartingTheTimer(reduceMotion: Bool) throws {
  let session = RestRingSession(controller: RingActivitySpy())
  var saved = RestRingSettings()
  session.configure(student: UUID(), settings: saved) { saved = $0 }
  session.updatePresentationContext(isTrainable: true, hasOtherPresentation: false)
  session.firstSettingsDidAppear()
  #expect(saved.didSaveFirstSettings)
  let cue = try #require(restRingCue(for: session.presentation))
  let scrim = try RestRingScrim(
    session: session, settings: true, cue: cue, reduceMotion: reduceMotion
  ).inspect()
  let label = try scrim.find(text: StudentStrings.localized(.restRingTapToReopen))
  #expect(!label.allowsHitTesting())
  #expect(scrim.findAll(RestRingPulse.self).count == (reduceMotion ? 0 : 1))
  #expect(scrim.findAll(ViewType.Button.self).count == 1)
  let overlay = RestTimerOverlay(
    session: session, available: true, hidden: false, hasOtherPresentation: false,
    seconds: 180, headerBottom: 0, dockTop: nil)
  let ring = try overlay.inspect().find(RestRingFloatingButton.self)
  #expect(!ring.allowsHitTesting())
  #expect(try ring.accessibilityHidden())
  let button = try scrim.find(viewWithAccessibilityIdentifier: "restRing.scrim").button()
  let hitShape = try button.labelView().contentShape(Rectangle.self)
  let hitArea = hitShape.shape.path(in: CGRect(x: 0, y: 0, width: 393, height: 852))
  #expect(hitArea.contains(CGPoint(x: cue.ring.midX, y: cue.ring.midY)))
  #expect(hitArea.contains(CGPoint(x: cue.label.midX, y: cue.label.midY)))
  session.settings.mainSeconds = 225
  try button.tap()
  #expect(saved.mainSeconds == 225)
  #expect(!saved.didUseRing)
  try expectOnlyIdleRing(session)
  #expect(restRingCue(for: session.presentation) == nil)
  session.tap()
  #expect(session.presentation == .settings)
  #expect(restRingCue(for: session.presentation) == nil)
}

@MainActor
@Test func restRingGearOpensSettingsWithoutPausingOrShowingACue() throws {
  let clock = RingTestClock()
  let controller = RingActivitySpy()
  let session = RestRingSession(controller: controller, now: { clock.date })
  let sample = EventSample()
  session.capture = { sample.recorder }
  session.start(seconds: 225, exercise: "Bench", triggeredBy: checkedSet())
  defer { session.end() }
  let deadline = clock.date.addingTimeInterval(225)
  session.tap()
  #expect(session.presentation == .countdown)
  let disk = RestRingCountdownDisk(
    remaining: 225, total: 225, exercise: "Bench", onSettings: session.openSettings,
    onAdjust: session.adjust, onEnd: session.end)
  let gear = try disk.inspect().find(ViewType.Button.self) {
    try $0.accessibilityLabel().string() == StudentStrings.localized(.restRingSettings)
  }
  try gear.tap()
  #expect(session.presentation == .settings)
  #expect(restRingCue(for: session.presentation) == nil)
  clock.date.addTimeInterval(12)
  session.tick()
  #expect(session.model.remaining(at: session.clock) == 213)
  session.dismiss()
  #expect(session.model.phase == .running)
  #expect(session.model.endsAt == deadline)
  #expect(controller.events == [.start(deadline, 225)])
  #expect(
    sample.props("timer").map { $0["stage"] } == [
      .enumCase("start"), .enumCase("open"), .enumCase("open"),
    ])
}

@MainActor
@Test func restRingTapAfterExpiryReturnsToIdle() {
  let clock = RingTestClock()
  let session = RestRingSession(controller: RingActivitySpy(), now: { clock.date })
  session.start(seconds: 30, exercise: "Bench", triggeredBy: checkedSet())
  clock.date.addTimeInterval(30)
  session.tick()
  #expect(session.model.phase == .done)
  session.tap()
  #expect(session.model.phase == .idle)
  #expect(session.presentation == nil)
}

@MainActor
private func checkedSet() -> TodayWorkoutSetRowDraft {
  var row = SetSyncQueueTests.draft()
  row.completed = true
  return row
}

private func restRingCue(for presentation: RestRingSession.Presentation?) -> RestRingFirstCue? {
  RestRingFirstCue(
    presentation: presentation, screen: CGRect(x: 0, y: 0, width: 393, height: 852),
    safeArea: EdgeInsets(), diameter: 340, ring: CGRect(x: 301, y: 618, width: 76, height: 76),
    labelSize: CGSize(width: 105, height: 18))
}

@MainActor
@Test func restRingDefersUnfinishedSetupWhenTrainingLosesPresentationPriority() {
  let session = RestRingSession(controller: RingActivitySpy())
  session.updatePresentationContext(isTrainable: true, hasOtherPresentation: false)
  #expect(session.presentation == .firstSettings)
  session.updatePresentationContext(isTrainable: true, hasOtherPresentation: true)
  #expect(session.presentation == nil)
  #expect(session.settings.needsFirstSettings)
  session.updatePresentationContext(isTrainable: false, hasOtherPresentation: false)
  #expect(session.presentation == nil)
  session.updatePresentationContext(isTrainable: true, hasOtherPresentation: false)
  #expect(session.presentation == .firstSettings)
}

@MainActor
@Test func restRingIntroductionDoesNotRepeatAfterLeavingWithoutUsingTheRing() throws {
  let suite = UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let store = UserDefaultsRestTimerSettingsStore(defaults: defaults)
  let student = UUID()
  func visit(_ id: UUID) -> RestRingSession {
    let session = RestRingSession(controller: RingActivitySpy())
    session.configure(student: id, settings: store.ringSettings(for: id)) {
      store.saveRingSettings($0, for: id)
    }
    session.updatePresentationContext(isTrainable: true, hasOtherPresentation: false)
    return session
  }
  let first = visit(student)
  #expect(first.presentation == .firstSettings)
  first.firstSettingsDidAppear()
  let interrupted = visit(student)
  try expectOnlyIdleRing(interrupted)
  let reopened = visit(student)
  try expectOnlyIdleRing(reopened)
  reopened.tap()
  #expect(reopened.presentation == .settings)
  #expect(visit(student).settings.didUseRing)
  #expect(visit(UUID()).presentation == .firstSettings)
}

@MainActor
@Test(arguments: [true, false])
func restRingLegacySetupNeverShowsAHint(pendingHint: Bool) throws {
  let saved = """
    {"mainSeconds":225,"accessorySeconds":105,"sound":true,"vibration":false,
     "didSaveFirstSettings":true,"didUseRing":false,"pendingHint":\(pendingHint)}
    """
  let settings = try JSONDecoder().decode(RestRingSettings.self, from: Data(saved.utf8))
  let session = RestRingSession(controller: RingActivitySpy())
  session.configure(student: UUID(), settings: settings) { _ in }
  session.updatePresentationContext(isTrainable: true, hasOtherPresentation: false)
  try expectOnlyIdleRing(session)
  #expect(session.settings.mainSeconds == 225 && session.settings.accessorySeconds == 105)
  #expect(session.settings.sound && !session.settings.vibration)
}

@MainActor
@Test func restRingUpgradeKeepsSavedSettingsAndSkipsFirstVisit() throws {
  let suite = UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let store = UserDefaultsRestTimerSettingsStore(defaults: defaults)
  let student = UUID()
  let key = "meetpr.student.rest_ring.v1.\(student.uuidString)"
  let saved = """
    {"mainSeconds":240,"accessorySeconds":90,"sound":false,"vibration":false,
     "didSaveFirstSettings":true,"didUseRing":true}
    """
  let data = Data(saved.utf8)
  defaults.set(data, forKey: key)
  let session = RestRingSession(controller: RingActivitySpy())
  session.configure(student: student, settings: store.ringSettings(for: student)) {
    store.saveRingSettings($0, for: student)
  }
  session.updatePresentationContext(isTrainable: true, hasOtherPresentation: false)
  try expectOnlyIdleRing(session)
  #expect(defaults.data(forKey: key) == data)
  session.tap()
  #expect(session.presentation == .settings)
  #expect(session.settings.mainSeconds == 240 && session.settings.accessorySeconds == 90)
  #expect(!session.settings.sound && !session.settings.vibration)
  session.dismiss()
  let original = try JSONDecoder().decode(RestRingSettings.self, from: data)
  #expect(store.ringSettings(for: student) == original)
}

@MainActor
private func expectOnlyIdleRing(_ session: RestRingSession) throws {
  #expect(session.presentation == nil)
  #expect(session.model.phase == .idle)
  let seconds = session.settings.mainSeconds
  let overlay = RestTimerOverlay(
    session: session, available: true, hidden: false, hasOtherPresentation: false,
    seconds: seconds, headerBottom: 0, dockTop: nil)
  let view = try overlay.inspect()
  #expect(view.findAll(ViewType.Button.self).count == 1)
  let texts = try view.findAll(ViewType.Text.self).map { try $0.string() }
  #expect(texts == [RestRingTime.text(seconds)])
}

@MainActor
private final class RingTestClock {
  var date = Date(timeIntervalSince1970: 1000)
}

@MainActor
private final class RingActivitySpy: RestTimerActivityControlling {
  enum Event: Equatable {
    case start(Date, Int)
    case update(Date, Int)
    case end
  }
  var events: [Event] = []
  var alertChanges = 0
  func setAlerts(sound: Bool, vibration: Bool) { alertChanges += 1 }
  func start(endsAt: Date, totalSeconds: Int) { events.append(.start(endsAt, totalSeconds)) }
  func update(endsAt: Date, totalSeconds: Int) { events.append(.update(endsAt, totalSeconds)) }
  func end() { events.append(.end) }
}

@MainActor
@Test func timerTracksActualStartAndManualAdjustmentsOnce() {
  let clock = RingTestClock()
  let session = RestRingSession(controller: RingActivitySpy(), now: { clock.date })
  let sample = EventSample()
  session.capture = { sample.recorder }
  session.start(seconds: 240, exercise: "Bench", triggeredBy: checkedSet())
  session.tap()
  session.adjust(by: 15)
  session.adjust(by: -15)
  session.completeToday()
  session.completeToday()
  let events = sample.props("timer")
  #expect(
    events.map { $0["stage"] } == [
      .enumCase("start"), .enumCase("open"), .enumCase("add"),
      .enumCase("subtract"), .enumCase("workout_end"),
    ])
  #expect(events.first?["start_sec"] == .int(240))
  #expect(events.first?["operation_id"] == events.last?["operation_id"])
}
