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
      throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "draft"))
    }
    let decoder = JSONDecoder()
    var state = try decoder.decode(SelfLedger.self, from: Data(contentsOf: draft))
    func read<T: Decodable>(_ part: String, _ slot: Bool) throws -> T {
      let url = path(part, slot)
      do {
        return try decoder.decode(T.self, from: Data(contentsOf: url))
      } catch CocoaError.fileReadNoSuchFile {
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: part))
      }
    }
    state.catalog = try read("catalog", state.slots.catalog)
    state.workouts = try read("history", state.slots.history)
    state.coached = try read("coached", state.slots.coached)
    if let edit = state.reflectionEdit, state.workouts[edit.id] == nil {
      state.reflectionEdit = nil
      state.recoverMissingBody(edit.id, revision: edit.revision)
    }
    return state
  }

  func write(_ state: inout SelfLedger, replacing old: SelfLedger?) throws {
    if let old { return try publish(&state, replacing: old) }
    try install(&state, rebuilding: false)
  }

  private func install(_ state: inout SelfLedger, rebuilding: Bool) throws {
    let manager = FileManager.default
    let staging = directory.appendingPathExtension(UUID().uuidString)
    try manager.createDirectory(at: staging, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: staging) }
    try SelfStorage(directory: staging).publish(&state, replacing: nil)
    if !rebuilding && !manager.fileExists(atPath: directory.path) {
      return try manager.moveItem(at: staging, to: directory)
    }
    guard try rebuilding || manager.contentsOfDirectory(atPath: directory.path).isEmpty else {
      throw CocoaError(.fileWriteFileExists)
    }
    _ = try manager.replaceItemAt(directory, withItemAt: staging)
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
    state.needsRecovery = state.active != nil || state.hasPendingData
    try encoder.encode(state).write(to: draft, options: .atomic)
    for url in retired { try? manager.removeItem(at: url) }
  }
}

extension SelfStorage {
  private struct Manifest: Decodable {
    var state = SelfLedger()

    init(from decoder: Decoder) throws {
      let fields = try decoder.container(keyedBy: SelfLedger.CodingKeys.self)
      func read<T: Decodable>(_ key: SelfLedger.CodingKeys) -> T? {
        try? fields.decode(T.self, forKey: key)
      }
      if let mode: SelfModeDTO = read(.mode) {
        state.mode = mode
        state.modePending = read(.modePending) ?? false
      }
      state.everSelf = read(.everSelf)
      state.available = read(.available) ?? false
      state.needsChoice = read(.needsChoice) ?? false
      let days: [Row<SelfDayDTO>] = read(.days) ?? []
      let entries: [Row<SelfPRDTO>] = read(.entries) ?? []
      state.days = days.compactMap(\.value)
      state.entries = entries.compactMap(\.value)
      state.dirtyDays = (read(.dirtyDays) ?? Set<UUID>()).intersection(state.days.map(\.id))
      let dirtyEntries: Set<UUID> = read(.dirtyEntries) ?? []
      state.dirtyEntries = dirtyEntries.intersection(state.entries.map(\.id))
      state.reflectionEdit = read(.reflectionEdit)
      state.active = read(.active)
      state.resumedFrom = read(.resumedFrom)
      state.dirty = read(.dirty) ?? [:]
    }
  }

  // Codable stores UUID-keyed dictionaries as alternating keys and values.
  private struct Row<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) { value = try? Value(from: decoder) }
  }

  fileprivate func rebuild() throws -> SelfLedger {
    let manager = FileManager.default
    let backup = directory.appendingPathExtension("backup-" + UUID().uuidString)
    try manager.copyItem(at: directory, to: backup)
    let decoder = JSONDecoder()
    let data = manager.fileExists(atPath: draft.path) ? try Data(contentsOf: draft) : Data()
    var state = (try? decoder.decode(Manifest.self, from: data))?.state ?? SelfLedger()
    let files = try manager.contentsOfDirectory(atPath: directory.path)
    for slot in [false, true] {
      let url = path("history", slot)
      guard files.contains(url.lastPathComponent) else { continue }
      let bytes = try Data(contentsOf: url)
      let rows = try? decoder.decode([Row<SelfWorkout>].self, from: bytes)
      for workout in rows?.compactMap(\.value) ?? [] {
        state.keepNewest(workout)
      }
    }
    if let edit = state.reflectionEdit, edit.revision >= (state.workouts[edit.id]?.revision ?? 0) {
      state.foldReflection()
    } else {
      state.reflectionEdit = nil
    }
    if let original = state.resumedFrom { state.keepNewest(original) }
    if let active = state.active, active.revision >= (state.workouts[active.id]?.revision ?? 0) {
      state.workouts[active.id] = nil
      state.closeOrphan()
    } else {
      state.active = nil
    }
    if state.resumedFrom?.id != state.activeID { state.resumedFrom = nil }
    state.dirty = state.dirty.filter { state.workout($0.key)?.revision == $0.value }
    try install(&state, rebuilding: true)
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
  // A missing optional snapshot can also pass normal Codable decoding.
  @discardableResult fileprivate mutating func closeOrphan() -> Bool {
    if active == nil, let original = resumedFrom {
      keepNewest(original)
      if dirty[original.id] != nil { dirty[original.id] = original.revision }
      resumedFrom = nil
      return true
    }
    guard var current = active, current.resumeIDs?.isEmpty == false,
      resumedFrom?.id != current.id
    else { return false }
    if let tick = current.lastTick {
      current.finish(at: tick)
      keepNewest(current)
    } else {
      dirty[current.id] = nil
      cursor = 0
    }
    active = nil
    resumedFrom = nil
    return true
  }

  fileprivate mutating func keepNewest(_ workout: SelfWorkout) {
    if workout.revision >= (workouts[workout.id]?.revision ?? 0) { workouts[workout.id] = workout }
  }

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
      guard var state = try storage.load() else { return nil }
      let old = state
      let repaired = state.closeOrphan()
      if repaired { try storage.write(&state, replacing: old) }
      return Saved(ledger: state, index: state.moveIndex, repaired: repaired)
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
