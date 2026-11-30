import CoreModels
import Foundation

public actor TrainingLogCache {
  /// Foreground and cold-start set repositories share one writer for the default directory.
  public static let shared = TrainingLogCache()
  private var removedIDs: [UUID: Set<UUID>] = [:]
  private let store: JSONFileCache<[StudentSetLog]>

  public init(directory: URL? = nil) {
    store = JSONFileCache(directory: directory)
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

  /// A deleted set may exist in several overlapping date ranges. Also reject late fetches
  /// that began before deletion and try to write the old snapshot back into a range.
  public func removeLog(id: UUID, studentID: UUID) async throws {
    removedIDs[studentID, default: []].insert(id)
    try await store.updateValues(fileNamePrefix: "student-\(studentID.uuidString)-sets-") { logs in
      guard logs.contains(where: { $0.id == id }) else { return nil }
      return logs.filter { $0.id != id }
    }
  }

  private func fileName(studentID: UUID, from: String, endDate: String) -> String {
    "student-\(studentID.uuidString)-sets-\(from)-\(endDate).json"
  }
}
