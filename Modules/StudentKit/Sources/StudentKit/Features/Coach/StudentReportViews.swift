import ChatUI
import DesignSystem
import RepositoryContracts
import SwiftUI

struct ReportMenuAnchor: PreferenceKey {
  static var defaultValue: Anchor<CGRect>? { nil }
  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
    value = nextValue() ?? value
  }
}

struct StudentReportMenu: View {
  let select: () -> Void

  var body: some View {
    Button(action: select) {
      HStack(spacing: MeetPRSpacing.point10) {
        Image(systemName: "flag")
        Text(StudentStrings.localized(.report))
        Spacer(minLength: 0)
      }
      .padding(.horizontal, MeetPRSpacing.space3)
      .frame(minHeight: MeetPRSpacing.point48)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(MeetPRSpacing.point6)
    .frame(width: 168)
    .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 16))
    .shadow(color: .black.opacity(0.16), radius: 12, y: 6)
    .accessibilityIdentifier("chat.report.menuItem")
  }
}

struct ReportTabBarHiddenKey: PreferenceKey {
  static let defaultValue = false
  static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

struct StudentReportHeader: View {
  let model: ConversationViewModel

  var body: some View {
    ZStack(alignment: .leading) {
      Text(StudentStrings.localized(model.reportStep == .reason ? .report : .reportSelect))
        .font(.headline).frame(maxWidth: .infinity)
      if model.reportStep == .reason {
        Button(action: model.backToReportSelection) {
          Image(systemName: "chevron.left")
            .frame(width: 44, height: 44)
            .background(Color.MeetPR.surfaceCard, in: .circle)
        }
        .accessibilityLabel(Text(StudentStrings.localized(.feedbackInboxView005)))
      } else {
        Button(StudentStrings.localized(.addedCancel), action: model.cancelReport)
      }
    }
    .foregroundStyle(Color.MeetPR.textPrimary)
    .padding(.horizontal, MeetPRSpacing.space4)
    .frame(minHeight: MeetPRSpacing.point56)
    .disabled(model.isSubmittingReport)
  }
}

struct StudentReportRow<Content: View>: View {
  let model: ConversationViewModel
  let item: ReportItem?
  @ViewBuilder let content: () -> Content

  var body: some View {
    if let item {
      let selected = model.selectedReportItems.contains(item)
      Button {
        model.toggleReportItem(item)
      } label: {
        HStack(spacing: MeetPRSpacing.space3) {
          Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.title2)
            .foregroundStyle(selected ? Color.MeetPR.textPrimary : Color.MeetPR.textMuted)
          content().allowsHitTesting(false).accessibilityElement(children: .combine)
        }.contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(selected ? .isSelected : [])
    } else {
      content().disabled(true).opacity(0.4)
    }
  }
}

struct StudentReportFooter: View {
  let model: ConversationViewModel
  let received: () -> Void

  private var waitingToSubmit: Bool {
    model.reportStep == .reason && (model.isSubmittingReport || model.isWaitingForReportReview)
  }

  var body: some View {
    HStack(spacing: MeetPRSpacing.space4) {
      if model.reportStep == .selection, !model.selectedReportItems.isEmpty {
        Text(
          StudentStrings.replacing(
            .reportSelected, values: [String(model.selectedReportItems.count)])
        )
        .font(.subheadline)
      }
      Button {
        if model.reportStep == .selection {
          model.showReportReasons()
        } else {
          Task { if await model.submitReport() { received() } }
        }
      } label: {
        Group {
          if waitingToSubmit {
            ProgressView().tint(Color.MeetPR.bgBase)
          } else {
            Text(
              StudentStrings.localized(model.reportStep == .selection ? .reportNext : .reportSubmit)
            )
          }
        }
        .font(.headline).frame(maxWidth: .infinity, minHeight: MeetPRSpacing.point52)
        .foregroundStyle(Color.MeetPR.bgBase).background(Color.MeetPR.textPrimary, in: .capsule)
      }
      .buttonStyle(.plain)
      .disabled(
        waitingToSubmit || (model.reportStep == .reason && model.reportReason == nil)
      )
      .opacity(model.reportStep == .reason && model.reportReason == nil ? 0.45 : 1)
    }
    .padding(MeetPRSpacing.space4)
  }
}

struct StudentReportReasons: View {
  let model: ConversationViewModel

  var body: some View {
    ScrollView {
      VStack(spacing: MeetPRSpacing.space3) {
        VStack(spacing: 0) {
          ForEach(ReportReason.allCases, id: \.self) { reason in
            Button {
              model.reportReason = reason
            } label: {
              HStack {
                Text(StudentStrings.localized(reason.label))
                Spacer()
                Image(
                  systemName: model.reportReason == reason ? "largecircle.fill.circle" : "circle")
              }.padding(.horizontal).frame(minHeight: MeetPRSpacing.point52).contentShape(
                Rectangle())
            }
            .accessibilityAddTraits(model.reportReason == reason ? .isSelected : [])
            if reason != .other { Divider() }
          }
        }
        .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: MeetPRRadius.card))
        TextField(
          StudentStrings.localized(.reportNote),
          text: Binding(
            get: { model.reportExplanation }, set: { model.updateReportExplanation($0) }),
          axis: .vertical
        )
        .lineLimit(4...8).padding()
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
        .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: MeetPRRadius.card))
        if model.reportFailed {
          Text(StudentStrings.localized(.reportFailure)).foregroundStyle(Color.MeetPR.danger)
        }
      }.padding(MeetPRSpacing.space4)
    }
    .disabled(model.isSubmittingReport)
  }
}

extension ReportReason {
  fileprivate var label: StudentStrings.Key {
    switch self {
    case .harassment: .reportHarassment
    case .sexual: .reportSexual
    case .adFraud: .reportAdFraud
    case .illegal: .reportIllegal
    case .other: .reportOther
    }
  }
}
