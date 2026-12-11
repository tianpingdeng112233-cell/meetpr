import CoreModels
import Foundation
import Testing

@testable import StudentKit

@Suite("StudentKit localization")
struct StudentStringsTests {
  private let chinese = Locale(identifier: "zh-Hans")
  private let english = Locale(identifier: "en")

  @Test("Load type templates and rendered set numbers preserve their copy")
  func loadTypeSetNumberReplacement() throws {
    let templates = [
      ("zh-Hans", "第 {0} 组", "第 {0} 组还没填重量——自选重量的组要填实际用的重量才能完成。"),
      ("zh-Hant", "第 {0} 組", "第 {0} 組還沒填重量——自選重量的組要填實際用的重量才能完成。"),
      (
        "en", "Set {0}",
        "Set {0} has no weight yet—enter the actual weight to complete a free weight set."
      ),
    ]
    for (language, set, missingWeight) in templates {
      let bundle = try studentLanguageBundle(language)
      #expect(bundle.localizedString(forKey: "student.loadType.set", value: nil, table: nil) == set)
      #expect(
        bundle.localizedString(forKey: "student.loadType.missingWeight", value: nil, table: nil)
          == missingWeight)
    }
    #expect(
      StudentStrings.replacing(.loadTypeSet, values: ["2"], locale: studentTestLocale)
        == studentCopy("第 2 组", traditional: "第 2 組", english: "Set 2"))
    #expect(
      StudentStrings.replacing(.loadTypeMissingWeight, values: ["2"], locale: studentTestLocale)
        == studentCopy(
          "第 2 组还没填重量——自选重量的组要填实际用的重量才能完成。", traditional: "第 2 組還沒填重量——自選重量的組要填實際用的重量才能完成。",
          english: "Set 2 has no weight yet—enter the actual weight to complete a free weight set.")
    )
  }

  @Test("Load type catalog values never use printf placeholders")
  func loadTypeCatalogPlaceholderGuard() throws {
    let catalogURL = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appending(path: "Sources/StudentKit/Resources/Localizable.xcstrings")
    let root = try #require(
      JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL)) as? [String: Any])
    let strings = try #require(root["strings"] as? [String: Any])
    let entries = strings.filter { $0.key.hasPrefix("student.loadType.") }
    #expect(!entries.isEmpty)
    for (key, entry) in entries {
      let values = catalogValues(in: entry)
      #expect(!values.isEmpty, "Missing localized values for \(key)")
      for value in values {
        #expect(!value.contains("%@"), "\(key): \(value)")
      }
    }
  }

  private func catalogValues(in node: Any) -> [String] {
    guard let object = node as? [String: Any] else { return [] }
    if let value = object["value"] as? String { return [value] }
    return object.values.flatMap { catalogValues(in: $0) }
  }

  @Test(arguments: [("zh-Hans", "没传上"), ("zh-Hant", "沒傳上"), ("en", "Not uploaded")])
  func actionableVideoFailureCopy(language: String, expected: String) {
    let locale = Locale(identifier: language)
    for key: StudentStrings.Key in [.todayWorkoutView004, .setVideoUploadIndicator003] {
      #expect(StudentStrings.fixtureName(key, locale: locale) == expected)
    }
  }

  @Test(arguments: [
    ("zh-Hans", "训练视频没传上", "条视频没传上"),
    ("zh-Hant", "訓練影片沒傳上", "條影片沒傳上"),
    ("en", "Training video not uploaded", "not uploaded"),
  ])
  func videoFailureNoticeAndBanner(language: String, title: String, bannerSuffix: String) {
    let locale = Locale(identifier: language)
    #expect(StudentStrings.fixtureName(.uploadFailureNotifier001, locale: locale) == title)
    for count in ["1", "2"] {
      let template = StudentStrings.fixtureName(.videoFailureBanner, locale: locale)
      #expect(template == "{0} \(bannerSuffix)")
      let banner = StudentStrings.replacing(
        .videoFailureBanner, values: [count], locale: studentTestLocale)
      #expect(
        banner == count + studentCopy(" 条视频没传上", traditional: " 條影片沒傳上", english: " not uploaded"))
    }
  }

  @Test("Critical Chinese copy remains byte-identical")
  func criticalChineseCopy() {
    #expect(
      StudentStrings.fixtureName(.bindEnterCodeSubviews001, locale: chinese)
        == "输入教练邀请码"
    )
    #expect(
      StudentStrings.fixtureName(.todayWorkoutScreen017, locale: chinese)
        == "今日训练"
    )
    #expect(
      StudentStrings.fixtureName(.readinessCheckinSheet006, locale: chinese)
        == "今天状态如何？"
    )
    #expect(
      StudentStrings.fixtureName(.trainingHistoryView024, locale: chinese)
        == "训练历史"
    )
    #expect(
      StudentStrings.fixtureName(.cameraRecorderView013, locale: chinese)
        == "保存到相册失败，视频仍会继续上传"
    )
  }

  @Test("Workout and evaluation templates preserve their values in the interface language")
  func dynamicChineseCopy() {
    #expect(
      StudentStrings.replacing(.dayCompletionBanner001, values: ["3"], locale: studentTestLocale)
        == studentCopy(
          "今日训练完成 · 3 组", traditional: "今日訓練完成 · 3 組", english: "Today's workout completed · 3 sets"
        )
    )
    #expect(
      StudentStrings.replacing(
        .evaluationPeriodViewModel001, values: ["4", "13"], locale: studentTestLocale)
        == studentCopy(
          "评估期还剩: 4 天 13 小时", traditional: "評估期還剩: 4 天 13 小時",
          english: "Assessment remaining: 4d 13h")
    )
    #expect(
      StudentStrings.replacing(.todayWorkoutTypes011, values: ["200"], locale: studentTestLocale)
        == studentCopy(
          "按登记 1RM 200 kg 换算 · 改动后按你填的为准", traditional: "按登記 1RM 200 kg 換算 · 改動後按你填的為準",
          english: "Calculated from registered 1RM 200 kg · Your entry overrides this")
    )
    #expect(
      StudentStrings.replacing(.todayWorkoutTypes012, values: ["196"], locale: studentTestLocale)
        == studentCopy(
          "按当前 e1RM 196 kg 换算 · 改动后按你填的为准", traditional: "按當前 e1RM 196 kg 換算 · 改動後按你填的為準",
          english: "Calculated from current e1RM 196 kg · Your entry overrides this")
    )
    #expect(
      StudentStrings.replacing(.todayWorkoutTypes013, values: ["150"], locale: studentTestLocale)
        == studentCopy(
          "按当日顶组 150 kg 换算 · 改动后按你填的为准", traditional: "按當日頂組 150 kg 換算 · 改動後按你填的為準",
          english: "Calculated from today's top set 150 kg · Your entry overrides this")
    )
    #expect(
      StudentStrings.fixtureName(.todayWorkoutTypes010, locale: chinese)
        == "先完成顶组，退让组会自动算好"
    )
  }

  @Test("Critical English copy is available")
  func criticalEnglishCopy() {
    #expect(
      StudentStrings.fixtureName(.bindEnterCodeSubviews001, locale: english)
        == "Enter coach invite code"
    )
    #expect(
      StudentStrings.fixtureName(.todayWorkoutScreen017, locale: english)
        == "Today's workout"
    )
    #expect(
      StudentStrings.fixtureName(.readinessCheckinSheet006, locale: english)
        == "How do you feel today?"
    )
    #expect(
      StudentStrings.fixtureName(.trainingHistoryView024, locale: english)
        == "Training history"
    )
    #expect(
      StudentStrings.replacing(.dayDetailView001, values: ["2"], locale: studentTestLocale)
        == studentCopy("第 2 组", traditional: "第 2 組", english: "Set 2")
    )
    #expect(
      StudentStrings.replacing(.todayWorkoutTypes013, values: ["200"], locale: studentTestLocale)
        == studentCopy(
          "按当日顶组 200 kg 换算 · 改动后按你填的为准", traditional: "按當日頂組 200 kg 換算 · 改動後按你填的為準",
          english: "Calculated from today's top set 200 kg · Your entry overrides this")
    )
    #expect(
      StudentStrings.fixtureName(.todayWorkoutTypes008, locale: english)
        == "Coach prescribed a percentage, but this exercise has no reference 1RM"
    )
  }

}

extension StudentStringsTests {
  @Test("List punctuation follows locale without changing Chinese output")
  func localizedListPunctuation() {
    let values = ["深蹲", "卧推"]
    #expect(StudentStrings.listSeparated(values, locale: chinese) == "深蹲、卧推")
    #expect(StudentStrings.listSeparated(["Squat", "Bench"], locale: english) == "Squat, Bench")
    #expect(StudentStrings.commaSeparated(values, locale: chinese) == "深蹲，卧推")
    #expect(StudentStrings.commaSeparated(["Squat", "Bench"], locale: english) == "Squat, Bench")
  }

  @Test("English count copy selects singular and plural catalog entries")
  func englishCountCopy() throws {
    try checkEnglishTemplates([
      ("student.dayCompletionBanner.copy001", "Today's workout completed · {0} sets"),
      ("student.dayCompletionBanner.copy001.one", "Today's workout completed · {0} set"),
      ("student.feedbackVideoPresentation.copy002", "{0} kg × {1} reps"),
      ("student.feedbackVideoPresentation.copy002.one", "{0} kg × {1} rep"),
    ])
    #expect(
      StudentStrings.replacing(.dayCompletionBanner001, values: ["1"], locale: studentTestLocale)
        == studentCopy(
          "今日训练完成 · 1 组", traditional: "今日訓練完成 · 1 組", english: "Today's workout completed · 1 set")
    )
    #expect(
      StudentStrings.replacing(.dayCompletionBanner001, values: ["2"], locale: studentTestLocale)
        == studentCopy(
          "今日训练完成 · 2 组", traditional: "今日訓練完成 · 2 組", english: "Today's workout completed · 2 sets"
        )
    )
    #expect(
      StudentStrings.replacing(
        .feedbackVideoPresentation002, values: ["120", "1"], locale: studentTestLocale)
        == studentCopy("120kg×1次", traditional: "120kg×1下", english: "120 kg × 1 rep")
    )
  }

  @Test("English count copy uses the designated placeholder")
  func englishCountCopyPlaceholder() throws {
    try checkEnglishTemplates([
      (
        "student.step4EnvironmentSection.copy006", "{0} days/week selected — Select at least 2 days"
      ),
      (
        "student.step4EnvironmentSection.copy006.one",
        "{0} day/week selected — Select at least 2 days"
      ),
      ("student.historyEntriesView.copy004", "{0}/{1} sets"),
      ("student.historyEntriesView.copy004.one", "{0}/{1} set"),
      ("student.dashboardPrimaryAction.copy007", "W1–W{0} · {1} sessions total"),
      ("student.dashboardPrimaryAction.copy007.one", "W1–W{0} · {1} session total"),
    ])
    #expect(
      StudentStrings.replacing(
        .step4EnvironmentSection006, values: ["1"], locale: studentTestLocale)
        == studentCopy(
          "已选 1 天/周 — 至少选 2 天", traditional: "已選 1 天/週 — 至少選 2 天",
          english: "1 day/week selected — Select at least 2 days")
    )
    #expect(
      StudentStrings.replacing(
        .historyEntriesView004, values: ["0", "1"], locale: studentTestLocale)
        == studentCopy("0/1 组", traditional: "0/1 組", english: "0/1 set")
    )
    #expect(
      StudentStrings.replacing(
        .dashboardPrimaryAction007, values: ["1", "1"], locale: studentTestLocale)
        == studentCopy(
          "W1 – W1 · 共 1 节", traditional: "W1 – W1 · 共 1 節", english: "W1–W1 · 1 session total")
    )
  }

  private func checkEnglishTemplates(_ entries: [(String, String)]) throws {
    let english = try studentLanguageBundle("en")
    for (key, expected) in entries {
      #expect(english.localizedString(forKey: key, value: nil, table: nil) == expected)
    }
  }

  @Test("Catalog exercise names use nameEn only for English display")
  func catalogExerciseNames() {
    let exercise = Exercise(
      id: UUID(),
      name: "暂停深蹲",
      nameEn: "Pause Squat",
      exerciseType: .mainLiftVariation,
      mainLiftFamily: .squat,
      isCompetitionLift: false,
      muscleGroups: [.quad],
      equipment: [.barbell],
      createdAt: Date(timeIntervalSince1970: 0)
    )

    #expect(StudentExerciseName.display(exercise, locale: chinese) == "暂停深蹲")
    #expect(StudentExerciseName.display(exercise, locale: english) == "Pause Squat")

    let video = CoachFeedbackVideo(
      id: UUID(),
      exerciseName: "暂停深蹲",
      exerciseNameEn: "Pause Squat"
    )
    #expect(StudentExerciseName.display(video, locale: chinese) == "暂停深蹲")
    #expect(StudentExerciseName.display(video, locale: english) == "Pause Squat")
  }
}
