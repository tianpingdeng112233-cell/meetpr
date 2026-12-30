import CoreModels
import SwiftUI

struct StudentTrainingPlanRefreshTrigger: Equatable, Sendable {
  private(set) var revision = 0
  private(set) var chatRevision = 0

  mutating func handleScenePhase(_ phase: ScenePhase) {
    guard phase == .active else { return }
    revision += 1
  }

  mutating func handleTabSelection(_ tab: StudentTab) {
    guard tab == .training else { return }
    revision += 1
  }

  mutating func handlePushRoute(_ route: PushRouteIntent) {
    if case .chatMessage = route {
      chatRevision += 1
      return
    }
    guard StudentNotificationRoute.route(for: route) == .plan else { return }
    revision += 1
  }
}
