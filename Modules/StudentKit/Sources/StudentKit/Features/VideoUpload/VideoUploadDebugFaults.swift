#if DEBUG
  import CoreModels
  import Foundation
  import Networking

  /// Owned by the upload actor. Counters are per recording, per app launch.
  struct VideoUploadDebugFaults {
    let clock = VideoUploadDebugClock()
    private let environment = ProcessInfo.processInfo.environment
    private var attempts: [String: Int] = [:]
    var injectsPartFailures: Bool { environment["MEETPR122_PART"] != nil || stopAfter != nil }
    var stopAfter: Int? { environment["MEETPR122_STOP_AFTER"].flatMap(Int.init) }
    var startsLow: Bool { environment["MEETPR122_START_LOW"] == "1" }
    var slow: Bool { environment["MEETPR122_SLOW"] == "1" }
    var aged: Bool { environment["MEETPR122_AGED"] == "1" }

    mutating func check(_ stage: UploadStage, id: UUID, part: Int? = nil) throws {
      let key = "MEETPR122_" + stage.rawValue.uppercased()
      let target = Int(environment["MEETPR122_PART_NUMBER"] ?? "1") ?? 1
      if let part, let stopAfter, part == stopAfter + 1,
        consume("stop-\(id)", limit: 1)
      {
        print("[122] part-backoff \(id) part=\(part) wait=0")
        throw VideoPartUploadFailure.httpStatus(422)
      }
      guard let value = environment[key], let status = Int(value),
        part == nil || part == target,
        consume("\(id)-\(stage)", limit: Int(environment[key + "_COUNT"] ?? "1") ?? 1)
      else { return }
      print("[122] injected \(stage) \(status) part=\(part ?? 0)")
      if stage == .part {
        let failure = VideoPartUploadFailure.httpStatus(status)
        if let part, UploadFailureClassification.classify(failure, at: .part) != .network {
          print("[122] part-backoff \(id) part=\(part) wait=0")
        }
        throw failure
      }
      let body = status == 400 ? Data(#"{"error":"UPLOAD_INVALID_PARTS"}"#.utf8) : Data()
      throw APIError.httpStatus(status, body)
    }

    private mutating func consume(_ key: String, limit: Int) -> Bool {
      guard limit < 0 || attempts[key, default: 0] < limit else { return false }
      attempts[key, default: 0] += 1
      return true
    }

    func checkExport() throws {
      switch environment["MEETPR122_LOW_ERROR"] {
      case "fps": throw LowVideoExportError.frameRateUnavailable
      case "encode": throw VideoUploadError.exportFailed("Injected low rendition failure")
      default: break
      }
    }
  }
  final class VideoUploadDebugClock: @unchecked Sendable {
    private let lock = NSLock()
    private var offset: TimeInterval = 0
    func advance() { lock.withLock { offset = 35 * 60 } }
    func date(_ base: Date) -> Date { lock.withLock { base.addingTimeInterval(offset) } }
  }
  extension VideoUploadManager {
    func logSession(_ id: UUID, record: VideoAttachment) {
      let saved = record.uploadedParts.map(\.partNumber)
      print("[122] session \(id) lanes=\(concurrency(for: record)) savedParts=\(saved)")
    }

    func ageFailureIfRequested(_ record: inout VideoAttachment) {
      if faults.aged {
        faults.clock.advance()
        record.uploadRetryCount = max(7, record.uploadRetryCount)
        if let first = record.firstUploadFailureAt {
          record.firstUploadFailureAt = min(first, now().addingTimeInterval(-35 * 60))
        }
        print("[122] aged \(record.id) minutes=35 retries=\(record.uploadRetryCount)")
      }
    }
  }
#endif
