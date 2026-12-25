import CoreModels
import Foundation
import Networking
import Testing
import ViewInspector

@testable import StudentKit

@MainActor
struct VideoReplayDeletionTests {
  @Test(arguments: [204, 404])
  func deliveredClipIsRemovedOnlyAfterTheServerResponds(status: Int) async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    await fixture.server.respond(with: status)

    #expect(await fixture.delete())
    let requests = await fixture.server.requests
    #expect(requests.count == 1)
    let request = try #require(requests.first)
    #expect(request.httpMethod == "DELETE")
    #expect(request.url?.path.hasSuffix("/uploads/\(fixture.remoteID)") == true)
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer student-token")
    #expect(try await fixture.repository.fetch(id: fixture.record.id) == nil)
    #expect(!FileManager.default.fileExists(atPath: fixture.file.path))
    #expect(fixture.model.rowStates[fixture.record.setLogID] == nil)
  }

  @Test func offlineDeletionCanBeRetriedWithoutLosingTheClip() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    await fixture.server.respond(with: nil)

    try await fixture.expectRetainedAfterFailure()
    await fixture.server.respond(with: 204)
    #expect(await fixture.delete())
    #expect(await fixture.server.requests.map(\.httpMethod) == ["DELETE", "DELETE"])
    #expect(try await fixture.repository.fetch(id: fixture.record.id) == nil)
    #expect(!FileManager.default.fileExists(atPath: fixture.file.path))
    #expect(fixture.model.rowStates[fixture.record.setLogID] == nil)
  }

  @Test(arguments: [
    (409, "ATTACHMENT_IN_USE"), (409, "UPLOAD_INVALID_STATE"), (502, "UPLOAD_DELETE_FAILED"),
    (202, ""),
  ])
  func unconfirmedDeletionKeepsTheClip(status: Int, code: String) async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    await fixture.server.respond(with: status, code: code)
    try await fixture.expectRetainedAfterFailure()
    #expect(await fixture.server.requests.map(\.httpMethod) == ["DELETE"])
  }

  @Test(arguments: [204, 404, 502, 202])
  func deletingConflictRequiresConfirmedReconciliation(status: Int) async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    await fixture.server.conflict(state: "deleting", reconcile: status)
    if status == 204 {
      #expect(await fixture.delete())
      #expect(try await fixture.repository.fetch(id: fixture.record.id) == nil)
    } else {
      try await fixture.expectRetainedAfterFailure()
    }
    let requests = await fixture.server.requests
    #expect(requests.map(\.httpMethod) == ["DELETE", "POST"])
    #expect(requests.last?.url?.path.hasSuffix("/uploads/\(fixture.remoteID)/reconcile") == true)
  }

  @Test func completingConflictDoesNotAttemptReconciliation() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    await fixture.server.conflict(state: "completing", reconcile: 204)
    try await fixture.expectRetainedAfterFailure()
    #expect(await fixture.server.requests.count == 1)
  }

  @Test func failedDeleteRepublishesPersistedDelivery() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let observer = VideoAttachmentViewModel(manager: fixture.model.manager)
    await observer.start(studentID: fixture.record.studentID)
    var sending = fixture.record
    sending.status = .uploading
    observer.apply(.updated(sending, progress: 0.8))
    await fixture.server.respond(with: 502)
    #expect(await !fixture.delete())
    try await waitUntilOnMain(timeoutMilliseconds: 1000) {
      observer.rowStates[sending.setLogID]?.attachment.status == .uploaded
    }
  }

  @Test func differentAccountNeverSendsTheRequest() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    await fixture.server.switchAccount()
    await fixture.server.respond(with: 404)
    try await fixture.expectRetainedAfterFailure()
    #expect(await fixture.server.requests.isEmpty)
  }

  @Test(arguments: [204, 404])
  func accountSwitchDuringDeletionInvalidatesResponse(status: Int) async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    await fixture.server.respond(with: status, switchAccount: true)
    try await fixture.expectRetainedAfterFailure()
    #expect(await fixture.server.requests.map(\.httpMethod) == ["DELETE"])
  }

  @Test func unfinishedReplayStillAborts() async throws {
    let fixture = try Fixture(status: .uploading)
    defer { fixture.cleanUp() }
    #expect(await fixture.delete())
    let requests = await fixture.server.requests
    #expect(requests.count == 1)
    let request = try #require(requests.first)
    #expect(request.httpMethod == "POST")
    #expect(request.url?.path.hasSuffix("/uploads/\(fixture.remoteID)/abort") == true)
    #expect(try await fixture.repository.fetch(id: fixture.record.id) == nil)
    #expect(!FileManager.default.fileExists(atPath: fixture.file.path))
  }

  @Test func legacyRemovalStillMakesNoServerRequest() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    #expect(await fixture.model.remove(setLogID: fixture.record.setLogID))
    #expect(await fixture.server.requests.isEmpty)
    #expect(try await fixture.repository.fetch(id: fixture.record.id) == nil)
  }

  @Test(arguments: [false, true])
  func lateVideoListExcludesOnlyTheDeletedClip(hasReplacement: Bool) async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let remote = DelayedVideoList()
    let replay = CompletedVideoReplayModel(
      services: VideoUploadServices(manager: fixture.model.manager, replayRepository: remote),
      feedback: nil)
    let loading = Task { await replay.load(studentID: fixture.record.studentID) }
    defer { loading.cancel() }
    try await waitUntilOnMain { await remote.isLoading }
    #expect(replay.local.first?.id == fixture.record.id)
    #expect(await fixture.delete())
    try await waitUntilOnMain { replay.local.isEmpty }
    let setID = fixture.record.setLogID
    let replacementID = UUID()
    let ids = hasReplacement ? [fixture.remoteID, replacementID] : [fixture.remoteID]
    let clips = ids.map { id in
      StudentVideo(
        id: id, setLogID: setID, planExerciseID: nil, contentType: "video/mp4",
        sizeBytes: 2, filename: nil, createdAt: .now, loggedAt: nil)
    }
    await remote.finish(with: clips)
    await loading.value
    var draft = SetSyncQueueTests.draft()
    draft.loggedSetID = setID
    let camera = AllDaySetVideoButton(
      draft: draft, trainingDate: .now, editable: true, uploads: fixture.model, replay: replay,
      onEditVideo: {})
    #expect(camera.hasVideo == hasReplacement)
    #expect(camera.deliveredVideoRemoval?.videoID == (hasReplacement ? replacementID : nil))
    #expect(!replay.videos.contains { $0.id == fixture.remoteID })
  }
}

private actor DelayedVideoList: StudentReplayVideoRepository {
  private(set) var isLoading = false
  private let responses = AsyncStream.makeStream(of: [StudentVideo].self)

  func fetchVideos(studentID: UUID) async throws -> [StudentVideo] {
    isLoading = true
    for await videos in responses.stream { return videos }
    throw CancellationError()
  }

  func finish(with videos: [StudentVideo]) {
    responses.continuation.yield(videos)
    responses.continuation.finish()
  }

  func playbackURL(videoID: UUID) async throws -> URL { throw URLError(.badURL) }
}

private actor ReplayServer: SessionStateReader {
  var studentID: UUID
  private(set) var requests: [URLRequest] = []
  private var status: Int? = 204
  private var code = ""
  private var switchDuringRequest = false

  init(studentID: UUID) { self.studentID = studentID }

  func respond(with status: Int?, code: String = "", switchAccount: Bool = false) {
    self.status = status
    self.code = code
    switchDuringRequest = switchAccount
  }

  private var state = ""
  private var reconciliation = 204

  func conflict(state: String, reconcile: Int) {
    respond(with: 409, code: "UPLOAD_INVALID_STATE")
    self.state = state
    reconciliation = reconcile
  }

  func switchAccount() { studentID = UUID() }

  func accessToken() -> String { "student-token" }

  func currentUser() -> User {
    User(
      id: studentID, phone: "", unitSystem: .metric, role: .coachedStudent,
      createdAt: .now, updatedAt: .now)
  }

  func send(_ request: URLRequest) throws -> APIResponse {
    requests.append(request)
    if switchDuringRequest { switchAccount() }
    guard let status else { throw URLError(.notConnectedToInternet) }
    if request.url?.lastPathComponent == "reconcile" {
      return APIResponse(data: Data(), statusCode: reconciliation)
    }
    let body =
      state.isEmpty
      ? #"{"error":"\#(code)"}"#
      : #"{"error":"\#(code)","status":"\#(state)"}"#
    let data = code.isEmpty ? Data() : Data(body.utf8)
    return APIResponse(data: data, statusCode: status)
  }
}

@MainActor
private struct Fixture {
  let remoteID = UUID()
  let record: VideoAttachment
  let repository: InMemoryVideoAttachmentRepository
  let server: ReplayServer
  let model: VideoAttachmentViewModel
  let file: URL

  init(status: VideoAttachment.Status = .uploaded) throws {
    let directory = URL.temporaryDirectory.appending(path: "replay-delete-\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    file = directory.appending(path: "video.mp4")
    try Data([1, 2]).write(to: file)
    record = VideoAttachment(
      id: UUID(), setLogID: UUID(), studentID: UUID(), remoteAttachmentID: remoteID,
      status: status, contentType: "video/mp4", durationSeconds: 2, sizeBytes: 2,
      localFileName: file.lastPathComponent, recordedAt: .now)
    repository = InMemoryVideoAttachmentRepository(seed: [record])
    let server = ReplayServer(studentID: record.studentID)
    self.server = server
    let api = APIClient(transport: { [file, record, repository] request in
      #expect(FileManager.default.fileExists(atPath: file.path))
      if request.httpMethod == "DELETE" {
        #expect(try await repository.fetch(id: record.id) == record)
      }
      return try await server.send(request)
    })
    let uploader = BackgroundVideoPartUploader(sessionIdentifier: "replay-delete-\(UUID())")
    let manager = VideoUploadManager(
      service: BackendVideoUploadService(api: api, session: server, partUploader: uploader),
      exporter: MockVideoExporter(),
      repository: repository, filesDirectory: directory)
    model = VideoAttachmentViewModel(manager: manager)
    model.apply(.updated(record, progress: 1))
  }

  func delete() async -> Bool {
    await model.remove(setLogID: record.setLogID, confirmedReplayID: record.id)
  }

  func expectRetainedAfterFailure() async throws {
    #expect(await !delete())
    #expect(try await repository.fetch(id: record.id) == record)
    #expect(try Data(contentsOf: file) == Data([1, 2]))
    #expect(model.rowStates[record.setLogID]?.attachment == record)
  }

  func cleanUp() {
    try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
  }
}

extension VideoReplayDeletionTests {
  @Test func staleConfirmationCannotDeleteReplacement() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let previous = VideoAttachment(
      id: UUID(), setLogID: fixture.record.setLogID, studentID: fixture.record.studentID,
      status: .failed, contentType: "video/mp4", durationSeconds: 2, sizeBytes: 2,
      recordedAt: .distantPast)
    let model = VideoAttachmentViewModel(manager: fixture.model.manager)
    model.apply(.updated(previous, progress: 0))
    let confirmed = try #require(model.rowStates[previous.setLogID]?.attachment.id)
    model.apply(.updated(fixture.record, progress: 1))
    let removed = await model.remove(setLogID: previous.setLogID, confirmedReplayID: confirmed)
    #expect(model.rowStates[previous.setLogID]?.attachment == fixture.record)
    #expect(!removed)
    #expect(await fixture.server.requests.isEmpty)
    #expect(try await fixture.repository.fetch(id: fixture.record.id) == fixture.record)
  }

  @Test func reopenedReplaySharesBusyStateAndClosesAfterDeletion() async throws {
    let fixture = try Fixture(status: .uploading)
    defer { fixture.cleanUp() }
    let service = MockVideoUploadService()
    await service.suspendNextCancelParts()
    let model = VideoAttachmentViewModel(
      manager: VideoUploadManager(
        service: service, exporter: MockVideoExporter(), repository: fixture.repository,
        filesDirectory: fixture.file.deletingLastPathComponent()))
    let record = fixture.record
    model.apply(.updated(record, progress: 0))
    let deleting = Task {
      await model.remove(setLogID: record.setLogID, confirmedReplayID: record.id)
    }
    try await waitUntilOnMain { await service.suspendedCancelPartsCount == 1 }
    var closed = false
    let reopened = section(model, record: record) { closed = true }
    ViewHosting.host(view: reopened)
    defer { ViewHosting.expel() }
    let panel = try reopened.inspect().find(VideoReplayPanel<SetEntryVideoPlayerView>.self)
    #expect(try panel.actualView().busy)
    #expect(!model.beginReplayAction(record.id))
    #expect(!closed)
    await service.releaseCancelParts()
    #expect(await deleting.value)
    try await waitUntilOnMain { closed }
  }

  @Test func metadataFailureThenNotFoundClearsLocalRecordAndClosesReplay() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let record = fixture.record
    let root = fixture.file.deletingLastPathComponent()
    let storage = root.appending(path: "metadata")
    let backup = root.appending(path: "blocked")
    let api = APIClient(transport: { [server = fixture.server] in try await server.send($0) })
    let repository = BackendVideoAttachmentRepository(
      api: api, session: fixture.server, directory: storage)
    try await repository.save(record)
    let uploader = BackgroundVideoPartUploader(sessionIdentifier: "replay-metadata-\(UUID())")
    let service = BackendVideoUploadService(
      api: api, session: fixture.server, partUploader: uploader)
    let model = VideoAttachmentViewModel(
      manager: VideoUploadManager(
        service: service, exporter: MockVideoExporter(),
        repository: repository, filesDirectory: root))
    model.apply(.updated(record, progress: 1))
    var closed = false
    ViewHosting.host(view: section(model, record: record) { closed = true })
    defer { ViewHosting.expel() }
    let files = FileManager.default
    try files.moveItem(at: storage, to: backup)
    try Data().write(to: storage)
    #expect(await !model.remove(setLogID: record.setLogID, confirmedReplayID: record.id))
    #expect(!closed)
    #expect(!files.fileExists(atPath: fixture.file.path))
    #expect(try await repository.fetch(id: record.id) != nil)
    try files.removeItem(at: storage)
    try files.moveItem(at: backup, to: storage)
    await fixture.server.respond(with: 404)
    #expect(await model.remove(setLogID: record.setLogID, confirmedReplayID: record.id))
    try await waitUntilOnMain { closed }
    #expect(await fixture.server.requests.map(\.httpMethod) == ["DELETE", "DELETE"])
    #expect(model.rowStates[record.setLogID] == nil)
    let reopened = BackendVideoAttachmentRepository(
      api: api, session: fixture.server, directory: storage)
    #expect(try await reopened.fetch(id: record.id) == nil)
  }

  private func section(
    _ model: VideoAttachmentViewModel, record: VideoAttachment, close: @escaping () -> Void
  ) -> VideoAttachmentSection {
    VideoAttachmentSection(
      draftID: UUID(), studentID: record.studentID, trainingDate: .now, videoViewModel: model,
      playback: SetEntryVideoPlayer(), initialSetLogID: record.setLogID, resolveSetLogID: { nil },
      replay: .init(attachment: record, canEdit: { true }, close: close))
  }
}
