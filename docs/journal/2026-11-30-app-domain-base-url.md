# 2026-11-30 国内版默认后端切换

基线为 `origin/release/1.0` 的 `d0cf9617`。国内 Debug、Release 的 `BACKEND_BASE_URL` 和 `BuildConfig.productionBackendBaseURL` 均切至 `https://app.meetpr.cn`。环境变量仍优先于 Info.plist，二者均无配置时才使用代码默认值。

## 老用户升级

以下按同一 App 覆盖升级、两个地址继续服务同一后端和数据来核对。

| 项目 | 存储位置与升级行为 |
| --- | --- |
| 登录凭证 | `MeetPRApp.swift` 使用默认 `KeychainTokenStore()`。`TokenStore.swift` 以固定 service `app.meetpr.tokens` 和 account `accessToken`、`refreshToken`、`cachedUser` 读写 Generic Password。新域名的 API 请求可以继续使用原 token。缓存用户的 `User.swift` 可编码完整的 `avatarURL`，旧头像链接继续指向原资源，不参与身份查找。 |
| 待同步训练记录与完成请求 | `SetSyncStorage.swift`、`SetSyncQueue.swift`、`WorkoutCompletionGate.swift` 将组记录和完成请求分别写入 `Documents/set_sync/<学员 UUID>-sets.json` 和 `…-completion.json`。`PendingSetRecord.swift` 与 `WorkoutCompletionGate.Intent` 存业务 ID、日期和操作内容。恢复后由发送端按当前 API 地址重建请求，原队列可读。 |
| 待上传训练视频 | `BackendVideoAttachmentRepository.swift` 从 `Documents/video_attachments/attachments.json` 读取附件，按学员、组和附件 ID 查找。`VideoAttachment.swift` 保存本地文件名、远端会话与已传分片，也保存完整的 `uploadPartTargets[].url`。`VideoUploadManager+Pipeline.swift` 与 `VideoUploadServiceLive.swift` 直接向这些 OSS 签名地址 PUT。`BackgroundVideoPartUploader.swift` 的后台会话标识固定为 `com.meetpr.app.video-upload`，系统已排队的请求保留原地址。恢复沿用已传分片，分片 403 走 `VideoUploadManager+Retry.swift` 的重新申请会话逻辑。初始化、完成和回放地址交换走当前 API。切域名不会另建附件库或清除本地原片。 |
| 业务缓存及历史 | Networking 的 `JSONFileCache.swift` 使用 `Documents/MeetPRNetworkingCache`。`PlanCache.swift`、`StudentPlanCache.swift`、`TrainingLogCache.swift`、`FeedbackCache.swift` 按计划或学员 ID、日期范围等命名，`ExerciseCatalogCache.swift` 用版本化文件名。反馈中的 `CoachFeedbackVideo.posterURL` 可随 JSON 保存，升级后按原值加载，重新获取反馈时可更新。`LocalE1RMRepository.swift` 和 `ImportedHistoryReviewStore.swift` 使用固定的本地历史文件。上述缓存和历史可继续命中。 |
| 按完整 URL 命中的缓存 | `ChatPosterLoader.swift` 的内存 NSCache 以完整签名 URL 为键。链接变化会重新取图。`APIClient.swift` 使用 URLSession.shared，若系统缓存了旧请求的响应，新地址首次请求需重新获取。这两层均不负责保存待同步数据。 |

在以上读写路径中，未发现换域名会造成掉登录或数据丢失的键或清理操作。

## 实时通道与邀请

- `RealtimeClient.swift` 已实现 HTTPS → WSS。原测试虽传入过 HTTPS，但只断言过 WS。现将 `RealtimeClientTests.swift` 的 hello 连接测试参数化，沿用记录实际握手请求的 connector，覆盖 HTTP → WS、HTTPS → WSS、路径及 Bearer 头。
- `CoachInvitationMessage.swift` 以 `BuildConfig.backendBaseURL` 拼接两段路径，国内默认邀请为 `https://app.meetpr.cn/i/XK7MPQ2RVT`。`EnterCodeView.swift` 的粘贴与直接输入共用 `InviteCodeFormat.extract`。它从文本中匹配 `/i/<十位码>` 并校验字符表，不读取 host 或 scheme。新旧链接中的同一码均可识别。

## 验证

- 先仅改测试。Networking 原有 shared client 默认值断言和新增的空环境 BuildConfig 断言均失败，实际均为 `http://121.40.160.241:3000`，期望均为 `https://app.meetpr.cn`。环境变量覆盖另有既有断言。
- 改实现后运行全量 Networking 包测试，163 项通过，含上述两个断言及两种实时连接 scheme。卡内排除文档的旧 IP 检索无输出，退出码 1。`plutil -lint` 通过。
- CoachKit 的邀请测试 4 项、StudentKit 的邀请粘贴与直接输入测试 1 项通过。另用当前仓的 `InviteCodeFormat.swift` 编译运行，分别传入旧 IP 和新域名的完整邀请文本，均提取出 `XK7MPQ2RVT`。
- StudentKit 另有 4 项定向测试通过，覆盖按账号恢复组队列、重启后保留完成意图、跨仓储实例恢复视频分片检查点和 OSS 403 重试分类。4 个改动的 Swift 文件均通过 SwiftLint strict 和 swift-format strict 检查。
- 当前环境列举模拟器返回 `CoreSimulatorService connection became invalid`（Code 61）。未运行 iPhone 17e App smoke、带历史数据覆盖升级及首屏，也未实连验证生产 TLS、登录刷新、WSS 或后台视频续传。

## 独立审查

Standards 轴无发现。Spec 轴发现完成意图的持久化类型引证有误，已按实际编码和落盘位置修正为 `WorkoutCompletionGate.Intent`。
