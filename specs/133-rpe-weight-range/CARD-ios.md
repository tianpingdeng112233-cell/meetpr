# 133 卡 · iOS 学员端 RPE 推荐重量

先读仓内 `CLAUDE.md`、`AGENTS.md`、`CONTEXT.md`，再读同目录 `SPEC.md`，打开 `prototype.html` 与 `screens.png` 看布局。行为 1–8 全做，验收清单逐条对。

本次是 Claude 派的任务卡，走 feature 分支 + PR（base = `release/1.0`），不是 `AGENTS.md` §发版直推流说的「David 直驱小修」，那节的开工自检不适用，就在当前分支实装。守仓内 `.swiftlint.yml` 与 `swift-format --strict`。`NEXT-RELEASE.md` 不由你改。

## 文件范围

`Modules/StudentKit/…/Features/TodayWorkout`（`AllDaySetRow` 与其中的 `AllDayInlineEditor`、`AllDayKeypadEditing`、`WorkoutKeypadCell`、`TodayWorkoutViewModel` 的 e1RM 加载），新纯函数文件，文案与对应测试。演示场景加一个 `rpe-weight-range`，照 `reference-set` 的做法，包含：RPE 8 的卧推、RPE 7–8 的硬拉、教练写了重量的深蹲、一个变式。

模拟器只准用 `iPhone 17e`（simulatorName 写死），不新建、不用别的机型。那台上可能有别的会话装的 App，不要卸载、不要抹掉。

## 注意

- 推荐是纯展示。任何路径都不许把它写进草稿的重量，打勾、长按全部完成、补记、录像首次建记录都要查一遍。
- 新算法单独成一个纯函数文件，不改旧的 `weightSuggestionOutcome`，不顺手重构。
- 自动展开的框和「正在编辑的组」是两回事：框可以有很多，正在编辑的只有一组。键盘、滚动避让、高亮只跟正在编辑的组走。
- 历史点里可能已经有当天那几组的点，近 28 天那一步要把当天的排除掉，否则标失败后推荐降不下来或升不回去。

## 交付

- 先红后绿；跑仓内门禁。沙箱跑不了的写明，由我在沙箱外补跑。机器内存与磁盘都紧，不要开多份构建，不要留大体积产物。
- 不 commit、不 push、不开 PR、不切包、不改版本号。
- 红绿对照与命令结果写进 `docs/journal/2026-12-24-133-ios.md`。
- 回合结束作业就终止，最后一条回复必须是完整报告：改了哪些文件、红绿对照、命令结果、没做到或拿不准的地方。
