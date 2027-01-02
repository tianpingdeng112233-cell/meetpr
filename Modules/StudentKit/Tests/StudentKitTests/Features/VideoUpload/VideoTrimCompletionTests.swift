import AVFoundation
import Foundation
import Testing

@testable import StudentKit

private func makeTempMovieFile() throws -> URL {
  let url = FileManager.default.temporaryDirectory
    .appendingPathComponent("trim-completion-test-\(UUID().uuidString).mov")
  try Data("movie".utf8).write(to: url)
  return url
}

@Test func trimCompletionSaveDeliversEditedURLOnceAndRemovesSource() throws {
  let sourceURL = try makeTempMovieFile()
  let editedURL = try makeTempMovieFile()
  var outcomes: [VideoTrimCompletion.Outcome] = []
  let completion = VideoTrimCompletion(sourceURL: sourceURL) { outcomes.append($0) }

  completion.saved(editedVideoPath: editedURL.path)
  completion.saved(editedVideoPath: editedURL.path)

  #expect(outcomes == [.saved(editedURL)])
  #expect(!FileManager.default.fileExists(atPath: sourceURL.path))
  #expect(FileManager.default.fileExists(atPath: editedURL.path))
  try? FileManager.default.removeItem(at: editedURL)
}

@Test func trimCompletionSaveKeepsSourceWhenEditedInPlace() throws {
  let sourceURL = try makeTempMovieFile()
  var outcomes: [VideoTrimCompletion.Outcome] = []
  let completion = VideoTrimCompletion(sourceURL: sourceURL) { outcomes.append($0) }

  completion.saved(editedVideoPath: sourceURL.path)

  #expect(outcomes == [.saved(sourceURL)])
  #expect(FileManager.default.fileExists(atPath: sourceURL.path))
  try? FileManager.default.removeItem(at: sourceURL)
}

@Test func trimCompletionCancelRemovesSourceAndIgnoresLaterSave() throws {
  let sourceURL = try makeTempMovieFile()
  var outcomes: [VideoTrimCompletion.Outcome] = []
  let completion = VideoTrimCompletion(sourceURL: sourceURL) { outcomes.append($0) }

  completion.cancelled()
  completion.saved(editedVideoPath: sourceURL.path)

  #expect(outcomes == [.cancelled])
  #expect(!FileManager.default.fileExists(atPath: sourceURL.path))
}

@Test func trimCompletionFailureRemovesSourceAndReportsOnce() throws {
  let sourceURL = try makeTempMovieFile()
  var outcomes: [VideoTrimCompletion.Outcome] = []
  let completion = VideoTrimCompletion(sourceURL: sourceURL) { outcomes.append($0) }

  completion.failed()
  completion.failed()

  #expect(outcomes == [.failed])
  #expect(!FileManager.default.fileExists(atPath: sourceURL.path))
}

@Test func failedTrimExportReportsFailureIdempotently() async throws {
  let sourceURL = try makeTempMovieFile()
  var outcomes: [VideoTrimCompletion.Outcome] = []
  let session = VideoTrimSession(
    sourceURL: sourceURL,
    maxDurationSeconds: VideoUploadConfiguration.default.maxDurationSeconds,
    onSave: { outcomes.append(.saved($0)) },
    onCancel: { outcomes.append(.cancelled) },
    onFailure: { outcomes.append(.failed) }
  )
  let selection = VideoTrimSelection(
    sourceDurationSeconds: 1,
    maxDurationSeconds: VideoUploadConfiguration.default.maxDurationSeconds)

  await session.exportTrim(selection: selection, using: FailingVideoTrimExporter())
  await session.exportTrim(selection: selection, using: FailingVideoTrimExporter())

  #expect(outcomes == [.failed])
  #expect(!FileManager.default.fileExists(atPath: sourceURL.path))
}

@Test func singleShotRunsBodyExactlyOnce() {
  let singleShot = SingleShot()
  var runCount = 0

  singleShot.run { runCount += 1 }
  singleShot.run { runCount += 1 }

  #expect(runCount == 1)
}

@Test func recorderTrimWorkingCopyPreservesOriginalUntilEditIsAccepted() throws {
  let originalURL = try makeTempMovieFile()
  let workingURL = try RecorderVideoTrimFiles.makeWorkingCopy(of: originalURL)

  #expect(workingURL != originalURL)
  #expect(try Data(contentsOf: workingURL) == Data(contentsOf: originalURL))
  #expect(FileManager.default.fileExists(atPath: originalURL.path))

  try? FileManager.default.removeItem(at: workingURL)
  try? FileManager.default.removeItem(at: originalURL)
}

@Test func acceptingRecorderTrimRemovesOriginalAndKeepsEditedFile() throws {
  let originalURL = try makeTempMovieFile()
  let editedURL = try makeTempMovieFile()

  RecorderVideoTrimFiles.removeOriginal(originalURL, replacingWith: editedURL)

  #expect(!FileManager.default.fileExists(atPath: originalURL.path))
  #expect(FileManager.default.fileExists(atPath: editedURL.path))
  try? FileManager.default.removeItem(at: editedURL)
}

@Test func trimSuggestionRequiresReadyLongSourceAndResetsForEachVideo() {
  var state = RecorderTrimSuggestionState(isPermanentlyDisabled: false)
  #expect(!state.shouldShow(sourceDuration: 59, isReady: true))
  #expect(!state.shouldShow(sourceDuration: 60, isReady: true))
  #expect(!state.shouldShow(sourceDuration: 61, isReady: false))
  #expect(state.shouldShow(sourceDuration: 61, isReady: true))
  state.dismiss()
  #expect(!state.shouldShow(sourceDuration: 61, isReady: true))
  let next = RecorderTrimSuggestionState(isPermanentlyDisabled: false)
  #expect(next.shouldShow(sourceDuration: 61, isReady: true))
}

@Test func trimSuggestionHonorsPreviousAndNewOptOut() throws {
  let suite = UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  defaults.set(true, forKey: "videoRecorder.neverSuggestTrim")
  let upgraded = RecorderTrimSuggestionState(
    isPermanentlyDisabled: RecorderTrimSuggestionPreference.isPermanentlyDisabled(in: defaults))
  #expect(!upgraded.shouldShow(sourceDuration: 61, isReady: true))
  defaults.removePersistentDomain(forName: suite)
  RecorderTrimSuggestionPreference.disablePermanently(in: defaults)
  let reloaded = try #require(UserDefaults(suiteName: suite))
  #expect(reloaded.bool(forKey: "videoRecorder.neverSuggestTrim"))
}

@Test func trimSessionDismissalAndRecorderShutdownCleanBothOwnedFilesOnce() throws {
  let originalURL = try makeTempMovieFile()
  let workingURL = try RecorderVideoTrimFiles.makeWorkingCopy(of: originalURL)
  var outcomes: [VideoTrimCompletion.Outcome] = []
  let session = VideoTrimSession(
    sourceURL: workingURL,
    maxDurationSeconds: VideoUploadConfiguration.default.maxDurationSeconds,
    onSave: { outcomes.append(.saved($0)) },
    onCancel: { outcomes.append(.cancelled) },
    onFailure: { outcomes.append(.failed) }
  )
  var owner = RecorderReviewFileOwner()
  owner.takeOwnership(of: originalURL)

  session.cancelled()
  session.cancelled()
  owner.removeOwnedReviewFile()
  owner.removeOwnedReviewFile()

  #expect(outcomes == [.cancelled])
  #expect(!FileManager.default.fileExists(atPath: workingURL.path))
  #expect(!FileManager.default.fileExists(atPath: originalURL.path))
}

@Test func realMediaTrimHandoffUsesEditedURLForEveryReviewConsumer() async throws {
  let fixture = try await VideoExportFixture.make(.init(frameCount: 30))
  defer { fixture.remove() }
  let workingURL = try RecorderVideoTrimFiles.makeWorkingCopy(of: fixture.sourceURL)
  let editedURL = fixture.directory.appending(path: "trimmed.mov")
  try FileManager.default.copyItem(at: fixture.sourceURL, to: editedURL)

  var appliedTrimURL: URL?
  let session = VideoTrimSession(
    sourceURL: workingURL,
    maxDurationSeconds: VideoUploadConfiguration.default.maxDurationSeconds,
    onSave: { appliedTrimURL = $0 },
    onCancel: {},
    onFailure: {}
  )
  var owner = RecorderReviewFileOwner()
  owner.takeOwnership(of: fixture.sourceURL)

  session.saved(editedVideoPath: editedURL.path)
  let acceptedURL = try #require(appliedTrimURL)
  owner.replaceReviewFile(with: acceptedURL)

  let playbackURL = try #require(owner.url)
  let photoLibrarySaveURL = playbackURL
  let relinquishedURL = owner.relinquishReviewFile()
  let onPickedURL = try #require(relinquishedURL)
  let duration = try await AVURLAsset(url: playbackURL).load(.duration)
  let videoTracks = try await AVURLAsset(url: playbackURL).loadTracks(withMediaType: .video)

  #expect(playbackURL == editedURL)
  #expect(photoLibrarySaveURL == editedURL)
  #expect(onPickedURL == editedURL)
  #expect(duration.seconds > 0)
  #expect(!videoTracks.isEmpty)
  #expect(!FileManager.default.fileExists(atPath: workingURL.path))
  #expect(!FileManager.default.fileExists(atPath: fixture.sourceURL.path))
  #expect(FileManager.default.fileExists(atPath: editedURL.path))
}

private struct FailingVideoTrimExporter: VideoTrimExporting {
  func export(sourceURL: URL, selection: VideoTrimSelection) async throws -> URL {
    throw Failure.expected
  }

  private enum Failure: Error {
    case expected
  }
}

@Test func dismissDuringExportWinsTheSingleShotAndDeletesTheOrphanOutput() async throws {
  let sourceURL = try makeTempMovieFile()
  var outcomes: [VideoTrimCompletion.Outcome] = []
  let session = VideoTrimSession(
    sourceURL: sourceURL,
    maxDurationSeconds: VideoUploadConfiguration.default.maxDurationSeconds,
    onSave: { outcomes.append(.saved($0)) },
    onCancel: { outcomes.append(.cancelled) },
    onFailure: { outcomes.append(.failed) }
  )
  let exporter = GatedVideoTrimExporter()
  let selection = VideoTrimSelection(
    sourceDurationSeconds: 1,
    maxDurationSeconds: VideoUploadConfiguration.default.maxDurationSeconds)

  let exportTask = Task { @MainActor in
    await session.exportTrim(selection: selection, using: exporter)
  }
  try await waitUntil { await exporter.hasStarted }
  // The cover goes away mid-export exactly as onDisappear does it: cancel the
  // task, then let teardown claim the single shot.
  exportTask.cancel()
  session.cancelled()
  let outputURL = await exporter.release()
  await exportTask.value

  #expect(outcomes == [.cancelled])
  #expect(!FileManager.default.fileExists(atPath: outputURL.path))
  #expect(!FileManager.default.fileExists(atPath: sourceURL.path))
}

@Test func cancelledTrimExportLeavesTheOutcomeToTeardown() async throws {
  let sourceURL = try makeTempMovieFile()
  var outcomes: [VideoTrimCompletion.Outcome] = []
  let session = VideoTrimSession(
    sourceURL: sourceURL,
    maxDurationSeconds: VideoUploadConfiguration.default.maxDurationSeconds,
    onSave: { outcomes.append(.saved($0)) },
    onCancel: { outcomes.append(.cancelled) },
    onFailure: { outcomes.append(.failed) }
  )
  let selection = VideoTrimSelection(
    sourceDurationSeconds: 1,
    maxDurationSeconds: VideoUploadConfiguration.default.maxDurationSeconds)

  await session.exportTrim(selection: selection, using: CancellingVideoTrimExporter())

  #expect(outcomes.isEmpty)
  #expect(FileManager.default.fileExists(atPath: sourceURL.path))
}

@Test func exportCompletingAfterCancellationDiscardsItsOutput() async throws {
  let sourceURL = try makeTempMovieFile()
  var outcomes: [VideoTrimCompletion.Outcome] = []
  let session = VideoTrimSession(
    sourceURL: sourceURL,
    maxDurationSeconds: VideoUploadConfiguration.default.maxDurationSeconds,
    onSave: { outcomes.append(.saved($0)) },
    onCancel: { outcomes.append(.cancelled) },
    onFailure: { outcomes.append(.failed) }
  )
  let exporter = GatedVideoTrimExporter()
  let selection = VideoTrimSelection(
    sourceDurationSeconds: 1,
    maxDurationSeconds: VideoUploadConfiguration.default.maxDurationSeconds)

  let exportTask = Task { @MainActor in
    await session.exportTrim(selection: selection, using: exporter)
  }
  try await waitUntil { await exporter.hasStarted }
  // The export ignores cancellation and returns successfully anyway — the
  // session must still refuse to resurrect a torn-down cover.
  exportTask.cancel()
  let outputURL = await exporter.release()
  await exportTask.value

  #expect(outcomes.isEmpty)
  #expect(!FileManager.default.fileExists(atPath: outputURL.path))
  #expect(FileManager.default.fileExists(atPath: sourceURL.path))
}

private actor GatedVideoTrimExporter: VideoTrimExporting {
  private(set) var hasStarted = false
  private var continuation: CheckedContinuation<Void, Never>?
  private var outputURL: URL?

  func export(sourceURL: URL, selection: VideoTrimSelection) async throws -> URL {
    let outputURL = FileManager.default.temporaryDirectory
      .appending(path: "gated-trim-\(UUID().uuidString).mov")
    try Data([0x01]).write(to: outputURL)
    self.outputURL = outputURL
    hasStarted = true
    await withCheckedContinuation { continuation = $0 }
    return outputURL
  }

  func release() -> URL {
    continuation?.resume()
    continuation = nil
    return outputURL ?? URL(fileURLWithPath: "/dev/null")
  }
}

private struct CancellingVideoTrimExporter: VideoTrimExporting {
  func export(sourceURL: URL, selection: VideoTrimSelection) async throws -> URL {
    throw CancellationError()
  }
}

@Test(arguments: [false, true])
@MainActor func trimSuggestionOnlyRetiresAfterShortenedExport(succeeds: Bool) async throws {
  let suite = UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  var selection = VideoTrimSelection(sourceDurationSeconds: 100, maxDurationSeconds: 90)
  for shorten in [false, true] {
    if shorten { selection.moveEnd(to: 72) }
    let session = VideoTrimSession(
      sourceURL: try makeTempMovieFile(), maxDurationSeconds: 90,
      onSave: { try? FileManager.default.removeItem(at: $0) }, onCancel: {}, onFailure: {})
    if succeeds {
      await session.exportTrim(
        selection: selection, using: SuccessfulTrimExporter(), suggestionDefaults: defaults)
    } else {
      await session.exportTrim(
        selection: selection, using: FailingVideoTrimExporter(), suggestionDefaults: defaults)
    }
    let reloaded = try #require(UserDefaults(suiteName: suite))
    #expect(
      RecorderTrimSuggestionPreference.isPermanentlyDisabled(in: reloaded)
        == (succeeds && shorten))
  }
}

private struct SuccessfulTrimExporter: VideoTrimExporting {
  func export(sourceURL: URL, selection: VideoTrimSelection) async throws -> URL {
    try makeTempMovieFile()
  }
}
