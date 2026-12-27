# 141 卡 iOS-1 · 公共组件：选动作页、月历

先读仓根 `CONTEXT.md`、`AGENTS.md`，再读同目录 `SPEC.md` 全文。本卡是 Claude 派的任务卡，走 feature 分支加 PR（base = `release/1.0`），不是 AGENTS.md「发版直推流」的直驱小修，那节的分支自检不适用，就在当前分支实装。

- **范围**：SPEC 第 2 节两个公共组件，各带 `#Preview` 假数据和测试；第 7 节里它们用到的通用文案。**不接任何现有页面**，合进去后线上界面零变化。
- **为什么单独一张**：spec 140（自己练）的分支等着接用，要先合。
- **落点**：`Modules/StudentKit/Sources/StudentKit/Features/ExercisePicker/`、`Features/WorkoutCalendar/`。不得引用计划、`CalendarSession`、SelfTrain 类型。
- **参照**：`prototype.html`、`screens/`。画每一块前先看图。通用文案与键名取 `specs/140-self-train/copy.json`。
- **复用**：搜索用 `ExerciseSearchText`，肌群分类先看 `StudentExerciseTag` 与教练网页 `catalogModel.ts` 的五段顺序；`CalendarViewport` 的锚定算法可参考。新颜色补成 DesignSystem token 并给深色取值。
- **测试 seam**：SPEC 第 8 节 1、2。先红后绿。
- **约束**：最低 iOS 17；不加依赖；守仓内 `.swiftlint.yml` 与 `swift-format --strict`；文案进 xcstrings，繁体跑 `scripts/generate-zh-hant.py`。模拟器只用 `MeetPR-CI`，严禁新建或改用其它机型。本机内存很紧：只跑受影响模块的测试，同一时间只跑一个 xcodebuild。
- **交付**：不 commit、不 push。JOURNAL 写 `docs/journal/2026-12-27-141-ios-1.md`。最终回复写清改动文件、对外接口、测试结果、没做完的项、与 SPEC 不一致之处。
