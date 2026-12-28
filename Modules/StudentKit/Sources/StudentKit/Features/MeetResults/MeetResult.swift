import CoreModels
import Foundation

extension MeetEvent {
  var lifts: [LiftFamily] {
    switch self {
    case .threeLift: LiftFamily.allCases
    case .bench: [.bench]
    case .deadlift: [.deadlift]
    }
  }
}

enum MeetEquipment: String, Codable, Sendable { case raw, equipped }
enum MeetEntryMode: String, Codable, Sendable { case best, attempts }

struct MeetAttempt: Codable, Sendable, Hashable {
  let lift: LiftFamily
  let attemptNo: Int
  var weightKg: String?
  var lights: String?
  var good: Bool?

  func encode(to encoder: Encoder) throws {
    var fields = encoder.container(keyedBy: CodingKeys.self)
    try fields.encode(lift, forKey: .lift)
    try fields.encode(attemptNo, forKey: .attemptNo)
    try fields.encode(weightKg, forKey: .weightKg)
    try fields.encodeIfPresent(lights, forKey: .lights)
    try fields.encodeIfPresent(good, forKey: .good)
  }

  var successful: Bool {
    guard weightKg != nil else { return false }
    return lights.map { $0.filter { $0 == "w" }.count >= 2 } ?? (good == true)
  }
}

struct MeetTarget: Decodable, Hashable, Sendable {
  let competitionDate: String
  let targetWeightClass: String?
  let recorded: Bool
  var event: MeetEvent?
  var meetEvent: MeetEvent { event ?? .threeLift }
}

struct MeetResultList: Decodable, Sendable {
  var items: [MeetResultSummary]
  var target: MeetTarget?
  var events: [String]?
  var supportsEvents: Bool { events != nil }

  var best: MeetResultSummary? { best(for: .threeLift) }

  var highlights: [MeetResultSummary] {
    if let best { return [best] }
    return [best(for: .bench), best(for: .deadlift)].compactMap { $0 }
  }

  var recordIDs: Set<UUID> {
    Set(MeetEvent.allCases.compactMap { best(for: $0)?.id })
  }

  private func best(for event: MeetEvent) -> MeetResultSummary? {
    items.lazy.compactMap { meet -> (meet: MeetResultSummary, total: Double)? in
      guard meet.meetEvent == event, let total = meet.resultWeight.flatMap(Double.init),
        total.isFinite
      else { return nil }
      return (meet, total)
    }.max { lhs, rhs in
      if lhs.meet.equipment != rhs.meet.equipment { return rhs.meet.equipment == .raw }
      if lhs.total != rhs.total { return lhs.total < rhs.total }
      return lhs.meet.meetDate > rhs.meet.meetDate
    }?.meet
  }
}

extension MeetResultList {
  init(from decoder: Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    events = try fields.decodeIfPresent([String].self, forKey: .events)
    items = try fields.decode([MeetResultSummary].self, forKey: .items)
    target = try fields.decodeIfPresent(MeetTarget.self, forKey: .target)
    if !supportsEvents {
      target?.event = nil
      for index in items.indices { items[index].event = nil }
    }
  }

  private enum CodingKeys: CodingKey { case events, items, target }
}

struct MeetResultSummary: Decodable, Identifiable, Hashable, Sendable {
  let id: UUID
  let name: String
  let meetDate: String
  let federation: String
  let weightClass: String
  let equipment: MeetEquipment
  let place: Int?
  let entryMode: MeetEntryMode
  let squatBestKg: String?
  let benchBestKg: String?
  let deadliftBestKg: String?
  let totalKg: String?
  let glPoints: String?
  let isTotalPr: Bool
  var event: MeetEvent?
  var resultKg: String?
  var resultGl: String?

  var meetEvent: MeetEvent { event ?? .threeLift }
  var resultWeight: String? { meetEvent == .threeLift ? totalKg : resultKg }
  var points: String? {
    switch meetEvent {
    case .threeLift: glPoints
    case .bench: resultGl
    case .deadlift: nil
    }
  }

  func best(_ lift: LiftFamily) -> String? {
    switch lift {
    case .squat: squatBestKg
    case .bench: benchBestKg
    case .deadlift: deadliftBestKg
    }
  }
}

struct MeetRecords: Decodable, Hashable, Sendable {
  let total: Bool
  let squat: Bool
  let bench: Bool
  let deadlift: Bool

  var lifts: [LiftFamily] {
    var results: [LiftFamily] = []
    if squat { results.append(.squat) }
    if bench { results.append(.bench) }
    if deadlift { results.append(.deadlift) }
    return results
  }
}

struct MeetResultDetail: Decodable, Hashable, Sendable {
  let summary: MeetResultSummary
  let bodyweightKg: String
  let lightsRecorded: Bool
  let fromTarget: Bool
  let attempts: [MeetAttempt]
  let records: MeetRecords
  let previousTotalDeltaKg: String?
  let resultRecord: Bool?
  let previousResultDeltaKg: String?

  var isRecord: Bool {
    summary.meetEvent == .threeLift ? records.total : resultRecord == true
  }

  var previousDelta: String? {
    summary.meetEvent == .threeLift ? previousTotalDeltaKg : previousResultDeltaKg
  }

  enum CodingKeys: CodingKey {
    case bodyweightKg, lightsRecorded, fromTarget, attempts, records, previousTotalDeltaKg
    case resultRecord, previousResultDeltaKg
  }

  init(from decoder: Decoder) throws {
    summary = try MeetResultSummary(from: decoder)
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    bodyweightKg = try fields.decode(String.self, forKey: .bodyweightKg)
    lightsRecorded = try fields.decode(Bool.self, forKey: .lightsRecorded)
    fromTarget = try fields.decode(Bool.self, forKey: .fromTarget)
    attempts = try fields.decode([MeetAttempt].self, forKey: .attempts)
    records = try fields.decode(MeetRecords.self, forKey: .records)
    previousTotalDeltaKg = try fields.decodeIfPresent(String.self, forKey: .previousTotalDeltaKg)
    resultRecord = try fields.decodeIfPresent(Bool.self, forKey: .resultRecord)
    previousResultDeltaKg = try fields.decodeIfPresent(String.self, forKey: .previousResultDeltaKg)
  }
}

struct MeetResultRequest: Encodable, Sendable {
  let name: String
  let meetDate: String
  let federation: String
  let weightClass: String
  let bodyweightKg: String
  let equipment: MeetEquipment
  let place: Int?
  let entryMode: MeetEntryMode
  let lightsRecorded: Bool
  let best: [String: String?]?
  let attempts: [MeetAttempt]
  let fromTarget: Bool
  let gender: String?
  let event: MeetEvent?

  enum CodingKeys: CodingKey {
    case name, meetDate, federation, weightClass, bodyweightKg, equipment, place
    case entryMode, lightsRecorded, best, attempts, fromTarget, gender, event
  }

  func encode(to encoder: Encoder) throws {
    var fields = encoder.container(keyedBy: CodingKeys.self)
    try fields.encode(name, forKey: .name)
    try fields.encode(meetDate, forKey: .meetDate)
    try fields.encode(federation, forKey: .federation)
    try fields.encode(weightClass, forKey: .weightClass)
    try fields.encode(bodyweightKg, forKey: .bodyweightKg)
    try fields.encode(equipment, forKey: .equipment)
    try fields.encode(place, forKey: .place)
    try fields.encode(entryMode, forKey: .entryMode)
    try fields.encode(lightsRecorded, forKey: .lightsRecorded)
    try fields.encode(best, forKey: .best)
    try fields.encode(attempts, forKey: .attempts)
    try fields.encode(fromTarget, forKey: .fromTarget)
    try fields.encode(gender, forKey: .gender)
    try fields.encodeIfPresent(event, forKey: .event)
  }
}

protocol MeetResultRepository: Sendable {
  func meetResults() async throws -> MeetResultList
  func meetResult(id: UUID) async throws -> MeetResultDetail
  func saveMeet(_ request: MeetResultRequest, id: UUID?) async throws -> MeetResultDetail
}
