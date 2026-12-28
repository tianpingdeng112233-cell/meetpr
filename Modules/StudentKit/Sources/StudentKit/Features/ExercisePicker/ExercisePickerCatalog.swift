import CoreModels
import Foundation

enum ExerciseCategory: Hashable, Sendable {
  case all, frequent
  case lift(LiftFamily)
  case muscle(MuscleGroup)

  static func primary(_ exercise: Exercise) -> Self? {
    if exercise.isAccessory { return exercise.muscleGroups.first.map(Self.muscle) }
    return exercise.mainLiftFamily.map(Self.lift)
  }
}

struct ExercisePickerRestriction: Equatable, Sendable {
  let subtitle: String
  let message: String
}

struct ExercisePickerState: Sendable {
  var category: ExerciseCategory?
  var equipment: Equipment?
  var pattern: MovementPattern?

  var selected: [UUID] = []

  mutating func toggle(_ id: UUID, in catalog: ExercisePickerCatalog) -> String? {
    if let restriction = catalog.blocked[id] { return restriction.message }
    if selected.contains(id) { selected.removeAll { $0 == id } } else { selected.append(id) }
    return nil
  }

  var query = ""
  var search: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

  var filtered: Bool { equipment != nil || pattern != nil }

  mutating func clearFilters() {
    equipment = nil
    pattern = nil
  }

  mutating func showAllIfNeeded(_ results: ExercisePickerResults) {
    if results.offersAll { category = .all }
  }

  func includes(_ exercise: Exercise) -> Bool {
    if let equipment, !exercise.equipment.contains(equipment) { return false }
    if let pattern, !exercise.movementPattern.contains(pattern) { return false }
    return true
  }
}

struct ExercisePickerResults: Sendable {
  let category: ExerciseCategory
  let rows: [Exercise]
  let selected: [Exercise]
  let selectedCounts: [ExerciseCategory: Int]

  func selectedCount(_ category: ExerciseCategory) -> Int { selectedCounts[category, default: 0] }
  let counts: [ExerciseCategory: Int]

  var offersAll: Bool { rows.isEmpty && count(.all) > 0 }

  func count(_ category: ExerciseCategory) -> Int { counts[category, default: 0] }
}

struct ExercisePickerCatalog: Sendable {
  let exercises: [Exercise]

  let frequency: [UUID: Int]
  let frequent: [Exercise]

  let blocked: [UUID: ExercisePickerRestriction]
  private let byID: [UUID: Exercise]

  init(
    _ exercises: [Exercise], frequency: [UUID: Int] = [:],
    blocked: [UUID: ExercisePickerRestriction] = [:]
  ) {
    self.blocked = blocked
    self.frequency = frequency
    var seen = Set<UUID>()
    self.exercises = exercises.filter {
      $0.createdByCoachID == nil && seen.insert($0.id).inserted
    }.sorted { lhs, rhs in
      let left = Self.rank(lhs)
      let right = Self.rank(rhs)
      if left != right { return left < right }
      return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }
    byID = Dictionary(uniqueKeysWithValues: self.exercises.map { ($0.id, $0) })
    frequent = self.exercises.filter { frequency[$0.id, default: 0] > 0 }
      .sorted { lhs, rhs in
        if Self.rank(lhs) < 4 || Self.rank(rhs) < 4 { return Self.rank(lhs) < Self.rank(rhs) }
        return frequency[lhs.id, default: 0] > frequency[rhs.id, default: 0]
      }
  }

  private static func rank(_ exercise: Exercise) -> Int {
    guard
      exercise.isCompetitionLift || exercise.competitionStance == .conventional
        || exercise.competitionStance == .sumo
    else { return 4 }
    switch exercise.mainLiftFamily {
    case .squat: return 0
    case .bench: return 1
    case .deadlift: return exercise.competitionStance == .sumo ? 3 : 2
    case nil: return 4
    }
  }

  nonisolated func search(_ query: String) async -> Set<UUID> {
    var ids = Set<UUID>()
    for exercise in exercises {
      if Task.isCancelled { break }
      if Self.matches(exercise, query) { ids.insert(exercise.id) }
    }
    return ids
  }

  private static func matches(_ exercise: Exercise, _ query: String) -> Bool {
    ExerciseSearchText.matches(exercise.name, query: query)
      || exercise.nameEn?.localizedStandardContains(query) == true
  }

  func results(for state: ExercisePickerState, searchIDs: Set<UUID>? = nil) -> ExercisePickerResults
  {
    let query = state.search
    let category = query.isEmpty ? (state.category ?? (frequent.isEmpty ? .all : .frequent)) : .all
    let matches = frequent.filter(state.includes)
    var counts: [ExerciseCategory: Int] = [.frequent: query.isEmpty ? matches.count : 0]
    var rows = [Exercise]()
    for exercise in exercises where state.includes(exercise) {
      guard query.isEmpty || (searchIDs?.contains(exercise.id) ?? Self.matches(exercise, query))
      else { continue }
      if !query.isEmpty && frequency[exercise.id, default: 0] > 0 {
        counts[.frequent, default: 0] += 1
      }
      counts[.all, default: 0] += 1
      let primary = ExerciseCategory.primary(exercise)
      if let primary { counts[primary, default: 0] += 1 }
      if category == .all || primary == category { rows.append(exercise) }
    }
    var seen = Set<UUID>()
    let selected = state.selected.compactMap { id in
      blocked[id] == nil && seen.insert(id).inserted ? byID[id] : nil
    }
    var selectedCounts: [ExerciseCategory: Int] = [.all: selected.count]
    for exercise in selected {
      if let primary = ExerciseCategory.primary(exercise) {
        selectedCounts[primary, default: 0] += 1
      }
      if frequency[exercise.id, default: 0] > 0 { selectedCounts[.frequent, default: 0] += 1 }
    }
    return ExercisePickerResults(
      category: category, rows: category == .frequent ? matches : rows,
      selected: selected, selectedCounts: selectedCounts, counts: counts)
  }
}
