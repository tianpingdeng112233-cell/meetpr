import Foundation

extension PrescribedSet {
  public var isBodyweight: Bool {
    if let loadMode { return loadMode == .bodyweight }
    // Legacy read models split the wire target into weightKg and rpe.
    // An explicit weight takes precedence, even when an RPE is also present.
    return isLegacyBodyweightProjection(
      loadMode: loadMode,
      intensityMode: weightKg == nil ? .rpe : .weight,
      targetValue: weightKg ?? rpe,
      coachNote: coachNote)
  }

  public var hasUnspecifiedLoad: Bool {
    (loadMode == .freeWeight && topSetDropKg == nil) || isBodyweight
  }

  /// Explicit loads take precedence over resolved percentages and history.
  public var allowsWeightSuggestion: Bool {
    weightKg == nil && weightRange == nil && !hasUnspecifiedLoad
  }

  public var isCanonicalBodyweight: Bool {
    loadMode == .bodyweight && !usesLegacyBodyweightMarker
  }

  /// Remove only the first standalone compatibility marker in an old projection.
  public var visibleCoachNote: String? {
    guard let coachNote else { return nil }
    if topSetDropKg != nil {
      let separator = coachNote.lastIndex(where: \.isNewline)
      let start = separator.map { coachNote.index(after: $0) } ?? coachNote.startIndex
      guard coachNote[start...].wholeMatch(of: #/顶组 -\d+(\.5)? kg/#) != nil else {
        return coachNote
      }
      guard let separator else { return nil }
      let original = coachNote[..<separator]
      return original.allSatisfy(\.isWhitespace) ? nil : String(original)
    }
    if isCanonicalBodyweight { return coachNote }
    if isBodyweight, let marker = legacyBodyweightMarker(in: coachNote) {
      let original = coachNote.replacingCharacters(in: marker, with: "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
      return original.isEmpty ? nil : original
    }
    let trimmed = coachNote.trimmingCharacters(
      in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: " ·,，;；|｜/")))
    return trimmed.isEmpty ? nil : trimmed
  }

  /// Legacy rows (`load_mode == null`) keep the pre-072 rendering and prefill
  /// paths byte-for-byte; only new-form rows enter the six-form presentation.
  public var isLegacyPrescription: Bool {
    loadMode == nil
  }

  public var effectivePercentageAnchor: PercentageAnchor {
    percentageAnchor ?? .registeredOneRM
  }
}
