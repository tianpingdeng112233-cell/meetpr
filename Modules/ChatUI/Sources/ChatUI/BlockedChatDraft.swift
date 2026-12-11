import CoreModels
import Foundation

public struct BlockedChatDraft: Sendable {
  enum Attachment: Sendable {
    case none
    case set(SetRefSendIntent)
    case exercise(ExerciseRefV1, english: Bool)
  }

  let conversationID: UUID
  let attachment: Attachment
  public let text: String

  public var referenceLabel: String? {
    switch attachment {
    case .none: nil
    case .set(let intent): ChatSetRefDisplayFormatter.firstLine(for: intent.setRef)
    case .exercise(let reference, _): reference.exerciseName
    }
  }

  init?(item: ChatOutboxItem, setRef: SetRefSendIntent?) {
    conversationID = item.conversationID
    if let setRef {
      attachment = .set(setRef)
      let prefix = SetRefCanonicalFormatter.firstLine(for: setRef.setRef) + "\n"
      text = setRef.body.hasPrefix(prefix) ? String(setRef.body.dropFirst(prefix.count)) : ""
      return
    }
    switch item.draft {
    case .text(let body):
      attachment = .none
      text = body
    case .exerciseNote(let body, let reference):
      let english = body.hasPrefix("[Exercise note]")
      attachment = .exercise(reference, english: english)
      text = String(body.dropFirst(reference.body(note: "", english: english).count))
    case .image, .video:
      return nil
    }
  }

  public func allows(_ edited: String) -> Bool {
    switch attachment {
    case .none:
      return !edited.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && edited.count <= SetRefMessageLengthPolicy.maximumBodyUTF16Count
    case .set(let intent):
      return SetRefMessageLengthPolicy.isAllowed(
        SetRefCanonicalFormatter.body(for: intent.setRef, note: edited))
    case .exercise(let reference, let english):
      return !edited.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && reference.body(note: edited, english: english).utf16.count <= 2_000
    }
  }
}

/// Each rejected message gets a separate turn in the composer. New typing resumes
/// after the student sends or dismisses those drafts.
public struct ChatComposerDrafts: Sendable {
  public var text = ""
  public private(set) var editing: BlockedChatDraft?
  private var queued: [(BlockedChatDraft, String)] = []
  private var interrupted = ""

  public init() {}

  @discardableResult
  public mutating func restore(_ draft: BlockedChatDraft, submittedText: String? = nil) -> Bool {
    let submitted = submittedText ?? draft.text
    let exceedsLimit =
      !text.isEmpty
      && (submitted + "\n" + text).count > SetRefMessageLengthPolicy.maximumBodyUTF16Count
    if editing != nil {
      queued.append((draft, submitted))
    } else {
      interrupted = text
      editing = draft
      text = submitted
    }
    return exceedsLimit
  }

  public mutating func finishEditing() {
    if queued.isEmpty {
      editing = nil
      text = interrupted
      interrupted = ""
    } else {
      (editing, text) = queued.removeFirst()
    }
  }
}
