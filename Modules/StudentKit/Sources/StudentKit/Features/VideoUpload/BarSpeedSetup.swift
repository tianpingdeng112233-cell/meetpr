#if os(iOS)
  import AVFoundation
  import SwiftUI

  struct BarSpeedSetup: View {
    let source: BarSpeedSource
    let cancel: () -> Void
    let measured: (BarSpeedRecord) -> Void
    @AppStorage("meetpr.vbt.skipGuide") private var skipGuide = false
    @State private var accepted = false
    @State private var analysis = BarSpeedAnalysis()
    @State private var task: Task<Void, Never>?
    @State private var circle = PlateCircle(time: 0, x: 0.5, y: 0.5, radius: 0.15)
    @State private var frame: CGImage?
    @State private var sliderWidth: CGFloat = 0
    @State private var displayedTime: Double?
    @State private var frameTime = 0.0
    @State private var suggested = false
    @State private var failed = false
    @State private var custom = false
    @State private var diameter = 35
    @State private var zoom = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var busy: Bool { analysis.phase == .analyzing }
    private var range: ClosedRange<Double> {
      source.selection.startSeconds...source.selection.endSeconds
    }

    var body: some View {
      Group {
        if !accepted && !skipGuide {
          SpeedGuide(frame: frame, circle: circle, cancel: cancel) { skip in
            accepted = true
            skipGuide = skip
          }
        } else {
          VStack(spacing: 0) {
            HStack {
              SpeedIcon(symbol: "chevron.left", label: .back, action: cancel)
                .disabled(busy).opacity(busy ? 0 : 1)
              Spacer()
              Text(SpeedCopy.plate.text).font(.headline)
              Spacer()
              Color.clear.frame(width: 44, height: 44)
            }.padding(.horizontal, 14)
            if let frame {
              PlateCanvas(frame: frame, circle: $circle, zoom: zoom && !busy, busy: busy)
                .task {
                  if !reduceMotion { try? await Task.sleep(for: .milliseconds(450)) }
                  guard !Task.isCancelled else { return }
                  withAnimation(reduceMotion ? nil : .easeOut(duration: 0.35)) { zoom = true }
                }
            } else {
              ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if busy {
              VStack(spacing: 12) {
                Text(analysis.progress.formatted(.percent.precision(.fractionLength(0))))
                  .font(.largeTitle.bold()).monospacedDigit()
                Text(SpeedCopy.busy.text)
                ProgressView(value: analysis.progress).tint(SpeedPalette.gold)
                Button(SpeedCopy.cancel.text) { task?.cancel() }
                  .buttonStyle(SpeedButton(kind: .secondary))
              }.padding(24)
            } else {
              VStack(spacing: 10) {
                Slider(value: $circle.time, in: range)
                  .onGeometryChange(for: CGFloat.self) {
                    $0.size.width
                  } action: {
                    sliderWidth = $0
                  }
                  .simultaneousGesture(
                    SpatialTapGesture().onEnded { tap in
                      guard sliderWidth > 0 else { return }
                      let fraction = min(1, max(0, tap.location.x / sliderWidth))
                      circle.time =
                        range.lowerBound + fraction * (range.upperBound - range.lowerBound)
                    }
                  )
                  .accessibilityIdentifier("vbt.frame")
                  .accessibilityLabel(SpeedCopy.frame.text).tint(SpeedPalette.gold)
                PlateDiameter(custom: $custom, diameter: $diameter)
                if analysis.phase == .failure { Text(SpeedCopy.failed.text) }
                Button(SpeedCopy.start.text, action: start)
                  .buttonStyle(SpeedButton(kind: .primary, wide: true))
                  .disabled(displayedTime != circle.time)
              }.padding(16)
            }
          }
          .foregroundStyle(.white)
          .background(Color.black.ignoresSafeArea())
        }
      }
      .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
      .task {
        do {
          var seed = try await analysis.engine.suggest(original: source.original)
          seed.time = min(range.upperBound, max(range.lowerBound, seed.time))
          circle = seed
          suggested = true
        } catch { failed = !Task.isCancelled }
      }
      .task(id: suggested ? circle.time : nil) {
        guard suggested else { return }
        do {
          let requested = circle.time
          let result = try await source.frame(at: requested)
          guard !Task.isCancelled, requested == circle.time else { return }
          frame = result.image
          displayedTime = requested
          frameTime = result.actualTime.seconds
        } catch { failed = !Task.isCancelled && frame == nil }
      }
      .alert(SpeedCopy.failed.text, isPresented: $failed) {
        Button(SpeedCopy.okay.text, action: cancel)
      }
      .onDisappear { task?.cancel() }
    }

    private func start() {
      guard displayedTime == circle.time, !busy else { return }
      var confirmed = circle
      confirmed.time = frameTime
      let request = source.request(
        trim: range, circle: confirmed, diameter: Double(custom ? diameter : 45) / 100)
      task = Task {
        await analysis.analyze(request)
        guard !Task.isCancelled, let result = analysis.result else { return }
        measured(.init(set: source.set, request: request, result: result))
      }
    }
  }

  private struct PlateDiameter: View {
    @Binding var custom: Bool
    @Binding var diameter: Int

    var body: some View {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 6) {
          options()
          stepper()
        }
        VStack(spacing: 4) {
          HStack(spacing: 6) { options() }
          stepper()
        }
      }
    }

    @ViewBuilder private func options() -> some View {
      Button(SpeedCopy.standard.text) { custom = false }
        .buttonStyle(SpeedButton(kind: custom ? .secondary : .primary))
      Button(SpeedCopy.other.text) { custom = true }
        .buttonStyle(SpeedButton(kind: custom ? .primary : .secondary))
    }

    @ViewBuilder private func stepper() -> some View {
      if custom {
        HStack(spacing: 2) {
          SpeedIcon(symbol: "minus", label: .smaller) { diameter -= 1 }
            .disabled(diameter == 15)
          Text("\(diameter) \(SpeedCopy.diameterUnit.text)").monospacedDigit().fixedSize()
          SpeedIcon(symbol: "plus", label: .larger) { diameter += 1 }
            .disabled(diameter == 50)
        }
      }
    }
  }

  private struct PlateCanvas: View {
    let frame: CGImage
    @Binding var circle: PlateCircle
    let zoom: Bool
    let busy: Bool
    @State private var start: PlateCircle?
    @State private var focus = UnitPoint.center

    var body: some View {
      GeometryReader { proxy in
        let rect = AVMakeRect(
          aspectRatio: CGSize(width: frame.width, height: frame.height),
          insideRect: CGRect(origin: .zero, size: proxy.size))
        let width = rect.width
        let height = rect.height
        let scale = zoom ? 2.0 : 1.0
        ZStack(alignment: .topLeading) {
          Image(decorative: frame, scale: 1).resizable()
          if !busy {
            Circle().fill(SpeedPalette.gold.opacity(0.08))
              .overlay { Circle().stroke(SpeedPalette.gold, lineWidth: 2) }
              .overlay { Image(systemName: "plus").foregroundStyle(SpeedPalette.gold) }
              .shadow(radius: 2)
              .frame(width: 2 * circle.radius * width, height: 2 * circle.radius * width)
              .contentShape(.circle)
              .gesture(drag(size: rect.size, resizing: false))
              .accessibilityElement()
              .accessibilityLabel(SpeedCopy.plate.text)
              .accessibilityAddTraits(.isButton)
              .accessibilityIdentifier("vbt.circle")
              .position(x: circle.x * width, y: circle.y * height)
            Circle().fill(.white).overlay { Circle().stroke(.black) }
              .frame(width: 14, height: 14)
              .frame(width: 44, height: 44).contentShape(.circle)
              .gesture(drag(size: rect.size, resizing: true))
              .accessibilityElement()
              .accessibilityLabel(SpeedCopy.resize.text)
              .accessibilityAddTraits(.isButton)
              .accessibilityIdentifier("vbt.radius")
              .position(x: (circle.x + circle.radius) * width, y: circle.y * height)
          }
        }
        .frame(width: width, height: height)
        .coordinateSpace(name: "plate")
        .scaleEffect(scale, anchor: focus)
        .position(x: rect.midX, y: rect.midY)
        .onAppear { focus = UnitPoint(x: circle.x, y: circle.y) }
      }
      .clipped()
      // Clipping alone leaves the zoomed frame hit-testable over the back button.
      .contentShape(.rect)
    }

    private func drag(size: CGSize, resizing: Bool) -> some Gesture {
      DragGesture(minimumDistance: 0, coordinateSpace: .named("plate"))
        .onChanged { value in
          let initial = start ?? circle
          start = initial
          let deltaX = value.translation.width / size.width
          let deltaY = value.translation.height / size.height
          if resizing {
            circle.radius = min(0.5, max(0.025, initial.radius + deltaX))
          } else {
            circle.x = min(1, max(0, initial.x + deltaX))
            circle.y = min(1, max(0, initial.y + deltaY))
          }
        }
        .onEnded { _ in
          start = nil
          focus = UnitPoint(x: circle.x, y: circle.y)
        }
    }
  }

  private struct SpeedGuide: View {
    let frame: CGImage?
    let circle: PlateCircle
    let cancel: () -> Void
    let accept: (Bool) -> Void
    @State private var skip = false

    var body: some View {
      ZStack(alignment: .bottom) {
        Button(action: cancel) { Color.black.opacity(0.52) }
          .buttonStyle(.plain).ignoresSafeArea().accessibilityLabel(SpeedCopy.cancel.text)
        VStack(alignment: .leading, spacing: 14) {
          Text(SpeedCopy.guide.text).font(.title2.bold())
          HStack(spacing: 18) {
            GeometryReader { proxy in
              if let frame {
                let rect = AVMakeRect(
                  aspectRatio: CGSize(width: frame.width, height: frame.height),
                  insideRect: CGRect(origin: .zero, size: proxy.size))
                Image(decorative: frame, scale: 1).resizable()
                  .frame(width: rect.width, height: rect.height)
                  .overlay {
                    Circle().stroke(
                      SpeedPalette.gold, style: StrokeStyle(lineWidth: 2, dash: [6, 4])
                    )
                    .frame(width: 2 * circle.radius * rect.width)
                    .position(x: circle.x * rect.width, y: circle.y * rect.height)
                  }
                  .position(x: rect.midX, y: rect.midY)
              }
            }
            .frame(width: 118, height: 210)
            .background(.black, in: .rect(cornerRadius: 12))
            .clipShape(.rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 20) {
              ForEach([SpeedCopy.side, .steady, .whole], id: \.self) { tip in
                HStack(spacing: 8) {
                  Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                  Text(tip.text).font(.body.weight(.medium)).fixedSize(
                    horizontal: false, vertical: true)
                }
              }
            }
          }
          .padding(14).frame(maxWidth: .infinity, alignment: .leading)
          .background(.gray.opacity(0.1), in: .rect(cornerRadius: 16))
          Button {
            skip.toggle()
          } label: {
            Label(SpeedCopy.skip.text, systemImage: skip ? "checkmark.square.fill" : "square")
              .frame(minHeight: 44)
          }.buttonStyle(.plain).accessibilityAddTraits(skip ? .isSelected : [])
          Button(SpeedCopy.okay.text) { accept(skip) }
            .buttonStyle(SpeedButton(kind: .light, wide: true))
        }
        .padding(20)
        .foregroundStyle(.primary)
        .background(.background, in: .rect(topLeadingRadius: 24, topTrailingRadius: 24))
        .background(alignment: .bottom) {
          Rectangle().fill(.background).frame(height: 1).ignoresSafeArea()
        }
      }
    }
  }
#endif
