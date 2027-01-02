import Analytics
import CoreModels
import DesignSystem
import Foundation
import RepositoryContracts
import SwiftUI

/// Progress is a menu; each destination owns its charts or statistics.
@available(iOS 17.0, macOS 14.0, *)
public struct TrainingHistoryView: View {
  @Environment(MeetResultStore.self) private var meets: MeetResultStore?
  private let showsConversion: Bool
  private let invitation: StudentBindingInvitation?
  private let studentID: UUID
  private let onboarding: (any OnboardingRepository)?
  private let importedHistoryRefreshToken: Int
  private let onImportedHistoryRefresh: (@MainActor () async -> Void)?
  private let notifications: StudentNotificationsCoordinator?
  private let onOpenPlanNotification: () -> Void
  private let onOpenTraining: () -> Void
  @State private var replay: CompletedVideoReplayModel
  @State private var uploads: VideoAttachmentViewModel
  @State private var model: ProgressDataModel
  @State private var weights: BodyWeightViewModel
  @State private var path: [ProgressMenuDestination] = []
  @State private var showsNotifications = false
  @State private var conversationID: UUID?

  public init(
    invitation: StudentBindingInvitation? = nil, showsConversion: Bool = true,
    studentID: UUID,
    plans: any StudentPlanRepository,
    logs: any StudentTrainingLogRepository,
    e1rm: any E1RMRepository,
    onboarding: (any OnboardingProfileReading)? = nil,
    feedbackViewModel: FeedbackInboxViewModel? = nil,
    videoUploads: VideoUploadServices? = nil,
    importedHistoryRefreshToken: Int = 0,
    onImportedHistoryRefresh: (@MainActor () async -> Void)? = nil,
    notifications: StudentNotificationsCoordinator? = nil,
    onOpenPlanNotification: @escaping () -> Void = {},
    onOpenTraining: @escaping () -> Void = {}
  ) {
    self.invitation = invitation
    self.showsConversion = showsConversion
    self.studentID = studentID
    self.onboarding = onboarding as? any OnboardingRepository
    self._weights = State(
      initialValue: BodyWeightViewModel(
        studentID: studentID, repository: onboarding as? any BodyWeightRepository))
    self.importedHistoryRefreshToken = importedHistoryRefreshToken
    self.onImportedHistoryRefresh = onImportedHistoryRefresh
    self.notifications = notifications
    self.onOpenPlanNotification = onOpenPlanNotification
    self.onOpenTraining = onOpenTraining
    let services = videoUploads ?? .demo()
    self._uploads = State(initialValue: VideoAttachmentViewModel(manager: services.manager))
    self._replay = State(
      initialValue: CompletedVideoReplayModel(
        services: services, feedback: invitation == nil ? feedbackViewModel : nil,
        allowsRetry: invitation == nil))
    self._model = State(
      initialValue: ProgressDataModel(
        studentID: studentID, plans: plans, logs: logs, e1rm: e1rm,
        onboarding: onboarding, feedback: feedbackViewModel, isUnbound: invitation != nil))
  }

  public var body: some View {
    NavigationStack(path: $path) {
      ScrollView {
        VStack(alignment: .leading, spacing: MeetPRSpacing.point14) {
          GrowthScreenHeader(
            showsChat: notifications != nil,
            unreadCount: notifications?.totalUnreadCount ?? 0,
            onOpenChat: { showsNotifications = true })
          MeetEntryCard()
          ProgressMenuContent(
            values: model.menuValues, bodyWeightValue: weights.menuValue,
            isUnbound: invitation != nil, showsConversion: showsConversion,
            hasRecords: model.hasRecords, isFailed: model.isFailed,
            onOpen: { path.append($0) }, onRetry: { Task { await reload() } })
        }
        .padding(.horizontal, MeetPRSpacing.pageHorizontal)
        .padding(.top, MeetPRSpacing.point6)
        .padding(.bottom, MeetPRSpacing.point28)
      }
      .scrollIndicators(.hidden)
      .background(Color.MeetPR.bgBase)
      .hideNavigationBar()
      .navigationDestination(for: ProgressMenuDestination.self) { destination in
        if let invitation, model.hasRecords == false, destination.showsExample(hasRecords: false) {
          UnboundGrowthPreview(destination: destination, invitation: invitation)
        } else {
          switch destination {
          case .e1rm:
            ProgressE1RMPage(model: model, onOpenTraining: onOpenTraining)
              .onChange(of: model.isLoaded, initial: true) { _, loaded in
                if loaded { Analytics.shared.progressViewed(.e1rm) }
              }
          case .history:
            AllHistoryScreen(viewModel: model.history, studentID: studentID)
              .onChange(of: model.hasRecords != nil, initial: true) { _, loaded in
                if loaded { Analytics.shared.progressViewed(.history) }
              }
          case .feedback:
            FeedbackInboxView(studentID: studentID, viewModel: model.feedback)
          case .bodyWeight:
            BodyWeightPage(model: weights, studentID: studentID, onboarding: onboarding)
          case .rpeTable:
            RPETablePage(model: model, hidesEmptyPicker: invitation != nil)
          case .conversion:
            E1RMConversionPage(unit: model.unit)
          case .intensity:
            ProgressIntensityPage(model: model)
              .onChange(of: model.isLoaded, initial: true) { _, loaded in
                if loaded { Analytics.shared.progressViewed(.intensity) }
              }
          }
        }
      }

      .refreshable { await reload() }
    }
    .preference(key: CalendarTabBarHiddenKey.self, value: path.contains(.history) ? [.growth] : [])
    .onChange(of: meets?.returnToGrowthHome, initial: true) { _, requested in
      if requested == true {
        path = []
        meets?.returnToGrowthHome = false
      }
    }
    .task { await weights.load() }
    .onReceive(BodyWeightChanges.publisher) { notification in
      if notification.object as? UUID == studentID, weights.deletingDate == nil {
        Task { await weights.load() }
      }
    }
    .environment(replay)
    .environment(uploads)
    .modifier(
      VideoMissingFileHost(
        model: uploads,
        speedContext: replacementSpeed, context: missingVideoContext)
    )
    .task { if invitation == nil { await uploads.start(studentID: studentID) } }
    .modifier(CompletedVideoReplayHost(model: replay))
    .background(Color.MeetPR.bgBase)
    .task {
      await model.load()
    }
    .task(id: importedHistoryRefreshToken) {
      guard importedHistoryRefreshToken > 0 else { return }
      await model.load()
    }
  }

  private func replacementSpeed(_ video: VideoAttachment) -> BarSpeedReplacement? {
    #if MEETPR_VBT
      guard case .loaded(let weeks, let logs) = model.history.state,
        let log = logs.first(where: { $0.id == video.setLogID && $0.studentID == studentID }),
        !log.isWarmup,
        let day = weeks.flatMap(\.days).first(where: { day in
          day.exercises.contains { $0.id == log.planExerciseID }
        }),
        let index = day.exercises.firstIndex(where: { $0.id == log.planExerciseID })
      else { return nil }
      let type = day.exercises[index].setType(at: log.setIndex)
      let exercise = day.exercises[index].exercise
      guard let family = exercise.mainLiftFamily, !exercise.isAccessory,
        exercise.equipment.isEmpty || exercise.equipment.contains(.barbell)
          || exercise.equipment.contains(.specialtyBar)
      else { return nil }
      let set = BarSpeedSet(
        studentID: studentID, setID: log.id, exerciseID: exercise.id, family: family,
        weight: log.weightKg, reps: type.enteredReps(log.reps), order: index + 1)
      return BarSpeedReplacement(
        video: video, set: set,
        badge: .init(
          exerciseName: StudentExerciseName.display(exercise),
          weightKg: log.weightKg.map { NSDecimalNumber(decimal: $0).doubleValue },
          reps: log.reps, setType: type,
          rpe: log.rpe.map { NSDecimalNumber(decimal: $0).doubleValue },
          setOrdinal: log.setIndex + 1))
    #else
      return nil
    #endif
  }

  private func missingVideoContext(_ attachment: VideoAttachment) -> String {
    guard case .loaded(let weeks, let logs) = model.history.state,
      let log = logs.first(where: { $0.id == attachment.setLogID }),
      let exercise = weeks.flatMap(\.days).flatMap(\.exercises).first(where: {
        $0.id == log.planExerciseID
      })
    else { return attachment.trainingDate.formatted(date: .abbreviated, time: .omitted) }
    return [
      StudentExerciseName.display(exercise.exercise),
      HistoryEntriesView.setLabel(forZeroBasedIndex: log.setIndex),
      StudentFormatting.result(
        weightKg: log.weightKg, reps: log.reps, rpe: log.rpe, actualRIR: log.actualRIR,
        setType: log.setType(in: exercise)),
    ].joined(separator: " · ")
  }

  private func reload() async {
    async let weightLoad: Void = weights.load()
    if invitation == nil { await onImportedHistoryRefresh?() }
    await model.load()
    await weightLoad
  }

  static func completedSessionCount(logs: [StudentSetLog], calendar: Calendar) -> Int {
    GrowthScreenPresentation.historyStats(logs: logs, calendar: calendar).trainingSessionCount
  }
}
