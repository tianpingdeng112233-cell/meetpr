import CoreModels
import DesignSystem
import Networking
import SwiftUI

struct InjuryNoticeCard: View {
  @Binding var checked: Bool
  let wizard: Bool

  var body: some View {
    InjuryCard {
      InjuryHeading(text: StudentStrings.localized(.injuryTitle))
      Text(StudentStrings.localized(wizard ? .injuryWizardNotice : .injuryProfileNotice))
      Button {
        checked.toggle()
      } label: {
        HStack(spacing: MeetPRSpacing.point10) {
          RoundedRectangle(cornerRadius: MeetPRSpacing.point6)
            .fill(checked ? InjuryStyle.primary : .clear)
            .overlay {
              if checked {
                Image(systemName: "checkmark").font(.caption.bold())
                  .foregroundStyle(InjuryStyle.ink)
              } else {
                RoundedRectangle(cornerRadius: MeetPRSpacing.point6)
                  .stroke(Color.MeetPR.textMuted, lineWidth: 2)
              }
            }
            .frame(width: MeetPRSpacing.point22, height: MeetPRSpacing.point22)
          Text(StudentStrings.localized(.injuryCheck))
            .foregroundStyle(Color.MeetPR.textPrimary)
        }
        .frame(minHeight: MeetPRSpacing.minimumHitTarget)
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(checked ? .isSelected : [])
      .accessibilityIdentifier("injury.consent.checkbox")
      InjuryPrivacyLink()
    }
  }
}

struct InjuryPrivacyLink: View {
  var expanded = false

  var body: some View {
    Link(
      expanded ? StudentStrings.localized(.injuryPolicy) : ComplianceStrings.text("privacy"),
      destination: LegalLinks.injuryConsent(for: BuildConfig.buildTrack)
    )
    .underline()
    .foregroundStyle(Color.MeetPR.goldText)
    .inAppWebLinks()
  }
}

enum InjuryStyle {
  static let primary = Color(light: .MeetPR.textPrimary, dark: .MeetPR.goldCTA)
  static let ink = Color(light: .white, dark: .black)
  static let outline = Color.MeetPR.gold500.opacity(0.5)
}

struct InjuryCard<Content: View>: View {
  var warning = false
  @ViewBuilder let content: () -> Content

  var body: some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.point10, content: content)
      .font(.subheadline)
      .foregroundStyle(Color.MeetPR.textSecondary)
      .multilineTextAlignment(.leading)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(MeetPRSpacing.space4)
      .background(
        warning ? Color.MeetPR.gold500.opacity(0.08) : Color.MeetPR.surfaceCard,
        in: .rect(cornerRadius: MeetPRRadius.card)
      )
      .overlay {
        RoundedRectangle(cornerRadius: MeetPRRadius.card)
          .stroke(
            warning ? InjuryStyle.outline : Color.MeetPR.borderDefault,
            lineWidth: warning ? 1.5 : 1)
      }
  }
}

struct InjuryHeading: View {
  let text: String
  var granted = false

  var body: some View {
    HStack(spacing: MeetPRSpacing.space2) {
      Image(systemName: "shield")
        .foregroundStyle(granted ? Color.MeetPR.success : Color.MeetPR.goldText)
      Text(text).foregroundStyle(Color.MeetPR.textPrimary)
    }
    .font(.headline)
    .accessibilityAddTraits(.isHeader)
  }
}

struct InjuryActionStyle: ButtonStyle {
  var destructive = false
  var compact = false

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(compact ? .subheadline.bold() : .headline)
      .multilineTextAlignment(.center)
      .foregroundStyle(destructive ? Color.MeetPR.dangerMuted : InjuryStyle.ink)
      .padding(.horizontal, MeetPRSpacing.sm)
      .frame(maxWidth: .infinity, minHeight: compact ? 46 : MeetPRSpacing.point52)
      .background(destructive ? Color.MeetPR.surfaceCard : InjuryStyle.primary, in: .capsule)
      .overlay {
        if destructive { Capsule().stroke(Color.MeetPR.borderDefault) }
      }
      .opacity(configuration.isPressed ? 0.7 : 1)
  }
}

struct InjuryToast: ViewModifier {
  @Binding var text: String?

  func body(content: Content) -> some View {
    content.overlay(alignment: .top) {
      if let text {
        Text(text)
          .font(.subheadline.bold())
          .foregroundStyle(InjuryStyle.ink)
          .padding(MeetPRSpacing.md)
          .background(InjuryStyle.primary, in: .rect(cornerRadius: MeetPRRadius.control))
          .padding()
          .allowsHitTesting(false)
          .task(id: text) {
            try? await Task.sleep(for: .milliseconds(2200))
            if !Task.isCancelled { self.text = nil }
          }
      }
    }
  }
}
