import CoreModels
import Foundation
import Testing

@testable import StudentKit

@Test func profileIdentityUsesSessionFallbackAndLetterInitials() {
  #expect(
    ProfileIdentity.displayName(name: " David Shi ", email: "d@example.com", phone: "123")
      == "David Shi")
  #expect(
    ProfileIdentity.displayName(name: " ", email: "d@example.com", phone: "123") == "d@example.com")
  #expect(ProfileIdentity.displayName(email: nil, phone: "+15550102400") == "+15550102400")
  #expect(ProfileIdentity.displayName() == "")
  let examples = [
    "David Shi": "DS", "david": "D", "张三": "张", "david@example.com": "D", "+15550102400": "",
    "": "",
  ]
  for (input, expected) in examples {
    #expect(ProfileIdentity.initials(input) == expected)
  }
  #expect(ProfileIdentity.coachName(status: nil, name: "Coach") == nil)
  #expect(ProfileIdentity.coachName(status: .accepted, name: " Coach ") == "Coach")
  #expect(ProfileIdentity.coachName(status: .pending, name: "Coach") == nil)
  #expect(ProfileIdentity.coachName(status: .rejected, name: "Coach") == nil)
  #expect(ProfileIdentity.coachName(status: .accepted, name: " ") == nil)
}

@Test func profileMenuValuesKeepExistingSummariesAndExplicitEmptyValues() {
  let profile = StudentDemoSeed.makeOnboardingProfile(studentID: StudentDemoSeed.studentID)
  let values = ProfileMenuValues.make(profile: profile, locale: studentTestLocale)
  #expect(values.about == "178 cm · 83.00 kg")
  #expect(values.health == studentCopy("1部伤病", traditional: "1部傷病", english: "1 injury"))
  #expect(values.note == studentCopy("已填写", traditional: "已填寫", english: "Added"))
  let empty = OnboardingProfile(userId: UUID(), createdAt: Date(), updatedAt: Date())
  let blank = ProfileMenuValues.make(profile: empty, locale: studentTestLocale)
  #expect(blank.about == "—")
  #expect(blank.health == studentCopy("无伤病", traditional: "無傷病", english: "No injuries"))
  #expect(blank.note == "—")
  let partial = OnboardingProfile(
    userId: UUID(), heightCm: 170, injuryAreas: [.other], createdAt: Date(), updatedAt: Date())
  let other = ProfileMenuValues.make(profile: partial, locale: studentTestLocale)
  #expect(other.about == "170 cm")
  #expect(other.health == studentCopy("其他伤病", traditional: "其他傷病", english: "Other injury"))
}
