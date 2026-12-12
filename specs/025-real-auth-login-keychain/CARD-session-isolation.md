# 025 · 请求归属与并发换发

先读 CONTEXT.md、025 登录会话、117 停用契约及 117-B 验收记录。本卡复核 2026-12-12 架构审查 A1、A2，基线 release/1.0 0a226023。

## 范围

修正 AppShell.Session、Networking.APIClient 与正式 App 的装配。鉴权请求只属于取得凭证时的登录会话。切号或同一账号退出重登后，旧请求不继承新登录的凭证，也不能使新会话失效。同一会话的并发请求共用一次换发与保存。保留已有停用处理和离线队列恢复语义。

## 验收与测试 seam

以 Swift Testing 注入 APIClient.Transport 与 TokenStoring，调用 Session 的登录、登出、accessToken 及 APIClient 的体重读写，检查请求次数、响应可见性和最终会话状态。

- A 请求在途退出并登录 B，迟到的 401 不重发，成功回包不交付，B 保持登录。退出后登录同一用户也切断旧请求。
- 重试返回第二次 401 或停用时按请求归属处理。跨会话不登出、不提示。当前会话仍按 025、117 回登录。
- 同会话的旧令牌可复用已轮换令牌重试一次。并发 10 次换发只访问一次刷新接口且只保存一次，换号后旧换发不能写入。
- AppShell 与 Networking 包测试、改动 Swift 文件的 SwiftLint 及 swift-format 严格检查。

## Out of Scope

不改后端、登录产品形态、UI、Keychain 格式、训练队列或其他平台，不切包或部署。
