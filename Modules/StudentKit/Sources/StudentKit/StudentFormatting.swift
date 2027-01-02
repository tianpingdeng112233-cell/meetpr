import CoreModels
import Foundation

struct PercentagePrescriptionPresentation: Equatable, Sendable {
  let weightPrimary: String
  let weightUnit: String?
  let weightSecondary: String?
  let isMuted: Bool
}

enum StudentFormatting {
  static func dayMonth(
    _ date: Date,
    locale: Locale = .current,
    timeZone: TimeZone = .current
  ) -> String {
    var style = Date.FormatStyle.dateTime.month(.abbreviated).day().locale(locale)
    style.timeZone = timeZone
    return date.formatted(style)
  }

  static func weekday(
    _ date: Date,
    locale: Locale = .current,
    timeZone: TimeZone = .current
  ) -> String {
    let width: Date.FormatStyle.Symbol.Weekday =
      InterfaceLanguage(locale: locale) == .traditionalChinese ? .abbreviated : .wide
    var style = Date.FormatStyle.dateTime.weekday(width).locale(locale)
    style.timeZone = timeZone
    return date.formatted(style)
  }

  static func time(
    _ date: Date,
    locale: Locale = .current,
    timeZone: TimeZone = .current
  ) -> String {
    var style = Date.FormatStyle.dateTime.hour().minute().locale(locale)
    style.timeZone = timeZone
    return date.formatted(style)
  }

  static func monthDay(
    _ date: Date,
    locale: Locale = .current,
    timeZone: TimeZone = .current
  ) -> String {
    dayMonth(date, locale: locale, timeZone: timeZone)
  }

  static func numericMonthDay(
    _ date: Date,
    locale: Locale = .current,
    timeZone: TimeZone = .current
  ) -> String {
    var style = Date.FormatStyle.dateTime
      .month(.defaultDigits)
      .day(.defaultDigits)
      .locale(locale)
    style.timeZone = timeZone
    return date.formatted(style)
  }

  /// Double weights (e1RM math output) formatted like `decimal(_:)`.
  static func kilograms(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...1)))
  }

  static func decimal(_ value: Decimal?) -> String {
    guard let value else {
      return "—"
    }
    return NSDecimalNumber(decimal: value).doubleValue.formatted(
      .number.precision(.fractionLength(0...1))
    )
  }

  static func prescribed(
    _ set: PrescribedSet,
    percentageOutcome: SetWeightSuggestionOutcome? = nil
  ) -> String {
    if let drop = set.topSetDropKg, set.usesAnchorWeight {
      if set.refRowKey != nil {
        return "−\(decimal(drop)) kg × \(loadTypeReps(set))" + inlineTarget(set)
      }
      return "\(topSetDrop([drop])) kg × \(loadTypeReps(set))" + inlineTarget(set)
    }
    if set.hasUnspecifiedLoad {
      let label = StudentStrings.localized(
        set.isBodyweight ? .loadTypeBodyweight : .loadTypeFreeWeight)
      let target = loadTypeIntensity(set).map { " · " + $0 } ?? ""
      return "\(label) × \(loadTypeReps(set))\(target)"
    }
    // Legacy rows (load_mode == null) keep the pre-072 string byte-for-byte;
    // only new-form rows get the six-form rendering (spec 072 §1.4).
    let reps = prescriptionReps(set)
    if set.isLegacyPrescription {
      return "\(decimal(set.weightKg))kg x \(reps)"
    }
    if let range = set.weightRange {
      let weight = intensityText(.weightRange(range.lowerBound, range.upperBound))
      return "\(weight) × \(reps)" + inlineTarget(set)
    }

    if set.allowsWeightSuggestion, case .percentage(let value) = set.intensity,
      let percentageOutcome
    {
      return "\(percentagePrescription(value, set: set, outcome: percentageOutcome)) × \(reps)"
    }

    if let weightKg = set.weightKg {
      return "\(weightDecimal(weightKg))kg × \(reps)" + inlineTarget(set)
    }

    if let intensity = set.intensity {
      return "\(intensityText(intensity)) × \(reps)"
    }
    return "× \(reps)"
  }

  static func loadTypeIntensity(_ set: PrescribedSet) -> String? {
    if set.isCanonicalBodyweight, let anchor = percentageAnchorText(set) { return anchor }
    return set.intensity.map(intensityText)
  }

  private static func prescriptionReps(_ set: PrescribedSet) -> String {
    if set.isFailure { return loadTypeReps(set) }
    guard let count = set.reps else { return "-" }
    guard let upper = set.repsMax else { return String(count) }
    return String(count) + (set.isLegacyPrescription ? "-" : "–") + String(upper)
  }

  static func loadTypeReps(_ set: PrescribedSet) -> String {
    guard !set.isFailure, let reps = set.reps, reps > 0 else {
      return StudentStrings.localized(.loadTypeFailure)
    }
    if let maximum = set.repsMax { return "\(reps)–\(maximum)" }
    return String(reps)
  }

  static func intensityText(_ intensity: PrescribedIntensity) -> String {
    switch intensity {
    case .percentage(let value):
      "\(decimal(value))%"
    case .rpe(let value):
      "RPE \(decimal(value))"
    case .rir(let value):
      "RIR \(value)"
    case .rpeRange(let low, let high):
      "RPE \(decimal(low))–\(decimal(high))"
    case .weightRange(let low, let high):
      "\(weightDecimal(low))–\(weightDecimal(high))kg"
    }
  }

  static func percentagePresentation(
    set: PrescribedSet,
    actualWeight: Decimal?,
    outcome: SetWeightSuggestionOutcome
  ) -> PercentagePrescriptionPresentation? {
    guard case .percentage(let value) = set.intensity else { return nil }
    let raw = "\(decimal(value))%"

    if let actualWeight {
      return PercentagePrescriptionPresentation(
        weightPrimary: weightDecimal(actualWeight),
        weightUnit: "kg",
        weightSecondary: percentageAnchorText(set, source: outcome.percentageSource),
        isMuted: false
      )
    }

    if let suggestion = outcome.suggestion,
      case .percentage(let source) = suggestion.basis
    {
      return PercentagePrescriptionPresentation(
        weightPrimary: StudentStrings.replacing(
          .todayWorkoutTypes019,
          values: [weightDecimal(suggestion.weightKg)]
        ),
        weightUnit: "kg",
        weightSecondary: percentageAnchorText(set, source: source),
        isMuted: false
      )
    }

    if set.refRowKey != nil {
      return PercentagePrescriptionPresentation(
        weightPrimary: raw, weightUnit: nil, weightSecondary: nil, isMuted: true)
    }
    if outcome.unavailableReason == .topSetNotCompleted {
      return PercentagePrescriptionPresentation(
        weightPrimary: "\(raw) × \(StudentStrings.localized(.todayWorkoutTypes029))",
        weightUnit: nil,
        weightSecondary: StudentStrings.localized(.todayWorkoutTypes026),
        isMuted: true
      )
    }

    return PercentagePrescriptionPresentation(
      weightPrimary: raw,
      weightUnit: nil,
      weightSecondary: nil,
      isMuted: true
    )
  }

  static func percentagePrescription(
    _ value: Decimal,
    set: PrescribedSet,
    outcome: SetWeightSuggestionOutcome
  ) -> String {
    let raw = "\(decimal(value))%"
    if let suggestion = outcome.suggestion,
      case .percentage(let source) = suggestion.basis,
      let anchorText = percentageAnchorText(set, source: source)
    {
      return StudentStrings.replacing(
        .todayWorkoutTypes017,
        values: [weightDecimal(suggestion.weightKg), anchorText]
      )
    }
    if set.refRowKey != nil { return raw }
    switch outcome.unavailableReason {
    case .topSetNotCompleted:
      guard let anchorText = percentageAnchorText(set) else { return raw }
      return StudentStrings.replacing(.todayWorkoutTypes018, values: [anchorText])
    case .missingRegisteredOneRM:
      return percentageAnchorText(set) ?? raw
    case .unsupportedPercentageExercise:
      return raw
    default:
      return raw
    }
  }

  private static func inlineTarget(_ set: PrescribedSet) -> String {
    guard let intensity = set.intensity else { return "" }
    if case .weightRange = intensity { return "" }
    return " @" + (percentageAnchorText(set) ?? inlineIntensity(intensity))
  }

  private static func inlineIntensity(_ intensity: PrescribedIntensity) -> String {
    switch intensity {
    case .percentage(let value):
      "\(decimal(value))%"
    case .rpe(let value):
      "RPE\(decimal(value))"
    case .rir(let value):
      "RIR\(value)"
    case .rpeRange(let low, let high):
      "RPE\(decimal(low))–\(decimal(high))"
    case .weightRange(let low, let high):
      "\(weightDecimal(low))–\(weightDecimal(high))kg"
    }
  }

  private static func weightDecimal(_ value: Decimal) -> String {
    NSDecimalNumber(decimal: value).doubleValue.formatted(
      .number.precision(.fractionLength(0...2))
    )
  }

}

extension StudentFormatting {
  /// A logged/achieved set line, e.g. "142.5kg × 5 @ RPE 7.5". Weight and RPE are
  /// dropped when absent (RPE-only or bodyweight work).
  static func result(
    weightKg: Decimal?, reps: Int, rpe: Decimal?, actualRIR: Int? = nil, setType: SetType = .working
  ) -> String {
    var line = ""
    if let weightKg {
      line += "\(decimal(weightKg))kg × "
    } else {
      line += "— × "
    }
    line += setType.enteredReps(reps).map(String.init) ?? StudentStrings.localized(.loadTypeFailure)
    if let actualRIR {
      line += " @ RIR \(actualRIR)"
    } else if let rpe {
      line += " @ RPE \(decimal(rpe))"
    }
    return line
  }

}

extension StudentFormatting {
  static func completedCount(
    for day: StudentPlanDay,
    logs: [StudentSetLog]
  ) -> (completed: Int, total: Int) {
    let total = day.exercises.reduce(0) { $0 + $1.prescribedSets.count }
    let planExerciseIDs = Set(day.exercises.map(\.id))
    let completed = logs.filter { log in
      planExerciseIDs.contains(log.planExerciseID) && log.completed && !log.assumed
        && day.exercises.contains { exercise in
          exercise.id == log.planExerciseID
            && exercise.prescribedSets.contains { $0.setIndex == log.setIndex }
        }
    }.count
    return (completed, total)
  }
}

extension StudentFormatting {
  static func percentageAnchorText(
    _ set: PrescribedSet,
    source: PctAnchorResolutionSource? = nil
  ) -> String? {
    guard case .percentage(let value) = set.intensity else { return nil }
    let percentage = decimal(value)
    if set.refRowKey != nil { return percentage + "%" }
    if let lift = set.pctLift {
      let metric = set.effectivePercentageAnchor == .e1RM ? "e1RM" : "1RM"
      return "\(percentage)% · \(lift.studentDisplayName) \(metric)"
    }
    return anchorText(percentage, source: source, prescribed: set.effectivePercentageAnchor)
  }

  private static func anchorText(
    _ percentage: String, source: PctAnchorResolutionSource?, prescribed: PercentageAnchor
  ) -> String {
    if let source {
      switch source {
      case .registeredOneRM, .fallbackToRegisteredOneRM:
        return StudentStrings.replacing(.todayWorkoutTypes014, values: [percentage])
      case .e1RM:
        return StudentStrings.replacing(.todayWorkoutTypes015, values: [percentage])
      case .topSet:
        return StudentStrings.replacing(.todayWorkoutTypes016, values: [percentage])
      case .unresolved:
        break
      }
    }
    switch prescribed {
    case .registeredOneRM:
      return StudentStrings.replacing(.todayWorkoutTypes014, values: [percentage])
    case .e1RM:
      return StudentStrings.replacing(.todayWorkoutTypes015, values: [percentage])
    case .topSet:
      return StudentStrings.replacing(.todayWorkoutTypes016, values: [percentage])
    }
  }

  static func topSetDrop(_ drops: [Decimal], unit: UnitPreference = .kg, locale: Locale = .current)
    -> String
  {
    let values = drops.map { "−" + UnitDisplay.weightText(kg: $0, unit: unit) }.joined(
      separator: "/")
    return StudentStrings.replacing(.topSetDrop, values: [values], locale: locale)
  }
}
