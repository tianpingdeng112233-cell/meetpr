import CoreModels
import DesignSystem
import RepositoryContracts
import SwiftUI

/// A training-capable student session owns the foreground sync queue.
public struct StudentSetSyncHost<Content: View>: View {
  private let studentID: UUID
  private let plans: any StudentPlanRepository
  private let logs: any StudentTrainingLogRepository
  private let videos: VideoUploadManager?
  private let runtime: StudentSetSyncRuntime?
  private let onLogout: @MainActor () async -> Void
  private let content: (@escaping @MainActor () async -> Void) -> Content
  @State private var session: StudentSetSyncSession?
  @State private var loadError: String?

  public init(
    studentID: UUID, plans: any StudentPlanRepository,
    logs: any StudentTrainingLogRepository, videos: VideoUploadServices?,
    onLogout: @escaping @MainActor () async -> Void,
    @ViewBuilder content: @escaping (@escaping @MainActor () async -> Void) -> Content
  ) {
    self.studentID = studentID
    self.plans = plans
    self.logs = logs
    self.videos = videos?.manager
    self.runtime = videos?.completionRuntime
    self.onLogout = onLogout
    self.content = content
  }

  public var body: some View {
    Group {
      if let session {
        content { await session.requestLogout() }
          .environment(session)
          .allowsHitTesting(!session.showsLogout)
          .overlay {
            if session.showsLogout { SetSyncLogoutDialog(session: session) }
          }
      } else if let loadError {
        ContentUnavailableView(loadError, systemImage: "exclamationmark.triangle")
      } else {
        ProgressView()
          .launchBlocking()
      }
    }
    .task {
      do {
        if session == nil {
          if let runtime, let videos {
            session = try runtime.session(studentID: studentID, videos: videos, onLogout: onLogout)
          } else {
            session = try StudentSetSyncSession.live(
              studentID: studentID, plans: plans,
              logs: logs, videos: videos, onLogout: onLogout)
          }
        }
        runtime?.foregroundStarted(studentID: studentID)
        session?.start(network: UploadNetworkMonitor())
      } catch { loadError = error.localizedDescription }
    }
    .onDisappear {
      runtime?.foregroundEnded(studentID: studentID)
      session?.stop()
    }
  }
}

struct SetSyncLogoutDialog: View {
  let count: Int
  let isUnbinding: Bool
  let isUploading: Bool
  let upload: () -> Void
  let logout: () -> Void
  let cancel: () -> Void
  var deletingAccount = false

  var body: some View {
    ZStack {
      Color.MeetPR.modalShadow.ignoresSafeArea()
      VStack(spacing: 0) {
        VStack(spacing: MeetPRSpacing.space3) {
          Text(
            count == 1
              ? StudentStrings.localized(.setSyncLogoutOne)
              : StudentStrings.replacing(
                .setSyncLogoutMany, values: ["\(count)"])
          )
          .font(.headline).bold()
          Text(
            StudentStrings.localized(
              deletingAccount
                ? .accountSecuritySheets005 : isUnbinding ? .unbindSync : .setSyncLogoutBody)
          )
          .font(.subheadline)
          .foregroundStyle(Color.MeetPR.textSecondary)
        }
        .multilineTextAlignment(.center)
        .padding(MeetPRSpacing.space6)
        Divider()
        Button(action: upload) {
          HStack(spacing: MeetPRSpacing.space2) {
            if isUploading { ProgressView().tint(Color.MeetPR.goldCTA) }
            Text(
              StudentStrings.localized(
                isUploading
                  ? .setSyncUploading
                  : deletingAccount
                    ? .allDayUpload : (isUnbinding ? .unbindUpload : .setSyncLogoutUpload))
            ).bold()
          }
          .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.completionControlHeight)
        }
        .foregroundStyle(Color.MeetPR.goldCTA)
        .disabled(isUploading)
        Divider()
        if !isUnbinding {
          Button(
            StudentStrings.localized(
              deletingAccount ? .accountSecuritySheets012 : .setSyncLogoutNow),
            action: logout
          )
          .disabled(deletingAccount && isUploading)
          .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.completionControlHeight)
          Divider()
        }
        Button(StudentStrings.localized(.addedCancel), action: cancel)
          .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.completionControlHeight)
      }
      .foregroundStyle(Color.MeetPR.textPrimary)
      .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: MeetPRRadius.modal))
      .padding(.horizontal, MeetPRSpacing.point32)
      .accessibilityAddTraits(.isModal)
    }
    .accessibilityIdentifier("setSync.logout")
  }
}

extension SetSyncLogoutDialog {
  init(session: StudentSetSyncSession) {
    self.init(
      count: session.queue.pendingSetCount, isUnbinding: session.isUnbinding,
      isUploading: session.isUploadingForLogout, upload: session.uploadThenLogout,
      logout: session.logOutNow, cancel: session.cancelLogout)
  }
}
