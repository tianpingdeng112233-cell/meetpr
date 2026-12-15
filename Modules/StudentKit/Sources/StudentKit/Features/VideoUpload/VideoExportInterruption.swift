import AVFoundation
import Foundation
import VideoToolbox

#if os(iOS)
  import UIKit
#endif

struct VideoExportInterruption: Error {
  #if os(iOS)
    @MainActor static var isForeground: Bool {
      UIApplication.shared.applicationState != .background
    }
  #else
    // No UIKit lifecycle on macOS. Waiting on the UI actor here can starve both retry checks.
    static var isForeground: Bool {
      get async { true }
    }
  #endif

  static func matches(_ error: any Error) -> Bool {
    if error is Self { return true }
    return nativeError(in: error) { native in
      if native.domain == AVFoundationErrorDomain {
        // Session interruption, media-services reset and operation interruption are iOS-only.
        return [
          -11818, -11819, -11847, AVError.Code.decoderTemporarilyUnavailable.rawValue,
          AVError.Code.encoderTemporarilyUnavailable.rawValue,
        ].contains(native.code)
      }
      return native.domain == NSOSStatusErrorDomain
        && [
          kVTInvalidSessionErr, kVTVideoEncoderNotAvailableNowErr,
          kVTVideoDecoderNotAvailableNowErr,
        ].contains(OSStatus(clamping: native.code))
    }
  }
}

/// AVFoundation and file APIs can wrap a native cause in more than one layer.
func nativeError(in error: any Error, matching predicate: (NSError) -> Bool) -> Bool {
  var current: NSError? = ((error as? VideoExportFailure)?.cause ?? error) as NSError
  var visited = Set<ObjectIdentifier>()
  while let native = current, visited.insert(ObjectIdentifier(native)).inserted {
    if predicate(native) { return true }
    current = native.userInfo[NSUnderlyingErrorKey] as? NSError
  }
  return false
}

#if os(iOS)
  @MainActor
  final class VideoExportBackgroundTask {
    private var identifier = UIBackgroundTaskIdentifier.invalid
    private var expired = false

    func run(_ operation: @escaping @Sendable () async throws -> Void) async throws {
      let startedOutsideBackground = UIApplication.shared.applicationState != .background
      let task = Task { try await operation() }
      identifier = UIApplication.shared.beginBackgroundTask(withName: "TrainingVideoExport") {
        self.expired = true
        task.cancel()
        self.end()
      }
      defer { end() }
      do {
        try await withTaskCancellationHandler {
          try await task.value
        } onCancel: {
          task.cancel()
        }
      } catch {
        try Task.checkCancellation()
        if UploadFailureClassification.isDiskFull(error) || error is LowVideoExportError {
          throw error
        }
        if expired
          || (startedOutsideBackground && UIApplication.shared.applicationState == .background)
        {
          throw VideoExportInterruption()
        }
        throw error
      }
    }

    private func end() {
      guard identifier != .invalid else { return }
      UIApplication.shared.endBackgroundTask(identifier)
      identifier = .invalid
    }
  }
#endif
