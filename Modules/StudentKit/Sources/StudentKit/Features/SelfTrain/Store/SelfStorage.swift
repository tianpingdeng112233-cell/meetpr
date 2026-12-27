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
    guard FileManager.default.fileExists(atPath: draft.path) else { return nil }
    let decoder = JSONDecoder()
    var state = try decoder.decode(SelfLedger.self, from: Data(contentsOf: draft))
    func read<T: Decodable>(_ part: String, _ slot: Bool) throws -> T {
      try decoder.decode(T.self, from: Data(contentsOf: path(part, slot)))
    }
    state.catalog = try read("catalog", state.slots.catalog)
    state.workouts = try read("history", state.slots.history)
    if let edit = state.reflectionEdit {
      guard var workout = state.workouts[edit.id] else { throw CocoaError(.fileReadCorruptFile) }
      workout.revision = edit.revision
      workout.reflection = edit.reflection
      state.workouts[edit.id] = workout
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
    // A reflection and its queued revision fit in the atomic draft. Fold that edit
    // into the next history write, including when a different workout is reviewed.
    let draftOnly =
      state.reflectionEdit.map { edit in
        old?.workouts[edit.id] != nil
          && (old?.reflectionEdit == nil || old?.reflectionEdit?.id == edit.id)
          && old?.reflectionEdit?.revision != edit.revision
      } ?? false
    if !draftOnly && old?.workouts != state.workouts {
      try stage("history", state.workouts, old?.workouts, slot: &state.slots.history)
      state.reflectionEdit = nil
    }
    try stage("coached", state.coached, old?.coached, slot: &state.slots.coached)
    try encoder.encode(state).write(to: draft, options: .atomic)
    for url in retired { try? manager.removeItem(at: url) }
  }
}
