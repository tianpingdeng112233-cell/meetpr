import ChatUI
import CoreModels
import DesignSystem
import Foundation

enum FeedbackVideoAssociation: Equatable, Sendable {
  case none
  case available(CoachFeedbackVideo)
  case unavailable
}

enum FeedbackVideoPresentation {
  static func badge(_ video: CoachFeedbackVideo) -> VideoBadgeInfo {
    VideoBadgeInfo(
      exerciseName: StudentExerciseName.display(video),
      weightKg: video.weightKg.flatMap(Double.init),
      reps: video.reps, setType: SetType(toFailure: video.toFailure),
      rpe: video.rpe.flatMap(Double.init),
      setOrdinal: video.setIndex.map(SetIndexDisplay.number(forZeroBasedIndex:))
    )
  }

  static func association(
    videoID: UUID?,
    video: CoachFeedbackVideo?
  ) -> FeedbackVideoAssociation {
    if let video { return .available(video) }
    if videoID != nil { return .unavailable }
    return .none
  }

  /// Every part is optional and drops out cleanly, so a freely recorded clip
  /// with no set log still gets a usable card instead of "第0组 · kg×次".
  ///
  /// `setIndex` comes from the linked `set_logs.set_index` and remains
  /// zero-based until this display boundary.
  static func summary(_ video: CoachFeedbackVideo, locale: Locale = .current) -> String {
    [
      StudentExerciseName.display(video, locale: locale),
      video.setIndex.map {
        StudentStrings.replacing(
          .feedbackVideoPresentation001,
          values: ["\(SetIndexDisplay.number(forZeroBasedIndex: $0))"],
          locale: locale
        )
      },
      load(
        weightKg: video.weightKg, reps: video.reps, setType: SetType(toFailure: video.toFailure),
        locale: locale),
    ]
    .compactMap { $0 }
    .joined(separator: " · ")
  }

  static func load(
    weightKg: String?,
    reps: Int?, setType: SetType? = nil,
    locale: Locale = .current
  ) -> String? {
    if let setType, setType.isFailure, setType.enteredReps(reps) == nil {
      return (weightKg.map { weight($0) + "kg × " } ?? "")
        + StudentStrings.localizedInLanguage(.loadTypeFailure, locale: locale)
    }
    return switch (weightKg, reps) {
    case (let loadKg?, let reps?):
      StudentStrings.replacing(
        .feedbackVideoPresentation002,
        values: ["\(weight(loadKg))", "\(reps)"],
        locale: locale
      )
    case (let loadKg?, nil): "\(weight(loadKg))kg"
    case (nil, let reps?):
      StudentStrings.replacing(
        .feedbackVideoPresentation003,
        values: ["\(reps)"],
        locale: locale
      )
    case (nil, nil): nil
    }
  }

  static func weight(_ rawValue: String) -> String {
    guard rawValue.contains(".") else { return rawValue }
    let withoutZeros = rawValue.reversed().drop(while: { $0 == "0" }).reversed()
    if withoutZeros.last == "." {
      return String(withoutZeros.dropLast())
    }
    return String(withoutZeros)
  }
}
