import Foundation
import SwiftUI
import Testing

@testable import StudentKit

@Test(arguments: [
  ("zh-Hans", "点击可再次打开"), ("zh-Hant", "點擊可再次打開"), ("en", "Tap to reopen"),
])
func restRingTapCueCopy(language: String, expected: String) {
  let locale = Locale(identifier: language)
  #expect(StudentStrings.localizedInLanguage(.restRingTapToReopen, locale: locale) == expected)
}

@Test func restRingCueUsesGlobalFramesAndKeepsTheDiskCenteredWhenClear() throws {
  let screen = CGRect(x: 8, y: 24, width: 393, height: 852)
  let cue = try #require(
    RestRingFirstCue(
      presentation: .firstSettings, screen: screen,
      safeArea: EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0), diameter: 340,
      ring: CGRect(x: 309, y: 642, width: 76, height: 76),
      labelSize: CGSize(width: 105, height: 18)))
  #expect(cue.ring == CGRect(x: 301, y: 618, width: 76, height: 76))
  #expect(cue.label == CGRect(x: 176, y: 647, width: 105, height: 18))
  #expect(cue.offset == 0)
}

@Test(arguments: [CGSize(width: 375, height: 667), CGSize(width: 360, height: 640)])
func restRingCueMakesRoomOnShortScreens(size: CGSize) throws {
  let ring = CGRect(x: size.width - 92, y: size.height - 234, width: 76, height: 76)
  let cue = try #require(
    RestRingFirstCue(
      presentation: .firstSettings, screen: CGRect(origin: .zero, size: size),
      safeArea: EdgeInsets(top: 24, leading: 0, bottom: 24, trailing: 0), diameter: 340,
      ring: ring, labelSize: CGSize(width: 112, height: 19)))
  #expect(cue.offset < 0)
  let centerY = size.height / 2 + cue.offset
  #expect(centerY - 170 >= 24)
  #expect(hypot(ring.minX - size.width / 2, ring.minY - centerY) >= 182)
  #expect(centerY + 170 <= cue.label.minY)
  // A bounding-box collision would push the disk farther than necessary.
  #expect(centerY + 170 > ring.minY)
}

@Test func restRingCueFollowsALeftHandRingAboveTheDisk() throws {
  let ring = CGRect(x: 16, y: 130, width: 76, height: 76)
  let cue = try #require(
    RestRingFirstCue(
      presentation: .firstSettings, screen: CGRect(x: 0, y: 0, width: 375, height: 667),
      safeArea: EdgeInsets(), diameter: 340, ring: ring,
      labelSize: CGSize(width: 118, height: 20)))
  #expect(cue.label == CGRect(x: 112, y: 158, width: 118, height: 20))
  #expect(cue.offset > 0)
  #expect(333.5 + cue.offset - 170 >= cue.label.maxY)
}

@Test func restRingCueHidesWhenNeitherSideFitsInsideTheSafeArea() {
  let offset = RestRingFirstCue.diskOffset(
    screen: CGSize(width: 375, height: 667),
    safeArea: EdgeInsets(top: 20, leading: 0, bottom: 0, trailing: 0), diameter: 340,
    ring: CGRect(x: 16, y: 295, width: 76, height: 76),
    label: CGRect(x: 112, y: 324, width: 105, height: 19))
  #expect(offset == nil)
}

@Test func restRingCueAvoidsTheMeasuredLabelEvenWhenTheRingIsClear() throws {
  func cue(width: CGFloat, top: CGFloat = 0) -> RestRingFirstCue? {
    RestRingFirstCue(
      presentation: .firstSettings, screen: CGRect(x: 0, y: 0, width: 600, height: 800),
      safeArea: EdgeInsets(top: top, leading: 0, bottom: 0, trailing: 0), diameter: 340,
      ring: CGRect(x: 508, y: 502, width: 76, height: 76),
      labelSize: CGSize(width: width, height: 18))
  }
  #expect(cue(width: 50)?.offset == 0)
  let wide = try #require(cue(width: 105))
  #expect(wide.offset < 0)
  #expect(hypot(wide.label.minX - 300, wide.label.minY - (400 + wide.offset)) >= 170)
  #expect(cue(width: 105, top: 220) == nil)
}

@Test func restRingDragNeverBecomesATapAfterCrossingEightPoints() {
  let press = RestRingTouch.idle.moving(by: CGSize(width: 8, height: 0))
  #expect(press == .pressed)
  let drag = press.moving(by: CGSize(width: 6, height: 6))
  #expect(drag == .dragging)
  #expect(drag.moving(by: .zero) == .dragging)
}

@Test func restRingDurationUsesCoachThenExerciseCategory() {
  #expect(
    RestRingModel.duration(coachSeconds: 75, isAccessory: false, main: 180, accessory: 60) == 75)
  #expect(
    RestRingModel.duration(coachSeconds: nil, isAccessory: false, main: 210, accessory: 90) == 210)
  #expect(
    RestRingModel.duration(coachSeconds: nil, isAccessory: true, main: 210, accessory: 90) == 90)
  #expect(
    RestRingModel.duration(coachSeconds: 1200, isAccessory: true, main: 180, accessory: 60) == 900)
  #expect(
    RestRingModel.duration(coachSeconds: 45, isAccessory: true, main: 180, accessory: 60) == 45)
}

@MainActor
@Test func restRingRestartDuringDoneReplacesTheTriggerAndStartsSilently() {
  let now = Date(timeIntervalSince1970: 1000)
  var alerts: [RestRingModel.Alert] = []
  let session = RestRingSession(
    controller: NoOpRestTimerActivityController(), now: { now },
    feedback: { if $0 != .silent { alerts.append($0) } })
  var first = SetSyncQueueTests.draft()
  first.completed = true
  var next = SetSyncQueueTests.draft()
  next.completed = true
  session.settings.didPresentFirstSettings()
  session.start(seconds: 15, exercise: "Bench", triggeredBy: first)
  #expect(session.settings.didUseRing)
  #expect(session.presentation == nil)
  session.adjust(by: -15)
  #expect(session.model.phase == .done)
  alerts.removeAll()

  session.start(seconds: 10, exercise: "Row", triggeredBy: next)
  session.end(ifTriggeredBy: first.id)
  #expect(session.model.phase == .running)
  #expect(session.model.remaining(at: now) == 10)
  #expect(session.model.exercise == "Row")
  session.end(ifTriggeredBy: next.id)
  #expect(session.model.phase == .idle)
  #expect(alerts.isEmpty)
}

@Test func restRingRunsToDoneThenReturnsToIdleOnWallClock() {
  let now = Date(timeIntervalSince1970: 1000)
  var ring = RestRingModel()
  #expect(ring.phase == .idle)
  ring.start(seconds: 30, exercise: "Bench", at: now, triggeringSetID: UUID())
  #expect(ring.phase == .running)
  #expect(ring.remaining(at: now.addingTimeInterval(12)) == 18)
  ring.tick(at: now.addingTimeInterval(30))
  #expect(ring.phase == .done)
  ring.tick(at: now.addingTimeInterval(33))
  #expect(ring.phase == .idle)
}

@Test func restRingAdjustsWithinBoundsAndCanEndOrCompleteTodaySilently() {
  let now = Date(timeIntervalSince1970: 1000)
  var ring = RestRingModel()
  ring.start(seconds: 900, exercise: "Bench", at: now, triggeringSetID: UUID())
  ring.adjust(by: 15, at: now)
  #expect(ring.remaining(at: now) == 900)
  ring.adjust(by: -15, at: now)
  #expect(ring.remaining(at: now) == 885)
  ring.end()
  #expect(ring.phase == .idle)
  ring.start(seconds: 10, exercise: "Row", at: now, triggeringSetID: UUID())
  ring.adjust(by: -15, at: now)
  #expect(ring.remaining(at: now) == 0)
  #expect(ring.phase == .done)
  ring.end()
  ring.start(seconds: 60, exercise: "Row", at: now, triggeringSetID: UUID())
  ring.completeToday()
  #expect(ring.phase == .idle)
  #expect(ring.endsAt == nil)
}

@Test func restRingChoosesExpandedThenHighlightedThenLastExercise() {
  let first = UUID()
  let second = UUID()
  let third = UUID()
  #expect(
    RestRingModel.currentExercise(
      ids: [first, second, third], expanded: first, highlighted: second) == first)
  #expect(
    RestRingModel.currentExercise(ids: [first, second, third], expanded: nil, highlighted: second)
      == second)
  #expect(
    RestRingModel.currentExercise(ids: [first, second, third], expanded: nil, highlighted: nil)
      == third)
  #expect(RestRingModel.currentExercise(ids: [], expanded: first, highlighted: second) == nil)
}

@Test func restRingAlertsOnlyOncePerLastTenSecondsAndRespectsForegroundAndSwitches() {
  let start = Date(timeIntervalSince1970: 1000)
  var ring = RestRingModel()
  ring.start(seconds: 30, exercise: "Bench", at: start, triggeringSetID: UUID())
  var vibrationSeconds: [Int] = []
  var soundSeconds: [Int] = []
  for second in 0...33 {
    let alert = ring.tick(at: start.addingTimeInterval(Double(second)))
    if alert.vibrate { vibrationSeconds.append(second) }
    if alert.sound { soundSeconds.append(second) }
    #expect(ring.tick(at: start.addingTimeInterval(Double(second))) == .silent)
  }
  #expect(vibrationSeconds == [20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30])
  #expect(soundSeconds == [30])
  ring.start(seconds: 10, exercise: "Bench", at: start, triggeringSetID: UUID())
  #expect(ring.tick(at: start, foreground: false) == .silent)
  #expect(ring.tick(at: start.addingTimeInterval(1), vibration: false) == .silent)
  let end = ring.tick(at: start.addingTimeInterval(10), vibration: false, sound: true)
  #expect(!end.vibrate && end.sound)
  ring.start(seconds: 10, exercise: "Bench", at: start, triggeringSetID: UUID())
  let silentSound = ring.tick(at: start.addingTimeInterval(10), sound: false)
  #expect(silentSound.vibrate && !silentSound.sound)
  ring.start(seconds: 10, exercise: "Bench", at: start, triggeringSetID: UUID())
  ring.completeToday()
  #expect(ring.tick(at: start.addingTimeInterval(10)) == .silent)
}

@Test func restRingMigratesThreeLegacyStorageShapes() {
  let bands = Data(#"{"version":2,"lowSeconds":120,"midSeconds":210,"highSeconds":240}"#.utf8)
  let custom = RestRingSettings.migrate(bands: bands, fixed: nil, accessory: 90)
  #expect(custom.mainSeconds == 210 && custom.accessorySeconds == 90)
  let fixed = RestRingSettings.migrate(bands: nil, fixed: 195, accessory: 750)
  #expect(fixed.mainSeconds == 195 && fixed.accessorySeconds == 600)
  let automatic = RestRingSettings.migrate(bands: nil, fixed: nil, accessory: nil)
  #expect(automatic.mainSeconds == 180 && automatic.accessorySeconds == 60)
  #expect(automatic.vibration && automatic.sound)
  #expect(!automatic.didSaveFirstSettings && !automatic.didUseRing)
}

@Test func restRingFirstVisitPersistsSetupWithoutQueuingAHint() throws {
  var settings = RestRingSettings()
  #expect(settings.needsFirstSettings)
  settings.didPresentFirstSettings()
  #expect(!settings.needsFirstSettings)
  let data = try JSONEncoder().encode(settings)
  let fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
  #expect(fields["pendingHint"] == nil)
  #expect(fields["didUseRing"] as? Bool == false)
  let nextVisit = try JSONDecoder().decode(RestRingSettings.self, from: data)
  #expect(!nextVisit.needsFirstSettings)
  #expect(RestRingSettings().needsFirstSettings)
}

@Test func restRingPreviouslySavedSetupKeepsItsPreferencesAndSkipsSetup() throws {
  let saved = """
    {"mainSeconds":240,"accessorySeconds":90,"sound":false,"vibration":true,
     "didSaveFirstSettings":true,"didUseRing":false}
    """
  let settings = try JSONDecoder().decode(RestRingSettings.self, from: Data(saved.utf8))
  #expect(!settings.needsFirstSettings && !settings.didUseRing)
  #expect(settings.mainSeconds == 240 && settings.accessorySeconds == 90)
  #expect(!settings.sound && settings.vibration)
}
