import CoreModels
import SwiftUI

#if DEBUG
  #Preview("Exercise picker") {
    let names = ["竞技深蹲", "竞技卧推", "传统硬拉", "杠铃划船", "腿举", "腿弯举", "山羊挺身", "绳索三头下压"]
    let exercises = names.enumerated().map { index, name in
      Exercise(
        id: UUID(), name: name, exerciseType: index < 3 ? .mainLift : .accessory,
        mainLiftFamily: index < 3 ? LiftFamily.allCases[index] : nil,
        isCompetitionLift: index < 3, muscleGroups: [index == 3 ? .back : .quad],
        equipment: [index < 4 ? .barbell : .machine],
        movementPattern: [index == 0 ? .squat : .horizontalPush], createdAt: .now)
    }
    let catalog = ExercisePickerCatalog(
      exercises,
      frequency: Dictionary(uniqueKeysWithValues: exercises.map { ($0.id, 20) }),
      blocked: [
        exercises[3].id: .init(
          subtitle: ExercisePickerCopy.unavailableToday.text,
          message: StudentStrings.localized(.addedInPlan))
      ])
    ExercisePicker(
      title: StudentStrings.localized(.addedAddExercise),
      placeholder: StudentStrings.localized(.addedSearch),
      emptyAction: ExercisePickerCopy.joinEmpty.text,
      actionTitle: ExercisePickerCopy.join.counted, source: .ready(catalog),
      onComplete: { _ in }, onClose: {}, onFeedback: { _ in },
      state: .init(selected: [exercises[2].id]))
  }
#endif
