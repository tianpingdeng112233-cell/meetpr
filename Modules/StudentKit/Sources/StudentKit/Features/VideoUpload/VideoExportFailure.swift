import Foundation

/// Fixed vocabulary for the export portion of client_error.code.
enum VideoExportStep: String, Sendable {
  case directory, duration
  case videoTracks = "video_tracks"
  case selectTrack = "select_track"
  case audioTracks = "audio_tracks"
  case strategy
  case createReader = "create_reader"
  case createWriter = "create_writer"
  case videoSetup = "video_setup"
  case audioSetup = "audio_setup"
  case videoReader = "video_reader"
  case videoWriter = "video_writer"
  case audioReader = "audio_reader"
  case audioWriter = "audio_writer"
  case dimensions, transform
  case audioFormat = "audio_format"
  case audioLayout = "audio_layout"
  case startWriter = "start_writer"
  case startReader = "start_reader"
  case appendVideo = "append_video"
  case appendAudio = "append_audio"
  case finishReader = "finish_reader"
  case finishWriter = "finish_writer"
  case outputSize = "output_size"
}

struct VideoExportFailure: Error {
  let step: VideoExportStep
  let cause: any Error
  var operation: String?
  var audio: VideoAudioEncoding?

  static func rejected(
    _ step: VideoExportStep, _ message: String, underlying: (any Error)? = nil,
    audio: VideoAudioEncoding? = nil
  )
    -> Self
  {
    Self(
      step: step, cause: underlying ?? VideoUploadError.exportFailed(message), operation: message,
      audio: audio)
  }

  var uploadError: VideoUploadError {
    if let uploadError = cause as? VideoUploadError { return uploadError }
    let reason = cause.localizedDescription
    return .exportFailed(operation.map { "\($0): \(reason)" } ?? reason)
  }
}

/// The actual AAC writer settings for this attempt, shared with its failure diagnostic.
struct VideoAudioEncoding: Sendable {
  static let outputRateHz = 48_000
  static let defaultBitRate = 96_000
  let inputRateHz: Double
  let channels: Int
  var bitRate = defaultBitRate

  var diagnosticCode: String {
    // Whole Hz is sufficient to identify the encoder configuration.
    let input = (1...999_999).contains(inputRateHz) ? String(Int(inputRateHz.rounded())) : "other"
    return "\(input)A\(Self.outputRateHz / 1_000)B\(bitRate / 1_000)C\(channels)"
  }
}
