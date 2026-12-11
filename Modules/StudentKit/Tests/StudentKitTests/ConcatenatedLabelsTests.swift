import CoreModels
import Foundation
import Testing

@testable import StudentKit

@Test func trainingDayNamesUseWholeLocalizedPhrases() {
  #expect(
    TrainingSequenceText.dayName(labelDay([.deadlift]), locale: studentTestLocale)
      == studentCopy("硬拉日", traditional: "硬舉日", english: "Deadlift day"))
  #expect(
    TrainingSequenceText.dayName(labelDay([.squat, .bench]), locale: studentTestLocale)
      == studentCopy("深蹲卧推日", traditional: "深蹲臥推日", english: "Squat / Bench press day"))
  #expect(
    TrainingSequenceText.dayName(labelDay([]), locale: studentTestLocale)
      == studentCopy("训练日", traditional: "訓練日", english: "Training day"))
  #expect(
    TrainingSequenceText.dayName(labelDay([.squat, .bench, .deadlift]), locale: studentTestLocale)
      == studentCopy("SBD 日", traditional: "SBD 日", english: "SBD day"))
}

private func labelDay(_ families: [LiftFamily]) -> StudentPlanDay {
  let date = Date(timeIntervalSince1970: 0)
  return StudentPlanDay(
    id: UUID(), date: date,
    exercises: families.enumerated().map { index, family in
      StudentPlanExercise(
        id: UUID(),
        exercise: Exercise(
          id: UUID(), name: family.rawValue, exerciseType: .mainLift,
          mainLiftFamily: family, isCompetitionLift: true, muscleGroups: [],
          equipment: [], movementPattern: [], createdAt: date
        ), sequenceIndex: index, prescribedSets: []
      )
    }
  )
}

@Test func dashboardLiftSubtitlesUseWholeLocalizedPhrases() {
  #expect(
    TrainingDayPresentation.liftSubtitle([.deadlift], locale: studentTestLocale)
      == studentCopy("硬拉日", traditional: "硬舉日", english: "Deadlift day"))
  #expect(
    TrainingDayPresentation.liftSubtitle([.squat, .bench], locale: studentTestLocale)
      == studentCopy("深蹲、卧推日", traditional: "深蹲、臥推日", english: "Squat / Bench press day"))
  #expect(TrainingDayPresentation.liftSubtitle([], locale: studentTestLocale) == "")
  #expect(
    TrainingDayPresentation.liftSubtitle([.squat, .bench, .deadlift], locale: studentTestLocale)
      == studentCopy("蹲·推·拉", traditional: "蹲·推·拉", english: "Squat·Bench·Deadlift")
  )
}
