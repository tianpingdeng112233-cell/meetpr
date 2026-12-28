import Analytics
import CoreModels
import DesignSystem
import RepositoryContracts
import SwiftUI

/// Routing layer between authentication and the student 5-tab UI for
/// coached students (spec 031 §6; lives in StudentKit per D4 — AppShell only
/// wraps the `.coachedStudent` case). self-train students bypass the gate.
///
/// - `onboardingFlow`: 032's wizard slot. The completion callback reports
///   the bind handoff outcome so the gate lands on the contract state.
/// - `content`: the bound main UI (StudentRootView).
@available(iOS 17.0, macOS 14.0, *)
public struct BindGateView<
  MainContent: View, OnboardingContent: View, EvaluationContent: View, ShellContent: View
>: View {
  public typealias OnboardingFlowBuilder =
    (PendingBindCode, @escaping (BindHandoffOutcome) async -> Void) -> OnboardingContent
  /// 033's evaluation slot: the period plus a completion callback that
  /// reconverges the gate (→ 5 tabs).
  public typealias EvaluationFlowBuilder =
    (EvaluationPeriod, @escaping @MainActor () async -> Void) -> EvaluationContent
  public typealias MainContentBuilder =
    (ActiveCoachContext, @escaping @MainActor @Sendable () async -> Void) -> MainContent

  @State private var completionNotice: String?
  @State private var showsBindingPage = false
  @State private var viewModel: BindGateViewModel
  @Environment(SelfTrainStore.self) private var selfTrain: SelfTrainStore?
  @Environment(\.scenePhase) private var scenePhase

  private let studentId: UUID
  private let bind: any BindRepository
  private let stash: any PendingBindCodeStoring
  private let isOnboardingComplete: @Sendable () async -> Bool
  private let onboardingProfile: @Sendable () async -> OnboardingProfile?
  /// Pre-bind pages are outside the 5 tabs, so without this the account is
  /// trapped (no way back to login). nil hides the affordance (demo).
  private let onLogout: (@MainActor () async -> Void)?
  private let notificationPermission: StudentNotificationPermissionActions
  private let bindingRefreshRevision: Int
  private let onboardingFlow: OnboardingFlowBuilder
  private let evaluationFlow: EvaluationFlowBuilder
  private let shell: (StudentBindingInvitation) -> ShellContent
  private let content: MainContentBuilder

  public init(
    studentId: UUID,
    bind: any BindRepository,
    stash: any PendingBindCodeStoring,
    evaluations: (any EvaluationRepository)? = nil,
    notificationPermission: StudentNotificationPermissionActions = .init(),
    bindingRefreshRevision: Int = 0,
    hasCachedTraining: (@MainActor @Sendable () async -> Bool)? = nil,
    isOnboardingComplete: @escaping @Sendable () async -> Bool,
    onboardingProfile: @escaping @Sendable () async -> OnboardingProfile? = { nil },
    onLogout: (@MainActor () async -> Void)? = nil,
    willApplyBindingChange:
      @escaping @MainActor @Sendable (
        _ oldCoachID: UUID?, _ newCoachID: UUID?
      ) async -> Void = { _, _ in },
    @ViewBuilder onboardingFlow: @escaping OnboardingFlowBuilder,
    @ViewBuilder evaluationFlow: @escaping EvaluationFlowBuilder,
    @ViewBuilder shell: @escaping (StudentBindingInvitation) -> ShellContent,
    @ViewBuilder content: @escaping MainContentBuilder
  ) {
    self.studentId = studentId
    self.bind = bind
    self.stash = stash
    self.isOnboardingComplete = isOnboardingComplete
    self.onboardingProfile = onboardingProfile
    self.onLogout = onLogout
    self.notificationPermission = notificationPermission
    self.bindingRefreshRevision = bindingRefreshRevision
    self.onboardingFlow = onboardingFlow
    self.evaluationFlow = evaluationFlow
    self.shell = shell
    self.content = content
    self._viewModel = State(
      initialValue: BindGateViewModel(
        studentId: studentId,
        bind: bind,
        stash: stash,
        isOnboardingComplete: isOnboardingComplete,
        evaluations: evaluations,
        hasCachedTraining: hasCachedTraining,
        willApplyBindingChange: willApplyBindingChange
      )
    )
  }

  public var body: some View {
    gateBody(for: viewModel.state)
      .task(id: bindingRefreshRevision) {
        if viewModel.state == .loading || bindingRefreshRevision > 0 {
          await viewModel.load()
        }
      }
      .onChange(of: scenePhase) { _, newPhase in
        // Foreground return refreshes both pending and bound states. The
        // latter is how server-side unbinds and coach changes are discovered.
        guard newPhase == .active else { return }
        switch viewModel.state {
        case .pendingAcceptance, .bound, .welcome:
          Task { await viewModel.refresh() }
        case .loading, .needsCode, .needsOnboarding, .evaluationActive, .failed:
          break
        }
      }
      .task(
        id: PendingPoll(
          requestID: viewModel.state.waitingRequest?.id, isActive: scenePhase == .active)
      ) {
        guard scenePhase == .active, viewModel.state.waitingRequest != nil else { return }
        await viewModel.pollPendingAcceptance()
      }
      .onChange(of: viewModel.state.waitingRequest?.id) { _, _ in showsBindingPage = false }
      .onChange(of: viewModel.acceptanceRevision) { oldRevision, newRevision in
        if newRevision > oldRevision {
          Analytics.shared.bindCoachAction(.accepted)
        }
      }
  }

  @ViewBuilder
  func gateBody(for state: BindGateState) -> some View {
    switch state {
    case .loading:
      // Full-screen spinner: never flash the enter-code page before an
      // accepted student lands in the 5 tabs (spec 031 risk 3).
      loadingView
    case .needsCode, .pendingAcceptance:
      let pending = state.waitingRequest
      shell(StudentBindingInvitation(pending: pending) { showsBindingPage = true })
        .modifier(InjuryToast(text: $completionNotice))
        #if os(iOS)
          .fullScreenCover(isPresented: $showsBindingPage) { bindingPage }
        #else
          .sheet(isPresented: $showsBindingPage) { bindingPage }
        #endif
    case .needsOnboarding(let pending):
      onboardingFlow(pending) { outcome in
        switch outcome {
        case .requestSent: break
        case .invalidCode, .needsReload, .savedForLater: completionNotice = nil
        }
        await viewModel.handleHandoff(outcome)
      }
      .environment(\.onboardingCompletionNotice, $completionNotice)
    case .evaluationActive(_, let evaluation):
      evaluationFlow(evaluation) {
        // Coach completed the evaluation → reconverge to .bound (5 tabs).
        await viewModel.load()
      }
    case .welcome(let request):
      BindWelcomeView(request: request, permission: notificationPermission) {
        viewModel.continueFromWelcome()
      }
      .id(request.id)
    case .bound(let request):
      content(
        ActiveCoachContext(bindRequest: request),
        { await viewModel.refresh() }
      )
      .environment(viewModel)
      .environment(\.bindFirstRun, viewModel.firstRun)
      .environment(\.refreshBindFirstRun, { await viewModel.refreshFirstRun() })
    case .failed:
      withLogoutCorner(failedView)
        .task(id: selfTrain?.verifiedChatRevision) {
          await selfTrain?.retryFailedBindingForChat(viewModel)
        }
    }
  }

  private var trainAlone: (() -> Void)? {
    guard let selfTrain, selfTrain.ledger.available else { return nil }
    return {
      showsBindingPage = false
      selfTrain.enqueue { await selfTrain.choose(.independent) }
    }
  }

  private var bindingPage: some View {
    NavigationStack {
      Group {
        switch viewModel.state {
        case .needsCode(let prefill, let notice):
          EnterCodeView(
            viewModel: EnterCodeViewModel(
              studentId: studentId, bind: bind, stash: stash,
              isOnboardingComplete: isOnboardingComplete, prefillDisplayName: prefill,
              prefillCode: stash.peek(studentId: studentId)?.code),
            notice: notice, onBack: { showsBindingPage = false }, onTrainAlone: trainAlone,
            onSubmitted: { outcome in
              showsBindingPage = false
              await viewModel.handleSubmitted(outcome)
            }
          )
        case .pendingAcceptance(let request):
          PendingBindStateView(
            request: request, bind: bind, onboardingProfile: onboardingProfile,
            notificationPermission: notificationPermission,
            onCancelled: { viewModel.handleCancelled() },
            onStateMayHaveChanged: { await viewModel.refresh() }
          )
          .toolbar { BindingBackButton { showsBindingPage = false } }
        default: EmptyView()
        }
      }
    }
  }

  /// The retry screen has no tab bar or settings entry.
  private func withLogoutCorner<Wrapped: View>(_ wrapped: Wrapped) -> some View {
    wrapped.overlay(alignment: .topTrailing) {
      if let onLogout {
        GateLogoutButton(viewModel: viewModel, onLogout: onLogout)
      }
    }
  }

  private var loadingView: some View {
    VStack(spacing: MeetPRSpacing.md) {
      ProgressView()
      Text(StudentStrings.localized(.bindGateView001))
        .font(Font.MeetPR.caption)
        .foregroundStyle(Color.MeetPR.textTertiary)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color.MeetPR.bgBase)
    .launchBlocking()
  }

  private var failedView: some View {
    VStack(spacing: MeetPRSpacing.lg) {
      Image(systemName: "wifi.slash")
        .font(.system(size: 36))
        .foregroundStyle(Color.MeetPR.textTertiary)
      Text(StudentStrings.localized(.bindGateView002))
        .font(Font.MeetPR.title2)
        .foregroundStyle(Color.MeetPR.textPrimary)
      PrimaryButton(StudentStrings.localized(.bindGateView003)) {
        Task { await viewModel.load() }
      }
      if let selfTrain { SelfTrainRecovery(store: selfTrain) }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(MeetPRSpacing.base)
    .background(Color.MeetPR.bgBase)
  }
}

extension ActiveCoachContext {
  init(bindRequest request: BindRequest) {
    self.init(
      coachID: request.coachId,
      coachDisplayName: request.coachDisplayName ?? StudentStrings.localized(.bindGateView004)
    )
  }
}

private struct PendingPoll: Equatable {
  let requestID: UUID?
  let isActive: Bool
}

@available(iOS 17.0, macOS 14.0, *)
private struct GateLogoutButton: View {
  let viewModel: BindGateViewModel
  let onLogout: @MainActor () async -> Void

  var body: some View {
    Button {
      Task { await viewModel.requestLogout(onLogout) }
    } label: {
      Label(
        viewModel.isLoggingOut
          ? StudentStrings.localized(.bindGateView005) : StudentStrings.localized(.bindGateView006),
        systemImage: "rectangle.portrait.and.arrow.right"
      )
      .font(Font.MeetPR.footnote)
    }
    .foregroundStyle(Color.MeetPR.textSecondary)
    .disabled(viewModel.isLoggingOut)
    .padding(.horizontal, MeetPRSpacing.base)
    .padding(.top, MeetPRSpacing.sm)
    .accessibilityLabel(StudentStrings.localized(.bindGateView007))
  }
}

/// Wraps PendingBindView with the async materials lookup (separate type so
/// the gate body stays readable).
@available(iOS 17.0, macOS 14.0, *)
private struct PendingBindStateView: View {
  let request: BindRequest
  let bind: any BindRepository
  let onboardingProfile: @Sendable () async -> OnboardingProfile?
  let notificationPermission: StudentNotificationPermissionActions
  let onCancelled: () -> Void
  let onStateMayHaveChanged: () async -> Void
  @State private var materials: PendingMaterialsSummary?

  var body: some View {
    PendingBindView(
      request: request,
      materialsSummary: materials,
      bind: bind,
      notificationPermission: notificationPermission,
      onCancelled: onCancelled,
      onStateMayHaveChanged: onStateMayHaveChanged
    )
    .task {
      materials = PendingMaterialsSummary.from(profile: await onboardingProfile())
    }
  }
}
