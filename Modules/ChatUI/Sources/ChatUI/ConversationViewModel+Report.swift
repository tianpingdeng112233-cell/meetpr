import CoreModels
import Foundation
import RepositoryContracts

public enum ReportStep: Sendable { case selection, reason }

extension ConversationViewModel {
  public func beginReport(refreshFeedback: (@MainActor () async -> [CoachFeedback]?)? = nil) {
    guard reportStep == nil else { return }
    reportStep = .selection
    fetchReportFeedback = refreshFeedback
    startReportReviews()
  }

  public var isWaitingForReportReview: Bool {
    selectedReportItems.contains { pendingReportReviews.contains($0.kind) }
  }

  private func startReportReviews() {
    if reportMessageReview == nil {
      pendingReportReviews.insert(.message)
      reportMessageReview = Task {
        defer { if !Task.isCancelled { pendingReportReviews.remove(.message) } }
        return await recheckMessages()
      }
    }
    if reportFeedbackReview == nil, let fetchReportFeedback {
      pendingReportReviews.insert(.feedback)
      reportFeedbackReview = Task {
        defer { if !Task.isCancelled { pendingReportReviews.remove(.feedback) } }
        guard let feedback = await fetchReportFeedback(), !Task.isCancelled else { return false }
        updateReportedFeedback(feedback)
        return true
      }
    }
  }

  private func selectedItemsReviewed() async -> Bool {
    startReportReviews()
    if selectedReportItems.contains(where: { $0.kind == .message }),
      await !refreshLoadedReportMessages()
    {
      reportMessageReview = nil
      return false
    }
    if selectedReportItems.contains(where: { $0.kind == .feedback }),
      await reportFeedbackReview?.value != true
    {
      reportFeedbackReview = nil
      return false
    }
    return true
  }

  @discardableResult
  public func refreshLoadedReportMessages() async -> Bool {
    await reportMessageReview?.value ?? false
  }

  private func recheckMessages() async -> Bool {
    guard let oldest = messages.first?.seq, var newest = messages.last?.seq else { return true }
    do {
      while reportStep != nil && !Task.isCancelled {
        let query =
          try newest == Int.max
          ? ChatMessageQuery.latest(limit: pageLimit)
          : ChatMessageQuery.before(seq: newest + 1, limit: pageLimit)
        let page = try await repository.fetchMessages(in: conversationID, query: query)
        guard !Task.isCancelled else { return false }
        let removals = page.messages.filter {
          $0.isRemoved && message(withID: $0.id)?.seq == $0.seq
        }
        if !removals.isEmpty { merge(removals, obtainedAt: now()) }
        guard let first = page.messages.map(\.seq).min(), first > oldest, first <= newest,
          page.hasMore
        else { return true }
        newest = first - 1
      }
      return false
    } catch {
      handle(error)
      return false
    }
  }

  public func reportItem(for message: ChatMessage) -> ReportItem? {
    guard message.senderID != currentUserID, message.conversationID == conversationID,
      !message.isRemoved
    else { return nil }
    return ReportItem(kind: .message, id: message.id)
  }

  public func reportItem(for feedback: CoachFeedback, coachID: UUID?) -> ReportItem? {
    guard feedback.coachID == coachID, feedback.studentID == currentUserID, !feedback.isRemoved,
      !removedReportFeedbackIDs.contains(feedback.id)
    else { return nil }
    return ReportItem(kind: .feedback, id: feedback.id)
  }

  public func updateReportedFeedback(_ feedback: [CoachFeedback]) {
    removedReportFeedbackIDs.formUnion(feedback.lazy.filter(\.isRemoved).map(\.id))
    selectedReportItems.removeAll {
      $0.kind == .feedback && removedReportFeedbackIDs.contains($0.id)
    }
  }

  public func toggleReportItem(_ item: ReportItem) {
    guard reportStep == .selection else { return }
    if let index = selectedReportItems.firstIndex(of: item) {
      selectedReportItems.remove(at: index)
    } else if selectedReportItems.count < 50 {
      switch item.kind {
      case .message:
        guard !removedMessageIDs.contains(item.id), message(withID: item.id)?.isRemoved != true
        else { return }
      case .feedback:
        guard !removedReportFeedbackIDs.contains(item.id) else { return }
      }
      selectedReportItems.append(item)
    }
  }

  public func showReportReasons() {
    guard reportStep == .selection else { return }
    reportStep = .reason
  }

  public func backToReportSelection() {
    guard !isSubmittingReport else { return }
    reportFailed = false
    reportStep = .selection
  }

  public func cancelReport() {
    guard !isSubmittingReport else { return }
    resetReport()
  }

  private static let explanationLimit = 500

  public func updateReportExplanation(_ input: String) {
    var length = 0
    reportExplanation = String(
      input.prefix { character in
        length += character.utf16.count
        return length <= Self.explanationLimit
      })
  }

  @discardableResult
  public func submitReport() async -> Bool {
    guard reportStep == .reason, let reportReason, !isSubmittingReport,
      reportExplanation.utf16.count <= Self.explanationLimit
    else { return false }
    isSubmittingReport = true
    reportFailed = false
    defer { isSubmittingReport = false }
    guard await selectedItemsReviewed() else {
      reportFailed = true
      return false
    }
    do {
      let explanation = reportExplanation.trimmingCharacters(in: .whitespacesAndNewlines)
      try await repository.submitReport(
        in: conversationID, reason: reportReason,
        explanation: explanation.isEmpty ? nil : explanation,
        items: selectedReportItems)
      resetReport()
      return true
    } catch {
      // An item can be removed while the student sits on the reason page (backend 422
      // INVALID_REPORT_ITEM). Drop the settled reviews so a retry re-checks the
      // selection and releases removed items; reason and note stay as typed.
      reportMessageReview = nil
      reportFeedbackReview = nil
      reportFailed = true
      return false
    }
  }

  private func resetReport() {
    reportMessageReview?.cancel()
    reportFeedbackReview?.cancel()
    reportMessageReview = nil
    reportFeedbackReview = nil
    pendingReportReviews.removeAll()
    fetchReportFeedback = nil
    selectedReportItems = []
    reportReason = nil
    reportExplanation = ""
    reportFailed = false
    reportStep = nil
  }
}
