import DesignSystem
import SwiftUI

struct SelfReview: View {
  let store: SelfTrainStore
  let workout: SelfWorkout
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text(selfText("review.title")).font(.title2.bold())
        Text(subtitle).font(.subheadline)
        SelfVolume(workout: workout)
        Text(selfText("review.performance")).font(.subheadline)
        ForEach(workout.performed) { move in
          SelfPerformance(
            version: store.performanceVersion, ledger: store.ledger, workout: workout, move: move
          ).equatable()
        }
        Text(selfText("review.reflect")).font(.subheadline)
        VStack(alignment: .leading, spacing: 12) {
          SelfAnswer(store: store, workout: workout, key: "goal", path: \.goal)
          Divider()
          SelfAnswer(store: store, workout: workout, key: "achieved", path: \.achieved)
          Divider()
          SelfAnswer(store: store, workout: workout, key: "improve", path: \.improve)
        }.padding(16).background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 16))
      }.padding(18)
    }
    .scrollDismissesKeyboard(.interactively)
    .safeAreaInset(edge: .bottom) {
      Button {
        store.rewardID = nil
        store.schedule(immediate: true)
      } label: {
        Text(selfText("review.close")).bold().frame(maxWidth: .infinity, minHeight: 54).selfAction()
      }.padding()
    }
  }

  private var subtitle: String {
    var parts = [
      SelfClock.date(workout.day).formatted(.dateTime.month().day().weekday()),
      store.ledger.title(workout),
    ]
    if let minutes = workout.minutes {
      parts.append(selfText("review.minutes", ["n": String(minutes)]))
    }
    return parts.joined(separator: " · ")
  }
}

private struct SelfAnswer: View {
  let store: SelfTrainStore
  let workout: SelfWorkout
  let key: String
  let path: WritableKeyPath<SelfReflection, String>
  var body: some View {
    Text(selfText("review." + key)).font(.subheadline.bold())
    TextField(
      selfText("review." + key + "Hint"),
      text: Binding(
        get: { workout.reflection[keyPath: path] },
        set: { value in
          var reflection = store.ledger.workout(workout.id)?.reflection ?? workout.reflection
          reflection[keyPath: path] = value.selfLimited(200)
          store.enqueue { await store.reflect(reflection) }
        }), axis: .vertical
    ).textFieldStyle(.plain)
  }
}

private struct SelfVolume: View {
  let workout: SelfWorkout
  @Environment(\.dynamicTypeSize) private var size
  var body: some View {
    let stats = SelfStats(workout.checked)
    let values = [
      String(workout.performed.count), String(stats.count), String(stats.reps),
      stats.averageText ?? "—",
    ]
    let names = ["exercises", "sets", "reps", "avgRpe"]
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 0) {
        Text(selfText("review.volume")).foregroundStyle(Color.MeetPR.goldText).bold()
        SelfHelpButton(topic: .volume)
      }
      Text(selfNumber(stats.volume) + " kg").font(.MeetPR.display(size: 36))
      LazyVGrid(
        columns: Array(repeating: GridItem(.flexible()), count: size.isAccessibilitySize ? 2 : 4)
      ) {
        ForEach(names.indices, id: \.self) { index in
          VStack {
            Text(values[index]).font(.headline).monospacedDigit()
            Text(selfText("review." + names[index])).font(.caption)
          }.frame(maxWidth: .infinity, minHeight: 58)
            .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 10))
        }
      }
    }.padding(16).background(Color.MeetPR.finishBase, in: .rect(cornerRadius: 16))
      .overlay { RoundedRectangle(cornerRadius: 16).stroke(Color.MeetPR.goldSoft) }
  }
}

private struct SelfPerformance: View, Equatable {
  let version: Int
  nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.version == rhs.version && lhs.workout.id == rhs.workout.id && lhs.move == rhs.move
  }

  let ledger: SelfLedger
  let workout: SelfWorkout
  let move: SelfMove
  var body: some View {
    let stats = SelfStats(move.checked)
    HStack {
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Text(ledger.label(move.id)).font(.headline)
          if ledger.personalBest(move, in: workout) != nil {
            Text("PR").font(.caption.bold()).padding(5).selfAction()
          }
        }
        if move.working.isEmpty { Text(selfText("review.onlyWarmup")) }
        if let top = move.top {
          let line =
            top.weight.map {
              selfText("review.top", ["w": selfNumber($0), "r": String(top.reps ?? 0)])
            }
            ?? SelfStats.summary([top])
          Text(line + (top.rpe.map { " @" + selfNumber($0) } ?? ""))
        }
        if stats.failed > 0 {
          Text(selfText("reward.failed", ["n": String(stats.failed)])).foregroundStyle(
            Color.MeetPR.dangerMuted)
        }
      }
      Spacer()
      VStack(alignment: .trailing) {
        Text(selfText("workout.sets", ["n": String(stats.count)]))
        if let delta { Text(delta) }
      }.foregroundStyle(Color.MeetPR.success)
    }.font(.footnote).padding(16).background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 16))
  }

  private var delta: String? {
    guard let top = move.top, let previous = ledger.previous(move.id, before: workout).first?.1.top
    else { return nil }
    let change = (top.weight ?? 0) - (previous.weight ?? 0)
    let reps = (top.reps ?? 0) - (previous.reps ?? 0)
    if change == 0 && reps > 0 { return selfText("review.moreReps", ["n": String(reps)]) }
    return selfText("review.vsLast", ["d": (change > 0 ? "+" : "") + selfNumber(change)])
  }
}
