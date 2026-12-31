import CoreModels
import Foundation

public actor TrainingLogCache {
  /// Foreground and cold-start set repositories share one writer for the default directory.
  public static let shared = TrainingLogCache(
    directory: URL.documentsDirectory.appending(path: "MeetPRNetworkingCache"))
  private var removedIDs: [UUID: Set<UUID>] = [:]
  private let directory: URL
  private let store: JSONFileCache<[StudentSetLog]>
  private typealias Ledger = [(log: StudentAddedSetLog, written: Int)]
  private var sequence = 0
  private var added: [UUID: Ledger] = [:]
  /// Changes made while the file could not be read. They join the ledger once it can.
  private var unread: [UUID: Ledger] = [:]

  public init(directory: URL) {
    self.directory = directory
    store = JSONFileCache(directory: directory)
  }

  public func save(
    logs: [StudentSetLog], studentID: UUID, from: String, endDate: String
  ) async throws {
    try await store.save(
      logs.filter { removedIDs[studentID]?.contains($0.id) != true },
      fileName: fileName(studentID: studentID, from: from, endDate: endDate)
    )
  }

  public func loadLogs(studentID: UUID, from: String, endDate: String) async -> [StudentSetLog]? {
    await store.load(fileName: fileName(studentID: studentID, from: from, endDate: endDate))
  }

  /// Fixed-width UTC dates sort in calendar order. Never widen the start as history does.
  public func loadEarlierPlanLogs(studentID: UUID, from: String, endDate: String)
    -> [StudentSetLog]?
  {
    let prefix = "student-\(studentID.uuidString)-sets-\(from)-"
    let limit = fileName(studentID: studentID, from: from, endDate: endDate)
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path),
      let name = names.filter({
        $0.hasPrefix(prefix) && $0.hasSuffix(".json") && $0.count == limit.count
          && $0 > prefix + from + ".json" && $0 < limit
      }).max()
    else { return nil }
    // JSONFileCache.load deletes unreadable files. An older snapshot is strictly read-only.
    guard let data = try? Data(contentsOf: directory.appending(path: name)) else { return nil }
    return try? MeetPRCodec.decoder.decode([StudentSetLog].self, from: data)
  }

  /// The workout and calendar screens refresh independent full ledgers.
  /// A newer workout write can supersede even an exact calendar cache hit.
  public func loadLatestHistory(studentID: UUID, from: String, endDate: String) async
    -> [StudentSetLog]?
  {
    let starts = from == "2000-01-01" ? [from, "1970-01-01"] : [from]
    let prefixes = starts.map { "student-\(studentID.uuidString)-sets-\($0)-" }
    let keys: Set<URLResourceKey> = [.contentModificationDateKey]
    guard
      let files = try? FileManager.default.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: Array(keys))
    else { return nil }
    let candidates = files.compactMap { url -> (name: String, modified: Date)? in
      let name = url.lastPathComponent
      guard let prefix = prefixes.first(where: { name.hasPrefix($0) }),
        name.hasSuffix(".json"), name <= prefix + endDate + ".json",
        let date = try? url.resourceValues(forKeys: keys).contentModificationDate
      else { return nil }
      return (name, date)
    }
    for file in candidates.sorted(by: { $0.modified > $1.modified }) {
      if let logs = await store.load(fileName: file.name) { return logs }
    }
    return nil
  }

  /// Writes carry the last issued sequence, so only smaller values predate this request.
  public func beginAddedSnapshot() -> Int {
    sequence += 1
    return sequence
  }

  public func saveAddedLogs(
    _ logs: [StudentAddedSetLog], studentID: UUID, days: Range<String>, started: Int
  ) -> [StudentAddedSetLog] {
    let incoming = active(logs, for: studentID).map { ($0, started) }
    let rows = merge(for: studentID) { current in
      let outside = current.filter { $0.written < started && !days.contains($0.log.trainingDate) }
      return outside + incoming + current.filter { $0.written >= started }
    }
    return active(rows.map(\.log), for: studentID).filter { days.contains($0.trainingDate) }
  }

  @discardableResult
  public func upsertAddedLog(_ log: StudentAddedSetLog, replacing previousID: UUID? = nil)
    -> StudentAddedSetLog
  {
    guard removedIDs[log.studentID]?.contains(log.id) != true else { return log }
    // POST returns only an ID and timestamp. Keep the last GET's day identity on edits.
    var saved = log
    _ = merge(for: log.studentID) { rows in
      if let old = rows.last(where: { $0.log.id == log.id || $0.log.id == previousID })?.log {
        saved = StudentAddedSetLog(
          id: log.id, studentID: log.studentID, planDayID: log.planDayID ?? old.planDayID,
          exerciseID: log.exerciseID, setIndex: log.setIndex, loggedAt: log.loggedAt,
          planDayNumber: log.planDayNumber ?? old.planDayNumber,
          planWeekNumber: log.planWeekNumber ?? old.planWeekNumber,
          planSessionID: log.planSessionID ?? old.planSessionID, loggedDate: log.loggedDate,
          weightKg: log.weightKg, reps: log.reps, rpe: log.rpe, actualRIR: log.actualRIR,
          coachRPE: log.coachRPE, completed: log.completed, failed: log.failed, assumed: log.assumed
        )
      }
      return rows.filter { $0.log.id != previousID } + [(saved, sequence)]
    }
    return saved
  }

  /// Throws while the file cannot be read. Part of a ledger would hand out used set numbers.
  public func loadAddedLogs(studentID: UUID, days: Range<String>) throws -> [StudentAddedSetLog] {
    try ledger(studentID).map(\.log).filter { days.contains($0.trainingDate) }
  }

  private func merge(for studentID: UUID, _ change: (Ledger) -> Ledger) -> Ledger {
    let readable = try? ledger(studentID)
    let rows = unique(change(readable ?? unread[studentID] ?? []))
    if readable == nil {
      unread[studentID] = rows
    } else {
      // Memory is already current, so a failed write only costs the copy for the next launch.
      try? save(rows, for: studentID)
    }
    return rows
  }

  /// Each ledger belongs to one student. Last write wins by server ID or by set slot.
  private func unique(_ rows: Ledger) -> Ledger {
    struct Slot: Hashable {
      let exercise: UUID
      let owner: UUID?
      let week: Int?
      let number: Int?
      let day: String
      let index: Int
    }
    var ids = Set<UUID>()
    var slots = Set<Slot>()
    return rows.reversed().filter { log, _ in
      let owner = log.planSessionID ?? log.planDayID
      let slot = Slot(
        exercise: log.exerciseID, owner: owner,
        week: owner == nil ? log.planWeekNumber : nil,
        number: owner == nil ? log.planDayNumber : nil,
        day: log.trainingDate, index: log.setIndex)
      return ids.insert(log.id).inserted && slots.insert(slot).inserted
    }.reversed()
  }

  private func ledger(_ studentID: UUID) throws -> Ledger {
    if let cached = added[studentID] { return cached }
    let saved: [StudentAddedSetLog]
    do {
      let data = try Data(contentsOf: addedFile(studentID))
      saved = try MeetPRCodec.decoder.decode([StudentAddedSetLog].self, from: data)
    } catch CocoaError.fileReadNoSuchFile {
      saved = []
    } catch is DecodingError {
      saved = []
    }
    let fetched = (unread.removeValue(forKey: studentID) ?? []).filter {
      removedIDs[studentID]?.contains($0.log.id) != true
    }
    let rows = unique(active(saved, for: studentID).map { ($0, 0) } + fetched)
    added[studentID] = rows
    return rows
  }

  private func save(_ rows: Ledger, for studentID: UUID) throws {
    added[studentID] = rows
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let data = try MeetPRCodec.encoder.encode(rows.map(\.log))
    try data.write(to: addedFile(studentID), options: .atomic)
  }

  /// Reject late responses even after removing the set from disk.
  public func removeLog(id: UUID, studentID: UUID) async throws {
    let rows = try? ledger(studentID)
    removedIDs[studentID, default: []].insert(id)
    if let rows, rows.contains(where: { $0.log.id == id }) {
      try? save(rows.filter { $0.log.id != id }, for: studentID)
    }
    try await store.updateValues(fileNamePrefix: "student-\(studentID.uuidString)-sets-") { logs in
      guard logs.contains(where: { $0.id == id }) else { return nil }
      return logs.filter { $0.id != id }
    }
  }

  private func fileName(studentID: UUID, from: String, endDate: String) -> String {
    "student-\(studentID.uuidString)-sets-\(from)-\(endDate).json"
  }

  private func active(_ logs: [StudentAddedSetLog], for studentID: UUID) -> [StudentAddedSetLog] {
    let removed = removedIDs[studentID] ?? []
    return logs.filter { $0.studentID == studentID && !removed.contains($0.id) }
  }

  private func addedFile(_ studentID: UUID) -> URL {
    directory.appending(path: "student-\(studentID)-added-sets.json")
  }
}

extension StudentAddedSetLog {
  fileprivate var trainingDate: String {
    loggedDate ?? WireFormatting.dateOnlyString(from: loggedAt)
  }
}
