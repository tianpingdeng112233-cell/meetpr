import Foundation
import Testing
import ViewInspector

@testable import DesignSystem

@MainActor
@Suite("Number pad shortcuts")
struct NumberPadShortcutTests {
  @Test(arguments: [MeetPRNumberPad.Field.weight, .reps], [MeetPRNumberPad.Field.rpe, .rir])
  func allDayShowsEffortPicksWhileEditingOtherFields(
    field: MeetPRNumberPad.Field, effort: MeetPRNumberPad.Field
  ) throws {
    let pad = MeetPRNumberPad(
      field: field, text: "12", contextText: "Set 3", unit: nil,
      onTextCommit: { _ in }, onCancel: {},
      allDayActions: .init(
        exerciseName: "Squat", doneTitle: "Done", effortField: effort, effortText: { "" },
        onPickEffort: { _ in }, onAdd: {}, onFillUp: {}, onFillDown: {}, onDone: {})
    )
    let picks = try pad.inspect().findAll(ViewType.Button.self) {
      (try? $0.accessibilityIdentifier().hasPrefix("numberPad.quick.")) == true
    }
    let values =
      effort == .rir
      ? ["0", "1", "2", "3", "4", "5"]
      : ["6", "6.5", "7", "7.5", "8", "8.5", "9", "9.5", "10"]
    #expect(
      try picks.map { try $0.accessibilityIdentifier() } == values.map { "numberPad.quick." + $0 })
    _ = try pad.inspect().find(text: effort == .rir ? "RIR" : "RPE")
    _ = try pad.inspect().find(text: "Squat")
  }

  @Test func otherPresentationsHaveNoAllDayKeys() throws {
    let pads = [
      MeetPRNumberPad(value: 75, onCommit: { _ in }, onCancel: {}),
      MeetPRNumberPad(field: .rpe, value: 8, onCommit: { _ in }, onCancel: {}),
      MeetPRNumberPad(
        field: .reps, text: "5", contextText: "Row", unit: nil,
        onTextCommit: { _ in }, onCancel: {}),
    ]
    for pad in pads {
      let keys = try pad.inspect().findAll(ViewType.Button.self) {
        (try? $0.accessibilityIdentifier().hasPrefix("numberPad.")) == true
      }
      #expect(keys.isEmpty)
    }
  }

  @Test func allDayRIRHasSixQuickPicksAndNoNextAction() throws {
    let pad = MeetPRNumberPad(
      field: .rir, text: "2", contextText: "Set 3", unit: nil, commitTitle: "Next",
      onTextCommit: { _ in }, onCancel: {},
      allDayActions: .init(
        exerciseName: "Squat", doneTitle: "Done", effortField: .rir, effortText: { "" },
        onPickEffort: { _ in }, onAdd: {}, onFillUp: {}, onFillDown: {}, onDone: {})
    )
    let picks = try pad.inspect().findAll(ViewType.Button.self) {
      (try? $0.accessibilityIdentifier().hasPrefix("numberPad.quick.")) == true
    }
    #expect(picks.count == 6)
    #expect(try pad.inspect().find(text: "RIR").string() == "RIR")
    #expect(try pad.inspect().find(text: " · Set 3").string() == " · Set 3")
    #expect(try pad.inspect().find(text: "Done").string() == "Done")
    #expect(try pad.inspect().findAll(ViewType.Text.self) { try $0.string() == "Next" }.isEmpty)
    #expect(
      try pad.inspect().find(viewWithAccessibilityIdentifier: "numberPad.digit..").button()
        .isDisabled())
  }

  @Test func allDayFunctionKeysAndQuickPicksForwardActions() throws {
    var actions: [String] = []
    var selected: String?
    let pad = MeetPRNumberPad(
      field: .rpe, text: "8", contextText: "Set 3", unit: nil,
      onTextCommit: { _ in }, onCancel: { actions.append("dismiss") },
      onTextChange: { selected = $0 },
      allDayActions: .init(
        exerciseName: "Squat", doneTitle: "Done", effortField: .rpe, effortText: { "" },
        onPickEffort: { _ in }, onAdd: { actions.append("add") },
        onFillUp: { actions.append("up") }, onFillDown: { actions.append("down") },
        onDone: { actions.append("done") }))
    for key in ["add", "fillUp", "fillDown", "done", "dismiss"] {
      try pad.inspect().find(viewWithAccessibilityIdentifier: "numberPad.\(key)").button().tap()
    }
    #expect(actions == ["add", "up", "down", "done", "dismiss"])
    let picks = try pad.inspect().findAll(ViewType.Button.self) {
      (try? $0.accessibilityIdentifier().hasPrefix("numberPad.quick.")) == true
    }
    #expect(picks.count == 9)
    try pad.inspect().find(viewWithAccessibilityIdentifier: "numberPad.quick.8.5").button().tap()
    #expect(selected == "8.5")
  }

  @Test("Untouched localized weight keeps its original value", arguments: ["de_DE", "fr_FR"])
  func untouchedLocalizedWeight(localeIdentifier: String) {
    let input = MeetPRNumberPadInputValue(
      value: 100.5, field: .weight, locale: Locale(identifier: localeIdentifier)
    )

    #expect(input.placeholder == "100,5")
    #expect(input.resolve("") == 100.5)
  }

  @Test("Untouched accessory weight and RPE keep their decimals", arguments: ["de_DE", "fr_FR"])
  func untouchedAccessoryAndRPE(localeIdentifier: String) {
    let locale = Locale(identifier: localeIdentifier)
    let accessory = MeetPRNumberPadInputValue(
      value: 5.5, field: .weight, minimumWeight: 0, locale: locale
    )
    let rpe = MeetPRNumberPadInputValue(value: 8.5, field: .rpe, locale: locale)

    #expect(accessory.placeholder == "5,5")
    #expect(accessory.resolve("") == 5.5)
    #expect(rpe.placeholder == "8,5")
    #expect(rpe.resolve("") == 8.5)
  }

  @Test("Typed keypad decimal replaces the localized placeholder", arguments: ["de_DE", "fr_FR"])
  func typedValueWins(localeIdentifier: String) {
    let input = MeetPRNumberPadInputValue(
      value: 100.5, field: .weight, locale: Locale(identifier: localeIdentifier)
    )

    #expect(input.resolve("102.5") == 102.5)
    #expect(input.resolve("10") == 20)
  }

  @Test("Next and sync forward the untouched value", arguments: ["Next", "Sync"])
  func shortcutsForwardUntouchedValue(title: String) throws {
    var nextValue: Double?
    var syncValue: Double?
    let pad = MeetPRNumberPad(
      value: 100.5,
      syncTitle: "Sync",
      nextTitle: "Next",
      onCommit: { _ in Issue.record("Shortcut must not submit the confirm action") },
      onSync: { syncValue = $0 },
      onNext: { nextValue = $0 },
      onCancel: { Issue.record("Shortcut must not cancel") }
    )

    try pad.inspect().find(button: title).tap()

    #expect(title == "Next" ? nextValue == 100.5 : syncValue == 100.5)
  }
}

@MainActor
@Test func rirKeypadKeepsZeroAndTwoInsteadOfApplyingRPEFloor() {
  #expect(MeetPRNumberPad.snapped(0, field: .rir) == 0)
  #expect(MeetPRNumberPad.snapped(2, field: .rir) == 2)
  #expect(MeetPRNumberPad.snapped(12, field: .rir) == 9)
}
