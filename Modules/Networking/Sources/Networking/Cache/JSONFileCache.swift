import CoreModels
import Foundation

actor JSONFileCache<Value: Codable & Sendable> {
  private let directory: URL
  private let fileManager: FileManager

  init(directory: URL? = nil, fileManager: FileManager = .default) {
    self.fileManager = fileManager
    self.directory =
      directory
      ?? fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
      .appending(path: "MeetPRNetworkingCache", directoryHint: .isDirectory)
  }

  func save(_ value: Value, fileName: String) throws {
    try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    let data = try MeetPRCodec.encoder.encode(value)
    try data.write(to: fileURL(fileName: fileName), options: [.atomic])
  }

  func load(fileName: String) -> Value? {
    let url = fileURL(fileName: fileName)

    do {
      return try read(url)
    } catch {
      try? fileManager.removeItem(at: url)
      return nil
    }
  }

  private func read(_ url: URL) throws -> Value {
    try MeetPRCodec.decoder.decode(Value.self, from: Data(contentsOf: url))
  }

  /// Read, merge and atomically replace without yielding to another writer.
  /// A missing or undecodable file is empty. Other read failures must not discard unrelated rows.
  func update(fileName: String, replacing: @Sendable (Value?) -> Value?) throws {
    let current: Value?
    do {
      current = try read(fileURL(fileName: fileName))
    } catch CocoaError.fileReadNoSuchFile {
      current = nil
    } catch is DecodingError {
      current = nil
    }
    if let updated = replacing(current) {
      try save(updated, fileName: fileName)
    }
  }

  func updateValues(
    fileNamePrefix: String, replacing: @Sendable (Value) -> Value?
  ) throws {
    guard fileManager.fileExists(atPath: directory.path) else { return }
    for name in try fileManager.contentsOfDirectory(atPath: directory.path)
    where name.hasPrefix(fileNamePrefix) && name.hasSuffix(".json") {
      if let current = load(fileName: name), let updated = replacing(current) {
        try save(updated, fileName: name)
      }
    }
  }

  func remove(fileName: String) {
    try? fileManager.removeItem(at: fileURL(fileName: fileName))
  }

  private func fileURL(fileName: String) -> URL {
    directory.appending(path: fileName)
  }
}
