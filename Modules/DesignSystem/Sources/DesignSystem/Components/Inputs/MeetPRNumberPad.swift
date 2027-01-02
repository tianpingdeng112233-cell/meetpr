import SwiftUI

/// Bottom-sheet keypad defined by `NumberPad.dc.html`.
@MainActor
public struct MeetPRNumberPad: View {
  let field: Field
  private let inputValue: MeetPRNumberPadInputValue
  var initialValueText: String { inputValue.placeholder }
  private let contextText: String?
  private let syncTitle: String?
  private let nextTitle: String?
  private let commitTitle: String
  private let onCommit: @MainActor (Double) -> Void
  private let onSync: (@MainActor (Double) -> Void)?
  private let onNext: (@MainActor (Double) -> Void)?
  private let onCancel: @MainActor () -> Void

  private var allDayActions: MeetPRAllDayPadActions?
  private var onTextCommit: (@MainActor (String) -> Void)?
  private var unitOverride: String?
  private var onTextChange: (@MainActor (String) -> Void)?
  private var dismissTitle: String?
  @State private var textInput: NumberPadTextInput?
  @State private var text = ""
  @State private var feedbackTrigger = 0

  public init(
    field: Field = .weight,
    value: Double,
    minimumWeight: Double = 20, emptyRepsLabel: String? = nil,
    contextText: String? = nil,
    syncTitle: String? = nil,
    nextTitle: String? = nil,
    commitTitle: String? = nil,
    onCommit: @escaping @MainActor (Double) -> Void,
    onSync: (@MainActor (Double) -> Void)? = nil,
    onNext: (@MainActor (Double) -> Void)? = nil,
    onCancel: @escaping @MainActor () -> Void,
    onTextChange: (@MainActor (String) -> Void)? = nil,
    dismissTitle: String? = nil
  ) {
    self.field = field
    self.inputValue = MeetPRNumberPadInputValue(
      value: value, field: field, minimumWeight: minimumWeight, emptyRepsLabel: emptyRepsLabel
    )
    self.contextText = contextText
    self.syncTitle = syncTitle
    self.nextTitle = nextTitle
    self.commitTitle = commitTitle ?? DesignSystemStrings.confirm
    self.onCommit = onCommit
    self.onSync = onSync
    self.onNext = onNext
    self.onCancel = onCancel
    self.onTextChange = onTextChange
    self.dismissTitle = dismissTitle
  }

  /// Inline cells preserve empty text and validate without barbell snapping.
  public init(
    field: Field, text: String, contextText: String, unit: String?,
    commitTitle: String? = nil,
    onTextCommit: @escaping @MainActor (String) -> Void,
    onCancel: @escaping @MainActor () -> Void,
    onTextChange: (@MainActor (String) -> Void)? = nil,
    dismissTitle: String? = nil,
    allDayActions: MeetPRAllDayPadActions? = nil, allowsEmptyReps: Bool = false
  ) {
    self.init(
      field: field, value: 0, contextText: contextText,
      nextTitle: commitTitle, commitTitle: commitTitle, onCommit: { _ in }, onCancel: onCancel)
    self.allDayActions = allDayActions
    self._textInput = State(
      initialValue: NumberPadTextInput(value: text, field: field, allowsEmptyReps: allowsEmptyReps))
    self.onTextCommit = onTextCommit
    self.unitOverride = unit
    self.onTextChange = onTextChange
    self.dismissTitle = dismissTitle
  }

  /// Use a zero weight floor for accessories; barbell lifts default to 20 kg.
  public static func snapped(_ raw: Double, field: Field, minimumWeight: Double = 20) -> Double {
    switch field {
    case .weight:
      let clamped = min(max(raw, minimumWeight), 500)
      return (clamped * 4).rounded() / 4
    case .reps:
      return min(max(raw.rounded(), 1), 100)
    case .rir:
      return min(max(raw.rounded(), 0), 9)
    case .rpe:
      return (min(max(raw, 5), 10) * 2).rounded() / 2
    }
  }

  public var body: some View {
    // dc: header owns its 12pt bottom padding; the grid→buttons gap is 8.
    VStack(spacing: MeetPRSpacing.zero) {
      if textInput == nil && (contextText != nil || onSync != nil || onNext != nil) {
        MeetPRNumberPadShortcutHeader(
          contextText: contextText,
          syncTitle: syncTitle,
          nextTitle: nextTitle,
          onSync: onSync.map { onSync in { onSync(resolvedValue) } },
          onNext: onNext.map { onNext in { onNext(resolvedValue) } }
        )
      }
      if let allDayActions, let textInput {
        MeetPRAllDayNumberPad(
          field: field, initialInput: textInput, context: contextText ?? fieldTitle,
          actions: allDayActions, onChange: { onTextChange?($0) })
      } else if textInput != nil {
        allDayPad
      } else {
        header

        LazyVGrid(
          columns: Array(repeating: GridItem(.flexible(), spacing: MeetPRSpacing.space2), count: 3),
          spacing: MeetPRSpacing.space2
        ) {
          ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9"], id: \.self) {
            keypadButton($0)
          }
          keypadButton(".", isDisabled: field == .reps || field == .rir)
          keypadButton("0")
          deleteButton
        }

        HStack(spacing: MeetPRSpacing.space2) {
          Button(action: cancel) {
            Text(dismissTitle ?? DesignSystemStrings.cancel)
              .font(.MeetPR.body(size: MeetPRFontMetrics.size15, weight: .semibold))
              .foregroundStyle(Color.MeetPR.textSecondary)
              .frame(maxWidth: .infinity)
              .frame(height: 46)
              .overlay {
                Capsule()
                  .stroke(Color.MeetPR.borderStrong, lineWidth: 1)
              }
          }
          .buttonStyle(PressScaleButtonStyle())

          Button(action: commit) {
            Text(commitTitle)
              .font(.MeetPR.display(size: MeetPRFontMetrics.size15, weight: .extraBold))
              .foregroundStyle(Color.MeetPR.ctaText)
              .frame(maxWidth: .infinity)
              .frame(height: 46)
              .background(
                // `linear-gradient(180deg, var(--gold-400), var(--gold-500))`
                LinearGradient(
                  colors: [Color.MeetPR.gold400, Color.MeetPR.gold500],
                  startPoint: .top,
                  endPoint: .bottom
                )
              )
              .clipShape(.rect(cornerRadius: MeetPRRadius.pill))
          }
          .buttonStyle(PressScaleButtonStyle())
          .disabled(textInput?.isValid == false)
          .opacity(textInput?.isValid == false ? 0.4 : 1)
          .containerRelativeFrame(.horizontal, count: 3, span: 2, spacing: MeetPRSpacing.space2)
        }
        .padding(.top, MeetPRSpacing.space2)
      }
    }
    .padding(.horizontal, MeetPRSpacing.space4)
    .padding(.top, allDayActions == nil ? MeetPRSpacing.point14 : MeetPRSpacing.space4)
    .padding(.bottom, MeetPRSpacing.point22)
    .background(Color.MeetPR.surfaceCard)
    .clipShape(
      .rect(
        topLeadingRadius: MeetPRRadius.modal,
        bottomLeadingRadius: 0,
        bottomTrailingRadius: 0,
        topTrailingRadius: MeetPRRadius.modal
      )
    )
    .overlay(alignment: .top) {
      Rectangle()
        .fill(Color.MeetPR.borderDefault)
        .frame(height: 1)
    }
    .padding(.top, allDayActions == nil ? 0 : MeetPRSpacing.minimumHitTarget + MeetPRSpacing.space1)
    .overlay(alignment: .topTrailing) {
      if allDayActions != nil {
        MeetPRNumberPadDismissButton(action: onCancel)
      }
    }
    .sensoryFeedback(.selection, trigger: feedbackTrigger)
  }
}

extension MeetPRNumberPad {
  private var allDayPad: some View {
    VStack(spacing: MeetPRSpacing.space3) {
      HStack {
        Text(contextText ?? fieldTitle)
          .font(.MeetPR.body(size: MeetPRFontMetrics.size12))
          .foregroundStyle(Color.MeetPR.textSecondary)
          .lineLimit(2)
        Spacer(minLength: MeetPRSpacing.space2)
        if let nextTitle {
          Button(action: commit) {
            Text(nextTitle)
              .font(.MeetPR.body(size: MeetPRFontMetrics.size12, weight: .semibold))
              .foregroundStyle(Color.MeetPR.goldText)
          }
          .disabled(textInput?.isValid == false)
        }
      }
      GeometryReader { proxy in
        let gap = MeetPRSpacing.space2
        let column = (proxy.size.width - gap * 3) / 4
        HStack(alignment: .top, spacing: gap) {
          VStack(spacing: gap) {
            ForEach(0..<3) { row in
              HStack(spacing: gap) {
                ForEach(1..<4) { number in keypadButton(String(row * 3 + number)) }
              }
            }
            HStack(spacing: gap) {
              keypadButton("0").frame(width: column * 2 + gap)
              keypadButton(".", isDisabled: field == .reps || field == .rir)
            }
          }
          .frame(width: column * 3 + gap * 2)
          VStack(spacing: gap) {
            deleteButton
            Button(action: onCancel) {
              Text(dismissTitle ?? DesignSystemStrings.done)
                .font(.MeetPR.body(size: MeetPRFontMetrics.size15, weight: .semibold))
                .foregroundStyle(Color.MeetPR.ctaFill)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                  LinearGradient(
                    colors: [Color.MeetPR.goldGradientStart, Color.MeetPR.goldGradientEnd],
                    startPoint: .top, endPoint: .bottom)
                )
                .clipShape(.rect(cornerRadius: MeetPRRadius.control))
            }
            .buttonStyle(PressScaleButtonStyle())
          }
          .frame(width: column)
        }
      }
      .frame(height: 232)
    }
  }

  private var header: some View {
    // dc: `padding:2px 4px 12px`; the unit hangs off the value at exactly 5pt.
    HStack(alignment: .lastTextBaseline, spacing: MeetPRSpacing.zero) {
      Text(textInput != nil ? (contextText ?? fieldTitle) : fieldTitle)
        .font(.MeetPR.mono(size: MeetPRFontMetrics.size12))
        .tracking(0.72)
        .foregroundStyle(Color.MeetPR.textMuted)
        .lineLimit(textInput == nil ? nil : 1)

      Spacer()

      Text(displayText)
        .font(.MeetPR.mono(size: MeetPRFontMetrics.size30, weight: .bold))
        .foregroundStyle(
          textInput == nil && text.isEmpty
            ? Color.MeetPR.textFaint : Color.MeetPR.textPrimary
        )
        .multilineTextAlignment(.trailing)
        .frame(minWidth: 80)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel(
          field == .weight
            ? DesignSystemStrings.weight
            : field == .reps ? DesignSystemStrings.reps : field == .rir ? "RIR" : "RPE"
        )
        .accessibilityValue(displayText)

      if let fieldUnit {
        Text(fieldUnit)
          .font(.MeetPR.mono(size: MeetPRFontMetrics.size13, weight: .bold))
          .foregroundStyle(Color.MeetPR.textMuted)
          .padding(.leading, MeetPRSpacing.point5)
      }
    }
    .padding(.top, MeetPRSpacing.point2)
    .padding(.horizontal, MeetPRSpacing.space1)
    .padding(.bottom, MeetPRSpacing.space3)
  }

  private var displayText: String {
    if let textInput { return textInput.text.isEmpty ? "—" : textInput.text }
    return inputValue.display(text)
  }

  private var fieldTitle: String {
    switch field {
    case .weight: DesignSystemStrings.enterWeight
    case .reps: DesignSystemStrings.enterReps
    case .rpe: "RPE"
    case .rir: "RIR"
    }
  }

  private var fieldUnit: String? {
    switch field {
    case .weight: unitOverride ?? "KG"
    case .reps: DesignSystemStrings.repsUnit
    case .rpe, .rir: nil
    }
  }

  private func keypadButton(_ character: String, isDisabled: Bool = false) -> some View {
    Button {
      append(character)
    } label: {
      Text(character)
        .font(.MeetPR.mono(size: MeetPRFontMetrics.size21, weight: .bold))
        .foregroundStyle(Color.MeetPR.textPrimary)
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .background(Color.MeetPR.surfaceKey)
        .clipShape(.rect(cornerRadius: MeetPRRadius.control))
    }
    .buttonStyle(PressScaleButtonStyle(isDisabled: isDisabled))
    .disabled(isDisabled)
    .opacity(isDisabled ? 0.25 : 1)
    .accessibilityLabel(character == "." ? DesignSystemStrings.decimalPoint : character)
  }

  private var deleteButton: some View {
    Button {
      if textInput != nil {
        textInput?.deleteLast()
        onTextChange?(textInput?.text ?? "")
        feedbackTrigger += 1
        return
      }
      guard !text.isEmpty else { return }
      text.removeLast()
      onTextChange?(text)
      feedbackTrigger += 1
    } label: {
      Text("⌫")
        .font(.MeetPR.mono(size: MeetPRFontMetrics.size19, weight: .bold))
        .foregroundStyle(Color.MeetPR.textPrimary)
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .background(Color.MeetPR.surfaceKey)
        .clipShape(.rect(cornerRadius: MeetPRRadius.control))
    }
    .buttonStyle(PressScaleButtonStyle())
    .accessibilityLabel(DesignSystemStrings.backspace)
  }

  private func append(_ character: String) {
    if textInput != nil {
      textInput?.append(character)
      onTextChange?(textInput?.text ?? "")
      feedbackTrigger += 1
      return
    }
    if character == "." {
      guard field != .reps, field != .rir, !text.isEmpty, !text.contains("."), text.count <= 4
      else {
        return
      }
      text.append(character)
    } else {
      let digitCount = text.filter(\.isNumber).count
      guard digitCount < (field == .rir ? 1 : field == .reps ? 3 : field == .rpe ? 2 : 5) else {
        return
      }
      text = text == "0" ? character : text + character
    }
    onTextChange?(text)
    feedbackTrigger += 1
  }

  private func cancel() {
    text = ""
    onCancel()
  }

  private func commit() {
    if let textInput, let onTextCommit {
      guard textInput.isValid else { return }
      onTextCommit(textInput.committedText)
      return
    }
    guard !text.isEmpty else {
      cancel()
      return
    }
    let value = resolvedValue
    text = ""
    onCommit(value)
  }

  private var resolvedValue: Double { inputValue.resolve(text) }
}
