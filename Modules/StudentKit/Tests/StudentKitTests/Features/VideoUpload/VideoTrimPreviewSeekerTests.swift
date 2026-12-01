import Testing

@testable import StudentKit

@MainActor
private final class FrameDecoder {
  let frames = AsyncStream<Double>.makeStream()
  private var completions: [CheckedContinuation<Void, Never>] = []

  func seek(_ seconds: Double) async {
    await withCheckedContinuation { continuation in
      completions.append(continuation)
      frames.continuation.yield(seconds)
    }
  }

  func finishFrame() {
    completions.removeFirst().resume()
  }
}

@Test @MainActor func fastTrimDragLetsEachFrameFinishAndThenShowsTheLatestBoundary() async {
  let decoder = FrameDecoder()
  var frames = decoder.frames.stream.makeAsyncIterator()
  let preview = VideoTrimPreviewSeeker(seek: decoder.seek)
  preview.show(2)
  #expect(await frames.next() == 2)
  preview.show(4)
  preview.show(6)
  decoder.finishFrame()
  #expect(await frames.next() == 6)
  preview.show(3.25)
  decoder.finishFrame()
  #expect(await frames.next() == 3.25)
  decoder.finishFrame()
}

@Test @MainActor func interruptedPreviewCannotConsumeTheNextDragAtTheSameBoundary() async {
  let decoder = FrameDecoder()
  var frames = decoder.frames.stream.makeAsyncIterator()
  let preview = VideoTrimPreviewSeeker(seek: decoder.seek)
  preview.show(2)
  #expect(await frames.next() == 2)
  preview.discardPending()
  preview.show(2)
  #expect(await frames.next() == 2)
  decoder.finishFrame()
  preview.show(4)
  decoder.finishFrame()
  #expect(await frames.next() == 4)
  decoder.finishFrame()
}
