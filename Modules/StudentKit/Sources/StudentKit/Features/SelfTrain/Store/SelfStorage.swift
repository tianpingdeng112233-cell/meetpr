import CoreModels
import Foundation
import Networking

/// The draft is the commit point. Stage changes in the inactive slots first.
/// An interrupted write leaves either the entire old or the entire new snapshot readable.
struct SelfStorage: Sendable {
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
    return try readSnapshot(repairing: false)
  }

  private func readSnapshot(repairing: Bool) throws -> SelfLedger {
    let data = try Data(contentsOf: draft)
    let decoder = JSONDecoder()
    var state: SelfLedger
    do {
      state = try decoder.decode(SelfLedger.self, from: data)
    } catch is DecodingError where repairing {
      try isolate(draft)
      state = try recoverManifest(data)
    }
    func read<Value: Codable>(_ part: String, _ slot: Bool, empty: Value) throws -> Value {
      let url = path(part, slot)
      let bytes = try Data(contentsOf: url)
      do {
        return try decoder.decode(Value.self, from: bytes)
      } catch is DecodingError where repairing {
        try isolate(url)
        try JSONEncoder().encode(empty).write(to: url, options: .atomic)
        return empty
      }
    }
    state.catalog = try read("catalog", state.slots.catalog, empty: [:])
    state.workouts = try read("history", state.slots.history, empty: [:])
    state.coached = try read("coached", state.slots.coached, empty: [])
    if let edit = state.reflectionEdit, state.workouts[edit.id] == nil {
      state.reflectionEdit = nil
      // This revision was an edit, not a DELETE. Leave unrelated tombstones alone.
      if state.dirty[edit.id] == edit.revision { state.dirty[edit.id] = nil }
    }
    return state
  }

  func write(_ state: inout SelfLedger, replacing old: SelfLedger?) throws {
    let manager = FileManager.default
    if old == nil {
      // Publish the first generation as one directory. Never infer a valid
      // snapshot from shards left behind by a missing or damaged manifest.
      let staging = directory.appendingPathExtension("staging")
      if manager.fileExists(atPath: staging.path) { try manager.removeItem(at: staging) }
      try manager.createDirectory(at: staging, withIntermediateDirectories: true)
      defer { try? manager.removeItem(at: staging) }
      try SelfStorage(directory: staging).publish(&state, replacing: nil)
      // A caller may have created the empty account directory already.
      if manager.fileExists(atPath: directory.path),
        try manager.contentsOfDirectory(atPath: directory.path).isEmpty
      {
        try manager.removeItem(at: directory)
      }
      try manager.moveItem(at: staging, to: directory)
    } else {
      try publish(&state, replacing: old)
    }
  }

  private func publish(_ state: inout SelfLedger, replacing old: SelfLedger?) throws {
    let manager = FileManager.default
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
    state.needsRecovery =
      state.active != nil || !state.dirty.isEmpty
      || !state.dirtyDays.isEmpty || !state.dirtyEntries.isEmpty
    try encoder.encode(state).write(to: draft, options: .atomic)
    for url in retired { try? manager.removeItem(at: url) }
  }
}

extension SelfStorage {
  // Work on a sibling copy. The reset cursor, repaired files and original bytes
  // become visible together. Any read or write error leaves the account alone.
  fileprivate func rebuild() throws -> SelfLedger {
    let manager = FileManager.default
    let staging = directory.appendingPathExtension(UUID().uuidString)
    defer { try? manager.removeItem(at: staging) }
    try manager.copyItem(at: directory, to: staging)
    let copy = SelfStorage(directory: staging)
    var state = try copy.readSnapshot(repairing: true)
    // A lost body must never turn into a DELETE in the outbox.
    state.dirty = state.dirty.filter {
      state.workout($0.key) != nil || state.deletions[$0.key] == $0.value
    }
    let previous = state
    if state.active == nil, let original = state.resumedFrom {
      state.workouts[original.id] = original
      state.resumedFrom = nil
    }
    state.cursor = 0
    try copy.publish(&state, replacing: previous)
    _ = try manager.replaceItemAt(directory, withItemAt: staging)
    return state
  }

  private func isolate(_ url: URL) throws {
    let backup = url.appendingPathExtension("corrupt-" + UUID().uuidString)
    try FileManager.default.moveItem(at: url, to: backup)
  }

  private func recoverManifest(_ data: Data) throws -> SelfLedger {
    // Decode each top-level field against a valid empty ledger. A broken active
    // workout need not discard the user's mode, PRs or other pending work.
    typealias Object = [String: Any]
    let json = try? JSONSerialization.jsonObject(with: data) as? Object
    let defaults = try JSONEncoder().encode(SelfLedger())
    var fields = try JSONSerialization.jsonObject(with: defaults) as? Object ?? [:]
    var state = SelfLedger()
    var valid: Set<String> = []
    for (key, value) in json ?? [:] {
      var candidate = fields
      candidate[key] = value
      let bytes = try JSONSerialization.data(withJSONObject: candidate)
      if let decoded = try? JSONDecoder().decode(SelfLedger.self, from: bytes) {
        valid.insert(key)
        fields = candidate
        state = decoded
      }
    }
    if !valid.contains("days") { state.dirtyDays = [] }
    if !valid.contains("entries") { state.dirtyEntries = [] }
    if !valid.contains("mode") { state.modePending = false }
    if valid.contains("slots") { return state }

    // Without a manifest only an unambiguous surviving generation is usable.
    let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    func slot(_ part: String, empty: some Encodable) throws -> Bool {
      let first = path(part, false)
      let second = path(part, true)
      if !files.contains(first.lastPathComponent) { return true }
      if !files.contains(second.lastPathComponent) { return false }
      // A crash may have left an unpublished generation. Preserve both without
      // guessing which one was committed, and rebuild this shard from the server.
      for url in [first, second] {
        _ = try Data(contentsOf: url, options: .mappedIfSafe)
        try isolate(url)
      }
      try JSONEncoder().encode(empty).write(to: first, options: .atomic)
      return false
    }
    state.slots = try .init(
      catalog: slot("catalog", empty: state.catalog),
      history: slot("history", empty: state.workouts),
      coached: slot("coached", empty: state.coached))
    return state
  }
}

extension SelfStorage {
  /// The same atomic manifest supplies routing metadata. Never read a shard for routing.
  func mode() throws -> SelfLedger? {
    struct Mode: Decodable {
      let everSelf: Bool?
      let mode: SelfModeDTO
      let available: Bool
      let needsChoice: Bool
      let modePending: Bool
      let needsRecovery: Bool?
    }
    guard FileManager.default.fileExists(atPath: draft.path) else {
      return try load()  // validates an absent manifest without opening any shards
    }
    let data = try Data(contentsOf: draft)
    let route = try JSONDecoder().decode(Mode.self, from: data)
    var result = SelfLedger()
    if let flag = route.needsRecovery {
      result.needsRecovery = flag
    } else {
      // Legacy manifests have no flag. Inspect only the draft and outbox keys.
      struct Active: Decodable {}
      struct Legacy: Decodable {
        let active: Active?
        let dirty: [UUID: Int]
        let dirtyDays: Set<UUID>
        let dirtyEntries: Set<UUID>
      }
      let old = try JSONDecoder().decode(Legacy.self, from: data)
      result.needsRecovery =
        old.active != nil || !old.dirty.isEmpty
        || !old.dirtyDays.isEmpty || !old.dirtyEntries.isEmpty
    }
    result.mode = route.mode
    result.everSelf = route.everSelf
    result.available = route.available
    result.needsChoice = route.needsChoice
    result.modePending = route.modePending
    return result
  }

  func pendingWorkouts() throws -> Int {
    struct Pending: Decodable { let dirty: [UUID: Int] }
    guard FileManager.default.fileExists(atPath: draft.path) else { return 0 }
    return try JSONDecoder().decode(Pending.self, from: Data(contentsOf: draft)).dirty.count
  }

  func writeMode(_ route: SelfLedger) throws {
    let data = try Data(contentsOf: draft)
    var state = try JSONDecoder().decode(SelfLedger.self, from: data)
    state.mode = route.mode
    state.everSelf = route.everSelf
    state.available = route.available
    state.needsChoice = route.needsChoice
    state.modePending = route.modePending
    try JSONEncoder().encode(state).write(to: draft, options: .atomic)
  }
}

extension SelfLedger {
  var moveIndex: [UUID: (SelfWorkout, SelfMove)] {
    var result: [UUID: (SelfWorkout, SelfMove)] = [:]
    for workout in history {
      for move in workout.exercises where result[move.id] == nil && !move.checked.isEmpty {
        result[move.id] = (workout, move)
      }
    }
    return result
  }
}

actor SelfDisk {
  typealias Index = [UUID: (SelfWorkout, SelfMove)]
  let storage: SelfStorage

  init(storage: SelfStorage) { self.storage = storage }

  func read() throws -> Saved? {
    do {
      guard let state = try storage.load() else { return nil }
      return Saved(ledger: state, index: state.moveIndex)
    } catch is DecodingError {
      let state = try storage.rebuild()
      return Saved(ledger: state, index: state.moveIndex, repaired: true)
    }
  }

  func export(_ snapshot: SelfLedger?) throws -> [String] {
    try (snapshot ?? storage.load())?.csvRows() ?? []
  }

  struct Saved: Sendable {
    let ledger: SelfLedger
    var index: Index?
    var catalogChanged = false
    var repaired = false
  }

  func save(_ next: SelfLedger, previous: SelfLedger, persisted: Bool, modeOnly: Bool) throws
    -> Saved
  {
    if modeOnly && persisted {
      if previous.mode != next.mode || previous.modePending != next.modePending
        || previous.available != next.available || previous.needsChoice != next.needsChoice
      {
        try storage.writeMode(next)
      }
      return Saved(ledger: next)
    }
    var state = next
    try storage.write(&state, replacing: persisted ? previous : nil)
    let changed =
      persisted
      ? state.slots.history != previous.slots.history
        || state.slots.coached != previous.slots.coached
      : state.workouts != previous.workouts || state.coached != previous.coached
    return Saved(
      ledger: state, index: changed ? state.moveIndex : nil,
      catalogChanged: persisted
        ? state.slots.catalog != previous.slots.catalog : state.catalog != previous.catalog)
  }
}
