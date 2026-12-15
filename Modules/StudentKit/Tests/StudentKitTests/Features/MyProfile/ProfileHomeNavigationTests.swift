import CoreModels
import Foundation
import RepositoryContracts
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor
@Test func profileCardRoutesOnlyInjuriesAwayFromStandardEditor() throws {
  let profile = OnboardingFixtures.serverProfile()
  let model = MyProfileViewModel(studentId: profile.userId, repo: ScriptedOnboardingRepository())
  for kind: ProfileCardKind in [.basics, .weight, .background, .competition, .note, .injuries] {
    let editor = try ProfileCardEditView(kind: kind, profile: profile, viewModel: model).inspect()
    let standard = editor.findAll(StandardProfileEditor.self)
    #expect(standard.count == (kind == .injuries ? 0 : 1))
    #expect(try standard.first?.actualView().kind == (kind == .injuries ? nil : kind))
    #expect(editor.findAll(InjuryRecordView.self).count == (kind == .injuries ? 1 : 0))
  }
}

@MainActor
@Test func profileHomeKeepsIdentityAndSettingsAvailableInEveryState() throws {
  let profile = StudentDemoSeed.makeOnboardingProfile(studentID: StudentDemoSeed.studentID)
  let states: [MyProfileViewModel.State] = [.loading, .failed, .empty, .loaded(profile)]
  for state in states {
    var opened: [ProfileMenuDestination] = []
    let view = ProfileHomeContent(
      identity: ProfileIdentity(loginIdentifier: "person@example.com"), state: state,
      isFailed: state == .failed, onOpen: { opened.append($0) }, onRetry: {}, onOneRMInfo: {})
    #expect(try view.inspect().findAll(ProfileIdentityCard.self).count == 1)
    let rows = try view.inspect().findAll(StudentMenuRow.self)
    #expect(rows.count == (state == .empty ? 1 : 3))
    #expect(try rows.last?.actualView().title == StudentStrings.localized(.profileSettings))
    for row in rows { try row.find(ViewType.Button.self).tap() }
    #expect(opened == (state == .empty ? [.settings] : [.about, .health, .settings]))
    #expect(ProfileMenuDestination.note.editor == .note)
    #expect(ProfileMenuDestination.about.editor == nil)
    #expect(ProfileMenuDestination.health.editor == .injuries)
  }
}

@MainActor
@Test func profileRefreshFailureKeepsSnapshotAndOffersRetry() async {
  let repository = ProfileRefreshRepository()
  let viewModel = MyProfileViewModel(studentId: StudentDemoSeed.studentID, repo: repository)
  await viewModel.reload()
  let loaded = viewModel.state
  await repository.setFailure(true)
  await viewModel.reload()
  #expect(viewModel.state == loaded)
  #expect(viewModel.isFailed)
  await repository.setFailure(false)
  await viewModel.reload()
  #expect(!viewModel.isFailed)
}

private actor ProfileRefreshRepository: OnboardingRepository {
  func grantInjuryConsent() throws { throw URLError(.unsupportedURL) }
  func deleteInjuryConsent(reason: InjuryConsent.Removal) throws { throw URLError(.unsupportedURL) }

  var fails = false
  func setFailure(_ value: Bool) { fails = value }
  func fetchProfile(studentId: UUID) async throws -> OnboardingProfile? {
    if fails { throw URLError(.notConnectedToInternet) }
    return StudentDemoSeed.makeOnboardingProfile(studentID: studentId)
  }
  func upsert(_ patch: OnboardingPatch) async throws -> OnboardingProfile {
    StudentDemoSeed.makeOnboardingProfile(studentID: StudentDemoSeed.studentID)
  }
  func complete() async throws -> OnboardingProfile {
    StudentDemoSeed.makeOnboardingProfile(studentID: StudentDemoSeed.studentID)
  }
}
