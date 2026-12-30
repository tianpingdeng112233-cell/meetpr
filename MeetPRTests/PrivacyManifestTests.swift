import Foundation
import Testing

@Test func bundledPrivacyManifestMatchesAppPrivacy() throws {
  let url = try #require(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
  let data = try Data(contentsOf: url)
  let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
  let manifest = try #require(plist as? [String: Any])
  #expect(manifest["NSPrivacyTracking"] as? Bool == false)
  #expect(manifest["NSPrivacyTrackingDomains"] as? [String] == [])

  let functionality = "NSPrivacyCollectedDataTypePurposeAppFunctionality"
  let analytics = "NSPrivacyCollectedDataTypePurposeAnalytics"
  let expected: [String: Set<String>] = [
    "NSPrivacyCollectedDataTypeName": [functionality],
    "NSPrivacyCollectedDataTypeEmailAddress": [functionality],
    "NSPrivacyCollectedDataTypePhoneNumber": [functionality],
    "NSPrivacyCollectedDataTypeHealth": [functionality],
    "NSPrivacyCollectedDataTypeFitness": [functionality],
    "NSPrivacyCollectedDataTypeEmailsOrTextMessages": [functionality],
    "NSPrivacyCollectedDataTypePhotosorVideos": [functionality],
    "NSPrivacyCollectedDataTypeAudioData": [functionality],
    "NSPrivacyCollectedDataTypeCustomerSupport": [functionality],
    "NSPrivacyCollectedDataTypeOtherUserContent": [functionality, analytics],
    "NSPrivacyCollectedDataTypeUserID": [functionality, analytics],
    "NSPrivacyCollectedDataTypeDeviceID": [functionality, analytics],
    "NSPrivacyCollectedDataTypeProductInteraction": [functionality, analytics],
    "NSPrivacyCollectedDataTypeCrashData": [analytics],
    "NSPrivacyCollectedDataTypeOtherDiagnosticData": [analytics],
  ]
  let collected = try #require(manifest["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
  #expect(collected.count == expected.count)
  var actual: [String: Set<String>] = [:]
  for entry in collected {
    let type = try #require(entry["NSPrivacyCollectedDataType"] as? String)
    #expect(entry["NSPrivacyCollectedDataTypeLinked"] as? Bool == true, "\(type)")
    #expect(entry["NSPrivacyCollectedDataTypeTracking"] as? Bool == false, "\(type)")
    let purposes = try #require(entry["NSPrivacyCollectedDataTypePurposes"] as? [String])
    actual[type] = Set(purposes)
  }
  #expect(actual == expected)

  let accessed = try #require(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
  #expect(accessed.count == 2)
  var reasons: [String: [String]] = [:]
  for entry in accessed {
    let category = try #require(entry["NSPrivacyAccessedAPIType"] as? String)
    reasons[category] = try #require(entry["NSPrivacyAccessedAPITypeReasons"] as? [String])
  }
  #expect(
    reasons == [
      "NSPrivacyAccessedAPICategoryFileTimestamp": ["C617.1"],
      "NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"],
    ])
}
