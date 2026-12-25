import Foundation

struct TrainingSetProgress: Equatable, Sendable {
  let done: Int
  let total: Int
  var remaining: Int { total - done }
  var fraction: CGFloat { total > 0 ? CGFloat(done) / CGFloat(total) : 0 }

  init(_ drafts: [TodayWorkoutSetRowDraft]) {
    let sets = drafts.filter(Self.isPrescribed)
    total = sets.count
    done = sets.filter { !$0.needsTrainingResult }.count
  }

  static func needsResult(filledBy: String?, assumed: Bool, completed: Bool, failed: Bool) -> Bool {
    filledBy == nil && (assumed || !(completed || failed))
  }

  static func isPrescribed(_ row: TodayWorkoutSetRowDraft) -> Bool {
    !row.isExtra && !row.isWarmup && !row.isStudentAdded
  }

  /// A zero-width range at the right edge denotes an opaque mask.
  static func fade(fraction: CGFloat, width: CGFloat) -> ClosedRange<CGFloat>? {
    guard width > 0, fraction > 0 else { return nil }
    guard fraction < 1 else { return width...width }
    let center = width * fraction
    return (center - 18)...(center + 18)
  }

  enum Segment: Equatable, Sendable {
    case complete, failed, current, upcoming
  }

  static func segments(_ drafts: [TodayWorkoutViewModel.SetRowDraft]) -> [Segment] {
    let drafts = drafts.filter(isPrescribed)
    let current = drafts.firstIndex { $0.needsTrainingResult }
    return drafts.enumerated().map { index, draft in
      if draft.needsTrainingResult { return index == current ? .current : .upcoming }
      return draft.failed ? .failed : .complete
    }
  }
}

extension TodayWorkoutPresentation {
  var setProgress: TrainingSetProgress {
    TrainingSetProgress(exercises.flatMap(\.rows).map(\.draft))
  }
}
