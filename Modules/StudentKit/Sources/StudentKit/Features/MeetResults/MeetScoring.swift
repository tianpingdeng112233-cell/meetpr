import CoreModels
import Foundation

enum MeetScoring {
  static func best(_ attempts: [MeetAttempt]) -> [LiftFamily: Double] {
    var best: [LiftFamily: Double] = [:]
    for attempt in attempts where attempt.successful {
      if let kilograms = attempt.weightKg.flatMap(Double.init) {
        best[attempt.lift] = max(best[attempt.lift] ?? 0, kilograms)
      }
    }
    return best
  }

  static func total(_ best: [LiftFamily: Double]) -> Double? {
    guard let squat = best[.squat], let bench = best[.bench], let deadlift = best[.deadlift] else {
      return nil
    }
    return squat + bench + deadlift
  }

  static func gl(
    total: Double?, bodyweight: Double?, gender: String?, equipment: MeetEquipment,
    event: MeetEvent = .threeLift
  )
    -> Double?
  {
    guard let total, let bodyweight, bodyweight > 0 else { return nil }
    guard let coefficients = coefficients(for: event, gender: gender, equipment: equipment) else {
      return nil
    }
    let denominator = coefficients.a - coefficients.b * exp(-coefficients.c * bodyweight)
    guard denominator != 0 else { return nil }
    return (total * 10_000 / denominator).rounded() / 100
  }

  // swiftlint:disable:next large_tuple
  private typealias Coefficients = (a: Double, b: Double, c: Double)

  // Published IPF GL coefficient triplets, in A/B/C order.
  private static func coefficients(for event: MeetEvent, gender: String?, equipment: MeetEquipment)
    -> Coefficients?
  {
    switch (event, gender, equipment) {
    case (.bench, "male", .raw): return (320.98041, 281.40258, 0.01008)
    case (.bench, "female", .raw): return (142.40398, 442.52671, 0.04724)
    case (.bench, "male", .equipped): return (381.22073, 733.79378, 0.02398)
    case (.bench, "female", .equipped): return (221.82209, 357.00377, 0.02937)
    case (.threeLift, "male", .raw): return (1199.72839, 1025.18162, 0.00921)
    case (.threeLift, "female", .raw): return (610.32796, 1045.59282, 0.03048)
    case (.threeLift, "male", .equipped): return (1236.25115, 1449.21864, 0.01644)
    case (.threeLift, "female", .equipped): return (758.63878, 949.31382, 0.02435)
    default: return nil
    }
  }
}
