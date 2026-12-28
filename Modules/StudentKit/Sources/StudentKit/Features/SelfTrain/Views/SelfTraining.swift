import DesignSystem
import SwiftUI

struct SelfTraining: View {
  let store: SelfTrainStore
  let workout: SelfWorkout
  @State private var cell: SelfCell?
  @State private var input: String?
  @State private var scrollID: UUID?
  @State private var confirmation: Int?
  @State private var history: SelfMove?
  @State private var filming: SelfCapture?
  @State private var watching: SelfVideoPlaylist?
  @State private var retake: SelfCapture?
  @FocusState private var focus: UUID?

  var body: some View {
    VStack(spacing: 0) {
      SelfWorkoutHeader(store: store, workout: workout, focus: $focus)
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(workout.exercises) { move in
            SelfExerciseTitle(store: store, move: move, cell: $cell).id(move.id)
            if !move.collapsed {
              SelfNote(store: store, move: move, focus: $focus)
              ForEach(move.sets) { row in
                SelfSetLine(
                  store: store, move: move, row: row, cell: $cell, filming: $filming,
                  watching: $watching, input: input
                )
                .id(row.id)
              }
              SelfExerciseFooter(store: store, move: move, cell: $cell, history: $history)
            }
          }
          if workout.exercises.isEmpty { Text(selfText("workout.noExercise")).padding() }
          Button(selfText("workout.addExercise"), systemImage: "plus") {
            cell = nil
            store.picker = .add
          }
          .frame(maxWidth: .infinity, minHeight: 50)
          .foregroundStyle(Color.MeetPR.goldText)
          .overlay { Capsule().stroke(Color.MeetPR.gold500) }
          .disabled(workout.exercises.count >= 30)
          Color.clear.frame(height: 100 + (workout.backfilled ? 0 : RestRingMetrics.diameter))
        }.scrollTargetLayout().padding(.horizontal, 18)
      }
      .scrollPosition(id: $scrollID, anchor: .center)
      .onChange(of: store.addedMoveID, initial: true) { _, target in
        guard let target else { return }
        scrollID = target
        store.addedMoveID = nil
      }
      .scrollDismissesKeyboard(.interactively)
      .overlay(alignment: .bottom) {
        if store.toast == selfText("workout.fillReps"), cell != nil {
          Text(selfText("workout.fillReps")).padding(12)
            .foregroundStyle(.white).background(Color.MeetPR.videoStageFill, in: .capsule)
            .allowsHitTesting(false)
        }
      }
      .overlay {
        if !workout.backfilled {
          RestTimerOverlay(
            session: store.ring, available: true, hidden: cell != nil || focus != nil,
            hasOtherPresentation: confirmation != nil || history != nil || filming != nil
              || watching != nil || store.picker != nil,
            seconds: store.restSeconds(workout.exercises.first { !$0.collapsed }?.id),
            headerBottom: 0, dockTop: nil)
        }
      }
      if let cell,
        let move = workout.exercises.first(where: { $0.sets.contains(where: { $0.id == cell.id }) }
        ),
        let row = move.sets.first(where: { $0.id == cell.id })
      {
        SelfPad(store: store, move: move, row: row, cell: cell, selection: $cell, input: $input)
          .id(cell.id.uuidString + String(cell.weight))
      } else {
        SelfFinishButton(workout: workout) { finish(all: store.ledger.completeAll) }
      }
    }
    .onChange(of: focus) { _, value in if value != nil { cell = nil } }
    .onChange(of: cell) { _, value in
      input = nil
      if let value {
        focus = nil
        scrollID = value.id
      }
    }
    .onChange(of: history != nil) { store.cancelChatPush() }
    .sheet(item: $history) { move in SelfExerciseHistory(store: store, id: move.id) }
    .overlay {
      if let confirmation {
        SelfFinishDialog(
          count: confirmation, cancel: { self.confirmation = nil },
          complete: { always in
            self.confirmation = nil
            if always { store.setCompletionReminder(false) }
            finish(all: true)
          })
      }
    }
    #if os(iOS)
      .fullScreenCover(item: $watching, onDismiss: playbackDismissed) { playlist in
        SelfVideoPage(store: store, playlist: playlist) { set in
          retake = store.capture(set)
          watching = nil
        }
      }
      .fullScreenCover(item: $filming, onDismiss: cameraDismissed) { capture in
        SelfCamera(capture: capture) { identifier in
          store.enqueue { await store.recordVideo(identifier, for: capture.target) }
          await store.finishEdits()
          if !store.stopped && !store.undoable { store.notify(selfText("workout.savedVideo")) }
        }
      }
    #endif
  }

  private func playbackDismissed() {
    guard let retake else { return }
    self.retake = nil
    guard store.active?.id == retake.target.workout, !store.stopped else {
      cameraDismissed()
      return
    }
    filming = retake
  }

  private func cameraDismissed() {
    Task { await store.cameraDismissed() }
  }

  private func finish(all: Bool) {
    focus = nil
    store.enqueue {
      switch await store.finish(all: all) {
      case .needsReps(let id):
        let target = workout.exercises.first { $0.sets.contains(where: { $0.id == id }) }
        store.enqueue { await store.update { $0.expand(target?.id) } }
        cell = SelfCell(id: id, weight: false)
        store.notify(selfText("workout.fillReps"))
      case .confirm(let count): confirmation = count
      case .ready, .empty: break
      }
    }
  }
}

struct SelfWorkoutHeader: View {
  let store: SelfTrainStore
  let workout: SelfWorkout
  var focus: FocusState<UUID?>.Binding
  @State private var discard = false
  var body: some View {
    HStack {
      Button {
        store.showWorkout = false
      } label: {
        Image(systemName: "chevron.down").frame(width: 46, height: 46)
      }.accessibilityLabel(selfText("workout.collapse"))
      VStack(spacing: 3) {
        HStack(spacing: 5) {
          Text(store.ledger.title(workout)).font(.headline).lineLimit(1)
            .hidden().frame(minWidth: 24, minHeight: 30)
            .padding(.horizontal, 2)
            .overlay {
              TextField(
                selfText("workout.rename"),
                text: Binding(
                  get: { workout.name },
                  set: { value in
                    store.enqueue {
                      await store.update { $0.name = value.selfLimited(SelfStats.nameLimit()) }
                    }
                  }),
                prompt: Text(store.ledger.title(workout)).foregroundStyle(Color.MeetPR.textPrimary)
              )
              .focused(focus, equals: workout.id)
              .onSubmit {
                store.enqueue {
                  await store.update {
                    $0.name = $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                  }
                }
              }
              .textFieldStyle(.plain).multilineTextAlignment(.center).font(.headline)
            }
          Button {
            focus.wrappedValue = workout.id
          } label: {
            Image(systemName: "pencil").font(.caption)
              .foregroundStyle(Color.MeetPR.textMuted)
              .frame(width: 44, height: 44).contentShape(.rect).padding(-15)
          }
          .accessibilityLabel(selfText("workout.rename"))
        }
        SelfTimerLabel(workout: workout).font(.MeetPR.mono(size: 14, weight: .semibold))
          .foregroundStyle(Color.MeetPR.textSecondary)
      }.frame(maxWidth: .infinity)
      Button {
        discard = true
      } label: {
        Image(systemName: "ellipsis").frame(width: 46, height: 46)
      }.accessibilityLabel(selfText("workout.discard"))
    }.padding(.horizontal, 10).padding(.bottom, 14)
      .confirmationDialog(
        selfText("workout.discard"), isPresented: $discard, titleVisibility: .hidden
      ) {
        Button(
          selfText("workout.discard"), role: .destructive,
          action: { store.enqueue { await store.discard() } })
        Button(selfText("workout.cancel"), role: .cancel) {}
      }
  }
}

private struct SelfNote: View {
  let store: SelfTrainStore
  let move: SelfMove
  var focus: FocusState<UUID?>.Binding
  var body: some View {
    TextField(
      selfText("workout.note"),
      text: Binding(
        get: { move.note },
        set: { text in
          store.enqueue {
            await store.update { $0.changeMove(move.id) { $0.note = text.selfLimited(200) } }
          }
        }), axis: .vertical
    )
    .focused(focus, equals: move.id).textFieldStyle(.plain).font(.subheadline)
    .padding(.horizontal, 14).padding(.bottom, 9).background(Color.MeetPR.surfaceCard)
  }
}

private struct SelfExerciseTitle: View {
  let store: SelfTrainStore
  let move: SelfMove
  @Binding var cell: SelfCell?
  @State private var swipe = AllDaySwipeDelete.TapState.idle
  @State private var close = 0
  var body: some View {
    let label = store.ledger.label(move.id)
    let previous = store.latestMoves[move.id]
    Button {
      guard swipe == .idle else {
        close += 1
        return
      }
      cell = nil
      store.enqueue { await store.update { $0.expand(move.collapsed ? move.id : nil) } }
    } label: {
      VStack(alignment: .leading, spacing: 5) {
        HStack {
          Text(label).font(.MeetPR.body(size: 19, weight: .bold))
          if !move.working.isEmpty {
            Text(selfText("workout.sets", ["n": String(move.working.count)]))
              .font(.footnote.bold()).foregroundStyle(Color.MeetPR.goldText)
          }
          Image(systemName: move.collapsed ? "chevron.down" : "chevron.up").font(.caption)
        }
        Group {
          if move.collapsed && !move.checked.isEmpty {
            Text(SelfStats.summary(move.checked))
          } else if let (last, exercise) = previous {
            let date = SelfClock.date(last.day).formatted(.dateTime.month().day())
            Text(
              selfText("workout.last", ["date": date]) + "   " + SelfStats.summary(exercise.checked)
            )
          } else if move.collapsed {
            Text(selfText("workout.notLogged"))
          }
        }.font(.subheadline).foregroundStyle(Color.MeetPR.textSecondary)
      }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
        .background(Color.MeetPR.surfaceCard)
    }
    .modifier(
      AllDaySwipeDeleteModifier(
        enabled: true, rowID: move.id, tapState: $swipe, closeRequest: close,
        hint: nil,
        onDelete: {
          cell = nil
          store.enqueue {
            await store.update(undo: selfText("workout.removed", ["name": label])) {
              $0.exercises.removeAll { $0.id == move.id }
            }
          }
        }, actionTitle: selfText("workout.remove"))
    )
    .draggable(move.id.uuidString)
    .dropDestination(for: String.self) { items, _ in
      guard let raw = items.first, let id = UUID(uuidString: raw) else { return false }
      store.enqueue { await store.update { $0.move(id, to: move.id) } }
      return true
    }
    .clipShape(
      .rect(
        topLeadingRadius: 16, bottomLeadingRadius: move.collapsed ? 16 : 0,
        bottomTrailingRadius: move.collapsed ? 16 : 0, topTrailingRadius: 16)
    )
    .padding(.bottom, move.collapsed ? 12 : 0)
  }
}

private struct SelfExerciseFooter: View {
  let store: SelfTrainStore
  let move: SelfMove
  @Binding var cell: SelfCell?
  @Binding var history: SelfMove?
  var body: some View {
    HStack(spacing: 10) {
      Button {
        store.enqueue { cell = await store.addSet(move) }
      } label: {
        Text(selfText("workout.addSet")).frame(maxWidth: .infinity, minHeight: 44)
          .background(Color.MeetPR.surfaceKey, in: .rect(cornerRadius: 10))
      }.disabled(move.sets.count >= 50)
      Button {
        history = move
      } label: {
        Text(selfText("workout.history")).frame(maxWidth: .infinity, minHeight: 44)
          .background(Color.MeetPR.surfaceKey, in: .rect(cornerRadius: 10))
      }.disabled(store.latestMoves[move.id] == nil)
    }.font(.subheadline.bold()).padding(.horizontal, 14).padding(.top, 7).padding(.bottom, 12)
      .background(
        Color.MeetPR.surfaceCard, in: .rect(bottomLeadingRadius: 16, bottomTrailingRadius: 16)
      )
      .padding(.bottom, 12)
  }
}

private struct SelfExerciseHistory: View {
  let store: SelfTrainStore
  let id: UUID
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    NavigationStack {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 12) {
          ForEach(store.ledger.previous(id), id: \.0.id) { workout, move in
            Text(workout.day + (workout.coached ? " · " + selfText("history.coachTag") : ""))
            SelfHistoryMove(move: move, label: store.ledger.label(id))
          }
        }.padding()
      }.background(Color.MeetPR.bgBase).navigationTitle(store.ledger.label(id))
        .toolbar { Button(selfText("workout.complete")) { dismiss() } }
    }
  }
}
