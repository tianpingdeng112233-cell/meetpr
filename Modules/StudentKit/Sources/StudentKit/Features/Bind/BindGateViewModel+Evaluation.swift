import CoreModels
import RepositoryContracts

extension BindGateViewModel {
  /// 2026-07-13 (David): the evaluation period is sealed for beta — accepted
  /// students route straight to the 5 tabs even when a legacy uncompleted
  /// period exists (defer ≠ delete; spec 033 code stays dormant). Flip to
  /// false to restore the spec 033 §11 evaluation sub-route below.
  private static let evaluationSealed = true

  /// Accepted → `.bound` while sealed (above). Unsealed behavior
  /// (spec 033 §11): a live (uncompleted) evaluation period shows the
  /// single-page state; no period / completed → the 5 tabs. A fetch failure
  /// must NOT fold into `.bound` — that would let an in-evaluation student
  /// through to the 5 tabs on a network blip (Codex review P1) — so it
  /// lands on the full-screen retry like the `mine` fetch above.
  func boundState(for request: BindRequest) async -> BindGateState {
    if Self.evaluationSealed {
      return .bound(request)
    }
    guard !request.skipEvaluation, let evaluations else {
      return .bound(request)
    }
    let evaluation: EvaluationPeriod?
    do {
      evaluation = try await evaluations.fetchMyEvaluation()
    } catch {
      if error.isTaskCancellation { return state }
      return .failed
    }
    guard let evaluation, evaluation.completedAt == nil else {
      return .bound(request)
    }
    return .evaluationActive(request, evaluation)
  }
}
