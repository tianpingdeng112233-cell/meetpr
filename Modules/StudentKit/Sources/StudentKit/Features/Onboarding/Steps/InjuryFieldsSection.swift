import CoreModels
import DesignSystem
import SwiftUI

struct InjuryFieldsSection: View {
  @Binding var draft: OnboardingDraft
  /// The wizard handles withdrawal before changing the checkbox or clearing fields.
  var wizardConsent: Binding<Bool>?
  var consent: InjuryConsent?
  @State private var toast: String?

  var body: some View {
    let status = consent?.status ?? .none
    let canEdit = InjuryConsentPresentation(
      status: status, checked: draft.injuryConsentChecked
    ).canEdit
    VStack(alignment: .leading, spacing: MeetPRSpacing.space4) {
      if status == .none {
        InjuryNoticeCard(
          checked: wizardConsent ?? $draft.injuryConsentChecked, wizard: consent == nil)
      }
      if consent == nil {
        InjuryNotesField(draft: $draft, editable: canEdit, wizard: true)
        InjuryAreasField(draft: $draft, editable: canEdit, wizard: true)
      } else {
        InjuryAreasField(draft: $draft, editable: canEdit, wizard: false)
        InjuryNotesField(draft: $draft, editable: canEdit, wizard: false)
      }
    }
    .onChange(of: draft.injuryConsentChecked) { _, checked in
      if !checked && consent == nil { toast = StudentStrings.localized(.injuryCleared) }
    }
    .modifier(InjuryToast(text: $toast))
  }
}

private struct InjuryFieldLabel: View {
  let key: StudentStrings.Key
  let editable: Bool

  var body: some View {
    HStack(spacing: MeetPRSpacing.point6) {
      if !editable { Image(systemName: "lock").font(.footnote) }
      Text(StudentStrings.localized(key))
    }
    .font(.headline)
    .foregroundStyle(editable ? Color.MeetPR.textPrimary : Color.MeetPR.textMuted)
  }
}

private struct InjuryNotesField: View {
  @Binding var draft: OnboardingDraft
  let editable: Bool
  let wizard: Bool

  var body: some View {
    let placeholder = StudentStrings.localized(editable ? .step7ExtrasSection002 : .injuryLocked)
    VStack(alignment: .leading, spacing: MeetPRSpacing.sm) {
      InjuryFieldLabel(key: wizard ? .step7ExtrasSection001 : .injuryNotes, editable: editable)
      TextEditor(text: editable ? $draft.injuryNotes : .constant(""))
        .scrollContentBackground(.hidden)
        .padding(MeetPRSpacing.sm)
        .frame(height: 88)
        .background(editable ? Color.MeetPR.surfaceCard : Color.MeetPR.surfaceRaised)
        .clipShape(.rect(cornerRadius: MeetPRRadius.point14))
        .overlay {
          RoundedRectangle(cornerRadius: MeetPRRadius.point14).stroke(Color.MeetPR.borderDefault)
        }
        .overlay(alignment: .topLeading) {
          if !editable || draft.injuryNotes.isEmpty {
            Text(placeholder)
              .foregroundStyle(Color.MeetPR.textMuted)
              .padding(MeetPRSpacing.md)
              .allowsHitTesting(false)
              .accessibilityHidden(true)
          }
        }
        .accessibilityLabel(StudentStrings.localized(.injuryNotes))
        .accessibilityHint(placeholder)
        .accessibilityIdentifier("injury.notes")
        .disabled(!editable)
    }
  }
}

private struct InjuryAreasField: View {
  @Binding var draft: OnboardingDraft
  let editable: Bool
  let wizard: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.sm) {
      InjuryFieldLabel(key: wizard ? .step7ExtrasSection003 : .injuryAreas, editable: editable)
      LazyVGrid(
        columns: Array(repeating: GridItem(.flexible()), count: 4),
        spacing: MeetPRSpacing.sm
      ) {
        ForEach(InjuryArea.allCases, id: \.self) { area in
          let selected = editable && draft.injuryAreas.contains(area)
          Button {
            if selected {
              draft.injuryAreas.removeAll { $0 == area }
            } else {
              draft.injuryAreas.append(area)
            }
          } label: {
            InjuryAreaLabel(area: area, selected: selected, editable: editable)
          }
          .buttonStyle(.plain)
          .disabled(!editable)
          .accessibilityIdentifier("injury.area.\(area.rawValue)")
          .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }
    }
  }
}

struct InjuryAreaLabel: View {
  let area: InjuryArea
  let selected: Bool
  let editable: Bool

  var body: some View {
    let base = editable ? Color.MeetPR.surfaceCard : Color.MeetPR.surfaceRaised
    Text(OnboardingLabels.label(area))
      .font(selected ? .subheadline.bold() : .subheadline)
      .foregroundStyle(
        selected
          ? Color.MeetPR.goldText : editable ? Color.MeetPR.textPrimary : Color.MeetPR.textMuted
      )
      .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.point40)
      .background(selected ? Color.MeetPR.goldSoft : base, in: .capsule)
      .overlay {
        Capsule().stroke(selected ? InjuryStyle.outline : Color.MeetPR.borderDefault)
      }
  }
}
