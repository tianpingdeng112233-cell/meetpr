import AVFoundation
import Foundation

extension AVFoundationVideoExporter {
  func writeMovie(
    _ asset: AVAsset, video: AVAssetTrack, audio: AVAssetTrack?, to destination: URL
  ) async throws {
    let decision = try await exportDecision(videoTrack: video, audioTrack: audio)
    try await VideoExportStrategy.run(initialDecision: decision) { attempt in
      try Task.checkCancellation()
      try? FileManager.default.removeItem(at: destination)
      let reader: AVAssetReader
      let writer: AVAssetWriter
      do { reader = try AVAssetReader(asset: asset) } catch {
        throw VideoExportFailure(step: .createReader, cause: error)
      }
      do { writer = try AVAssetWriter(outputURL: destination, fileType: .mp4) } catch {
        throw VideoExportFailure(step: .createWriter, cause: error)
      }
      writer.shouldOptimizeForNetworkUse = true
      let streams = try await makeStreams(
        videoTrack: video, audioTrack: audio, decision: attempt, reader: reader, writer: writer)
      try Task.checkCancellation()
      try await writeStreams(reader, writer, streams)
    }
  }

  static func checkCanRetryExport(_ error: any Error) throws {
    try Task.checkCancellation()
    if UploadFailureClassification.isDiskFull(error) { throw error }
    let cause = (error as? VideoExportFailure)?.cause ?? error
    if VideoProcessingDiagnostics.isCancellation(cause) { throw error }
    if VideoExportInterruption.matches(error) { throw VideoExportInterruption() }
  }

  static func isAudioFailure(_ failure: VideoExportFailure, track: AVAssetTrack, asset: AVAsset)
    async throws -> Bool
  {
    switch failure.step {
    case .audioFormat where failure.cause is VideoUploadError,
      .audioLayout where failure.cause is VideoUploadError:
      // makeAudioStream inspected this track and rejected its missing or invalid format.
      return true
    case .audioFormat, .audioLayout, .audioSetup, .audioReader, .audioWriter, .appendAudio,
      .startReader, .finishReader:
      // The reader and writer are shared. The callback which noticed the error
      // cannot identify the failing track.
      let probe = AudioDecodeProbe(asset: asset, track: track)
      return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
          DispatchQueue.global(qos: .utility).async {
            continuation.resume(
              with: Result {
                try probe.decodeFailed()
              })
          }
        }
      } onCancel: {
        probe.cancellation.cancel()
      }
    default:
      return false
    }
  }
}

// AVURLAsset and its track are immutable here. One utility worker owns the reader,
// output and sample loop. Only Foundation's thread-safe cancellation flag is shared.
private struct AudioDecodeProbe: @unchecked Sendable {
  let asset: AVAsset
  let track: AVAssetTrack
  let cancellation = Progress.discreteProgress(totalUnitCount: 1)

  func decodeFailed() throws -> Bool {
    if cancellation.isCancelled { throw CancellationError() }
    let reader: AVAssetReader
    do { reader = try AVAssetReader(asset: asset) } catch {
      try AVFoundationVideoExporter.checkCanRetryExport(error)
      return false
    }
    let output = AVAssetReaderTrackOutput(
      track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
    guard reader.canAdd(output) else { return false }
    reader.add(output)
    defer { reader.cancelReading() }
    if reader.startReading() {
      while output.copyNextSampleBuffer() != nil {
        if cancellation.isCancelled { throw CancellationError() }
      }
    }
    if cancellation.isCancelled { throw CancellationError() }
    guard reader.status == .failed, let error = reader.error else { return false }
    try AVFoundationVideoExporter.checkCanRetryExport(error)
    return nativeError(in: error) { native in
      native.domain == AVFoundationErrorDomain
        && [
          AVError.Code.decodeFailed, .decoderNotFound, .fileFormatNotRecognized,
          .invalidSourceMedia, .operationNotSupportedForAsset,
        ].contains { $0.rawValue == native.code }
    }
  }
}
