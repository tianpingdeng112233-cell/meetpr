import DesignSystem
import SwiftUI

struct WeekDateCalendarView: View {
  let calendar: WeekDateCalendar
  let session: WeekDateSession
  var timing = WeekDateTiming()
  @Environment(\.locale) private var locale
  @AccessibilityFocusState private var titleFocused: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var presented = false

  var body: some View {
    let visible = presented || reduceMotion || timing.scale == 0
    let anchor = UnitPoint(x: (CGFloat(calendar.pressedColumn) + 0.5) / 7, y: 0)
    ZStack(alignment: .top) {
      Button(action: session.cancelCalendar) {
        Color.MeetPR.surfaceFocus.opacity(0.22).contentShape(.rect)
      }
      .buttonStyle(.plain)
      .ignoresSafeArea()
      .opacity(visible ? 1 : 0)
      .accessibilityHidden(true)

      VStack(spacing: 0) {
        WeekDateHeader(calendar: calendar, focused: $titleFocused)
        HStack(spacing: 0) {
          ForEach(0..<7, id: \.self) { offset in
            let monday = TrainingSequenceLayout.monday(containing: calendar.today)
            let date = TrainingSequenceLayout.adding(days: offset, to: monday)
            Text(WeekDateText.weekday(date, locale: locale))
              .font(.MeetPR.body(size: MeetPRFontMetrics.size13))
              .foregroundStyle(Color.MeetPR.textMuted)
              .lineLimit(1)
              .minimumScaleFactor(0.5)
              .frame(maxWidth: .infinity)
          }
        }
        .padding(.bottom, MeetPRSpacing.space1)
        .accessibilityHidden(true)
        WeekDateGrid(calendar: calendar, timing: timing)
        WeekDateActions(calendar: calendar, session: session)
      }
      .padding(.horizontal, MeetPRSpacing.space2)
      .padding(.vertical, MeetPRSpacing.point14)
      .background {
        // Keep the shadow on the card. On the whole stack, every circle casts one too.
        RoundedRectangle(cornerRadius: MeetPRSpacing.point26)
          .fill(Color.MeetPR.surfaceCard)
          .shadow(color: Color.MeetPR.surfaceFocus.opacity(0.2), radius: 24, y: 16)
      }
      .padding(.horizontal, MeetPRSpacing.space2)
      .padding(.vertical, MeetPRSpacing.space1)
      .opacity(visible ? 1 : 0)
      .scaleEffect(visible ? 1 : 0.86, anchor: anchor)
      .accessibilityElement(children: .contain)
      .accessibilityAddTraits(.isModal)
      .accessibilityAction(.escape, session.cancelCalendar)
      .overlay(alignment: .top) {
        if let warning = calendar.warning {
          let text = StudentStrings.localized(.weekDatesNextPlan)
          Text(text)
            .font(.footnote)
            .foregroundStyle(Color.MeetPR.inkOnCTAFill)
            .padding(MeetPRSpacing.space3)
            .background(Color.MeetPR.surfaceFocus, in: .capsule)
            .padding(.horizontal, MeetPRSpacing.space4)
            .padding(.top, MeetPRSpacing.space2)
            .allowsHitTesting(false)
            .task(id: warning) {
              AccessibilityNotification.Announcement(text).post()
              do { try await Task.sleep(for: .seconds(2)) } catch { return }
              if calendar.warning == warning { calendar.warning = nil }
            }
        }
      }
    }
    .onAppear {
      titleFocused = true
      withAnimation(.timingCurve(0.2, 1.1, 0.4, 1, duration: 0.24 * timing.scale)) {
        presented = true
      }
    }
    .onChange(of: calendar.moves) { _, _ in
      AccessibilityNotification.Announcement(calendar.title(locale: locale)).post()
    }
  }
}

private struct WeekDateHeader: View {
  let calendar: WeekDateCalendar
  let focused: AccessibilityFocusState<Bool>.Binding
  @Environment(\.locale) private var locale

  var body: some View {
    HStack(spacing: MeetPRSpacing.space1) {
      let changed = calendar.selected != calendar.source.day.date
      let from = calendar.source.day.date
      let start =
        changed
        ? WeekDateText.monthDay(from, locale: locale) : WeekDateText.label(from, locale: locale)
      let end = changed ? " → " + WeekDateText.label(calendar.selected, locale: locale) : ""
      let original = Text(start).foregroundStyle(Color.MeetPR.textMuted)
      let target = Text(end).bold().foregroundStyle(Color.MeetPR.goldText)
      Text("\(Text(calendar.code).bold())  \(original)\(target)")
        .font(.MeetPR.body(size: MeetPRFontMetrics.size17))
        .foregroundStyle(Color.MeetPR.textPrimary)
        .lineLimit(2)
        .minimumScaleFactor(0.6)
        .accessibilityLabel(calendar.title(locale: locale))
        .accessibilityAddTraits(.isHeader)
        .accessibilityFocused(focused)
      Spacer(minLength: 0)
      if calendar.canReset {
        Button(action: calendar.reset) {
          HStack(spacing: MeetPRSpacing.point5) {
            Image(systemName: "arrow.uturn.backward")
              .font(.MeetPR.system(size: MeetPRFontMetrics.size18, weight: .semibold))
            Text(StudentStrings.localized(.dateCalendarReset))
          }
          .font(.MeetPR.body(size: MeetPRFontMetrics.size16, weight: .semibold))
          .foregroundStyle(Color.MeetPR.goldText)
          .padding(.leading, MeetPRSpacing.space3)
          .padding(.trailing, MeetPRSpacing.space4)
          .frame(height: MeetPRSpacing.point40)
          .background(Color.MeetPR.gold500.opacity(0.14), in: .capsule)
          .frame(minWidth: 44, minHeight: 44)
          .contentShape(.rect)
        }
        .buttonStyle(PressScaleButtonStyle())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .fixedSize()
      }
    }
    .frame(minHeight: 44)
    .padding(.leading, MeetPRSpacing.point14)
    .padding(.trailing, MeetPRSpacing.space1)
    .padding(.bottom, MeetPRSpacing.space2)
  }
}

private struct WeekDateActions: View {
  let calendar: WeekDateCalendar
  let session: WeekDateSession

  var body: some View {
    VStack(spacing: MeetPRSpacing.point10) {
      Toggle(
        StudentStrings.localized(.dateCalendarShift),
        isOn: Binding(get: { calendar.shiftRest }, set: { calendar.setShiftRest($0) })
      )
      .toggleStyle(.switch)
      .tint(Color.MeetPR.gold500)
      .padding(.horizontal, MeetPRSpacing.space2)
      .frame(minHeight: MeetPRSpacing.point52)
      .overlay(alignment: .top) { Color.MeetPR.borderHairline.frame(height: 1) }
      HStack(spacing: MeetPRSpacing.point10) {
        Button(action: session.cancelCalendar) {
          Text(DesignSystemStrings.cancel)
            .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.point54)
            .overlay { Capsule().strokeBorder(Color.MeetPR.textGhost, lineWidth: 1.5) }
            .contentShape(.capsule)
        }
        Button(action: session.confirmCalendar) {
          Text(DesignSystemStrings.confirm)
            .foregroundStyle(
              calendar.moves.isEmpty ? Color.MeetPR.textDisabled : Color.MeetPR.inkOnCTAFill
            )
            .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.point54)
            .background(
              calendar.moves.isEmpty ? Color.MeetPR.borderSubtle : Color.MeetPR.gold500,
              in: .capsule)
        }
        .disabled(calendar.moves.isEmpty)
      }
      .lineLimit(1)
      .minimumScaleFactor(0.5)
      .buttonStyle(PressScaleButtonStyle(dimsWhenDisabled: false))
    }
    .font(.MeetPR.body(size: MeetPRFontMetrics.size17, weight: .semibold))
    .foregroundStyle(Color.MeetPR.textPrimary)
    .padding(.horizontal, MeetPRSpacing.point6)
    .padding(.top, MeetPRSpacing.point6)
    .fixedSize(horizontal: false, vertical: true)
  }
}
