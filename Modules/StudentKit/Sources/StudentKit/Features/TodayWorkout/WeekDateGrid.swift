import DesignSystem
import SwiftUI

struct WeekDateTiming: Sendable {
  var scale: Double = 1

  var landing: Double { 0.22 * scale }

  func interval(index: Int, count: Int, movesSource: Bool) -> ClosedRange<Double> {
    let lead = movesSource && index == 0
    let start = movesSource && !lead ? 0.37 : 0
    let first = movesSource ? 1 : 0
    let step = min(0.11, (1.8 - 0.22 - 0.34 - start) / Double(max(1, count - 1 - first)))
    let delay = start + Double(max(0, index - first)) * step
    return (delay * scale)...(min(1.8 - 0.22, delay + (lead ? 0.38 : 0.34)) * scale)
  }
}

private struct WeekDateFlight: Identifiable, Sendable {
  let id = UUID()
  let item: TrainingSequenceDay
  let departure: Date
  let from: Int
  let destination: Int
  let interval: ClosedRange<Double>
}

struct WeekDateGrid: View {
  let calendar: WeekDateCalendar
  let timing: WeekDateTiming
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var visibleWeek: Date?
  @State private var flights: [WeekDateFlight] = []

  var body: some View {
    let placed = Dictionary(
      calendar.page.days.map { (calendar.moves[$0.id] ?? $0.day.date, $0) },
      uniquingKeysWith: { first, _ in first })
    let vacated = Set(
      calendar.page.days.compactMap { calendar.moves[$0.id] != nil ? $0.day.date : nil })
    let moving = Set(flights.map { $0.item.id })
    ScrollView {
      LazyVStack(spacing: 0) {
        ForEach(calendar.weeks, id: \.self) { monday in
          HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { offset in
              let date = TrainingSequenceLayout.adding(days: offset, to: monday)
              let item = placed[date]
              WeekDateButton(
                calendar: calendar, date: date, item: item, vacated: vacated.contains(date),
                waiting: item.map { moving.contains($0.id) } ?? false, timing: timing)
            }
          }
          .id(monday)
        }
      }
      .scrollTargetLayout()
      .overlay {
        GeometryReader { proxy in
          ForEach(flights) { flight in
            WeekDateSlidingCircle(
              flight: flight, width: proxy.size.width, source: flight.item.id == calendar.source.id,
              today: calendar.today
            ) {
              flights.removeAll { $0.id == flight.id }
            }
          }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
      }
    }
    .scrollIndicators(.hidden)
    .scrollPosition(id: $visibleWeek, anchor: .center)
    .frame(maxHeight: min(450, CGFloat(calendar.weeks.count) * MeetPRSpacing.point56))
    .onAppear {
      visibleWeek = TrainingSequenceLayout.monday(containing: calendar.source.day.date)
    }
    .onChange(of: calendar.moves) { old, new in
      flights = transitions(from: old, to: new)
    }
    .onChange(of: reduceMotion) { if reduceMotion { flights = [] } }
  }

  private func transitions(from old: [UUID: Date], to new: [UUID: Date]) -> [WeekDateFlight] {
    guard !reduceMotion, timing.scale > 0, let first = calendar.weeks.first else { return [] }
    let bounds = 0..<(calendar.weeks.count * 7)
    let source = calendar.source
    let ordered = [source] + calendar.page.days.filter { $0.id != source.id }
    let changed = ordered.filter { item in
      let from = old[item.id] ?? item.day.date
      let target = new[item.id] ?? item.day.date
      return from != target
        && bounds.contains(TrainingSequenceLayout.distance(from: first, to: from))
        && bounds.contains(TrainingSequenceLayout.distance(from: first, to: target))
    }
    return changed.enumerated().map { index, item in
      let departure = old[item.id] ?? item.day.date
      return WeekDateFlight(
        item: item, departure: departure,
        from: TrainingSequenceLayout.distance(from: first, to: departure),
        destination: TrainingSequenceLayout.distance(
          from: first, to: new[item.id] ?? item.day.date),
        interval: timing.interval(
          index: index, count: changed.count, movesSource: changed.first?.id == source.id))
    }
  }
}

private struct WeekDateSlidingCircle: View {
  let flight: WeekDateFlight
  let width: CGFloat
  let source: Bool
  let today: Date
  let finish: () -> Void
  @State private var traveling = false

  var body: some View {
    let slot = traveling ? flight.destination : flight.from
    let time = flight.interval
    WeekDateCircle(
      date: flight.departure, today: today, training: true, source: source, moved: true
    )
    .shadow(color: Color.MeetPR.gold900.opacity(0.32), radius: 7, y: 5)
    .position(
      x: (CGFloat(slot % 7) + 0.5) * width / 7,
      y: (CGFloat(slot / 7) + 0.5) * MeetPRSpacing.point56
    )
    .onAppear {
      withAnimation(
        .timingCurve(0.45, 0.05, 0.2, 1, duration: time.upperBound - time.lowerBound)
          .delay(time.lowerBound)
      ) {
        traveling = true
      } completion: {
        finish()
      }
    }
  }
}

struct WeekDateButton: View {
  let calendar: WeekDateCalendar
  let date: Date
  let item: TrainingSequenceDay?
  let vacated: Bool
  let waiting: Bool
  let timing: WeekDateTiming
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.locale) private var locale

  var body: some View {
    let result = calendar.placement(on: date)
    let available = result != .unavailable && result != .beyondPlan
    let source = item?.id == calendar.source.id
    let done = item?.state == .completed
    let animateLanding = !waiting && !reduceMotion
    Button {
      calendar.choose(date)
    } label: {
      WeekDateCircle(
        date: date, today: calendar.today, training: item != nil && !waiting,
        source: source && !waiting, moved: item.map { $0.day.date != date && !waiting } ?? false,
        vacated: vacated && item == nil, done: done, muted: !available && !source && !done
      )
      .keyframeAnimator(initialValue: CGFloat(1), trigger: waiting) { content, scale in
        content.scaleEffect(animateLanding ? scale : 1)
      } keyframes: { _ in
        CubicKeyframe(1.12, duration: timing.landing * 0.4)
        CubicKeyframe(1, duration: timing.landing * 0.6)
      }
      .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.point56)
      .contentShape(.rect)
    }
    // Completed workouts are disabled here but must stay as legible as the week strip.
    .buttonStyle(PressScaleButtonStyle(dimsWhenDisabled: false))
    .disabled(result == .unavailable)
    .accessibilityLabel(accessibility(available: available, selected: source))
    .accessibilityAddTraits(source ? .isSelected : [])
  }

  private func accessibility(available: Bool, selected: Bool) -> String {
    var parts = [WeekDateText.label(date, locale: locale)]
    if date == calendar.today { parts.append(StudentStrings.localized(.allDayToday)) }
    if let item {
      parts.append("W\(item.day.weekNumber)D\(item.dayNumber)")
      parts.append(
        StudentStrings.localized(item.state == .completed ? .calendarDone : .dateCalendarIncomplete)
      )
    }
    parts.append(
      StudentStrings.localized(selected ? .dateCalendarSelected : .dateCalendarUnselected))
    parts.append(
      StudentStrings.localized(available ? .dateCalendarAvailable : .dateCalendarUnavailable))
    return parts.joined(separator: ", ")
  }
}

struct WeekDateCircle: View {
  let date: Date
  let today: Date
  let training: Bool
  let source: Bool
  let moved: Bool
  var vacated = false
  var done = false
  var muted = false
  @Environment(\.locale) private var locale

  var body: some View {
    let number = PlanCalendarDayIdentity.utcCalendar.component(.day, from: date)
    let marked = date == today || number == 1
    let ink = training ? Color.MeetPR.gold900 : Color.MeetPR.textPrimary
    VStack(spacing: 0) {
      if number == 1 {
        Text(WeekDateText.month(date, locale: locale))
          .font(.MeetPR.body(size: MeetPRFontMetrics.size10, weight: .semibold))
          .foregroundStyle(training ? Color.MeetPR.gold900 : Color.MeetPR.textMuted)
      }
      Text(String(number))
        .font(
          .MeetPR.mono(
            size: marked ? MeetPRFontMetrics.size16 : MeetPRFontMetrics.size18,
            weight: training ? .semibold : .medium)
        )
        .foregroundStyle(muted && !training ? Color.MeetPR.textDisabled : ink)
      if date == today {
        Text(StudentStrings.localized(.allDayToday))
          .font(.MeetPR.body(size: MeetPRFontMetrics.size10, weight: .semibold))
          .foregroundStyle(training ? Color.MeetPR.gold900 : Color.MeetPR.goldText)
      }
    }
    .lineLimit(1)
    .minimumScaleFactor(0.55)
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    .frame(width: 44, height: 44)
    .background(training ? Color.MeetPR.gold200 : .clear, in: .circle)
    .overlay {
      if source || moved || vacated {
        Circle().strokeBorder(
          source
            ? Color.MeetPR.gold500
            : (moved ? Color.MeetPR.gold500.opacity(0.65) : Color.MeetPR.textGhost),
          lineWidth: source ? 2.5 : 1.5)
      }
    }
    .overlay(alignment: .bottomTrailing) {
      if done {
        Image(systemName: "checkmark")
          .font(.MeetPR.system(size: MeetPRFontMetrics.size10, weight: .bold))
          .foregroundStyle(Color.MeetPR.inkOnCTAFill)
          .frame(width: 16, height: 16)
          .background(Color.MeetPR.success, in: .circle)
          .overlay { Circle().stroke(Color.MeetPR.surfaceCard, lineWidth: 2) }
          .offset(x: 2, y: 2)
          .accessibilityHidden(true)
      }
    }
    .opacity(muted && training ? 0.5 : 1)
  }
}
