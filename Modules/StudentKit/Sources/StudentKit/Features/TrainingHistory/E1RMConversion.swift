import CoreModels
import Foundation

struct E1RMConversion {
  let weightKg: Double
  let reps: Int
  let effort: Double

  var row: Int { reps }
  var column: Double { effort }
  var percent: Double { E1RMCalculator.suggestedWeight(e1RM: 100, reps: reps, rpe: effort) ?? 0 }

  var estimateKg: Double? {
    guard weightKg.isFinite,
      let result = E1RMCalculator.calculate(weightKg: weightKg, reps: reps, rpe: effort),
      result.isFinite
    else { return nil }
    return result
  }
}
