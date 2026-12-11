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
