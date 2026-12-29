#if MEETPR_VBT
  import CoreModels
  import SwiftUI

  struct BarSpeedRefresh: ViewModifier {
    @Binding var replay: BarSpeedReplay?
    let key: String
    var current: BarSpeedSet?
    let load: @MainActor () async -> BarSpeedReplay?
    @Environment(\.scenePhase) private var phase
    @State private var revision = 0

    func body(content: Content) -> some View {
      content
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
          revision += 1
        }
        .onChange(of: phase) { _, next in if next == .active { revision += 1 } }
        .onChange(of: current) { _, _ in revision += 1 }
        .task(id: "\(key)-\(revision)") {
          let result = await load()
          if !Task.isCancelled { replay = result }
        }
    }
  }
#endif

#if MEETPR_VBT
  extension VideoAttachmentSection {
    func speedRefresh(for record: VideoAttachment, replay: Binding<BarSpeedReplay?>)
      -> BarSpeedRefresh
    {
      BarSpeedRefresh(
        replay: replay, key: "\(record.id)-\(record.durationSeconds)-\(playbackLoadRevision)",
        current: speedSet
      ) {
        await videoViewModel.manager.barSpeedReplay(
          record, current: speedSet.map(BarSpeedCurrentSet.init))
      }
    }
  }
#endif
