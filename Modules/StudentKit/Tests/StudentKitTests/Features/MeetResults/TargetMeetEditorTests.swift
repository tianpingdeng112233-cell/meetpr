import CoreModels
import Foundation
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor
@Test func setNextPresentsTargetEditorOnMeetList() throws {
  var presented = false
  let page = MeetResultsPage(
    list: nil, showsTargetEditor: Binding(get: { presented }, set: { presented = $0 }),
    add: {}, open: { _ in })
  try page.inspect().find(button: meetText(.nextMeet)).tap()
  #expect(presented)
}

@MainActor
@Test func trainingCountdownAndEmptyStatePresentTargetEditor() async throws {
  let id = UUID()
  let profile = OnboardingProfile(
    userId: id, isCompeting: true, competitionDate: DateOnly.string(from: Date()),
    targetWeightClass: "83kg", createdAt: Date(), updatedAt: Date())
  let model = BodyWeightEntryModel(
    studentID: id, onboarding: InMemoryOnboardingRepository(studentId: id, seed: profile))
  await model.load()
  var presented = false
  let binding = Binding(get: { presented }, set: { presented = $0 })
  let strip = MeetWeightStrip(studentID: id, model: model, showsTargetEditor: binding)
  try strip.inspect().find(viewWithAccessibilityIdentifier: "training.editMeet").button().tap()
  #expect(presented)

  presented = false
  let waiting = TrainingEmptyStateView(
    presentation: .firstPlan, coachName: "", showsCoach: false,
    onCoach: {}, onProfile: {}, showsTargetEditor: binding)
  try waiting.inspect().find(button: StudentStrings.localized(.trainingCompleteMeet)).tap()
  #expect(presented)
}
