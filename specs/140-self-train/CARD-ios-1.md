# 140 卡 iOS-1 · 模式、数据、训练

先读仓根 `CONTEXT.md`、`AGENTS.md`，再读同目录 `SPEC.md` 全文。分支 `feat/140-self-train`，base `origin/release/1.0`。

- **本卡范围**：SPEC 第 2 节（模式与路由）；3.1、3.5、3.6、3.7；意见反馈表单加「动作库」类型（3.14）；选动作（3.3）等公共组件到了再接；第 4、5、6 节全部；3.2 与 3.8、3.12 只做能走通的最简壳（底部导航、中间按钮、开始训练、正在训练的卡片），完整样子归 iOS-2。
- **级别 / 节奏**：T2 / P1。PR 等 David「放行」，不自合。前置：后端 100 的契约样例（`contract-samples.json`）复制进本目录后再接网络层。
- **参照**：`prototype.html` 是像素与文案的依据，可直接在浏览器打开点；`screens/` 是对应截图，动手画每一屏前先看图。`copy.json`、`vectors.json` 两端同一份，不得改；发现错就停下报告。
- **复用优先**：先全仓搜现有组件。需要从绑着计划的视图里抽组件时，跟教练那边的渲染和行为不得变化，现有测试与快照不改。
- **落点**：`Modules/StudentKit/Sources/StudentKit/Features/SelfTrain/`（Engine、Store、Sync、Calculations、Views 分目录）；网络层在 `Modules/Networking`；路由在 `Modules/AppShell/.../RootView.swift`。选动作整页用 spec 141 的公共组件（`Features/ExercisePicker/`），不另写；它没到之前先做其余部分，不做替身界面。
- **约束**：最低 iOS 17；不加第三方依赖；`swiftlint lint --strict`；文案进 xcstrings，繁体跑 `scripts/generate-zh-hant.py`；模拟器只用 `iPhone 17e`，单测可用 `MeetPR-CI`，严禁新建或改用 `iPhone 17`、`iPhone 17 Pro`。本机内存紧：平时只跑受影响模块的测试，不并行起多个 xcodebuild。
- **演示数据**：`-self-train <new|regular|coached>` 启动参数，走假的后端实现，数据照原型三种人。
- **交付**：Codex 不 commit、不 push。JOURNAL 按卡写；先红后绿；验收清单逐条写明测试名或截图。最终回复写清改动文件、测试结果、没做完的项、与 SPEC 不一致之处。

## 不做

SPEC 的 Out of Scope。跟教练那一侧除「我的」多一行「训练模式」外一律不改。
