import CoreModels
import Foundation

/// Spec 090 acceptance only. The ordinary Demo and the 086/089 flags are unchanged.
enum TrainingFlowDemoScenario {
  static var enabled: Bool {
    ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--spec090-") }
  }
  static var usesPounds: Bool { has("lb") }

  static func configure(_ plan: StudentPlanView) -> StudentPlanView {
    if has("training-page") { return trainingPage(plan) }
    guard enabled, plan.days.count > 3,
      let main = plan.days[2].exercises.first,
      let accessory = plan.days[3].exercises.first(where: { $0.exercise.isAccessory })
    else { return plan }
    let days = plan.days.enumerated().map { index, day in
      guard index == 2 else { return day }
      let templates = [main.exercise, accessory.exercise, accessory.exercise]
      var exercises = templates.enumerated().map { exerciseIndex, exercise in
        StudentPlanExercise(
          id: identifier(10 + exerciseIndex), exercise: exercise, sequenceIndex: exerciseIndex,
          prescribedSets: (0..<(exerciseIndex == 2 ? 2 : 3)).map { setIndex in
            PrescribedSet(
              id: identifier(100 + exerciseIndex * 10 + setIndex), setIndex: setIndex,
              weightKg: exerciseIndex == 0 ? 175 : 60, reps: exerciseIndex == 0 ? 3 : 12, rpe: 8)
          }, notes: main.notes)
      }
      if has("top-set-drop") { exercises[0] = topSetDropExercise(date: day.date) }
      if has("reference-set") { exercises = referenceSetExercises(date: day.date) }
      return StudentPlanDay(
        id: day.id, weekNumber: day.weekNumber, dayOfWeek: day.dayOfWeek,
        sortOrder: day.sortOrder, date: day.date, exercises: exercises)
    }
    return StudentPlanView(
      cycleID: plan.cycleID, weekIndex: plan.weekIndex, startDate: plan.startDate,
      endDate: plan.endDate, planKind: plan.planKind, publishedAt: plan.publishedAt, days: days)
  }

  // Demo's default date is offset 3. Finish the preceding day so the cursor lands here.
  static func trainingPage(_ plan: StudentPlanView) -> StudentPlanView {
    guard plan.days.count > 3 else { return plan }
    var days = plan.days
    days[2] = days[2].replacingCompletion(
      completedAt: days[2].date.addingTimeInterval(36_000), source: "auto")
    let today = days[3]
    days[3] = StudentPlanDay(
      id: today.id, weekNumber: today.weekNumber, dayOfWeek: today.dayOfWeek,
      sortOrder: today.sortOrder, date: today.date,
      exercises: trainingPageExercises(date: today.date))
    return StudentPlanView(
      cycleID: plan.cycleID, actualCompletionDateEnabled: plan.actualCompletionDateEnabled,
      weekIndex: plan.weekIndex, startDate: plan.startDate, endDate: plan.endDate,
      planKind: plan.planKind, publishedAt: plan.publishedAt, days: days)
  }

  private static func trainingPageExercises(date: Date) -> [StudentPlanExercise] {
    struct Slot {
      let name: String
      let english: String
      let sets: Int
      let reps: Int
      let weight: Decimal?
      let rpe: Decimal
    }
    let slots = [
      Slot(name: "竞技卧推", english: "Competition Bench Press", sets: 4, reps: 3, weight: nil, rpe: 8),
      Slot(name: "暂停卧推", english: "Paused Bench Press", sets: 3, reps: 5, weight: 82.5, rpe: 7),
      Slot(name: "杠铃划船", english: "Barbell Row", sets: 4, reps: 8, weight: 70, rpe: 8),
      Slot(name: "绳索面拉", english: "Cable Face Pull", sets: 3, reps: 15, weight: 12.5, rpe: 8),
    ]
    return slots.enumerated().map { index, slot in
      let exercise = Exercise(
        id: identifier(1340 + index), name: slot.name, nameEn: slot.english,
        exerciseType: index == 0 ? .mainLift : index == 1 ? .mainLiftVariation : .accessory,
        mainLiftFamily: index < 2 ? .bench : nil, isCompetitionLift: index == 0,
        muscleGroups: [], equipment: index == 3 ? [] : [.barbell], createdAt: date)
      return StudentPlanExercise(
        id: identifier(10 + index), exercise: exercise, sequenceIndex: index,
        prescribedSets: (0..<slot.sets).map { number in
          PrescribedSet(
            id: identifier(100 + index * 10 + number), setIndex: number, weightKg: slot.weight,
            loadMode: slot.weight == nil ? .rpe : .fixedWeight, reps: slot.reps, rpe: slot.rpe)
        }, notes: index == 0 ? "脚跟踩稳，杠铃在胸口停稳再推。" : nil)
    }
  }

  static func referenceSetExercises(date: Date) -> [StudentPlanExercise] {
    let sumo = Exercise(
      id: identifier(1300), name: "相扑硬拉", nameEn: "Sumo Deadlift", exerciseType: .mainLift,
      mainLiftFamily: .deadlift, isCompetitionLift: true, muscleGroups: [], equipment: [.barbell],
      createdAt: date)
    let beltless = Exercise(
      id: identifier(1301), name: "无腰带硬拉", nameEn: "Beltless Deadlift",
      exerciseType: .mainLiftVariation, mainLiftFamily: .deadlift, isCompetitionLift: false,
      muscleGroups: [], equipment: [.barbell], createdAt: date)
    func backoff(_ index: Int, from key: UUID, reps: Int) -> PrescribedSet {
      PrescribedSet(
        id: identifier(110 + index + (reps == 6 ? 10 : 0)), setIndex: index,
        intensity: .percentage(92), refRowKey: key, refSetNumber: 1,
        percentageAnchor: .topSet, loadMode: .percentage, reps: reps)
    }
    return [
      StudentPlanExercise(
        id: identifier(10), rowKey: identifier(1310), exercise: sumo, sequenceIndex: 0,
        prescribedSets: [
          PrescribedSet(
            id: identifier(100), setIndex: 0, weightKg: 190,
            loadMode: .fixedWeight, reps: 2)
        ]),
      StudentPlanExercise(
        id: identifier(11), rowKey: identifier(1311), exercise: sumo, sequenceIndex: 1,
        prescribedSets: [backoff(0, from: identifier(1310), reps: 5)]),
      StudentPlanExercise(
        id: identifier(12), rowKey: identifier(1312), exercise: beltless, sequenceIndex: 2,
        prescribedSets: (0..<2).map { backoff($0, from: identifier(1311), reps: 6) }),
    ]
  }

  private static func topSetDropExercise(date: Date) -> StudentPlanExercise {
    let sumo = Exercise(
      id: identifier(1290), name: "相扑硬拉", nameEn: "Sumo Deadlift", exerciseType: .mainLift,
      mainLiftFamily: .deadlift, isCompetitionLift: true, muscleGroups: [], equipment: [.barbell],
      createdAt: date)
    let top = PrescribedSet(
      id: identifier(100), setIndex: 0, loadMode: .rpe, reps: 3, rpe: 8, restSeconds: 240)
    let backoffs = (1...3).map { index in
      PrescribedSet(
        id: identifier(100 + index), setIndex: index, setType: .backoff, topSetDropKg: 10,
        loadMode: .freeWeight, reps: 5, restSeconds: 90,
        coachNote: index == 1 ? "慢下放\n顶组 -10 kg" : "顶组 -10 kg")
    }
    return StudentPlanExercise(
      id: identifier(10), exercise: sumo, sequenceIndex: 0, prescribedSets: [top] + backoffs)
  }

  static func logs(plan: StudentPlanView, studentID: UUID) -> [StudentSetLog] {
    plan.days.prefix(3).enumerated().flatMap { dayIndex, day in
      var ordinal = 0
      return day.exercises.enumerated().flatMap { exerciseIndex, exercise in
        exercise.prescribedSets.compactMap { set -> StudentSetLog? in
          let position = ordinal
          ordinal += 1
          let count =
            has("all") ? 8 : has("upgrade") ? 5 : has("main-two") ? 2 : has("main-one") ? 1 : 0
          guard
            dayIndex < 2 || has("training-page") || position < count
              || (has("skipped") && exerciseIndex == 2)
          else { return nil }
          return StudentSetLog(
            id: set.id, studentID: studentID, planExerciseID: exercise.id,
            exerciseID: exercise.exercise.id, setIndex: set.setIndex,
            loggedAt: day.date.addingTimeInterval(36_000),
            weightKg: set.weightKg ?? 60, reps: set.reps ?? 5, rpe: 8, completed: true)
        }
      }
    }
  }

  private static func has(_ flag: String) -> Bool {
    ProcessInfo.processInfo.arguments.contains("--spec090-\(flag)")
  }

  private static func identifier(_ number: Int) -> UUID {
    let suffix = String(number)
    guard
      let id = UUID(
        uuidString: "09000000-0000-0000-0000-" + String(repeating: "0", count: 12 - suffix.count)
          + suffix)
    else { preconditionFailure("Invalid training flow Demo identifier") }
    return id
  }
}
