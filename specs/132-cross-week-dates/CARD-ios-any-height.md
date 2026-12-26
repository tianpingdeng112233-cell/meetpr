# 132 返修卡 · iOS：手指上下多远都算数

先读仓内 `CLAUDE.md` / `AGENTS.md`（有 `CONTEXT.md` 也读），再读同目录 `SPEC.md` 的「修订 2026-12-26」。T1，小修，不顺手重排旧代码。

## 目标

训练日拿起来以后，落点与箭头只看手指左右位置，不看上下距离；加一道 300 毫秒竖划防误触。行为以 SPEC 修订一节为准。

## 现场线索（自行核对）

- `Modules/StudentKit/Sources/StudentKit/Features/TodayWorkout/WeekDateDrag.swift`：`track` 里的 `near`（周条上下 70 点）是根因，去掉它，`edge`、`charge`、`locked`、`onRightEdge` 都只看横向。
- 防误触放在 `update` / `finish` 这一层，时间用 `DragGesture.Value.time`，从拿起那一刻算；取消时走现有的弹回路径，也不要弹「再往后就到下一份计划了」。
- 浮圈的位置夹取保持原样。

## 测试 seam 与约束

- 复用 `TrainingWeekCalendarTests`（直接驱动 `WeekDateDrag`），不新开测试层。覆盖：远处仍有落点、远处箭头翻周、快速竖划取消、慢速竖向偏移不取消、回到原日取消。
- 定向命令：`swift test --package-path Modules/StudentKit --filter TrainingWeek -j 3`，`swiftlint`、`swift-format` 只查改动文件。
- 先红后绿：先改或加测试看它失败，再改实现。正向断言不许靠固定睡眠，等条件成立。
- 不 commit、不 push、不开 PR；不改版本号、build 号；不加依赖；不碰真实账号。
- 本机内存和磁盘很紧：只跑定向测试，**不跑全量，不编整包，不开模拟器**，这些由收货方做。

## 交付

- 记录写进 `docs/journal/2026-12-26-132-any-height-ios.md`，20 行以内。
- 最终回复是完整报告：改动文件、红绿对照、命令结果、拿不准的地方。回合结束即终止。
