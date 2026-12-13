import Foundation

/// Center in week/weekday coordinates. The visible grid never allocates offscreen months.
struct CalendarViewport: Equatable, Sendable {
  private let calendar: Calendar
  private var monday: Date
  private(set) var column: CGFloat = 3.5
  private(set) var row: CGFloat = 0.5
  private(set) var scale: CGFloat = 1
  private var minimumRows: CGFloat = 5

  init(date: Date, calendar: Calendar) {
    var local = calendar
    local.firstWeekday = 2
    self.calendar = local
    monday = date
    jump(to: date, overview: false)
  }

  var centerDate: Date { date(week: Int(floor(row)), weekday: Int(floor(column))) }
  var overview: Bool { scale < 0.01 }
  var compact: Bool { scale < 0.2 }

  func date(week: Int, weekday: Int) -> Date {
    calendar.date(byAdding: .day, value: 7 * week + weekday, to: monday) ?? monday
  }

  func tile(in size: CGSize) -> CGSize {
    let small = max(size.height / minimumRows, 86)
    return CGSize(
      width: size.width / 7 + size.width * (0.82 - 1.0 / 7.0) * scale,
      height: small + (max(size.height * 0.81, 306) - small) * scale)
  }

  mutating func jump(to date: Date, overview: Bool) {
    let target: Date
    if overview, let month = calendar.dateInterval(of: .month, for: date) {
      let first = calendar.dateInterval(of: .weekOfYear, for: month.start)?.start ?? month.start
      let length = calendar.dateComponents([.day], from: first, to: month.end).day ?? 35
      let weeks = (length + 6) / 7
      minimumRows = CGFloat(max(5, weeks))
      target = first
      column = 3.5
      row = CGFloat(weeks) / 2
    } else {
      target = date
      column = CGFloat((calendar.component(.weekday, from: date) + 5) % 7) + 0.5
      row = 0.5
    }
    monday = calendar.dateInterval(of: .weekOfYear, for: target)?.start ?? target
    scale = overview ? 0 : 1
  }

  mutating func drag(_ translation: CGSize, in size: CGSize) {
    let cell = tile(in: size)
    column -= translation.width / max(1, cell.width)
    row -= translation.height / cell.height
    constrain(in: size)
  }

  mutating func zoom(_ amount: CGFloat, around anchor: CGPoint, in size: CGSize) {
    let old = tile(in: size)
    guard old.width > 0, size.width > 0 else { return }
    let width = amount * old.width
    scale = min(1.2, max(0, (width / size.width - 1 / 7) / (0.82 - 1 / 7)))
    let new = tile(in: size)
    column += (anchor.x - size.width / 2) * (1 / old.width - 1 / new.width)
    row += (anchor.y - size.height / 2) * (1 / old.height - 1 / new.height)
    constrain(in: size)
  }

  private mutating func constrain(in size: CGSize) {
    let half = size.width / max(1, tile(in: size).width) / 2
    let bound = scale > 0.8 ? 0.5 : min(3.5, half)
    column = min(7 - bound, max(bound, column))
  }
}
