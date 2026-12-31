import Foundation
import Networking

public protocol StudentPhoneRepository: Sendable {
  func phoneEnabled() async throws -> Bool?
  func accountInfo(token: String) async throws -> StudentAccountInfo
  func sendCode(phone: String, purpose: StudentCodePurpose) async throws
  func authenticate(phone: String, code: String, registrationTimezone: String?) async throws
    -> AuthResult
  func recover(phone: String, code: String, password: String) async throws
  func sendAccountCode(_ purpose: AccountCodePurpose, token: String) async throws
  func savePhone(_ phone: String, code: String, proof: PhoneProof?, token: String) async throws
    -> String
  func setPassword(_ password: String, token: String) async throws
}

extension NetworkingAuthRepository: StudentPhoneRepository {
  public func phoneEnabled() async throws -> Bool? {
    try await api.studentPhoneAuthEnabled()
  }

  public func accountInfo(token: String) async throws -> StudentAccountInfo {
    try await api.studentAccount(token: token)
  }

  public func sendCode(phone: String, purpose: StudentCodePurpose) async throws {
    do { try await api.sendStudentCode(phone: phone, purpose: purpose) } catch {
      throw Self.map(error)
    }
  }

  public func authenticate(phone: String, code: String, registrationTimezone: String?)
    async throws -> AuthResult
  {
    do {
      let response = try await api.authenticateStudent(
        phone: phone, code: code, registrationTimezone: registrationTimezone)
      return try Self.result(from: response)
    } catch { throw Self.map(error) }
  }

  public func recover(phone: String, code: String, password: String) async throws {
    do { try await api.resetStudentPassword(phone: phone, code: code, password: password) } catch {
      throw Self.map(error)
    }
  }

  public func sendAccountCode(_ purpose: AccountCodePurpose, token: String) async throws {
    do { try await api.sendAccountCode(purpose, token: token) } catch { throw Self.map(error) }
  }

  public func savePhone(_ phone: String, code: String, proof: PhoneProof?, token: String)
    async throws -> String
  {
    do {
      return try await api.saveStudentPhone(phone, code: code, proof: proof, token: token)
    } catch { throw Self.map(error) }
  }

  public func setPassword(_ password: String, token: String) async throws {
    do { try await api.setStudentPassword(password, token: token) } catch { throw Self.map(error) }
  }
}
