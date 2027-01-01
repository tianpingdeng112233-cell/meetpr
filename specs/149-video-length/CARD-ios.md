# 149 · iOS 卡

先读仓内 `CONTEXT.md`、`CLAUDE.md`、`AGENTS.md`、本目录 `SPEC.md` 与 `approved.html`，完整实装 spec 149 的 iOS 部分。

本次是 Claude 派的任务卡，走功能分支加 PR（base = `release/1.0`），不是 AGENTS.md「发版直推流」里 David 直驱的小修，那节的开工自检不适用。就在当前工作树、当前分支改。不切分支、不 commit、不 push、不开 PR；不写 `docs/CODEX-JOURNAL.md` 与 `NEXT-RELEASE.md`。

## 文件范围

- 时长：`Features/VideoUpload/VideoUploadTypes.swift`（默认 120）、`Features/SelfTrain/Views/SelfCamera.swift`（另写死 120）、`Camera/CameraRecorderComponents.swift` 的 `RecorderTimeView`、超长报错文案与对应测试。
- 分片：`VideoUploadManager+Rendition.swift` 的 `partSize(for:)` 与 `concurrency(for:)`（现在拿 `== 1_048_576` 判弱网），以及用到它们的地方（含后台唤醒的并发）。
- 小卡：`VideoTrimView.swift`（拍摄、相册、`VideoMissingFileHost` 三个入口都走它）、`RecorderTrimSuggestionPreference.swift`（状态与本机键沿用，`completeTrim` 现在只在内存里且没改区间也算，按 SPEC 第 13 条改成真剪短才算并落盘）、回看页旧文字行删除。
- 「上传」「保存」按钮底色：`VideoTrimToolbar`。
- 弹窗：`Features/UpdateNotes/`（清单、`Demo` 新增一种、更新号改动、三语文案）。

## 约束

- 颜色、字体、圆角只用现有 token；守仓内 `.swiftlint.yml` 与 `swift-format --strict`。无新依赖。
- `Font.MeetPR` 自带随系统字号放大，外面别再套 `@ScaledMetric`。
- `MEETPR_VBT` 开关代码照常能编译，不改它的行为。
- PR #669（spec 148）也改 `VideoTrimView`、`VideoTrimCompletion`、`VideoSubmission`，本卡改动尽量局部，别顺手重构。
- 模拟器只用 `iPhone 17e`（simulatorName 写死），严禁新建或改用其他机型。沙箱连不上 CoreSimulator 就写明原文，由 Claude 收货时跑。

## 做法与交付

先在 SPEC 的测试 seam 上写会红的测试，看到红再实装到绿。除验收清单外，只读核对 SPEC 第 8 条的各个时限和本地磁盘占用（30 分钟约 820 MB，原片、工作副本、导出件同时存在时多大），结论写进 journal。
新建 `docs/journal/2027-01-01-149-ios.md`：改了什么、红绿输出、验收清单逐条结果、没验到的。
回合结束即终止，最终回复必须是完整报告。
