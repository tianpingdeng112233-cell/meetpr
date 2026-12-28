import SwiftUI

private struct StudentPresentationBlockedKey: EnvironmentKey {
  static let defaultValue = false
}

extension EnvironmentValues {
  /// Ancestor-owned notices and modals take priority over automatic student setup.
  public var isStudentPresentationBlocked: Bool {
    get { self[StudentPresentationBlockedKey.self] }
    set { self[StudentPresentationBlockedKey.self] = newValue }
  }
}

/// Child-owned workout dialogs report their existing presentation state upward.
struct TrainingPresentationBlockedKey: PreferenceKey {
  static let defaultValue = false

  static func reduce(value: inout Bool, nextValue: () -> Bool) {
    value = value || nextValue()
  }
}

extension View {
  /// A container's own dialogs must not clear a presentation reported by its children.
  func trainingPresentationBlocked(_ blocked: Bool) -> some View {
    transformPreference(TrainingPresentationBlockedKey.self) { $0 = $0 || blocked }
  }
}
