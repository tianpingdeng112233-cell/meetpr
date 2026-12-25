import Analytics
import Foundation
import Testing
import ViewInspector

@testable import StudentKit

@MainActor
@Test func restRingActivityStartsUpdatesAndEndsThroughControllerSeam() {
  let clock = Date(timeIntervalSince1970: 1000)
  let controller = RingActivitySpy()
  let session = RestRingSession(controller: controller, now: { clock })
  session.start(seconds: 180, exercise: "Bench")
  #expect(controller.events == [.start(clock.addingTimeInterval(180), 180)])
  session.adjust(by: 15)
  #expect(controller.events.last == .update(clock.addingTimeInterval(195), 180))
  session.end()
  #expect(controller.events.last == .end)
  session.start(seconds: 60, exercise: "Row")
  session.completeToday()
  #expect(controller.events.last == .end)
  #expect(session.model.phase == .idle)
}

@MainActor
@Test func backgroundExpiryKeepsNotificationUntilForegroundReturn() {
  let clock = RingTestClock()
  let controller = RingActivitySpy()
  let session = RestRingSession(controller: controller, now: { clock.date })
  session.start(seconds: 30, exercise: "Bench")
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
  reopened.openSettings()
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
private func expectOnlyIdleRing(_ session: RestRingSession) throws {
  #expect(session.presentation == nil)
  #expect(session.model.phase == .idle)
  let seconds = session.settings.mainSeconds
  let overlay = RestTimerOverlay(
    session: session, available: true, hidden: false, hasOtherPresentation: false,
    seconds: seconds, exercise: "Bench", headerBottom: 0, dockTop: nil)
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
  session.tap(seconds: 240, exercise: "Bench")
  session.tap(seconds: 240, exercise: "Bench")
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
