import CoreModels
import DesignSystem
import RepositoryContracts
import SwiftUI

struct SelfProfileServices {
  let onboarding: any OnboardingRepository
  let account: any AccountRepository
  let withdraw: @MainActor () async -> Void
}

struct SelfProfile: View {
  let store: SelfTrainStore
  let name: String?
  let plans: any StudentPlanRepository
  let logs: any StudentTrainingLogRepository
  let logout: @MainActor () async -> Void
  var avatar: URL?
  var services: SelfProfileServices?
  @State private var export: ExportDataViewModel?
  @State private var glossary = false
  @State private var feedback = false
  private struct PRDestination: Identifiable {
    let id = UUID()
    let focus: LiftFamily?
  }
  @State private var prPage: PRDestination?
  @State private var meets: MeetResultStore?

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 14) {
          HStack {
            VStack(alignment: .leading, spacing: 9) {
              MeetPRMark(height: 20)
              Text(selfText("tab.profile")).font(.MeetPR.display(size: 32))
            }
            Spacer()
            Button {
              feedback = true
            } label: {
              Label(String(localized: "profile.feedback", bundle: .module), systemImage: "message")
                .font(.subheadline.bold()).padding(.horizontal, 16).frame(minHeight: 44)
                .selfAction()
            }
          }
          SelfIdentity(ledger: store.ledger, name: name ?? selfText("tab.profile"), avatar: avatar)
          SelfPRCard(ledger: store.ledger) { lift in
            prPage = PRDestination(focus: lift)
          }
          SelfTools(
            store: store, plans: plans, logs: logs, services: services, logout: logout,
            showMeets: {
              if let services {
                meets = MeetResultStore(studentID: store.student, onboarding: services.onboarding)
              }
            },
            export: {
              export = ExportDataViewModel(logs: logs, plans: plans)
            })
          Button {
            glossary = true
          } label: {
            HStack {
              Text(selfText("profile.terms")).bold()
              Spacer()
              Image(systemName: "chevron.right").font(.footnote)
            }.padding(.horizontal, 18).frame(minHeight: 60).selfPanel()
          }
          SelfModeRow()
        }.padding(.horizontal, 18).padding(.top, 4).padding(.bottom, 20)
      }.background(Color.MeetPR.bgBase.ignoresSafeArea()).selfHideBar()
        .buttonStyle(.plain)
        .onDisappear { store.cancelChatPush() }
    }
    .onChange(of: export != nil) { store.cancelChatPush() }
    .selfPage(presented: $glossary) { SelfGlossary() }
    .selfPage(item: $prPage) { SelfTrendPage(store: store, kind: .record, focus: $0.focus) }
    .selfPage(presented: Binding(get: { meets != nil }, set: { if !$0 { meets = nil } })) {
      if let meets {
        MeetResultsFlow(entry: .list, store: meets, onFinish: { self.meets = nil })
          .task { await meets.load() }
      }
    }
    .sheet(isPresented: $feedback) { SelfFeedback() }
    .sheet(
      isPresented: Binding(
        get: { export != nil },
        set: {
          if !$0 {
            export?.discardExport()
            export = nil
          }
        })
    ) {
      if let export {
        ExportDataSheet(viewModel: export, studentID: store.student).environment(store)
      }
    }
  }
}

private struct SelfIdentity: View {
  let ledger: SelfLedger
  let name: String
  let avatar: URL?

  var body: some View {
    let history = ledger.history
    let streak = SelfClock.streak(history.map(\.day), today: SelfClock.day(.now))
    let total = history.reduce(0) { $0 + SelfStats($1.checked).volume }
    VStack(spacing: 16) {
      HStack(spacing: 14) {
        AsyncImage(url: avatar) { phase in
          if let image = phase.image {
            image.resizable().scaledToFill()
          } else {
            Image(systemName: "person").font(.title2).foregroundStyle(Color.MeetPR.goldCTA)
          }
        }.frame(width: 52, height: 52).background(Color.MeetPR.surfaceKey).clipShape(.circle)
        Text(name).font(.title3.bold())
        Spacer()
      }
      Divider()
      SelfFlexibleRow(spacing: 0) {
        stat("workouts", String(history.count))
        stat("weeks", String(streak))
        stat("weight", selfNumber(total.rounded()))
      }
    }.padding(18).selfPanel()
  }

  private func stat(_ key: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(value).font(.MeetPR.mono(size: 25, weight: .bold)).tracking(-0.9)
        .lineLimit(1).minimumScaleFactor(0.5)
      Text(selfText("profile." + key)).font(.footnote).foregroundStyle(Color.MeetPR.textSecondary)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct SelfPRCard: View {
  let ledger: SelfLedger
  let open: (LiftFamily?) -> Void
  var body: some View {
    VStack(spacing: 6) {
      HStack(spacing: 0) {
        Button("PR") { open(nil) }.bold()
        SelfHelpButton(topic: .record)
        Button {
          open(nil)
        } label: {
          Image(systemName: "chevron.right").font(.footnote)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing).contentShape(.rect)
        }.accessibilityLabel("PR")
      }
      SelfFlexibleRow(spacing: 12) {
        ForEach(LiftFamily.allCases, id: \.self) { lift in
          if lift != .squat { Divider() }
          Button {
            open(lift)
          } label: {
            VStack(alignment: .leading, spacing: 4) {
              Text(lift.selfLabel).font(.footnote).foregroundStyle(Color.MeetPR.textSecondary)
              if let value = ledger.records(lift).last?.value {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                  Text(selfNumber(value)).font(.MeetPR.mono(size: 25, weight: .bold)).tracking(-0.9)
                    .lineLimit(1).minimumScaleFactor(0.5)
                  Text("kg").font(.caption)
                }
              } else {
                Text(selfText("trend.fill")).foregroundStyle(Color.MeetPR.goldText)
              }
            }.frame(maxWidth: .infinity, minHeight: 54, alignment: .leading).contentShape(.rect)
          }
        }
      }
    }.padding(.horizontal, 16).padding(.vertical, 14)
      .background(
        Button {
          open(nil)
        } label: {
          Color.clear.contentShape(.rect)
        }.accessibilityHidden(true)
      ).selfPanel()
  }
}

struct SelfFeedback: View {
  var missingExercise: String?
  @Environment(SelfTrainStore.self) private var store: SelfTrainStore?
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    NavigationStack {
      FeedbackFormView(selfTrain: true, missingExercise: missingExercise) {
        store?.notify(ComplianceStrings.text("sent"))
      }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(selfText("workout.cancel")) { dismiss() }
        }
      }
    }.presentationDetents([.large]).presentationDragIndicator(.visible)
      .onAppear { store?.cancelChatPush() }
      .onDisappear { store?.cancelChatPush() }
  }
}

struct SelfFeedbackCategories: View {
  @Binding var category: FeedbackCategory?
  @Environment(\.dynamicTypeSize) private var size
  var body: some View {
    let columns = size.isAccessibilitySize ? 1 : 4
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns)) {
      ForEach(FeedbackCategory.allCases, id: \.self) { option in
        let selected = category == option
        Button {
          category = option
        } label: {
          Text(
            option == .catalog
              ? selfText("feedback.catalog") : ComplianceStrings.text(option.rawValue)
          )
          .font(.MeetPR.body(size: 15, weight: .semibold))
          .multilineTextAlignment(.center)
          .frame(maxWidth: .infinity, minHeight: 46)
          .foregroundStyle(selected ? Color.MeetPR.finishText : Color.MeetPR.textPrimary)
          .background(
            selected ? Color.MeetPR.selfAction : Color.MeetPR.surfaceCard,
            in: .rect(cornerRadius: 11)
          )
          .overlay {
            RoundedRectangle(cornerRadius: 11).stroke(
              selected ? Color.MeetPR.gold500 : Color.MeetPR.borderDefault,
              lineWidth: selected ? 1.3 : 1)
          }
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
  }
}
