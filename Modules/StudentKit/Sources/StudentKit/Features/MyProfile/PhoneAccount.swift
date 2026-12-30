import Observation
import SwiftUI

/// Shared across the hosted training and profile tabs. Session and credentials stay in AppShell.
@MainActor @Observable
public final class PhoneAccount {
  public enum Status { case checking, unavailable, disabled, ready }
  public var status: Status = .checking
  public var retryTitle = ""
  public var retry: (@MainActor () async -> Void)?

  public enum Dialog { case bind, change, setPassword }
  public var dialog: Dialog?
  public var toast: String?

  public static func loginSucceeded() { UpdateLaunch.shared = UpdateLaunch() }

  private var online: Bool?
  private var wasOffline = false
  /// Only holds back the binding prompt. Chat must keep polling while someone types.
  public var keyboardVisible = false
  var canPrompt: Bool { needsPrompt && online == true && !wasOffline && !keyboardVisible }

  public func monitorConnectivity() async {
    let monitor = UploadNetworkMonitor()
    defer { withExtendedLifetime(monitor) {} }
    for await available in monitor.updates {
      guard !Task.isCancelled else { return }
      await connectionChanged(available)
    }
  }

  func connectionChanged(_ connected: Bool) async {
    let reconnect = online == false && connected
    online = connected
    if !connected {
      wasOffline = true
      needsPrompt = false
    }
    if reconnect { await retryIfNeeded() }
  }

  // A reconnect can arrive while the initial offline request is still failing.
  private var retryPending = false

  public func finishLookup(_ result: Status) async {
    status = result
    let pending = retryPending
    retryPending = false
    if pending && result == .unavailable { await retryIfNeeded() }
  }

  public func retryIfNeeded() async {
    if status == .checking {
      retryPending = true
      return
    }
    guard status == .unavailable else { return }
    await retry?()
  }

  public var needsPrompt = false
  public var demo = false
  public var hasPassword = true
  public var masked: String?
  public var numberTitle = ""
  public var linkTitle = ""
  public var passwordTitle = ""

  public init() {}

  public static func privacyPresented() { UpdateLaunch.shared.privacyPresented() }
  public static func backgrounded() { UpdateLaunch.shared.backgrounded() }
}

public struct PhoneSupport: View {
  public init() {}

  public var body: some View {
    NavigationStack { FeedbackFormView {} }
  }
}

enum PhonePrompt {
  static func allowed(
    eligible: Bool, consumed: Bool, reserved: Bool, checkedUpdates: Bool, needsPhone: Bool
  ) -> Bool {
    eligible && !consumed && !reserved && checkedUpdates && needsPhone
  }
}
