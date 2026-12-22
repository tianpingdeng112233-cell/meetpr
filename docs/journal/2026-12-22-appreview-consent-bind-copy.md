# 2026-12-22 · 撤回隐私政策同意与绑定教练入口

按 David 已批准的送审修改卡实施，目标 1.0 (52)，P1。基底 `origin/release/1.0` @ `dff241d9`，工作树 `feat/appreview-consent-bind-copy`。仅交付工作区改动。

## 范围和验收

- 国内轨学员设置的「帮助与关于」中，在「隐私政策」与「系统权限」之间增加「撤回隐私政策同意」。海外轨、无退出能力的页面不显示。取消无副作用，确认才撤回并退出。
- 撤回后清除本机同意，停止记录及上报，丢弃未发送的使用数据。退出期间不显示隐私提示。若进程中断且登录态仍能恢复，下次启动须重新询问。同意后恢复记录。
- 未绑定时训练、教练、成长的邀请卡显示「绑定教练」，资料卡教练行显示「去绑定」。保留待确认文案、输入页、解绑提示与常见问题。
- 测试入口为 AppShell 的 Session、StudentKit 的设置组和邀请卡、三语资源表。验收方负责整 App 构建、模拟器及真实界面验收。

## 范围外

不改隐私版本、伤病授权、账号删除、训练计划、待同步组、视频存储、依赖、构建号和 tag。不提交、不推送、不切换分支。

## 改动文件

- **AppShell**　[AnalyticsRootModifier.swift](../../Modules/AppShell/Sources/AppShell/AnalyticsRootModifier.swift)、[PrivacyConsent.swift](../../Modules/AppShell/Sources/AppShell/PrivacyConsent.swift)、[RootView.swift](../../Modules/AppShell/Sources/AppShell/RootView.swift)、[AuthConsentTests.swift](../../Modules/AppShell/Tests/AppShellTests/Auth/AuthConsentTests.swift)
- **Analytics**　[Analytics.swift](../../Modules/Analytics/Sources/Analytics/Analytics.swift)、[AnalyticsCore.swift](../../Modules/Analytics/Sources/Analytics/AnalyticsCore.swift)、[CollectionPermit.swift](../../Modules/Analytics/Sources/Analytics/CollectionPermit.swift)、[EventQueueStore.swift](../../Modules/Analytics/Sources/Analytics/EventQueueStore.swift)、[AnalyticsAPITests.swift](../../Modules/Analytics/Tests/AnalyticsTests/AnalyticsAPITests.swift)
- **StudentKit**　[StudentBindingInvitation.swift](../../Modules/StudentKit/Sources/StudentKit/Features/Bind/StudentBindingInvitation.swift)、[ComplianceSettingsGroup.swift](../../Modules/StudentKit/Sources/StudentKit/Features/MyProfile/ComplianceSettingsGroup.swift)、[MyProfileView.swift](../../Modules/StudentKit/Sources/StudentKit/Features/MyProfile/MyProfileView.swift)、[ProfileSettingsContent.swift](../../Modules/StudentKit/Sources/StudentKit/Features/MyProfile/ProfileSettingsContent.swift)、[Localizable.xcstrings](../../Modules/StudentKit/Sources/StudentKit/Resources/Localizable.xcstrings)、[StudentRootView.swift](../../Modules/StudentKit/Sources/StudentKit/StudentRootView.swift)、[StudentStrings.swift](../../Modules/StudentKit/Sources/StudentKit/StudentStrings.swift)、[UnboundShellTests.swift](../../Modules/StudentKit/Tests/StudentKitTests/Features/Bind/UnboundShellTests.swift)、[ProfileDetailPagesTests.swift](../../Modules/StudentKit/Tests/StudentKitTests/Features/MyProfile/ProfileDetailPagesTests.swift)
- **发布记录**　[NEXT-RELEASE.md](../../NEXT-RELEASE.md) 和本篇日志。

## 先红后绿

在当前工作树用 XcodeBuildMCP 串行跑 macOS SwiftPM 测试。下列编号是本机原始测试日志的文件名末段。失败轮按 Swift Testing 原文计数，参数组合与断言数不计为独立测试。

### StudentKit

- `unboundInvitationUsesSeparateCardAndProfileActions` 在原实现上报 6 处不符，涉及资料卡与 5 种卡片提示（`32d6219d`）。首次 MCP 调用等待 300 秒超时，后台编译和测试正常结束，按原始日志核对。拆键后该项通过，设置组四种组合仅国内且有退出能力时缺行和分隔线（`53481aa5`）。
- 加行后四种组合全过。接确认框前，按钮缺少 alert，三语标题、正文、确认按钮缺 9 条译文（`b8d79477`）。接入后定向 26/26 通过（`2283a323`），含取消、确认及按钮角色、原有账号操作、直接退出后待同步组仍在、未绑定时后台唤醒保留待完成记录。
- 最终复跑增加 `RetainedVideoCleanupPolicyTests` 的 7 项，覆盖待传、上传中和失败视频的保留策略。合计 **33/33 通过**（`eb003888`），未跑 StudentKit 全量。最终筛选为 `profileSettings|unboundInvitation|gateRendersExpectedShellCard|unboundGateHasNoSettingsEntry|studentRootViewInitializes|StudentStringsTests|SetSyncLogoutTests|logoutCleanup|backgroundWakePreservesUnboundStudentsPendingCompletion|RetainedVideoCleanupPolicyTests`。
- 逐键核对资源，5 个新键共 15 条译文与批准稿一致，取消复用现有键。旧键已移除，其余 1,571 个键与基底相同。

### Analytics

- `withdrawalCancelsUploadAndDropsPendingUsageData` 在仅停采时发现请求未取消、重读磁盘仍有待上报事件（`b8c77035`）。取消请求并删除统计目录后通过（`b324bbc8`）。增加已排队的迟到写入，复现目录被重建（`521eac5e`）。写入与撤销使用同一许可互斥后全包 36/36 通过（`9f45d38a`）。

### AppShell

- `withdrawingPrivacyConsent` 最初仅调用普通退出，4 处断言失败（`14805c4a`）。在退出清理钩子中，凭证尚在，重建同一偏好域的 Session 仍被当成已同意。撤回改为清掉版本键和历史布尔键，沿用 `2026-12-15` 版本，不写拒绝值。当前会话在同一主线程任务中进入 `logout()`，经 `.authenticating` 到 `.anonymous`，两次状态变更都不弹提示。清理中重建的已登录会话需要重新确认。
- 上述场景转绿后，离线事件仍在磁盘，重新登录后混入新记录，2 处失败（`c6120a5b`）。接入停采、取消上传和丢弃后 2/2 通过（`ded540f7`）。同一国内邮箱登录表单未勾选时仍为匿名且停采，勾选并成功登录后恢复同意，新的统计队列只含新记录。
- `interruptedWithdrawal` 模拟刚清同意、尚未清队列时被杀，旧队列标识被复用且旧记录仍存在（`d7bb8951`，2 处失败）。现在 live 启动时没有决定记录就清理遗留统计目录，仅启动时已有有效同意且恢复原登录态才复用原队列。首轮全包 171 项通过、1 项跳过（`326c0f94`）。

## 独立审查与返修

- **Standards** 首轮 0 个阻塞项、2 条建议。已拆分许可锁和写盘锁，先撤销许可、取消请求，再等最后一次写盘结束。测试改为装好取消处理器才标记请求已开始。复审 0 项未决。Analytics 复跑 36/36 通过（`f6d4df36`）。
- **Spec** 首轮 1 项。自动退出可能先于确认按钮的异步任务完成。增加 `logoutFirst` 参数，仅抢先退出分支报 5 处失败（`c5809b22`）。改为始终清同意并停采丢弃，只在仍登录时调用 `Session.logout()`。两种时序都通过（`d850a550`），复审 0 项未决。AppShell 复跑 171 项通过、0 失败、1 项跳过（`7a656cfd`），跳过项为教练端开关关闭时的 `enabledCoachAppRestoresCoachDestination`。

## 验证边界

本轮 17 个 Swift 文件通过 `swiftlint lint --strict --no-cache`（0 违规）和 `swift format lint --strict --configuration .swift-format`。`git diff --check` 通过。编译日志仍有既有警告，包括 ProfileDetailPagesTests 中原有的多余 `try`。三个包本次生成的 `.build` 和两份忽略的临时 `Package.resolved` 已清理，未清共享缓存。

统计清理只操作应用的 `analytics` 目录。撤回确认后直接调用现有会话退出逻辑，不再询问是否先上传待同步组。未调用账号删除、训练或视频删除接口。已发到服务器的数据无法由本机撤回。

本地测试使用隔离的偏好域、内存登录凭证、临时磁盘队列和替身网络。中断由旧凭证尚在时重建会话与预置残留队列模拟。未构建整 App、未跑模拟器、未做真机杀进程、实际联网或带待同步组及在传视频的端到端退出与重登。系统弹窗布局与登录页跳转由验收方实机或模拟器复核。

## 返修 1

按 David 本轮要求，撤回与普通退出共用待同步组询问，取代上文「不再询问」的说明。仅改 StudentKit 的 `StudentRootView`、`ComplianceSettingsGroup`、`StudentSetSyncSession`、`StudentSetSyncHost` 和 `SetSyncLogoutTests`。沿用 `SetSyncLogoutDialog` 的标题、正文和三个按钮，未改文案或队列存储。

### 入口清单

按 [RootView](../../Modules/AppShell/Sources/AppShell/RootView.swift) 的 `studentEntry`、`bindGatedStudentRoot` 和 [BindGateView](../../Modules/StudentKit/Sources/StudentKit/Features/Bind/BindGateView.swift) 的状态分支核对。

| 入口 | 确认撤回后的路径 |
| --- | --- |
| 已绑定带教学员，含有聊天和无聊天两条路径 | `.bound` → `content` → `trainingServices` → `StudentSetSyncHost` → `requestLogout(perform:)` |
| 自练学员 `.selfTrainStudent` | 跳过绑定门，仍经 `trainingServices` 和同一 Host 询问 |
| 未绑定或等待教练确认的空壳 | `.needsCode` / `.pendingAcceptance` → `shell` 直接进学员根视图，没有 Host，继续暂停训练同步。确认后直接调用撤回回调 |
| 评估、问卷、欢迎、加载与失败页 | 无这条设置入口，原有退出路径不变 |
| 海外轨、无退出能力或未注入撤回回调的预览与演示入口 | 不显示撤回行 |

「我的」tab 显式传递可选的同步会话。没有待同步组就立即撤回。有待同步组时，先上传会等全部确认后再撤回，直接退出会保留本机该账号的队列。两者都调用原有 `Session.withdrawPrivacyConsent()` 清同意、停采、丢弃待发使用数据并退出，随后清训练提醒。取消会清掉待执行动作和监听，保留登录、同意、采集与提醒。解绑仍须传完，只执行解绑，没有直接退出按钮。

### 验证与独立审查

- **先红后绿**　先把原先直接执行的回调移到新测试入口。`withdrawalWaitsForAllPendingSets` 在有两组待传时发现回调已执行且未显示询问，1 项测试报 2 处失败（`bb64f700`）。接入统一待执行动作后，撤回只在待传数为 0 时执行一次（`ca475bea`）。补齐其余分支后筛选 16/16 通过（`7299ce33`）。
- **Standards**　独立初审和复审均为 0 项。
- **Spec**　初审发现 1 项。点「直接退出」后若凭证失效使 Host 先消失，异步任务取不到撤回动作。加 `hostDisappears` 参数后，仅立即消失分支撤回 0 次（`0146e9fa`）。现在点击时先取出动作再停止同步，两个时序均只撤回一次。复审 0 项未决。
- **最终筛选**　XcodeBuildMCP 串行运行 macOS SwiftPM，StudentKit **16 项通过，0 失败，0 跳过**（`476ea3e8`）。新增 5 项测试，覆盖空队列、两组传完、直接退出后换账号隔离及原账号续传、上传前或上传中取消、取消后双向切换退出动作。另覆盖普通退出、解绑和重绑、设置确认与可见性、学员根视图、空壳与后台唤醒。筛选为 `SetSyncLogoutTests|studentUnbindWaitsForAllPendingSets|profileSettingsWithdrawal|profileSettingsAppearanceBlocksAndSignOutUseExistingActions|studentRootViewInitializes|gateRendersExpectedShellCard|backgroundWakePreservesUnboundStudentsPendingCompletion`。
- **负载和清理**　每次测试前检查 `uptime`，超过 40 时每 60 秒复查。首轮等 4 分钟（112.10 → 33.83），时序复现等 2 分钟（88.38 → 23.44）。五次开跑时的 1 分钟负载依次为 33.83、25.04、15.12、23.44、29.36。已清除本轮生成的 StudentKit `.build`（约 1 GB）和 `Package.resolved`，保留共享缓存。
- **静态检查**　工作树全部 20 个改动的 Swift 文件通过 `swiftlint lint --strict --no-cache` 和 `swift format lint --strict --configuration .swift-format`，`git diff --check` 通过。编译仍有既有警告，如 `VideoUploadServices.swift` 的捕获提示。

### 未验到的部分

本轮未改 AppShell 或 Analytics，按要求未重跑。复核上轮 AppShell 日志 `7a656cfd`，撤回、登录先失效和中断恢复测试均通过。本轮验证到 StudentKit 的回调边界，使用内存存储和替身发送函数。入口路径经代码核查，未跑全包、整 App 构建、模拟器或真机，未实测连续弹窗、真实联网重登续传和使用数据清理的端到端联动。
