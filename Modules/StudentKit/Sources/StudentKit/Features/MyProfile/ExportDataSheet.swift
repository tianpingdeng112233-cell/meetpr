import CoreModels
import DesignSystem
import Observation
import RepositoryContracts
import SwiftUI

@available(iOS 17.0, macOS 14.0, *)
@Observable
@MainActor
public final class ExportDataViewModel {
  public enum State: Equatable {
    case idle
    case generating
    case ready(URL)
    case failed(String)
  }

  public private(set) var state: State = .idle

  private let logs: any StudentTrainingLogRepository
  private let plans: any StudentPlanRepository
  private let now: @Sendable () -> Date

  public init(
    logs: any StudentTrainingLogRepository,
    plans: any StudentPlanRepository,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.logs = logs
    self.plans = plans
    self.now = now
  }

  func export(studentID: UUID, selfTrain: SelfTrainStore?) async {
    do {
      let rows = try await selfTrain?.exportRows() ?? []
      await export(studentID: studentID, additionalRows: rows)
    } catch {
      state = .failed(StudentStrings.localized(.exportDataSheet001))
    }
  }

  public func export(studentID: UUID, additionalRows: [String] = []) async {
    guard state != .generating else { return }
    discardExport()
    state = .generating
    do {
      let start = Date(timeIntervalSince1970: 946_684_800)
      async let fetchedLogs = fetchAllLogs(studentID: studentID, range: start...now())
      async let cycleDays = try? plans.fetchCycleDays(studentID: studentID)
      let allLogs = try await fetchedLogs
      let days = await cycleDays ?? []
      let names = Self.exerciseNames(from: days)
      let catalog =
        try await (plans as? any ExerciseCatalogReading)?.fetchExerciseCatalog()
        ?? days.flatMap(\.exercises).map(\.exercise)
      let csv = TrainingLogCSVExporter.csv(
        logs: allLogs.planned, names: names, added: allLogs.added, catalog: catalog,
        exercises: days.flatMap(\.exercises))
      let stamp = TrainingLogCSVExporter.compactDayString(now(), calendar: .current)
      let url = FileManager.default.temporaryDirectory
        .appending(path: "meetpr-training-log-\(stamp).csv")
      let combined = ([csv] + additionalRows).joined(separator: "\n")
      try Data(combined.utf8).write(to: url, options: .atomic)
      state = .ready(url)
    } catch {
      state = .failed(StudentStrings.localized(.exportDataSheet001))
    }
  }

  private func fetchAllLogs(studentID: UUID, range: ClosedRange<Date>) async throws
    -> StudentWorkoutLogs
  {
    if let repository = logs as? any StudentAddedLogRepository {
      return try await repository.fetchAllLogs(studentID: studentID, in: range)
    }
    return StudentWorkoutLogs(
      planned: try await logs.fetchLogs(studentID: studentID, in: range), added: [])
  }

  public func discardExport() {
    guard case .ready(let url) = state else { return }
    try? FileManager.default.removeItem(at: url)
    state = .idle
  }

  private static func exerciseNames(
    from days: [StudentPlanDay]
  ) -> [UUID: (name: String, nameEn: String?)] {
    Dictionary(
      days.flatMap(\.exercises).map {
        ($0.id, (name: $0.exercise.name, nameEn: $0.exercise.nameEn))
      },
      uniquingKeysWith: { first, _ in first }
    )
  }
}

@available(iOS 17.0, macOS 14.0, *)
struct ExportDataSheet: View {
  @Environment(SelfTrainStore.self) private var selfTrain: SelfTrainStore?
  @Bindable var viewModel: ExportDataViewModel
  let studentID: UUID

  var body: some View {
    NavigationStack {
      VStack(spacing: MeetPRSpacing.lg) {
        switch viewModel.state {
        case .idle, .generating:
          ProgressView(StudentStrings.localized(.exportDataSheet002))
        case .failed(let message):
          Label(message, systemImage: "exclamationmark.triangle")
            .font(.MeetPR.body(size: MeetPRFontMetrics.size11, weight: .medium))
            .foregroundStyle(Color.MeetPR.dangerMuted)
          Button(StudentStrings.localized(.exportDataSheet003)) {
            Task {
              await viewModel.export(
                studentID: studentID, selfTrain: selfTrain)
            }
          }
          .font(.MeetPR.body(size: MeetPRFontMetrics.size14, weight: .semibold))
          .foregroundStyle(Color.MeetPR.goldText)
        case .ready(let url):
          Label(StudentStrings.localized(.exportDataSheet004), systemImage: "checkmark.circle.fill")
            .font(.MeetPR.body(size: MeetPRFontMetrics.size16, weight: .semibold))
            .foregroundStyle(Color.MeetPR.success)
          Text(StudentStrings.localized(.exportDataSheet005))
            .font(.MeetPR.body(size: MeetPRFontMetrics.size11, weight: .medium))
            .foregroundStyle(Color.MeetPR.textSecondary)
          ShareLink(item: url) {
            Label(StudentStrings.localized(.exportDataSheet006), systemImage: "square.and.arrow.up")
              .font(.MeetPR.display(size: MeetPRFontMetrics.size16))
              .foregroundStyle(Color.MeetPR.ctaText)
              .frame(maxWidth: .infinity)
              .frame(height: MeetPRSpacing.point52)
              .background(Color.MeetPR.ctaBackground)
              .clipShape(.capsule)
          }
          .buttonStyle(PressScaleButtonStyle())
          .accessibilityIdentifier("account.export.share")
        }
      }
      .padding(MeetPRSpacing.base)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color.MeetPR.bgBase)
      .navigationTitle(StudentStrings.localized(.exportDataSheet007))
      #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
      #endif
      .task {
        await viewModel.export(
          studentID: studentID, selfTrain: selfTrain)
      }
    }
  }
}
