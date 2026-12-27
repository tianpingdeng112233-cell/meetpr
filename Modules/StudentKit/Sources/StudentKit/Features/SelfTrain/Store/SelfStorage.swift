import CoreModels
import Foundation

/// The draft is the commit point. Stage changes in the inactive slots first.
/// An interrupted write leaves either the entire old or the entire new snapshot readable.
struct SelfStorage {
  let directory: URL
  private var draft: URL { directory.appending(path: "draft.json") }
  private func path(_ part: String, _ slot: Bool) -> URL {
    directory.appending(path: part + (slot ? "-1.json" : "-0.json"))
  }

  func load() throws -> SelfLedger? {
    let manager = FileManager.default
    guard manager.fileExists(atPath: draft.path) else {
      guard manager.fileExists(atPath: directory.path) else { return nil }
      let files = try manager.contentsOfDirectory(atPath: directory.path)
      guard !files.contains(where: { $0.hasSuffix(".json") }) else {
        throw CocoaError(.fileReadCorruptFile)
      }
      return nil
    }
    let decoder = JSONDecoder()
    var state = try decoder.decode(SelfLedger.self, from: Data(contentsOf: draft))
    func read<T: Decodable>(_ part: String, _ slot: Bool) throws -> T {
      try decoder.decode(T.self, from: Data(contentsOf: path(part, slot)))
    }
    state.catalog = try read("catalog", state.slots.catalog)
    state.workouts = try read("history", state.slots.history)
    if let edit = state.reflectionEdit, state.workouts[edit.id] == nil {
      throw CocoaError(.fileReadCorruptFile)
    }
    state.coached = try read("coached", state.slots.coached)
    return state
  }

  func write(_ state: inout SelfLedger, replacing old: SelfLedger?) throws {
    let manager = FileManager.default
    if old == nil {
      try manager.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    let encoder = JSONEncoder()
    var retired: [URL] = []
    func stage<T: Encodable & Equatable>(
      _ part: String, _ value: T, _ previous: T?, slot: inout Bool
    ) throws {
      guard previous != value else { return }
      retired.append(path(part, slot))
      slot.toggle()
      try encoder.encode(value).write(to: path(part, slot), options: .atomic)
    }
    try stage("catalog", state.catalog, old?.catalog, slot: &state.slots.catalog)
    if old == nil { state.foldReflection() }
    try stage("history", state.workouts, old?.workouts, slot: &state.slots.history)
    try stage("coached", state.coached, old?.coached, slot: &state.slots.coached)
    try encoder.encode(state).write(to: draft, options: .atomic)
    for url in retired { try? manager.removeItem(at: url) }
  }
}
