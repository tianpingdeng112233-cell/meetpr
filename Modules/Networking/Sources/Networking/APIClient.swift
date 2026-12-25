import CoreModels
import Foundation

public struct APIResponse: Sendable, Equatable {
  public let data: Data
  public let statusCode: Int
  public let headers: [String: String]

  public init(
    data: Data,
    statusCode: Int,
    headers: [String: String] = [:]
  ) {
    self.data = data
    self.statusCode = statusCode
    self.headers = headers
  }

  public func headerValue(for field: String) -> String? {
    headers.first { key, _ in
      key.compare(field, options: .caseInsensitive) == .orderedSame
    }?.value
  }
}

public enum APIError: Error, Equatable, Sendable {
  case invalidResponse
  case accountSuspended(rejectedToken: String)
  case authInvalid
  case httpStatus(Int, Data)
}

public enum APIClientError: Error, Equatable, Sendable {
  case invalidResponse
  case httpStatus(Int, Data)
}

public final class APIClient: Sendable {
  public typealias Transport = @Sendable (URLRequest) async throws -> APIResponse
  public typealias Authorize =
    @MainActor @Sendable (_ accessToken: String) async throws -> RequestAuthorization

  public static let shared = APIClient()

  public let baseURL: URL
  public let errorStream: AsyncStream<AuthorizationFailure>

  private let preferredLocalization: String?
  private let transport: Transport
  private let errorContinuation: AsyncStream<AuthorizationFailure>.Continuation
  private let authorizationStore = AuthorizationStore()

  public init(
    environment: [String: String] = ProcessInfo.processInfo.environment,
    preferredLocalization: String? = nil,
    transport: Transport? = nil
  ) {
    self.preferredLocalization = preferredLocalization
    baseURL = BuildConfig.backendBaseURL(environment: environment)

    self.transport =
      transport ?? { request in
        try await Self.liveTransport(request: request)
      }

    let stream = AsyncStream.makeStream(
      of: AuthorizationFailure.self,
      bufferingPolicy: .bufferingNewest(20)
    )
    errorStream = stream.stream
    errorContinuation = stream.continuation
  }

  public func bindAuthorization(_ authorize: @escaping Authorize) {
    authorizationStore.set(authorize)
  }

  public func get(_ endpoint: Endpoint) async throws -> Data {
    var request = URLRequest(url: url(for: endpoint))
    request.httpMethod = "GET"
    return try await perform(request)
  }

  public func post(_ endpoint: Endpoint, body: Data) async throws -> Data {
    var request = URLRequest(url: url(for: endpoint))
    request.httpMethod = "POST"
    request.httpBody = body
    request.setValue("application/json", forHTTPHeaderField: "content-type")
    request.setValue("application/json", forHTTPHeaderField: "accept")
    return try await perform(request)
  }

  public func get<Response: Decodable>(
    path: String,
    queryItems: [URLQueryItem] = [],
    accessToken: String,
    headers: [String: String] = [:],
    as responseType: Response.Type = Response.self
  ) async throws -> Response {
    let response = try await getResponse(
      path: path, queryItems: queryItems, accessToken: accessToken, headers: headers)
    return try MeetPRCodec.decoder.decode(responseType, from: response.data)
  }

  public func getResponse(
    path: String,
    queryItems: [URLQueryItem] = [],
    accessToken: String,
    headers: [String: String] = [:],
    additionalAcceptedStatusCodes: Set<Int> = []
  ) async throws -> APIResponse {
    var request = URLRequest(url: url(path: path, queryItems: queryItems))
    request.httpMethod = "GET"
    authorize(&request, accessToken: accessToken)
    request.setValue("application/json", forHTTPHeaderField: "accept")
    for (field, value) in headers {
      request.setValue(value, forHTTPHeaderField: field)
    }

    return try await performResponse(
      request,
      unauthorizedAccessToken: accessToken,
      additionalAcceptedStatusCodes: additionalAcceptedStatusCodes
    )
  }

  public func post<Request: Encodable, Response: Decodable>(
    path: String,
    body: Request,
    accessToken: String,
    as responseType: Response.Type = Response.self
  ) async throws -> Response {
    var request = URLRequest(url: url(path: path))
    request.httpMethod = "POST"
    authorize(&request, accessToken: accessToken)
    request.httpBody = try MeetPRCodec.encoder.encode(body)
    request.setValue("application/json", forHTTPHeaderField: "content-type")
    request.setValue("application/json", forHTTPHeaderField: "accept")

    let data = try await perform(request, unauthorizedAccessToken: accessToken)
    return try MeetPRCodec.decoder.decode(responseType, from: data)
  }

  public func post<Response: Decodable>(
    path: String,
    accessToken: String,
    as responseType: Response.Type = Response.self
  ) async throws -> Response {
    var request = URLRequest(url: url(path: path))
    request.httpMethod = "POST"
    authorize(&request, accessToken: accessToken)
    request.setValue("application/json", forHTTPHeaderField: "accept")

    let data = try await perform(request, unauthorizedAccessToken: accessToken)
    return try MeetPRCodec.decoder.decode(responseType, from: data)
  }

  public func postNoContent<Request: Encodable>(
    path: String,
    body: Request,
    accessToken: String
  ) async throws {
    var request = URLRequest(url: url(path: path))
    request.httpMethod = "POST"
    authorize(&request, accessToken: accessToken)
    request.httpBody = try MeetPRCodec.encoder.encode(body)
    request.setValue("application/json", forHTTPHeaderField: "content-type")
    request.setValue("application/json", forHTTPHeaderField: "accept")

    _ = try await perform(request, unauthorizedAccessToken: accessToken)
  }

  public func patchNoContent(path: String, accessToken: String) async throws {
    var request = URLRequest(url: url(path: path))
    request.httpMethod = "PATCH"
    authorize(&request, accessToken: accessToken)

    _ = try await perform(request, unauthorizedAccessToken: accessToken)
  }

  public func patchNoContent<Request: Encodable>(
    path: String,
    body: Request,
    accessToken: String
  ) async throws {
    var request = URLRequest(url: url(path: path))
    request.httpMethod = "PATCH"
    authorize(&request, accessToken: accessToken)
    request.httpBody = try MeetPRCodec.encoder.encode(body)
    request.setValue("application/json", forHTTPHeaderField: "content-type")
    request.setValue("application/json", forHTTPHeaderField: "accept")

    _ = try await perform(request, unauthorizedAccessToken: accessToken)
  }

  public func put<Request: Encodable, Response: Decodable>(
    path: String,
    body: Request,
    accessToken: String,
    as responseType: Response.Type = Response.self
  ) async throws -> Response {
    var request = URLRequest(url: url(path: path))
    request.httpMethod = "PUT"
    authorize(&request, accessToken: accessToken)
    request.httpBody = try MeetPRCodec.encoder.encode(body)
    request.setValue("application/json", forHTTPHeaderField: "content-type")
    request.setValue("application/json", forHTTPHeaderField: "accept")

    let data = try await perform(request, unauthorizedAccessToken: accessToken)
    return try MeetPRCodec.decoder.decode(responseType, from: data)
  }

  public func putNoContent<Request: Encodable>(
    path: String,
    body: Request,
    accessToken: String
  ) async throws {
    var request = URLRequest(url: url(path: path))
    request.httpMethod = "PUT"
    authorize(&request, accessToken: accessToken)
    request.httpBody = try MeetPRCodec.encoder.encode(body)
    request.setValue("application/json", forHTTPHeaderField: "content-type")
    request.setValue("application/json", forHTTPHeaderField: "accept")

    _ = try await perform(request, unauthorizedAccessToken: accessToken)
  }

  private func url(for endpoint: Endpoint) -> URL {
    let path = endpoint.path.hasPrefix("/") ? String(endpoint.path.dropFirst()) : endpoint.path
    return baseURL.appending(path: path)
  }

  func url(path: String, queryItems: [URLQueryItem] = []) -> URL {
    var url = baseURL
    let normalizedPath = path.hasPrefix("/") ? String(path.dropFirst()) : path
    for component in normalizedPath.split(separator: "/") {
      url.append(path: String(component))
    }

    guard !queryItems.isEmpty else {
      return url
    }

    guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
      preconditionFailure("API URL components are invalid for path \(path).")
    }
    components.queryItems = queryItems

    guard let resolvedURL = components.url else {
      preconditionFailure("API URL query items are invalid for path \(path).")
    }
    return resolvedURL
  }

  func authorize(_ request: inout URLRequest, accessToken: String) {
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "authorization")
  }

  private func perform(
    _ request: URLRequest,
    unauthorizedAccessToken: String? = nil
  ) async throws -> Data {
    try await performResponse(
      request,
      unauthorizedAccessToken: unauthorizedAccessToken
    ).data
  }
}

extension APIClient {
  func performResponse(
    _ request: URLRequest,
    unauthorizedAccessToken: String? = nil,
    additionalAcceptedStatusCodes: Set<Int> = []
  ) async throws -> APIResponse {
    var request = request
    let language = preferredLocalization.map { InterfaceLanguage(localization: $0) } ?? .current
    request.setValue(language.rawValue, forHTTPHeaderField: "X-MeetPR-Locale")
    request.setValue("set-weight-nullable", forHTTPHeaderField: "X-MeetPR-Caps")
    let authorization = try await authorizationStore.capture(for: unauthorizedAccessToken)
    var token = unauthorizedAccessToken
    var response = try await send(request, authorization: authorization)
    if response.statusCode == 401, let original = token, let authorization {
      try reportSuspension(response, token: original, authorization: authorization)
      let recovered = try await authorization.recover()
      token = recovered
      authorize(&request, accessToken: recovered)
      response = try await send(request, authorization: authorization)
    }

    if response.statusCode == 401, let token {
      try reportSuspension(response, token: token, authorization: authorization)
      errorContinuation.yield(
        AuthorizationFailure(error: .authInvalid, token: token, authorization: authorization))
      throw APIError.authInvalid
    }

    guard
      (200..<300).contains(response.statusCode)
        || additionalAcceptedStatusCodes.contains(response.statusCode)
    else {
      throw APIError.httpStatus(response.statusCode, response.data)
    }
    return response
  }

  private func send(_ request: URLRequest, authorization: RequestAuthorization?) async throws
    -> APIResponse
  {
    try await authorization?.validate()
    let response: APIResponse
    do {
      response = try await transport(request)
    } catch {
      try await authorization?.validate()
      throw error
    }
    try await authorization?.validate()
    return response
  }

  private func reportSuspension(
    _ response: APIResponse, token: String, authorization: RequestAuthorization?
  ) throws {
    let error = APIError.httpStatus(401, response.data)
    guard BackendErrorEnvelope.machineCode(from: error) == "ACCOUNT_SUSPENDED" else { return }
    errorContinuation.yield(
      AuthorizationFailure(
        error: .accountSuspended(rejectedToken: token), token: token, authorization: authorization))
    // Pending writes can resume after this account signs in again.
    throw SessionStateReaderError.authenticationExpired
  }

  private static func liveTransport(request: URLRequest) async throws -> APIResponse {
    let (data, response) = try await URLSession.shared.data(for: request)
    guard let httpResponse = response as? HTTPURLResponse else {
      throw APIError.invalidResponse
    }
    let headers = httpResponse.allHeaderFields.reduce(into: [String: String]()) { result, item in
      guard let field = item.key as? String else { return }
      result[field] = String(describing: item.value)
    }
    return APIResponse(
      data: data,
      statusCode: httpResponse.statusCode,
      headers: headers
    )
  }
}

extension APIClient {
  public func deleteNoContent(
    path: String, queryItems: [URLQueryItem] = [], accessToken: String
  ) async throws {
    _ = try await deleteResponse(path: path, queryItems: queryItems, accessToken: accessToken)
  }

  func deleteResponse(
    path: String, queryItems: [URLQueryItem] = [], accessToken: String
  ) async throws -> APIResponse {
    var request = URLRequest(url: url(path: path, queryItems: queryItems))
    request.httpMethod = "DELETE"
    authorize(&request, accessToken: accessToken)
    return try await performResponse(request, unauthorizedAccessToken: accessToken)
  }

  public func delete<Response: Decodable>(
    path: String, accessToken: String, as responseType: Response.Type = Response.self
  ) async throws -> Response {
    var request = URLRequest(url: url(path: path))
    request.httpMethod = "DELETE"
    authorize(&request, accessToken: accessToken)
    let data = try await perform(request, unauthorizedAccessToken: accessToken)
    return try MeetPRCodec.decoder.decode(responseType, from: data)
  }

  /// Public launch check. Connectivity, malformed responses and missing build metadata fail open.
  public func requiredAppUpdate(currentBuild: Int?) async -> Int? {
    guard let currentBuild else { return nil }
    var request = URLRequest(
      url: url(path: "/app/min-version", queryItems: [URLQueryItem(name: "platform", value: "ios")])
    )
    request.httpMethod = "GET"
    request.timeoutInterval = 8
    do {
      let data = try await perform(request)
      let response = try MeetPRCodec.decoder.decode(MinimumAppVersion.self, from: data)
      return response.minBuild > currentBuild ? response.minBuild : nil
    } catch {
      return nil
    }
  }

}

private struct MinimumAppVersion: Decodable, Sendable {
  let minBuild: Int
}
