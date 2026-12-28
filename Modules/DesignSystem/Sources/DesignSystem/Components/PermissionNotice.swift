import Foundation

public enum PermissionState: Sendable {
  case undetermined, allowed, denied
}

public enum PermissionNotice: String, Sendable {
  case record, selfRecord, playback, chatPhoto, album, upload, reminder

  public enum Decision: Sendable {
    case sheet, proceed, denied
  }

  public func decision(for states: [PermissionState], uploadNoticeShown: Bool = false) -> Decision {
    if states.contains(.denied) { return .denied }
    guard states.contains(.undetermined) else { return .proceed }
    return self == .upload && uploadNoticeShown ? .proceed : .sheet
  }
}
