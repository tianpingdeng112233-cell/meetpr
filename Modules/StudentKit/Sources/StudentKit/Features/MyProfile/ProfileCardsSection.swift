import CoreModels
import DesignSystem
import RepositoryContracts
import SwiftUI

/// The retained archive cards (spec 095 amendment): icon + title +
/// summary line; tap pushes the card's edit page. Card 3 (1RM) is read-only
/// with the lock note; card 9 (教练评估) goes live once a summary exists
/// (spec 033 §12).
@available(iOS 17.0, macOS 14.0, *)
struct ProfileCardsSection: View {
  let profile: OnboardingProfile
  let viewModel: MyProfileViewModel
  var evaluationSummaryViewModel: StudentEvaluationSummaryViewModel?

  var body: some View {
    Section(StudentStrings.localized(.profileCardsSection001)) {
      editableRow(
        .basics, icon: "person.text.rectangle",
        title: StudentStrings.localized(.profileCardsSection002)
      ) {
        OnboardingSummaryFormatter.basics(profile)
      }
      editableRow(
        .background, icon: "figure.strengthtraining.traditional",
        title: StudentStrings.localized(.profileCardsSection003)
      ) {
        OnboardingSummaryFormatter.background(profile)
      }
      oneRMRow
      editableRow(.note, icon: "text.bubble", title: StudentStrings.localized(.profileNote)) {
        OnboardingSummaryFormatter.note(profile)
      }
      editableRow(
        .injuries, icon: "bandage", title: StudentStrings.localized(.profileCardsSection008)
      ) {
        OnboardingSummaryFormatter.injuries(profile)
      }
      evaluationRow
    }
    .listRowBackground(Color.MeetPR.surfaceCard)
  }

  /// Card 9: live entry to the coach's evaluation summary once written;
  /// the pre-033 placeholder otherwise.
  @ViewBuilder
  private var evaluationRow: some View {
    if let evaluationSummaryViewModel,
      let summary = evaluationSummaryViewModel.summary
    {
      NavigationLink {
        EvaluationSummaryView(summary: summary) {
          evaluationSummaryViewModel.markRead()
        }
      } label: {
        cardLabel(
          icon: "doc.text", title: StudentStrings.localized(.profileCardsSection009),
          summary: summary.trainingPlanExcerpt, locked: false
        )
      }
    } else {
      evaluationPlaceholderRow
    }
  }

  private func editableRow(
    _ kind: ProfileCardKind,
    icon: String,
    title: String,
    summary: () -> String
  ) -> some View {
    NavigationLink {
      ProfileCardEditView(kind: kind, profile: profile, viewModel: viewModel)
    } label: {
      cardLabel(icon: icon, title: title, summary: summary(), locked: false)
    }
  }

  /// Read-only presentation (spec 032 D2: the only V0.1b lock — matches the
  /// backend's 403 ONE_RM_LOCKED真 gate; coach edits arrive with 033).
  private var oneRMRow: some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.xs) {
      cardLabel(
        icon: "scalemass", title: StudentStrings.localized(.profileCardsSection010),
        summary: OnboardingSummaryFormatter.oneRM(profile), locked: true)
      Text(StudentStrings.localized(.profileCardsSection011))
        .font(.MeetPR.body(size: MeetPRFontMetrics.size11, weight: .medium))
        .foregroundStyle(Color.MeetPR.textMuted)
    }
  }

  /// 033 seam: GET evaluation-summary + detail page replace this row.
  private var evaluationPlaceholderRow: some View {
    cardLabel(
      icon: "doc.text", title: StudentStrings.localized(.profileCardsSection009),
      summary: StudentStrings.localized(.profileCardsSection012), locked: false
    )
    .opacity(0.5)
  }

  private func cardLabel(
    icon: String, title: String, summary: String, locked: Bool
  ) -> some View {
    HStack(spacing: MeetPRSpacing.md) {
      Image(systemName: icon)
        .font(.system(size: 18))
        .frame(width: 28)
        .foregroundStyle(Color.MeetPR.textMuted)
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: MeetPRSpacing.xs) {
          Text(title)
            .font(.MeetPR.body(size: MeetPRFontMetrics.size16, weight: .semibold))
            .foregroundStyle(Color.MeetPR.textPrimary)
          if locked {
            Image(systemName: "lock.fill")
              .font(.system(size: 11))
              .foregroundStyle(Color.MeetPR.textMuted)
          }
        }
        Text(summary)
          .font(.MeetPR.body(size: MeetPRFontMetrics.size11, weight: .medium))
          .foregroundStyle(Color.MeetPR.textMuted)
          .lineLimit(1)
      }
    }
  }
}

/// Which archive card is being edited; maps onto the step patch builders
/// (1RM card deliberately has no kind — the lock is structural, risk 6).
enum ProfileCardKind: Hashable {
  case basics, weight, background, competition, note, injuries

  /// The wizard step whose patch builder saves this card. Never 3.
  var patchStep: Int {
    switch self {
    case .basics, .weight: 1
    case .background: 2
    case .competition, .note, .injuries: 4
    }
  }

  var title: String {
    switch self {
    case .basics: StudentStrings.localized(.profileCardsSection002)
    case .background: StudentStrings.localized(.profileCardsSection003)
    case .competition: StudentStrings.localized(.meetTitle)
    case .weight: StudentStrings.localized(.dashboardProfileMetricsView001)
    case .note: StudentStrings.localized(.profileNote)
    case .injuries: StudentStrings.localized(.profileHealth)
    }
  }
}

/// Push-in edit page: a local draft copy seeded from the profile, the
/// card's field section (the SAME views the wizard renders — no drift), and
/// an explicit save (spec 032 §7).
@available(iOS 17.0, macOS 14.0, *)
struct ProfileCardEditView: View {
  let kind: ProfileCardKind
  let viewModel: MyProfileViewModel
  @State private var draft: OnboardingDraft
  private let hasMeet: Bool
  @State private var originalWeight: Decimal?

  private let onSaved: () -> Void

  init(
    kind: ProfileCardKind, profile: OnboardingProfile?, viewModel: MyProfileViewModel,
    onSaved: @escaping () -> Void = {}
  ) {
    self.onSaved = onSaved
    self.kind = kind
    self._originalWeight = State(initialValue: profile?.weightKg)
    self.viewModel = viewModel
    self.hasMeet = profile?.isCompeting == true && profile?.competitionDate != nil
    var initial = profile.map(OnboardingDraft.from) ?? OnboardingDraft()
    if kind == .competition {
      if !hasMeet { initial.competitionDate = DateOnly.string(from: Date()) }
      initial.isCompeting = true
    }
    self._draft = State(initialValue: initial)
  }

  var body: some View {
    if kind == .injuries {
      InjuryRecordView(model: viewModel, draft: $draft)
    } else {
      StandardProfileEditor(
        kind: kind, viewModel: viewModel, draft: $draft, hasMeet: hasMeet,
        originalWeight: originalWeight, onSaved: onSaved)
    }
  }
}

struct StandardProfileEditor: View {
  let kind: ProfileCardKind
  let viewModel: MyProfileViewModel
  @Binding var draft: OnboardingDraft
  let hasMeet: Bool
  let originalWeight: Decimal?
  let onSaved: () -> Void
  @State private var showsValidation = false
  @State private var confirmsRemoval = false
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: MeetPRSpacing.lg) {
        switch kind {
        case .basics:
          Step1BasicsSection(draft: $draft, highlighted: showsValidation ? ["weight_kg"] : [])
        case .weight:
          BodyWeightField(
            kilograms: $draft.weightKg, unit: draft.unitPreference ?? .kg,
            labelKey: .bodyWeightLabel,
            isHighlighted: showsValidation, showsHelp: true)
        case .note:
          NoteToCoachFieldsSection(note: $draft.noteToCoach)
        case .background:
          Step2BackgroundSection(draft: $draft)
        case .competition:
          MeetFieldsSection(draft: $draft, showsErrors: showsValidation)
        case .injuries:
          EmptyView()
        }
        if showsValidation {
          Text(
            StudentStrings.localized(
              kind == .competition ? .meetChooseClass : .myProfileViewModel002)
          )
          .font(.MeetPR.body(size: MeetPRFontMetrics.size13))
          .foregroundStyle(Color.MeetPR.dangerMuted)
        }
        if let saveError = viewModel.saveError {
          Text(saveError)
            .font(.MeetPR.body(size: MeetPRFontMetrics.size11, weight: .medium))
            .foregroundStyle(Color.MeetPR.dangerMuted)
        }
        if kind == .competition {
          MeetAction(title: meetText(.save)) {
            Task { await save() }
          }.disabled(viewModel.isSaving)
        } else {
          GoldCTA(
            StudentStrings.localized(.profileCardsSection013),
            sub: nil,
            icon: .none,
            isLoading: viewModel.isSaving
          ) {
            Task { await save() }
          }
        }
        if kind == .competition, hasMeet {
          Button(role: .destructive) {
            confirmsRemoval = true
          } label: {
            Text(StudentStrings.localized(.meetRemove))
              .foregroundStyle(Color.MeetPR.dangerMuted)
          }
          .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.minimumHitTarget)
          .disabled(viewModel.isSaving)
        }
      }
      .padding(MeetPRSpacing.base)
    }
    .scrollContentBackground(.hidden)
    .background(Color.MeetPR.bgBase)
    .navigationTitle(kind.title)
    .alert(StudentStrings.localized(.meetConfirmRemove), isPresented: $confirmsRemoval) {
      Button(StudentStrings.localized(.meetRemoveAction), role: .destructive) {
        Task { await removeMeet() }
      }
      Button(StudentStrings.localized(.accountSecuritySheets013), role: .cancel) {}
    }
  }

  private func removeMeet() async {
    guard !viewModel.isSaving else { return }
    var removed = draft
    removed.removeCompetition()
    if await viewModel.save(removed.profilePatch(for: .competition)) { finish() }
  }

  private func save() async {
    guard !viewModel.isSaving else { return }
    if (kind == .competition && !draft.isStepComplete(4))
      || ((kind == .weight || kind == .basics) && draft.weightKg == nil)
    {
      showsValidation = true
      return
    }
    showsValidation = false
    // patchStep is never 3 → 1RM fields physically absent from every
    // card-edit PUT (spec 032 risk 6 + grep acceptance).
    if await viewModel.saveCard(
      draft.profilePatch(for: kind), kind: kind, originalWeight: originalWeight)
    {
      finish()
    }
  }

  private func finish() {
    onSaved()
    dismiss()
  }
}
