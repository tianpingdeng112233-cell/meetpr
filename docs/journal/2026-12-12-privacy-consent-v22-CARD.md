# 任务卡：隐私政策 v2.2 —— 使用数据说明按版本重弹 + 相册视频去掉拍摄地点（iOS）

先读仓根 `CLAUDE.md` 顶部发版路标、`AGENTS.md`、`CONTEXT.md`，再读本卡。

- 仓库：`/Users/david/Projects/apps/MeetPR-wt-privacy22`，分支 `feat/privacy-consent-v22`（基于 `origin/release/1.0`@8df675eb）。只在这棵工作树里写，**不要 commit、不要 push、不要开 PR**。本卡是 Claude 派的任务卡，走 feature 分支 + PR（base = `release/1.0`），不是 `AGENTS.md` §发版直推流的「David 直驱小修」，那节「当前分支必须是发版线」的开工自检不适用，就在当前分支实装；直推流里与分支无关的纪律（原子改动 / lint / 模拟器）照守。`docs/CODEX-JOURNAL.md` 与 `NEXT-RELEASE.md` 不要动。
- 级别：T2（改同意逻辑）。进下一个 iOS 内测包 1.0(50)。
- 模拟器：只准用 `iPhone 17e`（UDID `215ACED4-6274-47FA-8F65-0BEF6979DF72`）。不要新建模拟器，不要用 iPhone 17 / iPhone 17 Pro / MeetPR-CI。
- 守仓内 `.swiftlint.yml` + `swift-format --strict`（阈值以仓内配置为准）。
- 交付物：工作区里的改动 + 本卡同目录的 `docs/journal/2026-12-12-privacy-consent-v22.md`（做了什么、测试先红后绿的证据、B 部分实测结论与命令、未决项）。

## 背景

隐私政策从 v2.1 改到 v2.2，属于实质变更。政策第 11 节、用户协议第 10 节承诺：实质变更时在 app 内显著提示并重新征得同意。David 12/12 拍板：两端的首启隐私弹窗要能**按版本重弹**；另外，政策写了「不收集精确地理位置」，但从相册选的视频可能自带拍摄地点，要实测，带出就在上传前剥离。

## A. 使用数据说明按版本重弹

现状：`Modules/AppShell/Sources/AppShell/AnalyticsRootModifier.swift` 只存布尔 `meetpr.analytics.privacy_notice_confirmed`（第 68–72 行），没有版本概念，政策改了老用户不会再弹。弹窗 `AnalyticsPrivacyNotice.swift` 只有隐私政策链接，没有用户协议链接。安卓端已经是「存已同意的版本号、不等就重弹」，iOS 对齐它。

要做：
1. **存版本号**。新增一个当前法律文本版本常量（放在 `AppShell` 或 `Networking/LegalLinks.swift` 旁，二选一，就近即可），值先用 `"2026-12-12"`，紧挨着写注释：`// 隐私政策 v2.2 生效日（meetpr-site#21）；已于 2026-12-12 部署生效；若再改版须同步改这里与安卓 src/analytics/legal.ts`。确认时把这个版本号写进新键 `meetpr.analytics.privacy_notice_accepted_version`。
2. **判定**。`live` 模式下：已存版本号 == 当前常量 → 不弹；其余一律弹。老键布尔为 `true` 但没有版本号的（即所有已装老用户）视为旧版本，**升级后弹一次**。同意后旧布尔键可以留着不删，但判定不再看它。非 `live` 模式（demo / 测试）行为不变。
3. **隐私闸门**。重弹期间埋点照现有逻辑关闸（`configure(... privacyNoticeConfirmed:)` 传 false），同意后 `Analytics.shared.confirmPrivacyNotice()` 开闸。不得让重弹期间的事件丢失或越闸上报，以现有队列行为为准。
4. **弹窗补用户协议链接**。在隐私政策链接旁加「用户服务协议」链接：CN 轨 `LegalLinks.terms(for: .china)`（`https://meetpr.cn/terms/`），Global 轨用现有 Global 用户协议地址（`LegalLinks.terms(for: .global)`）。文案复用现有 `auth.serviceTerms` 键（不新增重复键）。链接放在正文滚动区之外，和隐私政策链接同一个区域，沿用 `.inAppWebLinks()`。
5. **按钮**。保留唯一的「知道了」按钮，不加拒绝/退出（iOS 不允许主动退出 app，现状也没有拒绝路径）。
6. **正文文案**（只改 CN 轨键 `appShell.privacy.analytics.body`，三种语言都改；Global 轨键不动）：

（文案见下方「附：文案」一节）

7. 交付红线：带历史的老用户升级后第一屏能看到弹窗；点「知道了」后一切照旧（登录态、当天训练、本机待同步记录与在传视频都不受影响）；弹窗期间其它弹层照现有 `isStudentPresentationBlocked` 机制让路。

测试 seam（先红后绿，优先复用现有 seam）：
- 把「该不该弹」抽成一个可注入 `UserDefaults` 的纯判定（例如 `AnalyticsRootModifier.shouldShowNotice(mode:defaults:)` 或一个小的 store 类型），在 `Modules/AppShell/Tests/AppShellTests/` 下加测试：新装（无键）→ 弹；老用户（仅布尔 true）→ 弹；存了旧版本号 → 弹；存了当前版本号 → 不弹；非 live → 不弹；确认后写入当前版本号。
- 复用 `AnalyticsPrivacyNoticeTests.swift`：两个构建轨都能找到隐私政策链接和用户服务协议链接，且都不在 ScrollView 里；`analyticsPrivacyCopyUsesAccountLifetimeInBothTracksAndLanguages` 继续通过（新文案保留「账号存续期间」「无法识别你的匿名记录」）；新增断言 CN 轨三种语言正文不再含「匿名设备标识 / anonymous device identifier / 不出境 / transferred overseas」，并含「与你的账号关联 / linked to your account」。
- 模拟器验收（iPhone 17e，Debug 连 CN staging 即可）：
  1. 先装 `origin/release/1.0` 的包，走完首启弹窗点「知道了」并登录一个学员账号（造号走仓内现有测试账号流程，密码不入文件）。
  2. 不卸载，覆盖安装本分支的包 → 截图：第一屏出现弹窗，带两条链接；点「用户服务协议」能打开 `meetpr.cn/terms/`。
  3. 点「知道了」→ 截图：回到原来的页面，仍是登录态。杀进程再开 → 不再弹。
  截图放 `docs/journal/evidence/privacy-consent-v22/`。

## 附：文案

iOS 版（有体验反馈、崩溃信息）：
- zh-Hans：为改进训练流程，MeetPR 会收集产品交互、安装标识，以及你主动填写的反馈文本；登录后，这些使用数据会与你的账号关联。数据仅用于产品功能，存放在中国境内的阿里云，不接入第三方统计 SDK，也不用于追踪或广告。账号存续期间我们会保留这些数据；删除账号后，它们会与你断开关联，成为无法识别你的匿名记录。卸载会清除安装标识。你可以随时联系我们单独删除使用数据，也可以删除账号。
- zh-Hant：按 zh-Hans 逐句转繁体（帳號、資料、阿里雲、解除安裝……沿用现有繁体条目的用词）。
- en：To improve the training experience, MeetPR collects product interactions, an installation identifier, and feedback text you choose to provide. Once you sign in, this usage data is linked to your account. It is used only for product functionality, stored on Alibaba Cloud in mainland China, not shared with third-party analytics SDKs, and not used for tracking or advertising. We keep it while your account exists; if you delete your account, it is unlinked from you and becomes anonymous records that can no longer identify you. Uninstalling clears the installation identifier. You can contact us at any time to delete your usage data on its own, or delete your account.

安卓版（没有体验反馈输入，所以不写反馈文本）：
- zh：为改进训练流程，MeetPR 会收集产品交互和安装标识；登录后，这些使用数据会与你的账号关联。（其余同 iOS 版第二句起）
- en：To improve the training experience, MeetPR collects product interactions and an installation identifier. Once you sign in, this usage data is linked to your account. （其余同 iOS 版 en 第三句起）

Global 轨正文（iOS `appShell.privacy.analytics.body.global`、安卓 `appShell.privacy.analytics.body`）不在本卡范围，不改。

## B. 相册视频的拍摄地点（先复现，带出才修）

现状线索（Claude 已在本机 macOS 上验证）：用 AVFoundation 造一段带 `mdta/com.apple.quicktime.location.ISO6709` 的 .mov（与 iPhone 相机写法相同），分别用 `AVAssetExportPresetPassthrough`（同 `PassthroughVideoTrimExporter.swift`）和 `AVAssetExportPresetHighestQuality`（同 `ChatUI/VideoBadgeExporter.swift`）导出，**两者输出都原样保留了位置、机型、拍摄时间**。导出代码里都没有设置 `exportSession.metadata` / `metadataItemFilter`。还没验证的两段：系统相册选择器交给 app 的文件本身带不带位置；以及有没有「不剪辑就直接传原文件」的分支。

1. **复现（必须先做，命令要能对这个问题「红」）**：
   - 造测试视频：可直接用 `/private/tmp/claude-501/s/702230868716/scratchpad/gps/cam.mov`（4 秒，带位置 +30.2741+120.1551），或按同样方法自己造。`xcrun simctl addmedia 215ACED4-6274-47FA-8F65-0BEF6979DF72 cam.mov` 放进 iPhone 17e 相册，导入后先确认「照片」里这段视频显示了地点。
   - 逐条追出「从相册选视频 → 上传」的全部路径：**训练组视频**（学员在某组上从相册选）和**聊天视频**（`StudentKit/Features/Coach/StudentChatVideoPicker.swift` → ChatUI）。每条路径列出：选择器怎么取文件、经过哪些导出/转码、有没有直接传原文件的分支（不剪辑、文件小、导出失败回退等）。
   - 在 app 里分别走两条路径上传，然后拿到服务端存的那份（用 app 自己拿到的播放地址或后端接口下载回来），`exiftool -G1 -a -s <文件> | grep -i -E "gps|location|ISO6709"` 和 `ffprobe -show_format -show_streams` 看位置是否还在。命令与输出摘要写进 JOURNAL。
   - 如果两条路径都**没**带出位置：不改产品代码，把证据写进 JOURNAL，B 部分结束。
2. **修（带出了才做）**：在上传前的统一出口剥离位置元数据，所有从相册来的视频（训练、聊天）都要经过它，包括「不剪辑直接传」的分支（这种情况下也要过一次直通导出并去掉元数据，或用等效做法）。最小做法：给导出会话设置 `metadataItemFilter = .forSharing()`（会去掉位置和设备信息、保留画面方向等必要信息），或显式把 `metadata` 设为过滤掉 `quickTimeMetadataLocationISO6709` / `commonIdentifierLocation` 后的列表；选哪种在 JOURNAL 说明理由。不得改变画质、时长、方向、音轨，不得让在传/待传的视频丢失。
   - 测试 seam（先红后绿）：复用 `Modules/StudentKit/Tests/StudentKitTests/Features/VideoUpload/PassthroughVideoTrimExporterTests.swift`；在测试里用 AVFoundation 现场生成一段带位置元数据的小视频，过导出器后断言输出没有 `quickTimeMetadataLocationISO6709` / `commonIdentifierLocation`，并断言时长与轨道数不变。聊天路径如有独立出口，在其现有测试文件旁加同样一条。
   - 修完再用第 1 步的端到端办法复测一次，证明下回来的文件没有位置。

## 不要做的事

- 不改后端；不改 Global 轨文案；不动 `MARKETING_VERSION` / build 号；`.xcstrings` 只改本卡涉及的键，Xcode 自动改写的无关条目不要留下。
- 调试日志带前缀 `[DEBUG-pv22]`，交卷前清零。
- 遇到需要产品决定的地方（文案、交互），停下写进 JOURNAL「未决项」，不要自定。
- 测试账号：在 CN staging 上自建（参照 `~/.claude/skills/testacct/SKILL.md` 的造号办法，需要一个学员 + 已绑定的教练，聊天和训练组视频才走得通）。账号与密码只留在你本次运行里，不写进任何文件、JOURNAL 或截图文字。

## 补充线索（Claude 12/12 追加，代码路径已追过，供 B 部分直接用）

- **训练组（相册）**：`VideoAttachmentSection.swift:159-162` `photosPicker(... preferredItemEncoding: .current)` → `PickedVideo.swift:66-79` 原样复制 → 每次保存都过 `PassthroughVideoTrimExporter`（直通，会保留位置）→ `VideoUploadManager+Pipeline.swift:60` `exportForUpload` → `AVFoundationVideoExporter+AudioFallback.swift:5-26` 用 `AVAssetReader/AVAssetWriter` 重写 .mp4，没设 `writer.metadata`。**AVAssetWriter 是否会自己带上位置要实测**；如果最终上传文件已经没有位置，训练路径可能本来就干净，但仍要在 JOURNAL 写清证据。
- **聊天视频（相册）**：`StudentChatVideoPicker.swift:24-27`（`.current`）→ `:144-155` 原样 `copyItem` → `prepareVideo`（101-139）只做校验和封面 → `Networking/ChatVideoUpload.swift:32-46` 分片原样上传。**全程不改字节，风险最高**，相册原片若带位置就一定带上服务器。修法需要在这里加一次去元数据的直通导出（保持 .mov/.mp4 扩展名与 MIME 一致），测试 seam 用 `Modules/ChatUI/Tests/ChatUITests/ChatVideoSendTests.swift` 或 `PickedVideoTests.swift` 旁新增。
- 后端（`origin/staging`）不做任何转码，OSS 原样存客户端传的字节。
- `VideoBadgeExporter` 只用于存相册，不在上传路径上，不用改。

## 第二轮（Claude 12/12 追加，接着第一轮的工作区做）

收货意见与决定：
1. A 部分收下（版本 2026-12-12、两条链接、文案、判定测试都对）。不用再动。
2. B 部分不再做端到端：CN 后端只有一套，现在连着商店里的真实用户，不在上面造号、传测试视频。已有证据足够下结论——训练路径最终上传的 MP4 经 `AVAssetWriter` 重写后已无位置（你第一轮的本机实测）；聊天路径把选择器交来的文件原样上传，只要原片带位置就会上服务器。所以**在客户端剥离**，与安卓同一做法。
3. 剥离做法：**原地改写，不重新封装**（仿 Android MediaProvider 的 redaction）。在要上传的那份 app 私有副本里找到位置相关的 box，用等长方式抹掉，文件长度和其它 box 偏移不变，画质、时长、方向、音轨都不受影响，也不用重新导出。至少覆盖：
   - `moov/udta/©xyz`、`moov/udta/loci`（以及 `trak/udta` 下的同名 box）→ box 类型改成 `free`。
   - `moov/meta`（mdta handler）里 `keys` 列出的 `com.apple.quicktime.location.ISO6709` 及其它 `com.apple.quicktime.location.*` 键 → `ilst` 里对应条目的值字节清零或改成空格，`keys` 里的键名等长改写成不表示位置的名字。两处都改。
   - 带 GPS 的 XMP `uuid` box：整块改成 `free`。
   - 解析失败或碰到不认识的结构：不改文件、照常上传（不能让视频发不出去），记一条不含路径和坐标的日志；这一回退写进 JOURNAL 未决项。
   - 放在聊天和训练都能用的位置（例如 `Networking` 或新建一个小的共享文件，按仓内模块依赖就近放，不新增 SPM 依赖），写成纯函数/小类型，输入文件 URL，输出改了哪些 box。必须幂等。
   - 调用点：聊天在 `StudentChatVideoPicker` 拿到 `chat-video-<uuid>` 副本之后、`prepareVideo` 校验之前（或紧接其后、进入 outbox 之前）调用；训练路径在 `exportForUpload` 产出最终上传文件之后调用一次（目前实测已无位置，这里是防将来导出方式变化，开销可忽略）。只改 app 私有副本，绝不碰相册。
   - 安卓同一套规则正在另一个工作树里实现，两端行为要一致（同样的 box 列表、同样的回退）。
4. 测试 seam（先红后绿）：
   - 在剥离器所在模块的测试目录新增单测：用 `/private/tmp/claude-501/s/702230868716/scratchpad/gps/cam.mov`（mdta ISO6709）和 `gps.mp4`（udta ©xyz）拷进测试资源当固定样本（各约 65 KB），或在测试里用 AVFoundation 现场生成；断言改写后 `AVURLAsset.metadata` 里读不到 `quickTimeMetadataLocationISO6709` / `commonIdentifierLocation` / `©xyz`；文件长度不变；`mdat` 字节相同；时长与轨道数不变（AVURLAsset 能正常加载）；再改一次结果不变；不带位置的样本字节完全不变；截断或乱码文件不抛异常、不改动。
   - 聊天路径：在 `ChatVideoSendTests.swift` 或 `StudentChatVideoPicker` 相关现有测试旁加一条，断言进入上传前的文件已无位置（或断言调用了剥离器，择现有 seam 里更高层的那个）。
   - JOURNAL 附剥离前后 `exiftool -G1 -a -s` 对比。
5. 不要做的事不变；调试日志前缀 `[DEBUG-pv22]` 交卷前清零；`DerivedData/privacy-probe` 等探针产物交卷前删掉（工作树里的 `DerivedData/` 是忽略目录，但探针文件别留）。模拟器本轮不需要用。
