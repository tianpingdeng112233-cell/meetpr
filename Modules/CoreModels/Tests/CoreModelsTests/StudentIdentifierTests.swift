import CoreModels
import Foundation
import Testing

@Test func studentIdentifierPreservesLegacyCacheAndMasksMainlandPhone() throws {
  let data = Data(
    """
    {"id":"00000000-0000-0000-0000-000000000001","phone":"lin@example.com",
    "unitSystem":"metric","role":"coached_student","createdAt":0,"updatedAt":0}
    """.utf8)
  var user = try JSONDecoder().decode(User.self, from: data)
  #expect(user.hasPassword)
  #expect(user.studentDisplayName == "lin@example.com")
  user.phone = "+8613800138000"
  user.hasPassword = false
  let saved = try JSONDecoder().decode(User.self, from: JSONEncoder().encode(user))
  #expect(!saved.hasPassword)
  #expect(saved.studentDisplayName == "138****8000")
  #expect(MainlandPhone.mask("13800138000") == "138****8000")
  #expect(MainlandPhone.mask("23456789012") == nil)
}
