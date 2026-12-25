import DesignSystem
import SwiftUI

private enum ReplayColor {
  static let bar = Color(red: 18 / 255, green: 21 / 255, blue: 28 / 255)
  static let delivered = Color(red: 74 / 255, green: 222 / 255, blue: 128 / 255)
  static let warning = Color(red: 1, green: 138 / 255, blue: 122 / 255)
  static let destructive = Color(red: 220 / 255, green: 38 / 255, blue: 38 / 255)
}

struct VideoReplayPanel<Stage: View>: View {
  let content: VideoReplayContent
  let attachmentID: UUID
  let canEdit: @MainActor () -> Bool
  let busy: Bool
  @Binding var confirmation: UUID?
  let pause: () -> Void
  let replace: () -> Void
  let retry: () -> Void
  let delete: (UUID) -> Void
  @ViewBuilder let stage: () -> Stage

  private var confirming: Bool { canEdit() && confirmation == attachmentID }

  var body: some View {
    ZStack {
      VStack(spacing: 0) {
        stage()
        VideoReplayBar(content: content, canEdit: canEdit()) { action in
          guard !busy, canEdit() else { return }
          pause()
          switch action {
          case .retry: retry()
          case .replace: replace()
          case .delete: confirmation = attachmentID
          }
        }
        .disabled(busy)
      }
      .foregroundStyle(.white)
      .background(Color.black.ignoresSafeArea())
      .allowsHitTesting(!confirming)
      .accessibilityHidden(confirming)
      if confirming {
        VideoReplayDeletion(
          delivered: content.delivered, cancel: { confirmation = nil },
          confirm: {
            guard confirmation == attachmentID else { return }
            confirmation = nil
            guard canEdit(), !busy else { return }
            delete(attachmentID)
          })
      }
    }
    .onChange(of: attachmentID) { confirmation = nil }
    .onChange(of: canEdit()) { confirmation = nil }
    .onChange(of: content.actions) { _, _ in
      AccessibilityNotification.Announcement(content.title).post()
    }
    .onChange(of: content.delivered) { _, delivered in
      if delivered { AccessibilityNotification.Announcement(content.title).post() }
    }
    .buttonStyle(.plain)
  }
}

struct VideoReplayBar: View {
  let content: VideoReplayContent
  let canEdit: Bool
  let action: (VideoReplayContent.Action) -> Void

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 8) {
        VideoReplayStatus(content: content)
        Spacer(minLength: 0)
        controls()
      }
      VStack(alignment: .leading, spacing: 8) {
        VideoReplayStatus(content: content)
        controls().frame(maxWidth: .infinity, alignment: .trailing)
      }
    }
    .padding(.leading, 18)
    .padding(.trailing, 8)
    .padding(.top, 12)
    .padding(.bottom, 16)
    .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
    .background(ReplayColor.bar.ignoresSafeArea(edges: .bottom))
    .overlay(alignment: .top) { Color.white.opacity(0.08).frame(height: 1) }
  }

  @ViewBuilder private func controls() -> some View {
    if canEdit {
      HStack(spacing: 0) {
        ForEach(content.actions, id: \.self) { item in
          Button {
            action(item)
          } label: {
            switch item {
            case .retry:
              HStack(spacing: 7) {
                Image(systemName: "arrow.clockwise")
                Text(StudentStrings.localized(.videoAttachmentV3Controls009))
              }
              .font(.callout.bold())
              .foregroundStyle(ReplayColor.bar)
              .padding(.horizontal, 18)
              .frame(minHeight: 46)
              .background(.white, in: .capsule)
              .padding(.trailing, 4)
            case .replace, .delete:
              VStack(spacing: 5) {
                Image(systemName: item == .delete ? "trash" : "photo").font(.title3)
                Text(
                  StudentStrings.localized(
                    item == .delete ? .videoAttachmentV3Controls005 : .videoAttachmentV3Controls004)
                )
                .font(.footnote)
              }
              .foregroundStyle(item == .delete ? ReplayColor.warning : Color.white.opacity(0.9))
              .frame(minWidth: 60, minHeight: 56)
              .contentShape(.rect)
            }
          }
          .accessibilityIdentifier("videoReplay.\(item)")
        }
      }
    }
  }
}

private struct VideoReplayStatus: View {
  let content: VideoReplayContent

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 7) {
        if content.delivered {
          Image(systemName: "checkmark").accessibilityHidden(true)
        } else if content.actions.contains(.retry) {
          Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
        }
        Text(content.title)
      }
      .font(.callout.weight(.semibold))
      .foregroundStyle(
        content.delivered
          ? ReplayColor.delivered
          : content.actions.contains(.retry) ? ReplayColor.warning : Color.white)
      if content.showsLocalHint {
        Text(StudentStrings.localized(.replayLocal)).font(.footnote)
          .foregroundStyle(.white.opacity(0.65))
      }
      if let progress = content.progress {
        ProgressView(value: progress).tint(Color.MeetPR.goldRGB)
          .frame(width: 120).padding(.top, 5).accessibilityHidden(true)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .accessibilityElement(children: .combine)
  }
}

private struct VideoReplayDeletion: View {
  let delivered: Bool
  let cancel: () -> Void
  let confirm: () -> Void

  var body: some View {
    ZStack(alignment: .bottom) {
      Color.black.opacity(0.5).ignoresSafeArea()
      VStack(alignment: .leading, spacing: 8) {
        Text(StudentStrings.localized(.replayDeleteTitle)).font(.title3.bold())
        Text(StudentStrings.localized(delivered ? .replayDeleteDelivered : .replayDeleteSending))
          .font(.subheadline).foregroundStyle(.secondary)
        HStack(spacing: 12) {
          Button(action: cancel) {
            Text(StudentStrings.localized(.todayWorkoutView007))
              .frame(maxWidth: .infinity, minHeight: 52)
              .overlay { Capsule().stroke(.gray.opacity(0.4)) }
              .contentShape(.capsule)
          }
          .accessibilityIdentifier("videoReplay.cancel")
          Button(role: .destructive, action: confirm) {
            Text(StudentStrings.localized(.videoAttachmentV3Controls005))
              .foregroundStyle(.white)
              .frame(maxWidth: .infinity, minHeight: 52)
              .background(ReplayColor.destructive, in: .capsule)
          }
          .accessibilityIdentifier("videoReplay.confirm")
        }
        .font(.callout.weight(.semibold))
        .padding(.top, 12)
      }
      .foregroundStyle(ReplayColor.bar)
      .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 18)
      .background(.white, in: .rect(cornerRadius: 24))
      .padding(.horizontal, 14).padding(.bottom, 8)
      .accessibilityElement(children: .contain)
      .accessibilityAddTraits(.isModal)
    }
    .accessibilityAction(.escape, cancel)
  }
}
