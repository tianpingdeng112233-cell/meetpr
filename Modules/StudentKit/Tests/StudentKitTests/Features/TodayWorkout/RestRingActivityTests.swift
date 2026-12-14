import Analytics
import Foundation
import Testing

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
@Test func restRingFirstSettingsWaitsForOtherPresentationToClose() {
  let session = RestRingSession(controller: RingActivitySpy())
  session.updatePresentationContext(isTrainable: true, hasOtherPresentation: true)
  #expect(session.presentation == nil)
  #expect(session.settings.needsFirstSettings)
  session.updatePresentationContext(isTrainable: true, hasOtherPresentation: false)
  #expect(session.presentation == .firstSettings)
  session.firstSettingsDidAppear()
  session.dismiss()
  #expect(!session.settings.needsFirstSettings)
  session.updatePresentationContext(isTrainable: true, hasOtherPresentation: false)
  #expect(session.presentation == nil)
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
  #expect(interrupted.presentation == nil)
  #expect(interrupted.showsHint)
  interrupted.hintDidAppear()
  #expect(interrupted.showsHint)
  let reopened = visit(student)
  #expect(reopened.presentation == nil)
  #expect(!reopened.showsHint)
  interrupted.hintDidDisappear()
  #expect(!interrupted.showsHint)
  reopened.openSettings()
  #expect(reopened.presentation == .settings)
  #expect(visit(UUID()).presentation == .firstSettings)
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
