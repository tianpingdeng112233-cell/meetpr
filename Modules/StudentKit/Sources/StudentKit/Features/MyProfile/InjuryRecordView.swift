import CoreModels
import DesignSystem
import SwiftUI

struct InjuryRecordView: View {
  let model: MyProfileViewModel
  @Binding var draft: OnboardingDraft
  @Environment(\.dismiss) private var dismiss
  @State private var toast: String?
  @State private var saveTask: Task<Void, Never>?

  var body: some View {
    if let profile = model.state.profile {
      let consent = profile.injuryConsent
      ProfilePage(title: StudentStrings.localized(.profileHealth)) {
        if consent.status == .pending {
          PendingInjuryRecord(profile: profile, model: model, toast: $toast)
        } else {
          InjuryFieldsSection(draft: $draft, consent: consent)
          if consent.status == .granted, model.injuryDraftUnsaved {
            InjuryRemovalButton(model: model, reason: .withdraw, toast: $toast)
          } else if consent.status == .granted {
            InjuryCard {
              HStack {
                InjuryHeading(text: StudentStrings.localized(.injuryGranted), granted: true)
                Spacer()
                if let date = consent.grantedAt {
                  Text(DateOnly.string(from: date)).font(.footnote)
                }
              }
              if InjuryConsentPresentation(status: consent.status)
                .promisesCoachVisibility(profile: profile)
              {
                Text(StudentStrings.localized(.injuryVisibility))
              }
              InjuryRemovalButton(model: model, reason: .withdraw, toast: $toast)
            }
          }
        }
        if let error = model.injuryError {
          Text(error).foregroundStyle(Color.MeetPR.dangerMuted)
        }
      }
      .safeAreaInset(edge: .bottom) {
        if consent.status != .pending {
          let enabled = InjuryConsentPresentation(
            status: consent.status, checked: draft.injuryConsentChecked
          ).canEdit
          Button(StudentStrings.localized(.profileCardsSection013)) {
            guard saveTask == nil else { return }
            saveTask = Task {
              defer { saveTask = nil }
              if await model.saveInjuries(draft), !Task.isCancelled {
                model.injurySavedMessage = StudentStrings.localized(.injurySaved)
                dismiss()
              }
            }
          }
          .buttonStyle(InjuryActionStyle())
          .disabled(!enabled)
          .opacity(enabled ? 1 : 0.4)
          .padding(MeetPRSpacing.space4)
          .background(Color.MeetPR.bgBase)
        }
      }
      .disabled(model.isSaving)
      .onChange(of: consent.status) { previous, current in
        if !model.injuryDraftUnsaved && (current == .none || previous == .pending) {
          draft = OnboardingDraft.from(profile)
        }
      }
      .onDisappear {
        saveTask?.cancel()
        model.endInjuryEditing()
      }
      .modifier(InjuryToast(text: $toast))
    }
  }
}

private struct PendingInjuryRecord: View {
  let profile: OnboardingProfile
  let model: MyProfileViewModel
  @Binding var toast: String?

  var body: some View {
    InjuryCard(warning: true) {
      InjuryHeading(text: StudentStrings.localized(.injuryBanner))
      Text(StudentStrings.localized(.injuryPendingNotice))
      HStack(spacing: MeetPRSpacing.point10) {
        Button(StudentStrings.localized(.injuryAgree)) {
          Task {
            if await model.acceptPendingInjuries() {
              toast = StudentStrings.localized(.injuryAgreed)
            }
          }
        }
        .buttonStyle(InjuryActionStyle(compact: true))
        InjuryRemovalButton(model: model, reason: .reject, toast: $toast)
      }
      InjuryPrivacyLink(expanded: true)
    }
    Text(StudentStrings.localized(.injuryAreas)).font(.headline)
    if profile.injuryAreas.isEmpty {
      Text(StudentStrings.localized(.injuryEmpty)).foregroundStyle(Color.MeetPR.textMuted)
    } else {
      LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4)) {
        ForEach(profile.injuryAreas, id: \.self) { area in
          InjuryAreaLabel(area: area, selected: true, editable: false)
        }
      }
    }
    Text(StudentStrings.localized(.injuryNotes)).font(.headline)
    Text(profile.injuryNotes ?? StudentStrings.localized(.injuryEmpty))
      .padding(MeetPRSpacing.md)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: MeetPRRadius.point14))
    Text(StudentStrings.localized(.injuryReadOnly))
      .font(.footnote).foregroundStyle(Color.MeetPR.textMuted)
  }
}

struct InjuryRemovalButton: View {
  let model: MyProfileViewModel
  let reason: InjuryConsent.Removal
  @Binding var toast: String?
  var sheet = false
  @State private var confirming = false

  var body: some View {
    let withdraw = reason == .withdraw
    Group {
      if withdraw {
        Button(StudentStrings.localized(.injuryWithdraw)) { confirming = true }
          .buttonStyle(.plain)
          .font(.subheadline.bold())
          .foregroundStyle(Color.MeetPR.dangerMuted)
          .frame(minHeight: MeetPRSpacing.minimumHitTarget)
      } else {
        Button(StudentStrings.localized(sheet ? .injurySheetReject : .injuryReject)) {
          confirming = true
        }
        .buttonStyle(InjuryActionStyle(destructive: true, compact: !sheet))
      }
    }
    .alert(
      StudentStrings.localized(withdraw ? .injuryWithdrawTitle : .injuryRejectTitle),
      isPresented: $confirming
    ) {
      Button(StudentStrings.localized(.addedCancel), role: .cancel) {}
      Button(
        StudentStrings.localized(withdraw ? .injuryWithdrawConfirm : .addedDeleteAction),
        role: .destructive
      ) {
        Task {
          if await model.removeInjuries(reason: reason) {
            toast = StudentStrings.localized(.injuryDeleted)
          }
        }
      }
    } message: {
      Text(StudentStrings.localized(withdraw ? .injuryWithdrawBody : .injuryRejectBody))
    }
  }
}
