import Foundation
import Networking
import Testing

@Test func studentChangePhoneUsesCamelCaseAndAuthorization() async throws {
  let api = APIClient { request in
    #expect(request.url?.path == "/me/phone")
    #expect(request.httpMethod == "PUT")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
    let data = try #require(request.httpBody)
    let body = try JSONDecoder().decode([String: String].self, from: data)
    #expect(body == ["phone": "+8613800138000", "code": "123456", "currentCode": "654321"])
    return APIResponse(data: Data(#"{"phone":"+8613800138000"}"#.utf8), statusCode: 200)
  }
  let result = try await api.saveStudentPhone(
    "+8613800138000", code: "123456", proof: .currentCode("654321"), token: "fixture")
  #expect(result == "+8613800138000")
}

@Test func studentPhoneWireContract() async throws {
  let phone = "+8613800138000"
  let api = APIClient { request in
    let path = try #require(request.url?.path)
    let data = try #require(request.httpBody)
    let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(request.httpMethod == "POST")
    #expect((request.value(forHTTPHeaderField: "Authorization") != nil) == path.hasPrefix("/me/"))
    switch path {
    case "/auth/student/register", "/auth/student/sms-login":
      #expect(json["phone"] as? String == phone)
      #expect(json["code"] as? String == "123456")
      let register = path.hasSuffix("/register")
      #expect(json["agreed"] as? Bool == (register ? true : nil))
      #expect(json["timezone"] as? String == (register ? "Asia/Shanghai" : nil))
      #expect(json.count == (register ? 4 : 2))
      let body = """
        {"user":{"id":"00000000-0000-0000-0000-000000000011","role":"coached_student",
        "createdAt":"2026-12-30T00:00:00Z"},"accessToken":"fixture","refreshToken":"fixture"}
        """
      return APIResponse(data: Data(body.utf8), statusCode: register ? 201 : 200)
    case "/auth/student/sms":
      #expect(json as? [String: String] == ["phone": phone, "purpose": "login"])
    case "/auth/student/reset-password":
      #expect(
        json as? [String: String] == [
          "phone": phone, "code": "123456", "password": "example123",
        ])
    case "/me/phone/sms":
      #expect(json as? [String: String] == ["purpose": "current"])
    case "/me/password":
      #expect(json as? [String: String] == ["newPassword": "example123"])
    case "/me/phone":
      #expect(json as? [String: String] == ["phone": phone, "code": "123456"])
      return APIResponse(data: Data(#"{"phone":"+8613800138000"}"#.utf8), statusCode: 200)
    default: Issue.record("Unexpected path: \(path)")
    }
    return APIResponse(data: Data(), statusCode: 204)
  }
  try await api.sendStudentCode(phone: phone, purpose: .login)
  for timezone in ["Asia/Shanghai", nil] {
    let result = try await api.authenticateStudent(
      phone: phone, code: "123456", registrationTimezone: timezone)
    #expect(result.user.phone == nil)
  }
  try await api.resetStudentPassword(phone: phone, code: "123456", password: "example123")
  try await api.sendAccountCode(.current, token: "fixture")
  _ = try await api.saveStudentPhone(phone, code: "123456", proof: nil, token: "fixture")
  try await api.setStudentPassword("example123", token: "fixture")
}
