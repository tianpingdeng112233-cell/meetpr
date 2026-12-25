# 135 卡 iOS · 没做完的组以后补

先读仓内 `CONTEXT.md`、`CLAUDE.md`、`AGENTS.md`，再读同目录 `SPEC.md` 全文，浏览器打开 `prototype.html` 对照四个场景。在当前工作树、当前分支 `feat/135-finish-later` 实装 SPEC 的 A–D 全部。需要模拟器时只用 `iPhone 17e`（simulatorName），严禁新建或改用其它机型；视觉验收由收货方做。

## 已核实的落点（`Modules/StudentKit/Sources/StudentKit/Features/TodayWorkout/`）

- 弹窗与偏好：`TodayWorkoutViewModel.swift` 末尾的 `FinishReminder`、`requestFinish`、`confirmFinish`、`finishConfirmation`。偏好换新键；设置页 `ProfileSettingsContent.swift` 用同一个键。
- 完成：`completeCurrentDay` → `completeDay(_:presentsCelebration:fill:)`。注意两处：`fill == nil` 时本地把来源写成 `auto`，「以后补」应为 `manual`；`completeCurrentDay` 会先把没打勾的额外组和自加动作存成完成，「以后补」不能走这一步。
- 排队：`prepareSetSyncCompletion`、`deferForPendingDelivery`、`setSyncQueue.completionGate`、`videoCompletion`。持久化的意图要分得清「以后补」与「全部完成」；旧版本写在磁盘上的意图没有这个字段，读到时按原来的含义处理。
- 可写判断：`FlexibleTrainingDay.canWrite` 是整天粒度，`canWrite(_:)`、`pastDayIsReadOnly` 的所有调用处都要逐个过一遍（打勾、数字键盘、整动作大勾、拍视频 `ensureLoggedSetID`、加组、删除、推荐重量 `allDayWeightRange` 里的 `completedAt == nil`）。收成一个「这天能不能写 + 这一组能不能写」的纯函数，别在各处各写一套。
- 日期：`enqueueSet` 会沿用已有记录的 `loggedDate`，`SetSyncQueue.enqueue` 也会沿用同一格上一条的日期。过了完成当天、从没有结果变成有结果时必须用今天；补上之后当天再改，仍是补的那天。
- 周条、底栏、奖励页：`TrainingWeekStrip`、`DayCompletionBanner`、`WorkoutCompletionPresentation`。
- 周条要知道别的训练日剩几组：用已加载的计划与组记录算，包括本机排队的记录，不为此加请求。

meetpr#603（训练页底部内边距）可能先合，改 `TrainingFlowScroll.swift` 时尽量小。

演示：在 `--spec090-training-page` 夹具上加启动参数 `--finish-later-demo now|later|silent|zero`，四个场景照 `prototype.html`，写进 journal。

## 交付

- 先红后绿，按「测试 seam」。不得为了过关删改行为测试；改了哪些断言，在 journal 里逐条列出。
- 本机内存紧张：只跑受影响的测试，不起全量、不并行起多份测试进程。
- 不 commit、不 push、不开 PR。不改版本号、不改 NEXT-RELEASE 类台账。
- 最后一条回复是完整报告：改了哪些文件、红绿对照、命令结果、没做到或拿不准的地方。
- journal：`docs/journal/2026-12-25-135-ios.md`。
