import Foundation
import Testing

@testable import AppShell

@MainActor struct SelfTrainRoutingTests {
  @Test func acceptsOnlyCoachInvitationOnConfiguredOrigin() throws {
    let base = try #require(URL(string: "https://example.org/backend"))
    for path in [
      "https://example.org/backend/i/XK7MPQ2RVT",
      "https://example.org/backend/i/XK7MPQ2RVT?from=share",
    ] {
      let url = try #require(URL(string: path))
      #expect(RootView.isCoachInvitation(url, base: base))
    }
    for path in [
      "https://example.org/i/XK7MPQ2RVT", "https://example.org/backend/i/not-a-code",
      "https://other.org/backend/i/XK7MPQ2RVT", "https://example.org:8888/backend/i/XK7MPQ2RVT",
    ] {
      let url = try #require(URL(string: path))
      #expect(!RootView.isCoachInvitation(url, base: base))
    }
  }
}
