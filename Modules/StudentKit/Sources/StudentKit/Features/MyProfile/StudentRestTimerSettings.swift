import Analytics
import Foundation

public struct StudentRestTimerDurations: Equatable, Sendable {
  public let low: Int
  public let mid: Int
  public let high: Int

  public init(low: Int, mid: Int, high: Int) {
    self.low = low
    self.mid = mid
    self.high = high
  }
}

public enum StudentRestTimerPreference: Equatable, Sendable {
  public static let durationRange = 30...600
  public static let durationStep = 15
  public static let defaultLowSeconds = 120
  public static let defaultMidSeconds = 180
  public static let defaultHighSeconds = 240

  case automatic
  case custom(lowSeconds: Int, midSeconds: Int, highSeconds: Int)

  public static var defaultCustom: Self {
    .custom(
      lowSeconds: defaultLowSeconds,
      midSeconds: defaultMidSeconds,
      highSeconds: defaultHighSeconds
    )
  }

  public var customSeconds: StudentRestTimerDurations? {
    guard case .custom(let low, let mid, let high) = self else { return nil }
    return StudentRestTimerDurations(low: low, mid: mid, high: high)
  }

  public func customSeconds(forRPE rpe: Decimal?) -> Int? {
    guard let seconds = customSeconds else { return nil }
    guard let rpe else { return seconds.mid }
    if rpe < 7 { return seconds.low }
    if rpe < 9 { return seconds.mid }
    return seconds.high
  }
}

enum StudentRestTimerCopy {
  static let automaticModeTitle = StudentStrings.localized(.studentRestTimerSettings001)
  static let automaticSummary = StudentStrings.localized(.studentRestTimerSettings002)
  // ⚖️ David 2026-07-28.
  static let customModeTitle = StudentStrings.localized(.studentRestTimerSettings003)

  static func summary(for preference: StudentRestTimerPreference) -> String {
    guard let seconds = preference.customSeconds else { return automaticSummary }
    let durations = [
      durationText(seconds.low),
      durationText(seconds.mid),
      durationText(seconds.high),
    ]
    return "\(customModeTitle) \(durations.joined(separator: "/"))"
  }

  static func durationText(_ seconds: Int) -> String {
    Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))
  }
}

/// Device-local student rest-timer settings. The backend deliberately has no
/// matching preference in this release, so both the fallback and the one-time
/// explanation flag live in UserDefaults and remain injectable for tests.
public protocol StudentRestTimerSettingsStoring: Sendable {
  func ringSettings(for studentID: UUID) -> RestRingSettings
  func saveRingSettings(_ settings: RestRingSettings, for studentID: UUID)
  func accessorySeconds(for studentID: UUID) -> Int
  func setAccessorySeconds(_ seconds: Int, for studentID: UUID)
  func preference(for studentID: UUID) -> StudentRestTimerPreference
  func setPreference(_ preference: StudentRestTimerPreference, for studentID: UUID)
  func hasAcknowledgedExplanation(for studentID: UUID) -> Bool
  func markExplanationAcknowledged(for studentID: UUID)
}

public struct UserDefaultsRestTimerSettingsStore: StudentRestTimerSettingsStoring {
  nonisolated(unsafe) private let defaults: UserDefaults

  public init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }

  public func ringSettings(for studentID: UUID) -> RestRingSettings {
    let key = "meetpr.student.rest_ring.v1.\(studentID.uuidString)"
    if let data = defaults.data(forKey: key),
      let settings = try? JSONDecoder().decode(RestRingSettings.self, from: data),
      RestRingSettings.validDuration(settings.mainSeconds),
      RestRingSettings.validDuration(settings.accessorySeconds)
    {
      return settings
    }
    let oldKey = preferenceKey(for: studentID)
    let settings = RestRingSettings.migrate(
      bands: defaults.data(forKey: oldKey), fixed: defaults.object(forKey: oldKey) as? Int,
      accessory: defaults.object(
        forKey: "meetpr.student.rest_timer.accessory_seconds.\(studentID.uuidString)") as? Int)
    saveRingSettings(settings, for: studentID)
    return settings
  }

  public func saveRingSettings(_ settings: RestRingSettings, for studentID: UUID) {
    guard RestRingSettings.validDuration(settings.mainSeconds),
      RestRingSettings.validDuration(settings.accessorySeconds),
      let data = try? JSONEncoder().encode(settings)
    else { return }
    let key = "meetpr.student.rest_ring.v1.\(studentID.uuidString)"
    if let recorder = Analytics.shared.student, let old = defaults.data(forKey: key),
      let prior = try? JSONDecoder().decode(RestRingSettings.self, from: old)
    {
      prior.reportChanges(to: settings, recorder: recorder)
    }
    defaults.set(data, forKey: key)
  }

  public func accessorySeconds(for studentID: UUID) -> Int {
    let key = "meetpr.student.rest_timer.accessory_seconds.\(studentID.uuidString)"
    guard let seconds = defaults.object(forKey: key) as? Int,
      (30...300).contains(seconds), seconds.isMultiple(of: 15)
    else { return 60 }
    return seconds
  }

  public func setAccessorySeconds(_ seconds: Int, for studentID: UUID) {
    guard (30...300).contains(seconds), seconds.isMultiple(of: 15) else { return }
    defaults.set(
      seconds, forKey: "meetpr.student.rest_timer.accessory_seconds.\(studentID.uuidString)")
  }

  public func preference(for studentID: UUID) -> StudentRestTimerPreference {
    let key = preferenceKey(for: studentID)
    if let data = defaults.data(forKey: key),
      let persisted = try? JSONDecoder().decode(PersistedPreference.self, from: data),
      persisted.version == PersistedPreference.currentVersion,
      Self.isSupportedCustomPreference(persisted.preference)
    {
      return persisted.preference
    }

    guard
      let legacySeconds = defaults.object(forKey: key) as? Int,
      Self.isSupportedDuration(legacySeconds)
    else { return .automatic }

    let migrated = StudentRestTimerPreference.custom(
      lowSeconds: legacySeconds,
      midSeconds: legacySeconds,
      highSeconds: legacySeconds
    )
    setPreference(migrated, for: studentID)
    return migrated
  }

  public func setPreference(_ preference: StudentRestTimerPreference, for studentID: UUID) {
    let key = preferenceKey(for: studentID)
    switch preference {
    case .automatic:
      defaults.removeObject(forKey: key)
    case .custom:
      guard
        Self.isSupportedCustomPreference(preference),
        let data = try? JSONEncoder().encode(PersistedPreference(preference: preference))
      else { return }
      defaults.set(data, forKey: key)
    }
  }

  public func hasAcknowledgedExplanation(for studentID: UUID) -> Bool {
    defaults.bool(forKey: explanationKey(for: studentID))
  }

  public func markExplanationAcknowledged(for studentID: UUID) {
    defaults.set(true, forKey: explanationKey(for: studentID))
  }

  private static func isSupportedCustomPreference(
    _ preference: StudentRestTimerPreference
  ) -> Bool {
    guard let seconds = preference.customSeconds else { return false }
    return isSupportedDuration(seconds.low)
      && isSupportedDuration(seconds.mid)
      && isSupportedDuration(seconds.high)
  }

  private static func isSupportedDuration(_ seconds: Int) -> Bool {
    StudentRestTimerPreference.durationRange.contains(seconds)
      && seconds.isMultiple(of: StudentRestTimerPreference.durationStep)
  }

  private func preferenceKey(for studentID: UUID) -> String {
    "meetpr.student.rest_timer.fixed_seconds.\(studentID.uuidString)"
  }

  private func explanationKey(for studentID: UUID) -> String {
    "meetpr.student.rest_timer.explanation_acknowledged.\(studentID.uuidString)"
  }
}

private struct PersistedPreference: Codable {
  static let currentVersion = 2

  let version: Int
  let lowSeconds: Int
  let midSeconds: Int
  let highSeconds: Int

  init(preference: StudentRestTimerPreference) {
    let seconds = preference.customSeconds
    self.version = Self.currentVersion
    self.lowSeconds = seconds?.low ?? StudentRestTimerPreference.defaultLowSeconds
    self.midSeconds = seconds?.mid ?? StudentRestTimerPreference.defaultMidSeconds
    self.highSeconds = seconds?.high ?? StudentRestTimerPreference.defaultHighSeconds
  }

  var preference: StudentRestTimerPreference {
    .custom(lowSeconds: lowSeconds, midSeconds: midSeconds, highSeconds: highSeconds)
  }
}

// Compatibility for existing preview stores; production uses the versioned ring record above.
extension StudentRestTimerSettingsStoring {
  public func ringSettings(for studentID: UUID) -> RestRingSettings { RestRingSettings() }
  public func saveRingSettings(_ settings: RestRingSettings, for studentID: UUID) {}
}

extension RestRingSettings {
  func reportChanges(to new: Self, recorder: StudentRecorder) {
    for (kind, current, next) in [
      ("main", mainSeconds, new.mainSeconds), ("accessory", accessorySeconds, new.accessorySeconds),
    ] where current != next {
      recorder.record(
        .timer,
        [
          "stage": .enumCase("setting"), "kind": .enumCase(kind),
          "setting": .enumCase("duration"), "preset_sec": .int(next),
        ])
    }
    for (setting, current, next) in [
      ("sound", sound, new.sound), ("vibration", vibration, new.vibration),
    ] where current != next {
      recorder.record(
        .timer,
        [
          "stage": .enumCase("setting"), "setting": .enumCase(setting), "is_enabled": .bool(next),
        ])
    }
  }
}
