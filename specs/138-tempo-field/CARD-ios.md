# 138 卡 · iOS 学员端：动作名下显示节奏

先读仓根 `CONTEXT.md`、`AGENTS.md`，再读同目录 `SPEC.md` 全文与 `student.png`、`prototype.html` 第 ④ 节左边那台。

- **级别 / 节奏**：T1 / P1，随下一班车。分支 `feat/138-tempo-field`，base `origin/release/1.0`。
- **开工前提**：spec 135 已合入（134 真机修订、137、111 已在集成分支）；从最新集成分支开工，两端同一批。后端 097 已上线国内生产，测试数据用契约样例（后端仓 `specs/097-tempo-field/contract-samples.json`）。写代码、lint、相关 `swift test` 不受磁盘限制（低于 4G 才停）；模拟器整包编译与验收由主代理做。
- **文件范围**：计划动作的解码模型与 `StudentPlanProjection`（现在只传 `notes`）、`APIClient` 的请求头、`AllDayExerciseBlock` 的动作标题、历史里显示备注的三处（`CalendarSession`、`DayDetailView`、`HistoryEntriesView`）、读屏文案与对应测试。
- **约束**：整句用后端的 `tempo_text`，不自己拼。不改组行、备注、竖条、大勾的行为。本次是 Claude 派的任务卡，走 feature 分支 + PR，不是 `AGENTS.md` 里 David 直驱小修的发版直推流，那一节的分支自检不适用。模拟器只用 `iPhone 17e`，不新建、不改用其他机型。
- **测试**：按 SPEC「测试 seam」先写红测试再实装。
- **交付**：`docs/journal/<日期>-138-ios.md`；不 commit、不 push；最终回复写清改动文件、测试结果、没做完的项。

## 不做

SPEC 的 Out of Scope。切包、上传。
