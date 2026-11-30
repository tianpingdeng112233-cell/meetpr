import CoreModels
import Foundation
import Observation
import RepositoryContracts

@Observable
@MainActor
public final class FeedbackInboxViewModel {
  public enum State: Equatable, Sendable {
    case idle
    case loading
    case loaded([CoachFeedback])
    case error(String)
  }

  public private(set) var state: State = .idle

  private let repository: any StudentFeedbackRepository
  private let markerRepository: any VideoMarkerRepository
  private var removedFeedback: [UUID: CoachFeedback] = [:]
  private var currentStudentID: UUID?

  public init(
    repository: any StudentFeedbackRepository,
    // Optional-with-nil: a public default argument is emitted into the
    // caller and would require it to link RepositoryContracts directly.
    markerRepository: (any VideoMarkerRepository)? = nil
  ) {
    self.repository = repository
    self.markerRepository = markerRepository ?? InMemoryVideoMarkerRepository()
  }

  public var items: [CoachFeedback] {
    guard case .loaded(let items) = state else {
      return []
    }
    return items
  }

  public var unreadCount: Int {
    items.filter { $0.readAt == nil }.count
  }

  public var hasFinishedLoading: Bool {
    if case .loaded = state {
      return true
    }
    return false
  }

  public var isLoadedEmpty: Bool {
    if case .loaded(let items) = state {
      return items.isEmpty
    }
    return false
  }

  public func load(studentID: UUID) async {
    _ = await refresh(studentID: studentID)
  }

  func refresh(studentID: UUID, allowingCache: Bool = true) async -> [CoachFeedback]? {
    if currentStudentID != studentID {
      currentStudentID = studentID
      removedFeedback = [:]
      state = .idle
    }
    let isInitialLoad = state == .idle
    if isInitialLoad { state = .loading }
    do {
      return try await fetchItems(studentID: studentID, allowingCache: allowingCache)
    } catch {
      guard currentStudentID == studentID else { return nil }
      if error.isTaskCancellation {
        if isInitialLoad, state == .loading { state = .idle }
        return nil
      }
      if case .loaded = state { return nil }
      state = .error(error.localizedDescription)
      return nil
    }
  }

  private func fetchItems(studentID: UUID, allowingCache: Bool = true) async throws
    -> [CoachFeedback]?
  {
    let response = try await repository.fetchInbox(
      studentID: studentID, allowingCache: allowingCache)
    guard currentStudentID == studentID else { return nil }
    let items = response.map { item in
      if item.isRemoved { removedFeedback[item.id] = item }
      return removedFeedback[item.id] ?? item
    }
    state = .loaded(items)
    return items
  }

  public func markRead(_ item: CoachFeedback) async {
    do {
      try await repository.markRead(feedbackID: item.id)
      guard currentStudentID == item.studentID else { return }
      _ = try await fetchItems(studentID: item.studentID)
    } catch {
      // A cancelled mark-read task must leave the loaded inbox intact.
      if currentStudentID != item.studentID || error.isTaskCancellation { return }
      state = .error(error.localizedDescription)
    }
  }

  /// Exchanges a fresh URL both for the initial tap and for in-player expiry retry.
  public func playbackURL(videoID: UUID) async throws -> URL {
    try await repository.playbackURL(videoID: videoID)
  }

  /// Marker availability is optional while the endpoint rolls out: a 404 or
  /// transport failure hides the marker surface without blocking playback.
  /// Any other error keeps the surface visible with a failure line so the
  /// coach's markers never vanish silently.
  public func markers(videoID: UUID) async -> VideoMarkerLoadOutcome {
    do {
      return .loaded(try await markerRepository.markers(videoID: videoID))
    } catch VideoMarkerRepositoryError.unavailable {
      return .hidden
    } catch {
      // Fail safe: only a recognized not-deployed signal hides the surface;
      // cancellation aside, every other error shows a failure line.
      return error.isTaskCancellation ? .hidden : .failed
    }
  }
}

public enum VideoMarkerLoadOutcome: Equatable, Sendable {
  case hidden
  case failed
  case loaded([VideoMarker])
}
