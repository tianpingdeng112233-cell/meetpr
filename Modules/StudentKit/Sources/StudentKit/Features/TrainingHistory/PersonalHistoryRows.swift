import ChatUI
import CoreModels
import DesignSystem
import SwiftUI

/// After a binding ends there may be no current plan tree. The records and
/// their video identities still belong to the student.
struct PersonalHistoryRows: View {
  let logs: [StudentSetLog]
  let added: [StudentAddedSetLog]
  let catalog: [Exercise]
  var previewExercises: [StudentPlanExercise] = []

  var body: some View {
    let plannedDays = Dictionary(grouping: logs) { $0.loggedDay() }
    let addedDays = Dictionary(grouping: added) {
      StudentSetLog.gymDay(
        of: StudentSetLog.resolvedLoggedAt(serverLoggedAt: $0.loggedAt, loggedDate: $0.loggedDate),
        calendar: .current)
    }
    ForEach(Set(plannedDays.keys).union(addedDays.keys).sorted(by: >), id: \.self) { date in
      VStack(alignment: .leading, spacing: MeetPRSpacing.space2) {
        Text(date.formatted(date: .abbreviated, time: .omitted)).font(.headline)
        let groups = Dictionary(grouping: plannedDays[date] ?? [], by: \.planExerciseID)
        ForEach(groups.keys.sorted { $0.uuidString < $1.uuidString }, id: \.self) { id in
          let sets = (groups[id] ?? []).sorted { $0.setIndex < $1.setIndex }
          let exercise =
            catalog.first { $0.id == sets.first?.exerciseID }
            ?? previewExercises.first { $0.id == id }?.exercise
          let name = exercise.map {
            StudentExerciseName.display($0)
          }
          VStack(alignment: .leading, spacing: MeetPRSpacing.sm) {
            if let name { Text(name).font(.subheadline.bold()) }
            let plan = previewExercises.first { $0.id == id }
            ForEach(sets) { log in
              HistorySetRow(
                label: HistoryEntriesView.setLabel(forZeroBasedIndex: log.setIndex),
                result: StudentFormatting.result(
                  weightKg: log.weightKg, reps: log.reps, rpe: log.rpe, actualRIR: log.actualRIR,
                  setType: log.setType(in: plan)),
                completed: log.completed, setLogID: log.id, setIndex: log.setIndex,
                badge: VideoBadgeInfo(
                  exerciseName: name,
                  weightKg: log.weightKg.map { NSDecimalNumber(decimal: $0).doubleValue },
                  reps: log.reps,
                  setType: log.setType(in: plan),
                  rpe: log.rpe.map { NSDecimalNumber(decimal: $0).doubleValue },
                  setOrdinal: log.setIndex + 1))
            }
          }
          .modifier(CompletedVideoHitRouting())
        }
        StudentAddedHistoryRows(logs: addedDays[date] ?? [], catalog: catalog)
      }
      .padding(MeetPRSpacing.space4)
      .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: MeetPRRadius.card))
    }
  }
}
