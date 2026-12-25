import CoreModels
import Foundation

enum FinishLaterDemo: String, Sendable {
  case now, later, silent, zero

  static let selected: Self? = {
    let args = ProcessInfo.processInfo.arguments
    guard TrainingFlowDemoScenario.usesTrainingPage,
      let index = args.firstIndex(of: "--finish-later-demo"), args.indices.contains(index + 1)
    else { return nil }
    return Self(rawValue: args[index + 1])
  }()

  func plan(from base: StudentPlanView) -> StudentPlanView {
    let offsets = [0, 2, 3, 5, 7, 9, 10, 12]
    let today = self == .later ? 5 : self == .silent ? 3 : 2
    let start = WorkoutDatePolicy.gymDayToday().addingTimeInterval(-Double(today) * 86_400)
    let days = zip(base.days, offsets).enumerated().map { index, entry in
      let date = start.addingTimeInterval(Double(entry.1) * 86_400)
      let complete = index == 0 || (self == .later && index < 3)
      return StudentPlanDay(
        id: entry.0.id, weekNumber: 4 + index / 4, dayOfWeek: index % 4 + 1,
        sortOrder: index, date: date, completedAt: complete ? date.addingTimeInterval(36_000) : nil,
        completionSource: complete ? "manual" : nil,
        exercises: TrainingFlowDemoScenario.trainingPageExercises(
          date: date, offset: 10_000 + 200 * index, squat: index.isMultiple(of: 2)))
    }
    return StudentPlanView(
      cycleID: base.cycleID, actualCompletionDateEnabled: base.actualCompletionDateEnabled,
      weekIndex: 4, startDate: start, endDate: days.last?.date, publishedAt: base.publishedAt,
      days: days)
  }

  func logs(in plan: StudentPlanView, studentID: UUID) -> [StudentSetLog] {
    plan.days.enumerated().flatMap { index, day -> [StudentSetLog] in
      let half = index == 1 && self != .zero
      guard half || day.completedAt != nil else { return [] }
      let stamp = half && self == .now ? Date() : day.date.addingTimeInterval(36_000)
      let exercises = day.exercises.prefix(half ? 2 : day.exercises.count)
      return exercises.flatMap { exercise in
        exercise.prescribedSets.map { set in
          StudentSetLog(
            id: set.id, studentID: studentID, planExerciseID: exercise.id,
            exerciseID: exercise.exercise.id, setIndex: set.setIndex, loggedAt: stamp,
            loggedDate: TodayWorkoutViewModel.gymDate(stamp, calendar: .current),
            weightKg: set.weightKg ?? 115, reps: set.reps ?? 0, rpe: set.rpe, completed: true)
        }
      }
    }
  }
}

/// Only the two in-memory Demo repositories share this simulated server response.
actor SilentDemoCompletion {
  static let shared = SilentDemoCompletion()
  private var result: StudentSetLog?

  func record(_ log: StudentSetLog) {
    guard log.completed || log.failed else { return }
    result = log
  }

  func consume(for plan: StudentPlanView, student: UUID) -> Date? {
    guard let result, result.studentID == student, plan.days.count > 2,
      plan.days[2].exercises.contains(where: { $0.id == result.planExerciseID }),
      plan.days[1].completedAt == nil
    else { return nil }
    self.result = nil
    return result.loggedAt
  }
}
