import Foundation
import Testing
import ViewInspector

@testable import StudentKit

struct MeetResultBestTests {
  private func meet(
    _ date: String, total: String?, equipment: MeetEquipment = .raw, isTotalPr: Bool = false
  ) -> MeetResultSummary {
    MeetResultSummary(
      id: UUID(), name: "Meet", meetDate: date, federation: "IPF", weightClass: "76",
      equipment: equipment, place: nil, entryMode: .best, squatBestKg: nil, benchBestKg: nil,
      deadliftBestKg: nil, totalKg: total, glPoints: nil, isTotalPr: isTotalPr)
  }

  @Test func prefersHighestRawTotalOverFlaggedEquippedResult() {
    let equipped = meet("2026-03-01", total: "1100", equipment: .equipped, isTotalPr: true)
    let lower = meet("2026-01-01", total: "975")
    let winner = meet("2026-02-01", total: "1000.5")
    let list = MeetResultList(items: [equipped, lower, winner])
    #expect(list.best == winner)
  }

  @Test func equalTotalsFavorEarliestMeetDateInEitherListOrder() {
    let earlier = meet("2026-02-01", total: "512.50")
    let later = meet("2026-12-01", total: "512.5", isTotalPr: true)
    for items in [[later, earlier], [earlier, later]] {
      #expect(MeetResultList(items: items).best == earlier)
    }
  }

  @Test func fallsBackToBestEquippedResultWhenRawHasNoTotal() {
    let lower = meet("2026-01-01", total: "725", equipment: .equipped, isTotalPr: true)
    let winner = meet("2026-02-01", total: "730", equipment: .equipped)
    let tied = meet("2026-03-01", total: "730.00", equipment: .equipped)
    let equipped = [tied, lower, winner]
    for items in [equipped, equipped + [meet("2026-04-01", total: nil)]] {
      #expect(MeetResultList(items: items).best == winner)
    }
  }

  @Test func noBestWithoutAnyTotals() {
    let missing = [
      meet("2026-02-01", total: nil, isTotalPr: true),
      meet("2026-03-01", total: nil, equipment: .equipped),
    ]
    for items in [[], missing] {
      #expect(MeetResultList(items: items).best == nil)
    }
  }

  @MainActor @Test func onlyTheBestMeetRowHasAPRBadge() throws {
    let raw = meet("2026-02-01", total: "512.5")
    let equipped = meet("2026-03-01", total: "600", equipment: .equipped, isTotalPr: true)
    let missing = meet("2026-04-01", total: nil, isTotalPr: true)
    for items in [[equipped, raw], [equipped], [missing], []] {
      var opened: [UUID] = []
      let list = MeetResultList(items: items)
      let page = MeetResultsPage(
        list: list, showsTargetEditor: .constant(false), add: {}, open: { opened.append($0) })
      let buttons = try page.inspect().findAll(ViewType.Button.self)
      for button in buttons where (try? button.labelView().find(text: "PR")) != nil {
        try button.tap()
      }
      #expect(opened == (list.best.map { [$0.id] } ?? []))
    }
  }
}
