import Testing

@testable import StudentKit

@Test func meetPreviewMatchesServerReferenceValues() {
  #expect(
    MeetScoring.gl(total: 512.5, bodyweight: 75.4, gender: "female", equipment: .raw) == 101.42)
  #expect(MeetScoring.gl(total: 700, bodyweight: 83, gender: "male", equipment: .raw) == 96.90)
  #expect(
    MeetScoring.gl(total: 900, bodyweight: 105, gender: "male", equipment: .equipped) == 91.99)
  #expect(
    MeetScoring.gl(total: 500, bodyweight: 63, gender: "female", equipment: .equipped) == 90.27)
  #expect(MeetScoring.gl(total: 500, bodyweight: 63, gender: "other", equipment: .raw) == nil)
}

@Test func meetPreviewUsesOnlySuccessfulAttemptsAndRequiresAllLiftsForTotal() {
  let attempts = [
    MeetAttempt(lift: .squat, attemptNo: 1, weightKg: "190", lights: "wrw"),
    MeetAttempt(lift: .squat, attemptNo: 2, weightKg: "200", lights: "rwr"),
    MeetAttempt(lift: .squat, attemptNo: 3, weightKg: nil, lights: "www"),
    MeetAttempt(lift: .bench, attemptNo: 1, weightKg: "100", good: true),
    MeetAttempt(lift: .deadlift, attemptNo: 1, weightKg: "220", good: false),
  ]
  let best = MeetScoring.best(attempts)
  #expect(best[.squat] == 190)
  #expect(best[.bench] == 100)
  #expect(best[.deadlift] == nil)
  #expect(MeetScoring.total(best) == nil)
  #expect(MeetScoring.total([.squat: 192.5, .bench: 100, .deadlift: 220]) == 512.5)
}

@Test func meetSingleLiftGLUsesBenchCoefficientsAndNeverScoresDeadlift() {
  func points(_ kilograms: Double?, _ weight: Double, _ sex: String, _ equipment: MeetEquipment)
    -> Double?
  {
    MeetScoring.gl(
      total: kilograms, bodyweight: weight, gender: sex, equipment: equipment, event: .bench)
  }
  #expect(points(150, 83, "male", .raw) == 75.34)
  #expect(points(105, 75.4, "female", .raw) == 80.87)
  #expect(points(250, 105, "male", .equipped) == 77.63)
  #expect(points(130, 63, "female", .equipped) == 78.45)
  #expect(points(nil, 83, "male", .raw) == nil)
  #expect(points(105, 75.4, "other", .raw) == nil)
  #expect(
    MeetScoring.gl(total: 150, bodyweight: 83, gender: "male", equipment: .raw, event: .deadlift)
      == nil)
}

@Test func meetSingleAttemptsPreserveOtherLiftsAndStopAfterThree() throws {
  var draft = MeetResultDraft(profileGender: "female", supportsEvents: true)
  draft.name = "Club Open"
  draft.weightClass = "76"
  draft.bodyweight = "75.40"
  draft.mode = .attempts
  draft.cells[0].weightKg = "600.5"
  draft.cells[3].weightKg = "105"
  draft.cells[4].weightKg = "110"
  draft.cells[4].lights = "wrr"
  draft.cells[6].weightKg = "215"
  #expect(draft.request == nil)
  draft.event = .bench
  #expect(draft.nextIndex(after: 4) == 5)
  #expect(draft.nextIndex(after: 5) == nil)
  #expect(draft.result == 105)
  let attempts = try #require(draft.request?.attempts)
  #expect(attempts.map(\.lift) == [.bench, .bench, .bench])
  draft.event = .deadlift
  #expect(draft.result == 215)
  draft.event = .bench
  draft.cells[3].lights = "rrr"
  #expect(draft.result == nil)
  #expect(draft.points == nil)
  #expect(draft.request?.attempts.count == 3)
}
