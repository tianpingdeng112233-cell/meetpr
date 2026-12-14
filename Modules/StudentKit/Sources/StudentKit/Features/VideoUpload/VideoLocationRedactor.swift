import Foundation
import OSLog

/// Only for app-owned, newly prepared upload files. Never edit the Photos source or a live transfer.
enum VideoLocationRedactor {
  private static let logger = Logger(
    subsystem: "com.meetpr.app.studentkit", category: "video-location")

  /// Returns the changed box types, an empty set for clean files, or nil on best-effort fallback.
  @discardableResult
  static func redact(at url: URL) -> Set<String>? {
    do {
      let file = try FileHandle(forUpdating: url)
      defer { try? file.close() }
      let edits = try LocationScanner(file: file).scan()
      for edit in edits {
        try file.seek(toOffset: UInt64(edit.offset))
        try file.write(contentsOf: edit.bytes)
      }
      return Set(edits.map(\.type))
    } catch {
      logger.warning("Video location redaction could not complete. Continuing upload.")
      return nil
    }
  }
}

/// Validate the entire file structure before writing. Skip media by offset and bound metadata work.
private final class LocationScanner {
  struct Edit {
    let type: String
    let offset: Int
    let bytes: Data
  }

  private struct Box {
    let type: String
    let typeOffset: Int
    let body: Range<Int>
  }

  private let file: FileHandle
  private var edits: [Edit] = []
  private var remainingBoxes = 100_000
  private var remainingBytes = 8 * 1_024 * 1_024
  private let invalid = CocoaError(.fileReadCorruptFile)

  init(file: FileHandle) {
    self.file = file
  }

  func scan() throws -> [Edit] {
    guard let size = Int(exactly: try file.seekToEnd()) else { throw invalid }
    let roots = try boxes(in: 0..<size)
    guard roots.contains(where: { $0.type == "moov" }) else { throw invalid }
    for root in roots {
      switch root.type {
      case "moov": try scanContainer(root)
      case "meta": try scanMetadata(root)
      case "uuid": try scanXMP(root)
      default: break
      }
    }
    return edits
  }

  private func scanContainer(_ parent: Box) throws {
    for box in try boxes(in: parent.body, userData: parent.type == "udta") {
      switch box.type {
      case "trak":
        guard parent.type == "moov" else { throw invalid }
        try scanContainer(box)
      case "udta":
        guard parent.type != "udta" else { throw invalid }
        try scanContainer(box)
      case "©xyz", "loci":
        try reserve(box.body.count)
        clear(box)
      case "uuid": try scanXMP(box)
      case "meta": try scanMetadata(box)
      default: break
      }
    }
  }

  private func scanXMP(_ box: Box) throws {
    let identifier = Data([
      0xBE, 0x7A, 0xCF, 0xCB, 0x97, 0xA9, 0x42, 0xE8,
      0x9C, 0x71, 0x99, 0x94, 0x91, 0xE3, 0xAF, 0xAC,
    ])
    guard box.body.count >= identifier.count else { throw invalid }
    guard try read(at: box.body.lowerBound, count: identifier.count) == identifier else { return }
    try reserve(box.body.count)
    let packet = try read(at: box.body.lowerBound, count: box.body.count)
    // ASCII tag names can also be stored as UTF-16/32 in an XMP packet.
    let bytes = packet.dropFirst(identifier.count).filter { $0 != 0 }
    guard let text = String(bytes: bytes, encoding: .isoLatin1) else { throw invalid }
    if text.range(of: "GPS", options: .caseInsensitive) != nil {
      clear(box)
    }
  }

  private func clear(_ box: Box) {
    zero(box.body, type: box.type)
    edits.append(Edit(type: box.type, offset: box.typeOffset, bytes: Data("free".utf8)))
  }

  private func zero(_ range: Range<Int>, type: String) {
    edits.append(Edit(type: type, offset: range.lowerBound, bytes: Data(count: range.count)))
  }

  private func scanMetadata(_ meta: Box) throws {
    let start = meta.body.lowerBound
    guard meta.body.count >= 8 else { throw invalid }
    // ISO FullBox has version and flags. QuickTime begins directly with child boxes.
    let offset = try number(at: start) == 0 ? start + 4 : start
    let children = try boxes(in: offset..<meta.body.upperBound)
    for child in children where child.type == "uuid" { try scanXMP(child) }
    let tables = children.filter { $0.type == "keys" }
    let lists = children.filter { $0.type == "ilst" }
    guard tables.count <= 1, lists.count <= 1 else { throw invalid }
    guard let table = tables.first else { return }
    let names = try locationKeys(in: table)
    guard !names.isEmpty else { return }
    guard let list = lists.first else { throw invalid }
    try clearValues(in: list, indices: Set(names.keys))
    // If interrupted, any remaining original key can still be found on the next pass.
    edits.append(contentsOf: names.values)
  }

  private func clearValues(in list: Box, indices: Set<Int>) throws {
    var found = Set<Int>()
    for item in try boxes(in: list.body) {
      let index = try number(at: item.typeOffset)
      guard indices.contains(index) else { continue }
      for value in try boxes(in: item.body) {
        // Keep the data type and locale, erase only the value.
        guard value.type == "data", value.body.count >= 8 else { throw invalid }
        try reserve(value.body.count - 8)
        zero(value.body.dropFirst(8), type: "ilst")
        found.insert(index)
      }
    }
    guard found == indices else { throw invalid }
  }

  private func locationKeys(in table: Box) throws -> [Int: Edit] {
    let start = table.body.lowerBound
    guard table.body.count >= 8, try number(at: start) == 0 else { throw invalid }
    let keys = try boxes(in: table.body.dropFirst(8))
    guard try number(at: start + 4) == keys.count else { throw invalid }
    var names: [Int: Edit] = [:]
    for (offset, key) in keys.enumerated() where key.type == "mdta" {
      try reserve(key.body.count)
      let name = try read(at: key.body.lowerBound, count: key.body.count)
      guard name.starts(with: "com.apple.quicktime.location.".utf8) else { continue }
      let index = offset + 1
      let replacement = "redacted\(index)".padding(
        toLength: name.count, withPad: "_", startingAt: 0)
      names[index] = Edit(type: "keys", offset: key.body.lowerBound, bytes: Data(replacement.utf8))
    }
    return names
  }

  private func boxes(in range: Range<Int>, userData: Bool = false) throws -> [Box] {
    var result: [Box] = []
    var start = range.lowerBound
    while start < range.upperBound {
      let available = range.upperBound - start
      if userData, available == 4, try number(at: start) == 0 { break }
      guard remainingBoxes > 0, available >= 8 else { throw invalid }
      remainingBoxes -= 1
      let size = try number(at: start)
      let header = size == 1 ? 16 : 8
      guard available >= header else { throw invalid }
      let length: Int
      switch size {
      case 0: length = available
      case 1:
        let extended = try read(at: start + 8, count: 8)
        let raw = extended.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self).bigEndian }
        guard let exact = Int(exactly: raw) else { throw invalid }
        length = exact
      default: length = size
      }
      guard length >= header, length <= available else { throw invalid }
      try reserve(4)
      let type = try read(at: start + 4, count: 4)
      let name = String(data: type, encoding: .isoLatin1) ?? ""
      result.append(
        Box(type: name, typeOffset: start + 4, body: (start + header)..<(start + length)))
      start += length
    }
    return result
  }

  private func reserve(_ count: Int) throws {
    guard count <= remainingBytes else { throw invalid }
    remainingBytes -= count
  }

  private func number(at offset: Int) throws -> Int {
    try read(at: offset, count: 4).withUnsafeBytes {
      Int($0.loadUnaligned(as: UInt32.self).bigEndian)
    }
  }

  private func read(at offset: Int, count: Int) throws -> Data {
    try file.seek(toOffset: UInt64(offset))
    guard let data = try file.read(upToCount: count), data.count == count else { throw invalid }
    return data
  }
}
