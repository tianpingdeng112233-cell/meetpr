import DesignSystem
import SwiftUI

@available(iOS 17.0, macOS 14.0, *)
struct GlobalAuthHero: View {
  let title: String

  var body: some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.point18) {
      MeetPRMark(height: 23)

      VStack(alignment: .leading, spacing: 0) {
        Text(title)
          .font(.MeetPR.display(size: MeetPRFontMetrics.size44, weight: .extraBold))
          .tracking(-1.1)
          .lineSpacing(-5.6326)
          .foregroundStyle(Color.MeetPR.textPrimary)
          .fixedSize(horizontal: false, vertical: true)

        Rectangle()
          .fill(Color.MeetPR.gold500)
          .frame(width: 44, height: MeetPRSpacing.point3)
          .clipShape(.rect(cornerRadius: MeetPRSpacing.point2))
          .padding(.top, MeetPRSpacing.space4)
      }
    }
  }
}

@available(iOS 17.0, macOS 14.0, *)
struct GlobalEmailField: View {
  private let label: String
  private let placeholder: String
  private let errorMessage: String?
  private let usesEmailTypography: Bool
  private let isLogin: Bool
  private let invalid: Bool

  @Binding private var text: String
  @FocusState private var isFocused: Bool

  init(
    _ label: String,
    text: Binding<String>,
    placeholder: String,
    errorMessage: String? = nil,
    usesEmailTypography: Bool = false,
    isLogin: Bool = false,
    invalid: Bool = false
  ) {
    self.label = label
    _text = text
    self.placeholder = placeholder
    self.errorMessage = errorMessage
    self.usesEmailTypography = usesEmailTypography
    self.isLogin = isLogin
    self.invalid = invalid
  }

  var body: some View {
    VStack(alignment: .leading, spacing: MeetPRSpacing.point6) {
      VStack(alignment: .leading, spacing: isLogin ? 16 : MeetPRSpacing.point5) {
        Text(label)
          .font(
            usesEmailTypography
              ? .MeetPR.body(size: MeetPRFontMetrics.size12, weight: .semibold)
              : .MeetPR.mono(size: 9.5, weight: .bold)
          )
          .tracking(usesEmailTypography ? 0 : 1.33)
          .foregroundStyle(labelColor)

        TextField(
          "",
          text: $text,
          prompt: Text(placeholder).foregroundStyle(Color.MeetPR.textDisabled)
        )
        .font(.MeetPR.body(size: MeetPRFontMetrics.size16, weight: .semibold))
        .foregroundStyle(Color.MeetPR.textPrimary)
        .tint(Color.MeetPR.gold500)
        .globalEmailInputTraits()
        .focused($isFocused)
        #if os(iOS)
          .keyboardType(.emailAddress)
          .textContentType(.emailAddress)
        #endif
        .accessibilityLabel(label)
      }
      .padding(.horizontal, isLogin ? MeetPRSpacing.space4 : MeetPRSpacing.point14)
      .padding(.vertical, MeetPRSpacing.space3)
      .frame(minHeight: isLogin ? 96 : nil)
      .background(Color.MeetPR.surfaceCard)
      .clipShape(.rect(cornerRadius: MeetPRRadius.point14))
      .shadow(
        color: Color.MeetPR.cardShadow.opacity(2.0 / 3.0),
        radius: MeetPRSpacing.point5,
        y: MeetPRSpacing.point2
      )
      .overlay {
        RoundedRectangle(cornerRadius: MeetPRRadius.point14)
          .stroke(borderColor, lineWidth: MeetPRSpacing.point1)
      }

      if let errorMessage {
        Text(errorMessage)
          .font(Font.MeetPR.footnote)
          .foregroundStyle(Color.MeetPR.danger)
      }
    }
  }

  private var labelColor: Color {
    if invalid || errorMessage != nil {
      Color.MeetPR.danger
    } else if isFocused {
      Color.MeetPR.goldText
    } else {
      Color.MeetPR.textMuted
    }
  }

  private var borderColor: Color {
    if invalid || errorMessage != nil {
      Color.MeetPR.danger.opacity(0.5)
    } else if isFocused {
      Color.MeetPR.gold500
    } else {
      Color.MeetPR.borderSubtle
    }
  }
}

extension View {
  @ViewBuilder
  fileprivate func globalEmailInputTraits() -> some View {
    #if os(iOS)
      textInputAutocapitalization(.never)
        .autocorrectionDisabled()
    #else
      self
    #endif
  }

  @ViewBuilder
  func globalInlineNavigationTitle() -> some View {
    #if os(iOS)
      navigationBarTitleDisplayMode(.inline)
    #else
      self
    #endif
  }
}

@available(iOS 17.0, macOS 14.0, *)
struct GlobalAuthButton: View {
  @Environment(\.colorScheme) private var colorScheme
  let title: String
  let isLoading: Bool
  let isDisabled: Bool
  var isLogin = false
  let action: () -> Void

  private struct LoginColors {
    let background: Color
    let ink: Color

    static let light = Self(background: rgb(227, 181, 124), ink: rgb(74, 46, 12))
    static let lightDisabled = Self(background: rgb(239, 217, 189), ink: rgb(160, 134, 103))
    static let dark = Self(background: rgb(138, 90, 34), ink: rgb(255, 244, 230))
    static let darkDisabled = Self(background: rgb(74, 48, 24), ink: rgb(143, 116, 88))

    private static func rgb(_ red: Double, _ green: Double, _ blue: Double) -> Color {
      Color(red: red / 255, green: green / 255, blue: blue / 255)
    }
  }

  private var loginColors: LoginColors? {
    guard isLogin else { return nil }
    let dimmed = isDisabled && !isLoading
    if colorScheme == .dark {
      return dimmed ? .darkDisabled : .dark
    }
    return dimmed ? .lightDisabled : .light
  }

  var body: some View {
    let colors = loginColors
    let ink = colors?.ink ?? Color.MeetPR.inkOnGold
    let defaultBackground = isDisabled ? Color.MeetPR.surfaceRaised : Color.MeetPR.gold500
    Button(action: action) {
      HStack(spacing: MeetPRSpacing.space2) {
        if isLoading {
          ProgressView()
            .tint(ink)
        } else {
          Text(title)
            .font(.MeetPR.body(size: MeetPRFontMetrics.size16, weight: .bold))
            .tracking(0.32)
          if !isLogin {
            Image(systemName: "arrow.right")
              .font(.system(size: MeetPRFontMetrics.size16, weight: .bold))
          }
        }
      }
      .foregroundStyle(isDisabled && !isLogin ? Color.MeetPR.textDisabled : ink)
      .frame(maxWidth: .infinity)
      .frame(minHeight: isLogin ? MeetPRSpacing.point52 : 54)
      .background(colors?.background ?? defaultBackground)
      .clipShape(.rect(cornerRadius: MeetPRRadius.point14))
      .shadow(
        color: isDisabled ? .clear : Color.MeetPR.gold500.opacity(0.22),
        radius: MeetPRSpacing.point9,
        y: MeetPRSpacing.point6
      )
    }
    .disabled(isDisabled)
  }
}

@available(iOS 17.0, macOS 14.0, *)
struct GlobalAuthToast: View {
  let message: String
  let color: Color

  init(message: String, color: Color = Color.MeetPR.danger) {
    self.message = message
    self.color = color
  }

  var body: some View {
    Text(message)
      .font(Font.MeetPR.footnote)
      .foregroundStyle(color)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}

@available(iOS 17.0, macOS 14.0, *)
struct GlobalAuthBackground: View {
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let dark = colorScheme == .dark
    let gold = Color(red: 217 / 255, green: 119 / 255, blue: 6 / 255)
    LinearGradient(
      stops: [
        .init(color: gold.opacity(dark ? 0.32 : 0.20), location: 0),
        .init(color: gold.opacity(dark ? 0.14 : 0.09), location: 0.45),
        .init(color: gold.opacity(0), location: 1),
      ],
      startPoint: .top,
      endPoint: .bottom
    )
    .background(Color.MeetPR.bgBase)
    .ignoresSafeArea()
    .allowsHitTesting(false)
  }
}
