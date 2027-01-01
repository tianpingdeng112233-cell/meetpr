#if os(iOS)
  import DesignSystem
  import SwiftUI

  struct VideoTrimToolbar: View {
    let uploadsOnSave: Bool
    let canSave: Bool
    let canCancel: Bool
    let isExporting: Bool
    let onCancel: () -> Void
    let onSave: () -> Void

    var body: some View {
      HStack {
        Button(action: onCancel) {
          Image(systemName: "xmark")
            .font(.MeetPR.body(size: MeetPRFontMetrics.size17, weight: .semibold))
            .frame(width: MeetPRSpacing.minimumHitTarget, height: MeetPRSpacing.minimumHitTarget)
        }
        .disabled(!canCancel)
        Spacer(minLength: 0)
        Text(StudentStrings.localized(.videoTrimView002))
          .font(.MeetPR.body(size: MeetPRFontMetrics.size17, weight: .semibold))
          .foregroundStyle(Color.MeetPR.textPrimary)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
        let title = StudentStrings.localized(uploadsOnSave ? .allDayUpload : .videoTrimView003)
        Button(action: onSave) {
          Text(title)
            .font(.MeetPR.body(size: MeetPRFontMetrics.size16, weight: .bold))
            .foregroundStyle(Color.MeetPR.inkOnGold)
            .opacity(isExporting ? 0 : 1)
            .padding(.horizontal, MeetPRSpacing.point18)
            .padding(.vertical, 9)
            .background(Color.MeetPR.gold500, in: .capsule)
            .overlay {
              if isExporting { ProgressView().tint(Color.MeetPR.inkOnGold) }
            }
            .frame(
              minWidth: MeetPRSpacing.minimumHitTarget, minHeight: MeetPRSpacing.minimumHitTarget
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .layoutPriority(1)
        .accessibilityLabel(title)
        .opacity(canSave || isExporting ? 1 : 0.45)
        .disabled(!canSave)
      }
      .padding(.horizontal, MeetPRSpacing.point14)
      .frame(minHeight: 56)
      .background(Color.MeetPR.surfaceCard)
    }
  }
#endif
