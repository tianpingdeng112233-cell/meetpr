import CoreModels
import Foundation
import Networking
import Observation

enum DaySkipAction: Equatable {
  case request, withdraw, restore
}

@MainActor @Observable
final class DaySkipSession {
  struct Draft: Identifiable {
    let id = UUID()
    let day: StudentPlanDay
  }

  enum Outcome: Equatable {
    case saved(DaySkip?)
    case failure
    case refresh
  }

  var draft: Draft?
  private var input = ""
  var reason: String {
    get { input }
    set {
      // The API counts Unicode code points, including each scalar of a flag emoji.
      let next = String(newValue.unicodeScalars.prefix(200))
      // The field writes the same text back when it is enabled again after a failed send.
      guard next != input else { return }
      input = next
      failure = nil
    }
  }
  private(set) var busy = false
  private(set) var failure: String?
  var toast: String?
  private var trimmed: String { input.trimmingCharacters(in: .whitespacesAndNewlines) }
  var canSend: Bool { draft != nil && !busy && !trimmed.isEmpty }

  func open(_ day: StudentPlanDay) {
    guard draft == nil, !busy else { return }
    draft = Draft(day: day)
    reason = ""
  }

  func cancel() {
    guard !busy else { return }
    draft = nil
    reason = ""
  }

  func send(using repository: any DaySkipRepository, student: UUID) async -> Outcome {
    guard let draft, canSend else { return .failure }
    return await perform {
      try await repository.requestSkip(
        dayID: draft.day.id, studentID: student, clientID: draft.id, reason: trimmed)
    }
  }

  func remove(using repository: any DaySkipRepository, student: UUID, dayID: UUID) async -> Outcome
  {
    guard !busy, draft == nil else { return .failure }
    return await perform {
      try await repository.removeSkip(dayID: dayID, studentID: student)
      return nil
    }
  }

  private func perform(_ operation: () async throws -> DaySkip?) async -> Outcome {
    busy = true
    failure = nil
    defer { busy = false }
    do {
      let receipt = try await operation()
      draft = nil
      reason = ""
      return .saved(receipt)
    } catch APIError.httpStatus(409, _) {
      draft = nil
      reason = ""
      toast = StudentStrings.localized(.skipChanged)
      return .refresh
    } catch {
      let message: String
      if case APIError.httpStatus(422, _) = error,
        BackendErrorEnvelope.machineCode(from: error) == "CONTENT_BLOCKED"
      {
        message = StudentStrings.localized(.contentBlocked)
      } else if (error as? URLError)?.isConnectivityFailure == true {
        message = StudentStrings.localized(.studentNotificationComponents006)
      } else {
        message = StudentStrings.localized(.todayWorkoutViewModelRecordingError005)
      }
      if draft == nil { toast = message } else { failure = message }
      return .failure
    }
  }
}
