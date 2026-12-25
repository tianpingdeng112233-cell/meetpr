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

  public func upsertAddedLog(_ log: StudentAddedSetLog) {
    guard removedIDs[log.studentID]?.contains(log.id) != true else { return }
    _ = merge(for: log.studentID) { $0 + [(log, sequence)] }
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
      let day: String
      let index: Int
    }
    var ids = Set<UUID>()
    var slots = Set<Slot>()
    return rows.reversed().filter { log, _ in
      let slot = Slot(exercise: log.exerciseID, day: log.trainingDate, index: log.setIndex)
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
