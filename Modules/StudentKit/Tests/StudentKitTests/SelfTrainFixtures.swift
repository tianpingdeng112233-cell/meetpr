import Foundation
import Networking

@testable import StudentKit

extension SelfDemo {
  func seed(today: String = SelfClock.day(.now)) -> SelfLedger {
    makeSeed(today: today).ledger
  }

  static func client(_ seed: SelfLedger) -> APIClient {
    makeClient(seed.profile)
  }
}

extension SelfTrainStore {
  // Pre-seeded demo and test fixtures only. Live accounts always start from mode metadata.
  convenience init(
    student: UUID, file: URL, api: APIClient,
    controller: (any RestTimerActivityControlling)? = nil,
    seed: SelfLedger = SelfLedger(), client: ((SelfLedger) -> APIClient)? = nil,
    token: @escaping @Sendable () async throws -> String
  ) {
    let storage = SelfStorage(directory: file)
    let snapshot = Result { try storage.load() }
    let initial = (try? snapshot.get()) ?? seed
    self.init(
      student: student, storage: storage, api: client?(initial) ?? api, controller: controller,
      snapshot: snapshot, seed: seed, token: token)
  }

  convenience init(
    student: UUID, file: URL, api: APIClient,
    controller: (any RestTimerActivityControlling)? = nil, persona: SelfDemo,
    token: @escaping @Sendable () async throws -> String
  ) {
    self.init(
      student: student, file: file, api: api, controller: controller,
      seed: persona.seed(), client: SelfDemo.client, token: token)
  }
}
