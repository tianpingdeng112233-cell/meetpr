import DesignSystem
import SwiftUI

struct SelfFinishButton: View {
  let workout: SelfWorkout
  let finish: () -> Void
  var body: some View {
    Button(action: finish) {
      HStack(spacing: 9) {
        Image(systemName: "checkmark.circle")
        Text(selfText(workout.backfilled ? "workout.finishPast" : "workout.finish"))
      }
      .padding(.horizontal, 52)
      .frame(maxWidth: .infinity)
      .overlay(alignment: .trailing) {
        Text(String(workout.doneCount) + "/" + String(workout.workingCount))
          .font(.MeetPR.mono(size: 14, weight: .bold))
      }
      .font(.headline).foregroundStyle(Color.MeetPR.finishText)
      .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 52)
      .background {
        GeometryReader { proxy in
          LinearGradient(
            colors: [Color.MeetPR.finishStart, Color.MeetPR.finishEnd],
            startPoint: .leading, endPoint: .trailing
          )
          .frame(width: proxy.size.width * workout.progress)
        }
      }.background(Color.MeetPR.finishBase).clipShape(.capsule)
      .overlay { Capsule().stroke(Color.MeetPR.gold500, lineWidth: 1.5) }
    }.disabled(workout.sets.isEmpty).padding(.horizontal, 18).padding(.vertical, 11)
      .background(Color.MeetPR.surfaceCard)
  }
}

struct SelfFinishDialog: View {
  let count: Int
  let cancel: () -> Void
  let complete: (Bool) -> Void
  @State private var always = false
  var body: some View {
    ZStack {
      Color.MeetPR.modalShadow.ignoresSafeArea()
      VStack(alignment: .leading, spacing: 14) {
        Text(selfText("finish.title", ["n": String(count)])).font(.headline)
        Button {
          always.toggle()
        } label: {
          Label(selfText("finish.always"), systemImage: always ? "checkmark.square.fill" : "square")
            .frame(minHeight: 44)
        }.font(.subheadline)
        HStack(spacing: 8) {
          Button(action: cancel) {
            Text(selfText("finish.keepGoing")).frame(maxWidth: .infinity, minHeight: 48)
              .overlay { Capsule().stroke(Color.MeetPR.borderStrong) }
          }
          Button {
            complete(always)
          } label: {
            Text(selfText("finish.completeAll")).frame(maxWidth: .infinity, minHeight: 48)
              .selfAction()
          }
        }.font(.subheadline.bold())
      }.padding(19).frame(maxWidth: 330)
        .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 24)).padding(16)
        .accessibilityAddTraits(.isModal)
    }
  }
}

extension SelfWorkout {
  var performed: [SelfMove] { exercises.filter { !$0.checked.isEmpty } }
}

struct SelfReward: View {
  let store: SelfTrainStore
  let workout: SelfWorkout
  @State private var countdown = 5

  var body: some View {
    let stats = SelfStats(workout.checked)
    let count = store.ledger.weekCount(through: workout.day)
    ScrollView {
      VStack(spacing: 20) {
        CelebrationEffects().frame(width: 220, height: 220).frame(height: 152)
        Text(selfText(workout.backfilled ? "reward.past" : "reward.today"))
          .font(.MeetPR.display(size: 26))
        HStack {
          VStack {
            Text(store.ledger.title(workout)).font(.title2.bold()).foregroundStyle(
              Color.MeetPR.goldText)
            Text(selfText("reward.nth", ["n": String(count)]))
          }.frame(maxWidth: .infinity)
          Divider()
          VStack {
            Text(selfText("workout.sets", ["n": String(stats.count)]))
              .font(.title.bold()).foregroundStyle(Color.MeetPR.goldText)
            Text(
              stats.failed > 0
                ? selfText("reward.failed", ["n": String(stats.failed)])
                : selfText("reward.exercises", ["n": String(workout.performed.count)]))
          }.frame(maxWidth: .infinity)
        }.font(.footnote)
        Text(summary(stats)).font(.MeetPR.mono(size: 13, weight: .medium))
        Button {
          store.cancelChatPush()
          store.reviewing = true
        } label: {
          Text(selfText("reward.report")).bold().padding(.horizontal, 34).frame(minHeight: 52)
            .selfAction()
        }
        Button(selfText("reward.done")) {
          store.cancelChatPush()
          store.rewardID = nil
        }
      }.padding(.horizontal, 20).multilineTextAlignment(.center)
        .padding(.vertical, 28)
    }
    .defaultScrollAnchor(.center)
    .background(
      RadialGradient(
        colors: [Color.MeetPR.goldSoft, Color.MeetPR.bgBase],
        center: .init(x: 0.5, y: 0.32), startRadius: 0, endRadius: 210)
    )
    .safeAreaInset(edge: .bottom) {
      Text(selfText("reward.autoClose", ["n": String(countdown)])).font(.caption).padding()
    }
    .task(id: workout.id) {
      while countdown > 0 {
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        countdown -= 1
      }
      if store.rewardID == workout.id && !store.reviewing { store.rewardID = nil }
    }
  }

  private func summary(_ stats: SelfStats) -> String {
    var parts = [selfText("reward.reps", ["n": String(stats.reps)])]
    if let average = stats.averageText { parts.append("RPE " + average) }
    for move in workout.performed {
      if let weight = store.ledger.personalBest(move, in: workout) {
        let lift = store.ledger.catalog[move.id]?.mainLiftFamily
        let label = lift.map { selfText("dayName." + $0.rawValue) } ?? store.ledger.label(move.id)
        parts.append(selfText("reward.pr", ["lift": label, "w": selfNumber(weight)]))
      }
    }
    return parts.joined(separator: " · ")
  }
}
