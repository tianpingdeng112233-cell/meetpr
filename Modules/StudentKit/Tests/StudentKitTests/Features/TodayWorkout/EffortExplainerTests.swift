import Foundation
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor
struct EffortExplainerPresentationTests {
  @Test(arguments: [ActualEffortMode.rpe, .rir])
  func inlineHelpDefersUpdateNotesUntilDismissed(kind: ActualEffortMode) async throws {
    let presentation = EffortExplainerButton.Presentation()
    let help = EffortExplainerButton(kind: kind, isInlineHeader: true, presentation: presentation)
    let sheet = help.trainingPresentationBlocked(false).trainingPresentationBlocked(false)
    let updates = UpdateNotesSession(
      studentID: UUID(), repository: nil, defaults: .standard, launch: UpdateLaunch(), demo: true)
    #expect(try !isBlocked(sheet))
    try help.inspect().find(ViewType.Button.self).tap()
    try #require(presentation.isPresented)
    await updates.prepare()
    updates.consider(eligible: try !isBlocked(sheet), bound: true, planPresented: false)
    #expect(!updates.isPresented)

    #if os(iOS)
      let cover = try help.inspect().find(ViewType.Button.self).fullScreenCover()
    #else
      let cover = try help.inspect().find(ViewType.Button.self).sheet()
    #endif
    presentation.isPresented = false
    #expect(try isBlocked(sheet))
    try cover.dismiss()
    updates.consider(eligible: try !isBlocked(sheet), bound: true, planPresented: false)
    #expect(updates.isPresented)
  }

  @Test func idleHelpDoesNotClearARowOrSheetDialog() throws {
    let help = EffortExplainerButton(kind: .rpe, isInlineHeader: true)
    let row = help.trainingPresentationBlocked(true)
    #expect(try isBlocked(row.trainingPresentationBlocked(false)))
    let idleRow = help.trainingPresentationBlocked(false)
    #expect(try isBlocked(idleRow.trainingPresentationBlocked(true)))
  }

  @Test(arguments: [true, false])
  func otherHelpButtonsKeepTheirOwnPresentation(accessory: Bool) throws {
    let presentation = EffortExplainerButton.Presentation()
    let help = EffortExplainerButton(
      kind: .rir, isAccessoryHeader: accessory, presentation: presentation)
    try help.inspect().find(ViewType.Button.self).tap()
    #expect(presentation.isPresented)
    #expect(try !isBlocked(help))
  }

  private func isBlocked(_ view: some View) throws -> Bool {
    var result = false
    let probe = view.backgroundPreferenceValue(TrainingPresentationBlockedKey.self) { blocked in
      result = blocked
      return Color.clear
    }
    _ = try #require(ImageRenderer(content: probe).cgImage)
    return result
  }
}

@Suite struct EffortExplainerTests {
  @Test func cardsMatchApprovedCopyWithoutCrossReferencingTheOtherScale() {
    let rpe = EffortExplainer.content(for: .rpe, locale: studentTestLocale)
    #expect(
      rpe.title
        == studentCopy(
          "RPE · 这组有多吃力", traditional: "RPE · 這組有多吃力", english: "RPE · How hard was that set"))
    #expect(
      rpe.subtitle
        == studentCopy(
          "满分 10，越高越吃力", traditional: "滿分 10，越高越吃力", english: "Out of 10. Higher means harder."))
    #expect(
      rpe.closing
        == studentCopy(
          "估不准没关系，选最接近的就行", traditional: "估不準沒關係，選最接近的就行",
          english: "Not sure? Pick the closest one."))
    #expect(rpe.helpLabel == studentCopy("RPE 是什么", traditional: "RPE 是什麼", english: "What is RPE"))
    #expect(rpe.example == nil)
    #expect(rpe.rows.map(\.value) == ["10", "9.5", "9", "8.5", "8", "7.5", "7", "5–6"])
    #expect(
      rpe.rows.map(\.description) == [
        studentCopy("做不动了", traditional: "做不動了", english: "Couldn't do another rep"),
        studentCopy(
          "做不了下一次，但能再加点重", traditional: "做不了下一下，但能再加點重",
          english: "No more reps, but could add a little weight"),
        studentCopy("还剩 1 次", traditional: "還剩 1 下", english: "1 rep left"),
        studentCopy("还剩 1–2 次", traditional: "還剩 1–2 下", english: "1–2 reps left"),
        studentCopy("还剩 2 次", traditional: "還剩 2 下", english: "2 reps left"),
        studentCopy("还剩 2–3 次", traditional: "還剩 2–3 下", english: "2–3 reps left"),
        studentCopy("还剩 3 次", traditional: "還剩 3 下", english: "3 reps left"),
        studentCopy("还剩 4–6 次", traditional: "還剩 4–6 下", english: "4–6 reps left"),
      ])
    checkRIRCopy()
  }

  private func checkRIRCopy() {
    let rir = EffortExplainer.content(for: .rir, locale: studentTestLocale)
    #expect(rir.rows.isEmpty)
    #expect(
      rir.title
        == studentCopy(
          "RIR · 还能再做几次", traditional: "RIR · 還能再做幾下", english: "RIR · Reps left in the tank"))
    #expect(
      rir.subtitle
        == studentCopy(
          "这组做完，同样的重量还能再做几次，就填几", traditional: "這組做完，同樣的重量還能再做幾下，就填幾",
          english:
            "After the set, how many more reps could you do "
            + "with the same weight? Enter that number."
        ))
    #expect(
      rir.example
        == studentCopy(
          "例：做了 6 次，觉得最多能做 8 次 → 填 2", traditional: "例：做了 6 下，覺得最多能做 8 下 → 填 2",
          english: "Example: you did 6 and could have done 8 → enter 2"))
    #expect(
      rir.closing
        == studentCopy(
          "一次也做不动了就填 0", traditional: "一下也做不動了就填 0", english: "Couldn't do another rep? Enter 0."))
    #expect(rir.helpLabel == studentCopy("RIR 是什么", traditional: "RIR 是什麼", english: "What is RIR"))

  }
}

@Suite struct RIRStepperCopyTests {
  @Test func hintUsesRemainingRepsWithoutRPEConversion() {
    let examples = [
      ("0", studentCopy("做不动了", traditional: "做不動了", english: "Couldn't do another rep")),
      ("1", studentCopy("还剩 1 次", traditional: "還剩 1 下", english: "1 rep left")),
      ("2", studentCopy("还剩 2 次", traditional: "還剩 2 下", english: "2 reps left")),
      ("9", studentCopy("还剩 9 次", traditional: "還剩 9 下", english: "9 reps left")),
    ]
    for (input, expected) in examples {
      #expect(EffortExplainer.rirStepperCopy(input, locale: studentTestLocale) == expected)
    }
    #expect(EffortExplainer.rirStepperCopy("", locale: studentTestLocale) == nil)
    for invalid in ["-1", "10", "1.5", "abc"] {
      #expect(EffortExplainer.rirStepperCopy(invalid, locale: studentTestLocale) == nil)
    }
  }
}
