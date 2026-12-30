import CoreModels
import Foundation

public enum StudentCodePurpose: String, Sendable {
  case login, register, reset
}

public enum AccountCodePurpose: Sendable, Equatable {
  case bind(String)
  case change(String)
  case current
}

public enum PhoneProof: Sendable, Equatable {
  case password(String)
  case currentCode(String)
}

public struct StudentAccountInfo: Decodable, Sendable {
  public let id: UUID
  public let phone: String?
  public let email: String?
  public let hasPassword: Bool?
  public let name: String?

  public init(id: UUID, phone: String?, email: String?, hasPassword: Bool?, name: String?) {
    self.id = id
    self.phone = phone
    self.email = email
    self.hasPassword = hasPassword
    self.name = name
  }
}

extension APIClient {
  public func studentPhoneAuthEnabled() async throws -> Bool? {
    struct Config: Decodable { let studentPhoneAuth: Bool? }
    var request = URLRequest(url: url(path: "/app/config"))
    request.timeoutInterval = 8
    request.cachePolicy = .reloadIgnoringLocalCacheData
    let data = try await performResponse(request).data
    return try JSONDecoder().decode(Config.self, from: data).studentPhoneAuth
  }

  public func studentAccount(token: String) async throws -> StudentAccountInfo {
    struct Response: Decodable { let user: StudentAccountInfo }
    var request = URLRequest(url: url(path: "/me"))
    request.cachePolicy = .reloadIgnoringLocalCacheData
    authorize(&request, accessToken: token)
    let data = try await performResponse(request, unauthorizedAccessToken: token).data
    return try MeetPRCodec.decoder.decode(Response.self, from: data).user
  }

  public func sendStudentCode(phone: String, purpose: StudentCodePurpose) async throws {
    _ = try await phoneRequest("/auth/student/sms", ["phone": phone, "purpose": purpose.rawValue])
  }

  public func authenticateStudent(phone: String, code: String, registrationTimezone: String?)
    async throws -> AuthResultDTO
  {
    struct Credentials: Encodable {
      let phone: String
      let code: String
      let timezone: String?
      let agreed: Bool?
    }
    let path = registrationTimezone == nil ? "/auth/student/sms-login" : "/auth/student/register"
    let body = Credentials(
      phone: phone, code: code, timezone: registrationTimezone,
      agreed: registrationTimezone == nil ? nil : true)
    let data = try await phoneRequest(path, body)
    return try MeetPRCodec.decoder.decode(AuthResultDTO.self, from: data)
  }

  public func resetStudentPassword(phone: String, code: String, password: String) async throws {
    _ = try await phoneRequest(
      "/auth/student/reset-password", ["phone": phone, "code": code, "password": password])
  }

  public func sendAccountCode(_ purpose: AccountCodePurpose, token: String) async throws {
    let body: [String: String] =
      switch purpose {
      case .bind(let phone): ["purpose": "bind", "phone": phone]
      case .change(let phone): ["purpose": "change", "phone": phone]
      case .current: ["purpose": "current"]
      }
    _ = try await phoneRequest("/me/phone/sms", body, token: token)
  }

  public func saveStudentPhone(_ phone: String, code: String, proof: PhoneProof?, token: String)
    async throws -> String
  {
    struct Response: Decodable { let phone: String }
    var body = ["phone": phone, "code": code]
    switch proof {
    case .password(let password): body["password"] = password
    case .currentCode(let current): body["currentCode"] = current
    case nil: break
    }
    let data = try await phoneRequest(
      "/me/phone", body, method: proof == nil ? "POST" : "PUT", token: token)
    return try JSONDecoder().decode(Response.self, from: data).phone
  }

  public func setStudentPassword(_ password: String, token: String) async throws {
    _ = try await phoneRequest("/me/password", ["newPassword": password], token: token)
  }

  // The account endpoints require camelCase, including currentCode and newPassword.
  private func phoneRequest(
    _ path: String, _ body: some Encodable, method: String = "POST", token: String? = nil
  ) async throws -> Data {
    var request = URLRequest(url: url(path: path))
    request.httpMethod = method
    request.httpBody = try JSONEncoder().encode(body)
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if let token { authorize(&request, accessToken: token) }
    return try await performResponse(request, unauthorizedAccessToken: token).data
  }
}
