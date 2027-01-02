import Foundation

struct RecorderTrimSuggestionState: Equatable, Sendable {
  private let isPermanentlyDisabled: Bool
  private var dismissed = false

  init(isPermanentlyDisabled: Bool) {
    self.isPermanentlyDisabled = isPermanentlyDisabled
  }

  func shouldShow(sourceDuration: Double, isReady: Bool) -> Bool {
    isReady && sourceDuration > 60 && !isPermanentlyDisabled && !dismissed
  }

  mutating func dismiss() {
    dismissed = true
  }
}

enum RecorderTrimSuggestionPreference {
  private static let key = "videoRecorder.neverSuggestTrim"

  static func isPermanentlyDisabled(in defaults: UserDefaults = .standard) -> Bool {
    defaults.bool(forKey: key)
  }

  static func completeTrim(_ selection: VideoTrimSelection, in defaults: UserDefaults) {
    // An automatic cap or a shifted full-width window is not a user trim.
    guard selection.isValid, selection.isShortened else { return }
    disablePermanently(in: defaults)
  }

  static func disablePermanently(in defaults: UserDefaults = .standard) {
    defaults.set(true, forKey: key)
  }
}
