import CoreModels
import DesignSystem
import SwiftUI

struct InjuryPromptHost: ViewModifier {
  let model: MyProfileViewModel
  @Binding var presented: Bool
  let blocked: Bool
  @State private var toast: String?

  func body(content: Content) -> some View {
    content
      .accessibilityHidden(presented && !blocked)
      .overlay(alignment: .bottom) {
        if presented, !blocked, let profile = model.state.profile {
          InjuryPrompt(model: model, profile: profile, toast: $toast) {
            presented = false
            toast = StudentStrings.localized(.injuryClosed)
          }
          .onAppear { model.markInjuryPromptShown() }
          .onDisappear { model.endInjuryEditing() }
        }
      }
      .modifier(InjuryToast(text: $toast))
      .task { await model.loadIfNeeded() }
      .onChange(of: model.state.profile?.injuryConsent.status, initial: true) { _, _ in
        presented = model.shouldPromptForInjuries()
      }
  }
}

private struct InjuryPrompt: View {
  let model: MyProfileViewModel
  let profile: OnboardingProfile
  @Binding var toast: String?
  let close: () -> Void
  @State private var height: CGFloat = 0

  var body: some View {
    ZStack(alignment: .bottom) {
      Button(action: close) {
        Color.black.opacity(0.45).ignoresSafeArea()
      }
      .buttonStyle(.plain)
      .accessibilityHidden(true)
      ScrollView {
        VStack(alignment: .leading, spacing: MeetPRSpacing.md) {
          Capsule().fill(Color.MeetPR.borderDefault)
            .frame(width: MeetPRSpacing.point36, height: MeetPRSpacing.point5)
            .frame(maxWidth: .infinity)
          HStack {
            InjuryHeading(text: StudentStrings.localized(.injurySheetTitle))
            Spacer()
            Button(action: close) {
              Image(systemName: "xmark")
                .frame(
                  width: MeetPRSpacing.minimumHitTarget, height: MeetPRSpacing.minimumHitTarget
                )
                .contentShape(.rect)
            }
            .accessibilityLabel(StudentStrings.localized(.calendarClose))
          }
          Text(StudentStrings.localized(.injurySheetNotice))
            .foregroundStyle(Color.MeetPR.textSecondary)
          VStack(alignment: .leading, spacing: MeetPRSpacing.space1) {
            Text(StudentStrings.localized(.injuryPrevious))
              .font(.caption).foregroundStyle(Color.MeetPR.textMuted)
            Text(previousDetails)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(MeetPRSpacing.md)
          .background(Color.MeetPR.bgBase, in: .rect(cornerRadius: MeetPRRadius.control))
          if let error = model.injuryError {
            Text(error).foregroundStyle(Color.MeetPR.dangerMuted)
          }
          Button(StudentStrings.localized(.injuryAgree)) {
            Task {
              if await model.acceptPendingInjuries() {
                toast = StudentStrings.localized(.injuryAgreed)
              }
            }
          }
          .buttonStyle(InjuryActionStyle())
          InjuryRemovalButton(model: model, reason: .reject, toast: $toast, sheet: true)
          VStack {
            Text(StudentStrings.localized(.injuryLater))
              .foregroundStyle(Color.MeetPR.textMuted)
            InjuryPrivacyLink()
          }
          .font(.footnote)
          .multilineTextAlignment(.center)
          .frame(maxWidth: .infinity)
        }
        .font(.subheadline)
        .foregroundStyle(Color.MeetPR.textPrimary)
        .padding(.horizontal, MeetPRSpacing.pageHorizontal)
        .padding(.top, MeetPRSpacing.point10)
        .padding(.bottom, MeetPRSpacing.space5)
        .onGeometryChange(for: CGFloat.self) {
          $0.size.height
        } action: {
          height = $0
        }
      }
      .frame(maxHeight: height > 0 ? height : nil)
      .background(
        Color.MeetPR.surfaceCard,
        in: .rect(
          topLeadingRadius: MeetPRRadius.modal, topTrailingRadius: MeetPRRadius.modal)
      )
      .accessibilityAction(.escape, close)
    }
    .disabled(model.isSaving)
  }

  private var previousDetails: String {
    let areas = StudentStrings.listSeparated(profile.injuryAreas.map { OnboardingLabels.label($0) })
    return [areas, profile.injuryNotes ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
  }
}
