import CoreModels
import Foundation
import Networking
import Observation
import RepositoryContracts

/// Shared completion gate for 102 sets and 101 video delivery. Only an intent
/// authorized after set synchronization may reach the completion endpoint.
@Observable @MainActor final class WorkoutCompletionGate {
  private struct Intent: Codable {
    let dayID: UUID
    var actualCompletionDate: String?
    var fill: [DayCompletionFill]?
    // Nil on pre-135 intents, where a nil fill meant automatic completion.
    var finishLater: Bool?
    var preparingSets: Bool?
    var dateUsedForSets: Bool?
    var requestedAt: Date?
    var completionID: UUID?
    var completedAt: Date?
    var source: String?
    var confirmedActualDate: String?
    var videoWait: VideoWait?
  }

  struct VideoWait: Codable, Equatable {
    let trainingDate: Date
    let startedAt: Date
    var timeoutNotified = false
    var scope: WorkoutVideoScope?
  }

  func requestedAt(dayID: UUID) -> Date {
    intents.first { $0.dayID == dayID }?.requestedAt ?? Date()
  }

  func videoWait(dayID: UUID) -> VideoWait? {
    intents.first { $0.dayID == dayID }?.videoWait
  }

  func waitForVideos(
    dayID: UUID, trainingDate: Date, startedAt: Date, scope: WorkoutVideoScope? = nil
  ) throws {
    guard active, let index = intents.firstIndex(where: { $0.dayID == dayID }) else { return }
    guard intents[index].videoWait == nil else { return }
    var next = intents
    next[index].videoWait = VideoWait(
      trainingDate: trainingDate, startedAt: startedAt, scope: scope)
    try save(next)
    intents = next
  }

  func rememberVideoScope(_ scope: WorkoutVideoScope, dayID: UUID) throws {
    guard active, let index = intents.firstIndex(where: { $0.dayID == dayID }),
      let wait = intents[index].videoWait, wait.scope != scope
    else { return }
    var next = intents
    next[index].videoWait?.scope = scope
    try save(next)
    intents = next
  }

  let studentID: UUID
  var recoveryLogs: (any StudentAddedLogRepository)?
  var onDiscardFinishLater: (@MainActor (UUID, Date?) -> Void)?
  private let storage: any SetSyncStorage
  private var intents: [Intent]
  private var inFlight: Set<UUID> = []
  private var clearedInFlight: Set<UUID> = []
  private var active = true
  private var generation = 0

  func start() { active = true }
  func stop() {
    active = false
    generation += 1
  }

  init(studentID: UUID, storage: any SetSyncStorage) throws {
    self.studentID = studentID
    self.storage = storage
    intents =
      try storage.read(account: studentID, name: "completion")
      .map { try JSONDecoder().decode([Intent].self, from: $0) } ?? []
    let pending = intents.filter { $0.completedAt == nil || $0.videoWait != nil }
    if pending.count != intents.count {
      try save(pending)
      intents = pending
    }
  }

  var pendingDays: [UUID] {
    intents.filter { $0.completedAt == nil && $0.preparingSets != true }.map(\.dayID)
  }

  func finishesLater(dayID: UUID) -> Bool {
    intents.first { $0.dayID == dayID }?.finishLater == true
  }

  func fill(dayID: UUID) -> [DayCompletionFill]? {
    intents.first { $0.dayID == dayID }?.fill
  }

  func actualCompletionDate(dayID: UUID) -> String? {
    intents.first { $0.dayID == dayID }?.actualCompletionDate
  }

  func request(
    dayID: UUID, actualCompletionDate: String? = nil, fill: [DayCompletionFill]? = nil,
    finishLater: Bool = false
  ) throws {
    guard active else { throw CancellationError() }
    if let index = intents.firstIndex(where: { $0.dayID == dayID }) {
      let previous = intents[index]
      guard previous.actualCompletionDate == actualCompletionDate else {
        throw PlanDayCompletionError.unavailable
      }
      // An explicit "mark all done" captures the current rows, including an
      // empty override list. Automatic retries read the saved intent directly.
      let changed =
        (previous.finishLater == true) != finishLater
        || (fill != nil && previous.fill != fill)
      guard previous.preparingSets == true || changed else { return }
      guard previous.completedAt == nil, !inFlight.contains(dayID) else {
        throw PlanDayCompletionError.unavailable
      }
      var next = intents
      next[index].preparingSets = false
      next[index].fill = fill
      next[index].finishLater = finishLater
      try save(next)
      intents = next
      return
    }
    let next =
      intents + [
        Intent(
          dayID: dayID, actualCompletionDate: actualCompletionDate, fill: fill,
          finishLater: finishLater, requestedAt: Date())
      ]
    try save(next)
    intents = next
  }

  func discardFinishLater(dayID: UUID) throws {
    guard finishesLater(dayID: dayID), pendingDays.contains(dayID) else { return }
    // Stop a suspended preflight, but keep the slot and video receipt route
    // until an already-sent completion has a definitive outcome.
    if inFlight.contains(dayID) {
      clearedInFlight.insert(dayID)
      try save(intents)
      return
    }
    let localCompletion = videoWait(dayID: dayID)?.startedAt
    try forget(dayID: dayID)
    onDiscardFinishLater?(dayID, localCompletion)
  }

  func canResume(dayID: UUID) -> Bool {
    pendingDays.contains(dayID) && !clearedInFlight.contains(dayID)
  }

  private func finishAttempt(dayID: UUID) {
    inFlight.remove(dayID)
    guard clearedInFlight.remove(dayID) != nil, pendingDays.contains(dayID) else { return }
    let localCompletion = videoWait(dayID: dayID)?.startedAt
    intents.removeAll { $0.dayID == dayID }
    onDiscardFinishLater?(dayID, localCompletion)
  }

  func forget(dayID: UUID) throws {
    guard active else { throw CancellationError() }
    let next = intents.filter { $0.dayID != dayID }
    try save(next)
    intents = next
  }

  func completeIfReady(
    dayID: UUID, setsSynced: Bool, videosDelivered: Bool,
    complete: @MainActor () async throws -> PlanDayCompletion
  ) async throws -> PlanDayCompletion? {
    guard active, setsSynced, videosDelivered, !inFlight.contains(dayID),
      intents.contains(where: {
        $0.dayID == dayID && $0.completedAt == nil && $0.preparingSets != true
      })
    else { return nil }
    inFlight.insert(dayID)
    let sendingGeneration = generation
    defer { finishAttempt(dayID: dayID) }
    let result: PlanDayCompletion
    do {
      result = try await complete()
    } catch {
      if active, generation == sendingGeneration, !clearedInFlight.contains(dayID),
        Self.definitelyRejected(error)
      {
        try resetRejectedResume(dayID: dayID)
      }
      throw error
    }
    guard active, generation == sendingGeneration, !Task.isCancelled else { return nil }
    var next = intents
    if let index = next.firstIndex(where: { $0.dayID == dayID }), next[index].videoWait != nil {
      next[index].completionID = result.id
      next[index].completedAt = result.completedAt
      next[index].source = result.source
      next[index].confirmedActualDate = result.actualCompletionDate
    } else {
      next.removeAll { $0.dayID == dayID }
    }
    do {
      try save(next)
    } catch {
      // The server accepted this cleared attempt. Keep its receipt for the
      // next notification pass even if storage is temporarily unavailable.
      if clearedInFlight.contains(dayID) { intents = next }
      throw error
    }
    intents = next
    return result
  }

  var notificationDays: [UUID] {
    intents.filter { $0.completedAt != nil && $0.videoWait != nil }.map(\.dayID)
  }

  func completedResult(dayID: UUID) -> PlanDayCompletion? {
    guard let intent = intents.first(where: { $0.dayID == dayID }),
      let date = intent.completedAt
    else { return nil }
    return PlanDayCompletion(
      id: intent.completionID ?? dayID, dayID: dayID, studentID: studentID,
      source: intent.source ?? "manual", completedAt: date,
      actualCompletionDate: intent.confirmedActualDate)
  }

  func markTimeoutScheduled(dayID: UUID) throws {
    guard active, let index = intents.firstIndex(where: { $0.dayID == dayID }),
      intents[index].videoWait?.timeoutNotified == false
    else { return }
    var next = intents
    next[index].videoWait?.timeoutNotified = true
    try save(next)
    intents = next
  }

  func resetCancelledTimeout(dayID: UUID) throws {
    guard active, let index = intents.firstIndex(where: { $0.dayID == dayID }),
      intents[index].videoWait?.timeoutNotified == true
    else { return }
    var next = intents
    next[index].videoWait?.timeoutNotified = false
    try save(next)
    intents = next
  }

  static func definitelyRejected(_ error: any Error) -> Bool {
    if case APIError.httpStatus(400, _) = error { return true }
    if case APIClientError.httpStatus(400, _) = error { return true }
    return error is PlanDayCompletionError
  }

  private func resetRejectedResume(dayID: UUID) throws {
    guard let index = intents.firstIndex(where: { $0.dayID == dayID }) else { return }
    if intents[index].dateUsedForSets == true {
      var next = intents
      next[index].preparingSets = true
      next[index].videoWait = nil
      try save(next)
      intents = next
    } else {
      try forget(dayID: dayID)
    }
  }

  private func save(_ next: [Intent]) throws {
    // Keep a cleared attempt in memory only. A restart may recover its real
    // receipt, but must never replay it against newly recorded sets.
    let durable = next.filter { $0.completedAt != nil || !clearedInFlight.contains($0.dayID) }
    try storage.write(JSONEncoder().encode(durable), account: studentID, name: "completion")
  }
}

extension SetSyncQueue {
  /// A response may have been lost before process death. If the day is still
  /// open, a restored "do later" needs at least one confirmed prescribed result.
  func recoveredCompletion(dayID: UUID, plans: any StudentPlanRepository) async throws
    -> PlanDayCompletion?
  {
    let day: StudentPlanDay?
    if completionGate.finishesLater(dayID: dayID) {
      let initialRevision = revision
      guard let plan = try await plans.fetchPlan(containing: dayID, studentID: studentID),
        let target = plan.days.first(where: { $0.id == dayID })
      else { throw CancellationError() }
      if target.completedAt == nil {
        guard let logs = completionGate.recoveryLogs else { throw CancellationError() }
        let history = try await logs.fetchAllLogs(
          studentID: studentID, in: TodayWorkoutViewModel.planRange(for: plan, now: Date()))
        guard history.isAuthoritative, revision == initialRevision, !Task.isCancelled,
          completionGate.finishesLater(dayID: dayID), pendingCount(dayID: dayID) == 0
        else { throw CancellationError() }
        let rows = TodayWorkoutViewModel.makeDrafts(for: target, existingLogs: history.planned)
        guard TrainingSetProgress(rows).done > 0 else {
          try completionGate.discardFinishLater(dayID: dayID)
          throw CancellationError()
        }
      }
      day = target
    } else {
      guard completionGate.fill(dayID: dayID) == nil,
        completionGate.actualCompletionDate(dayID: dayID) == nil
      else { return nil }
      day = try await plans.fetchDay(studentID: studentID, dayID: dayID)
    }
    guard let day, let date = day.completedAt else { return nil }
    return PlanDayCompletion(
      id: dayID, dayID: dayID, studentID: studentID,
      source: day.completionSource ?? "manual", completedAt: date)
  }
}
