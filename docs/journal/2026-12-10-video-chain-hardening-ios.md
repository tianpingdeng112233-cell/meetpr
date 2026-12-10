# 学员视频链路加固 · iOS 第一批

1.0(48) 工作区候选，T2，P0/P1。分支 `fix/video-chain-hardening-ios`，基线 `release/1.0@ad5129e5`。本次先在工作树根实际创建、删除临时文件，再开始实施。未提交、推送或开 PR。

## 逐项记录

| 项 | 改动 | 红测与验证 |
|---|---|---|
| 0 | 把 AllDaySetRow 的编辑值、单位和辅助功能文本拆成带类型的局部值，保留原来的 Text 与 modifier。 | 先单独修编译。Xcode 27.2 在指定 17e 上全量构建 DemoStudent 成功，未出现第二处类型推断超时。对照原装 build 46 的 W1D3 硬拉三组与首组编辑态，解码截图后比较组行和编辑格区域，差异像素均为 0。[截图对照](evidence/2026-12-10-video-chain/rows.png) |
| 1 | 导出申请 iOS 后台时间，过期取消 reader/writer。识别 AVFoundation 和 VideoToolbox 原生中断及嵌套原因，保留原片、pending 和原重试计数。前台事件与后台导出退出重叠时也能恢复。小档中断保留再次转换的机会，旧 failed 记录沿用原恢复规则。 | `interruptedExportResumesFromOriginal` 两种恢复路径先红 10 个断言；`foregroundDuringInterruptedExportUnwindStillRecovers` 先超时；`nativeExportInterruptionsSkipTranscodeRetry` 的 5 个错误码原有 3 个误触转码。修后通过，包括不发失败通知、从原片再导出、原组送达。确定性错误仍走失败路径。 |
| 2 | 音轨格式不可用或无法建立读写流时，用新的 reader/writer 从头导出无声视频。共享 reader 错误再单独解码音轨确认，保留视频轨失败、磁盘满和中断的原意。无声成片验证成功后上报一次 `video.export.AUDIO_OMITTED`。 | 用含真实 AAC 轨的夹具注入不可读的音频格式；基线副本只加测试注入点时，`unreadableAudioExportsOnlyVideo` 在 audioFormat 步骤失败。候选导出 1 条视频轨、0 条音轨、1 条诊断。既有 AAC 直通和多声道降混通过。 |
| 3 | 当日横幅统计与操作共用 attachment(for:trainingDate:in:)，对匹配的失败附件 ID 去重并重试。替换缺失原片后、训练组尚未加载时，仍可继续处理同一天的缺片。 | `dayRetryIncludesLegacyDateAndSkipsUnrelatedFailures` 先红 2 个断言，修后横幅为 1，旧日期附件送达，同日无关附件仍为 failed。模拟器全量还检出了原片替换后的回调回归，保留了原有用例并定向修复。 |
| 4 | 逐组按钮和历史页经公共重试入口路由待绑定记录，解析对应训练组，必要时重试该组的同步队列，沿用原片和附件 ID。未解析或超时长的记录使用既有错误展示。 | `rowRetryBindsPendingVideoToCanonicalSet` 先红 3 个断言。修后正常片绑定并送达；超时长片仍为 failed，原片及待绑定关系均保留。 |
| 5 | 识别 POSIX ENOSPC、Cocoa 写满和 AVFoundation 磁盘满，保留嵌套原因。取消本附件分片任务，先清可重建的分片，再保存可重试的失败状态及阶段诊断。 | `diskFullPartFailureIsActionable` 的两种错误原有 4 个断言失败；最终版本从本地写分片入口注入错误，断言保留原片并写入 `video.upload.part_disk_full`，腾出空间后重试原组送达。 |
| 6 | 前台和后台调度共用缺文件保护，在创建 URLSession 任务前返回既有可恢复错误。训练组 ID 重复时按 recordedAt 取较新行；时间相同取后一行。 | `missingForegroundPartDoesNotCreateUploadTask` 先红 2 个断言，修后任务工厂调用 0 次，相关 4 个测试通过。重复 ID 合并由代码检查覆盖。 |

## 构建及测试环境

- Xcode 27.2（27B52），唯一模拟器为 iPhone 17e-26.5-temp，iOS 26.5，UDID `7540ED27-FF4D-4FE5-8532-57AFF883E685`。使用 XcodeBuildMCP 运行以下构建与测试。
- `xcodebuild -project MeetPR.xcodeproj -scheme MeetPR-DemoStudent -configuration DemoStudent -destination 'platform=iOS Simulator,id=7540ED27-FF4D-4FE5-8532-57AFF883E685' build` 成功，接入模拟器现场复验前一次构建用时 83.1 秒（12 个警告），修复 demo 接线后最终构建用时 78.0 秒（5 个警告，0 个错误）。
- `swift test --package-path Modules/StudentKit --no-parallel` 在 macOS 27.2.1 上未跑完。原始日志记有 104 条通过和 21 条失败，随后 AskCoachVisibilityTests 经 ViewInspector 0.10.3 的 GeometryProxy.init() 触发 unsafeBitCast，进程以 signal 5 退出。在仅应用第 0 项编译修复的基线副本上，也复现相同崩溃，以及同一组的本地化和视图查找断言失败。
- iOS 采用工作树内临时的纯测试 workspace，以 StudentKitTests 为唯一 testable，关闭并行模拟器克隆。宿主 App 工程的自动 StudentKit scheme 没有 test bundle。此验证配置只存在于忽略的 `.build/verify/`，未改工程、依赖或测试计划。
- 指定模拟器全量命令为 `xcodebuild -workspace .build/verify/StudentPackage.xcworkspace -scheme StudentKitValidation -configuration Debug -destination 'platform=iOS Simulator,id=7540ED27-FF4D-4FE5-8532-57AFF883E685' -parallel-testing-enabled NO -testLanguage zh-Hans -testRegion CN test`。按 xcresult 顶层测试计数，1459 项中 1432 通过、27 失败、0 跳过。补片回调回归已转绿。MCP 在 300 秒后返回超时，底层 xcodebuild 继续完成，数字取自最终 xcresult。
- 基线对照使用相同模拟器、语言、运行参数与第 0 项编译修复。基线共 1451 项，1423 通过、28 失败。按 xcresult 的 testIdentifierString 对比，候选的 27 个失败全部也在基线失败，多数为多语言文案断言，另有周日历法和邀请码控件断言。基线另有 1 个网络采样计时用例失败。候选新增 8 个测试函数全部通过。
- 27 个改动 Swift 文件分别执行 `xcrun swift-format lint --strict --configuration .swift-format` 和 `swiftlint lint --strict --quiet --no-cache`，均为 0 违规。`git diff --check` 通过，源码和测试内临时日志标记匹配数为 0。整仓检索保留了输入任务卡自身的字面示例。没有字符串目录改动。

卡内专项命令如下。宿主实跑 13 个测试函数，全部通过，其中 4 个参数化函数共校验 11 个参数样例。

```sh
swift test --package-path Modules/StudentKit --no-parallel --filter \
  'nativeExportInterruptionsSkipTranscodeRetry|foregroundDuringInterruptedExportUnwindStillRecovers|interruptedExportResumesFromOriginal|unreadableAudioExportsOnlyVideo|eligibleAACAudioUsesPassthrough|[Ss]urround|[Mm]ultichannel|dayRetryIncludesLegacyDateAndSkipsUnrelatedFailures|rowRetryBindsPendingVideoToCanonicalSet|diskFullPartFailureIsActionable|missingForegroundPartDoesNotCreateUploadTask|[Pp]artialExport|[Dd]eterministicExport|uploadManagerRetainsManagedSourceAfterExportFailure|deterministic4xxFailsOnceAndSendsAggregatedNotification|restoringDayVideoDoesNotPromptForAnotherDaysMissingFile'
```

## 模拟器现场

覆盖安装前后沿用同一数据容器，保留已有 3 条历史附件，训练首屏可展开组行、打开编辑器。相册验收走实际 picker、AVFoundation 导出和磁盘仓储，服务端使用 DemoStudent 自带的 loopback。验收媒体通过测试包现有相册保存入口放入指定模拟器，正式候选资源保持原样。

60 秒、1080×1920 相册片点上传后立刻按 Home。首次持久化快照为 pending、大小 0、重试计数 0；7 秒后同一附件、同一训练组已 uploaded，15,524,917 字节，重试计数 0。此例未观察到半成品丢弃；单凭 Home 操作不能确认进入后台。

118 秒 4K/60 fps 的第二条视频从相册进入实际导出。启动系统「设置」后可看到返回 MeetPR 的系统入口。10:08:19 同一附件为 pending，仍有 1,159,783 字节的写入临时文件；10:08:23 只剩 3,026,210 字节原片。附件状态、所属组和失败计数均未改变。用 XCTest 激活已在后台的原进程，确认 application.state 从 2 变为 4。首次实测未开始新一代导出，定位到 DemoStudent 在学生子视图创建 demo manager，而 RootView 的前台恢复接线收到 nil。给 demo 组合根显式传入同一套 VideoUploadServices，沿用正式版现有的 scenePhase 入口。

修正 demo 接线后覆盖安装。冷启动自动拾起上一轮中断的同一原片。导出开始即再次进入系统「设置」，等未提交的成片被清理后，用临时 UI 测试将仍在后台的 MeetPR 原进程带回前台。操作中没有点视频重试。下表均取自同一附件 `74E4D962-FD4E-4FA2-B73F-035C80503150`、同一训练组 `0F04F9C8-FF8A-45D3-8423-5E438C5C2012` 的磁盘记录。

| 时间（UTC） | 训练视频状态 | 文件与结果 |
|---|---|---|
| 10:13:01 | pending，第 3 代 | 冷启动重新导出，已有临时成片，原片 3,026,210 字节。 |
| 10:13:28 | pending，第 3 代 | 在设置页时已写入临时成片 353,052 字节。 |
| 10:13:31 | pending，第 3 代 | 半成品被删除，只剩原片；持久化大小和重试计数均为 0。 |
| 10:14:16 | pending，第 5 代 | 激活原进程后从同一原片重新导出，新临时成片已达 1,167,325 字节。 |
| 10:14:22 | uploaded | 原组送达，最终成片 1,406,048 字节，失败重试计数 0。 |

前台恢复 UI 测试 1/1 通过，确认进程从后台进入前台，并等到硬拉第 2 组按钮读作「已附视频」。[回前台后的训练行](evidence/2026-12-10-video-chain/resumed.jpg)

## 收货边界

本卡要求的 StudentKit 全量绿仍未达成，基线对照与完整数字见上。主会话复验优先看 4K 片中断后回到原组、旧日期附件的横幅计数与按钮，以及超时长待绑定记录是否仍保留原片。磁盘满用写分片故障注入验证，未填满模拟器磁盘。本次现场送达使用 demo 服务。

## 第一轮收货返修（2026-12-10）

五条审查意见均已复现。以下红测在对应修复落地前运行。B1、B2、B4、B5 与元数据用例经过真实 manager，网络服务由测试替身提供。B3 使用含有可解码 AAC 音轨的真实视频，故障注入在共享 writer 的音频 append 边界。

| 项目 | 修复前的测试结果 | 返修后的行为 |
|---|---|---|
| B1 后台小档失败 | `failedLowExportSchedulesNormalPartsInSameWake` 的打断样例取消旧分片后，实排 0 个。 | 同一次唤醒从正常档排回第 2 片，保留 remote ID 和已确认的 ETag。打断时可再试小档，确定性小档错误置 `lowUnavailable`。后台开始导出本身不会把普通失败改判为打断。两个样例均通过。 |
| B2 前台打断、连续打断 | `foregroundInterruptionRetriesWithoutAnotherActivation` 等待送达超时。`repeatedInterruptionsEventuallyRequireManualRetry` 第四次打断仍 pending，通知为 0。 | 按附件持久化连续打断次数，兼容无此字段的旧记录。允许连续自动重试 3 次，第四次打断转失败并通知一次，仍保留原片。前台按已有退避表安排定时器，正式配置前三次为 60、120、300 秒。导出成功或手动重试会重置计数。 |
| B3 共享 writer 失败误伤音轨 | `videoEncoderFailureReportedByAudioAppendKeepsOriginalFailure` 注入视频编码器故障后，旧逻辑实际写出了无声文件。 | 音频 append、reader/writer 设置及共享 reader 读失败须取得音轨专属证据。健康 AAC 保留原失败并清理产物；已确认缺少音频格式的片仍可仅导出画面。读取音轨列表出错也会保留失败。两个真实媒体用例均通过。 |
| B4 通知点开后的无关记录 | `notificationSkipsUnrelatedPendingDraft` 两例均红。原片存在时出现处理错误，缺片时出现换片提示。 | 通知批量重试在请求换片或解析绑定前，先跳过与当前草稿不匹配的待绑定记录。按日横幅沿用原筛选；对应横幅回归通过。 |
| B5 前台分片文件消失 | `missingForegroundPartDoesNotCreateUploadTask` 报错类型不符。`missingForegroundChunkRegeneratesAndDeliversWithoutFailure` 首轮只分片一次，事件流出现 failed。 | 创建前台 PUT 前发现分片缺失时抛 `URLError(.fileDoesNotExist)`。测试实际删除分片，真实 uploader 返回可恢复错误，manager 第二次写出原内容并送达；全程未出现 failed，缺片时创建任务数为 0。 |
| 音频检查占用协作线程 | 核对 `copyNextSampleBuffer()` 原来直接在异步调用方循环至全轨结束。 | 音频专属 reader、输出和同步读样本循环由 utility 队列上的单个工作项持有。调用方异步等待；取消标志可在每个样本边界终止读取。本轮覆盖音频判定，未作长片解码耗时基准。 |
| Pipeline 元数据错误类型 | `exportMetadataPreservesTypedUploadFailure` 向第二次时长读取注入 `remoteTerminalState`，原包装让记录直接 failed。独立复核另发现 `metadataCancellationWhileTaskIsLiveRetriesExport` 超时。 | 目录、时长、成片大小统一记录分步诊断，一般错误恢复 `.uploadError` 类型；保留 ENOSPC 和打断的专门分类。父任务取消时退出，底层独立取消时进入有上限的导出重试。两条均自动送达。 |

**本轮独立复核**　Standards 与 Spec 两路均发现底层单独取消的缺口。Standards 还指出网络恢复中重复的 generation 检查。补红测、修复并删除重复判断后，两路只读复审均通过。

**宿主专项**　21 个测试函数通过，0 失败、0 跳过。覆盖本轮新增的 8 个函数和上一轮的 13 个函数；参数化样例计在所属函数内。复现命令如下。

```sh
swift test --package-path Modules/StudentKit --no-parallel --filter 'failedLowExportSchedulesNormalPartsInSameWake|foregroundInterruptionRetriesWithoutAnotherActivation|repeatedInterruptionsEventuallyRequireManualRetry|videoEncoderFailureReportedByAudioAppendKeepsOriginalFailure|notificationSkipsUnrelatedPendingDraft|missingForegroundChunkRegeneratesAndDeliversWithoutFailure|exportMetadataPreservesTypedUploadFailure|nativeExportInterruptionsSkipTranscodeRetry|foregroundDuringInterruptedExportUnwindStillRecovers|interruptedExportResumesFromOriginal|unreadableAudioExportsOnlyVideo|eligibleAACAudioUsesPassthrough|[Ss]urround|[Mm]ultichannel|dayRetryIncludesLegacyDateAndSkipsUnrelatedFailures|rowRetryBindsPendingVideoToCanonicalSet|diskFullPartFailureIsActionable|missingForegroundPartDoesNotCreateUploadTask|[Pp]artialExport|[Dd]eterministicExport|uploadManagerRetainsManagedSourceAfterExportFailure|deterministic4xxFailsOnceAndSendsAggregatedNotification|restoringDayVideoDoesNotPromptForAnotherDaysMissingFile|metadataCancellationWhileTaskIsLiveRetriesExport'
```

**17e 验证**　Xcode 27.2（27B52），唯一目的地为 iPhone 17e-26.5-temp。最终使用新的 DerivedData 编译整套测试，xcresult 顶层共 1467 项，1440 通过、27 失败、0 跳过。8 个本轮新增函数均通过。按 `testIdentifierString` 比对，27 个失败与上一轮候选完全相同，也全都在发版基线失败。按 `Features/VideoUpload` 目录中的测试函数匹配 xcresult，共 289 项，288 通过，唯一失败是已有的 `SetEntryVideoPlayerTests/setOrdinalIsInterpolatedInBothLanguages()` 双语断言。第一次增量全量运行另有一个 `AllDayVideoReplayTests/uploadingTurnsFromGrayToGreenAndSurvivesDayCompletion()` 在测试替身内崩溃；最终干净构建该项通过。未确认那次崩溃的根因。

```sh
udid=7540ED27-FF4D-4FE5-8532-57AFF883E685
xcodebuild -workspace .build/verify/StudentPackage.xcworkspace -scheme StudentKitValidation \
  -configuration Debug -derivedDataPath .build/verify/Round1Derived \
  -destination "platform=iOS Simulator,id=$udid" -parallel-testing-enabled NO \
  -testLanguage zh-Hans -testRegion CN test
xcodebuild -project MeetPR.xcodeproj -scheme MeetPR-DemoStudent -configuration DemoStudent \
  -derivedDataPath .build/DerivedData -destination "platform=iOS Simulator,id=$udid" build
```

App 编译成功，0 个错误。XcodeBuildMCP 的最终本机结果包为 `test_sim_2026-12-10T10-34-31-377Z_pid83264_262c92e0.xcresult`。改动的 31 个 Swift 文件严格 lint 及格式检查均为 0 违规，`git diff --check` 通过。发版候选继续使用本卡在 NEXT-RELEASE 中已有的一行。

```sh
(git diff --name-only -- '*.swift'; git ls-files --others --exclude-standard -- '*.swift') > .build/verify/swift-files
xargs swiftlint lint --strict --quiet --no-cache < .build/verify/swift-files
xargs xcrun swift-format lint --strict --configuration .swift-format < .build/verify/swift-files
git diff --check
```

**仍需现场关注**　上一轮的 118 秒 4K 同组恢复见上方实测记录。本轮后台弱网切档使用真实 manager、受控服务和故障注入，尚无系统 URLSession 唤醒后到真实后端的送达实录。建议在指定 17e 上重点核对以下场景。

- 学员把 App 留在后台，小档失败后，原会话的后续正常档分片是否继续发送，教练能否收到同一组的完整视频。
- 跨日点通知时，昨日找不到草稿的待绑定视频保持静默，当天横幅计数与重试入口一致。
- 试听有正常音轨的长片，并观察真正音轨损坏时仅保留画面的行为。长片音频探测的耗时与线程占用未做性能采样。

## 换片后的批量重试与旧 transfer 解码（2026-12-10）

日期页换片结束时，训练组仍在加载，按日期选出的另一条待绑定记录有原片却没有可用草稿。基线回归在 `videos.lastErrorMessage == nil` 处失败，实际为 “Could not process video. Try again”。批量重试读完本地文件状态后，按当前训练日匹配草稿，再决定是否弹出换片或执行绑定。这样等待读取期间切日也会重新核对。已绑定记录沿用原重试路径。新用例确认保留原记录且没有换片或处理失败提示。

旧 JSON 固定样本包含完整的旧版 `transfer`，省略 `consecutiveExportInterruptions`。解码后该值为 nil，仍使用原有弱网标记、小档、重启数、诊断码和较晚的重试截止时间。兼容性用例在现有解码器上直接通过。

```sh
.build/verify/student-test --no-parallel --filter replacementRetryWaitsForPendingSetDrafts
.build/verify/student-test --no-parallel --filter 'replacementRetryWaitsForPendingSetDrafts|notificationSkipsUnrelatedPendingDraft|dayRetryIncludesLegacyDateAndSkipsUnrelatedFailures|rowRetryBindsPendingVideoToCanonicalSet|restoringDayVideoDoesNotPromptForAnotherDaysMissingFile'
CLANG_MODULE_CACHE_PATH="$PWD/.build/verify/cache" swift test --package-path Modules/CoreModels --disable-sandbox --scratch-path .build/CoreModels --filter videoAttachmentDecodes
```

第一条修前 1 项失败。修后第二条 5/5 通过，第三条 2/2 通过。
