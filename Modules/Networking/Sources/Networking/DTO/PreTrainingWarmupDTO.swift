import CoreModels
import Foundation

struct WarmupTemplateDTO: Codable, Equatable, Sendable {
  struct Item: Codable, Equatable, Sendable {
    let kind: String?
    let text: String?
    let exerciseId: String?
    let name: String?
    let nameEn: String?
    let volume: String?
    let note: String?
  }

  let name: String?
  let items: [Item]?

  var sections: [PreTrainingWarmup.Section] {
    var result: [PreTrainingWarmup.Section] = []
    var title = name ?? ""
    var movements: [PreTrainingWarmup.Movement] = []
    for item in items ?? [] {
      switch item.kind {
      case "heading":
        guard let text = item.text, !text.isEmpty else { continue }
        if !movements.isEmpty {
          result.append(.init(title, exercises: movements))
          movements = []
        }
        title = text
      case "exercise":
        guard let name = item.name, !name.isEmpty else { continue }
        movements.append(
          .init(
            name, volume: item.volume, note: item.note,
            exerciseID: item.exerciseId.flatMap(UUID.init(uuidString:)), nameEn: item.nameEn))
      default: continue
      }
    }
    if !movements.isEmpty { result.append(.init(title, exercises: movements)) }
    return result
  }
}

struct WarmupReferenceDTO: Codable, Equatable, Sendable {
  let keys: [String]?
  let doneAt: Date?

  func resolve(_ contents: [String: WarmupTemplateDTO]?) -> PreTrainingWarmup? {
    let sections = (keys ?? []).flatMap { contents?[$0]?.sections ?? [] }
    guard !sections.isEmpty else { return nil }
    return PreTrainingWarmup(sections: sections, doneAt: doneAt)
  }
}
