import CoreModels
import Foundation
import RepositoryContracts
import Testing

@testable import StudentKit

@Test func terminalTeardownInvalidatesSuspendedRecoveryChunkWriter() async throws {
  let notifier = RecordingUploadFailureNotifier()
  let harness = VideoUploadHarness(
    configuration: VideoUploadHarness.testConfiguration(maxConcurrentParts: 2),
    failureNotifier: notifier
  )
  let record = try makeGenerationRaceRecord(harness: harness)
  try writeGenerationRaceFixture(record: record, harness: harness)
  try await harness.repository.save(record)
  await harness.service.suspendNextSchedulePart()
  let completionCounter = RecoveryLockedCounter()
  BackgroundUploadCompletionRegistry.shared.store(
    identifier: harness.service.backgroundSessionIdentifier
  ) {
    completionCounter.increment()
  }

  await harness.manager.recoverInterruptedUploads(studentID: record.studentID)
  await harness.service.finishBackgroundEvents()
  try await waitUntil { await harness.service.schedulePartAttemptCount == 1 }

  let chunkDirectory = generationRaceChunkDirectory(record: record, harness: harness)
  #expect(FileManager.default.fileExists(atPath: chunkDirectory.path))
  let generation = try #require(await harness.manager.uploadGenerations[record.id])
  await harness.manager.transitionToTerminalFailure(record, generation: generation)
  #expect(!FileManager.default.fileExists(atPath: chunkDirectory.path))

  await harness.service.releaseScheduledParts()
  try await waitUntil { completionCounter.value == 1 }

  let failed = try #require(try await harness.repository.fetch(id: record.id))
  #expect(failed.status == .failed)
  #expect(failed.uploadRetryCount == 0)
  #expect(!FileManager.default.fileExists(atPath: chunkDirectory.path))
  #expect(await notifier.notifiedCounts == [1])
  #expect(await harness.service.cancelPartsCount == 1)
  #expect(await harness.service.calls.filter { $0.hasPrefix("schedule:") } == ["schedule:2"])
}

@Test func staleRecoveryLoopCannotInterfereWithImmediateRetryOfSameRecord() async throws {
  let harness = VideoUploadHarness(
    configuration: VideoUploadHarness.testConfiguration(maxConcurrentParts: 2)
  )
  let record = try makeGenerationRaceRecord(harness: harness)
  try writeGenerationRaceFixture(record: record, harness: harness)
  try await harness.repository.save(record)
  await harness.service.suspendNextSchedulePart()
  let completionCounter = RecoveryLockedCounter()
  BackgroundUploadCompletionRegistry.shared.store(
    identifier: harness.service.backgroundSessionIdentifier
  ) {
    completionCounter.increment()
  }

  await harness.manager.recoverInterruptedUploads(studentID: record.studentID)
  await harness.service.finishBackgroundEvents()
  try await waitUntil { await harness.service.schedulePartAttemptCount == 1 }
  let generation = try #require(await harness.manager.uploadGenerations[record.id])
  await harness.manager.transitionToTerminalFailure(record, generation: generation)
  #expect(await harness.manager.uploadGenerations[record.id] != nil)

  await harness.service.setHangOnParts(true)
  await harness.manager.retry(attachmentID: record.id)
  try await waitUntil {
    let calls = await harness.service.calls
    let partAttempts = await harness.service.partAttempts
    return calls.filter { $0.hasPrefix("initiate:") }.count == 1
      && !partAttempts.isEmpty
  }

  await harness.service.releaseScheduledParts()
  try await waitUntil {
    let scheduledCount = await harness.service.scheduledPartIdentifiers.count
    return completionCounter.value == 1 && scheduledCount == 1
  }

  try await assertStaleBackgroundEventIsAcknowledged(recordID: record.id, harness: harness)

  let retried = try #require(try await harness.repository.fetch(id: record.id))
  let chunkDirectory = generationRaceChunkDirectory(record: record, harness: harness)
  #expect(retried.status == .uploading)
  #expect(retried.uploadRetryCount == 0)
  #expect(retried.uploadedParts.isEmpty)
  #expect(FileManager.default.fileExists(atPath: chunkDirectory.path))
  #expect(await harness.service.cancelPartsCount == 2)

  await harness.manager.remove(attachmentID: record.id)
  #expect(await harness.manager.uploadGenerations[record.id] != nil)
}

@Test func uploadGenerationNeverReusesAReclaimedValue() async {
  let harness = VideoUploadHarness()
  let firstRecordID = UUID()
  let secondRecordID = UUID()

  let first = await harness.manager.advanceUploadGeneration(recordID: firstRecordID)
  await harness.manager.reclaimUploadGeneration(first, recordID: firstRecordID)
  let second = await harness.manager.advanceUploadGeneration(recordID: secondRecordID)
  let rebuilt = await harness.manager.advanceUploadGeneration(recordID: firstRecordID)

  #expect(first < second)
  #expect(second < rebuilt)
}

@Test func foregroundWriterDoesNotRecreatePartsAfterRemovalDuringUploadingSave() async throws {
  let service = MockVideoUploadService()
  let repository = GatedVideoAttachmentRepository()
  let filesDirectory = FileManager.default.temporaryDirectory.appending(
    path: "foreground-generation-race-\(UUID().uuidString)",
    directoryHint: .isDirectory
  )
  let manager = VideoUploadManager(
    service: service,
    exporter: MockVideoExporter(),
    repository: repository,
    configuration: VideoUploadHarness.testConfiguration(),
    filesDirectory: filesDirectory
  )
  let sourceURL = try makeTemporaryVideoSource()
  await repository.suspendNextSave(of: .uploading)

  let record = try await manager.enqueue(
    sourceURL: sourceURL,
    setLogID: UUID(),
    studentID: UUID()
  )
  try await waitUntil { await repository.saveStarted }

  let chunkDirectory = filesDirectory.appending(
    path: "\(record.id.uuidString).parts",
    directoryHint: .isDirectory
  )
  await manager.remove(attachmentID: record.id)
  #expect(!FileManager.default.fileExists(atPath: chunkDirectory.path))

  await repository.releaseSave()
  try await waitUntil { await manager.activeUploads[record.id] == nil }

  #expect(!FileManager.default.fileExists(atPath: chunkDirectory.path))
  #expect(await repository.fetch(id: record.id) == nil)
  #expect(await service.calls.isEmpty)
}

enum UploadHandoffEvent: CaseIterable {
  case sessionEnd, networkWake, activation

  func deliver(to manager: VideoUploadManager, service: MockVideoUploadService, studentID: UUID)
    async throws
  {
    switch self {
    case .sessionEnd: try await finishSession(service)
    case .networkWake:
      let token = BackgroundUploadCompletionRegistry.shared.beginEvent(
        identifier: service.backgroundSessionIdentifier)
      await manager.receiveBackgroundEvent(.recoveryWake(studentID: studentID, token: token))
    case .activation: await manager.resumeInForeground(studentID: studentID)
    }
  }
}

@Test(arguments: [false, true], UploadHandoffEvent.allCases)
func backgroundDrainLeavesRetainedSourceForExport(manualRetry: Bool, event: UploadHandoffEvent)
  async throws
{
  let repository = GatedVideoAttachmentRepository()
  let service = MockVideoUploadService()
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let manager = VideoUploadManager(
    service: service, exporter: MockVideoExporter(), repository: repository,
    configuration: VideoUploadHarness.testConfiguration(), filesDirectory: directory)
  let studentID = UUID()
  let setLogID = UUID()
  await manager.recoverInterruptedUploads(studentID: studentID)
  let source = try makeTemporaryVideoSource()
  defer { try? FileManager.default.removeItem(at: source) }
  var record = try await manager.retainForSet(
    sourceURL: source, draftID: UUID(), studentID: studentID, trainingDate: Date())
  let id = record.id
  if manualRetry {
    record.pendingDraftID = nil
    record.setLogID = setLogID
    record.status = .failed
    record.uploadGeneration = 3
    await repository.save(record)
  }

  // Both paths publish a bound, pending record before the export task takes ownership.
  await repository.suspendNextSave(of: .pending)
  let handoff = Task {
    if manualRetry {
      await manager.retry(attachmentID: id)
    } else {
      _ = try await manager.bindPending(recordID: id, setLogID: setLogID)
    }
  }
  try await waitUntil { await repository.saveStarted }
  do {
    try await event.deliver(to: manager, service: service, studentID: studentID)
    #expect(await manager.activeUploads[id] == nil)
    #expect(await service.calls.isEmpty)
    let retained = try #require(await manager.retainedSourceURL(recordID: id))
    #expect(try Data(contentsOf: retained) == Data(contentsOf: source))
  } catch {
    await repository.releaseSave()
    throw error
  }
  let interim = await repository.fetch(id: id)
  await repository.releaseSave()
  #expect(interim?.status == .pending)
  #expect(interim?.setLogID == setLogID)
  try await handoff.value

  let result = try await waitForStatus(repository, id: id, oneOf: [.uploaded, .failed])
  #expect(result.status == .uploaded)
  #expect(result.setLogID == setLogID)
  #expect(await service.calls.filter { $0.hasPrefix("initiate:") }.count == 1)
}

private func finishSession(_ service: MockVideoUploadService) async throws {
  let finished = RecoveryLockedCounter()
  BackgroundUploadCompletionRegistry.shared.store(identifier: service.backgroundSessionIdentifier) {
    finished.increment()
  }
  await service.finishBackgroundEvents()
  try await waitUntil { finished.value == 1 }
}

private func makeGenerationRaceRecord(harness: VideoUploadHarness) throws -> VideoAttachment {
  let recordID = UUID()
  let targets = try (1...3).map { partNumber in
    VideoUploadPartTarget(
      partNumber: partNumber,
      url: try #require(URL(string: "https://oss.test/parts/\(partNumber)"))
    )
  }
  return VideoAttachment(
    id: recordID,
    setLogID: UUID(),
    studentID: UUID(),
    remoteAttachmentID: harness.service.remoteAttachmentID,
    status: .uploading,
    contentType: "video/mp4",
    durationSeconds: 10,
    sizeBytes: 2_560,
    localFileName: "\(recordID.uuidString).mp4",
    recordedAt: Date(),
    uploadPartCount: 3,
    uploadPartTargets: targets,
    uploadedParts: [VideoUploadedPart(partNumber: 1, etag: "etag-1")]
  )
}

private func assertStaleBackgroundEventIsAcknowledged(
  recordID: UUID,
  harness: VideoUploadHarness
) async throws {
  let staleIdentifier = try #require(await harness.service.scheduledPartIdentifiers.first)
  let currentGeneration = try #require(await harness.manager.uploadGenerations[recordID])
  #expect(staleIdentifier.generation != currentGeneration)
  let counter = RecoveryLockedCounter()
  BackgroundUploadCompletionRegistry.shared.store(
    identifier: harness.service.backgroundSessionIdentifier
  ) {
    counter.increment()
  }
  await harness.service.emitBackgroundEvent(
    BackgroundVideoPartEvent(identifier: staleIdentifier, result: .success("stale-etag-2"))
  )
  BackgroundUploadCompletionRegistry.shared.markEventsDelivered(
    identifier: harness.service.backgroundSessionIdentifier
  )
  try await waitUntil { counter.value == 1 }
}

private func writeGenerationRaceFixture(
  record: VideoAttachment,
  harness: VideoUploadHarness
) throws {
  try FileManager.default.createDirectory(
    at: harness.filesDirectory,
    withIntermediateDirectories: true
  )
  let fileName = try #require(record.localFileName)
  try Data(repeating: 0xAB, count: 2_560).write(
    to: harness.filesDirectory.appending(path: fileName)
  )
}

private func generationRaceChunkDirectory(
  record: VideoAttachment,
  harness: VideoUploadHarness
) -> URL {
  harness.filesDirectory.appending(
    path: "\(record.id.uuidString).parts",
    directoryHint: .isDirectory
  )
}

private actor GatedVideoAttachmentRepository: VideoAttachmentRepository {
  private var storage: [UUID: VideoAttachment] = [:]
  private var suspendedStatus: VideoAttachment.Status?
  private var saveContinuation: CheckedContinuation<Void, Never>?
  private(set) var saveStarted = false

  func suspendNextSave(of status: VideoAttachment.Status) {
    suspendedStatus = status
  }

  func releaseSave() {
    saveContinuation?.resume()
    saveContinuation = nil
  }

  func save(_ attachment: VideoAttachment) async {
    storage[attachment.id] = attachment
    if attachment.status == suspendedStatus {
      suspendedStatus = nil
      saveStarted = true
      await withCheckedContinuation { continuation in
        saveContinuation = continuation
      }
    }
  }

  func persistUploadedPart(
    _ part: VideoUploadedPart,
    recordID: UUID,
    expectedUploadGeneration: Int
  ) -> VideoAttachment? {
    guard var attachment = storage[recordID],
      attachment.uploadGeneration == expectedUploadGeneration
    else { return nil }
    attachment.uploadedParts.removeAll { $0.partNumber == part.partNumber }
    attachment.uploadedParts.append(part)
    attachment.uploadedParts.sort { $0.partNumber < $1.partNumber }
    storage[recordID] = attachment
    return attachment
  }

  func fetch(id: UUID) -> VideoAttachment? {
    storage[id]
  }

  func fetch(setLogID: UUID) -> [VideoAttachment] {
    storage.values.filter { $0.setLogID == setLogID }
  }

  func fetchAll(studentID: UUID) -> [VideoAttachment] {
    storage.values.filter { $0.studentID == studentID }
  }

  func delete(id: UUID) {
    storage[id] = nil
  }

  func playbackURL(for attachment: VideoAttachment) -> URL? {
    nil
  }
}
