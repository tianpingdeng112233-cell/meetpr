import Foundation

extension APIClient {
  public func postMultipart(path: String, body: Data, boundary: String, accessToken: String)
    async throws -> APIResponse
  {
    var request = URLRequest(url: url(path: path))
    request.httpMethod = "POST"
    request.httpBody = body
    request.setValue(
      "multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    authorize(&request, accessToken: accessToken)
    return try await performResponse(request, unauthorizedAccessToken: accessToken)
  }
}
