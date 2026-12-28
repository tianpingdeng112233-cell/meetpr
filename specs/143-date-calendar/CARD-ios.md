# 143 卡 · iOS 学员端：长按周条弹出日历改训练日期

先读仓内 `CONTEXT.md`、`AGENTS.md`、`CLAUDE.md`，再读同目录 `SPEC.md`、`student.png`、`mock.html`（交互源码），以及 `specs/131-student-week-dates/SPEC.md`、`specs/132-cross-week-dates/SPEC.md` 里没被取代的行为。simulatorName 只用 `iPhone 17e`，严禁新建或改用其它机型。

## 现场线索（自行核对）

- `Modules/StudentKit/Sources/StudentKit/Features/TodayWorkout/WeekDateDrag.swift`：整套拖动要删。`WeekDateEditing`（页、范围、提交、按住暂停、被下一份计划挡住）和 `WeekDateCellInteraction` 里的无障碍入口可以改造后留下。
- `TrainingCalendarLogic.swift` 的 `placement` / `dropDates` 换成 SPEC 行为 6、7 的纯函数；`WeekDateSession.move` 也调用它，注意 `saved` / `undoable` 合并时起点是 `preview(plan)` 的日期。提交前后端仍会校验先后与撞日。
- `TrainingWeekCalendarRow.swift`、`TrainingWeekStrip.swift`：去掉浮圈、箭头充能、预览、为拖动保留的手势宿主；`TodayWorkoutScreen.swift` 里 `WeekDateDragging` 用来停掉页面滚动，一起删。
- 日历的弹层挂在训练页根部（盖住吸底按钮和休息圆环，不盖住系统界面），不要挂在周条里被裁掉。
- 文案在 `WeekDateText` 与 `Localizable.xcstrings`；介绍卡 `WeekDateIntro.swift`、已读键 `APIClient+WeekDates.swift` 与 `TrainingIntroOpportunity.swift`（本机键也要换新，否则看过旧卡的人不会再看到）。
- 按钮配色参照 `MeetPRAllDayNumberPad` 的完成键。
- 学员 demo：`MeetPR/Sources/DemoShowcaseTraining.swift`，加参数 `--spec143-date-calendar`：计划 4 周，每周三练，前一练挪到昨天练完，下一练落在 12 天前，与 `student.png` 同构，日期相对当天算。旧的 `--spec132-cross-week` 若只为拖动存在就删掉。

## 约束

- 实现 SPEC 全部行为，验收清单逐条自查。只改 iOS 学员端；不加第三方依赖；不顺手重排旧代码；旧拖动的代码、文案键、测试删干净。
- 先红后绿，正向断言不许靠固定睡眠。动画的时间参数可注入，测试不等真实时间。
- 不 commit、不 push、不开 PR；不碰真实账号与生产数据；不写密钥；不改 build 号。
- 本机磁盘只剩约 8G、内存也紧，同时还有别的作业：平时只跑定向测试 `swift test --package-path Modules/StudentKit --filter <相关套件> -j 3`，StudentKit 全量、整包编译和模拟器由我收货时跑。

## 交付

- 改动文件过 `swiftlint lint --strict` 与 `swift-format`。
- 记录写进 `docs/journal/2026-12-28-143-ios.md`；`NEXT-RELEASE.md` 按仓规登记为 1.0(57) 候选。
- 最终回复是完整报告：改动文件、红绿对照、命令结果、SPEC 里没做到或拿不准的地方。回合结束即终止。
