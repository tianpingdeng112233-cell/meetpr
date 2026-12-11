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

  static func gl(total: Double?, bodyweight: Double?, gender: String?, equipment: MeetEquipment)
    -> Double?
  {
    guard let total, let bodyweight, bodyweight > 0 else { return nil }
    // Published IPF GL coefficient triplets, in A/B/C order.
    let coefficients: (a: Double, b: Double, c: Double)  // swiftlint:disable:this large_tuple
    switch (gender, equipment) {
    case ("male", .raw): coefficients = (1199.72839, 1025.18162, 0.00921)
    case ("female", .raw): coefficients = (610.32796, 1045.59282, 0.03048)
    case ("male", .equipped): coefficients = (1236.25115, 1449.21864, 0.01644)
    case ("female", .equipped): coefficients = (758.63878, 949.31382, 0.02435)
    default: return nil
    }
    let denominator = coefficients.a - coefficients.b * exp(-coefficients.c * bodyweight)
    guard denominator != 0 else { return nil }
    return (total * 10_000 / denominator).rounded() / 100
  }
}
