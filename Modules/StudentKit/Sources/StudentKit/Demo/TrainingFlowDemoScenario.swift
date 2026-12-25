import CoreModels
import Foundation

/// Spec 090 acceptance only. The ordinary Demo and the 086/089 flags are unchanged.
enum TrainingFlowDemoScenario {
  static var enabled: Bool {
    ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--spec090-") }
  }
  static var usesTrainingPage: Bool { has("training-page") || has("tempo") }
  static var usesWeightRange: Bool { has("rpe-weight-range") }
  static var usesPounds: Bool { has("lb") }

  static func configure(_ plan: StudentPlanView) -> StudentPlanView {
    if let scene = FinishLaterDemo.selected { return scene.plan(from: plan) }
    if usesTrainingPage { return trainingPage(plan, showsTempo: has("tempo")) }
    guard enabled, plan.days.count > 3,
      let main = plan.days[2].exercises.first,
      let accessory = plan.days[3].exercises.first(where: { $0.exercise.isAccessory })
    else { return plan }
    let days = plan.days.enumerated().map { index, day in
      if usesWeightRange, index == 1 { return weightRangeHistoryDay(day) }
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
      if usesWeightRange { exercises = weightRangeExercises(date: day.date) }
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
  static func trainingPage(_ plan: StudentPlanView, showsTempo: Bool = false) -> StudentPlanView {
    guard plan.days.count > 3 else { return plan }
    var days = plan.days
    days[2] = days[2].replacingCompletion(
      completedAt: days[2].date.addingTimeInterval(36_000), source: "auto")
    let today = days[3]
    days[3] = StudentPlanDay(
      id: today.id, weekNumber: today.weekNumber, dayOfWeek: today.dayOfWeek,
      sortOrder: today.sortOrder, date: today.date,
      exercises: showsTempo
        ? tempoExercises(date: today.date) : trainingPageExercises(date: today.date))
    return StudentPlanView(
      cycleID: plan.cycleID, actualCompletionDateEnabled: plan.actualCompletionDateEnabled,
      weekIndex: plan.weekIndex, startDate: plan.startDate, endDate: plan.endDate,
      planKind: plan.planKind, publishedAt: plan.publishedAt, days: days)
  }

}

extension TrainingFlowDemoScenario {
  static func trainingPageExercises(
    date: Date, offset: Int = 0, squat: Bool = false
  ) -> [StudentPlanExercise] {
    struct Slot {
      let name: String
      let english: String
      let sets: Int
      let reps: Int
      let weight: Decimal?
      let rpe: Decimal
      var note: String?
    }
    var slots = [
      Slot(
        name: "竞技卧推", english: "Competition Bench Press", sets: 4, reps: 3, weight: nil, rpe: 8,
        note: "脚跟踩稳，杠铃在胸口停稳再推。"),
      Slot(
        name: "暂停卧推", english: "Paused Bench Press", sets: 3, reps: 5, weight: 82.5, rpe: 7,
        note: "下放两秒，胸口停满一秒再推。今天要是觉得重，就减 2.5 kg，先保证动作。"),
      Slot(name: "杠铃划船", english: "Barbell Row", sets: 4, reps: 8, weight: 70, rpe: 8),
      Slot(
        name: "绳索面拉", english: "Cable Face Pull", sets: 3, reps: 15, weight: 12.5, rpe: 8,
        note: "手肘抬到肩高，慢慢放回。"),
    ]
    if squat {
      slots[0] = Slot(
        name: "竞技深蹲", english: "Competition Squat", sets: 4, reps: 3,
        weight: 140, rpe: 8, note: "下去别急，站起来再加速。")
      slots[2] = Slot(
        name: "罗马尼亚硬拉", english: "Romanian Deadlift", sets: 3, reps: 8,
        weight: 110, rpe: 7)
    }
    return slots.enumerated().map { index, slot in
      let exercise = Exercise(
        id: identifier((squat ? 1350 : 1340) + index), name: slot.name, nameEn: slot.english,
        exerciseType: index == 0 ? .mainLift : index == 1 ? .mainLiftVariation : .accessory,
        mainLiftFamily: index == 0 && squat ? .squat : index < 2 ? .bench : nil,
        isCompetitionLift: index == 0,
        muscleGroups: [], equipment: index == 3 ? [] : [.barbell], createdAt: date)
      return StudentPlanExercise(
        id: identifier(offset + 10 + index), exercise: exercise, sequenceIndex: index,
        prescribedSets: (0..<slot.sets).map { number in
          let backoff = squat && index == 0 && number > 0
          return PrescribedSet(
            id: identifier(offset + 100 + index * 10 + number), setIndex: number,
            weightKg: backoff ? 126 : slot.weight,
            loadMode: slot.weight == nil ? .rpe : .fixedWeight, reps: backoff ? 5 : slot.reps,
            rpe: backoff ? 7 : slot.rpe)
        }, notes: offset == 0 || index == 0 ? slot.note : nil)
    }
  }

  private static func tempoExercises(date: Date) -> [StudentPlanExercise] {
    func slot(
      _ index: Int, _ name: String, _ english: String, _ family: LiftFamily,
      _ tempo: ExerciseTempo?
    ) -> StudentPlanExercise {
      let exercise = Exercise(
        id: identifier(1380 + index), name: name, nameEn: english,
        exerciseType: .mainLiftVariation, mainLiftFamily: family, isCompetitionLift: false,
        muscleGroups: [], equipment: [.barbell], createdAt: date)
      return StudentPlanExercise(
        id: identifier(10 + index), exercise: exercise, sequenceIndex: index,
        prescribedSets: (0..<3).map { number in
          PrescribedSet(
            id: identifier(100 + index * 10 + number), setIndex: number,
            weightKg: family == .bench ? 80 : 105, loadMode: .fixedWeight, reps: 5, rpe: 8)
        }, notes: index == 0 ? "底部别弹" : nil, tempo: tempo)
    }
    return [
      slot(
        0, "节奏深蹲", "Tempo Squat", .squat,
        ExerciseTempo(
          phases: [
            .init(seconds: 3, phase: "控制下降"), .init(seconds: 1, phase: "底部暂停"),
            .init(seconds: 0, phase: "站起"),
          ], label: "3-1-0", text: "控制下降3秒，底部暂停1秒，站起")),
      slot(
        1, "暂停卧推", "Paused Bench Press", .bench,
        ExerciseTempo(phases: [.init(seconds: 2, phase: "触胸暂停")], label: "2", text: "触胸暂停2秒")),
      slot(
        2, "节奏卧推", "Tempo Bench Press", .bench,
        ExerciseTempo(
          phases: [.init(seconds: 5), .init(seconds: 0), .init(seconds: 0)], label: "5-0-0")),
      slot(
        3, "相扑节奏硬拉", "Tempo Sumo Deadlift", .deadlift,
        ExerciseTempo(
          phases: [
            .init(seconds: 3, phase: "离地到膝盖"), .init(seconds: 1, phase: "膝下暂停"),
            .init(seconds: 0, phase: "快速锁定"), .init(seconds: 2, phase: "控制下放"),
            .init(seconds: 1, phase: "落地停"),
          ], label: "3-1-0-2-1", text: "离地到膝盖3秒，膝下暂停1秒，快速锁定，控制下放2秒，落地停1秒")),
    ]
  }

  private struct RangeSource {
    let family: LiftFamily
    let weight: Int
    let estimate: Double
  }

  private static let rangeSources = [
    RangeSource(family: .bench, weight: 115, estimate: 133.3),
    RangeSource(family: .deadlift, weight: 183, estimate: 212),
  ]

  static func weightRangeExercises(date: Date) -> [StudentPlanExercise] {
    func slot(
      _ order: Int, _ name: String, _ english: String, family: LiftFamily,
      intensity: PrescribedIntensity, count: Int = 3, reps: Int = 5, weight: Decimal? = nil,
      variation: Bool = false
    ) -> StudentPlanExercise {
      let exercise = Exercise(
        id: identifier(1330 + order), name: name, nameEn: english,
        exerciseType: variation ? .mainLiftVariation : .mainLift, mainLiftFamily: family,
        isCompetitionLift: !variation, muscleGroups: [], equipment: [.barbell], createdAt: date)
      let mode: PlanLoadMode
      if weight != nil {
        mode = .fixedWeight
      } else if case .rpeRange = intensity {
        mode = .rpeRange
      } else {
        mode = .rpe
      }
      let sets = (0..<count).map { index in
        PrescribedSet(
          id: identifier(100 + order * 10 + index), setIndex: index, weightKg: weight,
          intensity: intensity, loadMode: mode, reps: reps)
      }
      return StudentPlanExercise(
        id: identifier(10 + order), exercise: exercise, sequenceIndex: order, prescribedSets: sets)
    }
    return [
      slot(0, "竞技卧推", "Competition Bench", family: .bench, intensity: .rpe(8), count: 4, reps: 3),
      slot(
        1, "传统硬拉", "Conventional Deadlift", family: .deadlift, intensity: .rpeRange(7, 8), reps: 3),
      slot(2, "竞技深蹲", "Competition Squat", family: .squat, intensity: .rpe(8), weight: 140),
      slot(3, "暂停卧推", "Paused Bench", family: .bench, intensity: .rpe(7), variation: true),
    ]
  }

  // First launch replays logs. Seed the same two lifts for that path and for later launches.
  static func weightRangeHistoryDay(_ day: StudentPlanDay) -> StudentPlanDay {
    let slots = weightRangeExercises(date: day.date)
    let exercises = zip(slots, rangeSources).map { slot, source in
      let index = slot.sequenceIndex
      return StudentPlanExercise(
        id: identifier(1360 + index), exercise: slot.exercise, sequenceIndex: index,
        prescribedSets: [
          PrescribedSet(
            id: identifier(1350 + index), setIndex: 0, weightKg: Decimal(source.weight),
            reps: 3, rpe: 8)
        ])
    }
    return StudentPlanDay(
      id: day.id, weekNumber: day.weekNumber, dayOfWeek: day.dayOfWeek,
      sortOrder: day.sortOrder, date: day.date, completedAt: day.completedAt,
      completionSource: day.completionSource, exercises: exercises)
  }

  static func rangeHistory(studentID: UUID) -> [E1RMHistoryPoint] {
    rangeSources.enumerated().map { index, source in
      E1RMHistoryPoint(
        id: identifier(1340 + index), studentId: studentID,
        exerciseId: identifier(1330 + index),
        family: source.family, setLogId: identifier(1350 + index),
        computedAt: Date().addingTimeInterval(-86_400), e1RMKg: source.estimate,
        sourceWeightKg: Double(source.weight), sourceReps: 3, sourceRPE: 8)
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
    if let scene = FinishLaterDemo.selected { return scene.logs(in: plan, studentID: studentID) }
    return plan.days.prefix(3).enumerated().flatMap { dayIndex, day in
      var ordinal = 0
      return day.exercises.enumerated().flatMap { exerciseIndex, exercise in
        exercise.prescribedSets.compactMap { set -> StudentSetLog? in
          let position = ordinal
          ordinal += 1
          let count =
            has("all") ? 8 : has("upgrade") ? 5 : has("main-two") ? 2 : has("main-one") ? 1 : 0
          guard
            dayIndex < 2 || usesTrainingPage || position < count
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
