import Foundation
import Testing

@testable import AppShell

enum LocalizationCatalogTestSupport {
  static func simplifiedChineseSource(_ rendered: String, key: String) throws -> String {
    try source(rendered, key: key, language: "zh-Hans")
  }

  static func source(_ rendered: String, key: String, language: String) throws -> String {
    let expected = Bundle.module.localizedString(forKey: key, value: nil, table: nil)
    try #require(rendered == expected)
    let catalog = loadCatalog()
    let strings = try #require(catalog["strings"] as? [String: Any])
    let entry = try #require(strings[key] as? [String: Any], "Missing catalog key: \(key)")
    let localizations = try #require(entry["localizations"] as? [String: Any])
    let localization = try #require(localizations[language] as? [String: Any])
    let stringUnit = try #require(localization["stringUnit"] as? [String: Any])
    return try #require(stringUnit["value"] as? String)
  }

  private static func loadCatalog() -> [String: Any] {
    let packageRoot =
      URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    let catalogURL = packageRoot.appending(
      path: "Sources/AppShell/Resources/Localizable.xcstrings"
    )
    guard
      let data = try? Data(contentsOf: catalogURL),
      let catalog = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
      return [:]
    }
    return catalog
  }
}
