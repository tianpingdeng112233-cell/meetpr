import Analytics
import CoreModels
import Foundation
import Testing

@testable import ChatUI

extension ChatSendCoordinatorSetRefTests {
  func setRefSource(weightKg: String = "100.00") -> SetRefSourceSnapshot {
    SetRefSourceSnapshot(
      source: .logged,
      exerciseName: "低杠位深蹲",
      setNumber: 3,
      setTotal: 5,
      weightKg: weightKg,
      reps: 5,
      repsMax: nil,
      rpe: "8.0",
      dayDate: "2026-07-27",
      setLogId: chatTestUUID(20),
      planSetId: nil
    )
  }

  @Test func noteConfirmationBeforeConversationIsIdempotent() throws {
    let sample = MessageSample()
    let visit = try #require(MessageVisit(kind: "note", recorder: sample.recorder))
    let staged = visit.confirmed()
    staged.confirmed().record("failed")
    #expect(sample.items.map { $0["stage"] } == [.enumCase("confirm"), .enumCase("failed")])
    #expect(sample.items.first?["visit_id"] == sample.items.last?["visit_id"])
  }

  @Test func plannedWithVideoRequiresServerLogBeforeSending() async throws {
    let repository = TestChatRepository()
    let coordinator = ChatSendCoordinator(repository: repository, currentUserID: currentUserID)
    let planned = SetRefSourceSnapshot(
      source: .planned, exerciseName: "Squat", setNumber: 3, setTotal: 5,
      weightKg: "100", reps: 5, repsMax: nil, rpe: nil, dayDate: "2026-07-27",
      setLogId: nil, planSetId: chatTestUUID(99))
    let bound = setRefSource()
    let video = SetRefShareVideo(
      state: .uploading, boundSource: { bound },
      resolve: { .ready(videoID: chatTestUUID(31)) })
    let intent = try coordinator.makeSetRefIntent(
      in: conversationID, candidate: .init(id: chatTestUUID(99), source: planned, video: video),
      note: "test")
    coordinator.sendSetRef(intent)
    _ = await coordinator.takeBlockedDraft(in: conversationID, clientID: intent.clientID)
    #expect(await repository.sentSetRefs.first?.source == .logged)
    #expect(await repository.sentSetRefs.first?.setLogId == bound.setLogId)
    #expect(await repository.setRefBodies.first?.contains("test") == true)
    #expect(await repository.setRefVideoIDs == [chatTestUUID(31)])
  }

  @Test func failedAttachmentMustRecoverBeforeRetrySendsSameIntent() async throws {
    actor Upload {
      var attempts = 0
      func resolve() -> SetRefVideoSelection? {
        attempts += 1
        return attempts == 1 ? nil : .ready(videoID: chatTestUUID(31))
      }
    }
    let repository = TestChatRepository()
    let coordinator = ChatSendCoordinator(repository: repository, currentUserID: currentUserID)
    let upload = Upload()
    let candidate = SetRefShareCandidate(
      id: chatTestUUID(30), source: setRefSource(),
      video: SetRefShareVideo(state: .failed) { await upload.resolve() })
    let intent = try coordinator.makeSetRefIntent(
      in: conversationID, candidate: candidate, note: nil)
    #expect(await upload.attempts == 0)
    coordinator.sendSetRef(intent)
    _ = await coordinator.takeBlockedDraft(in: conversationID, clientID: intent.clientID)
    let item = try #require(coordinator.outbox(in: conversationID).first)
    guard case .failed(let error) = item.state else {
      Issue.record("Expected failure")
      return
    }
    #expect(error as? SetRefSendError == .videoUploadFailed)
    #expect(await repository.setRefClientIDs.isEmpty)
    coordinator.retry(in: conversationID, clientID: intent.clientID)
    coordinator.retry(in: conversationID, clientID: intent.clientID)
    _ = await coordinator.takeBlockedDraft(in: conversationID, clientID: intent.clientID)
    #expect(await repository.setRefClientIDs == [intent.clientID])
    #expect(await repository.setRefVideoIDs == [chatTestUUID(31)])
    #expect(await upload.attempts == 2)
  }

}

final class MessageSample: @unchecked Sendable {
  private let lock = NSLock()
  private var stored = [StudentProperties]()
  var items: [StudentProperties] { lock.withLock { stored } }
  var recorder: StudentRecorder {
    StudentRecorder { [self] _, event in lock.withLock { stored.append(event) } }
  }
}
