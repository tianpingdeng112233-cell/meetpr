import CoreModels
import Foundation

struct BarSpeedSet: Codable, Sendable, Equatable {
  let studentID: UUID
  var setID: UUID
  var exerciseID: UUID
  let family: LiftFamily
  var weight: Decimal?
  var reps: Int?
  var order: Int
}

struct BarSpeedRecord: Codable, Equatable, Sendable, Identifiable {
  let id: UUID
  let version: Int
  let measuredAt: Date
  var set: BarSpeedSet
  let circle: PlateCircle
  let diameterMeters: Double
  let trim: ClosedRange<Double>
  let result: BarSpeedResult

  init(set: BarSpeedSet, request: BarSpeedRequest, result: BarSpeedResult) {
    id = UUID()
    version = 1
    measuredAt = Date()
    self.set = set
    circle = request.circle
    diameterMeters = request.diameterMeters
    trim = request.trim
    self.result = result
  }
}

/// The attachment survives draft binding and delivery. Both associations live
/// inside the same atomic file, so neither transition depends on an unlink.
actor BarSpeedStore {
  static let shared = BarSpeedStore(
    root: URL.applicationSupportDirectory.appending(path: "BarSpeed"))
  let root: URL

  init(root: URL) { self.root = root }

  private struct Entry: Codable {
    var record: BarSpeedRecord
    var remote: UUID?
  }

  func save(_ record: BarSpeedRecord, video: UUID) throws {
    let student = record.set.studentID
    var directory = root.appending(path: student.uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var attributes = URLResourceValues()
    attributes.isExcludedFromBackup = true
    try directory.setResourceValues(attributes)
    let files = try listed(student)
    let old = entry(video, in: files)
    try write(Entry(record: record, remote: old?.remote), video: video)
    #if MEETPR_VBT
      if self === Self.shared {
        BarSpeedSet.markReading(student: student, video: video, present: true)
      }
    #endif
    for (other, item) in entries(files)
    where other != video && item.record.set.setID == record.set.setID {
      invalidate(student: student, video: other)
    }
  }

  func load(student: UUID, video: UUID) -> BarSpeedRecord? {
    guard let files = try? listed(student) else { return nil }
    if let local = entry(video, in: files) { return local.record }
    return entries(files).values.first { $0.remote == video }?.record
  }

  func bind(
    _ attachment: VideoAttachment,
    removeLegacy: @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
  ) throws {
    guard attachment.pendingDraftID == nil,
      var current = entry(attachment.id, in: try listed(attachment.studentID)),
      current.record.set.setID != attachment.setLogID
    else { return }
    current.record.set.setID = attachment.setLogID
    try save(current.record, video: attachment.id)
    // Legacy debris is never authoritative once the stable entry exists.
    for url in (try? listed(attachment.studentID)) ?? []
    where localID(url) == attachment.id && url.lastPathComponent != "\(attachment.id).json" {
      try? removeLegacy(url)
    }
  }

  func link(student: UUID, video: UUID, remote: UUID) throws {
    guard var current = entry(video, in: try listed(student)), current.remote != remote else {
      return
    }
    current.remote = remote
    try write(current, video: video)
  }

  func invalidate(
    student: UUID, video: UUID,
    remove: @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
  ) {
    for _ in 0..<2 {
      do {
        for url in try listed(student) where localID(url) == video {
          try remove(url)
        }
        #if MEETPR_VBT
          if self === Self.shared {
            BarSpeedSet.markReading(student: student, video: video, present: false)
          }
        #endif
        return
      } catch { continue }
    }
  }

  #if MEETPR_VBT
    func reconcile(_ videos: [VideoAttachment], student: UUID) -> Set<UUID> {
      let index = entries((try? listed(student)) ?? [])
      for video in videos where video.status == .uploaded && video.pendingDraftID == nil {
        guard var current = index[video.id],
          current.remote != video.remoteAttachmentID || current.record.set.setID != video.setLogID
        else { continue }
        current.record.set.setID = video.setLogID
        current.remote = video.remoteAttachmentID ?? current.remote
        try? write(current, video: video.id)
      }
      return Set(index.keys)
    }
  #endif

  func history(for set: BarSpeedSet) -> [BarSpeedRecord] {
    entries((try? listed(set.studentID)) ?? []).values.map(\.record).filter {
      $0.set.exerciseID == set.exerciseID && $0.set.weight == set.weight
        && $0.set.order == set.order
    }.sorted { $0.measuredAt > $1.measuredAt }
  }

  private func write(_ entry: Entry, video: UUID) throws {
    let file = root.appending(path: "\(entry.record.set.studentID)/\(video).json")
    try JSONEncoder().encode(entry).write(to: file, options: .atomic)
  }

  private func localID(_ url: URL) -> UUID? {
    let parts = url.deletingPathExtension().lastPathComponent.components(separatedBy: ".")
    return UUID(uuidString: parts[parts.count == 1 ? 0 : 1])
  }

  private func entries(_ files: [URL]) -> [UUID: Entry] {
    Dictionary(grouping: files, by: localID).reduce(into: [:]) { result, group in
      if let id = group.key { result[id] = entry(id, in: group.value) }
    }
  }

  // Legacy names are set.local[.remote].json. Prefer the stable file, then
  // a linked legacy copy, then newest measurement. Filename breaks ties.
  private func entry(_ video: UUID, in files: [URL]) -> Entry? {
    var best: Entry?
    for url in files where localID(url) == video {
      guard let data = try? Data(contentsOf: url) else { continue }
      if url.lastPathComponent == "\(video).json" {
        return try? JSONDecoder().decode(Entry.self, from: data)
      }
      guard let record = try? JSONDecoder().decode(BarSpeedRecord.self, from: data) else {
        continue
      }
      let parts = url.lastPathComponent.components(separatedBy: ".")
      let remote = parts.count == 4 ? UUID(uuidString: parts[2]) : nil
      if let best {
        if best.remote != nil && remote == nil { continue }
        if (best.remote == nil) == (remote == nil), best.record.measuredAt >= record.measuredAt {
          continue
        }
      }
      best = Entry(record: record, remote: remote)
    }
    return best
  }

  private func listed(_ student: UUID) throws -> [URL] {
    do {
      return try FileManager.default.contentsOfDirectory(
        at: root.appending(path: student.uuidString), includingPropertiesForKeys: nil
      ).filter { $0.pathExtension == "json" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    } catch CocoaError.fileReadNoSuchFile {
      return []
    }
  }
}
