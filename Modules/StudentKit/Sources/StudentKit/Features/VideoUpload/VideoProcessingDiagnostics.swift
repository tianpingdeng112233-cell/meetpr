import Analytics
import Foundation

// Matches Android's video.<stage>.<symbol> namespace and the server's strict
// client_error contract. Neither NSError domains nor descriptions leave here.
enum VideoProcessingStage: String, CaseIterable, Sendable {
  case picker
  case trimInfo = "trim_info"
  case trimExport = "trim_export"
  case duration
  case export
}

struct VideoProcessingDiagnostics: Sendable {
  enum Code: String {
    case audioOmitted = "AUDIO_OMITTED"
    case noTransferable = "NO_TRANSFERABLE"
    case invalidSource = "INVALID_SOURCE"
    case tooLong = "TOO_LONG"
  }

  var analytics: Analytics = .shared

  func report(_ stage: VideoProcessingStage, code: Code, isActive: Bool = true) {
    guard isActive, !Task.isCancelled else { return }
    enqueue(stage, code: code.rawValue)
  }

  func report(
    _ stage: VideoProcessingStage, error: Error, isActive: Bool = true
  ) {
    let failure = error as? VideoExportFailure
    let error = failure?.cause ?? error
    let prefix = failure.map { $0.step.rawValue + "." } ?? ""
    guard isActive, !Task.isCancelled, !Self.isCancellation(error) else { return }
    let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
    if failure != nil, let underlying, Self.isCancellation(underlying) { return }
    let suffix = failure?.audio.map { "." + $0.diagnosticCode } ?? ""
    let available = 64 - "video.\(stage.rawValue).\(prefix)\(suffix)".count
    var code: String
    if error is AlbumVideoImportError {
      code = "ERR_INCOMPLETE_VIDEO"
    } else if let failure, error is VideoUploadError {
      enqueue(stage, code: failure.step.rawValue + suffix)
      return
    } else if case VideoUploadError.exportFailed = error {
      code = "EXPORT_FAILED"
    } else if case VideoUploadError.durationExceedsLimit = error {
      code = Code.tooLong.rawValue
    } else {
      code = Self.nativeCode(
        error as NSError, underlying: underlying, budget: available, hasAudio: failure?.audio != nil
      )
    }
    enqueue(stage, code: prefix + code + suffix)
  }

  static func isCancellation(_ error: Error) -> Bool {
    if error is CancellationError { return true }
    let native = error as NSError
    return (native.domain == NSURLErrorDomain && native.code == NSURLErrorCancelled)
      || (native.domain == NSCocoaErrorDomain && native.code == NSUserCancelledError)
      || (native.domain == "AVFoundationErrorDomain" && native.code == -11878)
  }

  private static func nativeCode(
    _ error: NSError, underlying: NSError?, budget: Int, hasAudio: Bool
  ) -> String {
    func segment(_ native: NSError, fitting limit: Int) -> String {
      let full = symbolicCode(native)
      guard hasAudio, full.count > limit else { return full }
      let domain = full.prefix(while: { $0 != "_" }).prefix(3)
      let short = "\(domain)_\(native.code)"
      // A large signed integer still fits alongside the config when written in base 36.
      return short.count <= limit ? short : "\(domain)_z\(String(native.code, radix: 36))"
    }
    let primary = segment(error, fitting: budget)
    guard let underlying else { return primary }
    let secondary = segment(underlying, fitting: budget - primary.count - 1)
    let both = "\(primary).\(secondary)"
    return both.count <= budget ? both : primary
  }

  private static func symbolicCode(_ error: NSError) -> String {
    let domain: String
    switch error.domain {
    case NSCocoaErrorDomain: domain = "COCOA"
    case NSURLErrorDomain: domain = "URL"
    case "AVFoundationErrorDomain": domain = "AV"
    case NSOSStatusErrorDomain: domain = "OSSTATUS"
    case "CoreMediaErrorDomain": domain = "COREMEDIA"
    case "CoreTransferable.TransferableSupportError": domain = "TRANSFER"
    case "PHPhotosErrorDomain": domain = "PHOTOS"
    case "NSItemProviderErrorDomain": domain = "ITEMPROVIDER"
    case "CloudPhotoLibraryErrorDomain": domain = "CLOUDPHOTO"
    default: domain = "UNKNOWN"
    }
    return "\(domain)_\(error.code)"
  }

  func upload(_ code: String) {
    analytics.track(
      .clientError,
      props: [
        "domain": .enumCase(ClientErrorDomain.network), "code": .enumCase(code),
        "screen": .enumCase(AnalyticsScreen.todayWorkout),
      ])
  }

  private func enqueue(_ stage: VideoProcessingStage, code: String) {
    analytics.track(
      .clientError,
      props: [
        "domain": .enumCase(ClientErrorDomain.decode),
        "code": .enumCase("video.\(stage.rawValue).\(code)"),
        "screen": .enumCase(AnalyticsScreen.todayWorkout),
      ])
  }
}

// Keep the existing duration rejection and file ownership semantics; only
// observe metadata-read failures that occur before the upload export starts.
extension VideoUploadManager {
  func diagnosedDuration(of sourceURL: URL) async throws -> Double {
    do {
      return try await exporter.durationSeconds(of: sourceURL)
    } catch {
      VideoProcessingDiagnostics().report(.duration, error: error)
      throw error
    }
  }
}
