import CoreModels
import Foundation
import RepositoryContracts

extension ChatSendCoordinator {
  @discardableResult
  public func sendExerciseNote(
    in conversationID: UUID, reference: ExerciseRefV1, note: String, english: Bool,
    visit: MessageVisit? = nil
  ) -> String {
    enqueue(
      .exerciseNote(body: reference.body(note: note, english: english), reference: reference),
      in: conversationID, clientID: Self.makeClientID(), visit: visit ?? MessageVisit(kind: "note"))
  }

  public func sendEdited(_ draft: BlockedChatDraft, text: String) throws -> String {
    guard draft.allows(text) else { throw SetRefSendError.messageTooLong }
    switch draft.attachment {
    case .none:
      return sendText(in: draft.conversationID, text: text)
    case .exercise(let reference, let english):
      return sendExerciseNote(
        in: draft.conversationID, reference: reference, note: text, english: english)
    case .set(let intent):
      return sendSetRef(
        SetRefSendIntent(
          conversationID: intent.conversationID, clientID: Self.makeClientID(),
          setRef: intent.setRef,
          body: SetRefCanonicalFormatter.body(for: intent.setRef, note: text), video: intent.video))
    }
  }

  func sendDraft(_ item: ChatOutboxItem) async throws -> ChatMessage {
    switch item.draft {
    case .text(let text):
      return try await repository.sendText(
        in: item.conversationID,
        text: text,
        clientID: item.clientID
      )
    case .exerciseNote(let body, let reference):
      return try await repository.sendExerciseNote(
        in: item.conversationID, body: body, exerciseRef: reference, clientID: item.clientID)
    case .video(let video):
      return try await repository.sendVideo(
        in: item.conversationID, video: video, clientID: item.clientID,
        progress: { [weak self] progress in
          await self?.updateVideoProgress(item, progress: progress)
        })
    case .image(let imageData):
      return try await repository.sendImage(
        in: item.conversationID,
        imageData: imageData,
        clientID: item.clientID
      )
    }
  }

}
