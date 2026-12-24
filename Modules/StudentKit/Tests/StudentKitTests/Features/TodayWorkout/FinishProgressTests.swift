import DesignSystem
import Foundation
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

#if os(macOS)
  import AppKit
#endif

@Test func finishMaskCentersTheFadeAndCoversBothEnds() {
  #expect(TrainingSetProgress.fade(fraction: 0, width: 350) == nil)
  #expect(TrainingSetProgress.fade(fraction: 1 / 14, width: 350) == 7...43)
  #expect(TrainingSetProgress.fade(fraction: 0.5, width: 350) == 157...193)
  #expect(TrainingSetProgress.fade(fraction: 13 / 14, width: 350) == 307...343)
  #expect(TrainingSetProgress.fade(fraction: 1, width: 350) == 350...350)
}

@MainActor
@Test func finishButtonGivesPressFeedbackAndCastsAShadow() throws {
  let button = FinishTrainingButton(action: {})
  #expect(try button.inspect().button().buttonStyle() is PressScaleButtonStyle)
  #if os(macOS)
    let filling = FinishTrainingButton(action: {}, finishing: true)
    let fill = ImageRenderer(content: filling.frame(width: 320))
    let image = try NSBitmapImageRep(cgImage: #require(fill.cgImage))
    let center = try #require(image.colorAt(x: 28, y: 26))
    #expect(center.alphaComponent == 1)
    for scheme in [ColorScheme.light, .dark] {
      let renderer = ImageRenderer(
        content: button.frame(width: 320).padding(20).environment(\.colorScheme, scheme))
      let bitmap = try NSBitmapImageRep(cgImage: #require(renderer.cgImage))
      let sample = try #require(bitmap.colorAt(x: 180, y: bitmap.pixelsHigh - 17))
      #expect(sample.alphaComponent > 0)
    }
  #endif
}

@MainActor
@Test func finishButtonAndQuickLogActivateOnTapAndRespectBusyState() throws {
  let day = StudentAddedTestPlan.unsettledDemo().days[0]
  var drafts = TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: [])
  drafts[0].failed = true
  let progress = TrainingSetProgress(drafts)
  var taps = 0
  let button = FinishTrainingButton(action: { taps += 1 }, progress: progress)
  let control = try button.inspect().button()
  #expect(try control.accessibilityValue().string() == progress.spoken)
  try control.tap()
  let quick = FinishTrainingButton(
    action: { taps += 1 }, title: StudentStrings.localized(.quickLog016))
  try quick.inspect().button().tap()
  #expect(taps == 2)
  let busy = FinishTrainingButton(action: {}, progress: progress, finishing: true)
  #expect(try busy.inspect().button().isDisabled())
}

#if os(macOS)
  @MainActor
  @Test func renderedFadeCrossesHalfwayAtThePrescribedFraction() throws {
    func render(_ count: Int) throws -> NSBitmapImageRep {
      let renderer = ImageRenderer(
        content: FinishTrainingBackground(fraction: CGFloat(count) / 14)
          .frame(width: 350, height: 52)
          .environment(\.colorScheme, .light))
      let image = try #require(renderer.cgImage)
      return NSBitmapImageRep(cgImage: image)
    }
    let empty = try render(0)
    let full = try render(14)
    for count in [1, 7, 13] {
      let partial = try render(count)
      func coverage(_ column: Int) throws -> CGFloat {
        let base = try #require(empty.colorAt(x: column, y: 26)).blueComponent
        let filled = try #require(full.colorAt(x: column, y: 26)).blueComponent
        let sample = try #require(partial.colorAt(x: column, y: 26)).blueComponent
        return (sample - base) / (filled - base)
      }
      let middle = count * 25
      #expect(try coverage(middle - 2) > 0.5)
      #expect(try coverage(middle + 1) < 0.5)
      #expect(try coverage(4) > 0.95)
      #expect(try coverage(345) < 0.05)
    }
  }
#endif
