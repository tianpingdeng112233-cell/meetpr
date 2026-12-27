import DesignSystem
import SwiftUI

extension WorkoutCalendarMode {
  var title: String {
    String(
      localized: String.LocalizationValue(stringLiteral: "history." + rawValue), bundle: .module)
  }
}

private struct WorkoutModeIcon: Shape {
  let mode: WorkoutCalendarMode

  func path(in rect: CGRect) -> Path {
    var path = Path()
    func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) {
      path.addRoundedRect(
        in: CGRect(x: x, y: y, width: width, height: height),
        cornerSize: CGSize(width: radius, height: radius))
    }
    func line(_ x: CGFloat, _ y: CGFloat, to end: CGFloat) {
      path.move(to: CGPoint(x: x, y: y))
      path.addLine(to: CGPoint(x: end, y: y))
    }
    switch mode {
    case .names:
      box(3, 9.5, 18, 5, 2.5)
    case .moves:
      box(3, 5, 18, 5.5, 2.2)
      box(3, 13.5, 18, 5.5, 2.2)
    case .detail:
      box(3, 4, 18, 7, 2)
      box(3, 13, 18, 7, 2)
      line(6, 7.5, to: 15)
      line(6, 16.5, to: 12)
    case .list:
      box(4, 4, 16, 8, 2)
      line(4, 16, to: 20)
      line(4, 20, to: 20)
    }
    return path.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24))
  }
}

struct WorkoutModeMenu: View {
  let mode: WorkoutCalendarMode
  let select: (WorkoutCalendarMode) -> Void
  let close: () -> Void

  var body: some View {
    ZStack(alignment: .topTrailing) {
      Button(action: close) {
        Color.clear.contentShape(.rect)
      }.accessibilityLabel(StudentStrings.localized(.calendarClose))
      VStack(spacing: 0) {
        ForEach(WorkoutCalendarMode.allCases, id: \.self) { option in
          if option == .list {
            Color.MeetPR.borderDefault.frame(height: 1).padding(.vertical, 5)
              .padding(.horizontal, 10)
          }
          let active = option == mode
          Button {
            select(option)
          } label: {
            HStack(spacing: 0) {
              Image(systemName: "checkmark").font(.footnote.bold())
                .foregroundStyle(Color.MeetPR.gold500).opacity(active ? 1 : 0)
                .frame(width: 22, alignment: .leading).accessibilityHidden(true)
              WorkoutModeIcon(mode: option).stroke(
                style: StrokeStyle(lineWidth: 1.65, lineCap: .round)
              )
              .frame(width: 22, height: 22).padding(.trailing, 8).accessibilityHidden(true)
              Text(option.title)
                .font(.MeetPR.body(size: 16.5, weight: active ? .semibold : .medium))
            }.foregroundStyle(active ? Color.MeetPR.goldText : Color.MeetPR.textPrimary)
              .padding(.horizontal, 8)
              .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(.rect)
          }.accessibilityAddTraits(active ? .isSelected : [])
        }
      }.padding(8).frame(width: 196)
        .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 20))
        .shadow(color: .black.opacity(0.16), radius: 20, y: 12)
        .padding(.trailing, 14).padding(.top, 60)
    }.buttonStyle(.plain)
      .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
      .accessibilityAction(.escape, close)
  }
}

extension Calendar {
  func localized(to locale: Locale) -> Calendar {
    var copy = self
    copy.locale = locale
    return copy
  }

  func workoutTitle(_ date: Date, year: Bool = false, month: Bool = true) -> String {
    var style = Date.FormatStyle(calendar: self, timeZone: timeZone)
    if year { style = style.year() }
    if month { style = style.month(.abbreviated) }
    return date.formatted(style)
  }
}

struct WorkoutCalendarHeader<Trailing: View>: View {
  let month: Date
  let calendar: Calendar
  let mode: WorkoutCalendarMode
  let showMenu: () -> Void
  let onBack: (() -> Void)?
  let open: () -> Void
  let trailing: (Date) -> Trailing

  var body: some View {
    HStack(spacing: 0) {
      if let onBack {
        Button(StudentStrings.localized(.calendarBack), systemImage: "chevron.left", action: onBack)
          .labelStyle(.iconOnly).frame(width: 40, height: 48)
      }
      Button(action: open) {
        VStack(alignment: .leading, spacing: 0) {
          Text(calendar.workoutTitle(month, year: true, month: false))
            .font(.MeetPR.body(size: 13.5, weight: .medium)).foregroundStyle(Color.MeetPR.textMuted)
          HStack(spacing: 6) {
            Text(calendar.workoutTitle(month)).font(.MeetPR.display(size: 29))
            Image(systemName: "chevron.down").font(.footnote.bold())
          }
        }.lineLimit(1).minimumScaleFactor(0.7)
      }
      Spacer(minLength: 4)
      Button(action: showMenu) {
        HStack(spacing: 6) {
          WorkoutModeIcon(mode: mode).stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            .frame(width: 21, height: 21).accessibilityHidden(true)
          Text(mode.title).lineLimit(1).minimumScaleFactor(0.75)
          Image(systemName: "chevron.down").font(.caption2)
        }.font(.MeetPR.body(size: 15.5, weight: .semibold))
          .padding(.horizontal, 12).frame(minHeight: 42)
          .background(Color.MeetPR.surfaceCard, in: .capsule)
          .overlay { Capsule().strokeBorder(Color.MeetPR.borderDefault) }
      }
      trailing(month).padding(.leading, 9)
    }.padding(.leading, onBack == nil ? 18 : 6).padding(.trailing, 14)
      .padding(.top, 4).padding(.bottom, 8)
  }
}

struct WorkoutWeekdays: View {
  let calendar: Calendar
  @Environment(\.locale) private var locale
  var body: some View {
    HStack(spacing: 0) {
      ForEach(0..<7, id: \.self) { index in
        Text(calendar.localized(to: locale).veryShortStandaloneWeekdaySymbols[(index + 1) % 7])
          .font(.MeetPR.body(size: 13, weight: .semibold))
          .foregroundStyle(index > 4 ? Color.MeetPR.textMuted : Color.MeetPR.textPrimary)
          .frame(maxWidth: .infinity, minHeight: 28)
      }
    }.padding(.horizontal, 4).background(Color.MeetPR.surfaceCard)
  }
}

struct WorkoutMonthPicker: View {
  let range: WorkoutCalendarRange
  let month: Date
  let choose: (Date) -> Void
  @Environment(\.locale) private var locale
  @State private var offset = 0
  @Environment(\.dismiss) private var dismiss

  private var year: Int { range.calendar.component(.year, from: month) + offset }

  var body: some View {
    VStack(spacing: 16) {
      HStack {
        arrow(-1)
        Spacer()
        Text(
          range.calendar.workoutTitle(
            range.calendar.date(byAdding: .year, value: offset, to: month) ?? month,
            year: true, month: false)
        ).font(.headline)
        Spacer()
        arrow(1)
      }
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8)
      {
        ForEach(1...12, id: \.self) { number in
          let date = range.select(year: year, month: number)
          let active = date == month
          Button {
            if let date {
              choose(date)
              dismiss()
            }
          } label: {
            Text(range.calendar.localized(to: locale).shortStandaloneMonthSymbols[number - 1])
              .font(.MeetPR.body(size: 15, weight: .semibold))
              .foregroundStyle(active ? Color.MeetPR.workoutActionText : Color.MeetPR.textPrimary)
              .frame(maxWidth: .infinity, minHeight: 50)
              .background(
                active ? Color.MeetPR.workoutAction : Color.MeetPR.surfaceCard,
                in: .rect(cornerRadius: 10)
              )
              .overlay {
                RoundedRectangle(cornerRadius: 10)
                  .strokeBorder(active ? Color.MeetPR.gold500 : Color.MeetPR.borderSubtle)
              }
          }.disabled(date == nil).opacity(date == nil ? 0.35 : 1)
            .accessibilityAddTraits(active ? .isSelected : [])
        }
      }
    }.buttonStyle(.plain).padding(.horizontal, 18).padding(.top, 20)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color.MeetPR.bgBase.ignoresSafeArea())
      .presentationDetents([.height(250)]).presentationDragIndicator(.visible)
  }

  private func arrow(_ delta: Int) -> some View {
    let boundary = delta < 0 ? range.bounds.lowerBound : range.bounds.upperBound
    let disabled = range.calendar.component(.year, from: boundary) == year
    return Button(
      StudentStrings.localized(delta < 0 ? .calendarPreviousYear : .calendarNextYear),
      systemImage: delta < 0 ? "chevron.left" : "chevron.right"
    ) { offset += delta }
    .labelStyle(.iconOnly).frame(width: 52, height: 40)
    .background(Color.MeetPR.surfaceCard, in: .capsule)
    .overlay { Capsule().strokeBorder(Color.MeetPR.borderDefault) }
    .disabled(disabled).opacity(disabled ? 0.35 : 1)
  }
}
