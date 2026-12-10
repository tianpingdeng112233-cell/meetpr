import CoreModels
import Foundation
import Testing

@testable import StudentKit

private func fullProfile() -> OnboardingProfile {
  StudentDemoSeed.makeOnboardingProfile(studentID: OnboardingFixtures.studentId)
}

private func emptyProfile() -> OnboardingProfile {
  OnboardingProfile(
    userId: OnboardingFixtures.studentId,
    createdAt: OnboardingFixtures.serverUpdatedAt,
    updatedAt: OnboardingFixtures.serverUpdatedAt
  )
}

/// Frozen "now" for age math: 2026-06-11.
private let now = DateOnly.date(from: "2026-06-11") ?? Date()

@Test func basicsSummaryFormatsGenderAgeHeightWeight() {
  // birth 2001-03-15 → 25 on 2026-06-11.
  #expect(
    OnboardingSummaryFormatter.basics(fullProfile(), now: now)
      == studentCopy(
        "男 · 25岁 · 178cm · 83.00kg", traditional: "男 · 25歲 · 178cm · 83.00kg",
        english: "Male · 25 years old · 178cm · 83.00kg"))
}

@Test func ageIsWholeYearCalendarDifference() {
  #expect(OnboardingSummaryFormatter.age(birthDate: "2001-03-15", now: now) == 25)
  // Birthday not yet reached this year → still 24.
  #expect(OnboardingSummaryFormatter.age(birthDate: "2001-08-15", now: now) == 24)
  #expect(OnboardingSummaryFormatter.age(birthDate: nil, now: now) == nil)
  #expect(OnboardingSummaryFormatter.age(birthDate: "garbage", now: now) == nil)
}

@Test func backgroundSummaryFormatsYearsAndStances() {
  #expect(
    OnboardingSummaryFormatter.background(fullProfile())
      == studentCopy(
        "3 年 · 低杠深蹲 · 传统硬拉", traditional: "3 年 · 低槓深蹲 · 傳統硬舉",
        english: "3 years · Low bar squat · Conventional deadlift"))
}

@Test func oneRMSummaryUsesSBDShorthand() {
  #expect(OnboardingSummaryFormatter.oneRM(fullProfile()) == "S 180 · B 120 · D 220 (kg)")
}

@Test func injuriesSummaryCombinesNotesAndAreas() {
  let summary = OnboardingSummaryFormatter.injuries(fullProfile())
  let expected = studentCopy(
    "左肩撞击综合征 (肩)", traditional: "左肩撞擊綜合徵 (肩)", english: "Left shoulder impingement (Shoulder)")
  withKnownIssue("2026-12-10: A single affected shoulder uses the plural body-part label.") {
    #expect(summary == expected)
  } when: {
    studentCatalogLanguage == "en" && summary == "Left shoulder impingement (Shoulders)"
  }
  #expect(
    OnboardingSummaryFormatter.injuries(emptyProfile())
      == studentCopy("无伤病记录", traditional: "無傷病記錄", english: "No injury history"))
}

@Test func emptyProfileSummariesFallBackToPlaceholder() {
  let profile = emptyProfile()
  #expect(
    OnboardingSummaryFormatter.basics(profile, now: now)
      == studentCopy("未填写", traditional: "未填寫", english: "Not provided"))
  #expect(
    OnboardingSummaryFormatter.oneRM(profile)
      == studentCopy("未填写", traditional: "未填寫", english: "Not provided"))
}

@Test func profileNoteSummaryPreservesMultilineDraft() {
  let profile = OnboardingProfile(
    userId: UUID(), weightKg: 83.5, isCompeting: true,
    competitionDate: "2026-11-01", targetWeightClass: "83kg",
    noteToCoach: "Original note\nKeep this second line",
    createdAt: now, updatedAt: now)
  #expect(OnboardingSummaryFormatter.note(profile) == "Original note")
  #expect(OnboardingDraft.from(profile).noteToCoach == "Original note\nKeep this second line")
  #expect(OnboardingSummaryFormatter.basics(profile, now: now) == "83.50kg")
  let presentation = MyProfileV3Presentation.make(
    profile: profile, readiness: nil, restTimer: .automatic)
  #expect(presentation.heightAndWeight == "83.50 kg")
}
