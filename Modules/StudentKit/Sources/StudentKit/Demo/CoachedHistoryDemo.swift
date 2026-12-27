import CoreModels
import Foundation
import Networking
import RepositoryContracts

/// Calendar day 27 in the prototype follows the device's current gym day.
public struct CoachedHistoryDemo: StudentPlanRepository, ExerciseCatalogReading,
  StudentReplayVideoRepository
{
  private enum Scenario: String {
    case normal, active, moved, double, later, new, noplan, unbound
  }

  private let scenario: Scenario
  let today = Date.now
  public private(set) var plan: StudentPlanView?
  public private(set) var logs = [StudentSetLog]()
  public private(set) var added = [StudentAddedSetLog]()
  private var clips = [StudentVideo]()
  private var failedUploads = [VideoAttachment]()
  public var unbound: Bool { scenario == .unbound }
  let catalog = CoachedHistoryExercises.catalog

  private var bundledCatalog: @Sendable () async throws -> [Exercise] = { [] }

  public static func launch(
    arguments: [String],
    bundledCatalog: @escaping @Sendable () async throws -> [Exercise] = { [] }
  ) -> Self? {
    guard let index = arguments.firstIndex(of: "-coached-history"), index + 1 < arguments.count,
      let scenario = Scenario(rawValue: arguments[index + 1])
    else { return nil }
    var demo = Self(scenario)
    demo.bundledCatalog = bundledCatalog
    return demo
  }

  public func fetchCurrentPlan(studentID: UUID) async throws -> StudentPlanView? { plan }
  public func fetchCycleDays(studentID: UUID) async throws -> [StudentPlanDay] {
    plan?.days ?? []
  }
  public func fetchExerciseCatalog() async throws -> [Exercise] {
    let names = Set(catalog.map(\.name))
    let bundled = try await bundledCatalog()
    return catalog + bundled.filter { !names.contains($0.name) }
  }
  public func fetchVideos(studentID: UUID) async throws -> [StudentVideo] { clips }
  public func playbackURL(videoID: UUID) async throws -> URL {
    try await CompletedVideoDemoRepository().playbackURL(videoID: videoID)
  }

  public var videoServices: VideoUploadServices {
    let directory = URL.temporaryDirectory.appending(path: "coached-history-videos")
    if !failedUploads.isEmpty,
      let clip = Bundle.main.url(forResource: "coach-demo-video", withExtension: "mp4")
    {
      try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try? FileManager.default.copyItem(
        at: clip, to: directory.appending(path: clip.lastPathComponent))
    }
    return VideoUploadServices(
      manager: VideoUploadManager(
        service: LoopbackVideoUploadService(), exporter: AVFoundationVideoExporter(),
        repository: InMemoryVideoAttachmentRepository(seed: failedUploads),
        filesDirectory: directory),
      replayRepository: self)
  }

  private init(_ scenario: Scenario) {
    self.scenario = scenario
    guard scenario != .noplan else { return }
    if scenario != .new {
      for week in 0..<12 {
        for day in 0..<3 {
          _ = makeDay(-119 + week * 7 + day * 2, week: week + 1, number: day + 1, phase: .older)
        }
      }
      _ = cycle(start: -28, weeks: 4, phase: .previous)
    }
    let start = scenario == .new ? 28 : 0
    let days = cycle(start: start, weeks: scenario == .new ? 4 : 6, phase: .current)
    guard !unbound else { return }
    plan = StudentPlanView(
      cycleID: Self.cycleID, actualCompletionDateEnabled: true, weekIndex: scenario == .new ? 1 : 4,
      startDate: anchor(start), endDate: days.last?.date, publishedAt: today, days: days)
    // Cards after a coach's plan update wait until the current plan is known.
    if let current = plan {
      plan?.handoff = StudentPlanHandoff(
        currentPlanID: current.cycleID,
        plans: [
          .init(
            id: current.cycleID, name: "冬季力量期",
            weeks: Set(days.map(\.weekNumber)).count,
            completedTrainingDays: days.count { $0.completedAt != nil },
            totalTrainingDays: days.count, status: .current)
        ])
    }
  }

  /// Stable across launches, or every launch would announce a new plan.
  private static let cycleID = UUID(uuidString: "02400000-0000-0000-0000-000000141000")!

  private enum Phase { case older, previous, current }

  private mutating func cycle(start: Int, weeks: Int, phase: Phase) -> [StudentPlanDay] {
    var result = [StudentPlanDay]()
    for week in 0..<weeks {
      for day in 0..<4 {
        let offset = start + week * 7 + day * 2
        result.append(makeDay(offset, week: week + 1, number: day + 1, phase: phase))
      }
    }
    return result
  }

  private func noon(_ offset: Int) -> Date {
    let calendar = WorkoutDatePolicy.deviceCalendar
    let start = WorkoutDatePolicy.gymDayToday(now: today, calendar: calendar)
    return calendar.date(byAdding: DateComponents(day: offset - 27, hour: 12), to: start) ?? start
  }

  private func anchor(_ offset: Int) -> Date {
    let date = noon(offset)
    let components = WorkoutDatePolicy.deviceCalendar.dateComponents(
      [.year, .month, .day], from: date)
    return PlanCalendarDayIdentity.utcCalendar.date(from: components) ?? date
  }

  private mutating func makeDay(_ offset: Int, week: Int, number: Int, phase: Phase)
    -> StudentPlanDay
  {
    let planned = scenario == .moved && (27...28).contains(offset) ? offset + 1 : offset
    var actual = planned
    if [9, 14].contains(offset) || (scenario == .moved && offset == 23) { actual += 1 }
    if scenario == .double && [25, 27].contains(offset) { actual = 26 }
    let finished = actual < 27 && !(scenario == .moved && offset == 25)
    let date = TodayWorkoutViewModel.gymDate(
      noon(actual), calendar: WorkoutDatePolicy.deviceCalendar)
    let exercises = CoachedHistoryExercises.make(
      number: number, level: phase == .previous ? week - 4 : week, older: phase == .older)
    let day = StudentPlanDay(
      id: UUID(), weekNumber: week, dayOfWeek: number * 2 - 1, sortOrder: number,
      date: anchor(planned), completedAt: finished ? noon(actual) : nil,
      actualCompletionDate: finished ? date : nil, completionSource: finished ? "student" : nil,
      exercises: exercises)
    let active = offset == 27 && scenario == .active
    guard finished || active else { return day }
    let imported = phase == .older && week <= 3
    record(
      day, offset: offset, actual: actual, imported: imported)
    if offset == 9, let lateral = catalog.first(where: { $0.name == "哑铃侧平举" }) {
      for index in 0..<3 {
        added.append(
          StudentAddedSetLog(
            id: UUID(), studentID: StudentDemoSeed.studentID, planDayID: day.id,
            exerciseID: lateral.id,
            setIndex: index, loggedAt: noon(actual), planDayNumber: number, planWeekNumber: week,
            loggedDate: date, weightKg: 10, reps: 15, rpe: 8, completed: true))
      }
    }
    return day
  }

  private mutating func record(
    _ day: StudentPlanDay, offset: Int, actual: Int, imported: Bool
  ) {
    let number = day.sortOrder
    let time = noon(actual)
    let date = TodayWorkoutViewModel.gymDate(time, calendar: WorkoutDatePolicy.deviceCalendar)
    let total = day.exercises.flatMap(\.prescribedSets).count
    let count = day.completedAt == nil ? 3 : (scenario == .later && offset == 25 ? 4 : total)
    let minutes = 48 + (offset * 7 + 400) % 23
    var position = 0
    for entry in day.exercises {
      for row in entry.prescribedSets where position < count {
        let failed = offset == 18 && position == 3
        let timestamp = time.addingTimeInterval(
          Double((position - count + 1) * minutes * 60 / max(1, count - 1)))
        let log = StudentSetLog(
          id: UUID(), studentID: StudentDemoSeed.studentID, planExerciseID: entry.id,
          exerciseID: entry.exercise.id, setIndex: row.setIndex, loggedAt: timestamp,
          planDayNumber: number, planWeekNumber: day.weekNumber, loggedDate: date,
          weightKg: row.weightKg, reps: failed ? 3 : row.reps ?? 10, rpe: row.rpe,
          completed: !failed, failed: failed, assumed: imported)
        logs.append(log)
        if position == 0 && (number == 1 || offset == 27) && offset >= -28
          || (number < 4 && position == entry.prescribedSets.count - 1 && offset >= -28)
          || (offset == 27 && position == 3)
        {
          clips.append(
            StudentVideo(
              id: log.id, setLogID: log.id, planExerciseID: entry.id,
              contentType: "video/mp4", sizeBytes: 1, filename: "coach-demo-video.mp4",
              createdAt: timestamp, loggedAt: timestamp))
        } else if offset == 25 && position == 2 && !unbound {
          failedUploads.append(
            VideoAttachment(
              id: log.id, setLogID: log.id, studentID: log.studentID, status: .failed,
              contentType: "video/mp4", durationSeconds: 10, sizeBytes: 1,
              localFileName: "coach-demo-video.mp4", recordedAt: timestamp,
              trainingDate: day.date,
              uploadRetryCount: 1, firstUploadFailureAt: timestamp))
        }
        position += 1
      }
    }
  }
}

/// Dates stay fixed here. The cards still need somewhere to ask whether they were seen.
extension CoachedHistoryDemo: WeekDateRepository {
  func saveTrainingDates(_ batch: WeekDateBatch, studentID: UUID) async throws -> WeekDateResponse {
    throw APIError.httpStatus(409, Data())
  }

  func seenTrainingIntros(studentID: UUID) async throws -> Set<TrainingIntro> { [] }
  func markTrainingIntroSeen(_ intro: TrainingIntro, studentID: UUID) async throws {}
}
