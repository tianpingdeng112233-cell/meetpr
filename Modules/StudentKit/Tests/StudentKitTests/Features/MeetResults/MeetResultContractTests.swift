import CoreModels
import Foundation
import Networking
import RepositoryContracts
import Testing
import ViewInspector

@testable import StudentKit

#if os(macOS)
  import AppKit
  import SwiftUI
#endif

@Test func meetDraftEncodesSkippedAttemptsAndNoLiftExplicitly() throws {
  var draft = MeetResultDraft(profileGender: nil)
  draft.name = "Club Open"
  draft.weightClass = "76"
  draft.bodyweight = "75,40"
  draft.noResult = [.deadlift]
  draft.bestWeights = [.squat: "192.5", .bench: "100"]
  #expect(draft.request == nil)
  draft.chosenGender = .female
  func json() throws -> [String: Any] {
    let data = try MeetPRCodec.encoder.encode(try #require(draft.request))
    return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
  }
  let best = try json()
  #expect((best["best"] as? [String: Any])?["deadlift"] is NSNull)
  #expect(best["event"] == nil)
  #expect(best["gender"] as? String == "female")
  #expect(best["bodyweight_kg"] as? String == "75.40")
  draft.mode = .attempts
  draft.cells[0].weightKg = "192.5"
  draft.cells[0].lights = "rww"
  let withLights = try json()
  let attempts = try #require(withLights["attempts"] as? [[String: Any]])
  #expect(attempts.count == 9)
  #expect(attempts[0]["lights"] as? String == "rww")
  #expect(attempts[0]["good"] == nil)
  #expect(attempts[1]["weight_kg"] is NSNull)
  #expect(withLights["best"] is NSNull)
  draft.lightsRecorded = false
  let noLights = try #require(try json()["attempts"] as? [[String: Any]])
  #expect(noLights[0]["good"] as? Bool == true)
  #expect(noLights[0]["lights"] == nil)
  draft.cells[0].weightKg = "600.5"
  #expect(draft.request == nil)
}

@Test func meetEditDraftTrimsFractionalZerosAndPreservesMissingWeights() throws {
  let response = """
    {"id":"00000000-0000-0000-0000-000000000001","name":"Club Open","meet_date":"2026-12-05",
     "federation":"IPF","weight_class":"93","equipment":"raw","entry_mode":"attempts",
     "bodyweight_kg":"92.40","squat_best_kg":"200.00","bench_best_kg":"162.50",
     "deadlift_best_kg":null,
     "is_total_pr":false,"lights_recorded":false,"from_target":false,
     "attempts":[{"lift":"squat","attempt_no":1,"weight_kg":"200.00","good":true},
                 {"lift":"bench","attempt_no":2,"weight_kg":"162.50","good":true},
                 {"lift":"deadlift","attempt_no":3,"weight_kg":null}],
     "records":{"total":false,"squat":false,"bench":false,"deadlift":false}}
    """
  let detail = try MeetPRCodec.decoder.decode(MeetResultDetail.self, from: Data(response.utf8))
  var draft = MeetResultDraft(profileGender: "male", detail: detail)
  #expect(draft.bodyweight == "92.4")
  #expect(draft.bestWeights == [.squat: "200", .bench: "162.5"])
  #expect(draft.noResult == [.deadlift])
  #expect(draft.cells.map(\.weightKg) == ["200", nil, nil, nil, "162.5", nil, nil, nil, nil])
  let request = try #require(draft.request)
  #expect(request.bodyweightKg == "92.40")
  #expect(request.attempts[0].weightKg == "200.00")
  #expect(request.attempts[4].weightKg == "162.50")
  #expect(request.attempts[8].weightKg == nil)
  draft.mode = .best
  draft.bestWeights[.squat] = "202,5"
  draft.bodyweight = "92,45"
  let edited = try #require(draft.request)
  #expect(edited.best?["squat"] == "202.5")
  #expect(edited.best?["bench"] == "162.50")
  #expect(edited.bodyweightKg == "92.45")
}

@Test func meetFormShowsSaveHintOnlyForNewResults() throws {
  let detail = try MeetPRCodec.decoder.decode(MeetResultDetail.self, from: Data(meetResponse.utf8))
  #expect(MeetResultDraft(profileGender: "female").showsSaveHint)
  #expect(!MeetResultDraft(profileGender: "female", detail: detail).showsSaveHint)
}

@Test func meetRecordsUseReturnedFlagsAndPreviousTotalDelta() throws {
  let detail = try MeetPRCodec.decoder.decode(MeetResultDetail.self, from: Data(meetResponse.utf8))
  #expect(detail.records.message == meetText(.recordAll))
  #expect(MeetRecords(total: false, squat: false, bench: false, deadlift: false).message == nil)
  let partial = MeetRecords(total: false, squat: true, bench: false, deadlift: true)
  #expect(partial.lifts == [.squat, .deadlift])
  #expect(detail.previousTotalDeltaKg == "20.00")
}

#if os(macOS)
  @MainActor @Test func meetResultsAddNoInteractivePointsToTrainingCharts() async throws {
    let list = Data(#"{"items":[\#(meetResponse)]}"#.utf8)
    let repo = BackendOnboardingRepository(
      api: APIClient(transport: { _ in APIResponse(data: list, statusCode: 200) }),
      session: MeetFixtureSession())
    let id = StudentDemoSeed.studentID
    let model = ProgressDataModel(
      studentID: id,
      plans: InMemoryStudentPlanRepository(
        store: TestStudentPlanStore(seed: [id: StudentDemoSeed.makePlanView()])),
      logs: InMemoryStudentTrainingLogRepository(),
      e1rm: InMemoryE1RMRepository(seedPoints: StudentDemoSeed.makeE1RMHistory(studentID: id)),
      onboarding: nil, feedback: nil)
    await model.load()

    let store = MeetResultStore(studentID: id, onboarding: repo)
    let emptyStore = MeetResultStore(studentID: id, onboarding: repo)
    await store.load()
    try #require(store.list?.items.count == 1)

    func checkChart(_ chart: some View) throws {
      let training = focusableControls(chart, store: emptyStore)
      let loaded = focusableControls(chart, store: store)
      try #require(training > 0)
      #expect(loaded == training)
    }

    let total = model.total(range: .all)
    try #require(total.state == .chart)
    try checkChart(GrowthTotalCard(presentation: total, range: .all, onCycleRange: {}))
    for family in LiftFamily.allCases {
      let snapshot = model.snapshot(family: family, range: .all)
      try #require(snapshot.cardState == .chart)
      try checkChart(
        GrowthE1RMCard(
          snapshot: snapshot, range: .all, isGlobalTrainingEmpty: false,
          onOpenTraining: {}, onCycleRange: {}, onSelectPoint: { _ in }))
    }
  }

  @MainActor private func focusableControls(_ chart: some View, store: MeetResultStore) -> Int {
    _ = NSApplication.shared
    let host = NSHostingView(rootView: chart.environment(store).frame(width: 350))
    let window = NSWindow(
      contentRect: CGRect(origin: .zero, size: host.fittingSize),
      styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = host
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    window.layoutIfNeeded()
    window.displayIfNeeded()
    // A selectable meet point adds a button to the native keyboard navigation loop.
    window.recalculateKeyViewLoop()
    var visited = Set<ObjectIdentifier>()
    var next = host.nextKeyView
    while let view = next, view !== host, visited.insert(ObjectIdentifier(view)).inserted {
      next = view.nextKeyView
    }
    return visited.count
  }
#endif

private let meetResponse = makeMeetResponse(
  squat: "192.50", bench: "100", deadlift: "220", total: "512.50", points: "101.42")

private func makeMeetResponse(
  squat: String, bench: String, deadlift: String, total: String, points: String
) -> String {
  """
  {"id":"00000000-0000-0000-0000-000000000001","name":"Club Open","meet_date":"2026-12-05",
   "federation":"IPF","weight_class":"76","bodyweight_kg":"75.40","equipment":"raw","place":3,
   "entry_mode":"best","lights_recorded":false,"from_target":true,"attempts":[],"is_total_pr":true,
   "squat_best_kg":"\(squat)","bench_best_kg":"\(bench)",
     "deadlift_best_kg":"\(deadlift)","total_kg":"\(total)",
   "gl_points":"\(points)","records":{"total":true,"squat":true,"bench":true,"deadlift":true},
   "previous_total_delta_kg":"20.00"}
  """
}

@MainActor @Test func meetRepositorySaveClearsTargetAndMissingRouteHidesEntry() async throws {
  let requests = MeetFixtureTransport()
  let repo = BackendOnboardingRepository(
    api: APIClient(transport: { await requests.response($0) }),
    session: MeetFixtureSession())
  let store = MeetResultStore(studentID: UUID(), onboarding: repo)
  await store.load()
  let target = try #require(store.list?.target)
  var draft = MeetResultDraft(profileGender: "female", target: target)
  #expect(draft.federation == .ipf && draft.weightClass == "76")
  draft.name = "Club Open"
  draft.bodyweight = "75.40"
  draft.bestWeights = [.squat: "192.5", .bench: "100", .deadlift: "220"]
  let request = try #require(draft.request)
  #expect(request.fromTarget)
  let result = try await store.save(request, id: nil)
  #expect(store.list?.target == nil)
  #expect(store.list?.best?.totalKg == "512.50")
  _ = try await repo.meetResult(id: result.summary.id)
  _ = try await store.save(request, id: result.summary.id)
  await requests.disableRoute()
  await store.load()
  #expect(store.list == nil)
  #expect(await requests.methods == ["GET", "POST", "GET", "PUT", "GET"])
}

@MainActor @Test func meetArchiveReadsEditedResultForSameID() async throws {
  let original = makeMeetResponse(
    squat: "240", bench: "157.5", deadlift: "280", total: "677.50", points: "89.20")
  let edited = makeMeetResponse(
    squat: "240", bench: "162.5", deadlift: "280", total: "682.50", points: "89.86")
  let repo = BackendOnboardingRepository(
    api: APIClient(transport: { request in
      let creating = request.httpMethod == "POST"
      return APIResponse(
        data: Data((creating ? original : edited).utf8), statusCode: creating ? 201 : 200)
    }), session: MeetFixtureSession())
  let store = MeetResultStore(studentID: UUID(), onboarding: repo)
  var draft = MeetResultDraft(profileGender: "female")
  draft.name = "Club Open"
  draft.weightClass = "76"
  draft.bodyweight = "75.40"
  draft.bestWeights = [.squat: "240", .bench: "157.5", .deadlift: "280"]
  let saved = try await store.save(try #require(draft.request), id: nil)
  let id = saved.summary.id
  #expect(store.savedDetails[id]?.summary.totalKg == "677.50")

  draft.bestWeights[.bench] = "162.5"
  _ = try await store.save(try #require(draft.request), id: id)
  let summary = try #require(store.savedDetails[id]?.summary)
  #expect(summary.totalKg == "682.50")
  #expect(summary.benchBestKg == "162.5")
  #expect(summary.glPoints == "89.86")
}

private actor MeetFixtureTransport {
  var methods: [String] = []
  private var available = true
  private var supportsEvents = false
  func setSupportsEvents(_ value: Bool) { supportsEvents = value }
  func disableRoute() { available = false }
  func response(_ request: URLRequest) -> APIResponse {
    let method = request.httpMethod ?? ""
    methods.append(method)
    guard available else { return APIResponse(data: Data(), statusCode: 404) }
    if request.url?.path.hasSuffix("/students/me/meet-results") == true && method == "GET" {
      let list = """
        {"items":[],\(supportsEvents ? #""events":["three_lift","bench","deadlift"],"# : "")
         "target":{"competition_date":"2026-12-05",
          "target_weight_class":"IPF · 76 kg","recorded":false}}
        """
      return APIResponse(data: Data(list.utf8), statusCode: 200)
    }
    return APIResponse(data: Data(meetResponse.utf8), statusCode: method == "POST" ? 201 : 200)
  }
}

private struct MeetFixtureSession: SessionStateReader {
  func accessToken() async throws -> String { "fixture" }
  func currentUser() async throws -> User { throw SessionStateReaderError.missingCurrentUser }
}

@Test func meetEventGatesSelectionAndScopesDraftToParticipatingLifts() throws {
  let target = """
    {"competition_date":"2026-12-05","target_weight_class":"IPF · 76 kg",
     "recorded":false,"event":"bench"}
    """
  let legacy = try MeetPRCodec.decoder.decode(
    MeetResultList.self, from: Data(#"{"items":[\#(meetResponse)],"target":\#(target)}"#.utf8))
  #expect(!legacy.supportsEvents)
  #expect(legacy.target?.meetEvent == .threeLift)
  #expect(legacy.items.first?.resultWeight == "512.50")
  let response = """
    {"items":[],"target":\(target),"events":["three_lift","bench","deadlift"]}
    """
  let list = try MeetPRCodec.decoder.decode(MeetResultList.self, from: Data(response.utf8))
  #expect(list.supportsEvents)
  var draft = MeetResultDraft(
    profileGender: "female", target: list.target, supportsEvents: list.supportsEvents)
  #expect(draft.event == .bench)
  draft.name = "Club Open"
  draft.bodyweight = "75.4"
  draft.bestWeights = [.squat: "190", .bench: "105", .deadlift: "220"]
  #expect(draft.result == 105)
  #expect(draft.points == 80.87)
  let data = try MeetPRCodec.encoder.encode(try #require(draft.request))
  let payload = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
  #expect(payload["event"] as? String == "bench")
  #expect(payload["best"] as? [String: String] == ["bench": "105"])
  draft.event = .deadlift
  #expect(draft.points == nil)
  #expect(draft.result == 220)
  draft.noResult = [.deadlift]
  #expect(draft.result == nil)
  #expect(draft.request != nil)
  draft.noResult = []
  draft.event = .threeLift
  #expect(draft.result == 515)
  #expect(draft.request?.event == .threeLift)
}

@Test func meetSingleLiftDetailsUseResultAndRecordFields() throws {
  func detail(_ event: String) throws -> MeetResultDetail {
    let json = """
      {"id":"00000000-0000-0000-0000-000000000001","name":"Club Open","meet_date":"2026-12-05",
       "federation":"IPF","weight_class":"76","equipment":"raw","entry_mode":"best",
       "bodyweight_kg":"75.40","\(event)_best_kg":"105.00","result_kg":"105.00","result_gl":"80.87",
       "event":"\(event)","result_record":true,"previous_result_delta_kg":"5.00",
       "is_total_pr":false,"lights_recorded":false,"from_target":false,"attempts":[],
       "records":{"total":false,"squat":false,"bench":false,"deadlift":false}}
      """
    return try MeetPRCodec.decoder.decode(MeetResultDetail.self, from: Data(json.utf8))
  }
  let bench = try detail("bench")
  #expect(bench.summary.resultWeight == "105.00")
  #expect(bench.summary.points == "80.87")
  #expect(bench.previousDelta == "5.00")
  #expect(bench.isRecord)
  #expect(try detail("deadlift").summary.points == nil)
  var draft = MeetResultDraft(profileGender: "female", detail: bench, supportsEvents: true)
  #expect(draft.event == .bench)
  draft.event = .threeLift
  #expect(draft.request == nil)
  draft.bestWeights[.squat] = "190"
  draft.bestWeights[.deadlift] = "220"
  #expect(draft.request?.best?["bench"] == "105.00")
}

@Test func meetTargetEventFollowsServerCapabilityAndResetsOnRemoval() throws {
  func profile(_ field: String) throws -> OnboardingProfile {
    let json = """
      {"user_id":"00000000-0000-0000-0000-000000000001","is_competing":true,
       "competition_date":"2027-01-09","target_weight_class":"IPF · 76 kg",\(field)
       "created_at":"2026-12-01T00:00:00Z","updated_at":"2026-12-01T00:00:00Z"}
      """
    return try MeetPRCodec.decoder.decode(OnboardingProfileDTO.self, from: Data(json.utf8))
      .toDomain()
  }
  let legacy = try profile("")
  let current = try profile(#""competition_event":"bench","#)
  var draft = OnboardingDraft.from(current)
  #expect(draft.competitionEvent == .bench)
  draft.competitionEvent = .deadlift
  #expect(draft.fullPatch().competitionEvent == .value(.deadlift))
  let data = try MeetPRCodec.encoder.encode(
    OnboardingPatchDTO(draft.profilePatch(for: .competition)))
  let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
  #expect(body["competition_event"] as? String == "deadlift")
  let old = OnboardingDraft.merged(server: legacy, local: draft)
  #expect(old.competitionEvent == nil)
  #expect(old.profilePatch(for: .competition).competitionEvent.isAbsent)
  draft.removeCompetition()
  #expect(draft.competitionEvent == .threeLift)
  #expect(draft.profilePatch(for: .competition).competitionEvent == .value(.threeLift))
}

@MainActor @Test func meetRefreshToLegacyServerBlocksSingleLiftSubmission() async throws {
  let requests = MeetFixtureTransport()
  let repo = BackendOnboardingRepository(
    api: APIClient(transport: { await requests.response($0) }),
    session: MeetFixtureSession())
  let store = MeetResultStore(studentID: UUID(), onboarding: repo)
  await requests.setSupportsEvents(true)
  await store.load()
  let list = try #require(store.list)
  var draft = MeetResultDraft(
    profileGender: "female", target: list.target, supportsEvents: list.supportsEvents)
  draft.name = "Bench Open"
  draft.event = .bench
  draft.bodyweight = "75.40"
  draft.bestWeights = [.bench: "105"]
  let request = try #require(draft.request)
  await requests.setSupportsEvents(false)
  await store.load()
  #expect(store.list?.supportsEvents == false)
  await #expect(throws: APIError.self) { try await store.save(request, id: nil) }
  #expect(await requests.methods == ["GET", "GET"])
  #expect(store.list?.target != nil)
}

#if os(macOS)
  @MainActor @Test func meetRetappingSelectedClassTablePreservesWeightClass() throws {
    var weightClass = "IPF · 83 kg"
    let selection = Binding<MeetSex>(get: { .male }, set: { _ in weightClass = "" })
    let table = MeetSegments(
      selection: selection, first: ("Men", .male), second: ("Women", .female))
    try table.inspect().find(button: "Men").tap()
    #expect(weightClass == "IPF · 83 kg")
    try table.inspect().find(button: "Women").tap()
    #expect(weightClass.isEmpty)
  }
#endif
