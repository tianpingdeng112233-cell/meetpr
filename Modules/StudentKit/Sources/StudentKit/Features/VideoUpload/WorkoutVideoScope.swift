import CoreModels
import Foundation

/// The day on a legacy attachment may actually be its recording timestamp.
/// Persist row identities with completion so a cold launch needs no mounted view.
struct WorkoutVideoScope: Codable, Equatable, Sendable {
  struct Row: Codable, Equatable, Sendable {
    let draftID: UUID
    let slot: VideoAttachment.SetSlot?
    var setID: UUID?

    init(id: UUID, slot: VideoAttachment.SetSlot?) {
      draftID = id
      setID = id
      self.slot = slot
    }

    init(_ draft: TodayWorkoutSetRowDraft) {
      draftID = draft.id
      slot = draft.pendingVideoSlot
      setID = draft.loggedSetID
    }

  }

  /// Build once per snapshot, including a pass over retained superseded clips.
  struct Index {
    private var sets: [UUID: VideoAttachment] = [:]
    private var drafts: [UUID: VideoAttachment] = [:]
    private var slots: [VideoAttachment.SetSlot: VideoAttachment] = [:]

    init(_ records: [VideoAttachment], date: Date) {
      for record in records {
        if let draftID = record.pendingDraftID {
          guard record.trainingDate == date else { continue }
          if drafts[draftID]?.recordedAt ?? .distantPast < record.recordedAt {
            drafts[draftID] = record
          }
          if let slot = record.pendingSetSlot,
            slots[slot]?.recordedAt ?? .distantPast < record.recordedAt
          {
            slots[slot] = record
          }
        } else if sets[record.setLogID]?.recordedAt ?? .distantPast < record.recordedAt {
          sets[record.setLogID] = record
        }
      }
    }

    func attachment(for row: Row) -> VideoAttachment? {
      let draft = drafts[row.draftID]
      if let slot = row.slot, let pending = slots[slot],
        pending.recordedAt > (draft?.recordedAt ?? .distantPast)
      {
        return pending
      }
      return draft ?? row.setID.flatMap { sets[$0] }
    }
  }

  var rows: [Row]

  init(drafts: [TodayWorkoutSetRowDraft]) {
    rows = drafts.map(Row.init)
  }

  @MainActor init(day: StudentPlanDay, logs: StudentWorkoutLogs, records: [PendingSetRecord]) {
    let planned = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: logs.planned)
    let drafts = overlayPendingSets(planned, dayID: day.id, records: records)
    rows = drafts.map(Row.init)
    rows += logs.added.filter { $0.planDayID == day.id }.map { Row(id: $0.id, slot: nil) }
  }

  mutating func bind(_ draft: TodayWorkoutSetRowDraft, to setID: UUID) {
    if let index = rows.firstIndex(where: {
      $0.draftID == draft.id || ($0.slot != nil && $0.slot == draft.pendingVideoSlot)
    }) {
      rows[index].setID = setID
    } else {
      var row = Row(draft)
      row.setID = setID
      rows.append(row)
    }
  }

  func current(in records: [VideoAttachment], date: Date) -> [VideoAttachment] {
    var seen = Set<UUID>()
    let index = Index(records, date: date)
    var current = rows.compactMap { index.attachment(for: $0) }
      .filter { seen.insert($0.id).inserted }
    if !rows.contains(where: { $0.setID != nil }) {
      // No canonical identity yet. Preserve the pre-binding date guard.
      current += records.filter { $0.pendingDraftID == nil && $0.trainingDate == date }
    }
    return current
  }

  func includes(_ selection: VideoSelectionScope, date: Date) -> Bool {
    if let id = selection.setLogID, rows.contains(where: { $0.setID != nil }) {
      return rows.contains { $0.setID == id }
    }
    return selection.trainingDate == nil || selection.trainingDate == date
  }
}
