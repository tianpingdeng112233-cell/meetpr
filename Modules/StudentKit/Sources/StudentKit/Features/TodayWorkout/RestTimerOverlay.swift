import DesignSystem
import SwiftUI

struct RestTimerOverlay: View {
  @Bindable var session: RestRingSession
  let available: Bool
  let hidden: Bool
  let hasOtherPresentation: Bool
  let seconds: Int
  let exercise: String
  let headerBottom: CGFloat
  let dockTop: CGFloat?
  @Environment(\.scenePhase) private var scenePhase
  @State private var ringFrame: CGRect = .zero
  @State private var labelSize: CGSize = .zero

  var body: some View {
    ZStack {
      if available && !hidden && !hasOtherPresentation {
        RestRingFloatingButton(
          remaining: session.model.phase == .idle
            ? seconds : session.model.remaining(at: session.clock),
          total: session.model.totalSeconds,
          running: session.model.phase == .running, done: session.model.phase == .done,
          headerBottom: headerBottom, dockTop: dockTop,
          globalFrame: $ringFrame,
          onTap: { session.tap(seconds: seconds, exercise: exercise) },
          onHold: {
            RestRingFeedback.hold()
            session.openSettings()
          }
        )
        .allowsHitTesting(session.presentation != .firstSettings)
        .accessibilityHidden(session.presentation == .firstSettings)
        .background {
          if session.settings.needsFirstSettings || session.presentation == .firstSettings {
            RestRingHoldLabel()
              .hidden()
              .onGeometryChange(for: CGSize.self) {
                $0.size
              } action: {
                labelSize = $0
              }
          }
        }
      }
    }
    .onChange(of: canPresentFirstSettings, initial: true) { _, _ in
      session.updatePresentationContext(
        isTrainable: available && !hidden,
        hasOtherPresentation: hasOtherPresentation || scenePhase != .active)
    }
    .onChange(of: scenePhase, initial: true) { _, phase in
      session.setForeground(phase == .active)
    }
    #if os(iOS)
      .fullScreenCover(item: $session.presentation) { presentation in
        RestRingModal(
          session: session, presentation: presentation, ringFrame: $ringFrame, labelSize: $labelSize
        )
        .presentationBackground(.clear)
        .interactiveDismissDisabled()
      }
    #else
      .sheet(item: $session.presentation) { presentation in
        RestRingModal(
          session: session, presentation: presentation, ringFrame: $ringFrame, labelSize: $labelSize
        )
      }
    #endif
    .transaction { $0.disablesAnimations = true }
  }

  private var canPresentFirstSettings: Bool {
    available && !hidden && !hasOtherPresentation && scenePhase == .active
  }
}

private struct RestRingModal: View {
  let session: RestRingSession
  let presentation: RestRingSession.Presentation
  @Binding var ringFrame: CGRect
  @Binding var labelSize: CGSize

  var body: some View {
    if presentation == .firstSettings {
      // Read the safe area before the full-screen scrim extends under the status bar.
      GeometryReader { container in
        RestRingModalContent(
          session: session, presentation: presentation, safeArea: container.safeAreaInsets,
          ringFrame: ringFrame, labelSize: labelSize)
      }
    } else {
      RestRingModalContent(session: session, presentation: presentation)
    }
  }
}

private struct RestRingModalContent: View {
  @Bindable var session: RestRingSession
  let presentation: RestRingSession.Presentation
  var safeArea = EdgeInsets()
  var ringFrame: CGRect = .zero
  var labelSize: CGSize = .zero
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    GeometryReader { proxy in
      let settings = presentation != .countdown
      let diameter: CGFloat = settings ? 340 : 280
      let scale = min(1, (proxy.size.width - 12) / diameter)
      let cue = RestRingFirstCue(
        presentation: presentation, screen: proxy.frame(in: .global),
        safeArea: safeArea, diameter: diameter * scale,
        ring: ringFrame, labelSize: labelSize)
      ZStack {
        RestRingScrim(session: session, settings: settings, cue: cue, reduceMotion: reduceMotion)
        if settings {
          let disk = RestRingSettingsDisk(
            mainSeconds: $session.settings.mainSeconds,
            accessorySeconds: $session.settings.accessorySeconds,
            vibration: $session.settings.vibration, sound: $session.settings.sound
          )
          if presentation == .firstSettings {
            disk.contentShape(.circle)
              .scaleEffect(scale)
              .offset(y: cue?.offset ?? 0)
              .onAppear { session.firstSettingsDidAppear() }
          } else {
            disk.scaleEffect(scale)
          }
        } else {
          RestRingCountdownDisk(
            remaining: session.model.remaining(at: session.clock),
            total: session.model.totalSeconds,
            exercise: session.model.exercise, onSettings: session.openSettings,
            onAdjust: session.adjust, onEnd: session.end
          )
          .scaleEffect(scale)
          Text(StudentStrings.localized(.restRingDismiss))
            .font(.system(size: 12))
            .foregroundStyle(Color.MeetPR.inkOnCTAFill)
            .multilineTextAlignment(.center)
            .frame(maxWidth: proxy.size.width - 24)
            .position(
              x: proxy.size.width / 2, y: proxy.size.height / 2 + diameter * scale / 2 + 24
            )
            .allowsHitTesting(false)
        }
      }
      .frame(width: proxy.size.width, height: proxy.size.height)
    }
    .ignoresSafeArea()
    .onChange(of: session.settings.sound) { _, _ in session.applyAlertSettings() }
    .onChange(of: session.settings.vibration) { _, _ in session.applyAlertSettings() }
  }
}

struct RestRingScrim: View {
  let session: RestRingSession
  let settings: Bool
  let cue: RestRingFirstCue?
  let reduceMotion: Bool

  var body: some View {
    ZStack {
      Button(action: session.dismiss) {
        // Reveal the actual button through the clear cover, keeping the entire scrim tappable.
        RestRingShade(ring: cue?.ring)
          .fill(Color.black.opacity(0.6), style: FillStyle(eoFill: true))
          .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(StudentStrings.localized(settings ? .restRingSave : .restRingDismiss))
      .accessibilityIdentifier("restRing.scrim")
      if let cue {
        if !reduceMotion {
          RestRingPulse()
            .frame(width: cue.ring.width, height: cue.ring.height)
            .position(x: cue.ring.midX, y: cue.ring.midY)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
        }
        RestRingHoldLabel()
          .position(x: cue.label.midX, y: cue.label.midY)
          .allowsHitTesting(false)
      }
    }
  }
}

private struct RestRingShade: Shape {
  let ring: CGRect?

  func path(in rect: CGRect) -> Path {
    var path = Path(rect)
    if let ring { path.addEllipse(in: ring) }
    return path
  }
}

private struct RestRingHoldLabel: View {
  var body: some View {
    Text(StudentStrings.localized(.restRingHoldToReopen))
      .font(.system(size: 15, weight: .medium))
      .foregroundStyle(Color.MeetPR.inkOnCTAFill)
      .lineLimit(1)
      .fixedSize()
  }
}

struct RestRingPulse: View {
  @State private var start = Date.now

  var body: some View {
    TimelineView(.animation(minimumInterval: 1 / 30)) { tick in
      let elapsed = max(0, tick.date.timeIntervalSince(start))
      let phase = elapsed.truncatingRemainder(dividingBy: 1.8) / 1.8
      let remaining = (1 - phase) * (1 - phase)
      Circle()
        .inset(by: -1)
        .stroke(Color.MeetPR.gold500, lineWidth: 2)
        .scaleEffect(1.45 - 0.45 * CGFloat(remaining))
        .opacity(0.9 * remaining)
    }
  }
}
