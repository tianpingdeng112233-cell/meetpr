# 136 卡 iOS · 训练途中的视频回看改成全屏

先读仓内 `CONTEXT.md`、`CLAUDE.md`、`AGENTS.md`，再读同目录 `SPEC.md` 全文，打开 `prototype.html` 与 `screens.png` 对照。本次是 Claude 派的任务卡，走 feature 分支加 PR（base = `release/1.0`），**不是** `AGENTS.md` §发版直推流，那节的开工自检不适用。在当前工作树、当前分支实装。

## 已核实的落点（`Modules/StudentKit/Sources/StudentKit/Features/`）

- `TodayWorkout/AllDayVideoSheet.swift`：现在是 `NavigationStack` 里放 `VideoAttachmentSection`，由 `TodayWorkoutView.setEntry(for:)` 弹出。改成全屏页。
- `VideoUpload/VideoAttachmentSection.swift`：同意书、相册、剪辑、相机、重试、删除、取播放地址的逻辑都在这里。保留这些逻辑，换掉外观；别复制一份。`SetEntrySheet` 若还在用旧外观，保持不变。
- `VideoUpload/SetEntryVideoPlayerView.swift`：`readOnly` 是训练完成后的回放，外观不能变。
- `VideoUpload/VideoAttachmentV3Controls.swift` 的 `VideoAttachmentV3State` 是状态口径；`VideoMissingFileHost` 处理原片缺失；`VideoBadgeAlbumExport` 存相册。
- `.task(id:)` 用附件 id 触发重新加载；上传完成时附件 id 不应变化，确认播放不会重置。
- `removeAttachment()` 现在没有确认。

## 交付

- 先红后绿，按 SPEC「测试 seam」。不得为了过关删改行为测试；改了哪些断言在 journal 逐条列出。
- `swift test --package-path Modules/StudentKit -j 4`（先受影响的，再分批全量）、`swiftlint lint --strict --quiet`、`swift format lint --strict`、`git diff --check`。需要模拟器时只用 `iPhone 17e`，不新建、不改用别的，不卸载别人的包。磁盘紧张，结束时清掉你自己生成的 `.build`。
- 不 commit、不 push、不开 PR，不改 `NEXT-RELEASE.md`。journal `docs/journal/2026-12-25-136-ios.md`。
- 规则没写清的小处按现有行为处理并写进报告，不要停下来问。最后一条回复给完整报告。
