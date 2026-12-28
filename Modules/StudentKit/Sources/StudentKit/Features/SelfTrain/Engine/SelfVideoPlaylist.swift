import Foundation

struct SelfVideoPlaylist: Identifiable, Sendable {
  struct Clip: Identifiable, Sendable {
    let id: UUID
    let asset: String
    let title: String
  }

  let id: UUID
  private let clips: [Clip]
  private var index: Int

  init?(_ workout: SelfWorkout, selected: UUID) {
    id = selected
    clips = workout.exercises.flatMap { move in
      move.sets.compactMap { row -> Clip? in
        guard let asset = row.videoAssetID else { return nil }
        let effort = row.rpe.map { " · RPE " + selfNumber($0) } ?? ""
        return Clip(id: row.id, asset: asset, title: move.setTitle(row) + effort)
      }
    }
    guard let start = clips.firstIndex(where: { $0.id == selected }) else { return nil }
    index = start
  }

  var current: Clip { clips[index] }
  var page: String? { clips.count > 1 ? "\(index + 1)/\(clips.count)" : nil }
  func destination(_ offset: Int) -> String? {
    let target = index + offset
    guard clips.indices.contains(target) else { return nil }
    return selfText("video.watch") + " · \(target + 1)/\(clips.count) · " + clips[target].title
  }

  mutating func step(_ offset: Int) {
    if clips.indices.contains(index + offset) { index += offset }
  }
}

extension SelfMove {
  func setTitle(_ row: SelfSet) -> String {
    row.warmup ? selfText("workout.warmupSet") : selfText("workout.setN", ["n": number(row)])
  }

  func watchLabel(_ row: SelfSet) -> String {
    selfText("video.watch") + " · " + setTitle(row)
  }
}
