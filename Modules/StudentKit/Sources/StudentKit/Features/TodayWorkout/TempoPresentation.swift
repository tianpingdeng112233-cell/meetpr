import CoreModels
import Foundation

struct TempoPresentation: Equatable, Sendable {
  static let locale =
    Bundle.module.preferredLocalizations.first.map(Locale.init(identifier:))
    ?? .current

  let badge: String
  let detail: String?
  let spoken: String
  let multiple: Bool

  init?(_ tempo: ExerciseTempo?, locale: Locale = Self.locale) {
    guard let tempo else { return nil }
    multiple = tempo.phases.count > 1
    if multiple {
      badge = tempo.label
      detail = tempo.text
    } else {
      badge = tempo.text ?? tempo.secondsLabel(locale: locale)
      detail = nil
    }
    let title = StudentStrings.localizedInLanguage(.tempo, locale: locale)
    spoken =
      tempo.text.map { StudentStrings.commaSeparated([title, $0], locale: locale) }
      ?? title + " " + tempo.label.replacing("-", with: " ")
  }

  struct Clause: Sendable {
    let text: String
    let spaceBefore: Bool
  }

  /// A space after a comma separates clauses only when both fit on the same line.
  var clauses: [Clause] {
    guard let detail else { return [] }
    var result = [Clause]()
    var spaceBefore = false
    var part = ""
    for character in detail {
      if part.isEmpty, result.last?.text.last == ",", character == " " {
        spaceBefore = true
        continue
      }
      part.append(character)
      if character == "，" || character == "," {
        result.append(Clause(text: part, spaceBefore: spaceBefore))
        part = ""
        spaceBefore = false
      }
    }
    if !part.isEmpty { result.append(Clause(text: part, spaceBefore: spaceBefore)) }
    return result
  }
}

extension StudentPlanExercise {
  func historyNote(locale: Locale = TempoPresentation.locale) -> String? {
    let note = CoachNoteDisplay.text(notes)
    guard let tempo else { return note }
    let title = StudentStrings.localizedInLanguage(.tempo, locale: locale)
    let line: String
    if tempo.phases.count == 1 {
      line = tempo.text ?? title + " " + tempo.secondsLabel(locale: locale)
    } else {
      let separator = InterfaceLanguage(locale: locale) == .english ? ": " : "："
      line = title + " " + tempo.label + (tempo.text.map { separator + $0 } ?? "")
    }
    return [line, note].compactMap { $0 }.joined(separator: "\n")
  }
}

extension ExerciseTempo {
  fileprivate func secondsLabel(locale: Locale) -> String {
    guard label != "0" else { return label }
    return StudentStrings.replacing(
      .tempoSeconds, values: [label], locale: locale, explicitLanguage: true)
  }
}
