# iOS 训练页底栏遮挡「加动作」

2026-12-25 · T1 / P1 · 目标 1.0 (55) · 基线 `release/1.0` @ `0a39010c`

## 现象与原因

派卡方在 1.0 (54)、iPhone 17e、iOS 27.2 上复现。训练日未完成时，展开动作后内容接近一屏，末尾的「加动作」被「完成今日训练」盖住，无法上滑露出。

外层的 `safeAreaInset` 有时没有透过 `NavigationStack` 缩短滚动视口。原逻辑只给已完成日补实际遮挡高度。未完成日的固定按钮走到另一个分支，补偿为 0。

## 改法

`TodayWorkoutScreen` 只按实测位置计算额外留白。有底栏时取 `max(0, scrollBottom - completionDockTop)`，没有底栏时取 0。未完成、已完成、等待视频和同步失败重试均沿用同一测量。留白只加在滚动内容上，测量点仍为滚动视口底边和外层底栏顶边。

删除 `restTimerHeight` 及 `TodayWorkoutView` 中唯一的传参。保留原有基础间距、按钮、休息计时圆圈和数字键盘避让逻辑。

## 回归与检查

`AllDayScreenTests` 新增 1 个测试、4 个断言。先将原计算原样提取为接收视口底边的方法，再运行 `swift test --package-path Modules/StudentKit --filter allDayScreenReservesOnlyCompletionDockOverlap`。未完成日遮挡 80 pt 时旧逻辑返回 0，只有该断言失败。已完成日遮挡 92 pt、无底栏、视口已在底栏上方结束三个场景均符合预期。

红灯

```text
✘ Test allDayScreenReservesOnlyCompletionDockOverlap() recorded an issue at AllDayScreenTests.swift:53:3: Expectation failed: current.completionBottomInset(scrollBottom: 800) == 80
✘ Test run with 1 test in 0 suites failed after 0.053 seconds with 1 issue.
```

修复后复跑同一测试，再运行 StudentKit 全量 `swift test`。以下摘自 Swift Testing 原始日志。

```text
✔ Test allDayScreenReservesOnlyCompletionDockOverlap() passed after 0.042 seconds.
━ Test run with 1750 tests in 113 suites passed after 33.722 seconds with 3 known issues.
```

全量 0 失败。3 个已知问题均在 MyProfile，涉及 ProfileSummaryFormatterTests、MyProfileV3PresentationTests 和 ProfileDetailPagesTests。3 个改动的 Swift 文件通过仓内 swift-format 和 SwiftLint 严格检查，SwiftLint 报告 0 违规。

一轮独立只读审查。Standards 未发现仓规或代码质量问题。Spec 未发现范围偏差或测量反馈风险。

## 收货（iPhone 17e，iOS 27.2，学员演示包）

- 未完成日，展开硬拉后内容略超一屏：修复前「加动作」停在按钮后面，上滑无反应；修复后上滑露出，点击能打开动作列表。
- 自加一个动作并展开、加到 3 组：能滑到底，「加一组」「移除」「加动作」都在按钮上方。
- 内容不足一屏时，没有多余滚动或空白。
- 打开数字键盘填最后一组，正在填的行不被挡；收起后底部留白恢复正常。
- 已完成日（短内容）显示正常。

收货方另跑 StudentKit 全量：1750 项通过，0 失败。

未在模拟器上看：等待视频、同步失败重试时的底栏；已完成日的长内容；iOS 17 与真机。安卓在同一场景下实测正常，不用改。
