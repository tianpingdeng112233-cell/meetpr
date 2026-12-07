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

  static func rejected(_ step: VideoExportStep, _ message: String, underlying: (any Error)? = nil)
    -> Self
  {
    Self(
      step: step, cause: underlying ?? VideoUploadError.exportFailed(message), operation: message)
  }

  var uploadError: VideoUploadError {
    if let uploadError = cause as? VideoUploadError { return uploadError }
    let reason = cause.localizedDescription
    return .exportFailed(operation.map { "\($0): \(reason)" } ?? reason)
  }
}
