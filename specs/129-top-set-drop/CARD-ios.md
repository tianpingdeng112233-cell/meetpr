# 129 卡 · iOS 学员端：「顶组 −kg」退让组与一个动作内分段

先读仓内 `AGENTS.md`、`CLAUDE.md`、`CONTEXT.md`（若有），再读同目录 `SPEC.md`（行为 1–8、验收清单、测试 seam 都以它为准）。屏幕稿截图：`/Users/david/scratch/2026-12-21-top-set-backoff/screens-v4-full.png` 的 ② 左边那台手机（新版本），只管布局和文案，不管像素。模拟器只用 `iPhone 17e`，严禁新建或改用其它机型。

## 基线

本分支 `feat/129-top-set-drop` 叠在 spec 128「强度与重量独立」的分支 `feat/128-independent-targets`（PR #581，目标 `release/1.0`，未合）之上。128 已经让每组可同时显示一种强度和一种重量，在它之上继续，不要回退或改写 128 的行为。

## 后端契约摘录（后端 spec 088，已部署国内生产）

- 每组新字段 `top_set_drop_kg`：一位小数字符串（如 `"10.0"`、`"7.5"`）或 null，老响应里可能缺省；解码必须容忍缺省。
- 带减量的组是 `load_mode='free_weight'`，可同时带一个 `target_rpe` 或 `rir_target`；不新增 `PlanLoadMode` 枚举值。
- 带减量的组，响应 `coach_note` 末尾多一行提示「顶组 -10 kg」（数字去掉多余 `.0`），末行匹配 `^顶组 -\d+(\.5)? kg$`。

## 要做的事

按 SPEC 行为 1–8 全做：解码新字段（CoreModels / Networking）；显示前去提示行；顶组候选域（改 `StudentKit/.../TodayWorkout/PctAnchorResolver.swift`，同一动作内前面不带顶组引用的组优先，没有再回落到前面同名动作）；退让组行未记顶组时写「顶组 −10」+ 小字「先完成顶组」，记完预填「顶组 − 减量」（不取整，≤0 不给）+ 小字「按顶组 X kg 换算」；已打勾的组不回改；卡头三栏摘要一段一行；带减量的组不再让整个动作变成辅助记录卡（`AccessoryLogCard`）；组间休息按刚做完的那一组取；完成页 RPE 对比只比有 RPE 目标的组。新文案进现有本地化（中简、中繁、英文；英文 "Top set −10" / "Finish the top set first" / "From top set X kg"）。学员 demo 场景（`TrainingFlowDemoScenario` 等）加一个带退让组的动作，方便模拟器验收。

## 测试 seam（先红后绿）

1. CoreModels / Networking 的计划解码测试：带 / 不带 `top_set_drop_kg`。
2. `PctAnchorResolverTests.swift`：同动作内候选域、回落、退让组不互当顶组、减量不取整、≤0 不给。
3. StudentKit 现有展示层测试（摘要、组行预填、备注）旁加：摘要两行、预填与小字、备注去提示行、不切记录卡。
4. 休息取值与完成页 RPE 对比各一条，放在已有对应测试里。

Swift Testing，不新开测试层。

## 约束与交付

- 只改 iOS 学员端；不改后端、不改教练端编辑能力。改动文件过 `swiftlint lint --strict`，受影响模块 `swift test --package-path Modules/<X>` 绿。
- 不 commit、不 push、不开 PR、不碰真实账号与生产数据；沙箱里做不了的（模拟器、xcodebuild 全量）如实写明，由我在沙箱外补跑和亲眼验收。
- 红→绿对照与命令结果写进 `docs/journal/2026-12-21-129-ios.md`；`NEXT-RELEASE.md` 按仓规登记为 1.0(52) 候选。
- 回合结束即终止，最终回复必须是完整报告：改了哪些文件、红绿对照、命令结果、没做到或拿不准的地方。
