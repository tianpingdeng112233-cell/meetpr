import CoreModels
import Foundation

/// Neutral notices shown atop the enter-code page (spec 031 D8: rejection is
/// never surfaced as rejection — wiki §3.4 silent semantics).
public enum BindNotice: Hashable, Sendable {
  /// Latest request was rejected — neutral copy, no "拒绝" wording.
  case coachNotAccepting
  /// Latest request lazily expired after 7 days.
  case requestExpired
  /// Coach ended the binding; training history remains available (spec 098).
  case coachUnlinked(coachDisplayName: String?)
  /// Stashed code turned out invalid at submit time.
  case invalidCode
  /// Auto-resubmission failed on transport; stash kept.
  case network

  public var message: String {
    switch self {
    case .coachNotAccepting:
      StudentStrings.localized(.bindGateViewModel001)
    case .requestExpired:
      StudentStrings.localized(.bindGateViewModel002)
    case .coachUnlinked(let coachDisplayName):
      if let coachDisplayName {
        StudentStrings.replacing(.bindGateViewModel005, values: [coachDisplayName])
      } else {
        StudentStrings.localized(.bindGateViewModel006)
      }
    case .invalidCode:
      StudentStrings.localized(.bindGateViewModel003)
    case .network:
      StudentStrings.localized(.bindGateViewModel004)
    }
  }
}

extension BindGateViewModel {
  /// D8 mapping: rejected → neutral "not accepting"; expired → expired copy;
  /// Coach-ended bindings → unlink copy; withdrawn requests / no history → no notice.
  static func notice(for request: BindRequest?) -> BindNotice? {
    switch request?.status {
    case .rejected: return .coachNotAccepting
    case .expired: return .requestExpired
    case .cancelled:
      if let request, request.endedAt != nil {
        let name = request.coachDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        return .coachUnlinked(coachDisplayName: name?.isEmpty == false ? name : nil)
      } else {
        return nil
      }
    case .pending, .accepted, .none: return nil
    }
  }
}
