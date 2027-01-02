import Foundation
import Testing

@testable import StudentKit

extension UpdateNoteTests {
  @Test func daySkipUpdateAudienceAndOrder() {
    func pages(coached: Bool = true, bound: Bool = true) -> [UpdateNote] {
      UpdateNote.unread(
        UpdateNote.manifest, through: 1,
        for: UpdateAudienceState(
          coached: coached, bound: bound, hasHistory: true, daySkipEnabled: true))
    }
    #expect(pages().map(\.number) == [3, 2, 2])
    #expect(pages().first?.title == StudentStrings.localized(.skipUpdate))
    #expect(pages(coached: false).isEmpty)
    #expect(pages(bound: false).isEmpty)
  }
}

extension UpdateNoteSessionTests {
  @Test func lateSkipFlagStillShowsSkipAfterFailureWasAcknowledged() async throws {
    let student = UUID()
    let defaults = try #require(UserDefaults(suiteName: student.uuidString))
    defer { defaults.removePersistentDomain(forName: student.uuidString) }
    let server = NotesServer(remote: 1)
    let session = UpdateNotesSession(
      studentID: student, repository: server, defaults: defaults, launch: UpdateLaunch())
    await session.prepare()
    session.consider(eligible: true, bound: true, planPresented: false)
    #expect(session.pages.map(\.number) == [2, 2])
    #expect(session.pages.map(\.demo) == [.failure, .videoLength])
    await server.recover()
    await session.acknowledge()
    #expect(await server.writes == [2])
    let next = UpdateNotesSession(
      studentID: student, repository: server, defaults: defaults, launch: UpdateLaunch())
    await next.prepare()
    next.consider(eligible: true, bound: true, planPresented: false, daySkipEnabled: true)
    #expect(next.pages.map(\.demo) == [.daySkip])
    await next.acknowledge()
    #expect(await server.writes == [2, 3])
  }

  @Test func videoUpdateLeavesDaySkipUnreadUntilEnabled() async throws {
    let student = UUID()
    let defaults = try #require(UserDefaults(suiteName: student.uuidString))
    defer { defaults.removePersistentDomain(forName: student.uuidString) }
    let server = NotesServer(remote: 1)
    await server.recover()
    func launch(skip: Bool) async -> UpdateNotesSession {
      let session = UpdateNotesSession(
        studentID: student, repository: server, defaults: defaults, launch: UpdateLaunch())
      await session.prepare()
      session.consider(eligible: true, bound: true, planPresented: false, daySkipEnabled: skip)
      return session
    }
    let first = await launch(skip: false)
    #expect(first.pages.map(\.demo) == [.failure, .videoLength])
    await first.acknowledge()
    #expect(await server.writes == [2])
    #expect(await launch(skip: false).pages.isEmpty)
    let later = await launch(skip: true)
    #expect(later.pages.map(\.demo) == [.daySkip])
    await later.acknowledge()
    #expect(await server.writes == [2, 3])
    #expect(await launch(skip: true).pages.isEmpty)
  }
}
