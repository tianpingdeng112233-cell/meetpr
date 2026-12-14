import CoreModels
import DesignSystem
import Foundation
import SwiftUI

@MainActor
public struct SetRefSharePicker: View {
  private let context: SetRefSharingContext
  private let conversationID: UUID
  private let coordinator: ChatSendCoordinator
  private let initialSetLogID: UUID?
  private let onBlocked: (@MainActor (BlockedChatDraft) -> Void)?
  @State private var recovered: BlockedChatDraft?
  private let onStaged: @MainActor () -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var presentation = SetRefPickerPresentation()
  @State private var visit: MessageVisit?
  @State private var sent = false
  @State private var question = ""
  @State private var isLoading = true
  @State private var isConfirming = false
  @State private var errorMessage: String?

  public init(
    context: SetRefSharingContext,
    conversationID: UUID,
    coordinator: ChatSendCoordinator,
    initialSetLogID: UUID? = nil,
    recoveredDraft: BlockedChatDraft? = nil,
    onBlocked: (@MainActor (BlockedChatDraft) -> Void)? = nil,
    onStaged: @escaping @MainActor () -> Void
  ) {
    self.context = context
    self.conversationID = conversationID
    self.coordinator = coordinator
    self.initialSetLogID = initialSetLogID
    self.onStaged = onStaged
    self.onBlocked = onBlocked
    _recovered = State(initialValue: recoveredDraft)
    _question = State(initialValue: recoveredDraft?.text ?? "")
    _errorMessage = State(initialValue: recoveredDraft == nil ? nil : ChatStrings.contentBlocked)
  }

  public var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: MeetPRSpacing.base) {
          if let recovered {
            Text(recovered.referenceLabel ?? ChatStrings.trainingShare).font(.headline)
          } else if isLoading {
            ProgressView().frame(maxWidth: .infinity)
          } else if presentation.candidates.isEmpty {
            Text(errorMessage ?? ChatStrings.noShareableSetsDescription)
              .font(.MeetPR.body)
          } else {
            Text(ChatStrings.setRefPrompt)
              .font(.MeetPR.body)
            ForEach(presentation.groups) { group in
              SetRefExerciseCard(group: group, presentation: presentation) { candidate in
                presentation.select(candidate.id)
                visit?.select(candidate, explicit: true)
                errorMessage = nil
              }
            }
            if let video = presentation.selectedCandidate?.video {
              SetRefVideoStatus(video: video)
            }
          }
          if recovered != nil || (!isLoading && !presentation.candidates.isEmpty) {
            Text(ChatStrings.setRefQuestion)
              .font(.MeetPR.bodyEmphasis)
            TextField(ChatStrings.setRefQuestionPlaceholder, text: $question, axis: .vertical)
              .font(.MeetPR.body)
              .lineLimit(3...6)
              .padding(MeetPRSpacing.md)
              .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: MeetPRRadius.md))
              .accessibilityIdentifier("chat.setRef.question")
            if let errorMessage {
              Text(errorMessage)
                .font(.MeetPR.footnote)
                .foregroundStyle(Color.MeetPR.danger)
            }
          }
        }
        .padding(MeetPRSpacing.base)
        .disabled(isConfirming)
      }
      .background(Color.MeetPR.bgBase)
      .foregroundStyle(Color.MeetPR.textPrimary)
      .safeAreaInset(edge: .bottom) {
        VStack(spacing: MeetPRSpacing.sm) {
          if let summary = presentation.sendSummary {
            Text(summary)
              .font(.MeetPR.footnote)
              .fixedSize(horizontal: false, vertical: true)
          }
          Button(action: confirm) {
            HStack {
              if isConfirming { ProgressView() }
              Text(ChatStrings.sendToCoach)
                .font(.MeetPR.bodyEmphasis)
            }
            .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.minimumHitTarget)
            .padding(.vertical, MeetPRSpacing.sm)
            .foregroundStyle(Color.MeetPR.ctaText)
            .background(Color.MeetPR.goldCTA, in: .rect(cornerRadius: MeetPRRadius.lg))
          }
          .buttonStyle(PressScaleButtonStyle())
          .disabled(isConfirming || !(recovered?.allows(question) ?? presentation.canSend))
          .accessibilityIdentifier("chat.setRef.confirm")
        }
        .padding(MeetPRSpacing.base)
        .background(Color.MeetPR.bgBase)
      }
      #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .principal) {
          Text(ChatStrings.askCoach).font(.MeetPR.headline)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(ChatStrings.close) { dismiss() }
            .font(.MeetPR.body)
            .disabled(isConfirming)
        }
      }
    }
    .interactiveDismissDisabled(isConfirming)
    .task {
      visit = MessageVisit(kind: "share")
      visit?.record("open")
      if recovered == nil { await loadCandidates() }
    }
    .onDisappear { if !sent { visit?.record("exit") } }
  }

  private func loadCandidates() async {
    do {
      let selection = try await context.loadSelection()
      guard !Task.isCancelled else { return }
      presentation.load(candidates: selection.candidates, initialSetLogID: initialSetLogID)
      visit?.coverage(selection)
    } catch {
      guard !Task.isCancelled else { return }
      visit?.coverage(nil)
      errorMessage = ChatStrings.trainingLoadFailed
    }
    isLoading = false
  }

  private func confirm() {
    guard !isConfirming else { return }
    isConfirming = true
    errorMessage = nil
    Task {
      defer { isConfirming = false }
      do {
        let clientID: String
        if let recovered {
          clientID = try coordinator.sendEdited(recovered, text: question)
        } else {
          guard let candidate = presentation.selectedCandidate else { return }
          if candidate.video == nil {
            let current = try await context.loadSelection()
            guard let refreshed = current.candidates.first(where: { $0.id == candidate.id }),
              refreshed.video == nil
            else {
              presentation.load(candidates: current.candidates, initialSetLogID: candidate.id)
              errorMessage = ChatStrings.trainingShareFailed
              return
            }
          }
          let intent = try coordinator.makeSetRefIntent(
            in: conversationID, candidate: candidate, note: question)
          visit?.select(candidate, explicit: false)
          clientID = coordinator.sendSetRef(intent, visit: visit)
        }
        sent = true
        // The presenting screen owns late responses, even after the picker is dismissed.
        if let onBlocked {
          onStaged()
          if let draft = await coordinator.takeBlockedDraft(in: conversationID, clientID: clientID)
          {
            onBlocked(draft)
          }
        } else if let draft = await coordinator.takeBlockedDraft(
          in: conversationID, clientID: clientID)
        {
          recovered = draft
          question = draft.text
          errorMessage = ChatStrings.contentBlocked
        } else {
          onStaged()
        }
      } catch SetRefSendError.messageTooLong {
        errorMessage = ChatStrings.messageTooLong
      } catch {
        errorMessage = ChatStrings.trainingShareFailed
      }
    }
  }
}

private struct SetRefExerciseCard: View {
  let group: SetRefPickerGroup
  let presentation: SetRefPickerPresentation
  let select: (SetRefShareCandidate) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.md) {
      HStack(alignment: .firstTextBaseline) {
        Text(group.exerciseName).font(.MeetPR.bodyEmphasis)
        Spacer(minLength: MeetPRSpacing.xs)
        if let weekCode = group.weekCode {
          Text(weekCode).font(.MeetPR.monoLabel)
        }
      }
      LazyVGrid(
        columns: Array(
          repeating: GridItem(.flexible(), spacing: MeetPRSpacing.xs),
          count: presentation.gridColumnCount), spacing: MeetPRSpacing.sm
      ) {
        ForEach(group.candidates) { candidate in
          if let cell = presentation.cell(for: candidate) {
            SetRefCandidateCell(
              cell: cell, isSelected: candidate.id == presentation.selectedCandidateID,
              select: { select(candidate) }
            )
            .accessibilityIdentifier("chat.setRef.candidate.\(candidate.id.uuidString)")
          }
        }
      }
    }
    .padding(MeetPRSpacing.md)
    .background(Color.MeetPR.surfaceElevated, in: .rect(cornerRadius: MeetPRRadius.lg))
  }
}

private struct SetRefCandidateCell: View {
  let cell: SetRefPickerCell
  let isSelected: Bool
  let select: () -> Void

  var body: some View {
    Button(action: select) {
      VStack(alignment: .leading, spacing: MeetPRSpacing.xs) {
        Text(cell.setLabel).font(.MeetPR.footnote)
        Text(cell.load).font(.MeetPR.body(size: MeetPRFontMetrics.size14, weight: .semibold))
        Text(cell.status).font(.MeetPR.caption).foregroundStyle(Color.MeetPR.textSecondary)
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.minimumHitTarget, alignment: .leading)
      .padding(MeetPRSpacing.sm)
      .background(isSelected ? Color.MeetPR.surfaceCard : Color.clear)
      .clipShape(.rect(cornerRadius: MeetPRRadius.md))
      .overlay {
        RoundedRectangle(cornerRadius: MeetPRRadius.md)
          .stroke(
            isSelected ? Color.MeetPR.textPrimary : Color.MeetPR.borderDefault,
            lineWidth: isSelected ? 2 : 1)
      }
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

private struct SetRefVideoStatus: View {
  let video: SetRefShareVideo

  var body: some View {
    Label(status, systemImage: video.state == .failed ? "exclamationmark.triangle" : "video")
      .font(.MeetPR.footnote)
      .foregroundStyle(video.state == .failed ? Color.MeetPR.danger : Color.MeetPR.textPrimary)
  }

  private var status: String {
    switch video.state {
    case .uploading: ChatStrings.videoUploading
    case .ready: ChatStrings.videoReady
    case .failed: ChatStrings.videoFailed
    }
  }
}
