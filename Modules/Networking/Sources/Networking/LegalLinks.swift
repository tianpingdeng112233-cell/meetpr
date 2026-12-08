import Foundation

public enum LegalLinks {
  public static func privacy(for track: MeetPRBuildTrack) -> URL {
    url(track == .china ? "https://meetpr.cn/privacy/" : "https://meetpr.app/privacy/en")
  }

  public static func terms(for track: MeetPRBuildTrack) -> URL {
    url(track == .china ? "https://meetpr.cn/terms/" : "https://meetpr.app/terms/")
  }

  private static func url(_ literal: String) -> URL {
    guard let url = URL(string: literal) else { preconditionFailure("Invalid legal URL") }
    return url
  }
}
