import CoreModels
import Foundation

struct ProfileMenuValues: Equatable, Sendable {
  let about: String
  let health: String
  let isInjuryPending: Bool
  let note: String

  static func make(profile: OnboardingProfile, locale: Locale = .current) -> Self {
    let presentation = MyProfileV3Presentation.make(
      profile: profile, readiness: nil, restTimer: .automatic)
    let consent = InjuryConsentPresentation(status: profile.injuryConsent.status)
    return Self(
      about: profile.heightCm == nil && profile.weightKg == nil
        ? "—" : presentation.heightAndWeight,
      health: consent.menuValue(profile: profile, locale: locale),
      isInjuryPending: consent.status == .pending,
      note: (profile.noteToCoach?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        ? "—" : StudentStrings.localized(.profileAdded, locale: locale)
    )
  }
}
