import Foundation

/// The label and sentence belong to one prescription. Never infer a sentence from phase names.
public struct ExerciseTempo: Codable, Hashable, Sendable {
  public struct Phase: Codable, Hashable, Sendable {
    public let seconds: Int
    public let phase: String?

    public init(seconds: Int, phase: String? = nil) {
      self.seconds = seconds
      self.phase = phase
    }
  }

  public let phases: [Phase]
  public let label: String
  public let text: String?

  public init?(phases: [Phase], label: String, text: String? = nil) {
    guard !phases.isEmpty, phases.allSatisfy({ $0.seconds >= 0 }),
      phases.map({ String($0.seconds) }).joined(separator: "-") == label
    else { return nil }
    self.phases = phases
    self.label = label
    self.text = text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true ? nil : text
  }

  public init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    guard
      let tempo = try ExerciseTempo(
        phases: values.decode([Phase].self, forKey: .phases),
        label: values.decode(String.self, forKey: .label),
        text: values.decodeIfPresent(String.self, forKey: .text))
    else {
      throw DecodingError.dataCorruptedError(
        forKey: .label, in: values, debugDescription: "Inconsistent tempo")
    }
    self = tempo
  }
}

// Both cached exercise types use synthesized Codable. A bad optional cue must not
// invalidate the whole offline plan (JSONFileCache removes undecodable files).
extension KeyedDecodingContainer {
  func decodeIfPresent(_ type: ExerciseTempo.Type, forKey key: Key) -> ExerciseTempo? {
    try? decode(type, forKey: key)
  }
}
