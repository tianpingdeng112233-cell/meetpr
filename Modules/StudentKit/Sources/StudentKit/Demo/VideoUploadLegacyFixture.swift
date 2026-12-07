#if DEBUG
  import CoreModels
  import Foundation
  import UserNotifications

  enum VideoUploadLegacyFixture {
    static var enabled: Bool { ProcessInfo.processInfo.environment["MEETPR122_LEGACY"] == "1" }

    /// Write the old JSON shape into the separate demo store, before its first read.
    static func write(_ seeds: [VideoAttachment], to file: URL, directory: URL) throws {
      let encoder = JSONEncoder()
      encoder.dateEncodingStrategy = .iso8601
      let rows = try seeds.enumerated().map { index, seed -> [String: Any] in
        var record = seed
        record.status = index < 2 ? .failed : .uploaded
        record.uploadRetryCount = index == 0 ? 7 : 1
        record.firstUploadFailureAt = record.recordedAt
        if index == 1, let name = record.localFileName {
          // Use a missing name; never unlink the demo movie or another record's file.
          record.localFileName = "missing-" + name
        }
        if index > 1 {
          record.uploadedAt = record.recordedAt
          record.remoteAttachmentID = record.id
          record.firstUploadFailureAt = nil
        }
        guard
          var json = try JSONSerialization.jsonObject(with: encoder.encode(record))
            as? [String: Any]
        else {
          throw CocoaError(.coderInvalidValue)
        }
        json.removeValue(forKey: "transfer")
        print("[122] legacy fixture \(index) set=\(record.setLogID)")
        return json
      }
      try JSONSerialization.data(withJSONObject: rows).write(to: file, options: .atomic)
      try Data().write(to: directory.appending(path: "legacy-timeout"))
    }

    static func seedTimeoutIfNeeded(directory: URL, record: VideoAttachment?) async {
      let marker = directory.appending(path: "legacy-timeout")
      guard enabled, FileManager.default.fileExists(atPath: marker.path), let record else { return }
      let destination = UploadFailureDestination(
        setLogID: record.setLogID, trainingDate: record.trainingDate)
      let content = UploadFailureNotifier.completionContent(
        count: 1, completed: false, destination: destination)
      content.userInfo["videoCompletionTimeout"] = true
      let request = UNNotificationRequest(
        identifier: UploadFailureNotifier.notificationIdentifier,
        content: content,
        trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1800, repeats: false))
      do {
        try await UNUserNotificationCenter.current().add(request)
        print("[122] seeded legacy timeout")
      } catch { print("[122] timeout seed unavailable: \(error)") }
      try? FileManager.default.removeItem(at: marker)
    }
  }
#endif
