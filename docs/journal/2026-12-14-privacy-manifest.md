# 2026-12-14 · iOS 隐私清单（T1 / P1）

基于 `0f8b3df5`，按 App Store Connect 问卷顺序补齐下列 9 类，给 DeviceID 的 APNs 推送用途补 AppFunctionality，调整 ProductInteraction 的用途顺序。14 类均关联用户且不用于跟踪。全局跟踪关闭，跟踪域为空。

新增 Swift Testing 测试 `bundledPrivacyManifestMatchesAppPrivacy`。工程中 MeetPRTests 的 TEST_HOST 指向 MeetPR.app，MeetPRTests 目录由 fileSystemSynchronizedGroups 自动收录，无需改工程文件。测试通过 Bundle.main 读取打包清单，用 PropertyListSerialization 解析并核对类型、用途集合、关联与跟踪标志、跟踪域及 API 理由码。

## 本机验证

同一份临时 Python plistlib 断言分别读取 HEAD 和工作区文件，额外检查条目和用途顺序。

- 红 · `git show HEAD:MeetPR/PrivacyInfo.xcprivacy` 仅 5/14，退出码 1。缺 Name、EmailAddress、Health、Fitness、EmailsOrTextMessages、CustomerSupport、UserID、CrashData、OtherDiagnosticData。用途或顺序不符的有 ProductInteraction 和 DeviceID。
- 绿 · 工作区输出 `14/14 missing=[] wrongPurposesOrOrder=[]`，标志及跟踪域通过。NSPrivacyAccessedAPITypes 段与 HEAD 逐字节相同，FileTimestamp 为 C617.1，UserDefaults 为 CA92.1。
- `plutil -lint` 返回 OK。新测试通过 Xcode 工具链 swift-format 严格检查和 SwiftLint 严格检查。

按任务卡限制，本机未编译、未运行 Swift 测试。构建产物中的清单及测试执行结果由 CI 验证。
