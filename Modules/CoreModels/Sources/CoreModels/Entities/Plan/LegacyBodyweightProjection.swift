import Foundation

/// Exact compatibility encoding emitted for bodyweight by the backend.
/// A marker alone must never replace a real weight or another RPE target.
public func isLegacyBodyweightProjection(
  loadMode: PlanLoadMode?,
  intensityMode: IntensityMode?,
  targetValue: Decimal?,
  coachNote: String?
) -> Bool {
  loadMode == nil && intensityMode == .rpe && targetValue == 10
    && coachNote.flatMap(legacyBodyweightMarker(in:)) != nil
}

func legacyBodyweightMarker(in note: String) -> Range<String.Index>? {
  note.range(
    of: #"(?<![^\s·,，;；|｜/])(?:自重|bodyweight)(?:[\s·,，;；|｜/]+|$)"#,
    options: [.regularExpression, .caseInsensitive])
}
