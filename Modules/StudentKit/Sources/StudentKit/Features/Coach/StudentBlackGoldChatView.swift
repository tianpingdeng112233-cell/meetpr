import ChatUI
import CoreModels
import DesignSystem
import Foundation
import RepositoryContracts
import SwiftUI

#if os(iOS)
  import AVFoundation
  import UIKit
#endif

// The four row implementations stay beside their student-only host so their
// mockup-line contracts cannot drift independently.
// swiftlint:disable file_length type_body_length

/// Student-only chat presentation. The coach continues to use ChatUI's
/// `ConversationView` unchanged.
///
/// Visual source of truth:
/// `docs/design/handoff-v3/MeetPR 学员端.dc.html`
/// helmet tokens at lines 10-44 and `showChat` at lines 630-650.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
struct StudentBlackGoldChatView: View {
  nonisolated private static let viewportCoordinateSpace =
    "student-black-gold-chat-viewport"

  nonisolated private static let contentCoordinateSpace = "student-chat-content"

  let isVisible: Bool
  let noticesReady: Bool
  let coachName: String
  let coordinator: StudentNotificationsCoordinator
  let onOpenTraining: @MainActor () -> Void
  let dismiss: @MainActor () -> Void
  private let setRefSharing: SetRefSharingContext?
  private let sendCoordinator: ChatSendCoordinator

  @State private var viewModel: ConversationViewModel
  @State private var drafts = ChatComposerDrafts()
  @State private var showsReportMenu = false
  @State private var notice: String?
  @State private var showsVideoPicker = false
  @State private var videoPlaybackUnavailable = false
  @State private var showsCamera = false
  @State private var retakesPhoto = false
  @State private var photoData: Data?
  @State private var showsPhotoPreview = false
  @State private var cameraPermissionDenied = false
  @State private var photoUnavailable = false
  @State private var feedbackPlayback: FeedbackVideoPlaybackModel
  @State private var selectedImage: StudentChatImageSelection?
  @State private var showsSetRefPicker = false
  @State private var selectedVideo: StudentSelectedChatVideo?
  @State private var reportReturnPosition: String?
  @State private var isOnScreen = false
  @State private var scrollPosition: String?
  // Mockup 865 positions the target card's bottom near the viewport bottom;
  // history restoration (B4) needs a top anchor instead, so the anchor is
  // state that each assignment sets to match its own semantics.
  @State private var scrollAnchor: UnitPoint = .bottom
  @State private var entryAnchor: String?
  @State private var entryIsPositioned = false
  @State private var viewportHeight: CGFloat = 0
  @State private var feedbackBeingMarkedRead: Set<UUID> = []
  @State private var didChooseInitialScrollPosition = false
  @Environment(\.openURL) private var openURL
  @Environment(\.locale) private var locale
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  init(
    conversationID: UUID,
    coachName: String,
    coordinator: StudentNotificationsCoordinator,
    currentUserID: UUID,
    repository: any ChatRepository,
    inbox: ChatInboxViewModel,
    sendCoordinator: ChatSendCoordinator,
    setRefSharing: SetRefSharingContext? = nil,
    isVisible: Bool = true,
    noticesReady: Bool,
    onOpenTraining: @escaping @MainActor () -> Void,
    dismiss: @escaping @MainActor () -> Void
  ) {
    self.isVisible = isVisible
    self.noticesReady = noticesReady
    self.coachName = coachName
    self.coordinator = coordinator
    self.onOpenTraining = onOpenTraining
    self.dismiss = dismiss
    self.setRefSharing = setRefSharing
    self.sendCoordinator = sendCoordinator
    _feedbackPlayback = State(
      initialValue: FeedbackVideoPlaybackModel(feedback: coordinator.feedbackViewModel))
    let model = ConversationViewModel(
      conversationID: conversationID,
      currentUserID: currentUserID,
      repository: repository,
      sendCoordinator: sendCoordinator,
      inbox: inbox)
    model.isReadingActive = false
    _viewModel = State(initialValue: model)
  }

  var body: some View {
    VStack(spacing: 0) {
      if viewModel.reportStep != nil {
        StudentReportHeader(model: viewModel)
      } else {
        chatHeader
      }
      // One timeline view across report steps: rebuilding it lost the scroll position.
      ZStack {
        if didChooseInitialScrollPosition {
          ScrollViewReader { reader in
            timeline(reader)
              .opacity(isPositioningEntry || viewModel.reportStep == .reason ? 0 : 1)
              .accessibilityHidden(isPositioningEntry || viewModel.reportStep == .reason)
              .allowsHitTesting(!isPositioningEntry && viewModel.reportStep != .reason)
              .overlay { if isPositioningEntry { ProgressView() } }
              .task(id: entryAnchor) {
                guard let entryAnchor, !entryIsPositioned else { return }
                reader.scrollTo(entryAnchor, anchor: .bottom)
                // A removed target or a missing geometry callback must not block the conversation.
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled && !entryIsPositioned {
                  self.entryAnchor = nil
                }
              }
          }
        } else {
          ProgressView()
            .tint(Color.MeetPR.gold500)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: initialEntry, initial: true) { _, entry in
              guard case .position(let target) = entry else { return }
              entryAnchor = target
              scrollPosition = target
              didChooseInitialScrollPosition = true
            }
        }
        if viewModel.reportStep == .reason { StudentReportReasons(model: viewModel) }
      }
      if viewModel.reportStep != nil {
        StudentReportFooter(model: viewModel) { notice = StudentStrings.localized(.reportSuccess) }
      } else {
        composer
      }
    }
    .overlayPreferenceValue(ReportMenuAnchor.self) { anchor in
      if showsReportMenu, let anchor {
        GeometryReader { proxy in
          Color.clear.contentShape(Rectangle()).onTapGesture { showsReportMenu = false }
          StudentReportMenu {
            showsReportMenu = false
            reportReturnPosition = scrollPosition ?? timelineItems.last?.id
            let inbox = coordinator.feedbackViewModel
            let studentID = viewModel.currentUserID
            viewModel.beginReport {
              await inbox.refresh(studentID: studentID, allowingCache: false)
            }
          }
          .position(x: proxy[anchor].maxX - 84, y: proxy[anchor].maxY + 36)
        }
      }
    }
    .preference(key: ReportTabBarHiddenKey.self, value: isVisible && viewModel.reportStep != nil)
    .overlay(alignment: .top) {
      if let notice {
        Text(notice).font(.subheadline.bold())
          .padding().foregroundStyle(Color.MeetPR.bgBase)
          .background(Color.MeetPR.textPrimary, in: .capsule)
          .padding(.top, MeetPRSpacing.point64)
          .allowsHitTesting(false)
          .task(id: notice) {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self.notice = nil
          }
      }
    }
    .modifier(
      StudentChatVideoPicker(
        isPresented: $showsVideoPicker, coachName: coachName,
        send: { viewModel.sendVideo($0) != nil })
    )
    .alert(ChatVideoStrings.unavailable, isPresented: $videoPlaybackUnavailable) {
      Button(StudentStrings.acknowledge) {}
    }
    .foregroundStyle(Color.MeetPR.textPrimary)
    .background(Color.MeetPR.bgBase)
    .transaction { transaction in
      if reduceMotion {
        transaction.animation = nil
      }
    }
    .task(id: isVisible && scenePhase == .active) {
      guard isVisible && scenePhase == .active else { return }
      await viewModel.load()
      await viewModel.refreshVideosIfNeeded()
      await viewModel.refreshImagesIfNeeded()
      await viewModel.pollUntilCancelled()
    }
    .task(id: isReadingTimeline) {
      viewModel.isReadingActive = isReadingTimeline
      if isReadingTimeline { await viewModel.markLoadedMessagesRead() }
    }
    .onChange(
      of: isReadingTimeline ? coordinator.planNotice?.signature : nil,
      initial: true
    ) { _, signature in
      if signature != nil { coordinator.markCurrentPlanSeen() }
    }
    .onChange(of: isVisible) { _, visible in
      if !visible {
        if isPositioningEntry {
          didChooseInitialScrollPosition = false
          scrollPosition = nil
        }
        entryAnchor = nil
        showsReportMenu = false
        viewModel.isReadingActive = false
        feedbackPlayback.cancel()
      }
    }
    .onChange(of: scenePhase) { _, phase in
      if phase != .active { viewModel.isReadingActive = false }
    }
    .onChange(of: coordinator.feedbackItems, initial: true) { _, feedback in
      viewModel.updateReportedFeedback(feedback)
    }
    .onAppear { isOnScreen = true }
    .onDisappear {
      isOnScreen = false
      viewModel.isReadingActive = false
    }
    .task(id: viewModel.reportStep == nil) {
      guard viewModel.reportStep == nil, let position = reportReturnPosition else { return }
      reportReturnPosition = nil
      scrollPosition = nil
      await Task.yield()
      guard !Task.isCancelled else { return }
      scrollPosition = position
    }
    .sheet(isPresented: $showsSetRefPicker) {
      if let setRefSharing {
        SetRefSharePicker(
          context: setRefSharing,
          conversationID: viewModel.conversationID,
          coordinator: sendCoordinator,
          onBlocked: { restoreBlockedDraft($0) },
          onStaged: { showsSetRefPicker = false }
        )
      }
    }
    .sheet(
      isPresented: $showsPhotoPreview,
      onDismiss: {
        if retakesPhoto {
          retakesPhoto = false
          Task { await openCamera() }
        }
      },
      content: {
        if let photoData {
          StudentChatPhotoPreview(
            data: photoData,
            onRetake: {
              showsPhotoPreview = false
              self.photoData = nil
              retakesPhoto = true
            },
            onSend: {
              if viewModel.sendImage(photoData) != nil {
                showsPhotoPreview = false
                self.photoData = nil
              }
            },
            onCancel: {
              showsPhotoPreview = false
              self.photoData = nil
            })
        }
      }
    )
    .alert(StudentStrings.localized(.coachPhotoTake), isPresented: $cameraPermissionDenied) {
      #if os(iOS)
        Button(StudentStrings.localized(.coachPhotoSettings)) {
          if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
      #endif
      Button(StudentStrings.localized(.weightDismiss), role: .cancel) {}
    } message: {
      Text(StudentStrings.localized(.coachPhotoPermission))
    }
    .alert(StudentStrings.localized(.coachPhotoUnavailable), isPresented: $photoUnavailable) {
      Button(StudentStrings.acknowledge, role: .cancel) {}
    }
    #if os(iOS)
      .fullScreenCover(
        isPresented: $showsCamera,
        onDismiss: {
          if photoData != nil { showsPhotoPreview = true }
        },
        content: {
          StudentChatCamera(
            onPhoto: { data in
              do {
                photoData = try ChatImageDownsampler().downsampleJPEG(data)
              } catch { photoUnavailable = true }
              showsCamera = false
            }, onCancel: { showsCamera = false }
          )
          .ignoresSafeArea()
        }
      )
      .fullScreenCover(item: $selectedImage) { selection in
        StudentChatFullScreenImage(messageID: selection.id, model: viewModel)
      }
    #else
      .sheet(item: $selectedImage) { selection in
        StudentChatFullScreenImage(messageID: selection.id, model: viewModel)
      }
    #endif
    #if os(iOS)
      .fullScreenCover(item: $selectedVideo, content: videoContent)
      .fullScreenCover(item: $feedbackPlayback.selection, content: feedbackVideoContent)
    #else
      .sheet(item: $selectedVideo, content: videoContent)
      .sheet(item: $feedbackPlayback.selection, content: feedbackVideoContent)
    #endif
  }

  /// Mockup lines 633-636: 40pt circular back control, coach name, success
  /// presence text, and a hairline divider.
  private var chatHeader: some View {
    HStack(spacing: MeetPRSpacing.space3) {
      Text(String(coachName.prefix(1)))
        .font(.title3.bold())
        .frame(width: 40, height: 40)
        .background(
          LinearGradient(
            colors: [Color.MeetPR.goldGradientStart, Color.MeetPR.gold400],
            startPoint: .topLeading, endPoint: .bottomTrailing), in: .circle)
      VStack(alignment: .leading, spacing: MeetPRSpacing.point2) {
        Text(coachName)
          .font(.MeetPR.body(size: MeetPRFontMetrics.size22, weight: .bold))
        Text(StudentStrings.localized(.coachTabSubtitle))
          .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
          .foregroundStyle(Color.MeetPR.textSecondary)
      }

      Spacer()
      Button {
        showsReportMenu.toggle()
      } label: {
        // Plain nav-bar glyph (David 2026-12-01): no fill, no inverted open state.
        Image(systemName: "ellipsis")
          .font(.system(size: MeetPRFontMetrics.size20, weight: .semibold))
          .foregroundStyle(Color.MeetPR.textPrimary)
          .frame(width: 44, height: 44)
          .contentShape(Rectangle())
      }
      .accessibilityLabel(StudentStrings.localized(.more))
      .anchorPreference(key: ReportMenuAnchor.self, value: .bounds) { $0 }
    }
    .padding(.horizontal, MeetPRSpacing.point18)
    .padding(.top, MeetPRSpacing.space1)
    .padding(.bottom, MeetPRSpacing.point14)
    .overlay(alignment: .bottom) {
      Rectangle()
        .fill(Color.MeetPR.borderHairline)
        .frame(height: 1)
    }
  }

  /// Mockup lines 637-645: one chronological scroll merging chat, plan, and
  /// feedback items with 18pt insets and a 10pt row gap.
  private func timeline(_ reader: ScrollViewProxy) -> some View {
    let items = timelineItems
    let separators = ChatRelativeTime.separators(
      timestamps: items.map(\.occurredAt), locale: locale)
    let rowSeparators = Dictionary(
      uniqueKeysWithValues: items.enumerated().compactMap { index, item in
        separators[index].map { _ in
          (item.id, ChatRelativeTime.separatorText(item.timestamp, locale: locale))
        }
      })
    return ScrollView {
      LazyVStack(spacing: MeetPRSpacing.point10) {
        timelineStatus

        ForEach(items) { item in
          positionedRow(item, separator: rowSeparators[item.id], reader: reader)
        }

      }
      .scrollTargetLayout()
      .padding(.vertical, MeetPRSpacing.point18)
      .coordinateSpace(name: Self.contentCoordinateSpace)
    }
    .padding(.horizontal, MeetPRSpacing.point18)
    .coordinateSpace(name: Self.viewportCoordinateSpace)
    .onGeometryChange(for: CGFloat.self) {
      $0.size.height
    } action: { height in
      viewportHeight = height
    }
    .scrollIndicators(.hidden)
    .scrollPosition(id: $scrollPosition, anchor: scrollAnchor)
    .defaultScrollAnchor(.bottom)
    .simultaneousGesture(DragGesture().onChanged { _ in entryAnchor = nil })
    .onChange(of: viewModel.timelineItems.last?.id) { _, itemID in
      guard let itemID else { return }
      entryAnchor = nil
      scrollAnchor = .bottom
      scrollPosition = itemID
    }
    .onChange(of: viewModel.pending.count) { _, _ in
      guard let clientID = viewModel.pending.last?.clientID else { return }
      scrollAnchor = .bottom
      entryAnchor = nil
      scrollPosition = "pending-\(clientID)"
    }
  }

  private func positionedRow(
    _ item: StudentChatTimelineItem, separator: String?, reader: ScrollViewProxy
  ) -> some View {
    VStack(spacing: MeetPRSpacing.point10) {
      if let separator { ChatTimestampSeparator(separator) }
      if viewModel.reportStep == .selection {
        StudentReportRow(model: viewModel, item: reportItem(item)) { timelineRow(item) }
      } else {
        timelineRow(item)
      }
    }
    .id(item.id)
    .background {
      if entryAnchor == item.id {
        GeometryReader { geometry in
          let sample = StudentChatTimeline.EntryGeometry(
            row: geometry.frame(in: .named(Self.viewportCoordinateSpace)),
            viewportHeight: viewportHeight,
            bottomInContent: geometry.frame(in: .named(Self.contentCoordinateSpace)).maxY)
          Color.clear.onChange(of: sample, initial: true) { previous, current in
            switch current.action(after: previous, presented: entryIsPositioned) {
            case .reveal: entryIsPositioned = true
            case .align: reader.scrollTo(item.id, anchor: .bottom)
            case .release: entryAnchor = nil
            case .none: break
            }
          }
          .onDisappear {
            if entryIsPositioned && entryAnchor == item.id { entryAnchor = nil }
          }
        }
      }
    }
  }

  @ViewBuilder
  private var timelineStatus: some View {
    if isInitialLoadFailed {
      StudentConversationLoadErrorState {
        Task { await viewModel.load() }
      }
      .frame(maxWidth: .infinity)
      .containerRelativeFrame(.vertical)
    } else if isConversationEmpty {
      StudentEmptyConversationState(coachName: coachName)
        .frame(maxWidth: .infinity)
        .containerRelativeFrame(.vertical)
    } else if viewModel.hasMoreHistory {
      StudentChatHistoryLoadingSentinel(load: loadOlderPreservingPosition)
    }
  }

  private func reportItem(_ item: StudentChatTimelineItem) -> ReportItem? {
    switch item {
    case .chat(.message(let message, _)): viewModel.reportItem(for: message)
    case .feedback(let feedback):
      viewModel.reportItem(for: feedback, coachID: coordinator.activeCoach?.coachID)
    case .chat(.pending), .plan: nil
    }
  }

  @ViewBuilder
  private func timelineRow(_ item: StudentChatTimelineItem) -> some View {
    switch item {
    case .chat(.pending(let pending)):
      StudentPendingMessageRow(item: pending) {
        Task {
          sendCoordinator.retry(in: pending.conversationID, clientID: pending.clientID)
          guard
            let rejected = await sendCoordinator.takeBlockedDraft(
              in: pending.conversationID, clientID: pending.clientID)
          else { return }
          restoreBlockedDraft(rejected)
        }
      }
    case .chat(.message(let message, _)):
      chatMessageRow(message)
    case .plan(let notice):
      StudentPlanChatCard(notice: notice, action: openTraining)
    case .feedback(let feedback):
      StudentFeedbackChatCard(
        feedback: feedback, model: coordinator.feedbackViewModel, isVisible: isReadingTimeline,
        playback: feedbackPlayback
      )
      .background {
        GeometryReader { proxy in
          let frame = proxy.frame(in: .named(Self.viewportCoordinateSpace))
          let viewport = CGRect(x: 0, y: 0, width: frame.width, height: viewportHeight)
          let canRead =
            isReadingTimeline && feedback.readAt == nil
            && StudentChatTimeline.visibleFraction(card: frame, viewport: viewport)
              >= StudentChatTimeline.feedbackReadVisibilityThreshold
          Color.clear.onChange(of: canRead, initial: true) { _, visible in
            if visible { markFeedbackRead(feedback) }
          }
        }
      }
    }
  }

  @ViewBuilder
  private func chatMessageRow(_ message: ChatMessage) -> some View {
    if message.isRemoved {
      Text(StudentStrings.localized(.contentRemoved))
        .foregroundStyle(Color.MeetPR.textMuted)
        .padding(MeetPRSpacing.space3)
        .background(Color.MeetPR.surfaceElevated, in: .rect(cornerRadius: MeetPRRadius.card))
        .frame(
          maxWidth: .infinity,
          alignment: message.senderID == viewModel.currentUserID ? .trailing : .leading)
    } else if message.exerciseRef?.version == 1 {
      ExerciseNoteCard(message: message)
        .padding(
          message.senderID == viewModel.currentUserID ? .leading : .trailing,
          MeetPRSpacing.xl)
    } else if let presentation = ChatSetCardPresentation(message: message) {
      ChatSetCardView(
        presentation: presentation,
        isCurrentUser: message.senderID == viewModel.currentUserID,
        deliveryStatus: viewModel.deliveryStatus(for: message),
        outgoingBubbleColor: Color.MeetPR.textPrimary,
        incomingBubbleColor: Color.MeetPR.surfaceElevated,
        outgoingTextColor: Color.MeetPR.bgBase,
        openVideo: { openVideo(for: message) }
      )
      .frame(
        maxWidth: .infinity,
        alignment: message.senderID == viewModel.currentUserID ? .trailing : .leading
      )
    } else if message.isStandaloneVideo {
      standaloneVideoRow(message)
    } else if message.kind == .image {
      StudentChatImage(message: message, model: viewModel, fullScreen: false) {
        selectedImage = StudentChatImageSelection(id: message.id)
      }
      .frame(
        maxWidth: .infinity,
        alignment: message.senderID == viewModel.currentUserID ? .trailing : .leading)
    } else {
      StudentChatMessageRow(
        message: message,
        isCurrentUser: message.senderID == viewModel.currentUserID,
        deliveryStatus: viewModel.deliveryStatus(for: message)
      )
    }
  }

  private func standaloneVideoRow(_ message: ChatMessage) -> some View {
    VStack(
      alignment: message.senderID == viewModel.currentUserID ? .trailing : .leading,
      spacing: MeetPRSpacing.xs
    ) {
      ChatStandaloneVideoCard(message: message) { openVideo(for: message) }
      if let status = viewModel.deliveryStatus(for: message) {
        Text(
          status == .read
            ? StudentStrings.localized(.studentBlackGoldChatView016)
            : StudentStrings.localized(.studentBlackGoldChatView017)
        )
        .font(.caption).foregroundStyle(Color.MeetPR.textTertiary)
      }
    }
    .frame(
      maxWidth: .infinity,
      alignment: message.senderID == viewModel.currentUserID ? .trailing : .leading)
  }

  /// Mockup lines 646-648: a 20pt input capsule containing the 34pt circular
  /// upward-arrow send control. Sending stays on spec 058's coordinator path.
  private var composer: some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.space2) {
      if let rejected = drafts.editing {
        HStack {
          Text(rejected.referenceLabel ?? StudentStrings.localized(.contentBlocked))
            .lineLimit(1)
          Spacer()
          Button(StudentStrings.localized(.addedCancel)) { drafts.finishEditing() }
        }.font(.footnote)
      } else if let stagedSetRef = viewModel.stagedSetRef {
        HStack(spacing: MeetPRSpacing.space2) {
          Image(systemName: "dumbbell")
            .foregroundStyle(Color.MeetPR.gold500)
          Text(ChatSetRefDisplayFormatter.firstLine(for: stagedSetRef.setRef))
            .font(.MeetPR.body(size: MeetPRFontMetrics.size12, weight: .medium))
            .foregroundStyle(Color.MeetPR.textSecondary)
            .lineLimit(2)
          Spacer(minLength: 0)
          Button(action: viewModel.discardStagedSetRef) {
            Image(systemName: "xmark.circle.fill")
              .foregroundStyle(Color.MeetPR.textDim)
          }
          .accessibilityLabel(StudentStrings.localized(.studentBlackGoldChatView004))
        }
        .padding(MeetPRSpacing.space2)
        .background(Color.MeetPR.surfaceCard)
        .clipShape(.rect(cornerRadius: MeetPRRadius.control))
        .accessibilityIdentifier("chat.setRef.staged")
      }

      if let setRefLength {
        HStack {
          if setRefLength.isOverLimit {
            Text(StudentStrings.localized(.studentBlackGoldChatView005))
              .foregroundStyle(Color.MeetPR.danger)
              .accessibilityIdentifier("chat.setRef.lengthError")
          } else if let errorMessage = viewModel.setRefSendErrorMessage {
            Text(errorMessage)
              .foregroundStyle(Color.MeetPR.danger)
          }
          Spacer(minLength: 0)
          Text("\(setRefLength.bodyUTF16Count)/\(setRefLength.maximumUTF16Count)")
            .foregroundStyle(Color.MeetPR.textDim)
            .accessibilityIdentifier("chat.setRef.lengthCount")
        }
        .font(.MeetPR.mono(size: MeetPRFontMetrics.size10))
      }

      HStack(spacing: MeetPRSpacing.point10) {
        Menu {
          Button(StudentStrings.localized(.coachPhotoTake), systemImage: "camera") {
            Task { await openCamera() }
          }
          Button(ChatVideoStrings.video, systemImage: "film") {
            showsVideoPicker = true
          }
          .accessibilityIdentifier("chat.video.choose")
          Button(StudentStrings.localized(.coachShareSetVideo), systemImage: "video") {
            showsSetRefPicker = true
          }
          .disabled(setRefSharing == nil)
        } label: {
          Image(systemName: "plus")
            .font(.title3)
            .frame(width: 44, height: 44)
            .background(Color.MeetPR.surfaceCard, in: .circle)
        }
        .accessibilityLabel(StudentStrings.localized(.coachAttachments))
        .menuOrder(.fixed)
        .accessibilityIdentifier("coach.attachments")
        HStack(spacing: MeetPRSpacing.space2) {
          TextField(composerPlaceholder, text: $drafts.text, axis: .vertical)
            .lineLimit(1...5)
            .font(.MeetPR.body(size: MeetPRFontMetrics.size14))
            .textFieldStyle(.plain)
            .foregroundStyle(Color.MeetPR.textPrimary)
            .padding(.vertical, MeetPRSpacing.point11)
            .onChange(of: drafts.text) { _, value in
              viewModel.clearSetRefSendError()
              if drafts.editing == nil, viewModel.stagedSetRef == nil,
                value.count > ConversationViewModel.maximumTextLength
              {
                drafts.text = String(value.prefix(ConversationViewModel.maximumTextLength))
              }
            }

          Button(action: send) {
            Image(systemName: "arrow.up")
              .font(.MeetPR.system(size: MeetPRFontMetrics.size18, weight: .semibold))
              .foregroundStyle(Color.MeetPR.ctaTopHighlight)
              .frame(width: MeetPRSpacing.point34, height: MeetPRSpacing.point34)
              .background(
                LinearGradient(
                  colors: [Color.MeetPR.goldGradientStart, Color.MeetPR.goldGradientEnd],
                  startPoint: .top, endPoint: .bottom), in: .circle)
          }
          .disabled(!canSend)
          .opacity(canSend ? 1 : 0.55)
          .accessibilityLabel(StudentStrings.localized(.studentBlackGoldChatView007))
        }
        .padding(.leading, MeetPRSpacing.space4)
        .padding(.trailing, MeetPRSpacing.point6)
        .background(Color.MeetPR.surfaceCard)
        .clipShape(.rect(cornerRadius: 20))
        .overlay {
          RoundedRectangle(cornerRadius: 20)
            .stroke(Color.MeetPR.borderStrong, lineWidth: 1)
        }
      }
    }
    .padding(.horizontal, MeetPRSpacing.space4)
    .padding(.top, MeetPRSpacing.space3)
    .padding(.bottom, MeetPRSpacing.point14)
    .overlay(alignment: .top) {
      Rectangle()
        .fill(Color.MeetPR.borderHairline)
        .frame(height: 1)
    }
  }

  private var timelineItems: [StudentChatTimelineItem] {
    StudentChatTimeline.merged(
      chatItems: viewModel.timelineItems,
      plan: coordinator.planNotice,
      feedback: coordinator.feedbackItems
    )
  }

  private var canSend: Bool {
    if let editing = drafts.editing { return editing.allows(drafts.text) }
    if let setRefLength {
      return !setRefLength.isOverLimit
    }
    return !drafts.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && drafts.text.count <= ConversationViewModel.maximumTextLength
  }

  private var setRefLength: SetRefComposerLength? {
    drafts.editing == nil ? viewModel.stagedSetRefLength(note: drafts.text) : nil
  }

  private var composerPlaceholder: String {
    viewModel.stagedSetRef == nil
      ? StudentStrings.replacing(.coachComposerPlaceholder, values: [coachName])
      : StudentStrings.localized(.studentBlackGoldChatView009)
  }

  private var isConversationEmpty: Bool {
    viewModel.didFinishInitialLoad
      && viewModel.error == nil
      && timelineItems.isEmpty
      && viewModel.pending.isEmpty
      && !viewModel.hasMoreHistory
  }

  private var isInitialLoadFailed: Bool {
    !viewModel.didFinishInitialLoad
      && viewModel.error != nil
      && timelineItems.isEmpty
      && viewModel.pending.isEmpty
  }

  private func openCamera() async {
    #if os(iOS)
      guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
        photoUnavailable = true
        return
      }
      let granted: Bool
      switch AVCaptureDevice.authorizationStatus(for: .video) {
      case .authorized: granted = true
      case .notDetermined: granted = await AVCaptureDevice.requestAccess(for: .video)
      default: granted = false
      }
      if granted { showsCamera = true } else { cameraPermissionDenied = true }
    #else
      photoUnavailable = true
    #endif
  }

  private func send() {
    let submitted = drafts.text
    let clientID: String?
    if let editing = drafts.editing {
      clientID = try? sendCoordinator.sendEdited(editing, text: submitted)
    } else if viewModel.stagedSetRef != nil {
      clientID = viewModel.sendStagedSetRef(note: submitted)
    } else {
      clientID = viewModel.sendText(submitted)
    }
    guard let clientID else { return }
    drafts.finishEditing()
    Task {
      if let rejected = await sendCoordinator.takeBlockedDraft(
        in: viewModel.conversationID, clientID: clientID)
      {
        restoreBlockedDraft(rejected, submitted: submitted)
      }
    }
  }

  private func restoreBlockedDraft(_ rejected: BlockedChatDraft, submitted: String? = nil) {
    let exceedsLimit = drafts.restore(rejected, submittedText: submitted)
    notice = StudentStrings.localized(.contentBlocked)
    if exceedsLimit {
      notice = [notice, StudentStrings.localized(.separateDrafts)].compactMap { $0 }.joined(
        separator: "\n")
    }
  }

  private func openVideo(for message: ChatMessage) {
    Task {
      guard let url = try? await viewModel.videoPlaybackURL(messageID: message.id) else {
        videoPlaybackUnavailable = true
        return
      }
      selectedVideo = StudentSelectedChatVideo(id: message.id, url: url)
    }
  }

  private func videoContent(_ selection: StudentSelectedChatVideo) -> some View {
    FeedbackVideoPlayerView(
      videoID: selection.id,
      url: selection.url,
      refreshURL: { _ in
        try await viewModel.videoPlaybackURL(
          messageID: selection.id,
          forceRenewal: true
        )
      }
    )
  }

  private func feedbackVideoContent(_ presented: FeedbackVideoPlaybackItem) -> some View {
    let selection = feedbackPlayback.selection ?? presented
    return FeedbackVideoPlayerView(
      videoID: selection.id,
      url: selection.url,
      markers: selection.markers,
      badge: selection.badge,
      markersFailed: selection.markersFailed,
      onSeek: { _ in },
      onMarkersRefresh: { await feedbackPlayback.refreshMarkers(videoID: selection.id) },
      refreshURL: { try await feedbackPlayback.freshURL(videoID: $0) }
    )
    .task(id: selection.id) {
      await feedbackPlayback.refreshMarkers(videoID: selection.id)
    }
  }

  private func openTraining() {
    guard isReadingTimeline else { return }
    coordinator.markCurrentPlanSeen()
    dismiss()
    Task { @MainActor in
      await Task.yield()
      onOpenTraining()
    }
  }

  private var isPositioningEntry: Bool {
    entryAnchor != nil && !entryIsPositioned
  }

  /// The student can actually see the timeline: entry positioning is done, the reason
  /// page is not covering it, and no menu, picker or media viewer sits on top.
  private var isReadingTimeline: Bool {
    isOnScreen && isVisible && scenePhase == .active && didChooseInitialScrollPosition
      && !isPositioningEntry && viewModel.reportStep != .reason && !showsReportMenu
      && !showsSetRefPicker && !showsVideoPicker && !showsCamera && !showsPhotoPreview
      && selectedImage == nil && selectedVideo == nil && feedbackPlayback.selection == nil
  }

  private var initialEntry: StudentChatTimeline.Entry {
    guard isVisible && scenePhase == .active else { return .waiting }
    return StudentChatTimeline.entry(
      items: timelineItems, chatSettled: viewModel.didFinishInitialLoad || viewModel.error != nil,
      noticesSettled: noticesReady)
  }

  private func loadOlderPreservingPosition() async {
    let anchor = await StudentChatTimeline.loadOlderPreservingPosition(
      in: viewModel,
      plan: coordinator.planNotice,
      feedback: coordinator.feedbackItems
    )
    if entryAnchor == nil, let anchor {
      scrollAnchor = .top
      scrollPosition = anchor
    }
  }

  /// Mirrors mockup `checkVisible` at lines 865-867: only feedback cards with
  /// at least 55% of their own height inside `chatScroll` become read.
  private func markFeedbackRead(_ feedback: CoachFeedback) {
    guard feedbackBeingMarkedRead.insert(feedback.id).inserted else { return }
    Task {
      if isReadingTimeline { await coordinator.markFeedbackRead(feedback) }
      feedbackBeingMarkedRead.remove(feedback.id)
    }
  }

}

private struct StudentSelectedChatVideo: Identifiable {
  let id: UUID
  let url: URL
}

@available(iOS 17.0, macOS 14.0, *)
private struct StudentConversationLoadErrorState: View {
  let onRetry: () -> Void

  var body: some View {
    VStack(spacing: MeetPRSpacing.point13) {
      Image(systemName: "exclamationmark.triangle")
        .font(.MeetPR.system(size: MeetPRFontMetrics.size24, weight: .medium))
        .foregroundStyle(Color.MeetPR.textMuted)
      Text(StudentStrings.localized(.studentBlackGoldChatView011))
        .font(.MeetPR.body(size: MeetPRFontMetrics.size16, weight: .bold))
        .foregroundStyle(Color.MeetPR.textPrimary)
      Text(StudentStrings.localized(.studentBlackGoldChatView012))
        .font(.MeetPR.body(size: MeetPRFontMetrics.size13))
        .foregroundStyle(Color.MeetPR.textMuted)
        .multilineTextAlignment(.center)
      Button(StudentStrings.localized(.studentBlackGoldChatView013), action: onRetry)
        .font(.MeetPR.body(size: MeetPRFontMetrics.size13, weight: .bold))
        .foregroundStyle(Color.MeetPR.textPrimary)
        .padding(.horizontal, MeetPRSpacing.point18)
        .frame(minHeight: 38)
        .overlay {
          Capsule().stroke(Color.MeetPR.borderStrong, lineWidth: 1)
        }
    }
    .padding(.horizontal, MeetPRSpacing.space6)
  }
}

/// Design source:
/// `docs/design/handoff-v3/empty-states/MeetPR 学员端 空状态 暗色.html`
/// scene 05, messages-area dashed slot.
@available(iOS 17.0, macOS 14.0, *)
private struct StudentEmptyConversationState: View {
  let coachName: String

  var body: some View {
    VStack(spacing: MeetPRSpacing.point13) {
      Image(systemName: "bubble.left")
        .font(.MeetPR.system(size: MeetPRFontMetrics.size23, weight: .medium))
        .foregroundStyle(Color.MeetPR.textMuted)
        .frame(width: 54, height: 54)
        .overlay {
          Circle()
            .stroke(
              Color.MeetPR.borderStrong,
              style: StrokeStyle(lineWidth: 1.5, dash: [4, 4])
            )
        }

      Text(StudentStrings.replacing(.studentBlackGoldChatView014, values: ["\(coachName)"]))
        .font(.MeetPR.body(size: MeetPRFontMetrics.size16, weight: .bold))
        .foregroundStyle(Color.MeetPR.textPrimary)
      HStack(spacing: MeetPRSpacing.point7) {
        Text(StudentStrings.localized(.studentBlackGoldChatView015))
        Image(systemName: "arrow.down")
          .font(.MeetPR.system(size: MeetPRFontMetrics.size14, weight: .semibold))
          .foregroundStyle(Color.MeetPR.gold500)
      }
      .font(.MeetPR.body(size: MeetPRFontMetrics.size13))
      .foregroundStyle(Color.MeetPR.textMuted)
    }
    .multilineTextAlignment(.center)
    .accessibilityElement(children: .combine)
  }
}

/// Mockup lines 640-641: asymmetric 16/16/16/5 and 16/16/5/16 bubbles.
private struct StudentChatMessageRow: View {
  let message: ChatMessage
  let isCurrentUser: Bool
  let deliveryStatus: ChatDeliveryStatus?

  var body: some View {
    HStack {
      if isCurrentUser {
        Spacer(minLength: 0)
      }

      VStack(alignment: isCurrentUser ? .trailing : .leading, spacing: MeetPRSpacing.space1) {
        messageContent
          .font(.MeetPR.body(size: MeetPRFontMetrics.size14))
          .foregroundStyle(Color.MeetPR.textPrimary)
          .lineSpacing(MeetPRFontMetrics.size14 * 0.45)
          .padding(.horizontal, MeetPRSpacing.point14)
          .padding(.vertical, MeetPRSpacing.point11)
          .background(
            isCurrentUser
              ? Color.MeetPR.goldText.opacity(0.12)
              : Color.MeetPR.surfaceElevated
          )
          .clipShape(messageShape)

        if let deliveryStatus {
          Text(
            deliveryStatus == .read
              ? StudentStrings.localized(.studentBlackGoldChatView016)
              : StudentStrings.localized(.studentBlackGoldChatView017)
          )
          .font(.MeetPR.mono(size: MeetPRFontMetrics.size10))
          .foregroundStyle(Color.MeetPR.textDim)
        }
      }

      if !isCurrentUser {
        Spacer(minLength: 0)
      }
    }
    .containerRelativeFrame(.horizontal) { length, _ in
      length * 0.76
    }
    .frame(maxWidth: .infinity, alignment: isCurrentUser ? .trailing : .leading)
  }

  @ViewBuilder
  private var messageContent: some View {
    if message.kind == .image {
      Label(StudentStrings.localized(.studentBlackGoldChatView018), systemImage: "photo")
    } else {
      Text(message.text ?? "")
        .fontWeight(isCurrentUser ? .medium : .regular)
    }
  }

  private var messageShape: UnevenRoundedRectangle {
    if isCurrentUser {
      UnevenRoundedRectangle(
        cornerRadii: .init(
          topLeading: 16,
          bottomLeading: 16,
          bottomTrailing: 5,
          topTrailing: 16
        )
      )
    } else {
      UnevenRoundedRectangle(
        cornerRadii: .init(
          topLeading: 16,
          bottomLeading: 5,
          bottomTrailing: 16,
          topTrailing: 16
        )
      )
    }
  }
}

/// Spec 108 B3: compact, centered plan notice.
private struct StudentPlanChatCard: View {
  let notice: DashboardPlanNotice
  let action: @MainActor () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: MeetPRSpacing.space2) {
        Text(StudentStrings.replacing(.coachPlanNotice, values: [String(notice.weekIndex)]))
        Image(systemName: "chevron.right")
      }
      .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
      .foregroundStyle(Color.MeetPR.textSecondary)
      .padding(MeetPRSpacing.space3)
      .background(.ultraThinMaterial, in: .rect(cornerRadius: 14))
    }
    .frame(maxWidth: .infinity)
  }
}

@MainActor
struct StudentFeedbackChatCard: View {
  let feedback: CoachFeedback
  let model: FeedbackInboxViewModel
  let isVisible: Bool
  let playback: FeedbackVideoPlaybackModel
  @State private var markerCount: Int?
  @Environment(\.locale) private var locale

  var body: some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.space3) {
      HStack(spacing: MeetPRSpacing.point7) {
        if feedback.readAt == nil {
          Circle().fill(Color.MeetPR.dangerFill).frame(width: 7, height: 7)
        }
        Text(headerText)
          .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
          .foregroundStyle(Color.MeetPR.textSecondary)
      }
      Text(feedback.isRemoved ? StudentStrings.localized(.contentRemoved) : feedback.text)
        .font(.MeetPR.body(size: MeetPRFontMetrics.size15))
        .foregroundStyle(feedback.isRemoved ? Color.MeetPR.textMuted : Color.MeetPR.textPrimary)
      if feedback.videoID != nil {
        if let video = feedback.video {
          Button {
            Task {
              await playback.open(feedback)
              if feedback.readAt == nil { await model.markRead(feedback) }
            }
          } label: {
            videoCover
          }
          .buttonStyle(.plain)
          .disabled(playback.resolvingFeedbackID != nil)
          .accessibilityIdentifier("coach.feedback.video.\(feedback.id)")
          .accessibilityLabel(
            StudentStrings.replacing(
              .feedbackDetailView007,
              values: [FeedbackVideoPresentation.summary(video)]))
        } else {
          Label(StudentStrings.localized(.feedbackDetailView009), systemImage: "video.slash")
            .foregroundStyle(Color.MeetPR.textMuted)
        }
      }
      if playback.failedFeedbackID == feedback.id {
        Label(
          StudentStrings.localized(.feedbackDetailView004),
          systemImage: "exclamationmark.triangle"
        )
        .foregroundStyle(Color.MeetPR.dangerMuted)
      }
    }
    .padding(MeetPRSpacing.space3)
    .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 16))
    .frame(maxWidth: .infinity, alignment: .leading)
    .task(id: isVisible) {
      guard isVisible, let videoID = feedback.videoID else { return }
      if case .loaded(let markers) = await model.markers(videoID: videoID) {
        markerCount = markers.count
      }
    }
  }

  private var headerText: String {
    var parts = [
      StudentStrings.localized(.studentBlackGoldChatView022),
      (feedback.dayDate ?? feedback.postedAt).formatted(
        .dateTime.month(.defaultDigits).day().weekday(.abbreviated).locale(locale)),
    ]
    if let video = feedback.video {
      if let name = StudentExerciseName.display(video, locale: locale) { parts.append(name) }
      if let index = video.setIndex {
        parts.append(
          StudentStrings.replacing(
            .studentChatTimeline003,
            values: [String(SetIndexDisplay.number(forZeroBasedIndex: index))]))
      }
    }
    return parts.joined(separator: " · ")
  }

  private var videoCover: some View {
    let cover = ChatVideoCoverPresentation(
      posterURL: feedback.video?.posterURL, durationSeconds: feedback.video?.durationSeconds)
    let imageSize =
      cover.posterURL == nil
      ? nil
      : feedback.videoID.flatMap {
        ChatVideoPosterDimensions.shared.imageSize(for: $0)
      }
    let size = ChatVideoCoverPresentation.frameSize(imageSize: imageSize, availableWidth: 0)
    return ZStack {
      LinearGradient(
        colors: [Color.MeetPR.borderStrong, Color.MeetPR.surfaceCard],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )

      ChatVideoPoster(url: cover.posterURL, videoID: feedback.videoID)

      Group {
        if playback.resolvingFeedbackID == feedback.id {
          ProgressView().tint(.white)
        } else {
          Image(systemName: "play.fill")
        }
      }
      .font(.MeetPR.system(size: MeetPRFontMetrics.size15, weight: .medium))
      .foregroundStyle(.white)
      .frame(width: 42, height: 42)
      .background(.black.opacity(0.45), in: .circle)
      .overlay {
        Circle().stroke(.white.opacity(0.75), lineWidth: 1.5)
      }

      if let markerCount, markerCount > 0 {
        Text(StudentStrings.replacing(.coachMarkerCount, values: [String(markerCount)]))
          .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
          .foregroundStyle(.white)
          .padding(MeetPRSpacing.space2)
          .background(.black.opacity(0.5), in: .capsule)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
          .padding(MeetPRSpacing.space2)
      }

      if let duration = cover.durationText {
        Text(duration)
          .font(.MeetPR.mono(size: MeetPRFontMetrics.size10))
          .foregroundStyle(.white)
          .padding(.horizontal, MeetPRSpacing.point6)
          .padding(.vertical, MeetPRSpacing.point2)
          .background(.black.opacity(0.6))
          .clipShape(.rect(cornerRadius: 5))
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
          .padding(.bottom, MeetPRSpacing.space2)
          .padding(.trailing, MeetPRSpacing.point9)
      }
    }
    .frame(width: size.height == 240 ? size.width : nil, height: size.height)
    .clipShape(.rect(cornerRadius: MeetPRRadius.control))
  }

}

private struct StudentChatHistoryLoadingSentinel: View {
  let load: @MainActor () async -> Void

  var body: some View {
    ProgressView()
      .controlSize(.small)
      .frame(maxWidth: .infinity)
      .padding(.vertical, MeetPRSpacing.space2)
      .accessibilityLabel(StudentStrings.localized(.studentBlackGoldChatView024))
      .task {
        await load()
      }
  }
}

private struct StudentPendingMessageRow: View {
  let item: ChatOutboxItem
  let retry: @MainActor () -> Void

  var body: some View {
    HStack {
      Spacer(minLength: 0)
      VStack(alignment: .trailing, spacing: MeetPRSpacing.space1) {
        pendingContent
          .font(.MeetPR.body(size: MeetPRFontMetrics.size14, weight: .medium))
          .foregroundStyle(Color.MeetPR.bgBase)
          .padding(.horizontal, MeetPRSpacing.point14)
          .padding(.vertical, MeetPRSpacing.point11)
          .background(Color.MeetPR.textPrimary.opacity(0.72))
          .clipShape(
            UnevenRoundedRectangle(
              cornerRadii: .init(
                topLeading: 16,
                bottomLeading: 16,
                bottomTrailing: 5,
                topTrailing: 16
              )
            )
          )

        switch item.state {
        case .sending:
          Label(StudentStrings.localized(.studentBlackGoldChatView025), systemImage: "clock")
            .font(.MeetPR.mono(size: MeetPRFontMetrics.size10))
            .foregroundStyle(Color.MeetPR.textDim)
        case .failed:
          Button(action: retry) {
            Label(
              StudentStrings.localized(.studentBlackGoldChatView026), systemImage: "arrow.clockwise"
            )
            .font(.MeetPR.mono(size: MeetPRFontMetrics.size10, weight: .bold))
            .foregroundStyle(Color.MeetPR.danger)
          }
        case .confirmed:
          EmptyView()
        }
      }
    }
    .containerRelativeFrame(.horizontal) { length, _ in
      length * 0.76
    }
    .frame(maxWidth: .infinity, alignment: .trailing)
  }

  @ViewBuilder
  private var pendingContent: some View {
    switch item.draft {
    case .text(let text), .exerciseNote(let text, _):
      Text(text)
    case .video(let video):
      ChatPendingVideoCard(video: video, progress: item.sendingProgress)
    case .image(let data):
      StudentChatLocalImage(data: data).frame(maxWidth: 240, maxHeight: 240)
    }
  }
}

// swiftlint:enable file_length type_body_length
