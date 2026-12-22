# 2026-12-22 · 移除「关于」官网入口，国内协议和停用支持页请求 App 内模式

1.0 (51) 因 App Store 审核准则 3.1.1 被拒。审核员认为 App 可以访问在应用外购买的会员。官网有教练定价，学员端没有付费内容。**提交审核前，官网的 App 内模式必须先上线**。官网由另一张卡负责，需确认隐私政策、用户服务协议和账号停用支持页不显示官网导航、「定价」或「免费试用」，伤病授权链接仍能定位到对应段落。

本卡在 `fix/appreview-website-link`（基底 `ab6500ba`）工作区交付。未提交、推送或切换分支。

## 范围与入口排查

- 「我的 → 设置 → 关于」的官网行原来两轨共用，连同它上方的分隔线一起删除。开发者、国内备案号及工信部链接、版本、间距保持原样。删除 StudentKit 三语文案表中唯一的官网条目。
- 国内 `LegalLinks` 的隐私政策、伤病授权、用户服务协议加 `?from=app`，伤病授权保留末尾的 `#injury-consent`。登录、注册、首启隐私弹窗、设置、伤病告知和教练端的隐私政策入口复用这些地址。海外协议地址保持原样。
- 补修[账号停用提示](../../Modules/AppShell/Sources/AppShell/AuthFlowView.swift)。两轨共用弹窗，正文链接和「去留言」都使用 [LegalLinks.support(for:)](../../Modules/Networking/Sources/Networking/LegalLinks.swift)。国内轨打开 `https://meetpr.cn/support/?from=app`，海外轨沿用 `https://meetpr.cn/support/`。两轨均只高亮原文中的 `meetpr.cn/support/`，简中、繁中和英文文案不变。「知道了」只关闭弹窗。

## 首轮验证（补修停用提示前）

只跑 macOS 上的 SwiftPM 定向测试。以下数字按 Swift Testing 原始日志统计，括号内为本机 XcodeBuildMCP 测试日志文件名末尾的标识。

| 包 | 修改实现前 | 修改实现后 |
| --- | --- | --- |
| Networking | 2 项中海外通过，国内 1 项报 3 个断言失败。实际路径为 `/privacy/`、`/terms/` 和 `/privacy/#injury-consent`（`7b06c34b`） | 2/2 通过，覆盖国内三个完整网址、独立的 fragment 断言、海外隐私和条款及伤病授权回退（`88e01d55`） |
| AppShell | 隐私弹窗的双轨测试仅 `.china` 报 `Search did not find a match`（`eb89bde2`） | 9/9 通过，含双轨弹窗、同意状态恢复、海外登录链接和停用提示的支持页入口（`a2c83bd0`） |
| StudentKit | 现有测试不覆盖「关于」内页，未做该页红测 | 设置页与本地化 13/13 通过。首次工具调用报 `timed out awaiting tools/call after 300s`，后台原始日志最终 13/13（`ff475f74`），同筛选复跑正常返回 13/13（`c2623ebb`） |

- 全仓复查，非测试代码已无官网首页链接。被删文案的完整键和动态调用均无残留，简繁清单未收录该键。解析并比对 StudentKit 资源表，移除该键的简中、繁中、英文后，其余 1,572 项与基底完全相同。
- 设置页测试只检查到 `compliance.about` 按钮，不能检查私有 `ComplianceAboutView` 的行。没有新增测试框架。按源码逐字比对，去掉原官网区块的六行后与新文件一致。
- 4 个改动的 Swift 文件通过 `swiftlint lint --strict --no-cache`（0 违规）和 `swift format lint --configuration .swift-format --strict`。`git diff --check` 通过。独立审查 Standards、Spec 均未发现问题。
- 编译警告均来自未改动的文件。本次测试生成的包内临时构建产物已移除，未清理共享缓存。
- 未构建整个 App，未运行模拟器或验证官网部署。以上检查不覆盖实际页面布局、浏览器展示和网页锚点滚动。

## 补修验证 · 停用支持页

全仓以 `meetpr.cn` 不区分大小写检索非测试代码、资源和配置，并核对 `LegalLinks` 调用点。国内轨没有发现其他漏带 `from=app` 的官网入口。

| 命中位置 | 用途 |
| --- | --- |
| `LegalLinks.swift` | 国内轨四个目标为 `/privacy/?from=app`、`/privacy/?from=app#injury-consent`、`/terms/?from=app`、`/support/?from=app`。只有海外轨的支持页保留无参数地址。 |
| `AuthFlowView.swift` 与 AppShell 的 `Localizable.xcstrings` | 匹配高亮的短地址和三语显示文本，不用于拼接跳转网址。 |
| `BuildConfig.swift` 与 `project.pbxproj` | `app.meetpr.cn` 为 API 主机。 |
| specs 117、118 的 HTML | 历史原型和截图说明，不随 App 运行。 |

- 先改 `SessionSuspensionTests` 的正文和按钮断言，原实现 6 项中 3 项失败（`046b0210`）。把旧地址移到 `LegalLinks` 后，新增的国内地址断言失败，海外断言通过（`dd61aa31`）。扩到双轨三语后，只有国内轨报错，三种语言的正文链接和两条「去留言」路径仍收到旧地址（`034473a0`）。
- 国内轨补上参数后，XcodeBuildMCP 在 macOS 跑完整 SwiftPM 包测试。Networking 174 项通过（`40adac97`），AppShell 168 项通过（`a4e6808f`）。`BuildConfig.coachAppEnabled` 关闭，按照原有条件跳过 `enabledCoachAppRestoresCoachDestination`。正文测试覆盖两轨 × 三语的链接范围、目标网址和点击后关闭弹窗，按钮测试覆盖两轨「去留言」和「知道了」。
- 本卡改动的 6 个 Swift 文件通过 SwiftLint 和 swift-format 严格检查，`git diff --check` 通过。AppShell 三语资源表与基底完全相同。
- 补修独立审查 1 轮。Standards 未发现工程规范问题，Spec 未发现需求缺漏或越界。已移除本轮生成的包内临时产物（约 1.3 GiB），未清理共享缓存。
- 补修只改跳转地址，沿用现有 `openURL`。未重跑 StudentKit 包测试，未构建整 App、运行模拟器或验证官网部署、浏览器展示及实际导航隐藏效果。
