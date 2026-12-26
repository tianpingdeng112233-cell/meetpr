import CoreModels
import Foundation

struct WarmupPresentation: Sendable {
  struct Row: Identifiable, Sendable {
    let number: Int
    let heading: String?
    let name: String
    let detail: String
    let spoken: String
    var id: Int { number }
  }

  let title: String
  let count: String
  let intro: String
  let finishTitle: String
  let done: Bool
  let spoken: String
  let rows: [Row]

  init(_ routine: PreTrainingWarmup, locale: Locale = .current) {
    done = routine.doneAt != nil
    title = StudentStrings.localizedInLanguage(.routineTitle, locale: locale)
    intro = StudentStrings.localizedInLanguage(.routineIntro, locale: locale)
    finishTitle = StudentStrings.localizedInLanguage(
      done ? .routineFinished : .routineFinish, locale: locale)
    count = StudentStrings.replacing(
      .routineCount, values: [String(routine.count)], locale: locale, explicitLanguage: true)
    let status = StudentStrings.localizedInLanguage(.routineDone, locale: locale)
    spoken = StudentStrings.commaSeparated(
      done ? [title, count, status] : [title, count], locale: locale)
    var result: [Row] = []
    for section in routine.sections {
      for (index, exercise) in section.exercises.enumerated() {
        let number = result.count + 1
        let name = exercise.displayName(locale: locale)
        let details = [exercise.volume, exercise.note].compactMap { $0 }.filter { !$0.isEmpty }
        result.append(
          Row(
            number: number, heading: index == 0 ? section.title : nil, name: name,
            detail: details.joined(separator: " · "),
            spoken: StudentStrings.commaSeparated([String(number), name] + details, locale: locale))
        )
      }
    }
    rows = result
  }
}

extension PreTrainingWarmup.Movement {
  fileprivate func displayName(locale: Locale) -> String {
    if locale.language.languageCode?.identifier == "en",
      let nameEn = nameEn?.trimmingCharacters(in: .whitespacesAndNewlines), !nameEn.isEmpty
    {
      return nameEn
    }
    return CatalogExerciseName.display(name, isCatalog: isCatalog, locale: locale)
  }
}
