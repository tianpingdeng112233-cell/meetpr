import Foundation

/// Local multipart recovery information. Never sent in the attachment DTO.
public struct VideoTransferState: Codable, Hashable, Sendable {
  public var version: Int
  public var hadNetworkFailure = false
  public var sessionRestarts = 0
  /// Consecutive sessions rejected by complete despite acknowledged PUTs.
  public var completeSessionRestarts: Int?
  public var consecutiveExportInterruptions: Int?
  public var invalidPartsRetries = 0
  public var retryRequestAfter: Date?
  public var retryPartAfter: Date?
  public var retryCompleteAfter: Date?
  public var sessionPartSize: Int?
  /// Fixed at initiation. Older sessions only recorded their part size.
  public var sessionUsesWeakNetwork: Bool?
  public var usesLowRendition = false
  public var lowUnavailable = false
  public var sampleStartedAt: Date?
  public var sampleBytes: Int64?
  public var weakNetworkDetectedAt: Date?
  public var reportedCodes: Set<String> = []

  public var retryDeadline: Date? {
    [retryPartAfter, retryRequestAfter, retryCompleteAfter].compactMap { $0 }.max()
  }

  public init(version: Int = 1) { self.version = version }
}
