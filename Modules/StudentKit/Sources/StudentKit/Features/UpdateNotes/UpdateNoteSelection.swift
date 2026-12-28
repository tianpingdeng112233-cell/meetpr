struct UpdateAudienceState: Sendable {
  let coached: Bool
  let bound: Bool
  let hasHistory: Bool?

  func matches(_ audience: UpdateNote.Audience) -> Bool {
    switch audience {
    case .boundCoach: coached && bound
    }
  }
}

extension UpdateNote {
  static func unread(_ manifest: [Self], through seen: Int, for student: UpdateAudienceState)
    -> [Self]
  {
    guard student.hasHistory == true else { return [] }
    let applicable = manifest.filter { $0.number > seen && student.matches($0.audience) }
    return Array(applicable.sorted { $0.number > $1.number }.prefix(5))
  }
}
