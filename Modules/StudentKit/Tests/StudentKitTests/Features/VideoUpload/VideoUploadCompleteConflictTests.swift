import Foundation
import Networking
import Testing

@testable import StudentKit

@Test func uploadManagerReconcilesReadyComplete409AsUploaded() async throws {
  let harness = VideoUploadHarness()
  await harness.service.setCompleteError(VideoUploadCompleteConflict(status: .ready))

  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL,
    setLogID: UUID(),
    studentID: UUID()
  )
  _ = try await waitForStatus(harness.repository, id: record.id, oneOf: [.uploaded])

  #expect(await harness.service.abortCount == 0)
}

@Test(arguments: [VideoUploadRemoteStatus.aborted, .failed])
func uploadManagerRebuildsThreeTimesForTerminalComplete409(
  status: VideoUploadRemoteStatus
) async throws {
  let harness = VideoUploadHarness()
  await harness.service.setCompleteError(VideoUploadCompleteConflict(status: status))

  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL,
    setLogID: UUID(),
    studentID: UUID()
  )
  _ = try await waitForStatus(harness.repository, id: record.id, oneOf: [.failed])

  #expect(await harness.service.calls.filter { $0.hasPrefix("complete:") }.count == 4)
  #expect(await harness.service.abortCount == 4)
}

@Test(arguments: [VideoUploadRemoteStatus?.some(.completing), .none])
func uploadManagerRetriesTransientComplete409(
  status: VideoUploadRemoteStatus?
) async throws {
  let harness = VideoUploadHarness()
  await harness.service.setCompleteErrors([VideoUploadCompleteConflict(status: status)])

  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL,
    setLogID: UUID(),
    studentID: UUID()
  )
  _ = try await waitForStatus(harness.repository, id: record.id, oneOf: [.uploaded])

  #expect(await harness.service.calls.filter { $0.hasPrefix("complete:") }.count == 2)
  #expect(await harness.service.partAttempts.values.allSatisfy { $0 == 1 })
  #expect(await harness.service.abortCount == 0)
}

@Test func complete409PayloadDecodesBackendStatus() {
  let ready = APIError.httpStatus(
    409,
    Data(#"{"error":"UPLOAD_INVALID_STATE","status":"ready"}"#.utf8)
  )
  let completing = APIError.httpStatus(
    409,
    Data(#"{"error":"UPLOAD_INVALID_STATE","status":"completing"}"#.utf8)
  )
  let malformed = APIError.httpStatus(409, Data("not-json".utf8))

  #expect(VideoUploadCompleteConflict(apiError: ready).status == .ready)
  #expect(VideoUploadCompleteConflict(apiError: completing).status == .completing)
  #expect(VideoUploadCompleteConflict(apiError: malformed).status == nil)
}

@Test func invalidPartsRetriesOnlyCompleteAndNetworkErrorsDoNotSpendItsBudget() async throws {
  let harness = VideoUploadHarness()
  let mismatch = APIError.httpStatus(400, Data(#"{"error":"UPLOAD_INVALID_PARTS"}"#.utf8))
  await harness.service.setCompleteErrors([
    mismatch, APIError.httpStatus(503, Data()), mismatch, mismatch,
  ])
  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  _ = try await waitForStatus(harness.repository, id: record.id, oneOf: [.uploaded])
  #expect(await harness.service.calls.filter { $0.hasPrefix("complete:") }.count == 5)
  #expect(await harness.service.partAttempts.values.allSatisfy { $0 == 1 })
  #expect(await harness.service.abortCount == 0)
}

@Test func repeatedPartMismatchExhaustsThreeRebuiltSessions() async throws {
  let harness = VideoUploadHarness()
  await harness.service.setCompleteError(
    APIError.httpStatus(400, Data(#"{"error":"UPLOAD_INVALID_PARTS"}"#.utf8)))
  let record = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  _ = try await waitForStatus(harness.repository, id: record.id, oneOf: [.failed])
  #expect(await harness.service.calls.filter { $0.hasPrefix("complete:") }.count == 16)
  #expect(await harness.service.calls.filter { $0.hasPrefix("initiate:") }.count == 4)
}

@Test func missingRemoteAfterPartProgressDoesNotExhaustRebuilds() async throws {
  let harness = VideoUploadHarness()
  await harness.service.setCompleteErrors(
    Array(repeating: APIError.httpStatus(404, Data()), count: 4))
  let video = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  let result = try await waitForStatus(
    harness.repository, id: video.id, oneOf: [.uploaded, .failed])
  #expect(result.status == .uploaded)
}

@Test(arguments: [1, 2])
func expiredSessionsCountOnlyConsecutiveRebuildsWithoutPartProgress(failingPart: Int) async throws {
  let harness = VideoUploadHarness()
  // Expire the original session first, then expire four rebuilt sessions after part 1.
  let failures = failingPart == 1 ? [1: 4] : [1: 1, 2: 4]
  await harness.service.setSignatureFailures(failures)
  let video = try await harness.manager.enqueue(
    sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
  let result = try await waitForStatus(
    harness.repository, id: video.id, oneOf: [.uploaded, .failed])
  #expect(result.status == (failingPart == 1 ? .failed : .uploaded))
  #expect(await harness.service.partAttempts[1] == (failingPart == 1 ? 4 : 6))
}
