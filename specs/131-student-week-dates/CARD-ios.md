# 131 卡 · iOS 学员端：在周条上拖动调整本周训练日期

先读仓内 `AGENTS.md`、`CLAUDE.md`、`CONTEXT.md`，再读同目录 `SPEC.md`、`student.png`、`mock.html`（交互源码）。布局、间距、层级照参照图；周条外观保持现网。模拟器只用 `iPhone 17e`，严禁新建或改用其它机型。

## 后端契约摘录（后端 spec 093，同时在做，未上线）

- 计划详情每个训练日可缺省 `coach_date: string | null`；`shifted_to_date` 照旧是最终日期。
- 学员计划详情可缺省 `week_date_options: [{ week_number, dates: string[] }]`。没有这个字段或没有当前周 = 不能拖、不弹窗。
- `PUT /plans/:id/weeks/:week_number/dates`，body `{ "days": [{ "day_id", "from_date", "to_date" }] }`，只发有变化的天。200 返回 `{ week_number, days: [{ day_id, date, coach_date }], week_date_options }`。409 码：`WEEK_DATES_CHANGED`、`DAY_COMPLETED`、`DATE_NOT_ALLOWED`、`PLAN_DATES_OVERLAP`、`PLAN_NOT_ACTIVE`、`STUDENT_WEEK_DATES_DISABLED`。同一请求重发安全。
- `GET /me/intros` → `{ seen: string[] }`；`PUT /me/intros/student_week_dates` → 204。
- 告诉教练走现有聊天文字消息接口与发送队列，没有新接口。

## 现场线索（自行核对）

- 周条：`TrainingWeekStrip`、`TrainingCalendarLogic.swift` 的 `calendarCells`（起点要改，见 SPEC 行为 9）；用它的页面是 `Features/TodayWorkout/TodayWorkoutView.swift`。
- 翻周手势、横向滚动与拖动要分流。SPEC 行为 3 的「没有长按门槛」是定稿时专门改的，不能用长按识别代替。
- 页面已有多个 sheet / fullScreenCover 与 `workoutModalDidDismiss` 排队，新弹窗排在隐私同意、伤病同意等之后。

## 目标与约束

- 实现 SPEC 行为 1–13。学员 demo 场景（`TrainingFlowDemoScenario` 等）加一份能拖的计划，含一天已完成、两天没完成，方便模拟器验收。
- 只改 iOS 学员端；教练端、后端不动；不加第三方依赖。
- spec 130 的实装在别的工作树同时改训练页，改动尽量集中，不顺手重排旧代码。
- 不 commit、不 push、不开 PR；不碰真实账号与生产数据；不写密钥。

## 测试 seam

按 SPEC「测试 seam」，先红后绿。Swift Testing，不新开测试层。

## 交付

- 改动文件过 `swiftlint lint --strict`，受影响模块 `swift test --package-path Modules/<X>` 的结果。沙箱里做不了的（模拟器、xcodebuild 全量）如实写明，由我补。
- 记录写进 `docs/journal/2026-12-22-131-ios.md`；`NEXT-RELEASE.md` 按仓规登记为 1.0(52) 候选。
- 最终回复是完整报告：改动文件、红绿对照、命令结果、没做到或拿不准的地方。回合结束即终止。
