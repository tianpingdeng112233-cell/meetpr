import CoreModels
import DesignSystem
import Foundation
import Networking
import Testing
import ViewInspector

@testable import CoachKit

@MainActor
@Suite("Coach self-added detail")
struct CoachDayDetailPresentationTests {
  @Test func extraSetsStayOutsidePrescribedFractionAndAddedExercisesGroupByOwner() throws {
    let day = fixture()
    let presentation = CoachDayDetailPresentation(day: day)
    let planned = try #require(presentation.planned.first)
    #expect(planned.prescribed.map(\.setIndex) == [0, 2])
    #expect(planned.extra.map(\.setIndex) == [3, 4])
    #expect(planned.prescribed.count == 2)
    #expect(day.completedSetCount == 2)
    #expect(day.plannedSetCount == 3)
    #expect(presentation.added.count == 1)
    #expect(presentation.added.first?.logs.map(\.setIndex) == [0, 1])
  }

  @Test func rendersOneExtraGroupCaptionAndSeparateAddedCard() throws {
    let inspected = try CoachDayDetailView(day: fixture()).inspect()
    let caption = CoachLocalization.localized("coach.execution.addedByStudent")
    #expect(
      try inspected.findAll(ViewType.Text.self).filter { try $0.string() == caption }.count == 1)
    #expect(
      try inspected.find(
        text: CoachLocalization.localized(
          "coach.execution.studentAddedSets \(2)")
      ).string().isEmpty == false)
    #expect(
      try inspected.find(
        text: CoachLocalization.localized(
          "coach.execution.loggedSetsFraction \(2) \(3)")
      ).string().isEmpty == false)
    let rows = inspected.findAll(SetReadOnlyCell.self)
    #expect(rows.count == 4)
    for row in rows {
      #expect(try row.findAll(ViewType.Text.self).allSatisfy { try $0.string() != caption })
    }
  }

  @Test func unchangedPlannedOnlyDetailHasNoAddedCaption() throws {
    let sample = fixture()
    let day = StudentExecutionDay(
      date: sample.date, planDay: sample.planDay,
      allLogs: sample.allLogs.filter { $0.planExerciseID != nil && $0.setIndex < 3 },
      planDays: sample.planDays)
    let inspected = try CoachDayDetailView(day: day).inspect()
    let caption = CoachLocalization.localized("coach.execution.addedByStudent")
    #expect(try inspected.findAll(ViewType.Text.self).allSatisfy { try $0.string() != caption })
    #expect(inspected.findAll(SetReadOnlyCell.self).isEmpty)
  }

  @Test func accessibleRowRetainsFullSetMetricsWithoutExtraLabel() throws {
    let log = try #require(fixture().allLogs.first { $0.setIndex == 4 })
    let inspected = try CoachSetReadOnlyRow(log: log, isAccessibilitySize: true).inspect()
    #expect(try inspected.find(text: "100 kg").string() == "100 kg")
    #expect(try inspected.find(text: "3").string() == "3")
    #expect(try inspected.find(text: "#5").string() == "#5")
    let caption = CoachLocalization.localized("coach.execution.addedByStudent")
    #expect(try inspected.findAll(ViewType.Text.self).allSatisfy { try $0.string() != caption })
  }

  func fixture() -> StudentExecutionDay {
    let sample = CoachStudentFeatureFixtures.exercise()
    let exercise = StudentPlanExercise(
      id: sample.id, exercise: sample.exercise, sequenceIndex: 0,
      prescribedSets: (0..<3).map {
        PrescribedSet(id: UUID(), setIndex: $0, weightKg: 100, reps: 3)
      })
    let planDay = StudentPlanDay(
      id: UUID(), weekNumber: 2, dayOfWeek: 4,
      date: CoachStudentFeatureFixtures.startDate, exercises: [exercise])
    let addedExerciseID = UUID()
    let planned = [4, 2, 3, 0].map { index in
      CoachSetLogDTO(
        id: UUID(), studentID: CoachStudentFeatureFixtures.studentID,
        planExerciseID: exercise.id, setIndex: index, weightKg: 100, reps: 3,
        completed: true, loggedAt: planDay.date)
    }
    let added = [1, 0].map { index in
      CoachSetLogDTO(
        id: UUID(), studentID: CoachStudentFeatureFixtures.studentID,
        planExerciseID: nil, planDayID: planDay.id, adhoc: true, exerciseID: addedExerciseID,
        setIndex: index, weightKg: 12.5, reps: 12, completed: true, loggedAt: planDay.date)
    }
    let unrelated = CoachSetLogDTO(
      id: UUID(), studentID: CoachStudentFeatureFixtures.studentID,
      planExerciseID: nil, planDayID: UUID(), adhoc: true, exerciseID: addedExerciseID,
      setIndex: 2, weightKg: 12.5, reps: 12, completed: true, loggedAt: planDay.date)
    return StudentExecutionDay(
      date: planDay.date, planDay: planDay,
      allLogs: planned + added + [unrelated], planDays: [planDay])
  }
}

@MainActor
@Test func allDayCoachShowsActualAndTargetEvenWhenTheyMatch() throws {
  let day = CoachDayDetailPresentationTests().fixture()
  let prescribed = try #require(day.planDay?.exercises.first?.prescribedSets.first)
  let log = try #require(day.allLogs.first { $0.setIndex == 0 })
  #expect(CoachDayDetailPresentation.matchesPrescription(log, prescribed: prescribed))
  let changed = PrescribedSet(id: UUID(), setIndex: 0, weightKg: 102.5, reps: 3)
  #expect(!CoachDayDetailPresentation.matchesPrescription(log, prescribed: changed))
  let row = try CoachSetReadOnlyRow(
    log: log, isAccessibilitySize: false, prescribed: prescribed
  ).inspect()
  #expect(try row.find(text: "100 kg").string() == "100 kg")
  #expect(
    try row.find(text: CoachLocalization.localized("coach.execution.target") + " 100").string()
      == CoachLocalization.localized("coach.execution.target") + " 100")
  #expect(
    try row.find(text: CoachLocalization.localized("coach.execution.target") + " 3").string()
      == CoachLocalization.localized("coach.execution.target") + " 3")
  #expect(row.findAll { try $0.accessibilityIdentifier() == "coach.set.asPrescribed" }.isEmpty)
}

@MainActor
@Test(arguments: [PlanLoadMode.freeWeight, .rpe])
func asPrescribedEmptyWeightStillShowsDash(mode: PlanLoadMode) throws {
  let log = CoachSetLogDTO(
    id: UUID(), studentID: UUID(), planExerciseID: UUID(),
    setIndex: 0, weightKg: nil, reps: 5, rpe: 8, completed: true, loggedAt: .now)
  let set = PrescribedSet(id: UUID(), setIndex: 0, loadMode: mode, reps: 5, rpe: 8)
  let row = CoachSetReadOnlyRow(log: log, isAccessibilitySize: false, prescribed: set)
  let inspected = try row.inspect()
  #expect(try inspected.find(text: "—").string() == "—")
  #expect(
    inspected.findAll { try $0.accessibilityIdentifier() == "coach.set.asPrescribed" }.isEmpty)
  #expect(try inspected.find(text: "RPE 8").string() == "RPE 8")
}

@MainActor
@Test func coachPercentageTargetKeepsItsAnchorAlongsideConvertedWeight() throws {
  let log = CoachSetLogDTO(
    id: UUID(), studentID: UUID(), planExerciseID: UUID(), setIndex: 0,
    weightKg: 120, reps: 5, completed: true, loggedAt: .now)
  let prescribed = PrescribedSet(
    id: UUID(), setIndex: 0, intensity: .percentage(60), percentageAnchor: .topSet,
    loadMode: .percentage, reps: 5)
  let row = try CoachSetReadOnlyRow(
    log: log, isAccessibilitySize: false, prescribed: prescribed
  ).inspect()
  let target =
    CoachLocalization.localized("coach.execution.target") + " 60% "
    + CoachLocalization.localized("coach.execution.topSet")
  #expect(try row.find(text: target).string() == target)
  #expect(try row.find(text: "120 kg").string() == "120 kg")
}

extension CoachDayDetailPresentationTests {
  @Test(arguments: [false, true])
  func failureFallbackReachesBothRowLayouts(accessible: Bool) throws {
    let json = """
      {"id":"\(UUID())","student_id":"\(UUID())","plan_exercise_id":"\(UUID())",
       "set_index":0,"reps":1,"completed":true,"logged_at":"2026-12-30T10:00:00Z","to_failure":true}
      """
    let log = try MeetPRCodec.decoder.decode(CoachSetLogDTO.self, from: Data(json.utf8))
    let label = CoachLocalization.localized("coach.execution.failure")
    let view = CoachSetReadOnlyRow(log: log, isAccessibilitySize: accessible)
    #expect(try view.inspect().find(text: label).string() == label)
    let planned = try #require(log.plannedLog)
    #expect(VideoSetInfo(log: planned).setType.isFailure)
  }
}
