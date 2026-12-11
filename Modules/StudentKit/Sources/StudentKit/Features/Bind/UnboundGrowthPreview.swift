import CoreModels
import DesignSystem
import SwiftUI

struct UnboundGrowthPreview: View {
  let destination: ProgressMenuDestination
  let invitation: StudentBindingInvitation
  @State private var logs = StudentDemoSeed.makeHistoricalLogs()
  private var prompt: StudentStrings.Key {
    switch destination {
    case .history: .shellHistoryInvite
    case .intensity: .shellIntensityInvite
    default: .shellCurveInvite
    }
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: MeetPRSpacing.space3) {
        switch destination {
        case .history:
          PersonalHistoryRows(
            logs: logs, added: [],
            catalog: [], previewExercises: StudentDemoSeed.previewPlan().days.flatMap(\.exercises)
          )
          .environment(nil as CompletedVideoReplayModel?)
        case .intensity:
          VolumeIntensityChart(buckets: GrowthScreenPresentation.chartBuckets(logs: logs))
        default:
          GrowthE1RMCard(
            snapshot: snapshot, range: .all, isGlobalTrainingEmpty: false, onOpenTraining: {},
            onCycleRange: nil, onSelectPoint: nil)
        }
      }
      .disabled(true).allowsHitTesting(false).opacity(0.5)
      .padding(MeetPRSpacing.pageHorizontal)
    }
    .safeAreaInset(edge: .bottom) { BindingInvitationCard(invitation: invitation, prompt: prompt) }
    .background(Color.MeetPR.bgBase)
    .navigationTitle(destination.title)
    .toolbar { ToolbarItem(placement: .primaryAction) { ExampleBadge() } }
    #if os(iOS)
      .toolbar(.visible, for: .navigationBar).navigationBarTitleDisplayMode(.inline)
    #endif
  }

  private var snapshot: GrowthCurveSnapshot {
    let points = StudentDemoSeed.makeE1RMHistory(studentID: StudentDemoSeed.studentID).filter {
      $0.family == .squat
    }
    let series = E1RMSeries.build(points: points, family: .squat)
    return GrowthCurveSnapshot(
      family: .squat, samples: series.dailyBestEligible, rawEligiblePoints: points,
      windowDataPointCount: points.count, eligibleDataPointCount: points.count,
      currentKg: series.currentKg, deltaKg: nil, latestRecordDate: series.last?.date,
      chartCurrentPoint: points.last)
  }
}
