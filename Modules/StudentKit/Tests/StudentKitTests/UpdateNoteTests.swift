import Foundation
import Networking
import Testing
import ViewInspector

@testable import StudentKit

struct UpdateNoteTests {
  @Test func skippedReleasesKeepManifestOrderWithinNewestFive() {
    let pages = [1, 2, 1, 2, 1, 2].enumerated().map { index, number in
      UpdateNote(
        number: number, title: String(index), caption: "", demo: .dates, audience: .boundCoach)
    }
    let student = UpdateAudienceState(coached: true, bound: true, hasHistory: true)
    #expect(
      UpdateNote.unread(pages, through: 0, for: student).map(\.title) == ["1", "3", "5", "0", "2"])
    #expect(UpdateNote.unread(pages, through: 1, for: student).map(\.title) == ["1", "3", "5"])
    #expect(UpdateNote.unread(pages, through: 2, for: student).isEmpty)
  }
}

@MainActor
struct UpdateNoteSessionTests {
  @Test func interruptedAndAcknowledgedLaunches() async throws {
    let account = UUID()
    let suite = account.uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let server = NotesServer()
    func launch() -> UpdateNotesSession {
      UpdateNotesSession(
        studentID: account, repository: server, defaults: defaults, launch: UpdateLaunch())
    }
    let first = launch()
    await first.prepare()
    first.consider(eligible: false, bound: true, planPresented: false)
    #expect(first.pages.isEmpty)
    first.consider(eligible: true, bound: true, planPresented: false, daySkipEnabled: true)
    #expect(
      first.pages.map(\.demo) == [.daySkip, .failure, .videoLength, .dates, .history])
    let second = launch()
    await second.prepare()
    second.consider(eligible: true, bound: true, planPresented: false, daySkipEnabled: true)
    #expect(second.pages.first?.demo == .daySkip)
    await second.acknowledge()
    #expect(second.pages.isEmpty)
    #expect(await server.writes == [3])
    await server.recover()
    let third = launch()
    await third.prepare()
    third.consider(eligible: true, bound: true, planPresented: false)
    #expect(third.pages.isEmpty)
    #expect(await server.writes == [3, 3])
    await launch().prepare()
    #expect(await server.writes == [3, 3])
  }
}

private actor NotesServer: UpdateNotesRepository {
  var writes: [Int] = []
  var legacy = true
  func recover() { legacy = false }
  var reads = 0
  let remote: Int?
  let history: Bool?

  init(remote: Int? = 0, history: Bool? = true) {
    self.remote = remote
    self.history = history
  }

  func seenUpdateNumber(studentID: UUID) async throws -> Int {
    reads += 1
    guard let remote else { throw URLError(.notConnectedToInternet) }
    return remote
  }

  func hasTraining(studentID: UUID, before today: String) async throws -> Bool {
    guard let history else { throw URLError(.notConnectedToInternet) }
    return history
  }

  func markUpdateSeen(_ number: Int, studentID: UUID) async throws {
    writes.append(number)
    if legacy { throw APIError.httpStatus(400, Data()) }
  }
}

extension UpdateNoteTests {
  @Test func audienceDoesNotTreatUnknownHistoryAsNewOrEligible() {
    for state in [
      UpdateAudienceState(coached: true, bound: false, hasHistory: true),
      .init(coached: false, bound: true, hasHistory: true),
      .init(coached: true, bound: true, hasHistory: nil),
      .init(coached: true, bound: true, hasHistory: false),
    ] {
      #expect(UpdateNote.unread(UpdateNote.manifest, through: 0, for: state).isEmpty)
    }
  }

  @Test func historyUsesBothSourcesAndContinuesPastTombstones() async throws {
    let student = UUID()
    func check(coach: String, independent: String) async throws -> Bool {
      let api = APIClient { request in
        let json: String
        if request.url?.path.hasSuffix("/sets") == true {
          #expect(request.url?.query?.contains("scope=all") == true)
          json = """
            {"logs":[{"student_id":"\(student)","logged_date":"\(coach)"}]}
            """
        } else if request.url?.query?.contains("after=0") == true {
          #expect(coach == "2026-12-28")
          json = """
            {"workouts":[{"id":"\(UUID())","revision":1,"deleted":true}],"next":8,"has_more":true}
            """
        } else {
          #expect(request.url?.query?.contains("after=8") == true)
          json = """
            {"workouts":[{"id":"\(UUID())","revision":1,"workout_date":"\(independent)",
            "started_at":"2026-12-27T11:00:00Z","paused_seconds":0,"backfilled":false,
            "exercises":[{"exercise_id":"\(UUID())","sets":[{"is_warmup":false,
            "reps":5,"failed":false,"completed_at":"2026-12-27T11:30:00Z"}]}]}],
            "next":9,"has_more":false}
            """
        }
        return APIResponse(data: Data(json.utf8), statusCode: 200)
      }
      let repository = BackendStudentPlanRepository(
        api: api, session: AddedCacheSession(student: student))
      return try await repository.hasTraining(studentID: student, before: "2026-12-28")
    }
    #expect(try await check(coach: "2026-12-27", independent: "2026-12-28"))
    #expect(try await check(coach: "2026-12-28", independent: "2026-12-27"))
    #expect(try await !check(coach: "2026-12-28", independent: "2026-12-28"))
  }
}

extension UpdateNoteSessionTests {
  @Test func switchingAccountsSharesTheLaunchButNotTheReceipt() async throws {
    let firstID = UUID()
    let secondID = UUID()
    let defaults = try #require(UserDefaults(suiteName: firstID.uuidString))
    defer { defaults.removePersistentDomain(forName: firstID.uuidString) }
    let launch = UpdateLaunch()
    let first = UpdateNotesSession(
      studentID: firstID, repository: NotesServer(), defaults: defaults, launch: launch)
    await first.prepare()
    first.consider(eligible: true, bound: true, planPresented: false)
    #expect(first.isPresented)
    await first.acknowledge()

    let server = NotesServer()
    let second = UpdateNotesSession(
      studentID: secondID, repository: server, defaults: defaults, launch: launch)
    await second.prepare()
    second.consider(eligible: true, bound: true, planPresented: false)
    #expect(!second.isPresented)
    #expect(await server.writes.isEmpty)

    let next = UpdateNotesSession(
      studentID: secondID, repository: server, defaults: defaults, launch: UpdateLaunch())
    await next.prepare()
    next.consider(eligible: true, bound: true, planPresented: false)
    #expect(next.isPresented)
    #expect(await server.writes.isEmpty)
  }

  @Test func newAccountIsSilentlyAcknowledgedEvenWithoutTrainingTab() async throws {
    let student = UUID()
    let defaults = try #require(UserDefaults(suiteName: student.uuidString))
    defer { defaults.removePersistentDomain(forName: student.uuidString) }
    let server = NotesServer(history: false)
    await server.recover()
    let first = UpdateNotesSession(
      studentID: student, repository: server, defaults: defaults, launch: UpdateLaunch())
    await first.prepare()
    #expect(await server.writes == [2])
    let next = UpdateNotesSession(
      studentID: student, repository: NotesServer(), defaults: defaults, launch: UpdateLaunch())
    await next.prepare()
    next.consider(eligible: true, bound: true, planPresented: false)
    #expect(next.pages.isEmpty)
  }

  @Test func failuresAreQuietAndOnlyCheckedOncePerAccount() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let launch = UpdateLaunch()
    for server in [NotesServer(remote: nil), NotesServer(history: nil)] {
      let student = UUID()
      for _ in 0..<2 {
        let session = UpdateNotesSession(
          studentID: student, repository: server, defaults: defaults, launch: launch)
        await session.prepare()
        session.consider(eligible: true, bound: true, planPresented: false)
        #expect(session.pages.isEmpty)
      }
      #expect(await server.reads == 1)
      #expect(await server.writes.isEmpty)
      let next = UpdateNotesSession(
        studentID: student, repository: NotesServer(), defaults: defaults, launch: UpdateLaunch())
      await next.prepare()
      next.consider(eligible: true, bound: true, planPresented: false)
      #expect(next.pages.count == 5)
    }
  }

  @Test func planPriorityUnboundAndRemoteReceipt() async throws {
    let student = UUID()
    let defaults = try #require(UserDefaults(suiteName: student.uuidString))
    defer { defaults.removePersistentDomain(forName: student.uuidString) }
    let server = NotesServer()
    let session = UpdateNotesSession(
      studentID: student, repository: server, defaults: defaults, launch: UpdateLaunch())
    await session.prepare()
    session.consider(eligible: true, bound: false, planPresented: false)
    #expect(session.pages.isEmpty)
    session.consider(eligible: true, bound: true, planPresented: false, planReserved: true)
    #expect(session.pages.isEmpty)
    session.consider(eligible: true, bound: true, planPresented: true)
    session.consider(eligible: true, bound: true, planPresented: false)
    #expect(session.pages.isEmpty)
    #expect(await server.writes.isEmpty)
    let anotherDevice = UpdateNotesSession(
      studentID: student, repository: NotesServer(remote: 3), defaults: defaults,
      launch: UpdateLaunch())
    await anotherDevice.prepare()
    anotherDevice.consider(eligible: true, bound: true, planPresented: false)
    #expect(anotherDevice.pages.isEmpty)
    let otherAccount = UpdateNotesSession(
      studentID: UUID(), repository: server, defaults: defaults, launch: UpdateLaunch())
    await otherAccount.prepare()
    otherAccount.consider(eligible: true, bound: true, planPresented: false)
    #expect(otherAccount.pages.count == 5)
    otherAccount.consider(eligible: false, bound: true, planPresented: false)
    otherAccount.consider(eligible: true, bound: true, planPresented: false)
    #expect(otherAccount.pages.isEmpty)
  }
}

extension UpdateNoteSessionTests {
  @Test(arguments: [false, true])
  func pendingDeletionCancelsOnlyTheMatchingSavedSet(anotherSet: Bool) async throws {
    let student = UUID()
    let defaults = try #require(UserDefaults(suiteName: student.uuidString))
    defer { defaults.removePersistentDomain(forName: student.uuidString) }
    let storage = MemorySetSyncStorage()
    let queue = try SetSyncQueue(studentID: student, storage: storage) { _ in .deleted }
    let day = UUID()
    let row = SetSyncQueueTests.draft()
    try queue.enqueue(dayID: day, trainingDate: .now, draft: row, loggedDate: "2020-01-01")
    if anotherSet {
      try queue.enqueue(
        dayID: day, trainingDate: .now, draft: SetSyncQueueTests.draft(), loggedDate: "2020-01-01")
    }
    try queue.enqueue(dayID: day, trainingDate: .now, draft: row, deleting: true)

    let server = NotesServer(history: false)
    let session = UpdateNotesSession(
      studentID: student, repository: server, defaults: defaults, launch: UpdateLaunch())
    await session.prepare(storage: storage)
    session.consider(eligible: true, bound: true, planPresented: false)
    #expect(session.isPresented == anotherSet)
    #expect(await server.writes == (anotherSet ? [] : [2]))
  }

  @Test func pendingRecordPreventsSilentAcknowledgement() async throws {
    let student = UUID()
    let defaults = try #require(UserDefaults(suiteName: student.uuidString))
    defer { defaults.removePersistentDomain(forName: student.uuidString) }
    let storage = MemorySetSyncStorage()
    let queue = try SetSyncQueue(studentID: student, storage: storage) { _ in .deleted }
    try queue.enqueue(
      dayID: UUID(), trainingDate: .now, draft: SetSyncQueueTests.draft(),
      loggedDate: "2020-01-01")
    let server = NotesServer(history: false)
    let session = UpdateNotesSession(
      studentID: student, repository: server, defaults: defaults,
      launch: UpdateLaunch())
    await session.prepare(storage: storage)
    session.consider(eligible: true, bound: true, planPresented: false)
    #expect(session.pages.count == 5)
    session.dismiss()
    await session.acknowledge()
    #expect(session.pages.isEmpty)
    #expect(await server.writes.isEmpty)
    let reopened = UpdateNotesSession(
      studentID: student, repository: server, defaults: defaults, launch: UpdateLaunch())
    await reopened.prepare(storage: storage)
    reopened.consider(eligible: true, bound: true, planPresented: false)
    #expect(reopened.isPresented)
  }
}

extension UpdateNoteTests {
  @Test func invalidDatesAreNotNewAccounts() async {
    let student = UUID()
    let api = APIClient { _ in
      let json = #"{"logs":[{"student_id":"\#(student)","logged_date":"0000-00-00"}]}"#
      return APIResponse(data: Data(json.utf8), statusCode: 200)
    }
    let result = try? await api.hasEarlierTraining(
      studentID: student, today: "2026-12-28", token: "test")
    #expect(result == nil)
  }
}

extension UpdateNoteSessionTests {
  @Test func unsentSelfWorkoutPreventsSilentAcknowledgement() async throws {
    let student = UUID()
    let defaults = try #require(UserDefaults(suiteName: student.uuidString))
    let file = URL.temporaryDirectory.appending(path: student.uuidString)
    defer {
      defaults.removePersistentDomain(forName: student.uuidString)
      try? FileManager.default.removeItem(at: file)
    }
    let api = APIClient { _ in throw URLError(.notConnectedToInternet) }
    let store = SelfTrainStore(student: student, file: file, api: api, token: { "test" })
    defer { store.stop() }
    let set = SelfSet(reps: 5, completed: .now)
    let move = SelfMove(id: UUID(), sets: [set])
    await store.start(SelfWorkout(start: .now, exercises: [move], past: "2020-01-01"))
    let server = NotesServer(history: false)
    let session = UpdateNotesSession(
      studentID: student, repository: server, defaults: defaults, launch: UpdateLaunch())
    await session.prepare(selfTrain: store)
    session.consider(eligible: true, bound: true, planPresented: false, coached: false)
    #expect(session.pages.isEmpty)
    #expect(await server.writes.isEmpty)
    session.consider(eligible: true, bound: true, planPresented: false)
    #expect(session.pages.count == 5)
  }

  @Test func demoSimulatesAudienceWithoutWritingAReceipt() async throws {
    let student = UUID()
    let defaults = try #require(UserDefaults(suiteName: student.uuidString))
    defer { defaults.removePersistentDomain(forName: student.uuidString) }
    let server = NotesServer()
    let session = UpdateNotesSession(
      studentID: student, repository: server, defaults: defaults, launch: UpdateLaunch(), demo: true
    )
    await session.prepare()
    session.consider(eligible: true, bound: false, planPresented: false)
    #expect(session.pages.count == 5)
    await session.acknowledge()
    #expect(await server.writes.isEmpty)
    #expect(await server.reads == 0)
  }

  @Test func buttonUsesNextThenGotIt() throws {
    var taps = 0
    let next = UpdateNotesButton(last: false) { taps += 1 }
    try next.inspect().find(button: StudentStrings.localized(.updateNext)).tap()
    let last = UpdateNotesButton(last: true) { taps += 1 }
    try last.inspect().find(button: StudentStrings.acknowledge).tap()
    #expect(taps == 2)
  }
}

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
