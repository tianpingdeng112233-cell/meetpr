# 卡 B · iOS 117 学员端举报、解绑教练、停用提示、已移除与发送被拦

先读仓内 `CONTEXT.md`、`AGENTS.md`、`CLAUDE.md`，再读本目录 `SPEC.md` 全文，并打开本目录 `approved-prototype.html`（学员端可交互稿，视觉与交互正典）和 `approved-screens/01-student-report.png`、`02-student-unbind-suspend.png`。原型里的「演示控制」、示例人名、聊天内容、占位视频都不进产品。

## 分支说明（必读）

本卡是 Claude 派出的任务卡，走 feature 分支 + PR（base = 发版线 `release/1.0`），**不是** `AGENTS.md` §发版直推流 说的「David 直驱小修」，所以那节的开工自检（`git branch --show-current` 必须是发版线）不适用；发版线正被别的 worktree 占着，物理上也切不过去。就在当前分支 `feat/117-report-unbind-suspend` 实装。直推流里与分支无关的纪律（lint、模拟器）照守，但 `CODEX-JOURNAL.md` 与 `NEXT-RELEASE.md` 不由你写。**不 commit、不 push**，留未提交改动给 Claude 收货。

- 工作树：`/Users/david/Projects/apps/MeetPR-wt-117`。
- 模拟器只准用 `iPhone 17e`（simulatorName 写死），严禁新建或改用其它机型。学员端 UI 用 DemoStudent 配置看。

## 目标

学员端按原型做齐：聊天页「…」→「举报」→ 勾选 → 理由页 → 提交；设置页「解绑教练」；登录/使用中的「账号已停用」提示；`removed:true` 内容的灰色占位；发送被 `CONTENT_BLOCKED` 拦截的终态处理。后端契约见 SPEC「跨仓 wire 契约」，后端卡 A 并行在做，你按契约对接，用 fake/stub 测试，不依赖真实后端。

## 文件范围（以现有模块为准，按需增减）

- ChatUI：`ConversationView.swift`、`ConversationViewModel.swift`、`ChatSendCoordinator*.swift`，新增举报勾选态与理由页视图/VM。
- Networking：`NetworkChatRepository.swift`（举报请求、DTO 新增可选 `removed`）、`APIClient+Account.swift`（`POST /student/unbind`）、登录/刷新令牌的错误解码（`ACCOUNT_SUSPENDED`）。
- RepositoryContracts：对应协议新增方法。
- StudentKit：设置/账号区（`Features/MyProfile/AccountSecurity*`）加「解绑教练」；`Features/Bind/BindGateViewModel*`（学员自己解绑后落到无教练状态，不显示「教练已与你解绑」提示）；视频反馈/动作留言等走同一发送通道的文字。
- AppShell：会话层对 401 `ACCOUNT_SUSPENDED` 回登录页并弹提示。
- 本地化：简体、繁体、英文三语（繁体沿用仓内 `scripts/generate-zh-hant.py` 流程与现有字符串表）。
- JOURNAL：`docs/journal/2026-11-30-117-B.md`（一卡一文件）。

## 约束

- 视觉与交互逐项对照原型；保留原导航与现有入口；沿用现有组件、颜色 token、字号。浅色深色都要对。界面不出现「拉黑」「屏蔽」。
- 「…」菜单只有一项「举报」；不做消息长按菜单；视频反馈详情页不放举报入口。
- 勾选态：只有教练发的文字、图片、视频、反馈卡可勾，左侧圆形勾选框；学员自己发的内容与计划通知卡变淡不可选；已移除的不可选。顶部「取消」+ 标题「选择要举报的内容」，底部「下一步」，有勾选时左侧「已选 N 条」。可以 0 条直接下一步。最多 50 条。勾选态下仍可上滑加载更早内容，已勾的不丢；理由页返回保留勾选；点取消清空。
- 理由页：骚扰辱骂 / 色情低俗 / 广告诈骗 / 违法违规 / 其他，五选一不预选，选了才能点「提交」；选填补充说明（≤500）。提交防连点；失败留在理由页、理由与说明不丢、给可理解提示；成功回聊天页并提示「已收到，24 小时内处理」。
- `removed:true`：灰色占位「该内容已被移除」，文案走本地三语，不用接口里的中文。DTO 对 `removed` 缺省/false/true 都能解，旧响应不受影响。
- `CONTENT_BLOCKED`（422）是终态失败：提示「内容含违规信息，无法发送」，草稿留在输入框，不进重试队列，不显示重试按钮。
- 解绑：设置页账号区、「注销账号」上方，右侧显示教练名，仅有教练时出现；确认框文案按 SPEC。有未同步组记录时沿用退出登录现有拦截，先同步再解绑。成功后落到现有无教练状态。
- 停用：登录 403 `ACCOUNT_SUSPENDED` 弹「账号已停用」「如有疑问，请到 meetpr.cn/support/ 留言」；使用中 401 `ACCOUNT_SUSPENDED`，或换发令牌 `/auth/refresh` 收到 401 `{error:"AUTH_INVALID_REFRESH", reason:"ACCOUNT_SUSPENDED"}`（2026-11-30 契约修订，以 SPEC 最新文字为准），回到登录页并弹同一提示；换发收到不带该 reason 的 `AUTH_INVALID_REFRESH` 仍按现有令牌过期处理、不弹停用提示。点「去留言」关闭弹窗并打开 `https://meetpr.cn/support/`，点「知道了」关闭弹窗。国内轨与 Global 轨共用该地址。**不清除本机未同步训练记录**，恢复后登录能继续同步。**停下回报点**：若现有退出/回登录路径必然清掉未同步记录、且无法在本卡范围内保住，停下，把证据（文件:行号）写进 JOURNAL「停下回报」节并结束本轮，不自行改契约。
- 守仓内 `.swiftlint.yml` + `swift-format --strict`（仓内配置是唯一事实源，别自行设阈值）。不新增第三方依赖、不新增测试框架。

## 验收标准（本卡，Claude 收货时逐项看）

1. 举报全流程与原型一致：取消、返回、0 条直接下一步、理由未选不能提交、提交失败保留、成功提示。
2. 可勾/不可勾范围正确；加载更早内容后已勾的仍在；50 条上限。
3. `removed:true` 消息与反馈显示灰色占位，三语；无 `removed` 的旧响应正常显示。
4. `CONTENT_BLOCKED` 不重试、无重试按钮、草稿保留；含手机号/链接的正常消息照常发。
5. 解绑：入口位置与显隐、确认框文案、未同步拦截、成功后无教练状态且不出「教练已与你解绑」。
6. 停用：登录 403 与使用中 401 两条路径都回登录页并弹提示；未同步记录不被清。
7. 旧功能不回归：文字、图片、独立视频、训练组视频、动作留言、已读未读、分页、实时消息、注销账号、退出登录。
8. 浅深两色、简繁英三语；全仓搜不到「拉黑」「屏蔽」界面文案。
9. 受影响 SPM 模块 `swift test` 绿；`xcodebuild build -scheme MeetPR-Demo`（及 DemoStudent 若为独立 scheme/配置）在 `iPhone 17e` 通过；`swiftlint lint --strict` 改动文件无告警。

## 测试 seam

沿用已有公开边界，逐行为先红后绿，不在未约定 seam 加测试：
- 聊天 ViewModel 的勾选与提交（`ConversationViewModel`）。
- `NetworkChatRepository` 的请求形状与新旧 DTO 兼容（有无 `removed`）。
- `ChatSendCoordinator` 对 `CONTENT_BLOCKED` 不重试。
- `BindGateViewModel` 在学员自己解绑后的状态。
- 登录与会话层对 `ACCOUNT_SUSPENDED` 的处理。
