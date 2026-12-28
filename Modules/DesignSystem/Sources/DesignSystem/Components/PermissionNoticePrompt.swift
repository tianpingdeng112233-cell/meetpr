import SwiftUI

#if os(iOS)
  import UIKit
#endif

/// Own one prompt at the view that initiated the action, including inside presented editors.
@Observable @MainActor
public final class PermissionNoticePrompt {
  fileprivate var notice: PermissionNotice?
  private var reply: CheckedContinuation<Bool, Never>?
  private var accepted = false
  private static let uploadKey = "student.permissions.uploadNoticeShown"

  static var hasShownUpload: Bool { UserDefaults.standard.bool(forKey: uploadKey) }

  public init() {}

  public func explain(_ notice: PermissionNotice) async -> Bool {
    guard reply == nil else { return false }
    if notice == .upload && Self.hasShownUpload { return false }
    #if os(iOS)
      guard UIApplication.shared.applicationState == .active else { return false }
    #endif
    let continued: Bool = await withCheckedContinuation {
      reply = $0
      accepted = false
      self.notice = notice
    }
    #if os(iOS)
      return continued && UIApplication.shared.applicationState == .active
    #else
      return continued
    #endif
  }

  fileprivate func appeared(_ notice: PermissionNotice) {
    if notice == .upload { UserDefaults.standard.set(true, forKey: Self.uploadKey) }
  }

  fileprivate func close(accepted: Bool) {
    self.accepted = accepted
    notice = nil
  }

  fileprivate func dismissed() {
    let continuation = reply
    reply = nil
    notice = nil
    continuation?.resume(returning: accepted)
    accepted = false
  }
}

extension PermissionNotice: Identifiable {
  public var id: Self { self }
}

extension View {
  public func permissionNotices(_ prompt: PermissionNoticePrompt) -> some View {
    modifier(PermissionNoticePresentation(prompt: prompt))
  }
}

private struct PermissionNoticePresentation: ViewModifier {
  @Environment(\.scenePhase) private var phase
  @Bindable var prompt: PermissionNoticePrompt

  func body(content: Content) -> some View {
    content.sheet(item: $prompt.notice, onDismiss: prompt.dismissed) { notice in
      VStack(alignment: .leading, spacing: MeetPRSpacing.space4) {
        HStack {
          Image(systemName: notice.icon)
          if notice == .record || notice == .selfRecord { Image(systemName: "mic") }
        }
        .font(.title).foregroundStyle(Color.MeetPR.goldText)
        Text(notice.copy("title")).font(.title2.bold())
        Text(notice.copy("purpose")).foregroundStyle(Color.MeetPR.textSecondary)
        Button {
          prompt.close(accepted: true)
        } label: {
          Text(notice.copy("continue")).font(.headline)
            .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.minimumHitTarget)
            .foregroundStyle(Color.MeetPR.inkOnGold)
            .background(Color.MeetPR.gold500, in: .rect(cornerRadius: MeetPRRadius.card))
        }
        Button {
          prompt.close(accepted: false)
        } label: {
          Text(notice.copy("later"))
            .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.minimumHitTarget)
        }
      }
      .buttonStyle(.plain)
      .padding(MeetPRSpacing.pageHorizontal)
      .presentationDetents([.medium, .large])
      .onAppear { prompt.appeared(notice) }
    }
    .onChange(of: phase) { _, phase in
      if phase == .background, prompt.notice != nil { prompt.close(accepted: false) }
    }
    .onDisappear {
      if prompt.notice != nil {
        prompt.close(accepted: false)
        prompt.dismissed()
      }
    }
  }
}

extension PermissionNotice {
  fileprivate var icon: String {
    switch self {
    case .record, .selfRecord, .chatPhoto: "camera"
    case .album, .playback: "photo.on.rectangle"
    case .upload, .reminder: "bell"
    }
  }

  fileprivate func copy(_ field: String) -> String {
    let suffix = field == "continue" || field == "later" ? field : "\(rawValue).\(field)"
    return Bundle.module.localizedString(
      forKey: "permission.notice.\(suffix)", value: nil, table: nil)
  }
}
