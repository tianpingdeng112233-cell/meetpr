import CoreModels
import Foundation

public actor TrainingLogCache {
  /// Foreground and cold-start set repositories share one writer for the default directory.
  public static let shared = TrainingLogCache()
  private var removedIDs: [UUID: Set<UUID>] = [:]
  private let store: JSONFileCache<[StudentSetLog]>
  private let addedStore: JSONFileCache<[StudentAddedSetLog]>

  private init() {
    store = JSONFileCache()
    addedStore = JSONFileCache()
  }

  public init(directory: URL) {
    store = JSONFileCache(directory: directory)
    addedStore = JSONFileCache(directory: directory)
  }

  public func save(
    logs: [StudentSetLog],
    studentID: UUID,
    from: String,
    endDate: String
  ) async throws {
    try await store.save(
      logs.filter { removedIDs[studentID]?.contains($0.id) != true },
      fileName: fileName(studentID: studentID, from: from, endDate: endDate)
    )
  }

  public func loadLogs(studentID: UUID, from: String, endDate: String) async -> [StudentSetLog]? {
    await store.load(fileName: fileName(studentID: studentID, from: from, endDate: endDate))
  }

  /// A snapshot is authoritative only for its half-open training-day window.
  public func saveAddedLogs(
    _ logs: [StudentAddedSetLog], studentID: UUID, from: String, endDate: String
  ) async throws -> [StudentAddedSetLog] {
    let active = activeAddedLogs(logs, studentID: studentID)
    let incoming = Set(active.map(\.id))
    try await addedStore.update(fileName: addedFileName(studentID)) { saved in
      let retained = (saved ?? []).filter {
        !incoming.contains($0.id) && !(from..<endDate).contains($0.trainingDate)
      }
      return retained + active
    }
    // A deletion can start while the file actor is writing.
    return activeAddedLogs(active, studentID: studentID)
  }

  public func upsertAddedLog(_ log: StudentAddedSetLog) async throws {
    guard removedIDs[log.studentID]?.contains(log.id) != true else { return }
    try await addedStore.update(fileName: addedFileName(log.studentID)) { saved in
      (saved ?? []).filter { $0.id != log.id } + [log]
    }
  }

  public func loadAddedLogs(
    studentID: UUID, from: String, endDate: String
  ) async -> [StudentAddedSetLog] {
    let saved = await addedStore.load(fileName: addedFileName(studentID)) ?? []
    return activeAddedLogs(saved, studentID: studentID).filter {
      (from..<endDate).contains($0.trainingDate)
    }
  }

  /// Reject late responses even after removing the set from disk.
  public func removeLog(id: UUID, studentID: UUID) async throws {
    removedIDs[studentID, default: []].insert(id)
    // An unreadable added file must not prevent eviction of a planned extra set.
    var addedError: Error?
    do {
      try await addedStore.update(fileName: addedFileName(studentID)) { logs in
        guard let logs, logs.contains(where: { $0.id == id }) else { return nil }
        return logs.filter { $0.id != id }
      }
    } catch {
      addedError = error
    }
    try await store.updateValues(fileNamePrefix: "student-\(studentID.uuidString)-sets-") { logs in
      guard logs.contains(where: { $0.id == id }) else { return nil }
      return logs.filter { $0.id != id }
    }
    if let addedError { throw addedError }
  }

  private func fileName(studentID: UUID, from: String, endDate: String) -> String {
    "student-\(studentID.uuidString)-sets-\(from)-\(endDate).json"
  }

  public func activeAddedLogs(
    _ logs: [StudentAddedSetLog], studentID: UUID
  ) -> [StudentAddedSetLog] {
    let removed = removedIDs[studentID] ?? []
    return logs.filter { $0.studentID == studentID && !removed.contains($0.id) }
  }

  private func addedFileName(_ studentID: UUID) -> String {
    "student-\(studentID.uuidString)-added-sets.json"
  }
}

extension StudentAddedSetLog {
  fileprivate var trainingDate: String {
    loggedDate ?? WireFormatting.dateOnlyString(from: loggedAt)
  }
}
