import CoreModels
import Foundation
import Networking
import Observation
import RepositoryContracts

struct WeekDateChange: Codable, Equatable, Sendable {
  let dayID: UUID
  let from: Date
  let target: Date
}

struct WeekDateBatch: Codable, Identifiable, Sendable {
  let id: UUID
  let planID: UUID
  let changes: [WeekDateChange]
  let text: String
  let coachID: UUID?
  var saved = false
  var shiftedDays: Int?
  var restored: Bool?
}

extension StudentPlanDay {
  func moving(to target: Date, coach: Date) -> Self {
    Self(
      id: id, weekNumber: weekNumber, dayOfWeek: dayOfWeek, sortOrder: sortOrder,
      date: scheduledDate, coachDate: target == coach ? nil : coach,
      shiftedToDate: target == scheduledDate ? nil : target, completedAt: completedAt,
      actualCompletionDate: actualCompletionDate, completionSource: completionSource,
      warmup: warmup, exercises: exercises)
  }
}

extension StudentPlanView {
  func updatingDates(_ update: (StudentPlanDay) -> StudentPlanDay) -> Self {
    Self(
      cycleID: cycleID, dateWindow: dateWindow, handoff: handoff,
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
  @ObservationIgnored private var rollback: WeekDateRollback?
  private var undoable: WeekDateBatch? { batches.first { $0.id == undoID } }

  @ObservationIgnored private(set) var writes = WeekDateWrites()
  var selectionRevision = 0
  var calendar: WeekDateCalendar?
  var intro: TrainingIntro?
  var introReadFailed = false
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
    if undoable?.restored == true { return StudentStrings.localized(.dateCalendarRestored) }
    if let shift = undoable?.shiftedDays {
      return StudentStrings.replacing(.dateCalendarShifted, values: [String(shift)])
    }
    if changes.count > 1 {
      return StudentStrings.replacing(.weekDatesCount, values: [String(changes.count)])
    }
    return WeekDateText.summary(from: first.from, to: first.target)
  }

  func setPressing(_ value: Bool) {
    guard pressing != value, value || calendar == nil else { return }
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

  func turnedCalendarPage() {
    rollback?.restore = nil
    commit()
  }

  func blockedByNextPlan() {
    show(.weekDatesNextPlan, error: true)
  }

  func enteredBackground() {
    guard calendar == nil else { return }
    setPressing(false)
    commit()
  }

  func commit() {
    if calendar != nil { cancelCalendar() }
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
          if rollback?.id == batch.id { rollback = nil }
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
          if let rollback, rollback.id == batch.id {
            self.rollback = nil
            rollback.apply(to: workout, planID: batch.planID)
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
      return try await repository.saveTrainingDates(batch, studentID: studentID)
    } catch let error as URLError where error.code != .cancelled {
      return try await repository.saveTrainingDates(batch, studentID: studentID)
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

  func isSaving(planID: UUID) -> Bool {
    batches.contains { $0.planID == planID && !$0.saved && $0.id != undoID }
  }

  @discardableResult
  func move(
    _ id: UUID, to target: Date, in plan: StudentPlanView,
    position: TrainingWeekPosition = TrainingWeekPosition()
  ) -> Bool {
    move(WeekDateChoice(sourceID: id, target: target), in: plan, position: position)
  }

  func move(
    _ choice: WeekDateChoice, in plan: StudentPlanView, position: TrainingWeekPosition
  ) -> Bool {
    guard let window = plan.dateWindow else { return false }
    if let undoable, undoable.planID != plan.cycleID { commit() }
    guard !isSaving(planID: plan.cycleID) else { return false }
    let page = TrainingSequenceLayout.page(days: preview(plan).days, selectedDayID: choice.sourceID)
    let placement = choice.placement(in: page, window: window)
    guard case .move(let moved) = placement else {
      if placement == .beyondPlan { blockedByNextPlan() }
      return false
    }
    let previous = undoable?.changes ?? []
    let changes = page.days.compactMap { item -> WeekDateChange? in
      let from = previous.first { $0.dayID == item.id }?.from ?? item.day.date
      let destination = moved[item.id] ?? item.day.date
      guard from != destination else { return nil }
      return WeekDateChange(dayID: item.id, from: from, target: destination)
    }
    guard !changes.isEmpty else { return undo() != nil }
    let restored = moved == page.resetDates
    let batch = WeekDateBatch(
      id: UUID(), planID: plan.cycleID, changes: changes,
      text: restored
        ? StudentStrings.localized(.dateCalendarRestoreMessage)
        : WeekDateText.message(days: page.days, changes: changes), coachID: coach?.coachID,
      shiftedDays: WeekDateText.uniformShift(days: page.days, changes: changes), restored: restored)
    do {
      try persist(batches.filter { $0.id != undoID } + [batch])
      let origin = undoID == nil ? position : rollback?.origin ?? position
      rollback = WeekDateRollback(
        id: batch.id, origin: origin,
        originalDate: plan.days.first { $0.id == origin.selectedDayID }?.date,
        restore: calendar?.didMove)
      undoID = batch.id
      remaining = .seconds(5)
      failure = false
      notice = nil
      schedule()
      return true
    } catch {
      show(.weekDatesFailure, error: true)
      return false
    }
  }

  @discardableResult
  func undo() -> TrainingWeekPosition? {
    guard let undoID else { return nil }
    do { try persist(batches.filter { $0.id != undoID }) } catch { return nil }
    countdown?.cancel()
    deadline = nil
    self.undoID = nil
    defer { rollback = nil }
    return rollback?.origin
  }
}

extension TodayWorkoutViewModel {
  @discardableResult
  func moveTrainingDay(
    _ id: UUID, to target: Date, position: TrainingWeekPosition = TrainingWeekPosition(),
    allowSelection: Bool = true
  ) -> TrainingWeekPosition? {
    moveTrainingDay(
      WeekDateChoice(sourceID: id, target: target), position: position,
      allowSelection: allowSelection)
  }

  func moveTrainingDay(
    _ choice: WeekDateChoice, position: TrainingWeekPosition, allowSelection: Bool
  ) -> TrainingWeekPosition? {
    let id = choice.sourceID
    guard !isPreviewingPlan, !browsingPastPlan, let planProjection, let weekDates else {
      return nil
    }
    weekDates.workout = self
    guard weekDates.move(choice, in: planProjection, position: position),
      let held = weekDates.preview(planProjection).days.first(where: { $0.id == id })
    else { return nil }
    return TrainingWeekPosition(
      selectedDayID: allowSelection && canBrowsePlan ? id : position.selectedDayID,
      monday: TrainingSequenceLayout.monday(containing: held.date))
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
}

extension WeekDateSession {
  func cancelCalendar() {
    calendar = nil
    setPressing(false)
  }

  func validateCalendar() {
    guard let calendar else { return }
    guard let workout, let plan = workout.displayedPlan, plan.cycleID == calendar.planID,
      !workout.isPreviewingPlan, !workout.browsingPastPlan
    else {
      cancelCalendar()
      return
    }
    let current = StudentPlanSequence(days: plan.days).orderedDays
    let original = calendar.page.days
    if current.count != original.count
      || zip(current, original).contains(where: {
        $0.id != $1.id || $0.date != $1.day.date
          || ($0.coachDate ?? $0.date) != ($1.day.coachDate ?? $1.day.date)
      })
    {
      cancelCalendar()
      show(.weekDatesConflict, error: true)
    } else if let window = plan.dateWindow,
      current.contains(where: { $0.id == calendar.source.id && $0.completedAt == nil })
    {
      if window != calendar.window
        || zip(current, original).contains(where: {
          ($0.completedAt != nil) != ($1.state == .completed)
        })
      {
        calendar.refresh(days: current, window: window)
      }
    } else {
      cancelCalendar()
    }
  }
}
