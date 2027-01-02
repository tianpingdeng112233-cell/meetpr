import CoreModels
import Foundation

struct VideoSetInfo: Equatable, Sendable {
  let weightKg: Double?
  let weightText: String
  let reps: Int
  let setType: SetType
  let rpe: Double?
  let rpeText: String?
  let displaySetNumber: Int

  init(log: StudentSetLog, exercise: StudentPlanExercise? = nil, videoFlag: Bool? = nil) {
    weightKg = log.weightKg.map { NSDecimalNumber(decimal: $0).doubleValue }
    weightText = log.weightKg.map(Self.decimalText) ?? "—"
    setType = log.setType(in: exercise, videoFlag: videoFlag)
    reps = log.reps
    rpe = log.rpe.map { NSDecimalNumber(decimal: $0).doubleValue }
    rpeText = log.rpe.map(Self.decimalText)
    displaySetNumber = log.setIndex + 1
  }

  static func resolve(
    setLogID: UUID?,
    from logs: [StudentSetLog], exercise: StudentPlanExercise? = nil, videoFlag: Bool? = nil
  ) -> VideoSetInfo? {
    guard let setLogID, let log = logs.first(where: { $0.id == setLogID }) else {
      return nil
    }
    return VideoSetInfo(log: log, exercise: exercise, videoFlag: videoFlag)
  }

  private static func decimalText(_ value: Decimal) -> String {
    value.formatted(
      .number
        .grouping(.never)
        .precision(.fractionLength(0...1))
        .locale(Locale(identifier: "en_US_POSIX"))
    )
  }
}
