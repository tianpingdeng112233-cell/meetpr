import Foundation

struct MeetEntryPresentation {
  enum Row { case pending, results, empty }
  let resultCount: Int
  let target: MeetTarget?
  let today: String

  var row: Row {
    if let target, !target.recorded, target.competitionDate < today { return .pending }
    return resultCount > 0 ? .results : .empty
  }

  func reminds(firstRun: String, dismissed: Set<String>) -> Bool {
    guard row == .pending, let date = target?.competitionDate else { return false }
    return date >= firstRun && !dismissed.contains(date)
  }
}

/// The cutoff is device-wide and starts even when the first launch is signed out.
@MainActor public enum MeetResultFirstLaunch {
  @discardableResult public static func record() -> String {
    record(in: .standard)
  }

  static func record(in defaults: UserDefaults) -> String {
    let key = "meetResult.firstLaunchDay"
    if let stored = defaults.string(forKey: key) { return stored }
    let today = DateOnly.string(from: Date())
    defaults.set(today, forKey: key)
    return today
  }
}
