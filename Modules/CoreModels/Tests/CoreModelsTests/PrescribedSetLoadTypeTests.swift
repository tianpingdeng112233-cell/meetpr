import CoreModels
import Foundation
import Testing

private struct LegacyBodyweightCase: Sendable {
  let weight: Decimal?
  let rpe: Decimal?
  let bodyweight: Bool
}

@Test(arguments: [
  LegacyBodyweightCase(weight: 135, rpe: nil, bodyweight: false),
  LegacyBodyweightCase(weight: 135, rpe: 10, bodyweight: false),
  LegacyBodyweightCase(weight: nil, rpe: 8, bodyweight: false),
  LegacyBodyweightCase(weight: nil, rpe: nil, bodyweight: false),
  LegacyBodyweightCase(weight: nil, rpe: 10, bodyweight: true),
])
private func legacyPrescribedSetRequiresExactBodyweightEncoding(testCase: LegacyBodyweightCase) {
  let set = PrescribedSet(
    id: UUID(), setIndex: 0, weightKg: testCase.weight, reps: 5,
    rpe: testCase.rpe, coachNote: "自重 慢下放")
  #expect(set.isBodyweight == testCase.bodyweight)
  #expect(set.hasUnspecifiedLoad == testCase.bodyweight)
  #expect(set.visibleCoachNote == (testCase.bodyweight ? "慢下放" : "自重 慢下放"))
}

@Test func canonicalBodyweightPreservesCoachWordsAcrossCache() throws {
  let note = "自重引体 · Bodyweight pull-up，慢放。"
  let set = PrescribedSet(
    id: UUID(), setIndex: 0, intensity: .rpe(9), loadMode: .bodyweight,
    reps: 5, coachNote: note)
  let decoded = try JSONDecoder().decode(PrescribedSet.self, from: JSONEncoder().encode(set))
  #expect(decoded.visibleCoachNote == note)
  #expect(decoded.rpe == 9)
}

@Test(arguments: ["非自重训练", "先做非自重", "bodyweightplus", "自重引体"])
func realRPE10NotesAreNotBodyweightMarkers(note: String) {
  let set = PrescribedSet(id: UUID(), setIndex: 0, rpe: 10, coachNote: note)
  #expect(!set.isBodyweight)
  #expect(set.visibleCoachNote == note)
}

@Test func legacyBodyweightOnlyHidesTheFirstMarker() {
  let set = PrescribedSet(
    id: UUID(), setIndex: 0, rpe: 10, coachNote: "自重 · 自重引体，后续 Bodyweight")
  #expect(set.isBodyweight)
  #expect(set.visibleCoachNote == "自重引体，后续 Bodyweight")
}

@Test func legacyBodyweightMarkerCanAppearBetweenCues() {
  let set = PrescribedSet(
    id: UUID(), setIndex: 0, rpe: 10, coachNote: "慢放 自重 控制")
  #expect(set.isBodyweight)
  #expect(set.visibleCoachNote == "慢放 控制")
}
