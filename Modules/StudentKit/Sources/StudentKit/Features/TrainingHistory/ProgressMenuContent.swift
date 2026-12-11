import DesignSystem
import SwiftUI

enum ProgressMenuDestination: CaseIterable, Hashable, Sendable {
  case e1rm
  case history
  case bodyWeight
  case feedback
  case intensity
  case rpeTable
  case conversion

  func showsExample(hasRecords: Bool) -> Bool {
    switch self {
    case .e1rm, .history, .intensity: !hasRecords
    case .bodyWeight, .feedback, .rpeTable, .conversion: false
    }
  }

  var title: String {
    switch self {
    case .e1rm: StudentStrings.localized(.progressE1rm)
    case .history: StudentStrings.localized(.e1rmSourceHistory)
    case .feedback: StudentStrings.localized(.feedbackInboxView006)
    case .bodyWeight: StudentStrings.localized(.bodyWeightTitle)
    case .conversion: StudentStrings.localized(.conversionTitle)
    case .rpeTable: StudentStrings.localized(.rpeTableTitle)
    case .intensity: StudentStrings.localized(.progressIntensity)
    }
  }

  var icon: String {
    switch self {
    case .e1rm: "chart.line.uptrend.xyaxis"
    case .history: "clock"
    case .feedback: "bubble.left"
    case .bodyWeight: "scalemass"
    case .intensity: "chart.bar"
    case .rpeTable: "tablecells"
    case .conversion: "function"
    }
  }

  func value(from values: ProgressMenuValues?, bodyWeight: String? = nil) -> String? {
    switch self {
    case .e1rm: values?.e1rm
    case .history: values?.history
    case .feedback: values?.feedback
    case .bodyWeight: bodyWeight
    case .intensity: values?.intensity
    case .rpeTable, .conversion: nil
    }
  }
}

struct ProgressMenuContent: View {
  let values: ProgressMenuValues?
  var bodyWeightValue: String?
  var isUnbound = false
  var showsConversion = true
  var hasRecords: Bool?
  let isFailed: Bool
  let onOpen: (ProgressMenuDestination) -> Void
  let onRetry: () -> Void

  var body: some View {
    let destinations: [ProgressMenuDestination] =
      isUnbound
      ? [.bodyWeight, .rpeTable, .conversion, .e1rm, .history, .intensity]
      : ProgressMenuDestination.allCases.filter {
        $0 != .feedback && ($0 != .conversion || showsConversion)
      }
    VStack(spacing: MeetPRSpacing.point10) {
      ForEach(destinations, id: \.self) { destination in
        StudentMenuRow(
          icon: destination.icon, title: destination.title,
          value: destination.value(from: values, bodyWeight: bodyWeightValue),
          valueColor: destination == .feedback && values?.feedbackEmphasized == true
            ? .MeetPR.goldText : .MeetPR.textMuted,
          isLocked: isUnbound && hasRecords == false && destination.showsExample(hasRecords: false),
          action: { onOpen(destination) }
        )
        .disabled(isUnbound && hasRecords == nil && destination.showsExample(hasRecords: false))
      }
      if isFailed {
        ProgressRetryRow(onRetry: onRetry)
      }
    }
  }
}

struct ProgressRetryRow: View {
  let onRetry: () -> Void

  var body: some View {
    HStack(spacing: MeetPRSpacing.space2) {
      Text(StudentStrings.localized(.trainingHistoryView022))
      Text("·")
      Button(StudentStrings.localized(.trainingHistoryView023), action: onRetry)
        .foregroundStyle(Color.MeetPR.goldText)
        .frame(minHeight: MeetPRSpacing.minimumHitTarget)
    }
    .font(.MeetPR.body(size: MeetPRFontMetrics.size14))
    .foregroundStyle(Color.MeetPR.textSecondary)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}
