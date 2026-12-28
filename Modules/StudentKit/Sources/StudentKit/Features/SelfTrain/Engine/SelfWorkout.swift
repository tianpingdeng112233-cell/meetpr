import Foundation

struct SelfSet: Codable, Identifiable, Sendable, Equatable {
  var id = UUID()
  var weight: Double?
  var reps: Int?
  var rpe: Double?
  var warmup = false
  var completed: Date?
  var suggested = false
  var suggestedReps = false
  var videoAssetID: String?
  var filmed: Bool { videoAssetID != nil }
  var failed: Bool { completed != nil && reps == 0 }
  var blank: Bool { weight == nil && reps == nil && rpe == nil }

  var repeatSet: SelfSet {
    SelfSet(
      weight: weight, reps: failed ? nil : reps, warmup: warmup, suggested: true,
      suggestedReps: true)
  }
}

struct SelfMove: Codable, Identifiable, Sendable, Equatable {
  let id: UUID
  var sets = [SelfSet()]
  var note = ""
  var collapsed = false
  var checked: [SelfSet] { sets.filter { $0.completed != nil } }
  var working: [SelfSet] { checked.filter { !$0.warmup } }
  var top: SelfSet? {
    working.filter { !$0.failed }.max {
      ($0.weight ?? 0, $0.reps ?? 0) < ($1.weight ?? 0, $1.reps ?? 0)
    }
  }
}

struct SelfReflection: Codable, Sendable, Equatable {
  var goal = ""
  var achieved = ""
  var improve = ""
}

struct SelfRest: Codable, Equatable, Sendable {
  let setID: UUID
  var end: Date
  var seconds: Int
}

struct SelfWorkout: Codable, Identifiable, Sendable, Equatable {
  var id = UUID()
  var revision = 0
  var day: String
  var name = ""
  var start: Date
  var exercises: [SelfMove]
  // Each continuation inherits prior captures. Discard restores the earlier list.
  private(set) var resumeIDs: [UUID]?
  private var resumeExercises: [SelfMove]?
  var backfilled = false
  var coached = false
  var pausedAt: Date?
  var pauses: [DateInterval] = []
  var previousPause: TimeInterval = 0
  var rest: SelfRest?
  var finished: Date?
  var ended: Date?
  var reflection = SelfReflection()

  init(start: Date, exercises: [SelfMove], past: String? = nil) {
    self.start = start
    self.exercises = exercises
    day = past ?? SelfClock.day(start)
    backfilled = past != nil
  }

  var sets: [SelfSet] { exercises.flatMap(\.sets) }
  var checked: [SelfSet] { exercises.flatMap(\.checked) }
  var workingCount: Int { sets.filter { !$0.warmup }.count }
  var doneCount: Int { checked.filter { !$0.warmup }.count }
  var lastTick: Date? { checked.compactMap(\.completed).max() }

  func paused(until date: Date) -> TimeInterval {
    previousPause
      + pauses.reduce(0) {
        $0 + max(0, min(date, $1.end).timeIntervalSince($1.start))
      }
  }

  func elapsed(at date: Date) -> Int {
    let until = ended ?? pausedAt ?? date
    return max(0, Int(until.timeIntervalSince(start) - paused(until: until)))
  }

  var minutes: Int? {
    guard let ended, !backfilled, !coached else { return nil }
    return max(1, Int((Double(elapsed(at: ended)) / 60).rounded()))
  }

  mutating func pause(at date: Date) {
    guard !backfilled, pausedAt == nil else { return }
    pausedAt = date
  }

  mutating func resume(at date: Date) {
    guard let pausedAt else { return }
    let interval = DateInterval(start: pausedAt, end: max(date, pausedAt))
    pauses.append(interval)
    if let end = rest?.end { rest?.end = end + interval.duration }
    self.pausedAt = nil
  }

  mutating func edit(_ id: UUID, _ change: (inout SelfSet) -> Void) {
    exercises.editSet(id, change)
  }

  @discardableResult
  mutating func attachVideo(_ identifier: String, to target: SelfVideoTarget) -> Bool {
    guard id == target.workout else { return false }
    if let resume = target.resumeID, resumeIDs?.contains(resume) != true { return false }
    var found = false
    func attach(_ row: inout SelfSet) {
      row.videoAssetID = identifier
      found = true
    }
    edit(target.set, attach)
    if day == SelfClock.day(.now) { resumeExercises?.editSet(target.set, attach) }
    return found
  }

  mutating func check(_ id: UUID, at date: Date, rest seconds: Int, keepChecked: Bool = false) {
    guard let row = sets.first(where: { $0.id == id }), row.reps != nil else { return }
    if row.completed != nil {
      guard !keepChecked else { return }
      edit(id) { $0.completed = nil }
      if rest?.setID == id { rest = nil }
    } else {
      resume(at: date)
      edit(id) { $0.completed = date }
      if !backfilled && seconds > 0 {
        rest = SelfRest(setID: id, end: date + Double(seconds), seconds: seconds)
      }
    }
  }
}
extension SelfWorkout {
  mutating func retainLocalData(from local: SelfWorkout?) {
    guard let local, local.id == id else { return }
    resumeIDs = local.resumeIDs
    for index in exercises.indices {
      let moveID = exercises[index].id
      guard let previous = local.exercises.first(where: { $0.id == moveID })
      else { continue }
      // Match the actual SelfSetDTO timestamp. "Complete all" can give several rows
      // the same tick, so consume every slot (even unfilmed ones) in order.
      let ticks = Set(exercises[index].sets.compactMap(\.completed))
      let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
      var rows: [Double: [SelfSet]] = [:]
      for row in previous.checked.reversed() {
        guard let date = row.completed else { continue }
        // A row filmed after download may already have the exact server timestamp.
        let sent = ticks.contains(date) ? date : try? format.parse(format.format(date))
        guard let sent else { continue }
        rows[(sent.timeIntervalSince1970 * 1000).rounded(), default: []].append(row)
      }
      for slot in exercises[index].sets.indices {
        guard let tick = exercises[index].sets[slot].completed,
          let row = rows[(tick.timeIntervalSince1970 * 1000).rounded()]?.popLast()
        else { continue }
        // Keep the original precision so another round trip cannot truncate the tick again.
        exercises[index].sets[slot].id = row.id
        exercises[index].sets[slot].completed = row.completed
        exercises[index].sets[slot].videoAssetID = row.videoAssetID
      }
    }
    retainDraft(from: local)
  }

  func shouldClose(at now: Date) -> Bool {
    finished == nil && SelfClock.day(now) > SelfClock.day(start)
      && now.timeIntervalSince(lastTick ?? start) >= 4 * 3600
  }

  mutating func finish(at now: Date, automatic: Bool = false) {
    guard let tick = lastTick else { return }
    resume(at: now)
    finished = now
    ended = automatic || now.timeIntervalSince(tick) > 1800 ? tick : now
    rest = nil
    if exercises.contains(where: { $0.sets.isEmpty || $0.sets.contains { $0.completed == nil } }) {
      if !automatic && day == SelfClock.day(now) { resumeExercises = exercises }
      for index in exercises.indices { exercises[index].sets = exercises[index].checked }
      exercises.removeAll { $0.sets.isEmpty }
    }
  }

  // The wire format has no row IDs. Replace checked slots in order and
  // preserve the local gaps without exposing them in history or uploads.
  private mutating func retainDraft(from local: SelfWorkout) {
    guard day == SelfClock.day(.now), local.day == day,
      let draft = local.resumeExercises
    else { return }
    var remaining = exercises
    var merged: [SelfMove] = []
    for var move in draft {
      let emptyDraft = move.sets.isEmpty
      let previouslyChecked = !move.checked.isEmpty
      let index = remaining.firstIndex { $0.id == move.id }
      let remote = index.map { remaining.remove(at: $0) }
      var rows = (remote?.checked ?? []).makeIterator()
      move.sets = move.sets.compactMap { $0.completed == nil ? $0 : rows.next() }
      move.sets.append(contentsOf: rows)
      if let remote, previouslyChecked || !remote.note.isEmpty {
        move.note = remote.note
      }
      if !move.sets.isEmpty || emptyDraft {
        merged.append(move)
      }
    }
    resumeExercises = merged + remaining
  }

  mutating func reopen(at now: Date) {
    resumeIDs = (resumeIDs ?? []) + [UUID()]
    if let resumeExercises, !coached {
      exercises = resumeExercises
      self.resumeExercises = nil
    }
    guard let ended, !coached else { return }
    pauses = pauses.compactMap { interval in
      guard interval.start < ended else { return nil }
      return DateInterval(start: interval.start, end: min(interval.end, ended))
    }
    pauses.append(DateInterval(start: ended, end: max(now, ended)))
    self.ended = nil
    finished = nil
  }

  enum Completion: Equatable {
    case needsReps(UUID)
    case confirm(Int)
    case ready(Int)
    case empty
  }

  mutating func complete(at now: Date, all: Bool) -> Completion {
    guard let first = sets.first else { return .empty }
    let remaining = workingCount - doneCount
    if !all && remaining > 0 { return .confirm(remaining) }
    let open = remaining > 0 ? sets.filter { $0.completed == nil } : []
    if let missing = open.first(where: { !$0.blank && $0.reps == nil }) {
      return .needsReps(missing.id)
    }
    let fill = open.filter { !$0.blank }
    guard !fill.isEmpty || !checked.isEmpty else { return .needsReps(first.id) }
    for row in fill { edit(row.id) { $0.completed = now } }
    finish(at: now)
    return .ready(fill.filter { !$0.warmup }.count)
  }

  mutating func fill(from id: UUID, up upward: Bool, weight: Bool) {
    for index in exercises.indices {
      let rows = exercises[index].sets
      guard let source = rows.firstIndex(where: { $0.id == id }) else { continue }
      let row = rows[source]
      for target in rows.indices where upward ? target < source : target > source {
        guard rows[target].completed == nil, rows[target].warmup == row.warmup else { continue }
        if weight {
          exercises[index].sets[target].weight = row.weight
          exercises[index].sets[target].suggested = false
        } else {
          exercises[index].sets[target].reps = row.reps
          exercises[index].sets[target].suggestedReps = false
        }
      }
    }
  }
}

extension Array where Element == SelfMove {
  fileprivate mutating func editSet(_ id: UUID, _ change: (inout SelfSet) -> Void) {
    for index in indices {
      if let row = self[index].sets.firstIndex(where: { $0.id == id }) {
        change(&self[index].sets[row])
        return
      }
    }
  }
}
