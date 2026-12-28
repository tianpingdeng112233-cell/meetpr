import Foundation

private struct TrainingDates: Decodable, Sendable {
  struct Row: Decodable, Sendable {
    let studentId: UUID
    let loggedDate: String
  }
  let logs: [Row]
}

extension APIClient {
  private func validDay(_ value: String) -> Bool {
    let style = Date.ISO8601FormatStyle().year().month().day()
    guard let date = try? Date(value, strategy: style) else { return false }
    return date.formatted(style) == value
  }

  /// Query only the date fields. Do not replace training caches with a partial ledger.
  public func hasEarlierTraining(studentID: UUID, today: String, token: String) async throws -> Bool
  {
    let dates: TrainingDates = try await get(
      path: "/students/\(studentID)/sets",
      queryItems: [
        URLQueryItem(name: "from", value: "1900-01-01"),
        URLQueryItem(name: "to", value: today),
        URLQueryItem(name: "scope", value: "all"),
      ], accessToken: token)
    for row in dates.logs {
      guard row.studentId == studentID, validDay(row.loggedDate) else {
        throw APIError.invalidResponse
      }
      if row.loggedDate < today { return true }
    }

    var cursor = 0
    while true {
      try Task.checkCancellation()
      let page = try await selfPage(after: cursor, token: token)
      for change in page.workouts {
        guard let workout = change.workout else { continue }
        guard validDay(workout.workoutDate) else { throw APIError.invalidResponse }
        if workout.workoutDate < today, workout.exercises.contains(where: { !$0.sets.isEmpty }) {
          return true
        }
      }
      guard page.hasMore else { return false }
      guard page.next > cursor else { throw APIError.invalidResponse }
      cursor = page.next
    }
  }
}

extension APIClient {
  public func seenUpdateNumber(accessToken: String) async throws -> Int {
    struct Intros: Decodable { let seen: [String] }
    let result: Intros = try await get(path: "/me/intros", accessToken: accessToken)
    let prefix = "student_update_"
    return result.seen.compactMap { key -> Int? in
      guard key.hasPrefix(prefix), let number = Int(key.dropFirst(prefix.count)),
        number > 0, key == prefix + String(number)
      else { return nil }
      return number
    }.max() ?? 0
  }

  public func markUpdateSeen(_ number: Int, accessToken: String) async throws {
    try await putNoContent(
      path: "/me/intros/student_update_\(number)", body: [String: String](),
      accessToken: accessToken)
  }
}
