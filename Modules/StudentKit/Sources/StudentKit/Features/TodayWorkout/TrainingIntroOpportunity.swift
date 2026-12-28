import Foundation
import Networking

struct TrainingIntroOpportunity {
  var eligible: Bool
  var bound: Bool
  var movable: Bool
  var planReserved: Bool
  var training: Bool?
  var inProgress = false

  var skipHistory: Bool { bound && training == false }

  func next(seen: Set<TrainingIntro>, consumed: Bool) -> TrainingIntro? {
    guard eligible, bound, !inProgress, !planReserved, !consumed else { return nil }
    if movable && !seen.contains(.dates) { return .dates }
    return training == true && !seen.contains(.history) ? .history : nil
  }
}

@MainActor enum TrainingIntroLaunch {
  static var consumed = false
  private static var checks: [UUID: Task<Bool?, Never>] = [:]

  static func history(studentID: UUID, query: @escaping @MainActor () async -> Bool?) async -> Bool?
  {
    if let check = checks[studentID] { return await check.value }
    let check = Task { await query() }
    checks[studentID] = check
    return await check.value
  }
}

extension WeekDateSession {
  private func introKey(_ intro: TrainingIntro) -> String {
    switch intro {
    case .dates: "meetpr.student_date_calendar.\(studentID)"
    case .history: "meetpr.student_history_picker.\(studentID)"
    }
  }

  var needsHistoryCheck: Bool {
    UserDefaults.standard.string(forKey: introKey(.history)) == nil
  }

  func considerIntro(_ opportunity: TrainingIntroOpportunity) async {
    guard let repository = plans as? any WeekDateRepository else { return }
    if opportunity.skipHistory, needsHistoryCheck {
      acknowledge(.history)
    }
    guard opportunity.eligible, opportunity.bound, !opportunity.inProgress,
      !opportunity.planReserved
    else {
      intro = nil
      return
    }
    let local = Set(
      TrainingIntro.allCases.filter {
        UserDefaults.standard.string(forKey: introKey($0)) != nil
      })
    guard !introReadFailed,
      opportunity.next(seen: local, consumed: TrainingIntroLaunch.consumed) != nil
    else { return }
    do {
      let seen = try await repository.seenTrainingIntros(studentID: studentID)
      guard !Task.isCancelled, !TrainingIntroLaunch.consumed else { return }
      for key in seen { UserDefaults.standard.set("seen", forKey: introKey(key)) }
      if let next = opportunity.next(seen: seen.union(local), consumed: false) {
        TrainingIntroLaunch.consumed = true
        intro = next
      }
    } catch {
      if !Task.isCancelled { introReadFailed = true }
    }
  }

  func acknowledgeIntro() {
    guard let intro else { return }
    self.intro = nil
    acknowledge(intro)
  }

  private func acknowledge(_ card: TrainingIntro) {
    UserDefaults.standard.set("pending", forKey: introKey(card))
    Task { await retryIntro() }
  }

  func retryIntro() async {
    guard let repository = plans as? any WeekDateRepository else { return }
    for card in TrainingIntro.allCases
    where UserDefaults.standard.string(forKey: introKey(card)) == "pending" {
      do {
        try await repository.markTrainingIntroSeen(card, studentID: studentID)
        UserDefaults.standard.set("seen", forKey: introKey(card))
      } catch {
        // Even a legacy server's 400 keeps this device acknowledged. Retry at next launch.
      }
    }
  }
}
