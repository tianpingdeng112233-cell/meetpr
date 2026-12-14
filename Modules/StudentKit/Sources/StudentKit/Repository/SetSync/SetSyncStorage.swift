import Foundation

@MainActor protocol SetSyncStorage {
  func read(account: UUID, name: String) throws -> Data?
  func write(_ data: Data, account: UUID, name: String) throws
}

@MainActor final class FileSetSyncStorage: SetSyncStorage {
  private let directory: URL

  init(directory: URL = URL.documentsDirectory.appending(path: "set_sync")) {
    self.directory = directory
  }

  func read(account: UUID, name: String) throws -> Data? {
    let url = file(account: account, name: name)
    guard FileManager.default.fileExists(atPath: url.path) else { return nil }
    return try Data(contentsOf: url)
  }

  func write(_ data: Data, account: UUID, name: String) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try data.write(to: file(account: account, name: name), options: .atomic)
  }

  private func file(account: UUID, name: String) -> URL {
    directory.appending(path: "\(account.uuidString)-\(name).json")
  }
}

@MainActor final class MemorySetSyncStorage: SetSyncStorage {
  private var values: [String: Data] = [:]

  func read(account: UUID, name: String) -> Data? { values["\(account)-\(name)"] }
  func write(_ data: Data, account: UUID, name: String) {
    values["\(account)-\(name)"] = data
  }
}

/// Keep the original atomic JSON array on disk, but only encode changed rows.
/// Cache entries include the full value so failed writes and later retries are safe.
struct SetQueueEncoder {
  private var fragments: [UUID: (record: PendingSetRecord, data: Data)] = [:]

  mutating func encode(_ records: [PendingSetRecord]) throws -> Data {
    let encoder = JSONEncoder()
    var data = Data("[".utf8)
    var retained: [UUID: (PendingSetRecord, Data)] = [:]
    retained.reserveCapacity(records.count)
    for record in records {
      let fragment: Data
      if let cached = fragments[record.id], cached.record == record {
        fragment = cached.data
      } else {
        fragment = try encoder.encode(record)
      }
      if data.count > 1 { data.append(0x2C) }
      data.append(fragment)
      retained[record.id] = (record, fragment)
    }
    data.append(0x5D)
    fragments = retained
    return data
  }
}
