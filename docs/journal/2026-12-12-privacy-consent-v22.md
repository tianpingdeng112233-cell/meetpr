# 隐私政策 v2.2 · iOS 实装与验证

工作树 `feat/privacy-consent-v22`，HEAD `8df675eb`。本轮接续已有的 AppShell 判定入口和回归测试，将测试预期从 12 月 15 日改为任务卡的生效日 12 月 12 日。接手时本地远端引用 `origin/release/1.0` 多一笔 `0a226023`，差异仅为 spec 124 文档。未提交。

## A · 版本同意

- `AnalyticsRootModifier.swift` 在 live 模式按已接受的法律文本版本初始化弹窗和学员弹层阻挡状态。缺版本、仅有旧布尔值、版本不匹配均需重新确认。点「知道了」只写新键 `meetpr.analytics.privacy_notice_accepted_version = "2026-12-12"`。埋点沿用原来的 `configure(privacyNoticeConfirmed: !showingNotice)` 和 `confirmPrivacyNotice()`。非 live 跳过弹窗。
- `AnalyticsPrivacyNotice.swift` 的固定操作区复用 `auth.serviceTerms`、`LegalLinks.terms(for:)` 和应用内浏览器。CN 三语正文更新在 AppShell 的 `Localizable.xcstrings`。Global 正文、既有隐私链接、登录态、训练存储和视频队列无代码变动。
- `AnalyticsPrivacyNoticeTests.swift` 使用隔离的 UserDefaults suite 验证安装、升级、旧版本、确认及后续启动。ViewInspector 检查两个轨道的地址、协议标签、滚动范围和确认回调，资源测试检查 CN 三语及两轨保留期限文案。

### 测试先红

修改产品实现前，在 AppShell 执行 `swift test --filter analyticsPrivacy`（XcodeBuildMCP）。Swift Testing 原文摘要如下。4 个测试共 14 条 issue，其中三语文案 9 条、迁移与写版本 3 条、两个构建轨缺协议链接各 1 条。

```text
Expectation failed: AnalyticsRootModifier.shouldShowNotice(mode: .live, defaults: defaults)
Expectation failed: defaults.string(forKey: versionKey) == "2026-12-12"
Expectation failed: text.contains(account)
Expectation failed: !text.contains(identifier)
Expectation failed: !text.contains(transfer)
track → .china … Caught error: Search did not find a match
track → .global … Caught error: Search did not find a match
Test run with 4 tests in 0 suites failed after 0.091 seconds with 14 issues.
```

### 绿测试与 iPhone 17e 模拟器

- AppShell 上述 4 项定向转绿。全包 146 passed、0 failed、1 skipped（既有教练入口用例仅在 `BuildConfig.coachAppEnabled` 打开时执行）。Analytics 全包 30/30，包括 `privacyGateKeepsEventsOnDeviceUntilConfirmed`。修改的 3 个 Swift 文件通过仓内 SwiftLint strict、swift-format strict 和 `git diff --check`。
- XcodeBuildMCP 构建并启动 `MeetPR.xcodeproj / MeetPR / Debug` 国内包，指定 iPhone 17e，UDID `215ACED4-6274-47FA-8F65-0BEF6979DF72`。构建成功；同一台模拟器的 `MeetPRTests` 为 11/11（关闭并行克隆）。衔接时磁盘可用 16 GiB，SPM 使用模块内 .build，iOS 使用工作树 DerivedData。
- 使用上一轮留下的旧 Debug 包（`/private/tmp/pv22-dd/Build/Products/Debug-iphonesimulator/MeetPR.app`，build 49，二进制仅含旧同意键）。旧包确实显示「匿名设备标识」旧文案。点击「知道了」后回到登录页，读出旧布尔键 `true`。终止进程、覆盖安装本分支，同一偏好容器的旧键仍为 `true`，启动后第一屏出现 v2.2 正文、隐私政策和用户服务协议。[覆盖升级首屏](evidence/privacy-consent-v22/upgrade-notice.jpg)
- XCTest 在真实弹窗点「用户服务协议」，应用内浏览器显示 meetpr.cn。关闭浏览器后点「知道了」，回到同一登录页，模拟器偏好值为 `2026-12-12`。杀进程冷启动仍在登录页，未再提示，原生 UI 用例 1/1。另一次以进程级旧版本参数复走链接，等待网页实际显示「MeetPR 用户服务协议」，用例 1/1，截图可见正文。[协议正文](evidence/privacy-consent-v22/terms.png) · [确认后](evidence/privacy-consent-v22/after-confirm.png) · [冷启动](evidence/privacy-consent-v22/relaunch.png)
- staging 账号未建立，旧包和新包的可验证起点为未登录状态。真实学员带训练历史、待同步记录与在传视频的升级验收仍待补。

## B · 视频位置

**端到端状态：阻塞。** 未取得两条路径的服务端对象。聊天上传会完整保留选择器交给 App 的字节。训练组的本机上传导出样本已无位置。两者都还需要在 iPhone 相册选择器与服务端之间取证，本轮未改视频产品代码。

| 路径 | 选择、保存与上传 |
| --- | --- |
| 学员聊天 | `StudentChatVideoPicker` 用 `.current`、`loadTransferable(PickedChatVideo.self)` 和 `copyItem`。准备时校验大小、扩展名、可播放性和时长，独立生成封面。发送的 `ChatVideoFile.fileURL` 仍指向副本。Networking 的 `ChatVideoUpload.upload` 按 5 MiB 读文件、PUT 各分片后 complete。小文件只含一片，同样直接发送；准备失败时中止。 |
| 训练组 | `VideoAttachmentSection` 用 `.current`，`PickedVideo` 复制所选文件。`VideoTrimCompletion.exportTrim` 即使全长保存也调用 `PassthroughVideoTrimExporter`；失败交还错误。新上传经 `VideoUploadManager+Pipeline.export` → `AVFoundationVideoExporter.exportForUpload`。标准、降码率和音频回退都经 reader/writer 写 MP4；弱网可改用低码率导出，重试可复用已提交的传输文件。没有发现新选小文件、未剪辑或导出失败就把相册原件直接上传的分支。相册角标导出不参与上传。 |

### 样片与本机导出实测

输入是任务卡提供的 4 秒 MOV。使用本工作树编译的 StudentKit，在 macOS 调用实际的 `PassthroughVideoTrimExporter.export`（从 0 到 4 秒）及 `AVFoundationVideoExporter.exportForUpload`；产物在忽略的 `DerivedData/privacy-probe`。筛查 ffprobe 时仅看地理位置标签，视频流的 `chroma_location` 表示色度采样位置。

```sh
src=/private/tmp/claude-501/s/702230868716/scratchpad/gps/cam.mov
for file in "$src" DerivedData/privacy-probe/trim.mov DerivedData/privacy-probe/upload.mp4; do
  exiftool -G1 -a -s "$file" | grep -iE 'gps|location|ISO6709'
  ffprobe -v error -show_format -show_streams "$file"
done
```

| 文件 | exiftool | ffprobe |
| --- | --- | --- |
| cam.mov | Keys/GPSCoordinates、Composite/GPSPosition | ISO6709 = +30.2741+120.1551+010.000/，H.264 + AAC，4.000 秒 |
| trim.mov | 同输入坐标 | 保留同一 ISO6709，H.264 + AAC，4.000 秒 |
| upload.mp4（本机标准训练导出） | 无位置字段 | 无位置标签，H.264 + AAC，4.000 秒 |

### 未决项与原始报错

1. 执行 `xcrun simctl addmedia 215ACED4-6274-47FA-8F65-0BEF6979DF72 "$src"`，退出 1。原文 `CoreSimulatorService connection became invalid.  Simulator services will no longer be available.`、`Unable to locate device set: Error Domain=NSPOSIXErrorDomain Code=61 "Connection refused"`。提权重试返回 `Rejected("approval request failed")`。XcodeBuildMCP 的安装和 UI 通道可用，未提供 addmedia；未能在「照片」中确认该样片的地点。
2. CN Debug 包指向 `https://app.meetpr.cn`。执行 `curl --max-time 8 -sS -w '\nHTTP %{http_code}\n' https://app.meetpr.cn/health`，原文 `curl: (7) Failed to connect to 127.0.0.1 port 18083 after 0 ms: Couldn't connect to server`、`HTTP 000`。提权重试同样返回 `Rejected("approval request failed")`。未创建或绑定账号。未发起上传，也未获得播放 URL 或服务端下载件。模拟器可以打开公开协议页，staging 造号与回下载所需的沙箱 API 通道仍受阻。
3. 续验需在指定 17e 导入样片并打开「照片」信息面板确认地点，在可访问的 CN staging 建立测试教练、已绑定学员和训练组，分别从聊天和训练组实际选择并发送；下载两份服务端原件重复上述检查。仅在证实带出后按卡修复并重复端到端验收。

## 第二轮

按 12/12 卡末决定，第一轮 B 的线上续验步骤取消。没有使用模拟器、创建账号、访问后端或上传样片。保留第一轮 A，工作树仍为 `feat/privacy-consent-v22`，未提交。

### 改动

- 聊天和训练的文件准备都在 StudentKit。新增模块内的 `VideoLocationRedactor.redact(at:)`，返回改过的 box 类型集合，干净文件返回空集合，失败返回 nil。仅打开新生成的 App 私有文件，先解析和验证所有待改范围，再按偏移等长写入。跳过 `mdat`，不导出、不重封装。与安卓同卡 `VideoLocation.kt` 对齐，限制 100,000 个 box 和 8 MiB 元数据处理预算。
- `moov`、`trak` 及其 `udta` 中的 `©xyz`、`loci` 和含 GPS 的 XMP `uuid` 清零载荷后改为 `free`。非 GPS XMP 保留。QuickTime 与 ISO FullBox 两种 `meta` 按 `keys` 的 1 起始索引匹配所有 `com.apple.quicktime.location.*`，先清空 `ilst` 对应 `data` 值，保留类型与地区字段，再用 `redacted<序号>` 加下划线等长改写键名。
- `StudentChatVideoPicker.prepareVideo` 在私有副本大小、扩展名检查后，AVFoundation 校验、预览和进入 outbox 前调用。训练的 `VideoUploadManager+Pipeline` 和 `+Rendition` 在标准档和弱网小档各自的 `exportForUpload` 成功后立即处理目标文件。相册原件、训练保留源、既有在传和待重试文件均不改。
- `Package.swift` 只给 StudentKitTests 注册 `Resources/VideoLocation`。样片复制自卡给定目录，`cam.mov` 为 mdta ISO6709，`gps.mp4` 实查为二进制 `loci`。另造 `©xyz` 覆盖电影和轨道两层。

### 先红后绿

macOS 上通过 XcodeBuildMCP 执行 SwiftPM 测试，包路径 `Modules/StudentKit`，无需 scheme 或模拟器。

1. `--filter VideoLocationRedactorTests` 接空实现时，1 个参数化测试、2 个样片共 6 条 issue。MOV 的 AVFoundation 位置、键名、坐标仍在，MP4 的 `loci` 仍在，两者均未报告改动。实现后该测试通过。
2. `--filter 'Video(LocationRedactor|UploadLocation)Tests'` 接线前 6 个测试共 7 条 issue。聊天返回文件仍有 ISO6709 和坐标，训练用保留元数据的导出器经本地 mock 上传后仍有 `loci`。其余 4 条来自未处理的 `©xyz`、XMP 和畸形 `uuid` 导致前面合法改动未回退。
3. 接线和补齐解析后，同一筛选 6/6 通过，0 跳过。覆盖文件长度、`mdat` 字节、AVURLAsset 位置标识、可播放性、时长和轨道数、重复处理、干净文件、截断、乱码、合法 box 后跟畸形数据，以及 FullBox 非首位位置键的多值与缺值。另用一次性探针验证 64 位长度 `©xyz`、UTF-16 小写 GPS XMP、长度为 0 的尾部 `mdat` 改写结果逐字节符合预期。
4. 本轮 7 个 Swift 文件（含 manifest）通过 `swiftlint lint --strict`、Xcode 工具链 `swift-format lint --configuration .swift-format --strict`，`git diff --check` 通过。

5. `swift test --package-path Modules/StudentKit --skip-build --no-parallel` 复用同一份构建，Swift Testing 原文 `Test run with 1504 tests in 103 suites passed after 80.915 seconds with 3 known issues.` 已知项均在 MyProfile。

### exiftool 前后对比

在本机用 `swiftc` 将本轮的 `VideoLocationRedactor.swift` 和临时入口一起编译，入口对每个副本执行一次 `VideoLocationRedactor.redact(at:)`。筛查时排除 System 组以免把文件名 gps.mp4 当成位置。探针清理状态见未决项。

```sh
samples=Modules/StudentKit/Tests/StudentKitTests/Resources/VideoLocation
probe=DerivedData/privacy-probe
cp "$samples"/{cam.mov,gps.mp4} "$probe/"
"$probe/redact" "$probe"/{cam.mov,gps.mp4,upload.mp4}
for file in "$samples"/{cam.mov,gps.mp4} "$probe"/{cam.mov,gps.mp4,upload.mp4}; do
  exiftool -G1 -a -s "$file" | grep -v '^\[System\]' | grep -iE 'gps|location|ISO6709|Make |Model |CreationDate|Rotation |ImageSize|Redacted'
  ffprobe -v error -show_entries stream=codec_name,duration:format=duration,size -of compact "$file"
done
```

| 样片 | 处理前 | 处理后 |
| --- | --- | --- |
| cam.mov | `[Keys] GPSCoordinates` 30°16′26.76″ N, 120°9′18.36″ E，海拔 10 m，另有 `[Composite] GPSPosition` | 无位置字段，`[Keys] Redacted1___________________________` 值为空。Apple、iPhone 15 Pro、CreationDate 均保留，65,387 字节不变 |
| gps.mp4 | `[UserData] LocationInformation` Lat=30.27409 Lon=120.15509 Alt=0.00，另有 `[Composite] GPSPosition` | 无位置字段，仅 `loci` 改为 `free` 且 27 字节载荷全零，66,932 字节不变 |
| 第一轮训练 upload.mp4 | 无位置字段 | 返回空集合，仍无位置字段，64,748 字节 |

两份测试资源与各自改写副本均为 H.264 + AAC，4.000 秒，640×360，Rotation 0。按各自 `mdat` 头声明的长度复核，均为 61,141 字节，改写前后逐字节相同。

### 未决项

- 按卡保留发送优先的回退。解析失败、无法识别结构或超出预算时，未执行任何写入，仍走原上传流程，可能保留位置。只记固定 OSLog 提示，不含路径、坐标或底层错误。原地写入不具备事务性，若写入途中发生 I/O 故障，可能只完成部分清理。
- 本轮只验证本机文件和 mock 上传路径，不代表真实服务端回下载结果。第一轮 A 的带历史登录态升级验证未扩展。独立收货由派卡方执行。
- 全包默认并行两次各报 26 条 `TimeoutError`，另有上述 3 条已知问题。首次涉及 25 个已有测试（1 个测两种参数），按名称筛选复跑 25/25 通过，加回本卡两组测试 31/31 通过。用 `swift test --package-path Modules/StudentKit --skip-build --skip 'Video(LocationRedactor|UploadLocation)Tests'` 排除新增用例后仍报 30 条 issue（含 3 个已知问题）。这说明并行超时可在不运行新增测试时复现，未做旧版本二进制对照，无法据此排除全部产品代码影响。未修改旧用例或放宽超时。
- 清理受阻。自动审批拒绝删除 `DerivedData/privacy-probe` 和 `DerivedData/privacy-ui`（`Rejected("approval request failed")`），缩至单独非强制清理 `privacy-probe` 也被拒。两目录仍在本地，均由 `.gitignore` 忽略，不随改动交付。

## Claude 收货（2026-12-12）

- 位置结论：相册原片带的拍摄地点会上服务器。
  - iOS 聊天视频原样上传。
  - 安卓聊天视频原样上传；安卓训练视频在「不剪且已合规」时原样上传，剪辑后由 Media3 转码，转码会把输入元数据转给混流器（1.9.0 字节码已核实）。
  - 后端不转码，OSS 原样存。
  - iOS 训练视频最终由 `AVAssetWriter` 重写，实测已不带位置。
  - 系统相册选择器是否会先抹掉位置，没能实测：CN 后端只有一套，连着商店里的真实用户，不在上面造号、传测试视频。
  - 处置：两端都在上传前原地剥离位置，与选择器的行为无关。
- 模拟器验收：
  - iOS 在 iPhone 17e 上覆盖安装旧包后会重弹，截图见 evidence。
  - 安卓用 CN 轨 release 包（包名加 `.pv22` 后缀、可调试）验收，见 evidence 的 01/03/04：把本机已存版本改回 `2026-12-01` 模拟老用户，冷启动重弹；同意后写入 `2026-12-12`；再冷启动不弹。
- 没做的：**已登录老用户**升级后的第一屏（训练数据、待同步记录是否完好）。原因同上，这一步要 David 在真机或用测试账号自己登录后看。按现有代码，弹窗只是盖在当前页上的一层，不动存储与队列。
