import CoreModels
import Foundation
import Observation
import RepositoryContracts

/// Shares the existing history, growth and feedback repositories across the four destinations.
@Observable
@MainActor
final class ProgressDataModel {
  let history: TrainingHistoryViewModel
  let growth: GrowthCurveViewModel
  let feedback: FeedbackInboxViewModel
  let isUnbound: Bool
  private let plans: any StudentPlanRepository
  private let e1rm: any E1RMRepository
  private let studentID: UUID
  private let onboarding: (any OnboardingProfileReading)?
  private var profile: OnboardingProfile?
  private var allSnapshots: [GrowthCurveSnapshot] = []
  private var monthSnapshots: [GrowthCurveSnapshot] = []
  private var quarterSnapshots: [GrowthCurveSnapshot] = []
  private var isLoading = false

  init(
    studentID: UUID, plans: any StudentPlanRepository, logs: any StudentTrainingLogRepository,
    e1rm: any E1RMRepository, onboarding: (any OnboardingProfileReading)?,
    feedback: FeedbackInboxViewModel?, isUnbound: Bool = false
  ) {
    self.isUnbound = isUnbound
    self.plans = plans
    self.e1rm = e1rm
    self.studentID = studentID
    self.onboarding = onboarding
    history = TrainingHistoryViewModel(
      plans: plans, logs: logs, personalHistoryOnly: isUnbound, e1rm: e1rm)
    growth = GrowthCurveViewModel(
      plans: plans, e1rm: e1rm, onboarding: onboarding, logs: isUnbound ? nil : logs)
    self.feedback =
      feedback ?? FeedbackInboxViewModel(repository: InMemoryStudentFeedbackRepository())
  }

  var unit: UnitPreference { profile?.unitPreference ?? .kg }

  var hasRecords: Bool? {
    guard case .loaded = history.state else { return nil }
    return !logs.isEmpty || !history.addedLogs.isEmpty
  }

  var isLoaded: Bool {
    guard case .loaded = history.state, growth.state == .loaded else { return false }
    return allSnapshots.count == 3
  }

  var isFailed: Bool {
    if case .error = history.state { return true }
    if case .error = growth.state { return true }
    if case .error = feedback.state { return true }
    return false
  }

  var logs: [StudentSetLog] {
    guard case .loaded(_, let logs) = history.state else { return [] }
    return logs
  }

  var stats: GrowthHistoryStats {
    GrowthScreenPresentation.historyStats(logs: logs, added: history.addedLogs)
  }
  var buckets: [WeeklyProgressMetric] {
    GrowthScreenPresentation.chartBuckets(logs: logs, added: history.addedLogs)
  }
  var comparison: GrowthComparisonPresentation {
    GrowthComparisonPresentation.make(snapshots: allSnapshots, onboarding: profile)
  }

  var menuValues: ProgressMenuValues? {
    guard isLoaded, isUnbound || feedback.hasFinishedLoading, !isFailed else { return nil }
    return ProgressMenuValues.make(
      totalKg: comparison.estimatedTotalKg, stats: stats, feedbackCount: feedback.items.count,
      unreadCount: feedback.unreadCount, buckets: buckets)
  }

  func snapshot(family: LiftFamily, range: GrowthTimeRange) -> GrowthCurveSnapshot {
    let snapshots: [GrowthCurveSnapshot]
    switch range {
    case .all: snapshots = allSnapshots
    case .thirtyDays: snapshots = monthSnapshots
    case .ninetyDays: snapshots = quarterSnapshots
    }
    return snapshots.first { $0.family == family } ?? .empty(family: family)
  }

  func total(range: GrowthTimeRange) -> GrowthTotalPresentation {
    GrowthTotalPresentation.make(snapshots: allSnapshots, range: range)
  }

  func detail(pointID: UUID) -> GrowthE1RMDetail? {
    guard case .loaded(let weeks, let logs) = history.state else { return nil }
    return growth.detail(forPointID: pointID, logs: logs, days: weeks.flatMap(\.days))
  }

  func load() async {
    guard !isLoading else { return }
    isLoading = true
    defer { isLoading = false }
    do {
      profile = try await onboarding?.fetchProfile(studentId: studentID)
    } catch {
      if error.isTaskCancellation { return }
      profile = nil
    }
    await history.load(studentID: studentID)
    await growth.load(studentID: studentID, includeCurrentPlan: !isUnbound)
    allSnapshots = snapshots(range: .all)
    monthSnapshots = snapshots(range: .thirtyDays)
    quarterSnapshots = snapshots(range: .ninetyDays)
    if !isUnbound { await feedback.load(studentID: studentID) }
  }

  func rpeTableSnapshot() async throws -> RPETableSnapshot {
    let plan = isUnbound ? nil : try await plans.fetchCurrentPlan(studentID: studentID)
    let profile = try await onboarding?.fetchProfile(studentId: studentID)
    var values: [LiftFamily: Double] = [:]
    let ids = MainLiftExerciseFamilyResolver.exerciseIDsByFamily(in: plan, onboarding: profile)
    for family in CycleOutlook.families {
      let stored = try await e1rm.fetchHistory(studentId: studentID, family: family)
      values[family] = E1RMSeries.trustedSuggestionEligibleRaw(points: stored, family: family)
        .map(\.e1RMKg).max()
      for exerciseID in ids[family] ?? [] {
        let points = try await e1rm.fetchHistory(studentId: studentID, exerciseId: exerciseID)
        if let best = E1RMSeries.trustedSuggestionEligibleRaw(points: points, family: family).map(
          \.e1RMKg
        ).max() {
          values[family] = max(values[family] ?? 0, best)
        }
      }
    }
    return RPETableSnapshot(
      e1RM: values, unit: profile?.unitPreference ?? .kg,
      defaultFamily: RPETable.defaultFamily(plan: plan, profile: profile))
  }

  private func snapshots(range: GrowthTimeRange) -> [GrowthCurveSnapshot] {
    MainLiftExerciseFamilyResolver.dashboardFamilies.map {
      GrowthScreenPresentation.snapshot(from: growth, family: $0, range: range)
    }
  }
}
