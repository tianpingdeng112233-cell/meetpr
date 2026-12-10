import AVFoundation
import CoreMedia
import Foundation
import VideoToolbox

/// Live `VideoExporting` backed by an explicitly configured asset reader and writer.
public struct AVFoundationVideoExporter: VideoExporting {
  private static let maximumRenderedEdge = 1_280.0
  private static let targetVideoBitRate = 2_750_000
  /// Hard ceiling per 1s window. `AVVideoAverageBitRateKey` alone is a soft
  /// target the encoder overshoots ~3x on noise-like content (dim-gym sensor
  /// grain), which would defeat the upload-size goal of spec 065.
  private static let peakVideoBitRate = 3_500_000

  var writeStreams:
    @Sendable (AVAssetReader, AVAssetWriter, [AssetWriterStream]) async throws -> Void = {
      try await AssetWriterCoordinator(reader: $0, writer: $1, streams: $2).run()
    }
  var audioFormats: @Sendable (AVAssetTrack) async throws -> [CMFormatDescription] = {
    try await $0.load(.formatDescriptions)
  }
  var diagnostics = VideoProcessingDiagnostics()
  let low: LowVideoRendition?

  public init() { low = nil }
  init(low: LowVideoRendition) { self.low = low }

  public func durationSeconds(of sourceURL: URL) async throws -> Double {
    let asset = AVURLAsset(url: sourceURL)
    let duration = try await asset.load(.duration)
    return duration.seconds
  }

  public func export(from sourceURL: URL, to destinationURL: URL) async throws {
    do {
      try await exportForUpload(from: sourceURL, to: destinationURL)
    } catch let failure as VideoExportFailure {
      throw failure.uploadError
    }
  }

  public func exportForUpload(from sourceURL: URL, to destinationURL: URL) async throws {
    #if os(iOS)
      try await VideoExportBackgroundTask().run {
        try await performExport(from: sourceURL, to: destinationURL)
      }
    #else
      try await performExport(from: sourceURL, to: destinationURL)
    #endif
  }

  private func performExport(from sourceURL: URL, to destinationURL: URL) async throws {
    try? FileManager.default.removeItem(at: destinationURL)
    var succeeded = false
    defer {
      if !succeeded { try? FileManager.default.removeItem(at: destinationURL) }
    }

    var reducingFrameRate = false
    var step = VideoExportStep.videoTracks
    do {
      try Task.checkCancellation()
      let asset = AVURLAsset(url: sourceURL)
      let videoTracks = try await asset.loadTracks(withMediaType: .video)
      step = .selectTrack
      guard let videoTrack = try await AVAssetMainVideoTrack.select(from: videoTracks) else {
        throw VideoUploadError.exportFailed("No enabled video track")
      }
      if let low {
        reducingFrameRate = try await low.requiresFrameConversion(
          source: videoTrack.load(.nominalFrameRate))
      }
      var omittedAudio = false
      step = .audioTracks
      let audioTrack = try await asset.loadTracks(withMediaType: .audio).first
      step = .strategy
      do {
        try await writeMovie(asset, video: videoTrack, audio: audioTrack, to: destinationURL)
      } catch let failure as VideoExportFailure {
        try Self.checkCanRetryExport(failure)
        guard let audioTrack,
          try await Self.isAudioFailure(failure, track: audioTrack, asset: asset)
        else { throw failure }
        try await writeMovie(asset, video: videoTrack, audio: nil, to: destinationURL)
        omittedAudio = true
      }
      try await validateLowCadence(at: destinationURL, source: videoTrack)
      if omittedAudio { diagnostics.report(.export, code: .audioOmitted) }
      succeeded = true
    } catch {
      throw exportError(error, reducingFrameRate: reducingFrameRate, step: step)
    }
  }

  private func exportError(_ error: any Error, reducingFrameRate: Bool, step: VideoExportStep)
    -> any Error
  {
    if Task.isCancelled || error is CancellationError { return CancellationError() }
    if UploadFailureClassification.isDiskFull(error) { return error }
    if VideoExportInterruption.matches(error) { return VideoExportInterruption() }
    if error is LowVideoExportError { return error }
    if reducingFrameRate, let failure = error as? VideoExportFailure,
      [.videoReader, .startReader, .finishReader].contains(failure.step)
    {
      return LowVideoExportError.frameRateUnavailable
    }
    return error as? VideoExportFailure ?? VideoExportFailure(step: step, cause: error)
  }

  func makeVideoStream(
    track: AVAssetTrack,
    reader: AVAssetReader,
    writer: AVAssetWriter
  ) async throws -> AssetWriterStream {
    let naturalSize = try await track.load(.naturalSize)
    let preferredTransform = try await track.load(.preferredTransform)
    let estimatedDataRate = try await track.load(.estimatedDataRate)
    let geometry = try Self.outputGeometry(
      naturalSize: naturalSize,
      preferredTransform: preferredTransform
    )
    let bitRate =
      low?.videoRate(source: estimatedDataRate)
      ?? Self.outputVideoBitRate(sourceBitRate: estimatedDataRate)

    let convertsToSDR = try await Self.requiresSDRConversion(track)
    var readerSettings: [String: Any] = [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    ]
    if convertsToSDR { readerSettings[AVVideoColorPropertiesKey] = Self.sdrColorProperties }
    let readerOutput = try await videoReader(
      track: track, settings: readerSettings, size: naturalSize)
    readerOutput.alwaysCopiesSampleData = false
    guard reader.canAdd(readerOutput) else {
      throw VideoExportFailure.rejected(
        .videoReader, "Unable to add the video reader output", underlying: reader.error)
    }
    reader.add(readerOutput)

    var writerSettings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: geometry.width,
      AVVideoHeightKey: geometry.height,
      AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: bitRate,
        AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
        kVTCompressionPropertyKey_DataRateLimits as String: [
          (low == nil ? Self.peakVideoBitRate : 1_500_000) / 8, 1,
        ],
      ],
    ]
    if convertsToSDR { writerSettings[AVVideoColorPropertiesKey] = Self.sdrColorProperties }
    let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: writerSettings)
    writerInput.expectsMediaDataInRealTime = false
    writerInput.transform = geometry.transform
    guard writer.canAdd(writerInput) else {
      throw VideoExportFailure.rejected(
        .videoWriter, "Unable to add the H.264 writer input", underlying: writer.error)
    }
    writer.add(writerInput)

    return AssetWriterStream(input: writerInput, output: readerOutput, label: "video")
  }

  func makeAudioStream(
    track: AVAssetTrack,
    reader: AVAssetReader,
    writer: AVAssetWriter
  ) async throws -> AssetWriterStream {
    let audio = try await audioEncoding(for: track)
    // AVAssetWriter cannot downmix every multichannel PCM layout during AAC encoding.
    let pcm: [String: Any] = [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVNumberOfChannelsKey: audio.channels,
    ]
    let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: pcm)
    readerOutput.alwaysCopiesSampleData = false
    guard reader.canAdd(readerOutput) else {
      throw VideoExportFailure.rejected(
        .audioReader, "Unable to add the audio reader output", underlying: reader.error,
        audio: audio)
    }
    reader.add(readerOutput)

    var settings: [String: Any] = [
      AVFormatIDKey: kAudioFormatMPEG4AAC,
      AVEncoderBitRateKey: audio.bitRate,
      AVSampleRateKey: VideoAudioEncoding.outputRateHz,
      AVNumberOfChannelsKey: audio.channels,
    ]
    if low != nil { settings[AVEncoderBitRateStrategyKey] = AVAudioBitRateStrategy_Constant }
    let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
    writerInput.expectsMediaDataInRealTime = false
    guard writer.canAdd(writerInput) else {
      throw VideoExportFailure.rejected(
        .audioWriter, "Unable to add the AAC writer input", underlying: writer.error, audio: audio)
    }
    writer.add(writerInput)

    return AssetWriterStream(input: writerInput, output: readerOutput, label: "audio", audio: audio)
  }

  private static func outputGeometry(
    naturalSize: CGSize,
    preferredTransform: CGAffineTransform
  ) throws -> VideoOutputGeometry {
    let sourceWidth = abs(naturalSize.width)
    let sourceHeight = abs(naturalSize.height)
    guard
      sourceWidth.isFinite,
      sourceHeight.isFinite,
      sourceWidth >= 2,
      sourceHeight >= 2
    else {
      throw VideoExportFailure.rejected(.dimensions, "Invalid source video dimensions")
    }

    let renderedWidth =
      abs(preferredTransform.a * sourceWidth) + abs(preferredTransform.c * sourceHeight)
    let renderedHeight =
      abs(preferredTransform.b * sourceWidth) + abs(preferredTransform.d * sourceHeight)
    let renderedLongEdge = max(renderedWidth, renderedHeight)
    guard renderedLongEdge.isFinite, renderedLongEdge > 0 else {
      throw VideoExportFailure.rejected(.transform, "Invalid source video transform")
    }

    let scale = min(1, maximumRenderedEdge / renderedLongEdge)
    let width = evenDimension(sourceWidth * scale)
    let height = evenDimension(sourceHeight * scale)
    let transform = CGAffineTransform(
      a: preferredTransform.a,
      b: preferredTransform.b,
      c: preferredTransform.c,
      d: preferredTransform.d,
      tx: preferredTransform.tx * scale,
      ty: preferredTransform.ty * scale
    )
    return VideoOutputGeometry(width: width, height: height, transform: transform)
  }

  private static func evenDimension(_ value: CGFloat) -> Int {
    max(2, Int(value.rounded(.down)) / 2 * 2)
  }

  private static func outputVideoBitRate(sourceBitRate: Float) -> Int {
    guard sourceBitRate.isFinite, sourceBitRate > 0 else { return targetVideoBitRate }
    return min(targetVideoBitRate, max(1, Int(sourceBitRate.rounded(.down))))
  }

  private func audioEncoding(for track: AVAssetTrack) async throws
    -> VideoAudioEncoding
  {
    let descriptions = try await audioFormats(track)
    guard
      let formatDescription = descriptions.first,
      let basicDescription = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription)
    else {
      throw VideoExportFailure.rejected(.audioFormat, "Unable to read the source audio format")
    }

    let sampleRate = basicDescription.pointee.mSampleRate
    let sourceChannelCount = Int(basicDescription.pointee.mChannelsPerFrame)
    guard sampleRate.isFinite, sampleRate > 0, sourceChannelCount > 0 else {
      throw VideoExportFailure.rejected(.audioLayout, "Invalid source audio format")
    }
    return VideoAudioEncoding(
      inputRateHz: sampleRate,
      channels: low?.audioChannels ?? min(sourceChannelCount, 2),
      bitRate: low?.audioRate ?? VideoAudioEncoding.defaultBitRate
    )
  }
}

private struct VideoOutputGeometry {
  let width: Int
  let height: Int
  let transform: CGAffineTransform
}
