import CoreModels
import Foundation

/// A display-only projection. Drafts carry the prescription, recorded values and prefill;
/// summarizing them never writes records or accepts a suggestion on the student's behalf.
struct AllDayExerciseSummary: Equatable, Sendable {
  struct Segment: Equatable, Sendable {
    var reps: String
    var load: String
    var effort = "—"
    var intensityOnly = false
    var repsChanged = false
    var loadChanged = false
    var weightChanged = false
    var effortChanged = false
    var shortReps = false
    var hasWeightRange = false
    var hasEffortRange = false
  }
  let segments: [Segment]

  static func build(
    rows: [TodayWorkoutSetRowDraft], unit: UnitPreference = .kg,
    locale: Locale = .current, previousEffort: ActualEffortMode? = nil
  ) -> Self {
    let values = rows.filter { !$0.isWarmup }.map {
      segment($0, unit: unit, locale: locale, previousEffort: previousEffort)
    }
    var groups: [[Segment]] = []
    for value in values {
      if let last = groups.last?.first, last.reps == value.reps {
        groups[groups.count - 1].append(value)
      } else {
        groups.append([value])
      }
    }
    return Self(
      segments: groups.compactMap { group in
        guard var result = group.first else { return nil }
        result.reps = "\(group.count)×" + result.reps
        result.repsChanged = group.contains(where: \.repsChanged)
        result.loadChanged = group.contains(where: \.loadChanged)
        result.intensityOnly = group.allSatisfy(\.intensityOnly)
        result.weightChanged = group.contains(where: \.weightChanged)
        result.effortChanged = group.contains(where: \.effortChanged)
        let loads = group.map(\.load)
        let efforts = group.map(\.effort)
        // Align both columns by set. Compressing either column independently
        // would detach a repeated value from its corresponding range.
        if group.contains(where: \.hasWeightRange) && Set(loads).count > 1
          || group.contains(where: \.hasEffortRange) && Set(efforts).count > 1
        {
          result.load = loads.joined(separator: "\n")
          result.effort = efforts.joined(separator: "\n")
          return result
        }
        result.load = compressed(loads)
        if let prefix = ["RPE ", "RIR "].first(where: { prefix in
          efforts.contains(where: { $0.hasPrefix(prefix) })
            && efforts.allSatisfy { $0 == "—" || $0.hasPrefix(prefix) }
        }), Set(efforts).count > 1 {
          result.effort =
            prefix + efforts.map { $0 == "—" ? $0 : String($0.dropFirst(4)) }.joined(separator: "/")
        } else {
          result.effort = compressed(efforts)
        }
        return result
      })
  }

  private static func segment(
    _ row: TodayWorkoutSetRowDraft, unit: UnitPreference, locale: Locale,
    previousEffort: ActualEffortMode?
  ) -> Segment {
    let recorded = row.hasSavedRecord || row.completed || row.isStudentAdded || row.isExtra
    let count = recorded ? row.actualReps : row.prescribed.reps
    let short =
      recorded && !row.isStudentAdded && !row.isExtra
      && (count ?? 0) < (row.prescribed.reps ?? 0)
    var reps = count.map(String.init) ?? "—"
    if short {
      reps += "/" + String(row.prescribed.reps ?? 0)
    } else if !recorded, let maximum = row.prescribed.repsMax {
      reps += "–\(maximum)"
    }
    if !recorded, row.prescribed.setType == .amrap { reps += "+" }
    let load = load(row, recorded: recorded, unit: unit, locale: locale)
    let rowEffort = recorded ? actualEffort(row) : effort(row.prescribed)
    let text = load.intensityOnly && load.text == rowEffort ? "—" : load.text
    let weightChanged = recorded && row.differsFromTargetWeight
    let effortChanged = recorded && row.differsFromTargetEffort
    let hasEffortRange: Bool
    if case .rpeRange = row.prescribed.intensity {
      hasEffortRange = true
    } else {
      hasEffortRange = false
    }
    return Segment(
      reps: reps, load: text,
      effort: rowEffort ?? (row.emptyEffortMode(previous: previousEffort).label + " —"),
      intensityOnly: load.intensityOnly,
      repsChanged: recorded && count != row.prescribed.reps,
      loadChanged: weightChanged || effortChanged,
      weightChanged: weightChanged,
      effortChanged: effortChanged,
      shortReps: short, hasWeightRange: !recorded && row.prescribed.weightRange != nil,
      hasEffortRange: !recorded && hasEffortRange)
  }

  private static func actualEffort(_ row: TodayWorkoutSetRowDraft) -> String? {
    if let rir = row.actualRIR { return "RIR \(rir)" }
    return row.actualRPE.map { "RPE " + StudentFormatting.decimal($0) }
  }

  private static func effort(_ set: PrescribedSet) -> String? {
    switch set.intensity {
    case .percentage where !set.allowsWeightSuggestion:
      return StudentFormatting.percentageAnchorText(set)
    case .rpe(let value): return "RPE " + StudentFormatting.decimal(value)
    case .rir(let value): return "RIR \(value)"
    case .rpeRange(let low, let high):
      return "RPE \(StudentFormatting.decimal(low))–\(StudentFormatting.decimal(high))"
    default: return nil
    }
  }

  private static func load(
    _ row: TodayWorkoutSetRowDraft, recorded: Bool, unit: UnitPreference, locale: Locale
  ) -> (text: String, intensityOnly: Bool) {
    let set = row.prescribed
    func weight(_ value: Decimal?) -> String {
      value.map { UnitDisplay.weightText(kg: $0, unit: unit) } ?? "—"
    }
    if row.isBlankAddedRow {
      return (StudentStrings.localized(.allDayUnrecorded, locale: locale), false)
    }
    if recorded {
      if row.actualWeight == nil, let effort = actualEffort(row) { return (effort, true) }
      return (weight(row.actualWeight), false)
    }
    if set.isBodyweight {
      let name = StudentStrings.localized(.loadTypeBodyweight, locale: locale)
      return (name + (set.weightKg.map { "+" + weight($0) } ?? ""), false)
    }
    if set.loadMode == .freeWeight {
      return (StudentStrings.localized(.allDayFreeWeight, locale: locale), false)
    }
    if let range = set.weightRange {
      return (weight(range.lowerBound) + "–" + weight(range.upperBound), false)
    }
    if let prescribed = set.weightKg { return (weight(prescribed), false) }
    if case .percentage(let value) = set.intensity {
      let percentage = StudentFormatting.decimal(value) + "%"
      if let resolved = row.actualWeight {
        return (weight(resolved), false)
      }
      let suffix =
        set.effectivePercentageAnchor == .topSet
        ? " " + StudentStrings.localized(.allDayTopSet, locale: locale) : ""
      return (percentage + suffix, true)
    }
    if let effort = effort(set) { return (effort, true) }
    return ("—", false)
  }

  private static func compressed(_ values: [String]) -> String {
    guard let first = values.first else { return "—" }
    if values.allSatisfy({ $0 == first }) { return first }
    var runs: [(String, Int)] = []
    for value in values {
      if runs.last?.0 == value { runs[runs.count - 1].1 += 1 } else { runs.append((value, 1)) }
    }
    return runs.map { $0.0 + ($0.1 > 1 ? "×\($0.1)" : "") }.joined(separator: " / ")
  }
}

extension TodayWorkoutSetRowDraft {
  var hasRecordedResult: Bool { completed || failed || hasSavedRecord }

  var differsFromTargetWeight: Bool {
    if let range = prescribed.weightRange {
      return actualWeight.map { !range.contains($0) } ?? hasRecordedResult
    }
    return actualWeight != allDayComparisonWeight
  }

  var differsFromTargetEffort: Bool {
    switch prescribed.intensity {
    case .rir(let target):
      return actualRIR != target || actualRPE != nil
    case .rpeRange(let low, let high):
      guard let actualRPE else { return actualRIR != nil || hasRecordedResult }
      return actualRIR != nil || actualRPE < low || actualRPE > high
    default:
      return actualRPE != prescribed.rpe || actualRIR != nil
    }
  }

  func rangeLabel(unit: UnitPreference) -> String? {
    guard let range = prescribed.weightRange else { return nil }
    return UnitDisplay.weightText(kg: range.lowerBound, unit: unit) + "–"
      + UnitDisplay.weightText(kg: range.upperBound, unit: unit)
  }
}
