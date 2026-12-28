import CoreModels
import Foundation

struct MeetResultDraft {
  var supportsEvents: Bool
  var event: MeetEvent
  var name = ""
  var date = Date()
  var federation = MeetFederation.ipf
  var weightClass = ""
  var bodyweight = ""
  var place = ""
  var equipment = MeetEquipment.raw
  var mode = MeetEntryMode.best
  var lightsRecorded = true
  var chosenGender: MeetSex?
  private let savedDetail: MeetResultDetail?
  let profileGender: String?
  let showsSaveHint: Bool
  let fromTarget: Bool
  var bestWeights: [LiftFamily: String] = [:]
  var noResult: Set<LiftFamily> = []
  var cells = LiftFamily.allCases.flatMap { lift in
    (1...3).map { MeetAttempt(lift: lift, attemptNo: $0, lights: "www", good: true) }
  }

  init(
    profileGender: String?, target: MeetTarget? = nil, detail: MeetResultDetail? = nil,
    supportsEvents: Bool = false
  ) {
    self.supportsEvents = supportsEvents
    self.event =
      supportsEvents ? (detail?.summary.meetEvent ?? target?.meetEvent ?? .threeLift) : .threeLift
    self.savedDetail = detail
    self.showsSaveHint = detail == nil
    self.profileGender = profileGender
    self.fromTarget = detail?.fromTarget ?? (target != nil)
    if let target {
      date = DateOnly.date(from: target.competitionDate) ?? date
      let parsed = MeetClass.parse(target.targetWeightClass ?? "")
      federation = parsed?.federation ?? federation
      weightClass = parsed?.weightClass ?? target.targetWeightClass ?? ""
    }
    guard let detail else { return }
    let summary = detail.summary
    name = summary.name
    date = DateOnly.date(from: summary.meetDate) ?? date
    federation = MeetFederation(rawValue: summary.federation) ?? federation
    weightClass = summary.weightClass
    bodyweight = Self.editText(detail.bodyweightKg)
    place = summary.place.map(String.init) ?? ""
    equipment = summary.equipment
    mode = summary.entryMode
    lightsRecorded = summary.entryMode == .best || detail.lightsRecorded
    for lift in event.lifts {
      if let weight = summary.best(lift) {
        bestWeights[lift] = Self.editText(weight)
      } else {
        noResult.insert(lift)
      }
    }
    for index in cells.indices {
      let cell = cells[index]
      if let saved = detail.attempts.first(where: {
        $0.lift == cell.lift && $0.attemptNo == cell.attemptNo
      }) {
        cells[index] = saved
        cells[index].weightKg = saved.weightKg.map(Self.editText)
        cells[index].good = saved.good ?? (saved.weightKg == nil || saved.successful)
        cells[index].lights = saved.lights ?? (cells[index].good == false ? "rrr" : "www")
      }
    }
  }

  var gender: String? { profileGender ?? chosenGender?.rawValue }
  var classes: [String] {
    if let gender, let sex = MeetSex(rawValue: gender) { return federation.classes(for: sex) }
    let levels = MeetSex.allCases.flatMap { federation.classes(for: $0) }
    return levels.reduce(into: []) { result, value in
      if !result.contains(value) { result.append(value) }
    }
  }

  func nextIndex(after index: Int) -> Int? {
    let next = index + 1
    guard cells.indices.contains(next), event.lifts.contains(cells[next].lift) else { return nil }
    return next
  }

  var attempts: [MeetAttempt] {
    cells.filter { event.lifts.contains($0.lift) }.map { cell in
      var attempt = cell
      if lightsRecorded { attempt.good = nil } else { attempt.lights = nil }
      return attempt
    }
  }

  var best: [LiftFamily: Double] {
    if mode == .attempts { return MeetScoring.best(attempts) }
    return bestWeights.filter { event.lifts.contains($0.key) && !noResult.contains($0.key) }
      .compactMapValues(Self.weight)
  }

  private static func editText(_ weight: String) -> String {
    guard weight.contains(".") else { return weight }
    var text = weight
    while text.last == "0" { text.removeLast() }
    if text.last == "." { text.removeLast() }
    return text
  }

  // Keep the saved spelling when the user only edited another field.
  private func requestText(_ text: String, original: String?) -> String {
    if let original, text == Self.editText(original) { return original }
    return text
  }

  static func normalized(_ text: String) -> String { text.replacing(",", with: ".") }

  static func weight(_ text: String) -> Double? {
    let value = normalized(text)
    guard value.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }),
      let number = Double(value), number > 0, number <= 600,
      (number * 2).rounded() == number * 2
    else { return nil }
    return number
  }

  var weighIn: Double? {
    let value = Self.normalized(bodyweight)
    let parts = value.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count <= 2, parts.first?.isEmpty == false,
      parts.allSatisfy({ $0.allSatisfy(\.isNumber) }),
      parts.count == 1 || parts[1].count <= 2,
      let kilograms = Double(value), kilograms > 0, kilograms < 1000
    else { return nil }
    return kilograms
  }

  var result: Double? {
    switch event {
    case .threeLift: MeetScoring.total(best)
    case .bench: best[.bench]
    case .deadlift: best[.deadlift]
    }
  }
  var points: Double? {
    MeetScoring.gl(
      total: result, bodyweight: weighIn, gender: gender, equipment: equipment, event: event)
  }

  private var requestAttempts: [MeetAttempt] {
    guard let savedDetail else { return attempts }
    return attempts.map { attempt in
      let original = savedDetail.attempts.first {
        $0.lift == attempt.lift && $0.attemptNo == attempt.attemptNo
      }
      var result = attempt
      result.weightKg = attempt.weightKg.map { requestText($0, original: original?.weightKg) }
      return result
    }
  }

  var request: MeetResultRequest? {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard supportsEvents || event == .threeLift, !trimmed.isEmpty, let gender,
      classes.contains(weightClass), weighIn != nil,
      DateOnly.string(from: date) <= DateOnly.string(from: Date()),
      place.isEmpty || (Int(place) ?? 0) > 0
    else { return nil }
    let bestValues: [String: String?]?
    if mode == .best {
      guard event.lifts.allSatisfy({ noResult.contains($0) || best[$0] != nil }) else {
        return nil
      }
      bestValues = Dictionary(
        uniqueKeysWithValues: event.lifts.map { lift in
          let weight = bestWeights[lift].map {
            Self.normalized(requestText($0, original: savedDetail?.summary.best(lift)))
          }
          return (lift.rawValue, noResult.contains(lift) ? nil : weight)
        })
    } else {
      guard attempts.allSatisfy({ $0.weightKg == nil || $0.weightKg.flatMap(Self.weight) != nil })
      else { return nil }
      bestValues = nil
    }
    return MeetResultRequest(
      name: trimmed, meetDate: DateOnly.string(from: date), federation: federation.rawValue,
      weightClass: weightClass,
      bodyweightKg: Self.normalized(requestText(bodyweight, original: savedDetail?.bodyweightKg)),
      equipment: equipment,
      place: Int(place), entryMode: mode, lightsRecorded: mode == .attempts && lightsRecorded,
      best: bestValues, attempts: mode == .attempts ? requestAttempts : [], fromTarget: fromTarget,
      gender: profileGender == nil ? gender : nil, event: supportsEvents ? event : nil)
  }
}
