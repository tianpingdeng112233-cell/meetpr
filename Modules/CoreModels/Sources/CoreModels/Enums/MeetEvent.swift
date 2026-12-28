/// The discipline of one meet result or a student's target meet.
public enum MeetEvent: String, Codable, Hashable, Sendable, CaseIterable {
  case threeLift = "three_lift"
  case bench
  case deadlift
}
