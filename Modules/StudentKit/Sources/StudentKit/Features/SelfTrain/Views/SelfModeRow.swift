import DesignSystem
import Networking
import SwiftUI

struct SelfModeRow: View {
  @Environment(SelfTrainStore.self) private var store: SelfTrainStore?
  @State private var presented = false

  var body: some View {
    if let store, store.ledger.available {
      Button {
        store.cancelChatPush()
        presented = true
      } label: {
        HStack {
          Text(selfText("mode.rowTitle")).bold()
          Spacer()
          Text(store.ledger.mode.label).foregroundStyle(Color.MeetPR.textSecondary)
          Image(systemName: "chevron.right").font(.footnote)
        }
        .padding(.horizontal, 18).frame(minHeight: 60)
        .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 18))
      }
      .sheet(isPresented: $presented) {
        VStack(spacing: 10) {
          ForEach([SelfModeDTO.coached, .independent], id: \.rawValue) { mode in
            Button {
              presented = false
              if store.ledger.mode != mode { store.enqueue { await store.choose(mode) } }
            } label: {
              HStack {
                Text(mode.label).bold()
                Spacer()
                if store.ledger.mode == mode {
                  Image(systemName: "checkmark").foregroundStyle(Color.MeetPR.goldCTA)
                }
              }.padding(.horizontal, 18).frame(minHeight: 54)
                .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 14))
            }
          }
        }.buttonStyle(.plain).padding().presentationDetents([.height(176), .medium])
          .presentationDragIndicator(.visible).presentationBackground(Color.MeetPR.bgBase)
      }
    }
  }
}

extension SelfModeDTO {
  fileprivate var label: String { selfText(self == .coached ? "mode.nameCoach" : "mode.nameSelf") }
}

struct SelfTrainRecovery: View {
  let store: SelfTrainStore

  var body: some View {
    if store.ledger.available, store.ledger.everSelf == true {
      Button(SelfModeDTO.independent.label) {
        store.enqueue { await store.choose(.independent) }
      }
      .frame(minHeight: 44)
    }
  }
}

struct SelfChoice: View {
  let store: SelfTrainStore
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        MeetPRMark(height: 20).padding(.bottom, 8)
        Text(selfText("mode.question")).font(.MeetPR.display(size: 30)).padding(.bottom, 20)
        ForEach([SelfModeDTO.coached, .independent], id: \.rawValue) { mode in
          let coach = mode == .coached
          Button {
            store.enqueue { await store.choose(mode) }
          } label: {
            HStack(spacing: 16) {
              Image(systemName: coach ? "message" : "dumbbell")
                .font(.title2).foregroundStyle(Color.MeetPR.goldText)
                .frame(width: 54, height: 54).background(
                  Color.MeetPR.surfaceKey, in: .rect(cornerRadius: 16))
              VStack(alignment: .leading, spacing: 8) {
                Text(selfText(coach ? "mode.coach" : "mode.self")).font(.title3.bold())
                Text(selfText(coach ? "mode.coachHint" : "mode.selfHint"))
                  .font(.subheadline).foregroundStyle(Color.MeetPR.textSecondary)
              }.fixedSize(horizontal: false, vertical: true)
              Spacer(minLength: 0)
              Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }.padding(20).frame(maxWidth: .infinity, minHeight: 112)
              .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 18))
              .overlay { RoundedRectangle(cornerRadius: 18).stroke(Color.MeetPR.borderDefault) }
          }
        }
      }.padding(.horizontal, 20).padding(.top, 92)
    }.foregroundStyle(Color.MeetPR.textPrimary).background(Color.MeetPR.bgBase)
  }
}
