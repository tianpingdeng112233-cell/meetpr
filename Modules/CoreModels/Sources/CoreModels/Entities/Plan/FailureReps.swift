extension SetType {
  public var isFailure: Bool { self == .failed }

  /// Old clients recorded the prescription placeholder as an actual single.
  public func enteredReps(_ count: Int?) -> Int? {
    if isFailure, count == 0 || count == 1 { return nil }
    return count
  }

  public init(toFailure: Bool?) {
    self = toFailure == true ? .failed : .working
  }

  /// The server flag is only a fallback when no prescription covers this index.
  public static func resolved(
    at index: Int, in sets: [PrescribedSet], warmup: Bool = false, toFailure: Bool? = nil
  ) -> Self {
    if warmup { return .warmup }
    if let exact = sets.first(where: { $0.setIndex == index }) { return exact.setType }
    if let last = sets.max(by: { $0.setIndex < $1.setIndex }), index > last.setIndex {
      return last.setType
    }
    return Self(toFailure: toFailure)
  }
}

extension StudentPlanExercise {
  public func setType(at index: Int, warmup: Bool = false) -> SetType {
    .resolved(at: index, in: prescribedSets, warmup: warmup)
  }
}

extension StudentSetLog {
  public func setType(in exercise: StudentPlanExercise? = nil, videoFlag: Bool? = nil) -> SetType {
    .resolved(
      at: setIndex, in: exercise?.prescribedSets ?? [], warmup: isWarmup,
      toFailure: toFailure ?? videoFlag)
  }
}
