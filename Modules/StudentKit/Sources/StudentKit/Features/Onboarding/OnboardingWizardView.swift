import Analytics
import CoreModels
import DesignSystem
import RepositoryContracts
import SwiftUI

extension EnvironmentValues {
  @Entry var onboardingCompletionNotice: Binding<String?>?
}

/// 4-step onboarding wizard (spec 095 amendment). Rendered through the BindGate's
/// `.needsOnboarding` slot: an interstitial ("继续填写") presents the wizard
/// full screen so 保存并退出 has somewhere to land.
@available(iOS 17.0, macOS 14.0, *)
public struct OnboardingWizardFlow: View {
  @State private var viewModel: OnboardingWizardViewModel
  @State private var isPresented = false

  public init(
    studentId: UUID,
    repo: any OnboardingRepository,
    draftStore: LocalOnboardingDraftStore,
    bind: any BindRepository,
    stash: any PendingBindCodeStoring,
    onCompleted: @escaping (BindHandoffOutcome) async -> Void
  ) {
    self._viewModel = State(
      initialValue: OnboardingWizardViewModel(
        studentId: studentId,
        repo: repo,
        draftStore: draftStore,
        bind: bind,
        stash: stash,
        onCompleted: onCompleted
      )
    )
  }

  public var body: some View {
    interstitial
      .onAppear { isPresented = true }
      #if os(iOS)
        .fullScreenCover(isPresented: $isPresented) {
          OnboardingWizardView(viewModel: viewModel)
        }
      #else
        .sheet(isPresented: $isPresented) {
          OnboardingWizardView(viewModel: viewModel)
        }
      #endif
  }

  private var interstitial: some View {
    VStack(spacing: MeetPRSpacing.lg) {
      Image(systemName: "list.clipboard")
        .font(.system(size: 40))
        .foregroundStyle(Color.MeetPR.gold500)
      Text(StudentStrings.localized(.onboardingWizardView001))
        .font(.MeetPR.display(size: MeetPRFontMetrics.size28))
        .foregroundStyle(Color.MeetPR.textPrimary)
        .multilineTextAlignment(.center)
      Text(StudentStrings.localized(.onboardingWizardView002))
        .font(.MeetPR.body(size: MeetPRFontMetrics.size17))
        .foregroundStyle(Color.MeetPR.textSecondary)
      GoldCTA(StudentStrings.localized(.onboardingWizardView003), sub: nil, icon: .none) {
        isPresented = true
      }
    }
    .padding(MeetPRSpacing.base)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color.MeetPR.bgBase)
  }
}

@available(iOS 17.0, macOS 14.0, *)
struct OnboardingWizardView: View {
  @Bindable var viewModel: OnboardingWizardViewModel
  @State private var stepTask: Task<Void, Never>?
  @State private var withdrawalError: String?
  @Environment(\.onboardingCompletionNotice) private var completionNotice
  @Environment(\.dismiss) private var dismiss

  private static let stepTitles = [
    StudentStrings.localized(.onboardingWizardView004),
    StudentStrings.localized(.onboardingWizardView005),
    StudentStrings.localized(.onboardingWizardView006),
    StudentStrings.localized(.onboardingWizardView010),
  ]

  var body: some View {
    NavigationStack {
      content
        .background(Color.MeetPR.bgBase)
        .navigationTitle(
          StudentStrings.replacing(
            .onboardingProgress, values: ["\(viewModel.step)", "\(OnboardingDraft.stepCount)"])
        )
        #if os(iOS)
          .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button(StudentStrings.localized(.onboardingWizardView011)) {
              Analytics.shared.navigationBack(from: .onboardingWizard, in: .onboarding)
              FrictionFeedbackController.shared.recordFlowCancel(
                flow: .onboarding, fromScreen: .onboardingWizard)
              runStepTask {
                await viewModel.saveAndExit()
                dismiss()
              }
            }
            .disabled(viewModel.phase != .editing)
          }
        }
    }
    .task {
      if viewModel.phase == .loading {
        await viewModel.load()
      }
      Analytics.shared.screen(.onboardingWizard)
    }
    .onDisappear { stepTask?.cancel() }
    .modifier(InjuryToast(text: $withdrawalError))
    .disabled(stepTask != nil || viewModel.isCompleting)
    .interactiveDismissDisabled()
  }

  @ViewBuilder
  private var content: some View {
    switch viewModel.phase {
    case .loading:
      ProgressView()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    case .editing:
      editor
        .onChange(of: viewModel.step, initial: true) { _, _ in trackCurrentStep() }
    case .completing, .handoffFailed:
      CompletionHandoffView(viewModel: viewModel)
    }
  }

  private var editor: some View {
    VStack(spacing: 0) {
      progressBar
      ScrollView {
        VStack(alignment: .leading, spacing: MeetPRSpacing.lg) {
          Text(Self.stepTitles[viewModel.step - 1])
            .font(.MeetPR.display(size: MeetPRFontMetrics.size34))
            .foregroundStyle(Color.MeetPR.textPrimary)

          stepBody

          if let banner = viewModel.saveBanner {
            Text(banner)
              .font(.MeetPR.body(size: MeetPRFontMetrics.size11, weight: .medium))
              .foregroundStyle(Color.MeetPR.textSecondary)
              .padding(MeetPRSpacing.sm)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(Color.MeetPR.surfaceElevated)
              .clipShape(.rect(cornerRadius: MeetPRRadius.sm))
          }
        }
        .padding(MeetPRSpacing.base)
      }
      footerButtons
    }
  }

  @ViewBuilder
  private var stepBody: some View {
    switch viewModel.step {
    case 1:
      Step1BasicsSection(draft: $viewModel.draft, highlighted: viewModel.highlightedFields)
    case 2:
      Step2BackgroundSection(draft: $viewModel.draft, highlighted: viewModel.highlightedFields)
    case 3:
      Step3StrengthSection(draft: $viewModel.draft, highlighted: viewModel.highlightedFields)
    default:
      Step7ExtrasSection(
        draft: $viewModel.draft, highlighted: viewModel.highlightedFields,
        injuryConsent: Binding(
          get: { viewModel.draft.injuryConsentChecked },
          set: { checked in
            runStepTask {
              withdrawalError = nil
              await viewModel.setInjuryConsentChecked(checked)
              if !checked && viewModel.draft.injuryConsentChecked {
                withdrawalError = viewModel.saveBanner
              }
            }
          }))
    }
  }

  private var progressBar: some View {
    GeometryReader { proxy in
      Rectangle()
        .fill(Color.MeetPR.surfaceElevated)
        .overlay(alignment: .leading) {
          Rectangle()
            .fill(Color.MeetPR.gold500)
            .frame(
              width: proxy.size.width * CGFloat(viewModel.step)
                / CGFloat(OnboardingDraft.stepCount))
        }
    }
    .frame(height: 3)
  }

  private var footerButtons: some View {
    HStack(spacing: MeetPRSpacing.md) {
      if viewModel.step > 1 {
        SecondaryButton(StudentStrings.localized(.onboardingWizardView012)) {
          Analytics.shared.navigationBack(from: .onboardingWizard, in: .onboarding)
          viewModel.back()
        }
      }
      GoldCTA(
        viewModel.isLastStep
          ? StudentStrings.localized(.onboardingWizardView013)
          : StudentStrings.localized(.onboardingWizardView014),
        sub: nil,
        icon: .none,
        isDisabled: !viewModel.canAdvance,
        isLoading: viewModel.isCompleting
      ) {
        runStepTask {
          if viewModel.isLastStep {
            completionNotice?.wrappedValue = StudentStrings.localized(
              viewModel.draft.injuryConsentChecked ? .injuryCompleted : .injurySkipped)
            await viewModel.complete()
          } else {
            await viewModel.advance()
          }
        }
      }
    }
    .padding(MeetPRSpacing.base)
    .background(Color.MeetPR.bgBase)
  }

  private func runStepTask(_ action: @escaping @MainActor () async -> Void) {
    guard stepTask == nil else { return }
    stepTask = Task {
      defer { stepTask = nil }
      await action()
    }
  }

  private func trackCurrentStep() {
    let names: [OnboardingStepName] = [
      .basics, .background, .lifts, .supplement,
    ]
    guard names.indices.contains(viewModel.step - 1) else { return }
    Analytics.shared.onboardingStep(index: viewModel.step, name: names[viewModel.step - 1])
  }
}

/// "✓ 资料已提交" transition page (spec 032 §6): only the network-failure
/// branch needs interaction.
@available(iOS 17.0, macOS 14.0, *)
private struct CompletionHandoffView: View {
  @Bindable var viewModel: OnboardingWizardViewModel

  var body: some View {
    VStack(spacing: MeetPRSpacing.lg) {
      Image(systemName: "checkmark.circle.fill")
        .font(.system(size: 44))
        .foregroundStyle(Color.MeetPR.success)
      Text(StudentStrings.localized(.onboardingWizardView015))
        .font(.MeetPR.display(size: MeetPRFontMetrics.size34))
        .foregroundStyle(Color.MeetPR.textPrimary)

      if viewModel.phase == .handoffFailed {
        Text(StudentStrings.localized(.onboardingWizardView016))
          .font(.MeetPR.body(size: MeetPRFontMetrics.size17))
          .foregroundStyle(Color.MeetPR.dangerMuted)
        GoldCTA(StudentStrings.localized(.onboardingWizardView017), sub: nil, icon: .none) {
          Task { await viewModel.retryHandoff() }
        }
      } else {
        ProgressView()
        Text(StudentStrings.localized(.onboardingWizardView018))
          .font(.MeetPR.body(size: MeetPRFontMetrics.size11, weight: .medium))
          .foregroundStyle(Color.MeetPR.textMuted)
      }
    }
    .padding(MeetPRSpacing.base)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color.MeetPR.bgBase)
  }
}
