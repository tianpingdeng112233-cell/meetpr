/// Let the decoder finish a frame before asking for the latest handle position.
@MainActor
final class VideoTrimPreviewSeeker {
  private let seek: (Double) async -> Void
  private var task: Task<Void, Never>?
  private(set) var target: Double?

  init(seek: @escaping (Double) async -> Void) {
    self.seek = seek
  }

  func show(_ seconds: Double) {
    target = seconds
    guard task == nil else { return }
    task = Task {
      var frame = seconds
      while !Task.isCancelled {
        await seek(frame)
        guard !Task.isCancelled else { return }
        guard let latest = target, latest != frame else { break }
        frame = latest
      }
      guard !Task.isCancelled else { return }
      target = nil
      task = nil
    }
  }

  func discardPending() {
    task?.cancel()
    task = nil
    target = nil
  }
}
