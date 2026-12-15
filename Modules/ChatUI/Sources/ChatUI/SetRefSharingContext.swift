import CoreModels
import Foundation

public struct SetRefShareVideo: Sendable {
  public enum State: Equatable, Sendable {
    case uploading
    case ready
    case failed
  }

  public let state: State
  let boundSource: (@Sendable () async -> SetRefSourceSnapshot?)?
  private let resolve: @Sendable () async -> SetRefVideoSelection?

  public init(
    state: State,
    boundSource: (@Sendable () async -> SetRefSourceSnapshot?)? = nil,
    resolve: @escaping @Sendable () async -> SetRefVideoSelection?
  ) {
    self.boundSource = boundSource
    self.state = state
    self.resolve = resolve
  }

  public func selection() async -> SetRefVideoSelection? {
    await resolve()
  }
}

public struct SetRefShareCandidate: Identifiable, Sendable {
  public let id: UUID
  public let source: SetRefSourceSnapshot
  public let video: SetRefShareVideo?
  public let exerciseID: UUID?
  public let isCatalogExercise: Bool
  public let exerciseOrder: Int
  public let weekCode: String?

  public init(
    id: UUID,
    source: SetRefSourceSnapshot,
    video: SetRefShareVideo? = nil,
    exerciseID: UUID? = nil,
    isCatalogExercise: Bool = false,
    exerciseOrder: Int = 0,
    weekCode: String? = nil
  ) {
    self.id = id
    self.source = source
    self.video = video
    self.exerciseID = exerciseID
    self.isCatalogExercise = isCatalogExercise
    self.exerciseOrder = exerciseOrder
    self.weekCode = weekCode
  }
}

public struct SetRefSelection: Sendable {
  public let candidates: [SetRefShareCandidate]
  public let planDayID: UUID?
  public let loggedIDs: Set<UUID>
  public var visible: Int {
    loggedIDs.intersection(
      candidates.compactMap {
        (try? SetRefV1.normalizingSource($0.source)) == nil ? nil : $0.source.setLogId
      }
    ).count
  }

  public init(candidates: [SetRefShareCandidate], loggedIDs: Set<UUID>, planDayID: UUID? = nil) {
    self.planDayID = planDayID
    self.candidates = candidates
    self.loggedIDs = loggedIDs
  }
}

public struct SetRefSharingContext: Sendable {
  private let load: @Sendable () async throws -> SetRefSelection

  public init(load: @escaping @Sendable () async throws -> [SetRefShareCandidate]) {
    self.load = { SetRefSelection(candidates: try await load(), loggedIDs: []) }
  }

  public init(selection: @escaping @Sendable () async throws -> SetRefSelection) {
    self.load = selection
  }

  public func loadSelection() async throws -> SetRefSelection { try await load() }
  public func candidates() async throws -> [SetRefShareCandidate] { try await load().candidates }
}
