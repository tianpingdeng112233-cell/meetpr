import CoreModels
import DesignSystem
import SwiftUI

private enum MeetDestination: Hashable {
  case detail(UUID)
  case create
  case edit(MeetResultDetail)
}

private struct MeetArchive {
  let id: UUID
  let medal = Bool.random() ? "medal-ridges" : "medal-laurel"
}

struct MeetResultsFlow: View {
  let entry: MeetFlowEntry
  let store: MeetResultStore
  @State private var showsTargetEditor = false
  let onFinish: () -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var path: [MeetDestination] = []
  @State private var archive: MeetArchive?

  var body: some View {
    NavigationStack(path: $path) {
      Group {
        if let archive, let detail = store.savedDetails[archive.id] {
          MeetArchivePage(
            detail: detail, medal: archive.medal, viewDetails: { path.append(.detail(archive.id)) },
            done: onFinish)
        } else {
          switch entry {
          case .list:
            MeetResultsPage(
              list: store.list, showsTargetEditor: $showsTargetEditor,
              add: { path.append(.create) },
              open: { path.append(.detail($0)) })
          case .target(let target):
            MeetResultForm(store: store, target: target, detail: nil, onSaved: created)
          }
        }
      }
      .toolbar {
        if archive == nil {
          ToolbarItem(placement: .cancellationAction) {
            Button(meetText(.close)) { dismiss() }.disabled(store.isSaving)
          }
        }
      }
      .navigationDestination(for: MeetDestination.self) { destination in
        switch destination {
        case .detail(let id):
          MeetDetailLoader(
            id: id, store: store,
            saved: store.savedDetails[id]
          ) {
            path.append(.edit($0))
          }
        case .create:
          MeetResultForm(store: store, target: nil, detail: nil, onSaved: created)
        case .edit(let detail):
          MeetResultForm(store: store, target: nil, detail: detail) { _ in
            if !path.isEmpty { path.removeLast() }
          }
        }
      }
    }
    .sheet(isPresented: $showsTargetEditor) { TargetMeetEditorSheet(store: store) }
    .tint(Color.MeetPR.goldText)
  }

  private func created(_ detail: MeetResultDetail) {
    archive = MeetArchive(id: detail.summary.id)
    path = []
  }
}

private struct MeetDetailLoader: View {
  let id: UUID
  let store: MeetResultStore
  let saved: MeetResultDetail?
  let edit: (MeetResultDetail) -> Void
  @State private var detail: MeetResultDetail?
  @State private var failed = false
  @State private var retry = 0

  var body: some View {
    Group {
      if let detail = detail ?? saved {
        MeetDetailPage(detail: detail) { edit(detail) }
      } else if failed {
        VStack {
          Text(meetText(.loadError))
          Button(meetText(.retry)) { retry += 1 }
        }
      } else {
        ProgressView()
      }
    }
    .task(id: [retry, store.revision]) {
      failed = false
      detail = saved
      do {
        let fresh = try await store.repository?.meetResult(id: id)
        if !Task.isCancelled { detail = fresh }
      } catch { failed = !Task.isCancelled }
    }
  }
}

struct MeetResultsPage: View {
  let list: MeetResultList?
  @Binding var showsTargetEditor: Bool
  let add: () -> Void
  let open: (UUID) -> Void

  var body: some View {
    let best = list?.best
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        VStack(alignment: .leading, spacing: 10) {
          HStack {
            Text(meetText(.bestTotal)).font(.caption.bold())
            Spacer()
            if let points = MeetStyle.gl(best?.glPoints) {
              Text(points).font(.subheadline.monospacedDigit())
            }
          }
          MeetTotalNumber(value: best?.totalKg)
          if let best {
            MeetLiftLine(summary: best)
            Text(best.meetDate + " · " + best.name).font(.caption)
          }
          Button {
            showsTargetEditor = true
          } label: {
            Label(meetText(.nextMeet), systemImage: "flag").font(.subheadline.bold())
          }
        }
        .padding().background(MeetStyle.warm, in: .rect(cornerRadius: 20))
        MeetTrendCard(meets: list?.items ?? [], open: open)
        HStack {
          Text(meetText(.all, String(list?.items.count ?? 0))).font(.headline)
          Spacer()
          Button(action: add) {
            Label(meetText(.add), systemImage: "plus").font(.subheadline.bold())
              .padding(.horizontal, 12).padding(.vertical, 8).background(
                Color.MeetPR.goldSoft, in: .capsule)
          }
        }
        ForEach(list?.items ?? []) { result in
          Button {
            open(result.id)
          } label: {
            HStack(alignment: .top, spacing: 8) {
              if let place = result.place { MeetPlaceBadge(place: place) }
              VStack(alignment: .leading, spacing: 5) {
                HStack {
                  Text(result.name).font(.headline)
                  if result.id == best?.id {
                    Text("PR").font(.caption2.bold()).padding(3).foregroundStyle(
                      Color.MeetPR.goldText
                    )
                    .overlay { Capsule().strokeBorder(Color.MeetPR.gold500) }
                  }
                }
                Text(result.meetDate + " · " + result.federation + " " + result.weightClass).font(
                  .caption)
                Text(
                  LiftFamily.allCases.map { MeetStyle.kg(result.best($0), missing: "×") }.joined(
                    separator: " / ")
                    + (MeetStyle.gl(result.glPoints).map { " · " + $0 } ?? "")
                ).font(.caption.monospacedDigit())
              }
              Spacer()
              Text(MeetStyle.kg(result.totalKg)).font(.headline.monospacedDigit())
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding()
            .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 14))
          }.buttonStyle(.plain)
        }
      }.padding()
    }.background(Color.MeetPR.bgBase).navigationTitle(meetText(.mine))
  }
}

struct MeetResultHost: ViewModifier {
  @Bindable var store: MeetResultStore
  let finish: () -> Void

  func body(content: Content) -> some View {
    #if os(iOS)
      content.fullScreenCover(item: $store.entry, content: flow)
    #else
      content.sheet(item: $store.entry, content: flow)
    #endif
  }

  private func flow(_ entry: MeetFlowEntry) -> some View {
    MeetResultsFlow(
      entry: entry, store: store,
      onFinish: {
        store.returnToGrowthHome = true
        store.entry = nil
        finish()
      })
  }
}
