import CoreModels
import Foundation
import Testing

@testable import StudentKit

struct AllDaySummaryTests {
  static func rows(_ sets: [PrescribedSet]) -> [TodayWorkoutSetRowDraft] {
    let slot = UUID()
    return sets.map {
      TodayWorkoutSetRowDraft(
        id: $0.id, planExerciseID: slot, exerciseID: slot, exerciseName: "Squat",
        isAccessory: false, prescribed: $0, actualWeight: $0.weightKg,
        actualReps: $0.reps, actualRPE: $0.rpe)
    }
  }

  static func sets(
    _ count: Int, reps: Int = 5, weight: Decimal? = nil,
    intensity: PrescribedIntensity? = nil, load: PlanLoadMode? = nil,
    repsMax: Int? = nil, anchor: PercentageAnchor? = nil
  ) -> [PrescribedSet] {
    (0..<count).map {
      PrescribedSet(
        id: UUID(), setIndex: $0, weightKg: weight, intensity: intensity,
        percentageAnchor: anchor, loadMode: load, reps: reps, repsMax: repsMax)
    }
  }

  @Test func uniformWeight() {
    let result = AllDayExerciseSummary.build(rows: Self.rows(Self.sets(4, reps: 8, weight: 130)))
    #expect(result.segments.map(\.reps) == ["4×8"])
    #expect(result.segments.map(\.load) == ["130"])
    #expect(result.segments.first?.intensityOnly == false)
  }
}

extension AllDaySummaryTests {
  @Test func perSetWeightsAndRepSegments() {
    let weights = Self.sets(2, reps: 3, weight: 135) + Self.sets(1, reps: 3, weight: 120)
    let result = AllDayExerciseSummary.build(rows: Self.rows(weights))
    #expect(result.segments.map(\.reps) == ["3×3"])
    #expect(result.segments.map(\.load) == ["135×2 / 120"])
    let mixed = AllDayExerciseSummary.build(
      rows: Self.rows(
        Self.sets(1, reps: 1, weight: 150) + Self.sets(3, reps: 3, weight: 135)))
    #expect(mixed.segments.map(\.reps) == ["1×1", "3×3"])
    #expect(mixed.segments.map(\.load) == ["150", "135"])
  }

  @Test func actualValuesAndShortRepsUseStyleMarkersAndPreferredUnits() {
    var rows = Self.rows(Self.sets(4, reps: 6, weight: 100))
    rows[0].actualWeight = 90
    rows[0].actualReps = 4
    rows[0].loggedSetID = UUID()
    let result = AllDayExerciseSummary.build(rows: rows)
    #expect(result.segments.map(\.reps) == ["1×4/6", "3×6"])
    #expect(result.segments.map(\.load) == ["90", "100"])
    #expect(result.segments[0].shortReps)
    #expect(result.segments[0].repsChanged)
    #expect(result.segments[0].loadChanged)
    #expect(AllDayExerciseSummary.build(rows: rows, unit: .lb).segments[0].load == "198.4")
    rows[0].actualWeight = nil
    #expect(AllDayExerciseSummary.build(rows: rows).segments[0].load == "—")
  }
}

extension AllDaySummaryTests {
  struct PrescriptionCase: Sendable {
    let sets: [PrescribedSet]
    let reps: String
    let load: String
    let effort: String
    init(_ sets: [PrescribedSet], _ reps: String, _ load: String, _ effort: String = "RPE —") {
      self.sets = sets
      self.reps = reps
      self.load = load
      self.effort = effort
    }
  }
  static let prescriptionCases: [PrescriptionCase] = [
    .init(Self.sets(4, intensity: .weightRange(100, 110)), "4×5", "100–110"),
    .init(Self.sets(3, reps: 8, weight: 60, repsMax: 10), "3×8–10", "60"),
    .init(
      Self.sets(3, reps: 10, load: .bodyweight), "3×10",
      studentCopy("自重", traditional: "自重", english: "BW")),
    .init(
      Self.sets(3, reps: 8, weight: 10, load: .bodyweight), "3×8",
      studentCopy("自重+10", traditional: "自重+10", english: "BW+10")),
    .init(
      Self.sets(4, reps: 12, intensity: .rpe(8), load: .freeWeight), "4×12",
      studentCopy("自选", traditional: "自選", english: "Self-selected"), "RPE 8"),
    .init(Self.sets(3, intensity: .rpe(8)), "3×5", "—", "RPE 8"),
    .init(Self.sets(3, intensity: .rpeRange(7, 8)), "3×5", "—", "RPE 7–8"),
    .init(Self.sets(3, reps: 10, intensity: .rir(2)), "3×10", "—", "RIR 2"),
    .init(Self.sets(4, weight: 100, intensity: .rpe(7)), "4×5", "100", "RPE 7"),
    .init(Self.sets(5, intensity: .percentage(75)), "5×5", "75%"),
    .init(
      Self.sets(3, intensity: .percentage(60), anchor: .topSet), "3×5",
      studentCopy("60% 顶组", traditional: "60% 頂組", english: "60% Top set")),
  ]
  @Test(arguments: prescriptionCases)
  func rangesBodyweightAndEffortPrescriptions(sample: PrescriptionCase) {
    let result = AllDayExerciseSummary.build(
      rows: Self.rows(sample.sets), locale: studentTestLocale)
    #expect(result.segments.map(\.reps) == [sample.reps])
    #expect(result.segments.map(\.load) == [sample.load])
    #expect(result.segments.map(\.effort) == [sample.effort])
  }

  @Test func varyingRPEKeepsCoachWordsAndHidesSuggestedWeightsUntilRecorded() {
    let sets = [6, 7, 8, 8].flatMap { Self.sets(1, reps: 12, intensity: .rpe(Decimal($0))) }
    var rows = Self.rows(sets)
    for index in rows.indices { rows[index].actualWeight = 60 }
    let result = AllDayExerciseSummary.build(rows: rows)
    #expect(result.segments.map(\.load) == ["—"])
    #expect(result.segments.map(\.effort) == ["RPE 6/7/8/8"])
    #expect(result.segments[0].intensityOnly)
    let weighted = [6, 7, 8, 8].flatMap {
      Self.sets(1, reps: 12, weight: 100, intensity: .rpe(Decimal($0)))
    }
    #expect(AllDayExerciseSummary.build(rows: Self.rows(weighted)).segments.map(\.load) == ["100"])
    for index in rows.indices { rows[index].loggedSetID = UUID() }
    #expect(AllDayExerciseSummary.build(rows: rows).segments.map(\.load) == ["60"])
  }

  @Test func resolvedPercentageAndEmptyAddedExercise() {
    var rows = Self.rows(Self.sets(5, intensity: .percentage(75)))
    for index in rows.indices { rows[index].actualWeight = 112.5 }
    #expect(AllDayExerciseSummary.build(rows: rows).segments.map(\.load) == ["112.5"])
    rows = Self.rows(Self.sets(3, intensity: .percentage(60), anchor: .topSet))
    for index in rows.indices { rows[index].actualWeight = 90 }
    #expect(AllDayExerciseSummary.build(rows: rows).segments.map(\.load) == ["90"])
    rows = Self.rows(Self.sets(1))
    rows[0].studentAddedDayID = UUID()
    rows[0].actualReps = nil
    #expect(
      AllDayExerciseSummary.build(rows: rows, locale: studentTestLocale).segments.map(
        \.load) == [studentCopy("未记录", traditional: "未記錄", english: "Not recorded")])
    rows[0].actualWeight = 50
    rows[0].actualReps = 8
    #expect(AllDayExerciseSummary.build(rows: rows).segments.map(\.reps) == ["1×8"])
    #expect(AllDayExerciseSummary.build(rows: rows).segments.map(\.load) == ["50"])
  }
}

extension AllDaySummaryTests {
  @Test func allDayKeypadUsesPreferredUnit() {
    let row = Self.rows(Self.sets(1, weight: 100))[0]
    let cells = WorkoutKeypadCell.allDayCells(draft: row, unit: .lb)
    #expect(cells[0].value == "220.5")
    #expect(cells[0].unit == "lb")
  }

  @Test func oldPrescriptionCacheStillDecodesAfterAMRAPProjection() throws {
    let set = Self.sets(1, weight: 100)[0]
    var object = try #require(
      JSONSerialization.jsonObject(with: MeetPRCodec.encoder.encode(set)) as? [String: Any])
    object.removeValue(forKey: "set_type")
    let restored = try MeetPRCodec.decoder.decode(
      PrescribedSet.self,
      from: JSONSerialization.data(withJSONObject: object))
    #expect(restored.setType == .working)
    #expect(restored.weightKg == 100)
    #expect(restored.id == set.id)
  }
}

@Test func fixedColumnsReserveMissingWeightForRPE() {
  let result = AllDayExerciseSummary.build(
    rows: AllDaySummaryTests.rows(AllDaySummaryTests.sets(3, intensity: .rpe(8))))
  #expect(result.segments.map(\.load) == ["—"])
  #expect(result.segments.map(\.effort) == ["RPE 8"])
}

extension AllDaySummaryTests {
  @Test func sameRepsStayInOneSegmentAfterRecordingOneWeight() {
    var rows = Self.rows(Self.sets(4, reps: 5, weight: 100))
    rows[0].actualWeight = 90
    rows[0].loggedSetID = UUID()
    let result = AllDayExerciseSummary.build(rows: rows)
    #expect(result.segments.map(\.reps) == ["4×5"])
    #expect(result.segments.map(\.load) == ["90 / 100×3"])
    #expect(result.segments.first?.weightChanged == true)
  }
}

extension AllDaySummaryTests {
  @Test func recordedWeightedSetsKeepEveryRPEInTheSummary() {
    var rows = Self.rows(Self.sets(4, reps: 7, weight: 100))
    for (index, value) in [6, 7, 8, 8].enumerated() {
      rows[index].actualWeight = [95, 100, 105, 110][index]
      rows[index].actualRPE = Decimal(value)
      rows[index].loggedSetID = UUID()
    }
    let result = AllDayExerciseSummary.build(rows: rows)
    #expect(result.segments.map(\.reps) == ["4×7"])
    #expect(result.segments.map(\.load) == ["95 / 100 / 105 / 110"])
    #expect(result.segments.map(\.effort) == ["RPE 6/7/8/8"])
    rows[1].actualRPE = nil
    #expect(AllDayExerciseSummary.build(rows: rows).segments.map(\.effort) == ["RPE 6/—/8/8"])
    for (index, value) in [3, 2, 1, 1].enumerated() {
      rows[index].actualRPE = nil
      rows[index].actualRIR = value
    }
    #expect(AllDayExerciseSummary.build(rows: rows).segments.map(\.effort) == ["RIR 3/2/1/1"])
  }
}

extension AllDaySummaryTests {
  @Test func emptyRecordedEffortKeepsCoachTypeWithoutRestoringTarget() {
    var rows = Self.rows(Self.sets(2, weight: 100, intensity: .rir(2)))
    for index in rows.indices { rows[index].loggedSetID = UUID() }
    #expect(AllDayExerciseSummary.build(rows: rows).segments.map(\.effort) == ["RIR —"])
    rows[0].actualRPE = 8
    #expect(AllDayExerciseSummary.build(rows: rows).segments.map(\.effort) == ["RPE 8 / RIR —"])
  }
}

extension AllDaySummaryTests {
  @Test func emptyEffortUsesRememberedTypeAfterCoachAndNeverRelabelsActuals() {
    var rows = Self.rows(Self.sets(2, weight: 100))
    #expect(
      AllDayExerciseSummary.build(rows: rows, previousEffort: .rir).segments[0].effort == "RIR —")
    rows[0].prescribed = PrescribedSet(
      id: rows[0].id, setIndex: 0, weightKg: 100, intensity: .rpe(7), reps: 5)
    rows[0].loggedSetID = UUID()
    #expect(
      AllDayExerciseSummary.build(rows: rows, previousEffort: .rir).segments[0].effort
        == "RPE — / RIR —")
    rows[0].actualRPE = 8
    #expect(
      AllDayExerciseSummary.build(rows: rows, previousEffort: .rir).segments[0].effort
        == "RPE 8 / RIR —")
  }
}

extension AllDaySummaryTests {
  @Test func allDayTopSetDropGroupsAdjacentPrescriptionsAndListsVaryingDrops() {
    let top = PrescribedSet(id: UUID(), setIndex: 0, reps: 3, rpe: 8)
    func backoffs(_ drops: [Decimal], reps: Int = 5) -> [PrescribedSet] {
      drops.enumerated().map {
        PrescribedSet(
          id: UUID(), setIndex: $0.offset + 1, topSetDropKg: $0.element,
          loadMode: .freeWeight, reps: reps)
      }
    }
    let locale = studentTestLocale
    let label = studentCopy("顶组", traditional: "頂組", english: "Top set")
    var rows = Self.rows([top] + backoffs([10, 10, 10]))
    let before = AllDayExerciseSummary.build(rows: rows, locale: locale).segments
    #expect(before.map(\.reps) == ["1×3", "3×5"])
    #expect(before.map(\.load) == ["—", label + " −10"])
    #expect(before.map(\.effort) == ["RPE 8", "RPE —"])
    let pounds = AllDayExerciseSummary.build(rows: rows, unit: .lb, locale: locale)
    #expect(pounds.segments.last?.load == label + " −22")
    for index in 1...3 { rows[index].actualWeight = 190 }
    #expect(AllDayExerciseSummary.build(rows: rows).segments.last?.load == "190")
    rows = Self.rows([top] + backoffs([5, 7.5, 10], reps: 3))
    let varied = AllDayExerciseSummary.build(rows: rows, locale: locale).segments
    #expect(varied.map(\.load) == ["—", label + " −5/−7.5/−10"])
    rows[1].actualWeight = 95
    rows[2].actualWeight = 92.5
    rows[3].actualWeight = 90
    #expect(AllDayExerciseSummary.build(rows: rows).segments.last?.load == "95/92.5/90")
  }
}

extension AllDaySummaryTests {
  @Test func pendingDropKeepsSavedRepsAndEffortWhileWaitingForWeight() {
    let set = PrescribedSet(
      id: UUID(), setIndex: 1, topSetDropKg: 10, loadMode: .freeWeight, reps: 5)
    var row = Self.rows([set])[0]
    row.loggedSetID = UUID()
    row.actualRPE = 6
    row.actualReps = 4
    let segment = AllDayExerciseSummary.build(rows: [row], locale: studentTestLocale).segments.first
    #expect(segment?.reps == "1×4/5")
    #expect(segment?.effort == "RPE 6")
    #expect(segment?.load == studentCopy("顶组 −10", traditional: "頂組 −10", english: "Top set −10"))
  }
}

extension AllDaySummaryTests {
  @Test func bodyweightSummaryUsesActualLoadsAndPreservesOrder() {
    let cases: [([Decimal?], String)] = [
      ([nil, 0, nil], "自重"), ([10, 10, 10], "自重+10"), ([nil, 10, 10], "自重+10"),
      ([5, 10], "自重+5/10"), ([5, 10, 10], "自重+5/10/10"), ([nil, 5, 10], "自重+0/5/10"),
    ]
    for (loads, expected) in cases {
      var rows = Self.rows(
        Self.sets(loads.count, reps: 10, weight: 15, intensity: .rir(2), load: .bodyweight))
      for index in rows.indices {
        rows[index].completed = true
        rows[index].actualWeight = loads[index]
      }
      let result = AllDayExerciseSummary.build(rows: rows, locale: Locale(identifier: "zh-Hans"))
      #expect(result.segments.map(\.load) == [expected])
      #expect(result.segments.map(\.reps) == ["\(loads.count)×10"])
      #expect(result.segments.map(\.effort) == ["RIR —"])
      #expect(result.segments.first?.weightChanged == false)
    }
  }
}

extension AllDaySummaryTests {
  @Test func bodyweightSummaryCombinesPrescribedExtraAndFailedLoads() {
    var rows = Self.rows(
      Self.sets(1, weight: 5, load: .bodyweight) + Self.sets(3, load: .bodyweight))
    rows[0].actualWeight = nil
    rows[1].failed = true
    rows[1].actualWeight = 10
    rows[2].isExtra = true
    rows[2].actualWeight = 10
    rows[3].isWarmup = true
    rows[3].actualWeight = 15
    let pounds = AllDayExerciseSummary.build(
      rows: rows, unit: .lb, locale: Locale(identifier: "en"))
    #expect(pounds.segments.map(\.load) == ["BW+11/22/22"])
    let chinese = AllDayExerciseSummary.build(rows: rows, locale: Locale(identifier: "zh-Hant"))
    #expect(chinese.segments.map(\.load) == ["自重+5/10/10"])
  }

  @Test func bodyweightSummaryKeepsMixedLoadsAndRecordedEffort() {
    var rows = Self.rows(Self.sets(2, load: .bodyweight) + Self.sets(1, weight: 40))
    rows[0].loggedSetID = UUID()
    rows[0].actualRPE = 9
    rows[1].loggedSetID = UUID()
    rows[1].actualWeight = 10
    let summary = AllDayExerciseSummary.build(rows: rows, locale: Locale(identifier: "en"))
    #expect(summary.segments.map(\.load) == ["BW / BW+10 / 40"])
    #expect(summary.segments.map(\.effort) == ["RPE 9/—/—"])
  }
}
