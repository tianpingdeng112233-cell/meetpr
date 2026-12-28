import CoreModels
import DesignSystem
import SwiftUI

extension MeetEvent {
  var shortName: String? {
    switch self {
    case .threeLift: nil
    case .bench: meetText(.bench)
    case .deadlift: meetText(.deadlift)
    }
  }

  var resultTitle: String { shortName ?? meetText(.total) }
  var attemptsTitle: String { meetText(self == .threeLift ? .attempts : .threeAttempts) }

  var bestTitle: String {
    switch self {
    case .threeLift: meetText(.bestTotal)
    case .bench: meetText(.bestBench)
    case .deadlift: meetText(.bestDeadlift)
    }
  }

  var newRecordTitle: String {
    switch self {
    case .threeLift: meetText(.newTotal)
    case .bench: meetText(.newBench)
    case .deadlift: meetText(.newDeadlift)
    }
  }
}

struct MeetEventBadge: View {
  let event: MeetEvent

  var body: some View {
    if let name = event.shortName {
      Text(name).font(.caption.bold())
        .foregroundStyle(Color.MeetPR.textPrimary)
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(Color.MeetPR.borderSubtle, in: .rect(cornerRadius: 6))
        .fixedSize()
    }
  }
}
