enum StudentAddedLogError: Error, Sendable {
  case dayConflict, coachFeedback, videoRemovalPending, unavailable
}
