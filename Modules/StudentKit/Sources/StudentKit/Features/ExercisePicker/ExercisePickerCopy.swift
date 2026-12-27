import CoreModels
import Foundation

enum ExercisePickerCopy: String, Sendable {
  case filter, count, frequent, all, secLifts, secLower, secPush, secPull, secCore
  case timesDone, none, tellUs, noneFiltered, clearFilter, reset, done, equipment
  case allEquipment, pattern, allPatterns, show, elsewhere, added, join, joinEmpty, unavailableToday

  var text: String { Self.localized(rawValue) }

  func counted(_ count: Int) -> String {
    let singular = count == 1 && InterfaceLanguage(locale: .current) == .english
    let key = singular && self != .elsewhere ? rawValue + ".one" : rawValue
    return Self.localized(key).replacing("{n}", with: String(count))
  }

  static func localized(_ name: String) -> String {
    String(localized: String.LocalizationValue(stringLiteral: "picker." + name), bundle: .module)
  }
}

extension ExerciseCategory {
  var title: String {
    switch self {
    case .all: ExercisePickerCopy.all.text
    case .frequent: ExercisePickerCopy.frequent.text
    case .lift(.squat): "S " + StudentExerciseTag.squat.title
    case .lift(.bench): "B " + StudentExerciseTag.bench.title
    case .lift(.deadlift): "D " + StudentExerciseTag.deadlift.title
    case .muscle(let muscle):
      switch muscle {
      case .grip, .hipFlexor, .tibialis, .mobility, .cardio:
        ExercisePickerCopy.localized(muscle.rawValue)
      default: StudentExerciseTag.tag(for: muscle)?.title ?? ""
      }
    }
  }
}
