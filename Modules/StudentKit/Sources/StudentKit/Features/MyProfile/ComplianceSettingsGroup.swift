import DesignSystem
import Networking
import SwiftUI

enum ComplianceStrings {
  static func text(_ key: String) -> String {
    Bundle.module.localizedString(forKey: "student.compliance.\(key)", value: nil, table: nil)
  }

  static var version: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
  }
}

struct ComplianceSettingsGroup: View {
  let canLogOut: Bool
  let onWithdrawConsent: (@MainActor () async -> Void)?
  var buildTrack = BuildConfig.buildTrack

  var body: some View {
    ProfileSettingsHeading(text: ComplianceStrings.text("group"))
    ComplianceSettingsRows(
      onWithdrawConsent: buildTrack == .china && canLogOut ? onWithdrawConsent : nil
    ).inAppWebLinks()
  }
}

private enum ComplianceEntry: String, CaseIterable {
  case help, terms, privacy, permissions, about
}

private struct ComplianceSettingsRows: View {
  let onWithdrawConsent: (@MainActor () async -> Void)?
  @Environment(SelfTrainStore.self) private var selfTrain: SelfTrainStore?
  @Environment(StudentSetSyncSession.self) private var setSync: StudentSetSyncSession?
  @Environment(\.openURL) private var openURL
  @State private var destination: ComplianceEntry?
  @State private var confirmsWithdrawal = false

  var body: some View {
    MyProfileGroupCard {
      ForEach(ComplianceEntry.allCases, id: \.self) { entry in
        if entry != .help { MyProfileDivider() }
        Button {
          switch entry {
          case .terms: openURL(LegalLinks.terms(for: BuildConfig.buildTrack))
          case .privacy: openURL(LegalLinks.privacy(for: BuildConfig.buildTrack))
          default: destination = entry
          }
        } label: {
          ComplianceRow(
            title: ComplianceStrings.text(entry.rawValue),
            value: entry == .about ? ComplianceStrings.version : nil)
        }
        .accessibilityIdentifier("compliance.\(entry.rawValue)")
        if entry == .privacy, let onWithdrawConsent {
          MyProfileDivider()
          PrivacyWithdrawalRow(isPresented: $confirmsWithdrawal) {
            Task {
              if let selfTrain {
                await selfTrain.requestExit(session: setSync, perform: onWithdrawConsent)
              } else if let setSync {
                await setSync.requestLogout(perform: onWithdrawConsent)
              } else {
                await onWithdrawConsent()
              }
            }
          }
        }
      }
    }
    .navigationDestination(item: $destination) { entry in
      switch entry {
      case .help: ComplianceHelpView()
      case .permissions: SystemPermissionsView()
      case .about: ComplianceAboutView()
      case .terms, .privacy: EmptyView()
      }
    }
  }
}

struct PrivacyWithdrawalRow: View {
  @Binding var isPresented: Bool
  let onConfirm: @MainActor () -> Void

  var body: some View {
    let title = ComplianceStrings.text("withdrawConsent")
    Button {
      isPresented = true
    } label: {
      ComplianceRow(title: title)
    }
    .accessibilityIdentifier("compliance.withdrawConsent")
    .alert(title, isPresented: $isPresented) {
      Button(StudentStrings.localized(.addedCancel), role: .cancel) {}
      Button(ComplianceStrings.text("withdrawConsent.confirm"), role: .destructive) {
        onConfirm()
      }
    } message: {
      Text(ComplianceStrings.text("withdrawConsent.message"))
    }
  }
}

struct ComplianceRow: View {
  let title: String
  var subtitle: String?
  var value: String?
  var valueColor: Color = Color.MeetPR.textMuted
  var showsChevron = true

  var body: some View {
    HStack(spacing: MeetPRSpacing.space2) {
      VStack(alignment: .leading, spacing: MeetPRSpacing.space1) {
        Text(title).font(.MeetPR.body(size: MeetPRFontMetrics.size15, weight: .semibold))
        if let subtitle {
          Text(subtitle).font(.subheadline).foregroundStyle(Color.MeetPR.textMuted)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      Spacer()
      if let value { Text(value).font(.subheadline).foregroundStyle(valueColor) }
      if showsChevron {
        Image(systemName: "chevron.right").font(.subheadline.bold()).foregroundStyle(
          Color.MeetPR.textDim
        )
        .accessibilityHidden(true)
      }
    }
    .foregroundStyle(Color.MeetPR.textSecondary)
    .padding(.horizontal, MeetPRSpacing.space4)
    .padding(.vertical, MeetPRSpacing.point15)
    .frame(minHeight: MeetPRSpacing.point52)
    .contentShape(.rect)
    .accessibilityElement(children: .combine)
  }
}

struct ComplianceHelpView: View {
  @Environment(SelfTrainStore.self) private var selfTrain: SelfTrainStore?
  @State private var showReceipt = false

  static func topics(for selfTrain: SelfTrainStore?) -> [String] {
    let common = ["phone", "data"]
    // Training alone has no coach to connect with, and its videos never leave Photos.
    return selfTrain?.ledger.mode == .independent ? common : ["bind", "video"] + common
  }

  var body: some View {
    let topics = Self.topics(for: selfTrain)
    ProfilePage(title: ComplianceStrings.text("help")) {
      ProfileSettingsHeading(text: ComplianceStrings.text("faq"))
      MyProfileGroupCard {
        ForEach(topics, id: \.self) { topic in
          if topic != topics.first { MyProfileDivider() }
          ComplianceRow(
            title: ComplianceStrings.text("faq.\(topic).question"),
            subtitle: ComplianceStrings.text("faq.\(topic).answer"), showsChevron: false)
        }
      }
      ProfileSettingsHeading(text: ComplianceStrings.text("contact"))
      MyProfileGroupCard {
        NavigationLink {
          FeedbackFormView { showReceipt = true }
        } label: {
          ComplianceRow(title: ComplianceStrings.text("feedback"))
        }
      }
    }
    .overlay(alignment: .bottom) {
      if showReceipt {
        Text(ComplianceStrings.text("sent")).padding().background(.regularMaterial, in: .capsule)
          .task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { showReceipt = false }
          }
      }
    }
  }
}

private struct ComplianceAboutView: View {
  var body: some View {
    ProfilePage(title: ComplianceStrings.text("about")) {
      VStack(spacing: MeetPRSpacing.space2) {
        MeetPRMark(height: MeetPRSpacing.point32)
        Text(ComplianceStrings.text("version") + " " + ComplianceStrings.version)
          .font(.subheadline).foregroundStyle(Color.MeetPR.textMuted)
      }.frame(maxWidth: .infinity).padding(.vertical)
      MyProfileGroupCard {
        ComplianceRow(
          title: ComplianceStrings.text("developer"), subtitle: ComplianceStrings.text("company"),
          showsChevron: false)
        if BuildConfig.buildTrack == .china, let filing = URL(string: "https://beian.miit.gov.cn/")
        {
          MyProfileDivider()
          Link(destination: filing) {
            ComplianceRow(title: ComplianceStrings.text("filing"), subtitle: "浙ICP备2026105140号-2A")
          }
        }
      }.inAppWebLinks()
    }
  }
}

private struct SystemPermissionsView: View {
  #if os(iOS)
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var allowed: Set<AppPermission> = []
  #endif

  var body: some View {
    ProfilePage(title: ComplianceStrings.text("permissions")) {
      #if os(iOS)
        MyProfileGroupCard {
          ForEach(AppPermission.settingsCases, id: \.self) { permission in
            if permission != .camera { MyProfileDivider() }
            Button {
              if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            } label: {
              ComplianceRow(
                title: ComplianceStrings.text(permission.rawValue),
                subtitle: ComplianceStrings.text("\(permission.rawValue).purpose"),
                value: ComplianceStrings.text(
                  allowed.contains(permission) ? "allowed" : "unallowed"),
                valueColor: allowed.contains(permission) ? .green : Color.MeetPR.textMuted)
            }
          }
        }
        .task(id: phase) {
          guard phase == .active else { return }
          var refreshed: Set<AppPermission> = []
          for permission in AppPermission.settingsCases where await permission.state == .allowed {
            refreshed.insert(permission)
          }
          if !Task.isCancelled { allowed = refreshed }
        }
      #endif
    }
  }
}
