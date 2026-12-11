import Foundation

public struct VideoUploadPartIdentifier: Hashable, Sendable {
  public let recordID: UUID
  public let partNumber: Int
  public let generation: Int?

  var taskDescription: String {
    if let generation {
      return "\(recordID.uuidString)|\(partNumber)|\(generation)"
    }
    return "\(recordID.uuidString)|\(partNumber)"
  }

  public init(recordID: UUID, partNumber: Int, generation: Int) {
    self.recordID = recordID
    self.partNumber = partNumber
    self.generation = generation
  }

  private init(legacyRecordID: UUID, partNumber: Int) {
    self.recordID = legacyRecordID
    self.partNumber = partNumber
    self.generation = nil
  }

  init?(taskDescription: String?) {
    guard let taskDescription else { return nil }
    let pieces = taskDescription.split(separator: "|", omittingEmptySubsequences: false)
    guard let recordID = UUID(uuidString: String(pieces.first ?? "")),
      pieces.count == 2 || pieces.count == 3,
      let partNumber = Int(pieces[1])
    else { return nil }
    if pieces.count == 2 {
      self.init(legacyRecordID: recordID, partNumber: partNumber)
    } else {
      guard let generation = Int(pieces[2]) else { return nil }
      self.init(recordID: recordID, partNumber: partNumber, generation: generation)
    }
  }
}

public enum VideoPartUploadFailure: Error, Equatable, Sendable {
  case cancelled
  case httpStatus(Int)
  case diskFull
  case missingETag
  case network(URLError.Code)
  case invalidResponse
  case unknown
}

struct BackgroundUploadPipelineDeferred: Error, Equatable, Sendable {}

public struct BackgroundVideoPartEvent: Sendable {
  public let identifier: VideoUploadPartIdentifier
  public let result: Result<String, VideoPartUploadFailure>
  public let completionToken: BackgroundUploadEventToken
  /// False for tasks restored after process death. True means this callback
  /// was paired with an in-process `uploadPart` continuation; during an OS
  /// wake that continuation is deferred so the bounded recovery path owns
  /// ETag persistence and next-batch scheduling.
  public let hasPipelineContinuation: Bool

  public init(
    identifier: VideoUploadPartIdentifier,
    result: Result<String, VideoPartUploadFailure>,
    completionToken: BackgroundUploadEventToken = BackgroundUploadEventToken(
      sessionIdentifier: "com.meetpr.app.video-upload"
    ),
    hasPipelineContinuation: Bool = false
  ) {
    self.identifier = identifier
    self.result = result
    self.completionToken = completionToken
    self.hasPipelineContinuation = hasPipelineContinuation
  }
}

public enum BackgroundVideoUploadEvent: Sendable {
  case part(BackgroundVideoPartEvent)
  case recoveryWake(studentID: UUID, token: BackgroundUploadEventToken)
  case sessionEventsFinished(identifier: String, completionToken: BackgroundUploadEventToken)
}

protocol BackgroundUploadTask: AnyObject {
  var taskIdentifier: Int { get }
  var earliestBeginDate: Date? { get set }
  var taskDescription: String? { get set }
  func resume()
}

extension URLSessionUploadTask: BackgroundUploadTask {}

final class BackgroundVideoPartUploader: NSObject, @unchecked Sendable {
  static let sessionIdentifier = "com.meetpr.app.video-upload"

  let events: AsyncStream<BackgroundVideoUploadEvent>

  private let eventContinuation: AsyncStream<BackgroundVideoUploadEvent>.Continuation
  private let lock = NSLock()
  private var continuations: [Int: CheckedContinuation<String, any Error>] = [:]
  private var sessionStorage: URLSession?
  private let sessionIdentifier: String
  private let uploadTaskFactory: ((URLRequest, URL) -> any BackgroundUploadTask)?
  private var session: URLSession {
    lock.withLock {
      if let sessionStorage { return sessionStorage }
      let session = makeSession()
      sessionStorage = session
      return session
    }
  }

  private func makeSession() -> URLSession {
    let configuration = URLSessionConfiguration.background(withIdentifier: sessionIdentifier)
    configuration.waitsForConnectivity = true
    configuration.sessionSendsLaunchEvents = true
    configuration.isDiscretionary = false
    configuration.httpMaximumConnectionsPerHost = 3
    return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
  }

  init(
    sessionIdentifier: String = BackgroundVideoPartUploader.sessionIdentifier,
    uploadTaskFactory: ((URLRequest, URL) -> any BackgroundUploadTask)? = nil
  ) {
    self.sessionIdentifier = sessionIdentifier
    self.uploadTaskFactory = uploadTaskFactory
    let stream = AsyncStream.makeStream(
      of: BackgroundVideoUploadEvent.self,
      bufferingPolicy: .bufferingNewest(128)
    )
    events = stream.stream
    eventContinuation = stream.continuation
    super.init()
    BackgroundUploadSessionLifecycle.shared.register(identifier: sessionIdentifier) { [weak self] in
      self?.reconnectSession()
    }
  }

  deinit {
    eventContinuation.finish()
  }

  func scheduleWake(studentID: UUID, url: URL, after seconds: TimeInterval) async {
    let tag = "recovery-" + studentID.uuidString
    let earliest = Date().addingTimeInterval(seconds)
    let tasks = await session.allTasks
    if tasks.contains(where: {
      $0.taskDescription == tag && $0.state == .running
        && ($0.earliestBeginDate ?? .distantPast) <= earliest
    }) {
      return
    }
    var request = URLRequest(url: url)
    request.cachePolicy = .reloadIgnoringLocalCacheData
    let task = session.downloadTask(with: request)
    task.taskDescription = tag
    task.earliestBeginDate = earliest
    task.resume()
  }

  func upload(
    to url: URL,
    from fileURL: URL,
    identifier: VideoUploadPartIdentifier
  ) async throws -> String {
    let task = try makeUploadTask(
      request: Self.makePartRequest(url: url), fileURL: fileURL,
      missingFileError: URLError(.fileDoesNotExist))
    task.taskDescription = identifier.taskDescription
    return try await withCheckedThrowingContinuation { continuation in
      lock.withLock {
        continuations[task.taskIdentifier] = continuation
      }
      task.resume()
    }
  }

  func schedule(
    to url: URL,
    from fileURL: URL,
    identifier: VideoUploadPartIdentifier, notBefore: Date? = nil
  ) throws {
    let task = try makeUploadTask(request: Self.makePartRequest(url: url), fileURL: fileURL)
    task.taskDescription = identifier.taskDescription
    task.earliestBeginDate = notBefore
    task.resume()
  }

  func cancelDeferredPart(recordID: UUID, generation: Int) async {
    for task in await session.allTasks {
      guard let id = VideoUploadPartIdentifier(taskDescription: task.taskDescription),
        id.recordID == recordID, id.generation == generation,
        let deadline = task.earliestBeginDate, deadline > Date()
      else { continue }
      // This task has no continuation. Suppress its cancellation event before
      // the wake planner replaces it, leaving all already in-flight PUTs alone.
      task.taskDescription = nil
      task.cancel()
    }
  }

  func sentBytesByPart(recordID: UUID, generation: Int) async -> [Int: Int64] {
    var bytes: [Int: Int64] = [:]
    for task in await session.allTasks {
      guard let identifier = VideoUploadPartIdentifier(taskDescription: task.taskDescription),
        identifier.recordID == recordID, identifier.generation == generation
      else { continue }
      bytes[identifier.partNumber] = max(bytes[identifier.partNumber] ?? 0, task.countOfBytesSent)
    }
    return bytes
  }

  func pendingParts(recordID: UUID, generation: Int) async -> Set<Int> {
    Set(await sentBytesByPart(recordID: recordID, generation: generation).keys)
  }

  func cancelLegacyParts(recordID: UUID) async -> Bool {
    let tasks = await session.allTasks
    var foundLegacyTask = false
    for task in tasks {
      guard let identifier = VideoUploadPartIdentifier(taskDescription: task.taskDescription),
        identifier.recordID == recordID,
        identifier.generation == nil
      else { continue }
      foundLegacyTask = true
      task.cancel()
    }
    return foundLegacyTask
  }

  func cancelParts(recordID: UUID) async {
    let tasks = await session.allTasks
    for task in tasks {
      guard VideoUploadPartIdentifier(taskDescription: task.taskDescription)?.recordID == recordID
      else { continue }
      task.cancel()
    }
  }

  func claimCancellationIfBackgroundWakeInactive() -> BackgroundUploadCancellationClaim? {
    BackgroundUploadCompletionRegistry.shared.claimCancellationIfNoPendingHandler(
      identifier: sessionIdentifier
    )
  }

  func cancelParts(recordID: UUID, claim: BackgroundUploadCancellationClaim) async {
    defer { BackgroundUploadCompletionRegistry.shared.releaseCancellationClaim(claim) }
    guard BackgroundUploadCompletionRegistry.shared.ownsCancellationClaim(claim) else { return }
    let tasks = await session.allTasks
    guard BackgroundUploadCompletionRegistry.shared.ownsCancellationClaim(claim) else { return }
    for task in tasks {
      guard VideoUploadPartIdentifier(taskDescription: task.taskDescription)?.recordID == recordID
      else { continue }
      task.cancel()
    }
  }

  func releaseCancellationClaim(_ claim: BackgroundUploadCancellationClaim) {
    BackgroundUploadCompletionRegistry.shared.releaseCancellationClaim(claim)
  }

  func receiveCompletion(
    taskIdentifier: Int,
    taskDescription: String?,
    result: Result<String, VideoPartUploadFailure>
  ) {
    guard let identifier = VideoUploadPartIdentifier(taskDescription: taskDescription) else {
      return
    }
    let token = BackgroundUploadCompletionRegistry.shared.beginEvent(identifier: sessionIdentifier)
    let continuation = lock.withLock { continuations.removeValue(forKey: taskIdentifier) }
    eventContinuation.yield(
      .part(
        BackgroundVideoPartEvent(
          identifier: identifier,
          result: result,
          completionToken: token,
          hasPipelineContinuation: continuation != nil
        )
      )
    )
    if continuation != nil,
      BackgroundUploadCompletionRegistry.shared.hasPendingHandler(identifier: sessionIdentifier)
    {
      continuation?.resume(throwing: BackgroundUploadPipelineDeferred())
      return
    }
    switch result {
    case .success(let etag):
      continuation?.resume(returning: etag)
    case .failure(let failure):
      continuation?.resume(throwing: failure)
    }
  }

  private func reconnectSession() {
    _ = session
  }

  /// OSS V1 presigned part URLs are signed with an empty Content-Type, but
  /// CFNetwork infers one from the file extension on file-based upload tasks
  /// and OSS then rejects the signature with 403 (2026-08-04 E2E finding).
  /// An explicit empty value stops the inference and matches the signature.
  private static func makePartRequest(url: URL) -> URLRequest {
    var request = URLRequest(url: url)
    request.httpMethod = "PUT"
    request.timeoutInterval = 60
    request.setValue("", forHTTPHeaderField: "Content-Type")
    return request
  }

  private func makeUploadTask(
    request: URLRequest, fileURL: URL,
    missingFileError: any Error = VideoUploadError.localFileMissing
  ) throws -> any BackgroundUploadTask {
    guard FileManager.default.fileExists(atPath: fileURL.path) else {
      throw missingFileError
    }
    if let uploadTaskFactory {
      return uploadTaskFactory(request, fileURL)
    }
    return session.uploadTask(with: request, fromFile: fileURL)
  }

  private static func result(
    response: URLResponse?,
    error: (any Error)?
  ) -> Result<String, VideoPartUploadFailure> {
    if let error, UploadFailureClassification.isDiskFull(error) { return .failure(.diskFull) }
    if let urlError = error as? URLError {
      return .failure(urlError.code == .cancelled ? .cancelled : .network(urlError.code))
    }
    if error != nil {
      return .failure(.unknown)
    }
    guard let response = response as? HTTPURLResponse else {
      return .failure(.invalidResponse)
    }
    guard (200..<300).contains(response.statusCode) else {
      return .failure(.httpStatus(response.statusCode))
    }
    guard let rawETag = response.value(forHTTPHeaderField: "etag") else {
      return .failure(.missingETag)
    }
    let etag = rawETag.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    guard !etag.isEmpty else { return .failure(.missingETag) }
    return .success(etag)
  }
}

extension BackgroundVideoPartUploader: URLSessionDownloadDelegate {
  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask,
    didFinishDownloadingTo location: URL
  ) {}

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    didCompleteWithError error: (any Error)?
  ) {
    if let tag = task.taskDescription, tag.hasPrefix("recovery-"),
      let id = UUID(uuidString: String(tag.dropFirst("recovery-".count)))
    {
      let token = BackgroundUploadCompletionRegistry.shared.beginEvent(
        identifier: sessionIdentifier)
      eventContinuation.yield(.recoveryWake(studentID: id, token: token))
      return
    }
    receiveCompletion(
      taskIdentifier: task.taskIdentifier,
      taskDescription: task.taskDescription,
      result: Self.result(response: task.response, error: error)
    )
  }

  func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
    let identifier = session.configuration.identifier ?? sessionIdentifier
    let completionToken = BackgroundUploadCompletionRegistry.shared.beginEvent(
      identifier: identifier
    )
    BackgroundUploadCompletionRegistry.shared.markEventsDelivered(identifier: identifier)
    eventContinuation.yield(
      .sessionEventsFinished(identifier: identifier, completionToken: completionToken)
    )
  }
}
