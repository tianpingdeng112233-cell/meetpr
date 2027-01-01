import CoreModels
import Foundation
import Testing

@testable import StudentKit

@MainActor
@Test func viewModelTracksUploadLifecycleThroughEvents() async throws {
  let harness = VideoUploadHarness()
  let viewModel = VideoAttachmentViewModel(
    manager: harness.manager,
    consentDefaults: makeDefaults()
  )
  let setLogID = UUID()
  let studentID = UUID()

  await viewModel.start(studentID: studentID)
  await viewModel.attach(
    sourceURL: harness.sourceURL, setLogID: setLogID, studentID: studentID)

  try await waitUntilOnMain {
    viewModel.rowStates[setLogID]?.attachment.status == .uploaded
  }
  #expect(viewModel.rowStates[setLogID]?.progress == 1)
  #expect(viewModel.lastErrorMessage == nil)
}

@MainActor
@Test func viewModelSurfacesDurationLimitError() async throws {
  let harness = VideoUploadHarness(exporter: MockVideoExporter(duration: 1_801))
  let viewModel = VideoAttachmentViewModel(
    manager: harness.manager,
    consentDefaults: makeDefaults()
  )
  let setLogID = UUID()

  await viewModel.attach(sourceURL: harness.sourceURL, setLogID: setLogID, studentID: UUID())

  #expect(
    viewModel.lastErrorMessage
      == StudentStrings.replacing(.videoAttachmentViewModel003, values: ["30"]))
  #expect(viewModel.rowStates[setLogID] == nil)
}

@MainActor
@Test func viewModelRemoveClearsRowState() async throws {
  let harness = VideoUploadHarness()
  let viewModel = VideoAttachmentViewModel(
    manager: harness.manager,
    consentDefaults: makeDefaults()
  )
  let setLogID = UUID()
  let studentID = UUID()

  await viewModel.start(studentID: studentID)
  await viewModel.attach(
    sourceURL: harness.sourceURL, setLogID: setLogID, studentID: studentID)
  try await waitUntilOnMain {
    viewModel.rowStates[setLogID]?.attachment.status == .uploaded
  }

  await viewModel.remove(setLogID: setLogID)
  try await waitUntilOnMain {
    viewModel.rowStates[setLogID] == nil
  }
}

@MainActor
@Test func viewModelConsentFlagPersistsToDefaults() throws {
  let defaults = makeDefaults()
  let harness = VideoUploadHarness()
  let viewModel = VideoAttachmentViewModel(manager: harness.manager, consentDefaults: defaults)

  #expect(!viewModel.hasConsented)
  viewModel.recordConsent()
  #expect(viewModel.hasConsented)
  #expect(defaults.bool(forKey: VideoAttachmentViewModel.consentDefaultsKey))
}

@MainActor
@Test func viewModelExposesUploadDurationLimitAndProcessingErrors() {
  let configuration = VideoUploadConfiguration(maxDurationSeconds: 75)
  let harness = VideoUploadHarness(configuration: configuration)
  let viewModel = VideoAttachmentViewModel(
    manager: harness.manager,
    consentDefaults: makeDefaults()
  )

  #expect(viewModel.maxDurationSeconds == 75)
  viewModel.reportVideoProcessingFailure()
  #expect(
    viewModel.lastErrorMessage
      == studentCopy(
        "视频处理失败,请重试", traditional: "影片處理失敗,請重試", english: "Could not process video. Try again"))
}

@MainActor
@Test func viewModelSurfacesMissingLocalVideoWhenRetryCannotRecover() async throws {
  let harness = VideoUploadHarness()
  await harness.service.setDeterministicFailures([1: 1])
  let viewModel = VideoAttachmentViewModel(
    manager: harness.manager,
    consentDefaults: makeDefaults()
  )
  let setLogID = UUID()
  let studentID = UUID()
  await viewModel.start(studentID: studentID)
  await viewModel.attach(
    sourceURL: harness.sourceURL,
    setLogID: setLogID,
    studentID: studentID
  )
  try await waitUntilOnMain {
    viewModel.rowStates[setLogID]?.attachment.status == .failed
  }
  let attachment = try #require(viewModel.rowStates[setLogID]?.attachment)
  let exportedURL = await harness.manager.fileURL(for: attachment)
  try? FileManager.default.removeItem(at: exportedURL)
  if let sourceURL = await harness.manager.retainedSourceURL(recordID: attachment.id) {
    try? FileManager.default.removeItem(at: sourceURL)
  }

  await viewModel.retry(setLogID: setLogID)
  try await waitUntilOnMain {
    viewModel.missingAttachment != nil
  }

  #expect(viewModel.missingAttachment?.id == attachment.id)
  #expect(viewModel.lastErrorMessage == nil)
}

@MainActor
@Test func upgradeShowsLatestAttachmentInsteadOfOlderFailure() async throws {
  let harness = VideoUploadHarness()
  let studentID = UUID()
  let setID = UUID()
  let old = VideoAttachment(
    id: UUID(), setLogID: setID, studentID: studentID, status: .failed,
    contentType: "video/mp4", durationSeconds: 5, sizeBytes: 5,
    recordedAt: Date(timeIntervalSince1970: 1_794_000_000))
  let latest = VideoAttachment(
    id: UUID(), setLogID: setID, studentID: studentID, status: .uploaded,
    contentType: "video/mp4", durationSeconds: 5, sizeBytes: 5,
    recordedAt: old.recordedAt.addingTimeInterval(60))
  try await harness.repository.save(old)
  try await harness.repository.save(latest)
  let model = VideoAttachmentViewModel(manager: harness.manager, consentDefaults: makeDefaults())
  await model.start(studentID: studentID)
  #expect(model.rowStates[setID]?.attachment.id == latest.id)
  model.apply(.updated(old, progress: nil))
  #expect(model.rowStates[setID]?.attachment.id == latest.id)
}

@Test func transferProgressCountsBytesIncludingShortAndInFlightParts() {
  var attachment = VideoAttachment(
    id: UUID(), setLogID: UUID(), studentID: UUID(), status: .uploading,
    contentType: "video/mp4", durationSeconds: 1, sizeBytes: 250, recordedAt: .now,
    uploadPartCount: 3, uploadedParts: [.init(partNumber: 3, etag: "tail")])
  // A restored tail (50 bytes) plus two concurrent PUTs (40 + 10 bytes).
  // The tail may still appear in URLSession while its ETag is already persisted.
  #expect(attachment.uploadFraction(partSize: 100, sentBytes: [1: 40, 2: 10, 3: 50]) == 0.4)
  #expect(attachment.uploadFraction(partSize: 100) == 0.2)
  attachment.sizeBytes = 80
  attachment.uploadPartCount = 1
  attachment.uploadedParts = []
  #expect(attachment.uploadFraction(partSize: 100, sentBytes: [1: 40]) == 0.5)
}

@MainActor
private func makeDefaults() -> UserDefaults {
  let suiteName = "video-vm-tests-\(UUID().uuidString)"
  let defaults = UserDefaults(suiteName: suiteName) ?? .standard
  defaults.removePersistentDomain(forName: suiteName)
  return defaults
}
