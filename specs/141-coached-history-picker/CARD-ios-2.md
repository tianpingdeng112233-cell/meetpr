# 141 卡 iOS-2 · 接到跟教练：加动作、三个按钮、历史、小窗

先读仓根 `CONTEXT.md`、`AGENTS.md`，再读同目录 `SPEC.md` 全文。任务卡、feature 分支、base = `release/1.0`，与卡 1 同样不适用直推流自检。前置：卡 1 已在本分支。

- **范围**：SPEC 第 3、4、5、6 节，第 7 节其余文案，第 9 节验收除「公共组件」外全部；`NEXT-RELEASE.md` 不由 Codex 写。
- **换掉的**：`StudentExercisePicker` 与只有它用的 `StudentTagLayout`；`CalendarMonthGrid`、`CalendarYearGrid`、`CalendarDayTile`、`CalendarViewport` 等不再被引用的日历视图删掉，统计和详情仍用的控件保留。`StudentCalendarData`、`CalendarReport` 的口径不变。
- **注意**：`addStudentExercise` 现在一次一个、会改 state；批量要一次提交，不能循环调用出现半截状态。`AccessoryLogCard` 等旧路径若还有「加一组」「加动作」，先核实是否仍在用，没用的不改。
- **组记录新字段**：`plan_week_number`、`plan_day_number` 都可空，从 DTO 到 `StudentSetLog`、`StudentAddedSetLog` 和本机缓存全程兼容旧数据。后端契约见 MeetPR-backend `specs/101-set-day-numbers/SPEC.md`。
- **演示**：给现有 Demo 加启动参数 `-coached-history <normal|active|moved|double|later|new|noplan|unbound>`，数据照原型 8 种情况，供走查截图。
- **约束与交付**：同卡 1；JOURNAL 写 `docs/journal/2026-12-27-141-ios-2.md`；验收清单逐条写明测试名或截图，做不到的明说。
