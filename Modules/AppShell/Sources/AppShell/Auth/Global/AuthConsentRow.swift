import DesignSystem
import Networking
import SwiftUI

struct AuthConsentRow: View {
  @Binding var hasAgreed: Bool
  let buildTrack: MeetPRBuildTrack
  var invalid = false

  var body: some View {
    HStack(alignment: .top, spacing: MeetPRSpacing.point10) {
      Button {
        hasAgreed.toggle()
      } label: {
        Circle()
          .fill(hasAgreed ? Color.MeetPR.gold500 : .clear)
          .overlay {
            if hasAgreed {
              Image(systemName: "checkmark")
                .font(.caption2.bold())
                .minimumScaleFactor(0.4)
                .foregroundStyle(.white)
            } else {
              Circle().stroke(
                invalid ? Color.MeetPR.danger : Color.MeetPR.textMuted,
                lineWidth: MeetPRSpacing.point1)
            }
          }
          .frame(width: MeetPRSpacing.point18, height: MeetPRSpacing.point18)
          .frame(width: 44, height: 44)
          .contentShape(.rect)
      }
      .padding(.horizontal, -13)
      .accessibilityLabel(invalid ? text("auth.consentRequired") : String(sentence.characters))
      .accessibilityAddTraits(hasAgreed ? .isSelected : [])
      .accessibilityIdentifier("auth.consent.checkbox")

      Text(sentence)
        .font(.footnote)
        .tint(Color.MeetPR.goldCTA)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: MeetPRSpacing.minimumHitTarget)
        .transformEnvironment(\.openURL) { action in
          let openDocument = action
          action = OpenURLAction { url in
            if url.scheme == "meetpr" {
              hasAgreed.toggle()
            } else {
              openDocument(url)
            }
            return .handled
          }
        }
    }
    .inAppWebLinks()
  }

  private var sentence: AttributedString {
    segment("auth.consent")
      + segment("auth.consentTerms", destination: LegalLinks.terms(for: buildTrack))
      + segment("auth.consentAnd")
      + segment("auth.consentPrivacy", destination: LegalLinks.privacy(for: buildTrack))
  }

  private func segment(_ key: String, destination: URL? = nil) -> AttributedString {
    var part = AttributedString(text(key))
    typealias Style = AttributeScopes.SwiftUIAttributes
    part[AttributeScopes.FoundationAttributes.LinkAttribute.self] =
      destination ?? URL(string: "meetpr://toggle-consent")
    part[Style.ForegroundColorAttribute.self] =
      invalid
      ? Color.MeetPR.danger
      : (destination == nil ? Color.MeetPR.textSecondary : Color.MeetPR.goldCTA)
    if destination != nil { part[Style.FontAttribute.self] = .footnote.bold() }
    return part
  }

  private func text(_ key: String) -> String {
    EmailAuthStrings.text(key, track: buildTrack)
  }
}
