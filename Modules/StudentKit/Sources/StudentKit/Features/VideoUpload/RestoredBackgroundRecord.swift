import Foundation

struct RestoredBackgroundRecord: Sendable {
  var tokens: Set<BackgroundUploadEventToken> = []
  private(set) var failures: [VideoPartUploadFailure] = []

  private(set) var failedParts: [Int] = []

  mutating func add(_ failure: VideoPartUploadFailure, part: Int? = nil) {
    if let part { failedParts.append(part) }
    if !failures.contains(failure) { failures.append(failure) }
  }

  var failure: VideoPartUploadFailure? {
    failures.first { UploadFailureClassification.classify($0, at: .part) == .invalidSession }
      ?? failures.first { UploadFailureClassification.classify($0, at: .part) == .actionable }
      ?? failures.first { $0 != .cancelled } ?? failures.first
  }

  var generation: Int?
}
