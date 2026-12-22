import CoreModels
import Foundation
import Networking
import Observation
import RepositoryContracts

struct WeekDateChange: Codable, Equatable, Sendable {
  let dayID: UUID
  let number: Int
  let from: Date
  let target: Date
}

struct WeekDateBatch: Codable, Identifiable, Sendable {
  let id: UUID
  let planID: UUID
  let week: Int
  let changes: [WeekDateChange]
  let text: String
  let coachID: UUID?
  var saved = false
}

extension StudentPlanDay {
  func moving(to target: Date, coach: Date) -> Self {
    Self(
      id: id, weekNumber: weekNumber, dayOfWeek: dayOfWeek, sortOrder: sortOrder,
      date: scheduledDate, coachDate: target == coach ? nil : coach,
      shiftedToDate: target == scheduledDate ? nil : target, completedAt: completedAt,
      actualCompletionDate: actualCompletionDate, completionSource: completionSource,
      exercises: exercises)
  }
}

extension StudentPlanView {
  func updatingDates(_ update: (StudentPlanDay) -> StudentPlanDay) -> Self {
    Self(
      cycleID: cycleID, weekDateOptions: weekDateOptions, handoff: handoff,
      actualCompletionDateEnabled: actualCompletionDateEnabled, weekIndex: weekIndex,
      startDate: startDate, endDate: endDate, planKind: planKind, publishedAt: publishedAt,
      totalShiftDays: totalShiftDays, latestShiftCreatedAt: latestShiftCreatedAt,
      days: days.map(update))
  }
}

@MainActor @Observable
final class WeekDateSession {
  let studentID: UUID
  let plans: any StudentPlanRepository
  private let file: URL
  private var batches: [WeekDateBatch]
  private var undoID: UUID?
  private var undoable: WeekDateBatch? { batches.first { $0.id == undoID } }

  @ObservationIgnored private(set) var writes = WeekDateWrites()
  var selectionRevision = 0
  var showIntro = false
  var coach: ActiveCoachContext?
  var send: ((String, String) async throws -> Void)?
  @ObservationIgnored weak var workout: TodayWorkoutViewModel?
  private(set) var notice: String?
  private(set) var failure = false
  private var dismiss: Task<Void, Never>?
  private var countdown: Task<Void, Never>?
  private var running: Task<Void, Never>?
  private var pressing = false
  private var deadline: ContinuousClock.Instant?
  private var remaining = Duration.seconds(5)

  var undoText: String? {
    guard let changes = undoable?.changes, let first = changes.first else { return nil }
    if changes.count > 1 {
      return StudentStrings.replacing(.weekDatesCount, values: [String(changes.count)])
    }
    return WeekDateText.weekday(first.from) + " → " + WeekDateText.weekday(first.target)
  }

  func setPressing(_ value: Bool) {
    guard pressing != value else { return }
    pressing = value
    if value, let deadline {
      remaining = ContinuousClock.now.duration(to: deadline)
      countdown?.cancel()
      self.deadline = nil
    } else if !value {
      schedule()
    }
  }

  private func schedule() {
    countdown?.cancel()
    guard !pressing, canUndo else { return }
    let end = ContinuousClock.now.advanced(by: remaining)
    deadline = end
    countdown = Task { [weak self] in
      do { try await Task.sleep(until: end, clock: .continuous) } catch { return }
      self?.commit()
    }
  }

  func visibleWeekChanged(to week: Int) {
    if let undoable, undoable.week != week { commit() }
  }

  func enteredBackground() {
    setPressing(false)
    commit()
  }

  func commit() {
    countdown?.cancel()
    deadline = nil
    undoID = nil
    guard running == nil, !batches.isEmpty else { return }
    running = Task {
      await drain()
      running = nil
    }
  }

  func flush() async {
    commit()
    await running?.value
  }

  private func drain() async {
    guard let repository = plans as? any WeekDateRepository else { return }
    var attempted = Set<UUID>()
    while let batch = batches.first(where: { $0.id != undoID && !attempted.contains($0.id) }) {
      attempted.insert(batch.id)
      if !batch.saved {
        do {
          let result = try await submit(batch, using: repository)
          guard let index = batches.firstIndex(where: { $0.id == batch.id }) else { continue }
          var next = batches
          writes.record(result, for: batch.planID)
          next[index].saved = true
          try? persist(next)
          if let plan = workout?.planProjection, plan.cycleID == batch.planID {
            workout?.applyPlanProjection(result.applying(to: plan))
          }
        } catch {
          try? persist(batches.filter { $0.id != batch.id })
          if case APIError.httpStatus(409, _) = error {
            show(.weekDatesConflict, error: true)
            if let workout, workout.canReloadWeekDates(for: batch.planID) {
              await workout.enterTraining(preservingSelectionFor: batch.planID)
            } else if let refreshed = try? await plans.refreshCurrentPlan(studentID: studentID) {
              workout?.applyPlanProjection(refreshed)
            }
          } else {
            show(.weekDatesFailure, error: true)
          }
          continue
        }
      }
      await deliver(batch)
    }
  }

  private func submit(_ batch: WeekDateBatch, using repository: any WeekDateRepository)
    async throws -> WeekDateResponse
  {
    do {
      return try await repository.saveWeek(batch, studentID: studentID)
    } catch let error as URLError where error.code != .cancelled {
      return try await repository.saveWeek(batch, studentID: studentID)
    }
  }

  private func deliver(_ batch: WeekDateBatch) async {
    if let coach, coach.coachID == batch.coachID, let send {
      do {
        try await send(batch.text, "ios-" + batch.id.uuidString.lowercased())
        show(.weekDatesSent, values: [coach.coachDisplayName])
      } catch let error as ChatRepositoryError
        where error == .bindRequired || error == .contentBlocked || error == .conversationNotFound
      {
        show(.weekDatesSaved)
      } catch {
        // Keep the confirmed date write. A later launch only retries its chat message.
        show(.weekDatesSaved)
        return
      }
    } else {
      show(.weekDatesSaved)
    }
    try? persist(batches.filter { $0.id != batch.id })
  }

  private func show(_ key: StudentStrings.Key, values: [String] = [], error: Bool = false) {
    dismiss?.cancel()
    failure = error
    notice = StudentStrings.replacing(key, values: values)
    dismiss = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(error ? 4 : 2)) } catch { return }
      self?.notice = nil
    }
  }

  var canUndo: Bool { undoable != nil }

  init(
    studentID: UUID, plans: any StudentPlanRepository, directory: URL = .applicationSupportDirectory
  ) {
    self.studentID = studentID
    self.plans = plans
    file = directory.appending(path: "week-dates-\(studentID).json")
    batches = (try? JSONDecoder().decode([WeekDateBatch].self, from: Data(contentsOf: file))) ?? []
  }

  private func persist(_ next: [WeekDateBatch]) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONEncoder().encode(next).write(to: file, options: .atomic)
    batches = next
  }

  func preview(_ plan: StudentPlanView) -> StudentPlanView {
    let edits = batches.filter { !$0.saved && $0.planID == plan.cycleID }.flatMap(\.changes)
    guard !edits.isEmpty else { return plan }
    return plan.updatingDates { day in
      guard let edit = edits.first(where: { $0.dayID == day.id }),
        day.date == edit.from, day.completedAt == nil
      else { return day }
      return day.moving(to: edit.target, coach: day.coachDate ?? day.date)
    }
  }

  func isSaving(planID: UUID, week: Int) -> Bool {
    batches.contains { $0.planID == planID && $0.week == week && !$0.saved && $0.id != undoID }
  }

  func move(_ id: UUID, to target: Date, in plan: StudentPlanView) {
    let visible = preview(plan)
    guard let week = TrainingSequenceLayout.page(days: visible.days, selectedDayID: id).visibleWeek
    else { return }
    if let undoable, undoable.planID != plan.cycleID || undoable.week != week.weekNumber {
      commit()
    }
    guard !isSaving(planID: plan.cycleID, week: week.weekNumber) else { return }
    let moved = week.moving(id, to: target, options: plan.weekDateOptions)
    guard !moved.isEmpty else { return }
    let changes = week.days.compactMap { item -> WeekDateChange? in
      let from = undoable?.changes.first { $0.dayID == item.id }?.from ?? item.day.date
      let destination = moved[item.id] ?? item.day.date
      guard from != destination else { return nil }
      return WeekDateChange(dayID: item.id, number: item.dayNumber, from: from, target: destination)
    }
    guard !changes.isEmpty else {
      undo()
      return
    }
    let batch = WeekDateBatch(
      id: UUID(), planID: plan.cycleID, week: week.weekNumber,
      changes: changes, text: WeekDateText.message(week: week.weekNumber, changes: changes),
      coachID: coach?.coachID)
    do {
      try persist(batches.filter { $0.id != undoID } + [batch])
      undoID = batch.id
      remaining = .seconds(5)
      notice = nil
      schedule()
    } catch { show(.weekDatesFailure, error: true) }
  }

  func undo() {
    guard let undoID else { return }
    do { try persist(batches.filter { $0.id != undoID }) } catch { return }
    countdown?.cancel()
    self.undoID = nil
  }
}

extension TodayWorkoutViewModel {
  func moveTrainingDay(_ id: UUID, to target: Date) {
    guard !isPreviewingPlan, !browsingPastPlan, let planProjection else { return }
    weekDates?.workout = self
    weekDates?.move(id, to: target, in: planProjection)
  }
}

extension WeekDateSession {
  func connect(_ notifications: StudentNotificationsCoordinator?) {
    coach = notifications?.activeCoach
    guard let notifications, let chat = notifications.chatContext,
      chat.sendCoordinator.currentUserID == studentID
    else {
      send = nil
      return
    }
    send = { text, client in
      switch await notifications.openExerciseNoteConversation() {
      case .opened(let conversation):
        try await chat.sendCoordinator.sendTextOnce(in: conversation, text: text, clientID: client)
      case .bindRequired, .noActiveCoach: throw ChatRepositoryError.bindRequired
      case .failed: throw URLError(.cannotConnectToHost)
      }
    }
  }

  private var introKey: String { "meetpr.weekDates.intro.\(studentID)" }

  func considerIntro(eligible: Bool) async {
    guard eligible else {
      showIntro = false
      return
    }
    guard let repository = plans as? any WeekDateRepository,
      UserDefaults.standard.string(forKey: introKey) == nil,
      let seen = try? await repository.hasSeenWeekDateIntro(studentID: studentID),
      !Task.isCancelled
    else { return }
    if seen { UserDefaults.standard.set("seen", forKey: introKey) }
    showIntro = !seen
  }

  func acknowledgeIntro() {
    showIntro = false
    UserDefaults.standard.set("pending", forKey: introKey)
    Task { await retryIntro() }
  }

  func retryIntro() async {
    guard UserDefaults.standard.string(forKey: introKey) == "pending",
      let repository = plans as? any WeekDateRepository
    else { return }
    do {
      try await repository.markWeekDateIntroSeen(studentID: studentID)
      UserDefaults.standard.set("seen", forKey: introKey)
    } catch {
      // Acknowledged on this device, retry at the next sign-in or launch.
    }
  }
}
