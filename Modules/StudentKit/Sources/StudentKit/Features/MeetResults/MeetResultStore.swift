import Foundation
import Networking
import Observation
import RepositoryContracts

enum MeetFlowEntry: Hashable, Identifiable {
  case list
  case target(MeetTarget)
  var id: Self { self }
}

@Observable @MainActor
final class MeetResultStore {
  let studentID: UUID
  private let onboarding: any OnboardingRepository
  let repository: (any MeetResultRepository)?
  let firstRun: String
  private let defaults: UserDefaults
  private var dismissalKey: String { "meetResult.dismissed.\(studentID.uuidString)" }
  private(set) var dismissed: Set<String> = []
  private(set) var list: MeetResultList?
  private(set) var savedDetails: [UUID: MeetResultDetail] = [:]
  private(set) var revision = 0
  private(set) var isSaving = false
  private var loadNumber = 0
  var entry: MeetFlowEntry?
  var returnToGrowthHome = false

  init(
    studentID: UUID, onboarding: any OnboardingRepository,
    repository: (any MeetResultRepository)? = nil, defaults: UserDefaults = .standard
  ) {
    self.studentID = studentID
    self.onboarding = onboarding
    self.repository = repository ?? (onboarding as? any MeetResultRepository)
    self.defaults = defaults
    self.firstRun = MeetResultFirstLaunch.record(in: defaults)
    self.dismissed = Set(defaults.stringArray(forKey: dismissalKey) ?? [])
  }

  func load() async {
    guard let repository else { return }
    loadNumber += 1
    let number = loadNumber
    do {
      let fresh = try await repository.meetResults()
      if number == loadNumber && !Task.isCancelled { list = fresh }
    } catch APIError.httpStatus(404, _) {
      if number == loadNumber { list = nil }
    } catch {
      // Keep the last successful list on transient transport failures.
    }
  }

  func makeTargetEditorModel() -> MyProfileViewModel {
    MyProfileViewModel(studentId: studentID, repo: onboarding)
  }

  func targetDidChange() {
    revision += 1
  }

  func gender() async throws -> String? {
    try await onboarding.fetchProfile(studentId: studentID)?.gender?.rawValue
  }

  func dismissReminder(for date: String) {
    dismissed.insert(date)
    defaults.set(Array(dismissed), forKey: dismissalKey)
  }

  func save(_ request: MeetResultRequest, id: UUID?) async throws -> MeetResultDetail {
    guard let repository, !isSaving else { throw APIError.invalidResponse }
    // A foreground refresh can revoke support while the editor is still open.
    if let event = request.event, event != .threeLift, list?.supportsEvents != true {
      throw APIError.invalidResponse
    }
    isSaving = true
    defer { isSaving = false }
    let result = try await repository.saveMeet(request, id: id)
    loadNumber += 1
    savedDetails[result.summary.id] = result
    list?.items.removeAll { $0.id == result.summary.id }
    list?.items.append(result.summary)
    list?.items.sort { $0.meetDate > $1.meetDate }
    if id == nil, request.fromTarget { list?.target = nil }
    revision += 1
    return result
  }
}
