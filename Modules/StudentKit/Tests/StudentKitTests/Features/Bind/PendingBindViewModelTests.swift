import Analytics
import Foundation
import RepositoryContracts
import Testing

@testable import StudentKit

@Test func spec095PendingSubtitleHandlesEmptyNamedAndCoachNamesInAllLocales() {
  let locale = studentTestLocale
  let empty = studentCopy(
    "等待教练接收", traditional: "等待教練接收", english: "Waiting for your coach to accept")
  for name: String? in [nil, "", "  \n "] {
    #expect(PendingBindViewModel.waitingSubtitle(coachDisplayName: name, locale: locale) == empty)
  }
  let names = [
    (
      "王磊",
      studentCopy(
        "等待教练 王磊 接收", traditional: "等待教練 王磊 接收", english: "Waiting for coach 王磊 to accept")
    ),
    ("王教练", studentCopy("等待王教练接收", traditional: "等待王教练接收", english: "Waiting for 王教练 to accept")),
    ("王教練", studentCopy("等待王教練接收", traditional: "等待王教練接收", english: "Waiting for 王教練 to accept")),
    (
      "Coach Wang",
      studentCopy(
        "等待教练 Coach Wang 接收", traditional: "等待教練 Coach Wang 接收",
        english: "Waiting for Coach Wang to accept"
      )
    ),
  ]
  for (name, expected) in names {
    #expect(
      PendingBindViewModel.waitingSubtitle(coachDisplayName: name, locale: locale) == expected)
  }
  #expect(
    StudentStrings.localized(.pendingBindView011, locale: locale)
      == studentCopy("基础资料", traditional: "基礎資料", english: "Basic profile"))
}

// MARK: - Cancel outcomes (spec 031 §7 / risk 4)

@MainActor
@Test func cancelSuccessReportsCancelled() async {
  let repo = ScriptedBindRepository(cancel: [nil])
  let viewModel = PendingBindViewModel(bind: repo)
  let requestId = BindFixtures.request(status: .pending).id

  let outcome = await viewModel.cancel(requestId: requestId)

  #expect(outcome == .cancelled)
  #expect(repo.cancelledIds == [requestId])
  #expect(viewModel.cancelError == nil)
}

@MainActor
@Test func cancelRacingAcceptanceConvergesSilently() async {
  // Coach accepted while the student tapped cancel: 409 NOT_PENDING must not
  // surface as an error — the gate reloads and lands on .bound.
  let repo = ScriptedBindRepository(cancel: [BindRequestError.notPending])
  let viewModel = PendingBindViewModel(bind: repo)

  let outcome = await viewModel.cancel(requestId: UUID())

  #expect(outcome == .alreadyResponded)
  #expect(viewModel.cancelError == nil)
}

@MainActor
@Test func cancelTransportFailureShowsInlineError() async {
  let repo = ScriptedBindRepository(cancel: [TransportFailure()])
  let viewModel = PendingBindViewModel(bind: repo)

  let outcome = await viewModel.cancel(requestId: UUID())

  #expect(outcome == nil)
  #expect(viewModel.cancelError != nil)
}

// MARK: - Waiting duration formatting

@Test func waitingDescriptionFormatsMinutesHoursDays() {
  let start = BindFixtures.referenceDate

  #expect(
    PendingBindViewModel.waitingDescription(
      since: start, now: start.addingTimeInterval(40))
      == studentCopy("0 分钟", traditional: "0 分鐘", english: "0 minutes"))
  #expect(
    PendingBindViewModel.waitingDescription(
      since: start, now: start.addingTimeInterval(14 * 60))
      == studentCopy("14 分钟", traditional: "14 分鐘", english: "14 minutes"))
  #expect(
    PendingBindViewModel.waitingDescription(
      since: start, now: start.addingTimeInterval(2 * 3600 + 14 * 60))
      == studentCopy("2 小时 14 分", traditional: "2 小時 14 分", english: "2h 14m"))
  #expect(
    PendingBindViewModel.waitingDescription(
      since: start, now: start.addingTimeInterval(3 * 86_400 + 5 * 3600))
      == studentCopy("3 天 5 小时", traditional: "3 天 5 小時", english: "3d 5h"))
}

@Test func waitingDescriptionClampsClockSkewToZero() {
  let start = BindFixtures.referenceDate
  #expect(
    PendingBindViewModel.waitingDescription(
      since: start, now: start.addingTimeInterval(-300))
      == studentCopy("0 分钟", traditional: "0 分鐘", english: "0 minutes"))
}

@MainActor
@Test(arguments: [true, false])
func welcomePermissionTracksSourceAndStaysOnScreen(allowed: Bool) async {
  var undecided = true
  var events: [(AnalyticsEvent, [String: AnalyticsValue])] = []
  let model = BindWelcomeViewModel(
    permission: .init(
      canRequest: { undecided },
      request: {
        undecided = false
        return allowed
      }),
    track: { events.append(($0, $1)) })
  await model.refreshPermission()
  #expect(model.canRequestPermission)
  await model.requestPermission()
  #expect(!model.canRequestPermission)
  #expect(!model.isRequesting)
  #expect(events.count == 2)
  #expect(events[0].0 == .notificationPermissionAction)
  #expect(events[0].1 == ["source": .enumCase("welcome"), "stage": .enumCase("clicked")])
  #expect(
    events[1].1 == [
      "source": .enumCase("welcome"), "stage": .enumCase("resolved"),
      "result": .enumCase(allowed ? "allowed" : "denied"),
    ])
}
