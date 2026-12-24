import DesignSystem
import SwiftUI

struct PlanNoticeView: View {
  let copy: PlanNoticeText
  let close: () -> Void
  let accept: () -> Void
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    ZStack {
      Color.black.opacity(scheme == .dark ? 0.62 : 0.42).ignoresSafeArea()
      let card = PlanNoticeCard(copy: copy, close: close, accept: accept)
      ViewThatFits(in: .vertical) {
        card.fixedSize(horizontal: false, vertical: true)
        ScrollView { card }
      }
      .frame(maxWidth: 340)
      .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 24))
      .clipShape(.rect(cornerRadius: 24))
      .padding(.horizontal, MeetPRSpacing.point28)
    }
    .accessibilityAddTraits(.isModal)
    .accessibilityAction(.escape, close)
  }
}

private struct PlanNoticeCard: View {
  let copy: PlanNoticeText
  let close: () -> Void
  let accept: () -> Void
  @ScaledMetric(relativeTo: .headline) private var titleSize = MeetPRFontMetrics.size19
  @ScaledMetric(relativeTo: .subheadline) private var bodySize = MeetPRFontMetrics.size14

  var body: some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.point18) {
      VStack(alignment: .leading, spacing: MeetPRSpacing.point5) {
        Text(copy.title)
          .font(.MeetPR.body(size: titleSize, weight: .semibold))
          .foregroundStyle(Color.MeetPR.textPrimary)
          .padding(.trailing, MeetPRSpacing.point34)
          .accessibilityAddTraits(.isHeader)
        Text(copy.summary)
      }
      VStack(alignment: .leading, spacing: MeetPRSpacing.space4) {
        ForEach(copy.rows.indices, id: \.self) { index in
          PlanNoticeWeek(row: copy.rows[index])
        }
        if let more = copy.more { Text(more) }
      }
      .padding(.leading, MeetPRSpacing.space4)
      .padding(.trailing, MeetPRSpacing.point10)
      .padding(.top, MeetPRSpacing.point14)
      .padding(.bottom, MeetPRSpacing.point15)
      .background(Color.MeetPR.bgBase, in: .rect(cornerRadius: 16))
      if let hint = copy.hint { Text(hint).lineSpacing(MeetPRSpacing.space1) }
      Button(action: accept) {
        Text(copy.accept)
          .font(.body.bold())
          .foregroundStyle(Color.MeetPR.ctaText)
          .frame(maxWidth: .infinity, minHeight: 50)
          .background(Color.MeetPR.ctaBackground, in: .capsule)
      }
      .accessibilityIdentifier("plan-notice-accept")
    }
    .font(.MeetPR.body(size: bodySize))
    .foregroundStyle(Color.MeetPR.textSecondary)
    .padding(.horizontal, MeetPRSpacing.space5)
    .padding(.top, MeetPRSpacing.space6)
    .padding(.bottom, MeetPRSpacing.space5)
    .overlay(alignment: .topTrailing) {
      Button(action: close) {
        Image(systemName: "xmark")
          .font(.body)
          .foregroundStyle(Color.MeetPR.textMuted)
          .frame(width: 44, height: 44)
          .contentShape(.rect)
      }
      .accessibilityLabel(copy.close)
      .accessibilityIdentifier("plan-notice-close")
      .padding(MeetPRSpacing.point6)
    }
    .buttonStyle(PressScaleButtonStyle())
  }
}

private struct PlanNoticeWeek: View {
  let row: PlanNoticeText.Row
  @Environment(\.locale) private var locale
  @Environment(\.colorScheme) private var scheme
  @ScaledMetric(relativeTo: .body) private var weekSize = MeetPRFontMetrics.size17
  @ScaledMetric(relativeTo: .caption) private var daySize = MeetPRFontMetrics.size14

  var body: some View {
    let columns = max(4, row.dates.count)
    let diameter: CGFloat = columns == 4 ? 33 : 30
    HStack(alignment: .bottom, spacing: 0) {
      Text("W\(row.week)")
        .font(.MeetPR.display(size: weekSize, weight: .black))
        .foregroundStyle(Color.MeetPR.textPrimary)
        .frame(width: 40, height: diameter, alignment: .leading)
      ForEach(0..<columns, id: \.self) { index in
        if row.dates.indices.contains(index) {
          let date = row.dates[index]
          let number = PlanCalendarDayIdentity.utcCalendar.component(.day, from: date)
          VStack(spacing: MeetPRSpacing.point6) {
            Text(WeekDateText.weekday(date, locale: locale))
              .font(.caption2)
              .foregroundStyle(Color.MeetPR.textMuted)
            Text(String(number))
              .font(.MeetPR.mono(size: daySize, weight: .semibold))
              .foregroundStyle(scheme == .dark ? Color.MeetPR.bgBase : Color.MeetPR.gold900)
              .frame(maxWidth: diameter, minHeight: diameter, maxHeight: diameter)
              .background(
                scheme == .dark ? Color.MeetPR.textPrimary : Color.MeetPR.gold200,
                in: .circle)
          }
          .frame(maxWidth: .infinity)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(WeekDateText.label(date, locale: locale))
        } else {
          Color.clear.frame(maxWidth: .infinity, maxHeight: diameter).accessibilityHidden(true)
        }
      }
    }
    .lineLimit(1)
    .minimumScaleFactor(0.5)
  }
}

struct PlanNoticeToast: View {
  let text: String
  let dockTop: CGFloat?
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    GeometryReader { proxy in
      let top = proxy.frame(in: .global).minY
      let bottom = dockTop.map { $0 - top } ?? proxy.size.height
      Label(text, systemImage: "checkmark")
        .font(.footnote.weight(.medium))
        .foregroundStyle(scheme == .dark ? Color.MeetPR.surfaceCard : .white)
        .padding(.horizontal, MeetPRSpacing.space4)
        .frame(minHeight: 36)
        .background(Color.MeetPR.textPrimary, in: .capsule)
        .padding(.bottom, MeetPRSpacing.space4)
        .padding(.horizontal, MeetPRSpacing.point64)
        .frame(maxWidth: .infinity, maxHeight: max(0, bottom), alignment: .bottom)
    }
    .allowsHitTesting(false)
  }
}
