import CoreModels
import Foundation
import Networking
import Testing

@testable import StudentKit

struct StudentCalendarTests {
  let calendar = PlanCalendarDayIdentity.utcCalendar
  let student = UUID()
  let lift = UUID()
  let monday = Date(timeIntervalSince1970: 1_796_601_600)  // 2026-12-07 UTC
  var day: StudentPlanDay {
    let exercise = Exercise(
      id: UUID(), name: "硬拉", exerciseType: .mainLift, isCompetitionLift: true,
      muscleGroups: [], equipment: [], createdAt: monday)
    return StudentPlanDay(
      id: UUID(), date: monday,
      exercises: [
        StudentPlanExercise(
          id: lift, exercise: exercise, sequenceIndex: 0,
          prescribedSets: (0..<3).map {
            PrescribedSet(id: UUID(), setIndex: $0, weightKg: 100, reps: 5)
          })
      ])
  }

  func log(_ index: Int, minutes: Int = 0, assumed: Bool = false, warmup: Bool = false)
    -> StudentSetLog
  {
    StudentSetLog(
      id: UUID(), studentID: student, planExerciseID: lift, setIndex: index,
      loggedAt: monday.addingTimeInterval(Double(36000 + minutes * 60)), weightKg: 105,
      reps: 5, completed: true, isWarmup: warmup, assumed: assumed)
  }

  @Test func movedDayLinksWithoutDoubleCounting() throws {
    let wednesday = monday.addingTimeInterval(2 * 86400)
    let done = day.replacingCompletion(
      completedAt: wednesday, source: "student", actualDate: "2026-12-09")
    let data = StudentCalendarData(days: [done], logs: [log(0)], calendar: calendar)
    #expect(data.sessions[monday] == nil)
    #expect(data.moved[monday]?.first?.date == wednesday)
    #expect(data.sessions[wednesday]?.first?.state == .done)
    #expect(data.report(for: monday, yearly: false).volume == 525)
  }

  @Test func pendingAndActiveHaveAccuratePrescriptions() throws {
    let waiting = StudentCalendarData(days: [day], logs: [], calendar: calendar)
    #expect(waiting.sessions[monday]?.first?.state == .pending)
    let data = StudentCalendarData(days: [day], logs: [log(0)], calendar: calendar)
    let session = try #require(data.sessions[monday]?.first)
    #expect(session.state == .active)
    #expect(data.focus == monday)
    #expect(session.moves.first?.sets.count == 3)
    #expect(session.moves.first?.sets.first?.weight == 105)
    #expect(session.moves.first?.sets.last?.weight == 100)
    #expect(data.report(for: monday, yearly: false).averageMinutes == nil)
  }

  @Test func excludesAssumedAndWarmupsFromVolumeAndClock() {
    let done = day.replacingCompletion(
      completedAt: monday, source: "student", actualDate: "2026-12-07")
    let data = StudentCalendarData(
      days: [done],
      logs: [
        log(0), log(1, minutes: 46), log(2, minutes: 120, assumed: true),
        log(3, minutes: 140, warmup: true),
      ], calendar: calendar)
    let report = data.report(for: monday, yearly: true)
    #expect(report.averageMinutes == 46)
    #expect(report.volume == 1050)
    #expect(report.buckets.count == 12)
  }
}

extension StudentCalendarTests {
  @Test func statsUseDistinctUploadIDsAndTrustedDailyBests() throws {
    let video = StudentVideo(
      id: UUID(), setLogID: nil, planExerciseID: nil, contentType: "video/mp4",
      sizeBytes: 1024, filename: nil, createdAt: monday, loggedAt: nil)
    func point(_ offset: Double, _ value: Double, low: Bool = false) -> E1RMHistoryPoint {
      E1RMHistoryPoint(
        id: UUID(), studentId: student, exerciseId: lift, family: .squat,
        setLogId: UUID(), computedAt: monday.addingTimeInterval(offset), e1RMKg: value,
        sourceWeightKg: 120, sourceReps: 4, sourceRPE: 8, confidence: low ? .low : .normal)
    }
    let data = StudentCalendarData(days: [], logs: [], calendar: calendar)
    let report = data.report(
      for: monday, yearly: false, videos: [video, video],
      points: [
        point(-30 * 86400, 135), point(0, 140), point(60, 150), point(86400, 155),
        point(86420, 220, low: true),
      ])
    #expect(report.videos == 1)
    #expect(report.lifts.first?.delta == 5)
    #expect(report.total.delta == nil)
    #expect(report.buckets.reduce(0) { $0 + $1.videos } == 1)
  }
}

extension StudentCalendarTests {
  @Test func viewportCentersOnSessionAndScrollsAcrossMonths() {
    let size = CGSize(width: 390, height: 656)
    let friday = monday.addingTimeInterval(4 * 86400)
    var view = CalendarViewport(date: friday, calendar: calendar)
    #expect(view.centerDate == friday)
    let tile = view.tile(in: size)
    #expect(tile.width > size.width * 0.8 && tile.width < size.width)
    #expect(tile.height > size.height * 0.78 && tile.height < size.height)
    view.drag(CGSize(width: 0, height: -tile.height * 4), in: size)
    #expect(calendar.component(.month, from: view.centerDate) == 1)
    view.zoom(0.05, around: CGPoint(x: 195, y: 328), in: size)
    #expect(view.tile(in: size).width == size.width / 7)
    view.jump(to: friday, overview: true)
    #expect(calendar.component(.month, from: view.centerDate) == 12)
  }
}

extension StudentCalendarTests {
  @Test func unboundHistoryPreservesExtraSetsAndUsesTheLocalTrainingDay() throws {
    let extra = StudentAddedSetLog(
      id: UUID(), studentID: student, exerciseID: UUID(),
      setIndex: 0, loggedAt: monday.addingTimeInterval(2 * 86400), loggedDate: "2026-12-07",
      weightKg: 80, reps: 3, completed: true)
    let data = StudentCalendarData(
      days: [], logs: [log(0), log(1, minutes: 60)], added: [extra],
      calendar: calendar)
    #expect(data.sessions.count == 1)
    #expect(data.sessions[monday]?.first?.moves.count == 2)
    #expect(data.report(for: monday, yearly: false).volume == 1290)
    #expect(data.report(for: monday, yearly: false).averageMinutes == 60)
  }

  @Test func dateOnlyAnchorsRemainLocalInCalifornia() throws {
    var local = calendar
    local.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
    let data = StudentCalendarData(days: [day], logs: [], calendar: local)
    #expect(local.component(.day, from: data.focus) == 7)
    #expect(local.component(.hour, from: data.focus) == 0)
  }

  @Test func overviewWithSixWeeksAndPinchAnchor() {
    let size = CGSize(width: 390, height: 646)
    let august = Date(timeIntervalSince1970: 1_785_542_400)
    var view = CalendarViewport(date: august, calendar: calendar)
    view.jump(to: august, overview: true)
    #expect(view.tile(in: size).height * 6 <= size.height + 0.001)
    let before = view.centerDate
    view.zoom(3, around: CGPoint(x: size.width / 2, y: size.height / 2), in: size)
    #expect(view.centerDate == before)
  }
}

extension StudentCalendarTests {
  @Test func backfilledServerTimestampDoesNotExtendSession() throws {
    let anchor = SetLogDTO(
      id: UUID(), studentID: student, planExerciseID: lift, setIndex: 1,
      weightKg: 100, reps: 5, completed: true,
      loggedAt: monday.addingTimeInterval(86400 * 2), loggedDate: "2026-12-07"
    ).toDomain(calendar: calendar)
    let saved = try JSONDecoder().decode(StudentSetLog.self, from: JSONEncoder().encode(anchor))
    let data = StudentCalendarData(
      days: [], logs: [saved, log(0, minutes: 480)], calendar: calendar)
    #expect(data.report(for: monday, yearly: false).averageMinutes == nil)
    #expect(data.report(for: monday, yearly: false).volume == 1025)
  }

  @Test func orphanedPlannedRowsUseOneDateWithoutLosingSameIndexExtras() {
    let first = UUID()
    let second = UUID()
    let planned = [first, second].map { _ in
      SetLogDTO(
        id: UUID(), studentID: student, planExerciseID: UUID(), planDayID: nil,
        setIndex: 0, weightKg: 105, reps: 3, completed: true,
        loggedAt: monday.addingTimeInterval(36_000), loggedDate: "2026-12-07"
      ).toDomain(calendar: calendar)
    }
    let added = [first, second].map { owner in
      StudentAddedSetLog(
        id: UUID(), studentID: student, planDayID: owner, exerciseID: lift, setIndex: 0,
        loggedAt: monday.addingTimeInterval(37_800), weightKg: 80, reps: 2, completed: true)
    }
    let data = StudentCalendarData(days: [], logs: planned, added: added, calendar: calendar)
    #expect(data.sessions[monday]?.map(\.moves.count) == [4])
    #expect(Set(data.sessions[monday]?.first?.moves.map(\.id) ?? []).count == 4)
    let extras = StudentCalendarData(days: [], logs: [], added: added, calendar: calendar)
    #expect(extras.sessions[monday]?.count == 2)
    #expect(data.report(for: monday, yearly: false).volume == 950)
    #expect(data.report(for: monday, yearly: false).averageMinutes == 30)
  }

  @Test func keepsReportedEffortWhenCoachRatesDiffer() {
    let row = StudentSetLog(
      id: UUID(), studentID: student, planExerciseID: lift, setIndex: 0, loggedAt: monday,
      weightKg: 115, reps: 3, rpe: 7, coachRPE: 9, completed: true)
    #expect(CalendarSet(plan: nil, log: row).rpe == 7)
  }
}

extension StudentCalendarTests {
  @Test func displaysZeroRepsInReserveAndAbbreviatesLongNames() {
    let set = StudentAddedSetLog(
      id: UUID(), studentID: student, exerciseID: lift, setIndex: 0,
      loggedAt: monday, weightKg: 60, reps: 3, actualRIR: 0, completed: true)
    #expect(CalendarSet(added: set).effortText == "RIR 0")
    let exercise = Exercise(
      id: lift, name: "Romanian Deadlift", exerciseType: .mainLift,
      isCompetitionLift: false, muscleGroups: [], equipment: [], createdAt: monday)
    #expect(CalendarMove(id: lift, exercise: exercise, sets: []).shortName == "RD")
  }
}

extension StudentCalendarTests {
  @Test func uploadsUseConfirmedLocalTimeBeforeServerCreation() {
    let video = StudentVideo(
      id: UUID(), setLogID: nil, planExerciseID: nil, contentType: "video/mp4",
      sizeBytes: 50, filename: nil, createdAt: monday.addingTimeInterval(-86400 * 8), loggedAt: nil)
    let file = VideoAttachment(
      id: UUID(), setLogID: UUID(), studentID: student, remoteAttachmentID: video.id,
      status: .uploaded, contentType: "video/mp4", durationSeconds: 1,
      sizeBytes: 50, recordedAt: video.createdAt, uploadedAt: monday)
    let data = StudentCalendarData(days: [], logs: [], calendar: calendar)
    let result = data.report(for: monday, yearly: false, videos: [video], local: [file])
    #expect(result.videos == 1)
    #expect(
      data.report(for: video.createdAt, yearly: false, videos: [video], local: [file]).videos == 0)
  }

  @Test func limitedVideoHistoryShowsOnlyProvenCounts() {
    let recent = (0..<100).map { index in
      StudentVideo(
        id: UUID(), setLogID: nil, planExerciseID: nil, contentType: "video/mp4",
        sizeBytes: 50, filename: nil, createdAt: monday.addingTimeInterval(Double(index)),
        loggedAt: nil)
    }
    let data = StudentCalendarData(days: [], logs: [], calendar: calendar)
    let result = data.report(for: monday, yearly: false, videos: recent)
    #expect(result.videoText == "≥100")
    #expect(result.buckets.first?.videoText == "—")
    #expect(result.buckets.last?.videoText == "0")
    #expect(data.report(for: monday, yearly: false, videosLoaded: false).videoText == "—")
    #expect(
      data.report(for: monday, yearly: false, videos: Array(recent.dropFirst())).videoText == "99")
  }
}

extension StudentCalendarTests {
  @MainActor @Test func unboundReplayKeepsHistoryWithoutOfferingRetry() async throws {
    let services = VideoUploadServices.demo()
    let failed = VideoAttachment(
      id: UUID(), setLogID: UUID(), studentID: student, status: .failed,
      contentType: "video/mp4", durationSeconds: 4, sizeBytes: 200, recordedAt: monday)
    let delivered = VideoAttachment(
      id: UUID(), setLogID: failed.setLogID, studentID: student, status: .uploaded,
      contentType: "video/mp4", durationSeconds: 4, sizeBytes: 200,
      recordedAt: monday.addingTimeInterval(-1800), uploadedAt: monday)
    try await services.manager.repository.save(delivered)
    try await services.manager.repository.save(failed)
    let replay = CompletedVideoReplayModel(services: services, feedback: nil, allowsRetry: false)
    await replay.load(studentID: student)
    #expect(replay.local.contains { $0.id == failed.id })
    #expect(replay.uploadState(setLogID: failed.setLogID) == nil)
    #expect(replay.historyVideo(setLogID: failed.setLogID) == .local(delivered.id))
  }
}

extension StudentCalendarTests {
  @Test func unboundWarmupOnlyExerciseCannotHideOtherRecordedExercises() throws {
    let warmup = StudentSetLog(
      id: UUID(), studentID: student, planExerciseID: UUID(), setIndex: 0,
      loggedAt: monday.addingTimeInterval(30000), weightKg: 40, reps: 10, completed: true,
      isWarmup: true)
    let work = log(0)
    let data = StudentCalendarData(days: [], logs: [warmup, work], calendar: calendar)
    let entry = try #require(data.sessions[monday]?.first)
    #expect(entry.moves.count == 1)
    #expect(entry.sets.first?.logID == work.id)
    #expect(data.report(for: monday, yearly: false).volume == 525)
    let onlyWarmups = StudentCalendarData(days: [], logs: [warmup], calendar: calendar)
    #expect(onlyWarmups.sessions.isEmpty)
  }
}

extension StudentCalendarTests {
  @Test func importedBaselineKeepsValuesAndPointButFillCannotSetBest() throws {
    let imported = log(0, assumed: true)
    let filled = StudentSetLog(
      id: UUID(), studentID: student, planExerciseID: lift, setIndex: 1,
      loggedAt: imported.loggedAt, weightKg: 140, reps: 3, completed: true,
      filledBy: "coach", assumed: true)
    let data = StudentCalendarData(days: [], logs: [imported, filled], calendar: calendar)
    func point(_ id: UUID, _ date: Date, _ value: Double) -> E1RMHistoryPoint {
      E1RMHistoryPoint(
        id: UUID(), studentId: student, exerciseId: lift, family: .squat, setLogId: id,
        computedAt: date, e1RMKg: value, sourceWeightKg: 105, sourceReps: 5,
        sourceRPE: nil, confidence: .normal, origin: .imported)
    }
    let report = data.report(
      for: monday, yearly: false,
      points: [
        point(imported.id, monday, 125), point(filled.id, monday, 165),
        point(UUID(), monday.addingTimeInterval(86400), 130),
      ])
    #expect(report.volume == 0)
    #expect(report.averageMinutes == nil)
    #expect(report.lifts.first?.delta == 5)
    let row = try #require(data.sessions[monday]?.first?.sets.first)
    #expect(row.imported && row.loadText == "105" && row.reps == 5)
  }

  @Test func twoKnownTrainingDaysAtTheSameDateAreNotCollapsed() {
    let first = day
    let second = StudentPlanDay(id: UUID(), date: monday, exercises: [])
    let data = StudentCalendarData(days: [first, second], logs: [log(0)], calendar: calendar)
    #expect(data.sessions[monday]?.count == 2)
    #expect(data.sessions[monday]?.first { $0.id == first.id }?.sets.first?.weight == 105)
  }
}
