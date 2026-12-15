import XCTest

/// Run against DemoStudent with the existing scripts/ui-tests host.
@MainActor
final class InjuryConsentUITests: XCTestCase {
  func testStepFourRequiresConsentForNotesAndAreas() {
    continueAfterFailure = false
    let app = XCUIApplication(bundleIdentifier: "com.meetpr.app")
    app.launchArguments = [
      "-spec088-profile", "injury-wizard", "-AppleLanguages", "(zh-Hans)",
    ]
    app.launch()
    let checkbox = app.buttons["injury.consent.checkbox"]
    XCTAssertTrue(checkbox.waitForExistence(timeout: 10))
    let notes = app.textViews["injury.notes"]
    let shoulder = app.buttons["injury.area.shoulder"]
    XCTAssertTrue(notes.exists)
    XCTAssertTrue(shoulder.exists)
    XCTAssertFalse(notes.isEnabled)
    XCTAssertFalse(shoulder.isEnabled)
    checkbox.tap()
    XCTAssertTrue(notes.isEnabled)
    XCTAssertTrue(shoulder.isEnabled)
    shoulder.tap()
    XCTAssertTrue(shoulder.isSelected)
    notes.tap()
    notes.typeText("123")
    XCTAssertEqual(notes.value as? String, "123")
    checkbox.tap()
    XCTAssertFalse(shoulder.isSelected)
    XCTAssertFalse(notes.isEnabled)
    checkbox.tap()
    XCTAssertEqual(notes.value as? String ?? "", "")
    XCTAssertFalse(shoulder.isSelected)
  }
}
