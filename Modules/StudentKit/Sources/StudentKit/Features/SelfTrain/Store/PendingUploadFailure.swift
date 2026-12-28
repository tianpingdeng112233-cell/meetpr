import Foundation
import Observation

/// Keep the process stream alive across switches. Only the training destination consumes the tap.
@MainActor @Observable final class PendingUploadFailure {
  static let shared = PendingUploadFailure(events: UploadFailureNavigation.shared.events)

  init(events: AsyncStream<UploadFailureDestination>? = nil) {
    guard let events else { return }
    Task { [weak self] in
      for await destination in events {
        self?.receive(destination)
      }
    }
  }

  private var owner: UUID?
  private(set) var target: UploadFailureDestination?

  func receive(_ destination: UploadFailureDestination) {
    owner = nil
    target = destination
  }

  func claim(for student: UUID) -> Bool {
    guard target != nil else { return false }
    guard owner == nil || owner == student else {
      target = nil
      return false
    }
    owner = student
    return true
  }

  func consume(for student: UUID) -> UploadFailureDestination? {
    guard claim(for: student) else { return nil }
    defer { target = nil }
    return target
  }
}

extension SelfTrainStore {
  func routeUploadFailure(_ navigation: PendingUploadFailure) async {
    if navigation.claim(for: student) { await goToCoach(upload: navigation) }
  }
}
