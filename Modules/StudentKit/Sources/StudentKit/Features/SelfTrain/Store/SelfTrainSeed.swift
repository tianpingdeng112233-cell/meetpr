import CoreModels
import Foundation
import Networking

/// In-memory bootstrap supplied by the host. StudentKit never selects a persona.
public struct SelfTrainSeed: Sendable {
  var ledger = SelfLedger()
  private let namespace: String
  private let client: @Sendable (SelfProfileDTO) -> APIClient

  public init(
    namespace: String, mode: SelfModeDTO, needsChoice: Bool,
    client: @escaping @Sendable (SelfProfileDTO) -> APIClient
  ) {
    self.namespace = namespace
    self.client = client
    ledger.available = !needsChoice
    ledger.needsChoice = needsChoice
    ledger.mode = mode
  }

  public static func date(_ day: String?, offset: Int) -> Date {
    SelfClock.date(SelfClock.offset(day ?? SelfClock.day(.now), by: offset))
  }

  public mutating func add(_ exercise: Exercise) {
    ledger.catalog[exercise.id] = exercise
  }

  public mutating func addDay(_ ids: [UUID]) {
    let name = SelfStats.name(ids.compactMap { ledger.catalog[$0] })
    ledger.days.append(
      SelfDayDTO(id: UUID(), name: name, position: ledger.days.count, exerciseIds: ids))
  }

  public mutating func addWorkout(
    start: Date, end: Date, coached: Bool, exercises: [SelfExerciseDTO]
  ) {
    var workout = SelfWorkout(start: start, exercises: exercises.map(SelfMove.init))
    workout.finish(at: end)
    workout.coached = coached
    if coached {
      ledger.coached.append(workout)
    } else {
      ledger.workouts[workout.id] = workout
    }
  }

  @MainActor func store(
    student: UUID, root: URL, controller: any RestTimerActivityControlling
  ) -> SelfTrainStore {
    let file = root.appending(path: student.uuidString + "-" + namespace)
    let storage = SelfStorage(directory: file)
    let snapshot = Result { try storage.load() }
    let initial = (try? snapshot.get()) ?? ledger
    return SelfTrainStore(
      student: student, storage: storage, api: client(initial.profile), controller: controller,
      snapshot: snapshot, seed: ledger, token: { "demo" })
  }
}

extension SelfLedger {
  var profile: SelfProfileDTO {
    SelfProfileDTO(
      trainingMode: mode, needsChoice: needsChoice, days: days, prEntries: entries,
      exercises: Array(catalog.values))
  }
}
