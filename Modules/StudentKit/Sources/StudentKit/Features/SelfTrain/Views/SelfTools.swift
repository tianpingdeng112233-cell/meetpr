import CoreModels
import DesignSystem
import RepositoryContracts
import SwiftUI

struct SelfTools: View {
  let store: SelfTrainStore
  let plans: any StudentPlanRepository
  let logs: any StudentTrainingLogRepository
  let services: SelfProfileServices?
  let logout: @MainActor () async -> Void
  let showMeets: () -> Void
  let export: () -> Void
  @Environment(\.dynamicTypeSize) private var size

  @State private var settings = false

  var body: some View {
    let columns = size.isAccessibilitySize ? 1 : 3
    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: columns), spacing: 0) {
      NavigationLink {
        if let services {
          SelfWeightPage(student: store.student, onboarding: services.onboarding)
        }
      } label: {
        tile("scalemass", "profile.bodyWeight")
      }
      Button(action: showMeets) { tile("trophy", "profile.meets") }
      NavigationLink {
        E1RMConversionPage(unit: .kg)
      } label: {
        tile("number.square", "trend.convert")
      }
      NavigationLink {
        let data = SelfTrendData(ledger: store.ledger, kind: .e1rm)
        let values = Dictionary(
          uniqueKeysWithValues: LiftFamily.allCases.compactMap { lift in
            data.current(lift).map { (lift, $0) }
          })
        RPETablePage(snapshot: RPETableSnapshot(e1RM: values, unit: .kg, defaultFamily: .squat))
      } label: {
        tile("tablecells", "profile.rpeTable")
      }
      Button(action: export) { tile("square.and.arrow.up", "profile.export") }
      Button {
        settings = true
      } label: {
        tile("slider.horizontal.3", "profile.settings")
      }
    }.padding(.horizontal, 6).padding(.vertical, 10).selfPanel()
      .navigationDestination(isPresented: $settings) {
        ProfilePage(title: selfText("profile.settings")) {
          MyProfileFallbackRows(
            studentID: store.student, plans: plans, account: services?.account,
            logs: logs, restTimerSettings: UserDefaultsRestTimerSettingsStore(),
            trainingReminderServices: .live, onLogout: logout,
            onWithdrawConsent: {
              await services?.withdraw()
              await TrainingReminderServices.live.scheduler.clear()
            },
            independentReminder: Binding(
              get: { !store.ledger.completeAll },
              set: { enabled in store.commit { $0.completeAll = !enabled } }))
        }
      }
  }

  private func tile(_ symbol: String, _ key: String) -> some View {
    VStack(spacing: 9) {
      Image(systemName: symbol).font(.title3).foregroundStyle(Color.MeetPR.goldCTA)
        .frame(width: 46, height: 46).background(
          Color.MeetPR.surfaceKey, in: .rect(cornerRadius: 13))
      Text(selfText(key)).font(.MeetPR.body(size: 13, weight: .medium)).multilineTextAlignment(
        .center
      )
      .fixedSize(horizontal: false, vertical: true)
    }.frame(maxWidth: .infinity, minHeight: 96).contentShape(.rect)
  }
}

private struct SelfWeightPage: View {
  let student: UUID
  let onboarding: any OnboardingRepository
  @State private var entry: BodyWeightEntryModel
  @State private var model: BodyWeightViewModel

  init(student: UUID, onboarding: any OnboardingRepository) {
    self.student = student
    self.onboarding = onboarding
    _entry = State(initialValue: BodyWeightEntryModel(studentID: student, onboarding: onboarding))
    _model = State(
      initialValue: BodyWeightViewModel(
        studentID: student, repository: onboarding as? any BodyWeightRepository))
  }

  var body: some View {
    BodyWeightPage(model: model, studentID: student, onboarding: onboarding)
      .environment(entry)
      .overlay(alignment: .bottom) { BodyWeightEntryOverlay(model: entry) }
      .task { await entry.load() }
      .onReceive(BodyWeightChanges.publisher) { notification in
        if notification.object as? UUID == student { Task { await entry.load() } }
      }
  }
}
