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
    var showsFailureCapsule = false
    var setCount = 1
    mutating func groupSets(_ count: Int) {
      setCount = count
      reps = "\(count)×" + reps
    }
    var repsChanged = false
    var loadChanged = false
    var weightChanged = false
    var effortChanged = false
    var shortReps = false
    var hasWeightRange = false
    var hasEffortRange = false
    var isDrop = false
    var unresolvedDrop: Decimal?
    var bodyweightLoads: [Decimal] = []

    var displayLoad: String {
      let compact = load.replacing(" / ", with: "/")
      return bodyweightLoads.isEmpty ? compact : compact.replacing("/", with: "/\u{200B}")
    }
  }
  let segments: [Segment]

  static func build(
    rows: [TodayWorkoutSetRowDraft], unit: UnitPreference = .kg,
    locale: Locale = Bundle.module.preferredLocalizations.first.map(Locale.init(identifier:))
      ?? .current,
    previousEffort: ActualEffortMode? = nil
  ) -> Self {
    let visible = rows.filter { !$0.isWarmup && !$0.isBlankFailureExtra }
    let allBodyweight = visible.allSatisfy { $0.displaysBodyweight(in: visible) }
    let segmented =
      visible.contains { $0.prescribed.tracksAutomaticWeight }
      || (visible.contains { $0.prescribed.referencesTopSet }
        && visible.contains { !$0.prescribed.referencesTopSet && !$0.isExtra })
    var groups: [[Segment]] = []
    var previous: PrescribedSet?
    for row in visible {
      let value = segment(row, in: visible, unit: unit, locale: locale, effort: previousEffort)
      defer { previous = row.prescribed }
      if let last = groups.last?.first, last.reps == value.reps,
        !segmented || samePrescription(previous, row.prescribed)
      {
        groups[groups.count - 1].append(value)
      } else {
        groups.append([value])
      }
    }
    return Self(
      segments: groups.compactMap { group in
        guard var result = group.first else { return nil }
        result.groupSets(group.count)
        result.repsChanged = group.contains(where: \.repsChanged)
        result.loadChanged = group.contains(where: \.loadChanged)
        result.intensityOnly = group.allSatisfy(\.intensityOnly)
        result.weightChanged = group.contains(where: \.weightChanged)
        result.effortChanged = group.contains(where: \.effortChanged)
        result.bodyweightLoads = group.flatMap(\.bodyweightLoads)
        let efforts = group.map(\.effort)
        let stacked = needsAlignedRows(group, efforts: efforts)
        result.load = groupedLoad(
          group, bodyweight: allBodyweight ? result.bodyweightLoads : nil,
          stacked: stacked, unit: unit, locale: locale)
        if stacked {
          result.effort = efforts.joined(separator: "\n")
          return result
        }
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
      }
    ).combiningExtraLoads(in: visible, unit: unit, locale: locale)
  }

  // Keep the rep and effort rows even when the exercise has just one bodyweight summary.
  private func combiningExtraLoads(
    in rows: [TodayWorkoutSetRowDraft], unit: UnitPreference, locale: Locale
  ) -> Self {
    guard segments.count > 1, rows.contains(where: \.isExtra) else { return self }
    let loads = segments.flatMap(\.bodyweightLoads)
    guard loads.count == rows.count else { return self }
    var combined = segments
    combined[0].load = Self.bodyweightText(loads, unit: unit, locale: locale)
    for index in combined.indices.dropFirst() { combined[index].load = "" }
    return Self(segments: combined)
  }

  // Keep the existing range and slash compression for plans without mixed top sets.
  // Different drops within one prescription share a row and list each value.
  private static func samePrescription(_ previous: PrescribedSet?, _ set: PrescribedSet) -> Bool {
    guard let previous else { return false }
    return previous.reps == set.reps && previous.repsMax == set.repsMax
      && previous.intensity == set.intensity && previous.loadMode == set.loadMode
      && previous.weightKg == set.weightKg && previous.weightRange == set.weightRange
      && previous.percentageAnchor == set.percentageAnchor && previous.pctLift == set.pctLift
      && previous.refRowKey == set.refRowKey && previous.refSetNumber == set.refSetNumber
      && (previous.topSetDropKg == nil) == (set.topSetDropKg == nil)
  }

  private static func segment(
    _ row: TodayWorkoutSetRowDraft, in rows: [TodayWorkoutSetRowDraft],
    unit: UnitPreference, locale: Locale, effort previousEffort: ActualEffortMode?
  ) -> Segment {
    let recorded = row.hasSavedRecord || row.completed || row.isStudentAdded || row.isExtra
    let pendingDrop =
      row.needsTrainingResult && row.actualWeight == nil ? row.prescribed.topSetDropKg : nil
    let failure = row.prescribed.isFailure
    let count = failure ? row.enteredReps : recorded ? row.actualReps : row.prescribed.reps
    let short =
      !failure && recorded && !row.isStudentAdded && !row.isExtra
      && (count ?? 0) < (row.prescribed.reps ?? 0)
    let empty = failure ? StudentStrings.localizedInLanguage(.loadTypeFailure, locale: locale) : "—"
    var reps = count.map(String.init) ?? empty
    if short {
      reps += "/" + String(row.prescribed.reps ?? 0)
    } else if !failure, !recorded, let maximum = row.prescribed.repsMax {
      reps += "–\(maximum)"
    }
    if !recorded, row.prescribed.setType == .amrap { reps += "+" }
    let pending =
      row.prescribed.hasExplicitAnchor
      ? row.pendingAnchorText(unit: unit, summary: true) : nil
    let added =
      row.displaysBodyweight(in: rows)
      ? ((recorded || row.failed ? row.actualWeight : row.prescribed.weightKg) ?? 0) : nil
    let load =
      added.map { (text: bodyweightText([$0], unit: unit, locale: locale), intensityOnly: false) }
      ?? pending.map { (text: $0, intensityOnly: false) }
      ?? load(row, recorded: recorded && pendingDrop == nil, unit: unit, locale: locale)
    let rowEffort = recorded ? actualEffort(row) : effort(row.prescribed)
    let text = load.intensityOnly && load.text == rowEffort ? "—" : load.text
    let weightChanged = added == nil && recorded && row.differsFromTargetWeight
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
      showsFailureCapsule: failure && count == nil,
      repsChanged: !failure && recorded && count != row.prescribed.reps,
      loadChanged: weightChanged || effortChanged,
      weightChanged: weightChanged,
      effortChanged: effortChanged,
      shortReps: short, hasWeightRange: !recorded && row.prescribed.weightRange != nil,
      hasEffortRange: !recorded && hasEffortRange,
      isDrop: row.prescribed.topSetDropKg != nil && row.prescribed.refRowKey == nil,
      unresolvedDrop: pendingDrop, bodyweightLoads: added.map { [$0] } ?? [])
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
    if set.loadMode == .freeWeight {
      let label = set.topSetDropKg.map { drop in
        row.actualWeight.map { weight($0) }
          ?? StudentFormatting.topSetDrop([drop], unit: unit, locale: locale)
      }
      return (label ?? StudentStrings.localized(.allDayFreeWeight, locale: locale), false)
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

  private static func bodyweightText(
    _ loads: [Decimal], unit: UnitPreference, locale: Locale
  ) -> String {
    let name = StudentStrings.localizedInLanguage(.bodyweightShort, locale: locale)
    let distinct = Set(loads).subtracting([0])
    guard !distinct.isEmpty else { return name }
    let values = distinct.count == 1 ? Array(distinct) : loads
    return name + "+"
      + values.map { UnitDisplay.weightText(kg: $0, unit: unit) }
      .joined(separator: "/")
  }

  // Keep ranges aligned with the corresponding actuals, except for the compact bodyweight load.
  private static func needsAlignedRows(_ group: [Segment], efforts: [String]) -> Bool {
    group.contains(where: \.hasWeightRange) && Set(group.map(\.load)).count > 1
      || group.contains(where: \.hasEffortRange) && Set(efforts).count > 1
  }

  private static func groupedLoad(
    _ group: [Segment], bodyweight: [Decimal]?, stacked: Bool, unit: UnitPreference, locale: Locale
  ) -> String {
    if let bodyweight { return bodyweightText(bodyweight, unit: unit, locale: locale) }
    let loads = group.map(\.load)
    if stacked { return loads.joined(separator: "\n") }
    guard group.first?.isDrop == true, Set(loads).count > 1 else { return compressed(loads) }
    let drops = group.compactMap(\.unresolvedDrop)
    if drops.count == group.count {
      return StudentFormatting.topSetDrop(drops, unit: unit, locale: locale)
    }
    return loads.joined(separator: "/")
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
  private var isPlannedWorkSet: Bool {
    !isExtra && !isStudentAdded && !isWarmup && prescribed.setType != .warmup
  }

  var isBodyweightWorkSet: Bool { isPlannedWorkSet && prescribed.isBodyweight }

  /// Extra sets have no prescription. Only the weight display follows the last planned work set.
  func displaysBodyweight(in rows: [Self]) -> Bool {
    guard isExtra else { return isBodyweightWorkSet }
    guard !isStudentAdded, !isWarmup, prescribed.setType != .warmup else { return false }
    let last = rows.lazy.filter {
      $0.planExerciseID == planExerciseID && $0.isPlannedWorkSet
    }.max { $0.prescribed.setIndex < $1.prescribed.setIndex }
    return last?.prescribed.isBodyweight == true
  }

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
