import Foundation
import Testing

@testable import StudentKit

/// The catalog belongs to the library. Bundle.module in this target holds test fixtures.
private let studentResourceBundle: Bundle? = {
  guard case .atURL(let url) = LocalizedStringResource.studentInviteCodePaste.bundle else {
    return nil
  }
  return Bundle(url: url)
}()

let studentCatalogLanguage = studentResourceBundle?.preferredLocalizations.first

func studentLanguageBundle(_ language: String) throws -> Bundle {
  let url = try #require(studentResourceBundle?.url(forResource: language, withExtension: "lproj"))
  return try #require(Bundle(url: url))
}

let studentTestLocale = Locale(identifier: studentCatalogLanguage ?? "zh-Hans")

func studentCopy(_ simplified: String, traditional: String, english: String) -> String {
  switch studentCatalogLanguage {
  case "en": english
  case "zh-Hant": traditional
  default: simplified
  }
}

func expectShoulderInjury(_ value: String?, sourceLocation: SourceLocation = #_sourceLocation) {
  let expected = studentCopy("肩部伤病", traditional: "肩部傷病", english: "Shoulder injury")
  withKnownIssue(
    "2026-12-10: The profile uses a plural body-part name and plural injury for one area.",
    sourceLocation: sourceLocation
  ) {
    #expect(value == expected, sourceLocation: sourceLocation)
  } when: {
    studentCatalogLanguage == "en" && value == "Shoulders injuries"
  }
}
