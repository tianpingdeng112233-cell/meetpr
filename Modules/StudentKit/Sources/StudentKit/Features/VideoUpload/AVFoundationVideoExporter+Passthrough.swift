import AVFoundation
import CoreMedia

extension AVFoundationVideoExporter {
  func exportDecision(
    videoTrack: AVAssetTrack,
    audioTrack: AVAssetTrack?
  ) async throws -> VideoExportDecision {
    if try await Self.requiresSDRConversion(videoTrack) { return .transcode }
    let naturalSize = try await videoTrack.load(.naturalSize)
    let transform = try await videoTrack.load(.preferredTransform)
    let videoProperties = VideoTrackExportProperties(
      codecFourCCs: try await Self.codecFourCCs(for: videoTrack),
      naturalSize: VideoDimensions(
        width: Double(naturalSize.width),
        height: Double(naturalSize.height)
      ),
      preferredTransform: VideoTransform(
        horizontalScale: Double(transform.a),
        verticalShear: Double(transform.b),
        horizontalShear: Double(transform.c),
        verticalScale: Double(transform.d)
      ),
      estimatedDataRate: Double(try await videoTrack.load(.estimatedDataRate))
    )
    let audioProperties: AudioTrackExportProperties?
    if let audioTrack {
      do {
        audioProperties = AudioTrackExportProperties(
          codecFourCCs: try await audioFormats(audioTrack).map(CMFormatDescriptionGetMediaSubType),
          estimatedDataRate: Double(try await audioTrack.load(.estimatedDataRate))
        )
      } catch { throw VideoExportFailure(step: .audioFormat, cause: error) }
    } else {
      audioProperties = nil
    }
    if let low {
      let rate = try await videoTrack.load(.nominalFrameRate)
      guard rate > 0 else { throw LowVideoExportError.frameRateUnavailable }
      if low.requiresFrameConversion(source: rate) || videoProperties.estimatedDataRate > 1_200_000
      {
        return .transcode
      }
      if let audioTrack, let audioProperties {
        let formats: [CMFormatDescription]
        do { formats = try await audioFormats(audioTrack) } catch {
          throw VideoExportFailure(step: .audioFormat, cause: error)
        }
        guard let format = formats.first,
          let description = CMAudioFormatDescriptionGetStreamBasicDescription(format),
          description.pointee.mChannelsPerFrame == 1,
          audioProperties.estimatedDataRate <= Double(low.audioRate)
        else { return .transcode }
      }
    }
    return VideoPassthroughEligibility.decision(video: videoProperties, audio: audioProperties)
  }

  func makeStreams(
    videoTrack: AVAssetTrack,
    audioTrack: AVAssetTrack?,
    decision: VideoExportDecision,
    reader: AVAssetReader,
    writer: AVAssetWriter
  ) async throws -> [AssetWriterStream] {
    var step = VideoExportStep.videoSetup
    do {
      let videoStream: AssetWriterStream
      switch decision {
      case .passthrough:
        videoStream = try await makePassthroughStream(
          track: videoTrack,
          mediaType: .video,
          reader: reader,
          writer: writer
        )
      case .transcode:
        videoStream = try await makeVideoStream(track: videoTrack, reader: reader, writer: writer)
      }
      guard let audioTrack else { return [videoStream] }

      step = .audioSetup
      let audioStream: AssetWriterStream
      switch decision {
      case .passthrough:
        audioStream = try await makePassthroughStream(
          track: audioTrack,
          mediaType: .audio,
          reader: reader,
          writer: writer
        )
      case .transcode:
        audioStream = try await makeAudioStream(track: audioTrack, reader: reader, writer: writer)
      }
      return [videoStream, audioStream]
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      throw error as? VideoExportFailure ?? VideoExportFailure(step: step, cause: error)
    }
  }

  private static func codecFourCCs(for track: AVAssetTrack) async throws -> [UInt32] {
    let descriptions = try await track.load(.formatDescriptions)
    return descriptions.map(CMFormatDescriptionGetMediaSubType)
  }

  private func makePassthroughStream(
    track: AVAssetTrack,
    mediaType: AVMediaType,
    reader: AVAssetReader,
    writer: AVAssetWriter
  ) async throws -> AssetWriterStream {
    let descriptions = try await track.load(.formatDescriptions)
    let sourceFormatHint = descriptions.first
    let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    readerOutput.alwaysCopiesSampleData = false
    guard reader.canAdd(readerOutput) else {
      throw VideoExportFailure.rejected(
        mediaType == .audio ? .audioReader : .videoReader,
        "Unable to add the passthrough reader output", underlying: reader.error)
    }
    reader.add(readerOutput)

    let writerInput = AVAssetWriterInput(
      mediaType: mediaType,
      outputSettings: nil,
      sourceFormatHint: sourceFormatHint
    )
    writerInput.expectsMediaDataInRealTime = false
    if mediaType == .video {
      writerInput.transform = try await track.load(.preferredTransform)
    }
    guard writer.canAdd(writerInput) else {
      throw VideoExportFailure.rejected(
        mediaType == .audio ? .audioWriter : .videoWriter,
        "Unable to add the passthrough writer input", underlying: writer.error)
    }
    writer.add(writerInput)

    return AssetWriterStream(input: writerInput, output: readerOutput, label: mediaType.rawValue)
  }
}
