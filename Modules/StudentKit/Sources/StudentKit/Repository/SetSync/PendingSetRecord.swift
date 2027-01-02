import CoreModels
import Foundation

struct ConfirmedSetVideoRemoval: Equatable, Sendable {
  let setID: UUID
  let videoID: UUID
}

struct PendingSetRecord: Codable, Equatable, Sendable, Identifiable {
  let id: UUID
  let studentID: UUID
  let dayID: UUID
  let trainingDate: Date
  var draft: TodayWorkoutSetRowDraft
  let recordedAt: Date
  var loggedDate: String
  // Retain the original coding key for already persisted refusals.
  var videoRemovalError: String?
  var restoredAfterRefusal: Bool?
  var confirmedVideoID: UUID?
  var deleting = false
  var rejected = false
  var synced = false
  var confirmed = false
  var fallbackSetIndex: Int?
  // Optional for compatibility with queue files written before draft persistence.
  var draftOnly: Bool?
  // A makeup on a settled day must not redirect the next launch to that plan.
  var isMakeup: Bool?
  var holdsPlanSelection: Bool { isPending && isMakeup != true }

  var isPending: Bool { !synced && draftOnly != true && videoRemovalError == nil }

  func supersededByFill(_ filled: Bool) -> Bool {
    filled && synced && !deleting && !draft.completed && !draft.failed
  }

  var plannedLog: StudentSetLog {
    TodayWorkoutViewModel.makeLog(
      from: draft, studentID: studentID, completed: draft.completed,
      failed: draft.failed, loggedAt: recordedAt, loggedDate: loggedDate,
      queuedReps: draft.actualReps)
  }
}

extension PendingSetRecord {
  fileprivate func overlayIndex(in result: inout [TodayWorkoutSetRowDraft]) -> Int? {
    if self.fallbackSetIndex != nil, let loggedID = self.draft.loggedSetID,
      result.contains(where: { $0.isStudentAdded && $0.loggedSetID == loggedID })
    {
      // A cached plan can still contain the deleted slot after its added log
      // arrives. Replace that slot with the server row before applying the receipt.
      result.removeAll {
        !$0.isStudentAdded
          && ($0.id == self.draft.id
            || ($0.planExerciseID == self.draft.planExerciseID
              && $0.prescribed.setIndex == self.draft.prescribed.setIndex))
      }
    }
    return result.firstIndex {
      ($0.loggedSetID != nil && $0.loggedSetID == self.draft.loggedSetID)
        || $0.id == self.draft.id
        || ($0.planExerciseID == self.draft.planExerciseID
          && $0.prescribed.setIndex == self.draft.prescribed.setIndex
          && $0.isStudentAdded == self.draft.isStudentAdded)
    }
  }

  fileprivate func applyRemoval(at index: Int?, to rows: inout [TodayWorkoutSetRowDraft]) {
    if videoRemovalError != nil || restoredAfterRefusal == true {
      // The server kept this set. Prefer the canonical row or a newer local edit.
      if index == nil { rows.append(draft) }
    } else if let index {
      rows.remove(at: index)
    }
  }

  func afterPresentingRefusal(in records: [PendingSetRecord]) -> [PendingSetRecord] {
    var next = records.filter { $0.id != id }
    guard confirmedVideoID == nil, !next.contains(where: { $0.sameSlot(as: self) }) else {
      return next
    }
    // Keep a non-pending receipt until the server row is visible. Cold start
    // may have consumed the notice before a cached day could be loaded.
    var receipt = self
    receipt.videoRemovalError = nil
    receipt.restoredAfterRefusal = true
    receipt.synced = true
    receipt.deleting = false
    next.append(receipt)
    return next
  }

  func sameSlot(as other: PendingSetRecord) -> Bool {
    dayID == other.dayID
      && (draft.id == other.draft.id
        || (draft.loggedSetID != nil && draft.loggedSetID == other.draft.loggedSetID)
        || (draft.planExerciseID == other.draft.planExerciseID
          && draft.prescribed.setIndex == other.draft.prescribed.setIndex))
  }
}

enum SetSyncReceipt: Sendable {
  case planned(StudentSetLog)
  case added(StudentAddedSetLog)
  case deleted
}

/// Last local operation wins, including cancellation and deletion. Matching a
/// stable slot also works when a refreshed snapshot has new editor identities.
func overlayPendingSets(
  _ drafts: [TodayWorkoutSetRowDraft], dayID: UUID, records: [PendingSetRecord]
) -> [TodayWorkoutSetRowDraft] {
  var result = drafts
  for record in records where record.dayID == dayID && !record.confirmed {
    // Consent identifies one canonical set and video. A later set may reuse the slot.
    if record.confirmedVideoID != nil {
      if record.synced { result.removeAll { $0.loggedSetID == record.draft.loggedSetID } }
      continue
    }
    let index = record.overlayIndex(in: &result)
    if let index, result[index].isPlanOnlyFill, record.supersededByFill(true) {
      // "Mark all done" saved these numbers; a silent finish saved the prescription.
      // Keep the receipt until the real log arrives, but never its unfinished state.
      if result[index].filledBy == "hold" {
        result[index].actualWeight = record.draft.actualWeight
        result[index].actualReps = result[index].prescribed.keptReps(record.draft.actualReps)
        result[index].actualRPE = record.draft.actualRPE
        result[index].actualRIR = record.draft.actualRIR
      }
      continue
    }
    if record.deleting || record.restoredAfterRefusal == true {
      record.applyRemoval(at: index, to: &result)
    } else if let index, record.draftOnly == true {
      result[index] = record.draft.projectingFailure(in: result)
    } else if let index {
      // Prescriptions belong to the server; only local execution fields overlay them.
      result[index].isWarmup = record.draft.isWarmup
      result[index].allDayOriginalWeight = record.draft.allDayOriginalWeight
      result[index].actualWeight = record.draft.actualWeight
      result[index].actualReps = result[index].prescribed.restoredReps(
        record.draft.actualReps, recorded: record.draft.completed || record.draft.failed)
      result[index].actualRPE = record.draft.actualRPE
      result[index].actualRIR = record.draft.actualRIR
      result[index].completed = record.draft.completed
      result[index].failed = record.draft.failed
      result[index].assumed = record.draft.assumed
      result[index].filledBy = record.draft.filledBy
      result[index].recordedAt = record.draft.recordedAt
      result[index].loggedDate = record.loggedDate
      result[index].loggedSetID = record.draft.loggedSetID ?? result[index].loggedSetID
      if let slot = record.fallbackSetIndex { result[index].useAddedSlot(slot, dayID: dayID) }
    } else {
      var draft = record.draft.projectingFailure(in: result)
      if let index = record.fallbackSetIndex {
        draft.useAddedSlot(index, dayID: dayID)
      }
      result.append(draft)
    }
  }
  return result
}

enum SetSyncFailure: Error {
  case rejected
  case videoRemovalRefused(String)
  case convertToAdded(Int)
}

extension TodayWorkoutSetRowDraft {
  /// Older versions persisted extra rows as working sets. Only adapt the visible copy.
  fileprivate func projectingFailure(in rows: [Self]) -> Self {
    guard isExtra, !isWarmup, !isStudentAdded else { return self }
    let sets = rows.filter {
      $0.planExerciseID == planExerciseID && !$0.isExtra && !$0.isWarmup
    }.map(\.prescribed)
    let type = SetType.resolved(
      at: prescribed.setIndex, in: sets, toFailure: prescribed.isFailure)
    guard type.isFailure else { return self }
    var row = self
    row.prescribed = PrescribedSet(
      id: prescribed.id, setIndex: prescribed.setIndex, setType: type)
    row.actualReps = row.prescribed.restoredReps(actualReps, recorded: completed || failed)
    return row
  }

  mutating func useAddedSlot(_ index: Int, dayID: UUID) {
    studentAddedDayID = dayID
    let old = prescribed
    prescribed = PrescribedSet(
      id: old.id, setIndex: index, setType: old.setType, weightKg: old.weightKg,
      intensity: old.intensity,
      percentageAnchor: old.percentageAnchor, loadMode: old.loadMode, reps: old.reps,
      repsMax: old.repsMax, restSeconds: old.restSeconds, coachNote: old.coachNote)
  }
}

extension SetSyncQueue {
  var pendingSetCount: Int {
    var slots: [PendingSetRecord] = []
    for record in records
    where record.isPending && !slots.contains(where: { $0.sameSlot(as: record) }) {
      slots.append(record)
    }
    return slots.count
  }
}

extension SetSyncQueue {
  func storeDraft(dayID: UUID, trainingDate: Date, draft: TodayWorkoutSetRowDraft) throws {
    guard !draft.hasSavedRecord else { return }
    try storeDrafts(dayID: dayID, trainingDate: trainingDate, drafts: [draft])
  }

  var pendingCount: Int { records.count(where: \.isPending) }

  func pendingCount(dayID: UUID) -> Int {
    records.count { $0.dayID == dayID && $0.isPending }
  }

  func hasRejected(dayID: UUID) -> Bool {
    records.contains { $0.dayID == dayID && $0.isPending && $0.rejected }
  }
}
