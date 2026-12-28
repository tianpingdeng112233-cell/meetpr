import DesignSystem
import SwiftUI

struct UpdateNotesCard: View {
  let pages: [UpdateNote]
  let done: () -> Void
  @State private var selection: Int? = 0
  @Environment(\.accessibilityReduceMotion) private var calm
  @AccessibilityFocusState private var focused: Int?
  private var index: Int { selection ?? 0 }

  var body: some View {
    ZStack {
      Color.black.opacity(0.42).ignoresSafeArea().accessibilityHidden(true)
      VStack(spacing: 0) {
        ViewThatFits(in: .vertical) {
          content().fixedSize(horizontal: false, vertical: true)
          ScrollViewReader { reader in
            ScrollView {
              content().id("page")
            }
            .scrollBounceBehavior(.basedOnSize, axes: .vertical)
            // Large type scrolls. The next page starts at its title.
            .onChange(of: index) { reader.scrollTo("page", anchor: .top) }
          }
        }
        .clipped()
        if pages.count > 1 {
          HStack(spacing: 7) {
            ForEach(pages.indices, id: \.self) { position in
              Capsule()
                .fill(position == index ? Color.MeetPR.gold500 : Color.MeetPR.borderStrong)
                .frame(width: position == index ? 20 : 7, height: 7)
            }
          }
          .padding(.top, 12).padding(.bottom, 14)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(
            StudentStrings.replacing(.updatePage, values: [String(index + 1), String(pages.count)])
          )
          .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: move(to: index + 1)
            case .decrement: move(to: index - 1)
            @unknown default: break
            }
          }
        }
        UpdateNotesButton(last: index == pages.count - 1) {
          if index == pages.count - 1 { done() } else { move(to: index + 1) }
        }
        .padding(.horizontal, 20)
        .padding(.top, pages.count == 1 ? 12 : 0)
        .layoutPriority(1)
      }
      .padding(.bottom, 20)
      .frame(maxWidth: 334)
      .foregroundStyle(Color.MeetPR.textPrimary)
      .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 24))
      .clipShape(.rect(cornerRadius: 24))
      .padding(12)
      .accessibilityElement(children: .contain)
      .accessibilityAddTraits(.isModal)
      .onChange(of: index, initial: true) { _, newValue in focused = newValue }
    }
  }

  private func content() -> some View {
    VStack(spacing: 8) {
      Text(StudentStrings.localized(.updateEye))
        .font(.footnote.weight(.semibold)).foregroundStyle(Color.MeetPR.goldText)
        .padding(.top, 16)
      ScrollView(.horizontal) {
        HStack(alignment: .top, spacing: 0) {
          ForEach(pages.indices, id: \.self) { position in
            let page = pages[position]
            VStack(spacing: 12) {
              Text(page.title).font(.MeetPR.body(size: MeetPRFontMetrics.size17, weight: .bold))
                .fixedSize(horizontal: false, vertical: true)
              UpdatePreview(demo: page.demo, playing: index == position && !calm)
              Text(page.caption).font(.subheadline)
                .lineSpacing(4).foregroundStyle(Color.MeetPR.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .containerRelativeFrame(.horizontal)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(page.title + "\n" + page.caption)
            .accessibilityHidden(index != position)
            .accessibilityFocused($focused, equals: position)
            .id(position)
          }
        }
        .scrollTargetLayout()
      }
      .scrollIndicators(.hidden)
      .scrollTargetBehavior(.paging)
      .scrollPosition(id: $selection)
      .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }
  }

  private func move(to target: Int) {
    guard pages.indices.contains(target) else { return }
    withAnimation(calm ? nil : .timingCurve(0.22, 0.8, 0.3, 1, duration: 0.34)) {
      selection = target
    }
  }
}

struct UpdateNotesButton: View {
  let last: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(last ? StudentStrings.acknowledge : StudentStrings.localized(.updateNext))
        .font(.MeetPR.body(size: MeetPRFontMetrics.size17, weight: .bold))
        .foregroundStyle(Color.MeetPR.ctaText)
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: 50)
        .background(Color.MeetPR.ctaBackground, in: .capsule)
    }
    .buttonStyle(PressScaleButtonStyle())
  }
}
