# 132 卡 · iOS 学员端：周条周一到周日，训练日可以跨周挪

先读仓内 `AGENTS.md`、`CLAUDE.md`、`CONTEXT.md`，再读同目录 `SPEC.md`、`student.png`、`mock.html`（交互源码），以及 `specs/131-student-week-dates/SPEC.md`（没被取代的行为照旧）。模拟器只用 `iPhone 17e`，严禁新建或改用其它机型。

## 后端契约摘录（后端 spec 094，同时在做，未上线）

- 学员计划详情可缺省 `date_window: { from: string, to: string | null }`。没有这个字段 = 不能拖、不弹介绍。
- `PUT /plans/:id/training-dates`，body `{ "days": [{ "day_id", "from_date", "to_date" }] }`，只发有变化的天，可跨计划周。200 返回 `{ days: [{ day_id, date, coach_date }], date_window?, week_date_options }`，`days` 是整份计划的全部训练日。错误码与旧接口相同：409 `WEEK_DATES_CHANGED`、`DAY_COMPLETED`、`DATE_NOT_ALLOWED`、`PLAN_NOT_ACTIVE`、`STUDENT_WEEK_DATES_DISABLED`。同一请求重发安全。
- 旧接口 `PUT /plans/:id/weeks/:week_number/dates` 新版不再调用，客户端代码删掉。

## 现场线索（自行核对）

- `Features/TodayWorkout/TrainingCalendarLogic.swift`：`TrainingSequenceLayout.page` 现在按计划周分页，而且「看哪一页」由选中的训练日反推。没有训练的周要能翻到，所以所在页要成为独立的状态。`calendarCells`、`dropDates`、`moving` 是要换掉的三个函数。
- 用到周条的地方：`TodayWorkoutView.swift`、`TodayWorkoutV3Previews.swift`、`Features/Bind/UnboundTabPreview.swift`。`sequencePage.visibleWeek` 还被页头、介绍弹窗、`WeekDateSession.visibleWeekChanged` 用着。
- `WeekDateDrag.swift`：拖动手势现在挂在每个日期格子上。翻页后那个格子会从界面上消失，SwiftUI 会取消手势，拖动就断了。手势要挂在翻页时不会消失的那一层，或者拖动期间保留原来那一页。这是本卡最容易出错的地方，先做通它。
- `WeekDateSession.swift`：`WeekDateBatch.week` 存在本机 JSON 里，旧格式要能解出来。
- 箭头 `TrainingWeekArrow` 只有 28 点宽，拖动时的命中区按参照稿放到周条边缘 40 点。

## 目标与约束

- 实现 SPEC 行为 1–19。学员 demo（`DemoShowcaseTraining.swift`，沿用 `--spec131-week-dates` 的做法，新参数 `--spec132-cross-week`）加一份周三开始的计划，日期相对当天算：上周末两天已完成，本周二、三、五、日和下周三、五、日没完成。
- 只改 iOS 学员端；不加第三方依赖；不顺手重排旧代码；被取代的旧函数、旧文案键、旧接口调用删干净。
- 不 commit、不 push、不开 PR；不碰真实账号与生产数据；不写密钥；不改 build 号。

## 交付

- 改动文件过 `swiftlint lint --strict`，受影响模块 `swift test --package-path Modules/<X>`（StudentKit 用 `--no-parallel`）的结果。本机同时有多个作业，StudentKit 全量只在收尾跑一次。沙箱里做不了的（模拟器、xcodebuild 全量）如实写明，由我补。
- 记录写进 `docs/journal/2026-12-22-132-ios.md`；`NEXT-RELEASE.md` 按仓规登记为 1.0(53) 候选。
- 最终回复是完整报告：改动文件、红绿对照、命令结果、没做到或拿不准的地方。回合结束即终止。
