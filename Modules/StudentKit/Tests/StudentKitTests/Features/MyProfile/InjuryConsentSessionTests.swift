import CoreModels
import Foundation
import Networking
import Testing

@testable import StudentKit

private actor InjurySession: SessionStateReader {
  private var student = OnboardingFixtures.studentId
  private(set) var writes: [String] = []

  func accessToken() -> String { student.uuidString }

  func currentUser() -> User {
    User(
      id: student, phone: "", unitSystem: .metric, role: .coachedStudent, createdAt: .now,
      updatedAt: .now)
  }

  func respond(to request: URLRequest) -> APIResponse {
    if request.httpMethod != "GET" {
      let path = request.url?.lastPathComponent ?? ""
      let authorization = request.value(forHTTPHeaderField: "Authorization") ?? ""
      writes.append("\(path) \(authorization)")
      if path == "injury-consent" {
        // Switch while A's grant request is in flight, before either VM resumes.
        student = UUID()
        return APIResponse(data: Data(), statusCode: 204)
      }
    }
    let profile = """
      {"user_id":"\(student.uuidString)","created_at":"2026-11-08T00:00:00Z",
       "updated_at":"2026-11-08T00:00:00Z","injury_consent":{"status":"none"}}
      """
    return APIResponse(data: Data(profile.utf8), statusCode: 200)
  }
}

@MainActor
@Test(arguments: [true, false])
func injuryConsentAccountSwitchStopsProfileAndWizardWrites(wizard: Bool) async {
  let session = InjurySession()
  let api = APIClient(transport: { await session.respond(to: $0) })
  let repo = BackendOnboardingRepository(api: api, session: session)
  let student = OnboardingFixtures.studentId
  var draft = OnboardingFixtures.completeDraft()
  draft.injuryConsentChecked = true
  draft.injuryNotes = "Left"
  if wizard {
    let model = OnboardingWizardViewModel(
      studentId: student, repo: repo, draftStore: makeTemporaryDraftStore(),
      bind: ScriptedBindRepository(), stash: StashSpy(), onCompleted: { _ in })
    await model.load()
    model.draft = draft
    await model.complete()
    #expect(model.phase != .completing)
    // A owns the grant. B must never receive the withdrawal request.
    await model.setInjuryConsentChecked(false)
    #expect(model.draft.injuryConsentChecked)
    #expect(model.draft.injuryNotes == "Left")
    #expect(model.saveBanner != nil)
  } else {
    let model = MyProfileViewModel(studentId: student, repo: repo)
    await model.loadIfNeeded()
    #expect(await !model.saveInjuries(draft))
    #expect(model.state.profile?.userId == student)
    #expect(!model.isSaving)
  }
  let writes = await session.writes
  #expect(writes == ["injury-consent Bearer \(student.uuidString)"])
}

@MainActor
@Test func injuryConsentCancellationDuringGrantStopsDraftWrite() async {
  let repo = ScriptedOnboardingRepository()
  repo.fetchResult = OnboardingFixtures.serverProfile()
  repo.onGrant = { withUnsafeCurrentTask { $0?.cancel() } }
  let model = MyProfileViewModel(studentId: OnboardingFixtures.studentId, repo: repo)
  await model.loadIfNeeded()
  let task = Task {
    var draft = OnboardingDraft()
    draft.injuryConsentChecked = true
    draft.injuryAreas = [.shoulder]
    return await model.saveInjuries(draft)
  }
  #expect(await !task.value)
  #expect(repo.grants == 1)
  #expect(repo.upsertedPatches.isEmpty)
  #expect(!model.isSaving)
}
