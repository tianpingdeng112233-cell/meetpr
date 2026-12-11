import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor
@Test(arguments: [false, true])
func progressMenuKeepsSixRowsAndRemovesFeedbackWhileUnavailable(failed: Bool) throws {
  var destinations: [ProgressMenuDestination] = []
  let view = ProgressMenuContent(
    values: nil, isFailed: failed, onOpen: { destinations.append($0) }, onRetry: {})
  let rows = try view.inspect().findAll(StudentMenuRow.self)
  #expect(rows.count == 6)
  #expect(
    try rows.map { try $0.actualView().title } == [
      StudentStrings.localized(.progressE1rm), StudentStrings.localized(.e1rmSourceHistory),
      StudentStrings.localized(.bodyWeightTitle),
      StudentStrings.localized(.progressIntensity),
      StudentStrings.localized(.rpeTableTitle), StudentStrings.localized(.conversionTitle),
    ])
  for row in rows {
    #expect(try row.actualView().value == nil)
    try row.find(ViewType.Button.self).tap()
  }
  #expect(destinations == [.e1rm, .history, .bodyWeight, .intensity, .rpeTable, .conversion])
  #expect(try view.inspect().findAll(GrowthE1RMCard.self).isEmpty)
  #expect(try view.inspect().findAll(VolumeIntensityChart.self).isEmpty)
}

@Test(arguments: [true, false])
func unboundGrowthLocksOnlyPersonalHistoryDestinations(hasRecords: Bool) {
  for page in [ProgressMenuDestination.e1rm, .history, .intensity] {
    #expect(page.showsExample(hasRecords: hasRecords) == !hasRecords)
  }
  for page in [ProgressMenuDestination.bodyWeight, .rpeTable, .conversion] {
    #expect(!page.showsExample(hasRecords: hasRecords))
  }
}

@MainActor
@Test func selfTrainingKeepsItsOriginalProgressMenu() throws {
  let view = ProgressMenuContent(
    values: nil, showsConversion: false, isFailed: false, onOpen: { _ in }, onRetry: {})
  let rows = try view.inspect().findAll(StudentMenuRow.self)
  #expect(
    try rows.map { try $0.actualView().title }
      == [
        ProgressMenuDestination.e1rm, .history, .bodyWeight, .intensity, .rpeTable,
      ].map(\.title))
}
