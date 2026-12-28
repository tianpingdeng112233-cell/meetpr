import CoreModels
import Foundation

func selfText(
  _ key: String, _ values: [String: String] = [:], language: InterfaceLanguage = .current
) -> String {
  let bundle =
    Bundle.module.path(forResource: language.rawValue, ofType: "lproj")
    .flatMap(Bundle.init(path:)) ?? .module
  let text = bundle.localizedString(forKey: "student.selfTrain." + key, value: nil, table: nil)
  return values.reduce(text) { $0.replacing("{" + $1.key + "}", with: $1.value) }
}

func selfNumber(_ number: Double) -> String {
  number.formatted(
    .number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never).precision(
      .fractionLength(0...2)))
}

struct SelfStats: Sendable {
  let count: Int
  let reps: Int
  let failed: Int
  let volume: Double
  let average: Double?

  var averageText: String? {
    average?.formatted(
      .number.locale(Locale(identifier: "en_US_POSIX")).precision(.fractionLength(1)))
  }

  init(_ sets: [SelfSet]) {
    let rows = sets.filter { !$0.warmup && $0.completed != nil }
    count = rows.count
    reps = rows.reduce(0) { $0 + ($1.reps ?? 0) }
    failed = rows.filter(\.failed).count
    volume = rows.reduce(0) { $0 + Double($1.reps ?? 0) * ($1.weight ?? 0) }
    let effort = rows.compactMap(\.rpe)
    average = effort.isEmpty ? nil : effort.reduce(0, +) / Double(effort.count)
  }

  static func nameLimit(_ language: InterfaceLanguage = .current) -> Int {
    language == .english ? 24 : 12
  }

  static func name(_ moves: [Exercise], number: Int = 1, language: InterfaceLanguage = .current)
    -> String
  {
    func text(_ key: String, _ values: [String: String] = [:]) -> String {
      selfText(key, values, language: language)
    }
    let lifts = moves.compactMap(\.mainLiftFamily).reduce(into: [LiftFamily]()) {
      if !$0.contains($1) { $0.append($1) }
    }
    if lifts.count == 3 { return text("dayName.sbd") }
    if !lifts.isEmpty {
      let label = lifts.map { text("dayName." + $0.rawValue) }.joined(
        separator: language == .english ? " & " : "")
      return text("dayName.suffix", ["x": label])
    }
    if let first = moves.first {
      let category = ExerciseCategory.primary(first) ?? .muscle(.core)
      return text("dayName.suffix", ["x": category.dayTitle(language)])
    }
    return text("dayName.numbered", ["n": String(number)])
  }

  static func summary(_ sets: [SelfSet], language: InterfaceLanguage = .current) -> String {
    let move = SelfMove(id: UUID(), sets: sets)
    guard let top = move.top ?? move.working.first else {
      return selfText("review.onlyWarmup", language: language)
    }
    let same = move.working.allSatisfy { $0.weight == top.weight && $0.reps == top.reps }
    if !same && move.working.allSatisfy({ $0.weight == nil }) {
      return selfText("workout.sets", ["n": String(move.working.count)], language: language)
        + "　" + selfText("workout.bodyweight", language: language)
    }
    let key = same ? (top.weight == nil ? "bodySets" : "sameSets") : "mixedSets"
    return selfText(
      "workout." + key,
      [
        "n": String(move.working.count), "r": String(top.reps ?? 0),
        "w": selfNumber(top.weight ?? 0),
      ], language: language)
  }
}

extension ExerciseCategory {
  fileprivate func dayTitle(_ language: InterfaceLanguage) -> String {
    guard case .muscle(let muscle) = self,
      let path = Bundle.module.path(forResource: language.rawValue, ofType: "lproj"),
      let bundle = Bundle(path: path)
    else { return title }
    // The picker follows the UI locale. Explicit-language vectors use the same resources.
    let key: String
    switch muscle {
    case .grip, .hipFlexor, .tibialis, .mobility, .cardio:
      key = "picker." + muscle.rawValue
    default:
      guard let tag = StudentExerciseTag.tag(for: muscle) else { return title }
      key = "student.added.tag." + tag.rawValue
    }
    return bundle.localizedString(forKey: key, value: title, table: nil)
  }
}
