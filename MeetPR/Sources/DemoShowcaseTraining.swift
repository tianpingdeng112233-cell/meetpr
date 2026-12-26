#if DEMO_MODE && DEMO_USER_STUDENT
  import CoreModels
  import Foundation
  import StudentKit

  /// A single pass creates the prescription and its actual sets with matching slot identities.
  struct DemoShowcaseTraining {
    let plan: StudentPlanView
    let logs: [StudentSetLog]

    static var calendarExample: Bool {
      ProcessInfo.processInfo.arguments.contains("-calendar-five-days")
    }

    init(today: Date) {
      if Self.calendarExample {
        var results = [StudentSetLog]()
        let days = Self.fiveDayPlan(today: today, logs: &results)
        self.logs = results
        self.plan = StudentPlanView(
          cycleID: DemoShowcase.id(3), actualCompletionDateEnabled: true, weekIndex: 3,
          startDate: days[0].date, endDate: days.last?.date, publishedAt: days[0].date, days: days)
        return
      }
      var days: [StudentPlanDay] = []
      var logs: [StudentSetLog] = []
      if ProcessInfo.processInfo.arguments.contains("--spec132-cross-week") {
        self.plan = Self.crossWeekPlan(today: today, logs: &logs)
        self.logs = logs
        return
      }
      for session in 0..<48 {
        days.append(Self.trainingDay(session: session, today: today, logs: &logs))
      }
      let cycleID = DemoShowcase.id(3)
      self.logs = logs
      self.plan = StudentPlanView(
        cycleID: cycleID,
        handoff: .init(
          currentPlanID: cycleID,
          plans: [
            .init(
              id: cycleID, name: "省赛备赛周期", weeks: 12, completedTrainingDays: 25,
              totalTrainingDays: days.count, status: .current)
          ]),
        weekIndex: 7, startDate: days[0].date,
        endDate: DemoShowcase.planDate(DemoShowcase.day(39, from: today)),
        publishedAt: DemoShowcase.day(-45, from: today), days: days)
    }

    // Simulator acceptance data only. It enters the regular repositories alongside the
    // other showcase fixtures. UI and period calculations have no demo-only branches.
    private struct CalendarWork {
      let name: String
      let count: Int
      let reps: Int
      let weight: Decimal
      let step: Decimal

      init(_ name: String, _ count: Int, _ reps: Int, _ weight: Decimal, _ step: Decimal) {
        self.name = name
        self.count = count
        self.reps = reps
        self.weight = weight
        self.step = step
      }
    }
    private static let schedule: [[CalendarWork]] = [
      [
        CalendarWork("低杠深蹲", 3, 3, 150, 5),
        CalendarWork("卧推", 3, 3, 105, 2.5),
        CalendarWork("坐姿宽握划船", 4, 12, 50, 2.5),
        CalendarWork("高位下拉", 4, 12, 55, 2.5),
        CalendarWork("坐姿V把划船", 4, 12, 52.5, 2.5),
        CalendarWork("单臂哑铃划船", 4, 12, 25, 2.5),
      ],
      [
        CalendarWork("相扑硬拉", 3, 3, 215, 5),
        CalendarWork("窄推", 4, 5, 82.5, 2.5),
        CalendarWork("绳索过顶臂屈伸", 4, 15, 20, 2.5),
        CalendarWork("哑铃弯举", 4, 12, 12.5, 0),
        CalendarWork("绳索锤式弯举", 4, 12, 25, 2.5),
        CalendarWork("哑铃保加利亚深蹲", 4, 8, 20, 2.5),
      ],
      [
        CalendarWork("高杠深蹲", 4, 6, 110, 2.5),
        CalendarWork("长暂停卧推", 4, 4, 80, 2.5),
        CalendarWork("坐姿哑铃推肩", 4, 12, 20, 2.5),
        CalendarWork("俯身飞鸟", 4, 12, 8, 1),
        CalendarWork("哑铃侧平举", 3, 15, 7.5, 0),
        CalendarWork("绳索面拉", 3, 15, 20, 2.5),
      ],
      [
        CalendarWork("直腿硬拉", 4, 6, 130, 5),
        CalendarWork("弹力带卧推", 4, 5, 82.5, 2.5),
        CalendarWork("宽握罗马尼亚硬拉", 4, 12, 95, 2.5),
        CalendarWork("臀推", 4, 12, 100, 5),
        CalendarWork("坐姿腿弯举", 3, 12, 45, 2.5),
        CalendarWork("绳索卷腹", 3, 15, 30, 2.5),
      ],
      [
        CalendarWork("上斜哑铃卧推", 3, 10, 22.5, 2.5),
        CalendarWork("胸托划船", 3, 10, 50, 2.5),
        CalendarWork("器械推肩", 3, 12, 35, 2.5),
        CalendarWork("反向飞鸟", 3, 15, 15, 0),
        CalendarWork("绳索下压", 3, 12, 20, 2.5),
        CalendarWork("哑铃弯举", 3, 12, 12.5, 0),
      ],
    ]

    private static func fiveDayPlan(today: Date, logs: inout [StudentSetLog]) -> [StudentPlanDay] {
      let friday = DemoShowcase.day(
        -((Calendar.current.component(.weekday, from: today) + 1) % 7), from: today)
      var days = [StudentPlanDay]()
      for week in -47..<8 {
        for (slot, offset) in [0, 1, 3, 4, 5].enumerated() {
          let date = DemoShowcase.day(week * 7 + offset - 18, from: friday)
          let day = sampleDay(date, week: week, slot: slot, offset: offset, logs: &logs)
          if week >= 0 { days.append(day) }
        }
      }
      return days
    }

    private static func variation(name: String, index: Int, slot: Int, anchor: Date) -> Exercise {
      let main = index == 0 && slot < 3
      return Exercise(
        id: DemoShowcase.id(80_000 + slot * 10 + index), name: name,
        exerciseType: main ? .mainLiftVariation : .accessory,
        mainLiftFamily: main ? [LiftFamily.squat, .deadlift, .bench][slot] : nil,
        isCompetitionLift: false, muscleGroups: [], equipment: [.barbell], createdAt: anchor)
    }

    private static func calendarWork(session: Int, slot: Int) -> [CalendarWork] {
      var work = schedule[slot]
      if session == 21 { work.append(CalendarWork("哑铃提踵", 3, 15, 30, 0)) }
      return work
    }

    private static func sampleDay(
      _ date: Date, week: Int, slot: Int, offset: Int, logs: inout [StudentSetLog]
    ) -> StudentPlanDay {
      let session = week * 5 + slot
      let anchor = DemoShowcase.planDate(date)
      let complete = session < 13
      let active = session == 13
      let minutes = active ? 46 : [96, 83, 73, 86, 54][slot] + ((week + 47) * 7 + slot * 13) % 19
      let work = calendarWork(session: session, slot: slot)
      var movements = [StudentPlanExercise]()
      let count = active ? 11 : work.reduce(0) { $0 + $1.count }
      var ordinal = 0
      for (index, line) in work.enumerated() {
        let row = (session + 235) * 10 + index
        let exercise = variation(name: line.name, index: index, slot: slot, anchor: anchor)
        let step = [0, 1, 2, 3, 4, 1, 2, 3][(week + 48) % 8]
        let goal = line.weight + Decimal(step) * line.step
        var sets = [PrescribedSet]()
        let backoff = session == 25 && index < 2
        for number in 0..<(backoff ? 4 : line.count) {
          let key = row * 10 + number
          let weight: Decimal = backoff && number > 0 ? (index == 0 ? 130 : 95) : goal
          let reps = backoff && number > 0 ? 5 : line.reps
          sets.append(
            PrescribedSet(
              id: DemoShowcase.id(100_000 + key), setIndex: number,
              weightKg: weight, reps: reps))
          if complete || (active && ordinal < count) {
            let short = active && ordinal == 10
            let seconds = Double(ordinal * minutes * 60) / Double(count - 1)
            logs.append(
              StudentSetLog(
                id: DemoShowcase.id(200_000 + key),
                studentID: DemoShowcase.studentID, planExerciseID: DemoShowcase.id(1_000 + row),
                exerciseID: exercise.id, setIndex: number,
                loggedAt: date.addingTimeInterval(39600 + seconds),
                loggedDate: DemoShowcase.dayString(date),
                weightKg: weight - (session == 10 && index == 1 ? 2.5 : 0), reps: short ? 10 : reps,
                rpe: short ? 10 : 7 + Decimal(number) / 2, completed: !short, failed: short))
          }
          ordinal += 1
        }
        movements.append(
          StudentPlanExercise(
            id: DemoShowcase.id(1_000 + row),
            exercise: exercise, sequenceIndex: index, prescribedSets: sets))
      }
      return StudentPlanDay(
        id: DemoShowcase.id(100 + session),
        weekNumber: max(1, week + 1), dayOfWeek: offset + 1, sortOrder: session, date: anchor,
        completedAt: complete ? date.addingTimeInterval(39600 + Double(minutes * 60)) : nil,
        actualCompletionDate: complete ? DemoShowcase.dayString(date) : nil,
        completionSource: complete ? "manual" : nil, exercises: movements)
    }

    static func sampleVideos(_ logs: [StudentSetLog]) -> [StudentVideo] {
      let grouped = Dictionary(grouping: logs) { $0.loggedDay() }
      var videos = [StudentVideo]()
      for (index, date) in grouped.keys.sorted().enumerated() {
        let count = index == 248 ? 2 : ((index / 5) * 3 + index % 5 * 2 + 1) % 5
        let records = (grouped[date] ?? []).sorted { $0.loggedAt < $1.loggedAt }
        for number in 0..<count where records.indices.contains(number * 2) {
          let log = records[number * 2]
          videos.append(
            StudentVideo(
              id: DemoShowcase.id(76_000 + index * 10 + number),
              setLogID: log.id, planExerciseID: log.planExerciseID, contentType: "video/mp4",
              sizeBytes: 1, filename: "训练记录.mp4", createdAt: log.loggedAt, loggedAt: log.loggedAt))
        }
      }
      return videos
    }

    static func sampleEstimates(today: Date) -> [E1RMHistoryPoint] {
      let values = [[165.0, 110, 230], [180, 122.5, 252.5], [185, 125, 257.5]]
      var points = [E1RMHistoryPoint]()
      for (sample, offset) in [-339, -12, -5].enumerated() {
        for (index, family) in LiftFamily.allCases.enumerated() {
          // Independent registered competition lifts, distinct from the programmed variations.
          let key = 90_000 + sample * 10 + index
          let value = values[sample][index]
          points.append(
            E1RMHistoryPoint(
              id: DemoShowcase.id(key),
              studentId: DemoShowcase.studentID, exerciseId: DemoShowcase.id(93_000 + index),
              family: family, setLogId: DemoShowcase.id(key + 100),
              computedAt: DemoShowcase.day(offset, from: today).addingTimeInterval(39600),
              e1RMKg: value, sourceWeightKg: value, sourceReps: 1, sourceRPE: 10, origin: .imported)
          )
        }
      }
      return points
    }
  }

  extension DemoShowcaseTraining {
    private static func trainingDay(
      session: Int, today: Date, logs: inout [StudentSetLog], offset: Int? = nil
    )
      -> StudentPlanDay
    {
      let count = offset == nil ? 4 : 3
      let week = session / count + 1
      let slot = session % count
      let date = DemoShowcase.day(
        offset ?? ((week - 1) * 7 + [0, 2, 4, 6][slot] - 44), from: today)
      let completed = offset.map { $0 < 0 } ?? (session < 25)
      let movements = Movement.schedule[slot]
      let warmedUp = completed ? date.addingTimeInterval(17 * 3600) : nil
      var exercises: [StudentPlanExercise] = []
      for (index, movement) in movements.enumerated() {
        let row = session * 10 + index
        let exercise = movement.exercise(created: DemoShowcase.day(-120, from: today))
        let work = movement.work(week: week)
        var sets: [PrescribedSet] = []
        for setIndex in 0..<work.count {
          let key = row * 10 + setIndex
          sets.append(work.set(key: key, setIndex: setIndex, movement: movement))
          if completed {
            let short = index > 1 && setIndex == 1 && session % 9 == 3
            let harder = index > 0 && setIndex == work.count - 1 && session % 3 == 0
            logs.append(
              StudentSetLog(
                id: DemoShowcase.id(40_000 + key), studentID: DemoShowcase.studentID,
                planExerciseID: DemoShowcase.id(1_000 + row), exerciseID: exercise.id,
                setIndex: setIndex,
                loggedAt: date.addingTimeInterval(
                  Double(18 * 3600 + index * 660 + setIndex * 160)),
                weightKg: work.weightKg, reps: work.reps - (short ? 1 : 0),
                rpe: work.rpe + (harder ? 0.5 : 0), completed: true, failed: short))
          }
        }
        exercises.append(
          StudentPlanExercise(
            id: DemoShowcase.id(1_000 + row), exercise: exercise, sequenceIndex: index,
            prescribedSets: sets,
            notes: session == 25 && index == 0 ? "脚跟踩稳，杠铃在胸口停稳再推。今天前三组留两次余力。" : nil))
      }
      return StudentPlanDay(
        id: DemoShowcase.id(100 + session), weekNumber: week,
        dayOfWeek: offset.map { ($0 + 12) % 7 + 1 } ?? (slot + 1), sortOrder: session,
        date: DemoShowcase.planDate(date),
        completedAt: completed ? date.addingTimeInterval(19 * 3600) : nil,
        completionSource: completed ? "manual" : nil,
        warmup: offset == nil
          ? StudentDemoSeed.showcaseWarmup(for: movements.first?.family, doneAt: warmedUp) : nil,
        exercises: exercises)
    }

    fileprivate static func crossWeekPlan(
      today: Date, logs: inout [StudentSetLog]
    ) -> StudentPlanView {
      var days = [StudentPlanDay]()
      let monday = DemoShowcase.day(
        -((Calendar.current.component(.weekday, from: today) + 5) % 7), from: today)
      // The Wednesday start puts Tuesday W2D3 and Wednesday W3D1 in the same strip.
      for (index, offset) in [-12, -10, -8, -2, -1, 1, 2, 4, 6, 9, 11, 13].enumerated() {
        days.append(Self.trainingDay(session: index, today: monday, logs: &logs, offset: offset))
      }
      let cycle = DemoShowcase.id(3)
      return StudentPlanView(
        cycleID: cycle, dateWindow: .init(from: DemoShowcase.planDate(monday), to: nil),
        handoff: .init(
          currentPlanID: cycle,
          plans: [
            .init(
              id: cycle, name: "冬季力量期", weeks: 4, completedTrainingDays: 5,
              totalTrainingDays: days.count, status: .current)
          ]),
        weekIndex: 2, startDate: days[0].date, endDate: days.last?.date,
        publishedAt: days[0].date, days: days)
    }
  }

  private enum Movement: Int {
    case squat, bench, deadlift, pauseSquat, closeBench, deficitPull
    case splitSquat, row, legCurl, pushdown, facePull

    static let schedule: [[Self]] = [
      [.squat, .pauseSquat, .splitSquat, .legCurl],
      [.bench, .closeBench, .row, .pushdown, .facePull],
      [.deadlift, .deficitPull, .row, .legCurl],
      [.bench, .pauseSquat, .splitSquat, .facePull],
    ]

    var family: LiftFamily? {
      switch self {
      case .squat, .pauseSquat: .squat
      case .bench, .closeBench: .bench
      case .deadlift, .deficitPull: .deadlift
      default: nil
      }
    }

    func exercise(created: Date) -> Exercise {
      let names = [
        "低杠深蹲", "竞技卧推", "相扑硬拉", "暂停深蹲", "窄握卧推", "赤字硬拉",
        "保加利亚分腿蹲", "哑铃划船", "俯卧腿弯举", "绳索下压", "绳索面拉",
      ]
      let muscles: [MuscleGroup] = [
        .quad, .chest, .glute, .quad, .triceps, .hamstring,
        .quad, .back, .hamstring, .triceps, .shoulder,
      ]
      let equipment: Equipment
      switch self {
      case .splitSquat, .row: equipment = .dumbbell
      case .legCurl: equipment = .machine
      case .pushdown, .facePull: equipment = .cable
      default: equipment = .barbell
      }
      let main = self == .squat || self == .bench || self == .deadlift
      return Exercise(
        id: DemoShowcase.id(50 + rawValue), name: names[rawValue],
        exerciseType: main ? .mainLift : (family == nil ? .accessory : .mainLiftVariation),
        mainLiftFamily: family, isCompetitionLift: main,
        competitionStance: self == .squat ? .lowBar : (self == .deadlift ? .sumo : nil),
        muscleGroups: [muscles[rawValue]], equipment: [equipment], createdAt: created)
    }

    func work(week: Int) -> Work {
      let light = week == 4 || week == 12
      let reps = week <= 4 ? 5 : (week <= 8 || week == 12 ? 3 : 1)
      let rpe: Decimal = week <= 2 ? 7 : (week == 12 ? 6 : (week == 11 ? 9 : 8))
      // Plate-loaded primary lifts. W4 keeps the five-rep exposure and halves the volume.
      let loads: [Decimal]
      switch self {
      case .squat: loads = [150, 152.5, 157.5, 160, 172.5, 175, 175, 177.5, 190, 192.5, 197.5, 140]
      case .bench: loads = [97.5, 100, 102.5, 102.5, 112.5, 112.5, 115, 115, 122.5, 125, 127.5, 90]
      case .deadlift:
        loads = [182.5, 185, 192.5, 192.5, 207.5, 210, 210, 212.5, 225, 230, 235, 165]
      default:
        let base: [Decimal] = [140, 85, 150, 20, 32.5, 40, 30, 17.5]
        let weightKg = base[rawValue - Movement.pauseSquat.rawValue]
        return Work(
          weightKg: weightKg, reps: family == nil ? 10 : 5, rpe: light ? 6 : 7,
          count: light ? 1 : (week > 8 ? 2 : 3))
      }
      return Work(
        weightKg: loads[week - 1], reps: reps, rpe: rpe, count: light ? 2 : (week > 8 ? 3 : 4))
    }
  }

  private struct Work {
    let weightKg: Decimal
    let reps: Int
    let rpe: Decimal
    let count: Int

    func set(key: Int, setIndex: Int, movement: Movement) -> PrescribedSet {
      // Paused squat uses the registered 205 weightKg anchor. Close-grip bench is autoregulated.
      let percent = movement == .pauseSquat
      let flexible = movement == .closeBench
      return PrescribedSet(
        id: DemoShowcase.id(10_000 + key), setIndex: setIndex,
        weightKg: percent || flexible ? nil : weightKg,
        intensity: percent ? .percentage(68) : .rpe(rpe),
        loadMode: percent ? .percentage : (flexible ? .rpe : .fixedWeight),
        reps: reps, restSeconds: movement.family == nil ? 75 : 180)
    }
  }
#endif
