import CoreModels
import DesignSystem
import SwiftUI

struct AllDayInlineEditor: View {
  let draft: TodayWorkoutSetRowDraft
  let viewModel: TodayWorkoutViewModel?
  let keypad: WorkoutKeypadSession?
  let suggestion: AllDayWeightHint?
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    let effort: MeetPRNumberPad.Field =
      keypad?.effortField(for: draft.id)
      ?? (draft.allDayEffortMode(previous: viewModel?.previousAllDayEffort(for: draft)) == .rir
        ? .rir : .rpe)
    let cells: [WorkoutKeypadCell] = WorkoutKeypadCell.allDayCells(
      draft: draft, unit: viewModel?.onboardingProfile?.unitPreference ?? .kg,
      effortOverride: effort, rows: viewModel?.currentDrafts ?? [])
    let stacked = draft.prescribed.isFailure && size > .xLarge
    let layout =
      stacked
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
      : suggestion == nil
        ? AnyLayout(HStackLayout(spacing: MeetPRSpacing.space2))
        : AnyLayout(SuggestedFieldsLayout())
    layout {
      ForEach(cells) { cell in
        let failure = draft.prescribed.isFailure && cell.field == .reps
        let selected: Bool = keypad?.current?.id == cell.id
        let value: String? = selected ? keypad?.previewText : cell.value
        let hint = cell.placeholder(suggestion, value: value)
        let title = cell.field == .weight ? suggestion?.title : nil
        let spokenWeight =
          cell.isBodyweight && hint != nil
          ? StudentStrings.localized(.loadTypeBodyweight) : suggestion?.spokenWeight
        VStack(alignment: .leading, spacing: MeetPRSpacing.space1) {
          HStack(
            spacing: failure ? 3 : suggestion == nil ? MeetPRSpacing.space2 : MeetPRSpacing.space1
          ) {
            if suggestion != nil {
              Text(title ?? cell.inlineTitle)
                .font(
                  .MeetPR.body(
                    size: MeetPRFontMetrics.size11, weight: title == nil ? .regular : .semibold)
                )
                .foregroundStyle(title == nil ? Color.MeetPR.textMuted : Color.MeetPR.goldText)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .accessibilityIdentifier("allDay.label.\(draft.id).\(cell.field)")
            } else {
              Button {
                switchEffort(cell.field == .rir ? .rpe : .rir)
              } label: {
                HStack(spacing: 0) {
                  if draft.prescribed.isFailure {
                    Text(cell.inlineTitle).lineLimit(1).minimumScaleFactor(0.6)
                  } else {
                    Text(cell.inlineTitle)
                  }
                  if draft.isAccessory, cell.field == .rpe || cell.field == .rir {
                    Image(systemName: "chevron.down")
                  }
                }
                .font(
                  .MeetPR.body(
                    size: MeetPRFontMetrics.size11, weight: .regular)
                )
                .foregroundStyle(Color.MeetPR.textSecondary)
              }
              .buttonStyle(.plain)
              .disabled(!draft.isAccessory || (cell.field != .rpe && cell.field != .rir))
              .accessibilityIdentifier("allDay.label.\(draft.id).\(cell.field)")
              if failure { FailureCapsule(compact: true) }
            }
            if cell.field == .rpe || cell.field == .rir {
              EffortExplainerButton(kind: cell.field == .rir ? .rir : .rpe, isInlineHeader: true)
            }
          }
          Button {
            if let viewModel {
              keypad?.openAllDay(draft: draft, viewModel: viewModel, field: cell.field)
            }
          } label: {
            HStack(alignment: .firstTextBaseline, spacing: MeetPRSpacing.space1) {
              InlineCellValue(
                draft: draft, cell: cell, text: value ?? "", hint: hint,
                focused: selected && (suggestion != nil || failure))
            }
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .padding(.horizontal, hint == nil ? MeetPRSpacing.space2 : MeetPRSpacing.space1)
            .background(Color.MeetPR.bgBase, in: .rect(cornerRadius: 8))
            .overlay {
              RoundedRectangle(cornerRadius: 8)
                .strokeBorder(
                  keypad?.current?.id == cell.id ? Color.MeetPR.gold500 : Color.MeetPR.borderStrong)
            }
            .background {
              if keypad?.current?.id == cell.id {
                RoundedRectangle(cornerRadius: 10).fill(Color.MeetPR.goldRGB.opacity(0.16)).padding(
                  -2)
              }
            }
          }
          .buttonStyle(.plain)
          .accessibilityLabel(
            failure ? FailureRepsValue.spoken(value.flatMap { Int($0) }) : title ?? cell.inlineTitle
          )
          .accessibilityValue(
            failure
              ? ""
              : cell.field == .weight
                ? spokenWeight ?? value ?? "—"
                : hint ?? value ?? "—"
          )
          .accessibilityIdentifier("allDay.cell.\(draft.id).\(cell.field)")
        }
        .frame(
          maxWidth: stacked || suggestion != nil || cell.field == .weight
            ? .infinity : draft.prescribed.isFailure && cell.field == .reps ? 73 : 62)
      }
    }
  }
  private func switchEffort(_ field: MeetPRNumberPad.Field) {
    guard let viewModel else { return }
    keypad?.openAllDay(draft: draft, viewModel: viewModel, field: field)
    viewModel.rememberAllDayEffort(field == .rir ? .rir : .rpe, for: draft)
  }

}

private struct InlineCellValue: View {
  let draft: TodayWorkoutSetRowDraft
  let cell: WorkoutKeypadCell
  let text: String
  let hint: String?
  let focused: Bool

  var body: some View {
    if let hint {
      Text(hint)
        .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .foregroundStyle(Color.MeetPR.textMuted)
        .padding(.leading, focused ? MeetPRSpacing.point3 : 0)
        .overlay(alignment: .leading) { if focused { InlineCaret() } }
    } else {
      Text(
        text.isEmpty
          ? (focused || (cell.field == .reps && draft.prescribed.isFailure) ? " " : "—") : text
      )
      .font(.MeetPR.mono(size: MeetPRFontMetrics.size15, weight: .semibold))
      .lineLimit(1)
      .minimumScaleFactor(focused ? 0.5 : 0.75)
      .foregroundStyle(
        cell.field == .weight && draft.isHistoryWeightPrefill == true && !draft.hasSavedRecord
          ? Color.MeetPR.goldText : Color.MeetPR.textPrimary
      )
      .overlay(alignment: text.isEmpty ? .leading : .trailing) {
        if focused { InlineCaret().offset(x: text.isEmpty ? 0 : MeetPRSpacing.point2) }
      }
      if cell.field == .weight, draft.isHistoryWeightPrefill == true, !draft.hasSavedRecord {
        Text(StudentStrings.localized(.accessoryLast))
          .font(.MeetPR.body(size: MeetPRFontMetrics.size10))
          .foregroundStyle(Color.MeetPR.goldText)
          .fixedSize()
          .accessibilityIdentifier("allDay.previousWeight.\(draft.id)")
      }
    }
  }
}

private struct InlineCaret: View {
  var body: some View {
    Color.MeetPR.gold500.frame(width: MeetPRSpacing.point1AndHalf, height: MeetPRSpacing.point18)
  }
}

/// Reserve the longest column for the range, including on narrow screens.
private struct SuggestedFieldsLayout: Layout {
  private let gap = MeetPRSpacing.point7
  private let weights: [CGFloat] = [109, 46, 52]

  private func widths(_ width: CGFloat) -> [CGFloat] {
    let scale = max(0, width - 2 * gap) / weights.reduce(0, +)
    return weights.map { $0 * scale }
  }

  func sizeThatFits(
    proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) -> CGSize {
    let width = proposal.width ?? (weights.reduce(0, +) + 2 * gap)
    let heights = zip(subviews, widths(width)).map { view, column in
      view.sizeThatFits(.init(width: column, height: nil)).height
    }
    return CGSize(width: width, height: heights.max() ?? 0)
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    var x = bounds.minX
    for (view, column) in zip(subviews, widths(bounds.width)) {
      view.place(
        at: .init(x: x, y: bounds.maxY), anchor: .bottomLeading,
        proposal: .init(width: column, height: nil))
      x += column + gap
    }
  }
}
