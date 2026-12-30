import CoreModels
import DesignSystem
import Networking
import RepositoryContracts
import SwiftUI

enum SelfTab: String {
  case home, exercises, history, profile
  var icon: String {
    switch self {
    case .home: "house"
    case .exercises: "text.magnifyingglass"
    case .history: "calendar.badge.checkmark"
    case .profile: "person"
    }
  }
}

struct SelfShell: View {
  let store: SelfTrainStore
  let user: User
  let plans: any StudentPlanRepository
  let logs: any StudentTrainingLogRepository
  let services: SelfProfileServices
  let logout: @MainActor () async -> Void
  @State private var tab = SelfTab.home
  @State private var searching = false
  var body: some View {
    ZStack(alignment: .bottom) {
      if let id = store.rewardID, let workout = store.ledger.workout(id) {
        if store.reviewing {
          SelfReview(store: store, workout: workout)
        } else {
          SelfReward(store: store, workout: workout)
        }
      } else if store.showWorkout, let workout = store.editingWorkout {
        SelfTraining(store: store, workout: workout).id(workout.id)
      } else {
        VStack(spacing: 0) {
          switch tab {
          case .home: SelfHome(store: store)
          case .exercises:
            SelfExercisePicker(store: store, request: .browse)
              #if os(iOS)
                .onReceive(
                  NotificationCenter.default.publisher(
                    for: UIResponder.keyboardWillShowNotification)
                ) { _ in searching = true }
                .onReceive(
                  NotificationCenter.default.publisher(
                    for: UIResponder.keyboardWillHideNotification)
                ) { _ in searching = false }
              #endif
              .onDisappear { searching = false }
          case .history: SelfHistory(store: store)
          case .profile:
            SelfProfile(
              store: store,
              name: BuildConfig.buildTrack == .china ? user.studentDisplayName : user.name,
              plans: plans, logs: logs, logout: logout,
              avatar: user.avatarURL, services: services)
          }
          if !searching || tab != .exercises {
            if let workout = store.active {
              SelfLiveCard(store: store, workout: workout)
            }
            SelfNavigation(store: store, tab: $tab)
          }
        }
      }
      if let text = store.toast, text != selfText("workout.fillReps") {
        HStack {
          Text(text)
          if store.undoable {
            Button(selfText("home.undo"), action: { store.enqueue { await store.undo() } }).bold()
              .foregroundStyle(
                Color.MeetPR.exerciseStart)
          }
        }
        .padding(.horizontal, 18).frame(minHeight: 46)
        .background(Color.MeetPR.videoStageFill, in: .capsule).foregroundStyle(.white)
        .padding(.bottom, store.showWorkout ? 90 : 140)
      }
    }
    .buttonStyle(PressScaleButtonStyle())
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .foregroundStyle(Color.MeetPR.textPrimary).background(Color.MeetPR.bgBase.ignoresSafeArea())
    .onChange(of: store.rewardID) { _, value in if value != nil { tab = .home } }
    .accessibilityHidden(store.picker != nil)
    .allowsHitTesting(store.picker == nil)
    .overlay {
      if let request = store.picker {
        SelfExercisePicker(store: store, request: request).id(request)
      }
    }
  }
}

private struct SelfNavigation: View {
  let store: SelfTrainStore
  @Binding var tab: SelfTab
  var body: some View {
    HStack(spacing: 0) {
      ForEach([SelfTab.home, .exercises, .history, .profile], id: \.rawValue) { item in
        if item == .history {
          let live = store.active != nil
          let paused = store.active?.pausedAt != nil
          Button {
            if live {
              store.enqueue { await store.togglePause() }
            } else {
              store.picker = .start
            }
          } label: {
            Image(systemName: live ? (paused ? "play.fill" : "pause.fill") : "plus")
              .font(.title2.bold()).frame(width: 66, height: 46)
              .selfAction()
          }.accessibilityLabel(selfText(live ? (paused ? "tab.resume" : "tab.pause") : "tab.start"))
        }
        Button {
          store.cancelChatPush()
          tab = item
        } label: {
          VStack(spacing: 4) {
            Image(systemName: item.icon).font(.title3)
            Text(selfText("tab." + item.rawValue)).font(.caption2)
          }.frame(maxWidth: .infinity, minHeight: 46)
            .foregroundStyle(tab == item ? Color.MeetPR.goldText : Color.MeetPR.textSecondary)
        }
        .accessibilityAddTraits(tab == item ? .isSelected : [])
      }
    }.padding(.vertical, 8).background(Color.MeetPR.surfaceCard)
      // System tab bars stop growing too. Larger sizes push the labels into each other.
      .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
  }
}

extension View {
  func selfAction() -> some View {
    foregroundStyle(Color.MeetPR.finishText)
      .background(Color.MeetPR.selfAction, in: .capsule)
      .overlay { Capsule().stroke(Color.MeetPR.gold500, lineWidth: 1.3) }
  }
}

struct SelfLiveCard: View {
  let store: SelfTrainStore
  let workout: SelfWorkout
  var body: some View {
    let paused = workout.pausedAt != nil
    let move =
      workout.exercises.first { !$0.collapsed }
      ?? workout.exercises.first { $0.sets.contains(where: { $0.completed == nil }) }
      ?? workout.exercises.last
    Button {
      store.enqueue { await store.returnToWorkout() }
    } label: {
      SelfFlexibleRow {
        VStack(alignment: .leading, spacing: 7) {
          HStack(spacing: 7) {
            Circle().fill(paused ? Color.MeetPR.textMuted : Color.MeetPR.success).frame(
              width: 9, height: 9)
            Text(selfText(paused ? "home.paused" : "home.live"))
            SelfTimerLabel(workout: workout, showRest: true)
          }.font(.footnote.bold()).foregroundStyle(Color.MeetPR.goldText)
          Text(store.ledger.title(workout)).font(.headline)
          if let move {
            Text(store.ledger.label(move.id) + " · " + workout.progressLabel)
              .font(.footnote).foregroundStyle(Color.MeetPR.textSecondary)
          }
        }
        Spacer(minLength: 0)
        HStack(spacing: 4) {
          Text(selfText(paused ? "tab.resume" : "home.back"))
          Image(systemName: "chevron.right").font(.caption)
        }.font(.subheadline.bold())
          .padding(.horizontal, 14).frame(minHeight: 44)
          .background(Color.MeetPR.goldText, in: .capsule).foregroundStyle(Color.MeetPR.surfaceCard)
      }.fixedSize(horizontal: false, vertical: true).padding(16).background(Color.MeetPR.selfAction)
        .overlay(alignment: .bottom) {
          GeometryReader { proxy in
            Color.MeetPR.gold500.frame(width: proxy.size.width * workout.progress)
          }.frame(height: 4)
        }
        .clipShape(.rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).stroke(Color.MeetPR.gold500) }
    }.padding(.horizontal, 12).padding(.vertical, 10)
  }
}

struct SelfTimerLabel: View {
  let workout: SelfWorkout
  var showRest = false
  var body: some View {
    if workout.backfilled {
      Text(SelfClock.date(workout.day), format: .dateTime.month().day())
    } else {
      TimelineView(.periodic(from: .now, by: 1)) { context in
        let remaining = workout.rest.map { Int(ceil($0.end.timeIntervalSince(context.date))) } ?? 0
        if showRest && workout.pausedAt == nil && remaining > 0 {
          Text(selfText("home.rest", ["t": RestRingTime.text(remaining)]))
        } else {
          Text(RestRingTime.text(workout.elapsed(at: context.date)))
        }
      }.monospacedDigit()
    }
  }
}

extension SelfWorkout {
  var progress: CGFloat { CGFloat(doneCount) / CGFloat(max(1, workingCount)) }
  var progressLabel: String {
    selfText("home.sets", ["done": String(doneCount), "all": String(workingCount)])
  }
}

extension SelfLedger {
  func label(_ id: UUID) -> String {
    catalog[id].map { StudentExerciseName.display($0) } ?? "—"
  }
}
