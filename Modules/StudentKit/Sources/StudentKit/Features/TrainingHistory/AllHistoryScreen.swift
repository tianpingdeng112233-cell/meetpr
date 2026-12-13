import DesignSystem
import SwiftUI

/// Shared destination for Growth and Training. Navigation does not recreate or
/// mutate the active workout, its draft, or its rest timer.
@available(iOS 17.0, macOS 14.0, *)
struct AllHistoryScreen: View {
  let viewModel: TrainingHistoryViewModel
  let studentID: UUID
  @Environment(CompletedVideoReplayModel.self) private var replay: CompletedVideoReplayModel?

  var body: some View {
    Group {
      switch viewModel.state {
      case .loaded:
        if let data = viewModel.calendarData {
          StudentCalendarScreen(data: data, viewModel: viewModel, studentID: studentID)
        } else {
          ProgressView()
        }
      case .error(let message):
        VStack(spacing: MeetPRSpacing.space3) {
          ContentUnavailableView(
            StudentStrings.localized(.trainingHistoryView022),
            systemImage: "exclamationmark.triangle", description: Text(message)
          )
          Button(StudentStrings.localized(.trainingHistoryView023)) {
            Task { await viewModel.load(studentID: studentID, includeCalendar: true) }
          }
          .foregroundStyle(Color.MeetPR.goldText)
          .frame(minHeight: MeetPRSpacing.minimumHitTarget)
        }
      case .idle, .loading:
        ProgressView()
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color.MeetPR.bgBase)
    .navigationTitle(StudentStrings.localized(.trainingHistoryView024))
    #if os(iOS)
      .toolbar(viewModel.calendarData == nil ? .visible : .hidden, for: .navigationBar)
      .toolbar(.hidden, for: .tabBar)
      .navigationBarTitleDisplayMode(.inline)
    #endif
    .task {
      await viewModel.load(studentID: studentID, includeCalendar: true)
      await replay?.load(studentID: studentID)
    }
    .refreshable {
      await viewModel.load(studentID: studentID, includeCalendar: true)
      await replay?.load(studentID: studentID)
    }
  }
}
