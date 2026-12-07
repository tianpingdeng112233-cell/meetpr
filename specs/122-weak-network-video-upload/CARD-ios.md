# 卡 122-iOS — 弱网视频上传（iOS 学员端）

先读仓根 `CONTEXT.md`，再读 `specs/122-weak-network-video-upload/SPEC.md` 全文与 `design/screens.html`、`design/prototype.html`（用浏览器或直接读 HTML）。本卡是 SPEC 在 iOS 端的全部实装，验收范围以 SPEC「验收清单」为准，不得自定。

## 目标

学员在没网或网很慢的地方照常训练、拍视频，界面不报失败；网络恢复后由系统自动把视频传完，不需要打开 App；网很慢时自动改传体积约一半的小档。

## 分支与环境

- 工作树：`~/Projects/apps/MeetPR-wt-122`，分支 `feat/122-weak-network-video-upload-ios`，基于 `origin/release/1.0`（不要用 `main`，它已停更）。
- 模拟器只准用 `iPhone 17e`（simulatorName 写死），不要新建或改用其它机型。
- JOURNAL 写在 `docs/journal/2026-12-07-122-ios.md`，返修追加在同一文件。
- 不 commit、不 push、不开 PR；改完把改动留在工作树里，由主持方收货后提交。

## 文件范围

主要在 `Modules/StudentKit/Sources/StudentKit/Features/VideoUpload/`：

- 失败分类与重试：`VideoUploadManager+Retry.swift`、`UploadRetryScheduler.swift`、`VideoUploadManager+Pipeline.swift`、`VideoUploadManager+Restore.swift`、`VideoUploadManager+Recovery.swift`、`VideoUploadManager+Cleanup.swift`、`BackgroundVideoPartUploader.swift`、`UploadNetworkMonitor.swift`、`VideoUploadTypes.swift`、`VideoFileChunker.swift`。
- 小档：`AVFoundationVideoExporter.swift`、`VideoPassthroughEligibility.swift`，以及一个新的档位决策纯函数文件。
- 展示：`VideoDeliveryPresentation.swift`、`VideoFailureBanner.swift`、`VideoAttachmentV3Controls.swift`，以及 `Features/TodayWorkout/` 下读取失败标记的组行、动作行、完成控件与回看（`SetVideoUploadIndicator.swift`、`AllDaySetVideoButton.swift`、`CompletedSetVideoButton.swift`、`CompletedTrainingExercise.swift`、`VideoCompletionControl.swift` 等）。
- 通知：`UploadFailureNotifier.swift` 及调用处。
- 诊断：`VideoProcessingDiagnostics.swift`。
- 回前台恢复：`RootView.swift` 的 `scenePhase` 处理。
- 文案：`Resources/Localizable.xcstrings`（简中 / 英文 / 繁体）。

不碰：后端、教练模式、聊天视频（`ChatVideoUpload.swift`、`OSSPartUploader.swift`）、相机录制参数、spec 101 的完成闸门逻辑、spec 121 分支上的改动。

## 约束

1. 纯客户端。发现必须改后端才能满足某条验收（例如 `events` 校验放不下新的 code），停下来在 JOURNAL 里写明并回报，不要绕过。
2. 网络原因失败的分片要立即交还 background `URLSession`，不能依赖进程内定时器；App 被系统唤醒时必须能独立走完「登记分片 → 必要时重建会话 → 补发 → complete → 训练日完成 → 通知」。
3. 一片失败不得取消同批其他在途分片。
4. 被废弃的远端会话要持久化并重试 abort 直到成功。
5. 小档必须是 30 帧。源高于 30 帧而无法降帧时，这条视频不启用小档，继续传正常档并上报诊断码，不允许输出「高帧率 + 1.2 Mbps」。
6. 正常档文件与小档文件在送达前都不得被任何清理删除（沿用 101 §1）。
7. 界面只做减法：不新增元素，不出现「等网络」「没网络」字样。
8. 持久化记录有结构变化时必须带迁移，覆盖 SPEC §9 的存量照护。
9. debug 日志带唯一前缀 `[122]`；不要留下临时调试 UI。

## 测试 seam（先红后绿）

按 SPEC「测试 seam」七项执行，优先复用现有 seam：失败分类表驱动、`UploadRetryScheduler` 时钟注入、档位决策纯函数、`VideoDeliveryPresentation` 展示模型、通知调用参数、小档导出配置（外加一条真实样片导出后 `ffprobe` 核对）、存量迁移表驱动。每项先写出会红的用例并在 JOURNAL 里贴出红的输出，再实装到绿。

## 交付

1. 工作树里的改动 + 全部单测通过的命令与结果（写进 JOURNAL）。
2. 先跑 `scripts/accept-smoke.sh`（编包、装到 `iPhone 17e`、冷启动查崩溃），结果写进 JOURNAL。
3. 在 `iPhone 17e` 上亲验 SPEC 验收清单第 1–3、5–13、15 条，每条一张截图，放 `docs/journal/2026-12-07-122-ios/`，并在 JOURNAL 里逐条写「通过 / 未通过 / 验不了及原因」。第 4 条是真机项，写明「待真机」，不要写成通过。
4. JOURNAL 末尾列出：改了哪些文件、有无持久化迁移、有无偏离 SPEC 的地方及原因、已知未解决项。
