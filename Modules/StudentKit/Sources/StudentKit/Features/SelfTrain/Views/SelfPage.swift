import CoreModels
import DesignSystem
import SwiftUI

private struct SelfPageNavigation: ViewModifier {
  @Environment(SelfTrainStore.self) private var store: SelfTrainStore?
  let presented: Bool

  func body(content: Content) -> some View {
    content.onChange(of: presented) { store?.cancelChatPush() }
  }
}

extension View {
  @ViewBuilder func selfPage<Page: View>(
    presented: Binding<Bool>, @ViewBuilder content: @escaping () -> Page
  ) -> some View {
    #if os(iOS)
      fullScreenCover(isPresented: presented, content: content)
        .modifier(SelfPageNavigation(presented: presented.wrappedValue))
    #else
      sheet(isPresented: presented, content: content)
        .modifier(SelfPageNavigation(presented: presented.wrappedValue))
    #endif
  }

  @ViewBuilder func selfPage<Item: Identifiable, Page: View>(
    item: Binding<Item?>, @ViewBuilder content: @escaping (Item) -> Page
  ) -> some View {
    #if os(iOS)
      fullScreenCover(item: item, content: content)
        .modifier(SelfPageNavigation(presented: item.wrappedValue != nil))
    #else
      sheet(item: item, content: content)
        .modifier(SelfPageNavigation(presented: item.wrappedValue != nil))
    #endif
  }

  func selfPanel() -> some View {
    frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 16))
  }

  @ViewBuilder func selfHideBar() -> some View {
    #if os(iOS)
      toolbar(.hidden, for: .navigationBar)
    #else
      self
    #endif
  }
}

struct SelfPageHeader: View {
  @Environment(\.dismiss) private var dismiss
  let title: String
  var subtitle: String?
  var help: SelfHelp?

  var body: some View {
    HStack(spacing: 6) {
      Button {
        dismiss()
      } label: {
        Image(systemName: "chevron.left").font(.body)
          .frame(width: 44, height: 44).background(Color.MeetPR.surfaceCard, in: .circle)
      }.accessibilityLabel(selfText("history.close"))
      Spacer(minLength: 0)
      VStack(spacing: 2) {
        HStack(spacing: 0) {
          Text(title).font(.headline).multilineTextAlignment(.center)
          if let help { SelfHelpButton(topic: help) }
        }
        if let subtitle {
          Text(subtitle).font(.caption).foregroundStyle(Color.MeetPR.textSecondary)
        }
      }
      Spacer(minLength: 0)
      Color.clear.frame(width: 44, height: 1)
    }.padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 12)
      .buttonStyle(.plain)
  }
}

struct SelfEmpty: View {
  let title: String
  var symbol = "calendar"
  var action: String?
  var perform: (() -> Void)?
  var body: some View {
    VStack(spacing: 14) {
      Image(systemName: symbol).font(.title2).foregroundStyle(Color.MeetPR.goldText)
        .frame(width: 64, height: 64).background(Color.MeetPR.selfAction, in: .circle)
      Text(title).font(.headline).multilineTextAlignment(.center)
      if let action {
        Button {
          perform?()
        } label: {
          Text(action).bold().padding(.horizontal, 26).frame(minWidth: 176, minHeight: 50)
            .selfAction()
        }.disabled(perform == nil)
      }
    }.padding(.vertical, 28).frame(maxWidth: .infinity).selfPanel()
  }
}

struct SelfFlexibleRow<Content: View>: View {
  @Environment(\.dynamicTypeSize) private var size
  var spacing: CGFloat = 8
  @ViewBuilder var content: () -> Content
  var body: some View {
    let layout =
      size.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
      : AnyLayout(HStackLayout(spacing: spacing))
    layout { content() }
  }
}

extension LiftFamily {
  var selfLabel: String { selfText("dayName." + rawValue) }
}
