import CoreModels
import Foundation

struct InjuryConsentPresentation: Sendable {
  let status: InjuryConsent.Status
  var checked = false

  var canEdit: Bool { status == .granted || (status == .none && checked) }

  /// Promise coach visibility only for consented content the server holds.
  func promisesCoachVisibility(profile: OnboardingProfile) -> Bool {
    guard status == .granted else { return false }
    let hasNotes =
      profile.injuryNotes?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    return hasNotes || !profile.injuryAreas.isEmpty
  }

  func shouldPrompt(alreadyShown: Bool) -> Bool {
    status == .pending && !alreadyShown
  }

  func menuValue(profile: OnboardingProfile, locale: Locale) -> String {
    if status == .pending { return StudentStrings.localized(.injuryPending, locale: locale) }
    if status == .granted {
      if !profile.injuryAreas.isEmpty {
        return StudentStrings.replacing(
          .profileInjuries, values: ["\(profile.injuryAreas.count)"], locale: locale)
      }
      if profile.injuryNotes?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
        return StudentStrings.localized(.profileAdded, locale: locale)
      }
    }
    return StudentStrings.localized(.myProfileV3Presentation010, locale: locale)
  }
}
