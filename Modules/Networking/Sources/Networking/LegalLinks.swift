import Foundation

public enum LegalLinks {
  public static func privacy(for track: MeetPRBuildTrack) -> URL {
    url(track == .china ? "https://meetpr.cn/privacy/?from=app" : "https://meetpr.app/privacy/en")
  }

  /// The injury-consent section of the privacy policy (v2.4, spec 126).
  /// Only the Chinese policy carries the anchor; the English page opens at the top.
  public static func injuryConsent(for track: MeetPRBuildTrack) -> URL {
    track == .china
      ? url("https://meetpr.cn/privacy/?from=app#injury-consent") : privacy(for: track)
  }

  public static func terms(for track: MeetPRBuildTrack) -> URL {
    url(track == .china ? "https://meetpr.cn/terms/?from=app" : "https://meetpr.app/terms/")
  }

  public static func support(for track: MeetPRBuildTrack) -> URL {
    url(track == .china ? "https://meetpr.cn/support/?from=app" : "https://meetpr.cn/support/")
  }

  private static func url(_ literal: String) -> URL {
    guard let url = URL(string: literal) else { preconditionFailure("Invalid legal URL") }
    return url
  }
}
