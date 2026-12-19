import AVFoundation
import Foundation
import Networking

enum UploadStage: String { case initiate, part, complete, abort }

struct UploadStageFailure: Error {
  let stage: UploadStage
  let cause: any Error
  var couldNotEnqueue = false
  var partNumbers: [Int] = []
  var partCodes: Set<String> = []
}

enum UploadFailureClassification {
  case network, interrupted, invalidSession, invalidParts, actionable

  static func classify(_ error: any Error, at stage: UploadStage) -> Self {
    if isDiskFull(error) { return .actionable }
    if VideoExportInterruption.matches(error) { return .interrupted }
    if let part = error as? VideoPartUploadFailure, case .httpStatus(let status) = part {
      if stage == .part && status == 400 { return .invalidSession }
      if status == 403 || status == 404 { return .invalidSession }
      return http(status)
    }
    if let api = error as? APIError, case .httpStatus(let status, let data) = api {
      return http(status, data: data, at: stage)
    }
    if let conflict = error as? VideoUploadCompleteConflict {
      return conflict.status == .aborted || conflict.status == .failed ? .invalidSession : .network
    }
    if let error = error as? VideoUploadError {
      return error == .remoteTerminalState ? .invalidSession : .actionable
    }
    if let api = error as? APIError, case .authInvalid = api { return .actionable }
    if error is VideoExportFailure { return .actionable }
    return .network
  }

  static func isDiskFull(_ error: any Error) -> Bool {
    if error as? VideoPartUploadFailure == .diskFull { return true }
    return nativeError(in: error) {
      ($0.domain == AVFoundationErrorDomain && $0.code == AVError.Code.diskFull.rawValue)
        || ($0.domain == NSCocoaErrorDomain && $0.code == NSFileWriteOutOfSpaceError)
        || ($0.domain == NSPOSIXErrorDomain && $0.code == Int(ENOSPC))
    }
  }

  private static func http(_ status: Int, data: Data, at stage: UploadStage) -> Self {
    if stage == .complete {
      if status == 404 { return .invalidSession }
      if status == 400,
        (try? JSONDecoder().decode(UploadErrorPayload.self, from: data))?.error
          == "UPLOAD_INVALID_PARTS"
      {
        return .invalidParts
      }
    }
    return http(status)
  }

  private static func http(_ status: Int) -> Self {
    status == 408 || status == 429 || (500..<600).contains(status) ? .network : .actionable
  }

  static func code(_ error: any Error, stage: UploadStage) -> String {
    if isDiskFull(error) { return "video.upload.\(stage.rawValue)_disk_full" }
    let reason: String
    switch error {
    case VideoPartUploadFailure.httpStatus(let status), APIError.httpStatus(let status, _):
      reason = "http\(status)"
    case VideoPartUploadFailure.network(let code):
      reason = networkReason(code)
    case let error as URLError: reason = networkReason(error.code)
    case is VideoUploadCompleteConflict: reason = "http409"
    default: reason = "unknown"
    }
    return "video.upload.\(stage.rawValue)_\(reason)"
  }

  private static func networkReason(_ code: URLError.Code) -> String {
    switch code {
    case .timedOut: "timeout"
    case .notConnectedToInternet: "not_connected"
    case .networkConnectionLost: "connection_lost"
    case .dnsLookupFailed, .cannotFindHost: "dns"
    case .secureConnectionFailed: "tls"
    default: "url_\(code.rawValue)"
    }
  }
}

private struct UploadErrorPayload: Decodable { let error: String }
