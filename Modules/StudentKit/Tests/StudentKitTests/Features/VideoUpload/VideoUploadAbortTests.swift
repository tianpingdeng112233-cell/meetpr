import Foundation
import Testing

@testable import StudentKit

@Test func abortDiagnosticsSurviveRestartAndDeduplicateAcrossRemoteSessions() throws {
  let video = UUID()
  let student = UUID()
  let first = UUID()
  let second = UUID()
  var ledger = VideoAbortDiagnostics()
  ledger.track(first, recordID: video, studentID: student)
  let firstReport = ledger.claim("video.upload.abort_http503", remoteID: first, alreadyReported: [])
  #expect(firstReport)
  var restarted = try JSONDecoder().decode(
    VideoAbortDiagnostics.self, from: JSONEncoder().encode(ledger))
  restarted.finish(first)
  restarted.track(second, recordID: video, studentID: student)
  #expect(restarted.student(for: second) == student)
  let repeated = restarted.claim(
    "video.upload.abort_http503", remoteID: second, alreadyReported: [])
  #expect(!repeated)
  let newReason = restarted.claim(
    "video.upload.abort_http429", remoteID: second, alreadyReported: [])
  #expect(newReason)
  #expect(restarted.idleRecordIDs.isEmpty)
  restarted.finish(second)
  #expect(restarted.idleRecordIDs == [video])
}
