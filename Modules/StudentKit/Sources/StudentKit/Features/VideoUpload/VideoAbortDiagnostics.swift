import Foundation

/// Companion to the legacy cleanup ID array. Losing diagnostic metadata must never lose an abort.
struct VideoAbortDiagnostics: Codable {
  struct Owner: Codable {
    let recordID: UUID
    let studentID: UUID
  }

  private var owners: [UUID: Owner] = [:]
  private var codes: [UUID: Set<String>] = [:]

  mutating func track(_ remoteID: UUID, recordID: UUID, studentID: UUID) {
    owners[remoteID] = Owner(recordID: recordID, studentID: studentID)
  }

  func student(for remoteID: UUID) -> UUID? { owners[remoteID]?.studentID }

  mutating func claim(_ code: String, remoteID: UUID, alreadyReported: Set<String>) -> Bool {
    let id = owners[remoteID]?.recordID ?? remoteID
    codes[id, default: []].formUnion(alreadyReported)
    return codes[id, default: []].insert(code).inserted
  }

  mutating func finish(_ remoteID: UUID) {
    if owners.removeValue(forKey: remoteID) == nil { codes[remoteID] = nil }
  }

  var idleRecordIDs: Set<UUID> {
    Set(codes.keys).subtracting(owners.values.map(\.recordID))
  }

  mutating func forget(_ recordID: UUID) { codes[recordID] = nil }
}
