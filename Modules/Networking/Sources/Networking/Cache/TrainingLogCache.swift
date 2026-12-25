import CoreModels
import Foundation

public actor TrainingLogCache {
  /// Foreground and cold-start set repositories share one writer for the default directory.
  public static let shared = TrainingLogCache()
  private var removedIDs: [UUID: Set<UUID>] = [:]
  private let store: JSONFileCache<[StudentSetLog]>
  private let addedStore: JSONFileCache<[StudentAddedSetLog]>

  public init(directory: URL? = nil) {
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

  /// Keep the planned-only array intact. Return the rows that can still be shown after deletion.
  public func saveAddedLogs(
    _ logs: [StudentAddedSetLog], studentID: UUID, from: String, endDate: String
  ) async throws -> [StudentAddedSetLog] {
    let active = activeAddedLogs(logs, studentID: studentID)
    try await addedStore.save(
      active, fileName: addedFileName(studentID: studentID, from: from, endDate: endDate))
    // A deletion can start while the file actor is writing.
    return activeAddedLogs(active, studentID: studentID)
  }

  public func loadAddedLogs(
    studentID: UUID, from: String, endDate: String, including recent: [StudentAddedSetLog]
  ) async -> [StudentAddedSetLog] {
    let saved =
      await addedStore.load(
        fileName: addedFileName(studentID: studentID, from: from, endDate: endDate)) ?? []
    // An in-memory write wins over its disk snapshot, but either repository may have deleted it.
    var seen = removedIDs[studentID] ?? []
    var result = recent.filter { seen.insert($0.id).inserted }
    for log in saved where seen.insert(log.id).inserted { result.append(log) }
    return result
  }

  /// A deleted set may exist in several overlapping date ranges. Also reject late fetches
  /// that began before deletion and try to write the old snapshot back into a range.
  public func removeLog(id: UUID, studentID: UUID) async throws {
    removedIDs[studentID, default: []].insert(id)
    try await addedStore.updateValues(fileNamePrefix: addedPrefix(studentID)) { logs in
      guard logs.contains(where: { $0.id == id }) else { return nil }
      return logs.filter { $0.id != id }
    }
    try await store.updateValues(fileNamePrefix: "student-\(studentID.uuidString)-sets-") { logs in
      guard logs.contains(where: { $0.id == id }) else { return nil }
      return logs.filter { $0.id != id }
    }
  }

  private func fileName(studentID: UUID, from: String, endDate: String) -> String {
    "student-\(studentID.uuidString)-sets-\(from)-\(endDate).json"
  }

  private func activeAddedLogs(
    _ logs: [StudentAddedSetLog], studentID: UUID
  ) -> [StudentAddedSetLog] {
    guard let removed = removedIDs[studentID] else { return logs }
    return logs.filter { !removed.contains($0.id) }
  }

  private func addedFileName(studentID: UUID, from: String, endDate: String) -> String {
    "\(addedPrefix(studentID))\(from)-\(endDate).json"
  }

  private func addedPrefix(_ studentID: UUID) -> String {
    "student-\(studentID.uuidString)-added-sets-"
  }
}
