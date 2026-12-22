import CoreModels
import Foundation
import RepositoryContracts

@testable import StudentKit

enum MockServiceError: Error, Equatable {
  case partFailed
  case initiateFailed
  case exportFailed
}

struct TimeoutError: Error {}

enum LocalDeletionTestError: Error {
  case forcedFailure
}

/// Deterministic exporter: ignores the source and writes `exportedBytes` of
/// filler to the destination.
struct MockVideoExporter: VideoExporting {
  var duration: Double = 30
  var exportedBytes: Int = 2_560

  func durationSeconds(of sourceURL: URL) async throws -> Double {
    duration
  }

  func export(from sourceURL: URL, to destinationURL: URL) async throws {
    try Data(repeating: 0xAB, count: exportedBytes).write(to: destinationURL)
  }
}

struct FailingVideoExporter: VideoExporting {
  func durationSeconds(of sourceURL: URL) async throws -> Double {
    30
  }

  func export(from sourceURL: URL, to destinationURL: URL) async throws {
    throw MockServiceError.exportFailed
  }
}

actor RecoveringVideoExporter: VideoExporting {
  private var shouldFail = true
  private(set) var exportAttempts = 0

  func allowExports() {
    shouldFail = false
  }

  func durationSeconds(of sourceURL: URL) async throws -> Double {
    30
  }

  func export(from sourceURL: URL, to destinationURL: URL) async throws {
    exportAttempts += 1
    guard !shouldFail else {
      throw VideoUploadError.exportFailed("forced test failure")
    }
    try Data(repeating: 0xAB, count: 2_560).write(to: destinationURL)
  }
}

private let uploadWaitMilliseconds = 30_000

// Count time spent in each probe and waiting for the main actor, not just poll intervals.
private func sleepUntilNextPoll(deadline: ContinuousClock.Instant) async throws {
  try await Task.sleep(until: min(deadline, .now + .milliseconds(10)), clock: .continuous)
}

func waitForStatus(
  _ repository: any VideoAttachmentRepository,
  id: UUID,
  oneOf statuses: Set<VideoAttachment.Status>,
  timeoutMilliseconds: Int = uploadWaitMilliseconds
) async throws -> VideoAttachment {
  let deadline = ContinuousClock.now + .milliseconds(timeoutMilliseconds)
  while ContinuousClock.now < deadline {
    if let record = try await repository.fetch(id: id), statuses.contains(record.status) {
      return record
    }
    try await sleepUntilNextPoll(deadline: deadline)
  }
  throw TimeoutError()
}

func waitUntil(
  timeoutMilliseconds: Int = uploadWaitMilliseconds,
  _ condition: () async throws -> Bool
) async throws {
  let deadline = ContinuousClock.now + .milliseconds(timeoutMilliseconds)
  while ContinuousClock.now < deadline {
    if try await condition() {
      return
    }
    try await sleepUntilNextPoll(deadline: deadline)
  }
  throw TimeoutError()
}

/// MainActor twin of `waitUntil` so view-model state can be polled without
/// shipping the non-Sendable view model across isolation domains.
@MainActor
func waitUntilOnMain(
  timeoutMilliseconds: Int = uploadWaitMilliseconds,
  _ condition: @MainActor () async throws -> Bool
) async throws {
  let deadline = ContinuousClock.now + .milliseconds(timeoutMilliseconds)
  while ContinuousClock.now < deadline {
    if try await condition() {
      return
    }
    try await sleepUntilNextPoll(deadline: deadline)
  }
  throw TimeoutError()
}
