# 134 卡 iOS-1 · 训练页重排、完成今日训练点一下、回顾入口统计

先读仓内 `CONTEXT.md`、`CLAUDE.md`、`AGENTS.md`，再读同目录 `SPEC.md` 全文，打开 `prototype.html` 与 `screens.png` 看布局。**本卡做 SPEC 的 B、C、D 三节，A 节（新计划弹层）不做**，留给下一张卡。

本次是 Claude 派的任务卡，走 feature 分支 + PR（base = `release/1.0`），不是 `AGENTS.md` §发版直推流说的「David 直驱小修」，那节的开工自检不适用，就在当前分支 `feat/134-training-page` 实装。守仓内 `.swiftlint.yml` 与 `swift-format --strict`。`NEXT-RELEASE.md` 不由你改。

## 最要紧的一条

**这次只调外观，现有功能一个都不能丢。** 动手前先把 SPEC 的 D0 逐条对到代码里（`toggleAllDayExercise` 的自动展开下一个、`cycleSetResult` 的自动休息、左滑删除与首次提示、就地编辑、`hidesName` 等），写进 journal。现有行为测试不许为了过关删改；只有断言外观、文案、手势的测试可以跟着改。如果某条行为测试非改不可，停下写明原因。

D0 第 1 条是唯一的行为改动：进入页面或切换日期时，自动展开第一个还没练完的动作，每个训练日每次进入只展开一次；学员自己收起后，刷新或从后台回来不再弹开。

## 文件范围

`Modules/StudentKit/Sources/StudentKit/Features/TodayWorkout` 下：
- `AllDaySheetView`、`AllDayExerciseBlock`、`AllDayTimelineNode`（时间线删掉，换成左侧进度条）
- `TodayWorkoutScreen` 里的 `HoldToCompleteButton` 及 `HoldToCompleteGestureState`、`SetSyncCompletionControl`、`VideoCompletionControl`、`QuickLogSheet` 的按钮
- `TrainingFlowScroll` 的 `TrainingCompletionDock`、`DayCompletionBanner`
- `WorkoutCompletionFlowView`（只加埋点，外观不动）、`WeekDateIntro`（只换按钮颜色 token）
- `TodayWorkoutViewModel`（展开状态、完成确认、进度计数）
- 「我的」设置里加一个开关（`ProfileSettingsContent`，训练提醒旁边）
- `StudentStrings` 与 `Localizable.xcstrings`、学员埋点的发送封装、对应测试
- 新色值进 DesignSystem token，不在视图里写死

**`AllDaySetRow.swift`、`AllDayKeypadEditing.swift`、`AllDayKeypadPersistence.swift`、`WorkoutKeypadCell.swift` 不要改**：spec 133 正在另一棵树里改它们。`TodayWorkoutViewModel` 与文案文件两边都会动，改动保持小而集中。

## 实装提醒

- 进度的分子分母用现有 `needsTrainingResult` / `TrainingSetProgress` 的口径，写成一个纯函数，按钮、动作标题、确认窗三处共用，三个数字永远对得上。
- 按钮的填充边缘过渡中点必须落在 分子 ÷ 分母；100% 时整条填满不留过渡。描边画在填充之上，圆角处不漏底色。
- 「全部完成」与自动完成都是先涨满约 0.5 秒再弹奖励页，但写入立刻开始，不等动画；动画期间按钮不可再点。减弱动态效果时跳过等待。
- 确认窗的「以后不再提醒」按学员账号存本机，只在点「全部完成」时落盘。
- 点一下的可访问性：VoiceOver 激活与点按等价，读出进度。
- 埋点只经现有学员埋点封装发送，沿用同意门槛；没有同意时不发。
- 删掉不再使用的手势状态、文案 key 与它们的测试，不留死代码。

## 演示场景

在 `TrainingFlowDemoScenario` 照现有场景（如 `reference-set`）加一个 `training-page`：当天 4 个动作，内容照 `prototype.html`（竞技卧推 4×3 带教练备注「脚跟踩稳，杠铃在胸口停稳再推。」、暂停卧推 3×5 82.5、杠铃划船 4×8 70、绳索面拉 3×15 12.5），一组都没做。启动参数写进 journal。

模拟器只准用 `iPhone 17e`（simulatorName 写死），不新建、不用别的机型。那台上有别的会话装的 App，不要卸载、不要抹掉。沙箱里连不上模拟器就写明，由我来跑。

## 交付

- 先红后绿；跑 StudentKit 相关测试、SwiftLint、swift-format。**磁盘只剩约 7G**：不要整包构建，不要另开 DerivedData，不要留大体积产物。
- 不 commit、不 push、不开 PR、不改版本号。
- 红绿对照、D0 逐条核对表、命令结果写进 `docs/journal/2026-12-24-134-ios-1.md`。
- 回合结束作业就终止，最后一条回复必须是完整报告：改了哪些文件、红绿对照、命令结果、没做到或拿不准的地方。
