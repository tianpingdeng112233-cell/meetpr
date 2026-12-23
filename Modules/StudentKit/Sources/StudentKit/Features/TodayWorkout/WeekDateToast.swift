import DesignSystem
import SwiftUI

struct WeekDateToast: View {
  let session: WeekDateSession
  let dockTop: CGFloat?
  let ringVisible: Bool
  var restore: ((TrainingWeekPosition) -> Void)?

  var body: some View {
    GeometryReader { proxy in
      let bottom = min(
        proxy.size.height,
        (dockTop ?? proxy.frame(in: .global).maxY) - proxy.frame(in: .global).minY)
      VStack(spacing: 0) {
        Spacer(minLength: 0)
        if session.failure, let notice = session.notice {
          Text(notice)
            .font(.footnote)
            .foregroundStyle(.white)
            .padding(MeetPRSpacing.space3)
            .background(Color.MeetPR.surfaceFocus, in: .capsule)
            .padding(.bottom, session.canUndo ? MeetPRSpacing.space2 : 0)
        }
        if let text = session.undoText {
          HStack(spacing: MeetPRSpacing.space2) {
            Text(text)
              .foregroundStyle(.white)
            Button {
              if let position = session.undo() { restore?(position) }
            } label: {
              Text(StudentStrings.localized(.weekDatesUndo))
                .foregroundStyle(Color.MeetPR.gold300)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(PressScaleButtonStyle())
          }
          .font(.MeetPR.body(size: MeetPRFontMetrics.size13, weight: .semibold))
          .padding(.leading, MeetPRSpacing.point14)
          .padding(.trailing, MeetPRSpacing.space2)
          .background(Color.MeetPR.surfaceFocus, in: .capsule)
          .shadow(color: Color.black.opacity(0.18), radius: 10, y: 4)
        } else if !session.failure, let notice = session.notice {
          MeetPRToastCapsule(emphasizedText: "", trailingText: notice)
        }
      }
      .multilineTextAlignment(.center)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, ringVisible ? RestRingMetrics.diameter + 20 : MeetPRSpacing.space4)
      .padding(.bottom, MeetPRSpacing.space3)
      .frame(maxWidth: .infinity, minHeight: max(0, bottom), alignment: .bottom)
    }
  }
}
