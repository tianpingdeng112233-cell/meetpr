# 任务卡：iOS 视频链路加固（第一批，不改界面）

先读仓根 `CLAUDE.md` 顶部发版路标、`AGENTS.md`、`CONTEXT.md`（有则读），再读本卡。背景报告：`~/Projects/scratch/p0-crash-20261210/report.html` 第二节和第四节。

- 仓库：`/Users/david/Projects/apps/MeetPR-wt-video-hardening`，分支 `fix/video-chain-hardening-ios`（已从 `origin/release/1.0`@ad5129e5 建好，即 build 47 之后）。只在这棵工作树里写。发版线是 `release/1.0`，严禁碰 main。
- 级别：T2，P0/P1 混合，目标进 `NEXT-RELEASE.md` 的 1.0(48) 候选。PR 由主会话开，等 David 放行。**不要 commit、不要 push、不要开 PR。**
- 模拟器：只准用 `iPhone 17e-26.5-temp`（UDID `7540ED27-FF4D-4FE5-8532-57AFF883E685`，iOS 26.5）。这台 Mac 刚升到 Xcode 27.2，正式的 iOS 27.2 版 iPhone 17e 还在等运行时下载；不要新建模拟器，不要用 iPhone 17 / iPhone 17 Pro / MeetPR-CI。
- 不做：任何界面布局或文案变更；「换一条 + 原因」的失败出口（第二批，先出稿）；空会话首条消息闪退（另行复现）；安卓。

## 要做的（按顺序，能先写红测试的先写）

0. **让发版线在 Xcode 27.2 下编得过。** 现在 `Modules/StudentKit/Sources/StudentKit/Features/TodayWorkout/AllDaySetRow.swift:343` 报「the compiler is unable to type-check this expression in reasonable time」，整个 App 编不出来（试编日志只有这一处错误）。把该表达式拆成几个带显式类型的子表达式，行为和界面一个像素都不许变。拆完全量编译，如有新冒出来的同类错误一并按同样方式处理并在 JOURNAL 里列出。
1. **导出被打断不再变成红色失败。** `AVFoundationVideoExporter.swift` 导出期间没有申请后台时间；学员录完就锁屏或切到别的 App 时，硬件编码会被系统打断。现在这个错误是 `VideoExportFailure`，`UploadFailureClassification.swift:41` 把它归为 `.actionable`，于是 `VideoUploadManager+Retry.swift` 走 `transitionToTerminalFailure`，记录变 `.failed` 并发失败通知；回前台时 `VideoUploadManager+Restore.swift` 又跳过 `.failed`。改为：
   - 导出全程包一层后台任务（`beginBackgroundTask` / 过期回调里取消导出），参考 `Camera/RecordingAlbumSave.swift` 里已有的写法；StudentKit 要能在 macOS 上编译测试，注意平台条件编译。
   - 把「被系统打断」识别出来（App 进入后台期间失败、后台任务过期取消、`AVError.operationInterrupted` / `-11847` / VideoToolbox 会话失效这一类），归为临时失败：记录保持 `pending`，不发失败通知，不计入确定性失败；回前台（`resumeInForeground`）和冷启动恢复时从保留的原片重新导出。#523 的 `invalidatePriorExport` 与尺寸校验逻辑要继续生效。
   - 后台唤醒时小档导出被打断，不要把 `lowUnavailable` 永久置真（`VideoUploadManager+Rendition.swift:185-192` 附近）；只有确定性失败才置真。
2. **音频读不了时去掉声音照常导出。** `AVFoundationVideoExporter.swift:247,253` 附近读不到可用的音频格式时整条导出失败。改为：音频轨无法读取或无法建立读写配置时，导出无声视频并上报一条诊断码（沿用 `VideoProcessingDiagnostics` 的契约，新增一个明确的码）。多声道降混（#544）保持不变。视频轨的失败照旧算失败。
3. **当天横幅的「立即重试」和它的计数用同一套匹配。** 横幅计数走 `VideoDeliveryPresentation.attachment(for:trainingDate:in:)`（已送达绑定的记录按 `setLogID == draft.loggedSetID` 匹配，不看日期），`VideoAttachmentViewModel+Delivery.swift:10` 的 `retryFailures` 却用 `record.trainingDate != trainingDate` 精确比对把记录筛掉。旧记录（`trainingDate` 回落成 `recordedAt`）或教练改过训练日时，横幅显示有失败、点了却什么都不做。让 `retryFailures` 重试的集合与横幅统计的集合一致。
4. **等待绑定训练组的失败记录，重试不再被静默忽略。** `VideoUploadManager+Retry.swift:32` 在 `pendingDraftID != nil` 时直接返回。从 `CompletedSetVideoButton`、`AllDaySetVideoButton`、`HistoryEntriesView`、`TodayWorkoutView` 进来的 `retry(setLogID:)` 都没有待绑定分支。让这些入口对待绑定记录走 `retryPending` 的路径；确实无法重试的（例如时长超限）不要假装在重试，沿用现有的失败展示即可，界面不新增元素。
5. **磁盘满不再被当成网络问题。** 写分片文件或仓储保存失败（`NSFileWriteOutOfSpaceError` / `ENOSPC`）现在落到 `classify` 的默认分支 `.network`，于是一直显示上传中。把本地写入失败单独识别出来，归入现有的可操作失败（红色、可重试），并上报诊断码。
6. **两处防御性修补。** `BackgroundVideoPartUploader.swift` 的前台 `upload()` 路径在 `session.uploadTask(with:fromFile:)` 之前加和 `schedule()` 一样的 `fileExists` 检查，文件不在就抛现有的可恢复错误；`TodayWorkoutView.swift:949` 附近的 `Dictionary(uniqueKeysWithValues:)` 改成 `uniquingKeysWith`（取较新的那条），避免坏数据让训练页崩溃。

## 约束

- 交付红线：不得丢用户数据，不得让已上线功能失效。带着历史附件记录的老学员升级后第一屏要正常；第 1 项的恢复逻辑不能把已经 `.failed` 的旧记录改得更糟。
- spec 122 的口径不变：网络原因一律不判失败。第 1 项新增的「被打断」属于临时失败，同样不判失败。
- 不新增依赖。调试日志带唯一前缀 `[DEBUG-vch2]`，交卷前全部删掉。
- `.xcstrings` 文件除非必要不要改；Xcode 自动改写的无关条目不要留在工作区。

## 测试 seam（Swift Testing，`Modules/StudentKit/Tests/StudentKitTests/Features/VideoUpload/`）

- 用会抛「打断」错误的假导出器驱动 `VideoUploadManager`：断言记录仍是 `pending`、没有失败通知、`resumeInForeground` 后重新导出并送达。对照：确定性导出错误仍然转 `.failed`。
- 导出器：音频轨不可读的夹具 → 产出无声成片并带诊断码（参考 `AVFoundationVideoExporterTests`、`VideoExportFixture`）。
- `VideoAttachmentViewModel`：`trainingDate == recordedAt` 的失败记录，横幅计数为 1 时 `retryFailures` 确实对它发起重试。
- 待绑定失败记录经 `retry(setLogID:)` 入口不再无动作。
- 写分片抛 `ENOSPC` → 归为可操作失败而不是网络。
- `BackgroundVideoPartUploader` 用 `uploadTaskFactory` 验证缺文件时不创建任务。
- StudentKit 全量测试、改动文件的 strict SwiftLint 与 swift-format 都要过；App 目标在 `iPhone 17e-26.5-temp` 上能编译。

## 验收标准（主会话收货时逐项看）

1. `MeetPR-DemoStudent` 在 Xcode 27.2 下编译通过，训练页逐组行的外观与改前截图一致。
2. 模拟器上开始导出一条较长的视频后立刻切到后台，等待导出被打断后回到前台：记录不出现红色失败，自动重新导出并送达。
3. 第 3、4 项各有先红后绿的测试。
4. StudentKit 全量测试通过并给出数字；`grep -rn "DEBUG-vch2"` 为空。

## 交付

- 代码改动留在工作区（不 commit）。
- 新建 `docs/journal/2026-12-10-video-chain-hardening-ios.md`：逐项写「改了什么、先红的测试是哪条、现在的结果」，以及没做到或不确定的地方。实话实说。
- 在 `NEXT-RELEASE.md` 登记一行 1.0(48) 候选（按该文件现有格式）。
- 回合结束即终止，最终回复必须是完整报告：逐项状态、测试命令与结果数字、未完成项、需要主会话在模拟器上重点看的地方。
