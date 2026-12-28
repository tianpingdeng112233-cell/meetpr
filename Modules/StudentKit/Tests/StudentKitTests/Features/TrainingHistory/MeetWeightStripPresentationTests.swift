import CoreModels
import Foundation
import Testing

@testable import StudentKit

@Test func meetWeightStripUsesLocalTodayAndIgnoresPastMeets() throws {
  let now = try Date("2026-11-10T22:30:00Z", strategy: .iso8601)
  let zone = try #require(TimeZone(secondsFromGMT: 8 * 3600))
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = zone
  let profile = OnboardingProfile(
    userId: UUID(), isCompeting: true, competitionDate: "2026-11-11",
    createdAt: now, updatedAt: now)
  let record = BodyWeightRecord(recordedOn: "2026-11-11", weightKg: Decimal(string: "77.4") ?? 0)
  let model = MeetWeightStripPresentation(
    profile: profile, records: [record], settingOn: false, now: now, calendar: calendar)
  #expect(model.isVisible)
  #expect(model.competitionDays == 0)
  #expect(model.todayWeightKg == record.weightKg)
  let tomorrow = now.addingTimeInterval(86400)
  #expect(
    !MeetWeightStripPresentation(
      profile: profile, records: [record], settingOn: false, now: tomorrow, calendar: calendar
    ).isVisible)
  let weightOnly = MeetWeightStripPresentation(
    profile: nil, records: [record], settingOn: true, now: now, calendar: calendar)
  #expect(weightOnly.isVisible)
  #expect(weightOnly.competitionDays == nil)
  #expect(weightOnly.todayWeightKg == record.weightKg)
  #expect(
    !MeetWeightStripPresentation(
      profile: nil, records: [], settingOn: false, now: now, calendar: calendar
    ).isVisible)
}

@Test func meetStripCopyUsesGenericMeetAndTodayInAllLanguages() throws {
  let now = try Date("2026-11-10T12:00:00Z", strategy: .iso8601)
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
  let cases = [
    ("2026-11-13", studentCopy("距比赛 3 天", traditional: "距比賽 3 天", english: "3 days until meet")),
    ("2026-11-10", studentCopy("今天比赛", traditional: "今天比賽", english: "Meet day")),
  ]
  for (date, expected) in cases {
    let profile = OnboardingProfile(
      userId: UUID(), isCompeting: true, competitionDate: date,
      createdAt: now, updatedAt: now)
    let model = MeetWeightStripPresentation(
      profile: profile, records: [], settingOn: false, now: now, calendar: calendar)
    #expect(model.competitionText(locale: studentTestLocale) == expected)
  }
}

@Test func meetCountdownFollowsCompetitionEventUntilMeetDay() throws {
  let now = try Date("2026-11-10T12:00:00Z", strategy: .iso8601)
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
  func strip(_ event: MeetEvent?, days: Int = 3) -> MeetWeightStripPresentation {
    let profile = OnboardingProfile(
      userId: UUID(), isCompeting: true, competitionDate: days == 0 ? "2026-11-10" : "2026-11-13",
      competitionEvent: event, createdAt: now, updatedAt: now)
    return MeetWeightStripPresentation(
      profile: profile, records: [], settingOn: false, now: now, calendar: calendar)
  }
  #expect(strip(nil).competitionText() == strip(.threeLift).competitionText())
  #expect(strip(.bench, days: 0).competitionText() == strip(nil, days: 0).competitionText())
  #expect(
    strip(.bench).competitionText(locale: studentTestLocale)
      == studentCopy("距卧推赛 3 天", traditional: "距臥推賽 3 天", english: "Bench meet in 3 days"))
  #expect(
    strip(.deadlift).competitionText(locale: studentTestLocale)
      == studentCopy("距硬拉赛 3 天", traditional: "距硬舉賽 3 天", english: "Deadlift meet in 3 days"))
}
