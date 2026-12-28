import ChatUI
import DesignSystem
import SwiftUI

struct SelfCapture: Identifiable {
  var id: UUID { target.set }
  let target: SelfVideoTarget
  let badge: VideoBadgeInfo
}

extension SelfTrainStore {
  func capture(_ set: UUID) -> SelfCapture? {
    guard !stopped, let workout = editingWorkout,
      let move = workout.exercises.first(where: { $0.sets.contains { $0.id == set } }),
      let row = move.sets.first(where: { $0.id == set })
    else { return nil }
    cameraPresented = true
    return SelfCapture(
      target: SelfVideoTarget(student: student, workout: workout, set: set),
      badge: VideoBadgeInfo(
        exerciseName: ledger.label(move.id), weightKg: row.weight, reps: row.reps))
  }
}

struct SelfSetLine: View {
  let store: SelfTrainStore
  let move: SelfMove
  let row: SelfSet
  @Binding var cell: SelfCell?
  @Binding var filming: SelfCapture?
  @Binding var watching: SelfVideoPlaylist?
  let input: String?
  @State private var swipe = AllDaySwipeDelete.TapState.idle
  @State private var close = 0
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    HStack(spacing: 8) {
      Button {
        guard swipe == .idle else {
          close += 1
          return
        }
        store.enqueue { cell = await store.tick(row, move: move) }
      } label: {
        SelfCheck(row: row, number: move.number(row))
          .frame(width: 44, height: 44).contentShape(.rect)
      }.padding(.horizontal, -5)
        .accessibilityLabel(move.setTitle(row))
        .accessibilityAddTraits(row.completed != nil ? .isSelected : [])
      let layout =
        type.isAccessibilitySize
        ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(spacing: 8))
      layout {
        ForEach([true, false], id: \.self) { weight in
          Button {
            guard swipe == .idle else {
              close += 1
              return
            }
            cell = SelfCell(id: row.id, weight: weight)
          } label: {
            SelfValueBox(
              row: row, weight: weight, editing: cell?.id == row.id,
              selected: cell == SelfCell(id: row.id, weight: weight), input: input)
          }.frame(maxWidth: weight ? .infinity : (type.isAccessibilitySize ? .infinity : 85))
        }
      }
      Button {
        guard swipe == .idle else {
          close += 1
          return
        }
        cell = nil
        guard let workout = store.editingWorkout else { return }
        if row.filmed {
          watching = SelfVideoPlaylist(workout, selected: row.id)
        } else {
          filming = store.capture(row.id)
        }
      } label: {
        Image(systemName: "video").font(.title2)
          .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
          .foregroundStyle(row.filmed ? Color.MeetPR.success : Color.MeetPR.setCameraIcon)
          .frame(width: 62, height: 42)
          .background(
            row.filmed ? Color.MeetPR.successTint : Color.MeetPR.setCameraBase,
            in: .rect(cornerRadius: 10))
      }.frame(minHeight: 44).accessibilityLabel(
        row.filmed ? move.watchLabel(row) : selfText("workout.camera"))
    }.padding(.horizontal, 14).padding(.vertical, type.isAccessibilitySize ? 16 : 7)
      .background(Color.MeetPR.surfaceCard)
      .modifier(
        AllDaySwipeDeleteModifier(
          enabled: true, rowID: row.id, tapState: $swipe,
          closeRequest: close, hint: nil,
          onDelete: {
            cell = nil
            store.enqueue {
              await store.update(undo: selfText("workout.setDeleted")) {
                $0.changeMove(move.id) { $0.sets.removeAll { $0.id == row.id } }
              }
            }
          })
      )
      .sensoryFeedback(.success, trigger: row.completed) { _, value in value != nil }
  }
}

private struct SelfCheck: View {
  let row: SelfSet
  let number: String
  var body: some View {
    let done = row.completed != nil
    let color = row.failed ? Color.MeetPR.dangerMuted : Color.MeetPR.success
    let edge = row.warmup ? Color.MeetPR.goldText : Color.MeetPR.textSecondary
    ZStack {
      Circle().fill(done ? color : Color.clear)
      Circle().stroke(done ? color : edge, lineWidth: 1.5)
      Group {
        if row.failed {
          Image(systemName: "xmark")
        } else if done && !row.warmup {
          Image(systemName: "checkmark")
        } else {
          Text(number)
        }
      }.font(.subheadline.bold()).foregroundStyle(done ? Color.white : edge)
    }.frame(width: 32, height: 32)
  }
}

private struct SelfValueBox: View {
  let row: SelfSet
  let weight: Bool
  let editing: Bool
  let selected: Bool
  let input: String?
  @ScaledMetric private var height: CGFloat = 42
  var body: some View {
    let dim = (weight ? row.suggested : row.suggestedReps) && row.completed == nil
    let text = weight ? row.weight.map(selfNumber) : row.reps.map(String.init)
    Text((selected ? input : nil) ?? text ?? " ")
      .font(dim ? .MeetPR.body(size: 18, weight: .semibold) : .MeetPR.display(size: 18))
      .monospacedDigit()
      .foregroundStyle(dim ? Color.MeetPR.textMuted.opacity(0.72) : Color.MeetPR.textPrimary)
      .frame(maxWidth: .infinity, minHeight: height)
      .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 10))
      .overlay {
        RoundedRectangle(cornerRadius: 10)
          .stroke(
            editing ? Color.MeetPR.gold500 : Color.MeetPR.borderStrong,
            lineWidth: selected ? 2 : 1.3)
      }
      .overlay(alignment: .top) {
        if !weight {
          SelfBoxTag(text: selfText("workout.reps"), gold: editing)
        } else if let rpe = row.rpe {
          SelfBoxTag(text: "RPE " + selfNumber(rpe), gold: true, filled: editing)
        } else if row.completed == nil {
          SelfBoxTag(text: "RPE", gold: editing)
        }
      }
      .overlay(alignment: .bottomTrailing) {
        if weight { SelfBoxTag(text: "kg", gold: editing).padding(.trailing, 8).offset(y: 15) }
      }
  }
}

private struct SelfBoxTag: View {
  let text: String
  let gold: Bool
  var filled = false
  var body: some View {
    Text(text).font(.MeetPR.body(size: 11, weight: .medium))
      .foregroundStyle(
        filled ? Color.white : gold ? Color.MeetPR.finishText : Color.MeetPR.textSecondary
      )
      .padding(.horizontal, 7).frame(minHeight: 15)
      .background(
        filled ? Color.MeetPR.gold500 : gold ? Color.MeetPR.selfAction : Color.MeetPR.tempoBase,
        in: .capsule
      )
      .offset(y: -7.5)
  }
}
