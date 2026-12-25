import CoreModels
import Foundation
import Networking
import Testing

@testable import StudentKit

actor ReplayServer: SessionStateReader {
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
struct ReplayDeletionFixture {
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
