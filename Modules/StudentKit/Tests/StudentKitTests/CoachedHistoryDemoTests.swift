#if DEBUG || DEMO_MODE
  import Foundation
  import Testing

  @testable import StudentKit

  @Test func coachedHistoryLaunchScenariosMatchPrototype() throws {
    for value in ["normal", "active", "moved", "double", "later", "new", "noplan", "unbound"] {
      let demo = try #require(CoachedHistoryDemo.launch(arguments: ["-coached-history", value]))
      let data = StudentCalendarData(
        days: demo.plan?.days ?? [], logs: demo.logs, added: demo.added,
        catalog: demo.catalog, now: demo.today)
      let sessions = data.sessions.values.flatMap { $0 }
      switch value {
      case "normal": #expect(data.sessions[data.today]?.first?.code == "W4D4")
      case "active": #expect(data.sessions[data.today]?.first?.state == .active)
      case "moved": #expect(data.moved.values.joined().contains { $0.code == "W4D2" })
      case "double":
        #expect(data.sessions.values.contains { $0.map(\.code) == ["W4D3", "W4D4"] })
      case "later":
        #expect(
          sessions.contains {
            $0.code == "W4D3" && $0.state == .done && $0.sets.count(where: \.recorded) == 4
          })
      case "new": #expect(!sessions.isEmpty && sessions.allSatisfy { $0.state == .pending })
      case "noplan": #expect(data.grid.days.isEmpty)
      default:
        #expect(demo.plan == nil && !sessions.isEmpty)
        #expect(sessions.allSatisfy { $0.week != nil && $0.state == .done })
        #expect(sessions.flatMap(\.moves).allSatisfy { $0.note == nil })
      }
    }
  }
#endif
