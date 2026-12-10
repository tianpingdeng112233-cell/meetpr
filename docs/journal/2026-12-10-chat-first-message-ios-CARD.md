# 任务卡：学员教练页空时间线发第一条消息（iOS）

先读仓根 `CLAUDE.md` 顶部发版路标、`AGENTS.md`、`CONTEXT.md`（有则读），再读本卡。

- 仓库：`/Users/david/Projects/apps/MeetPR-wt-video-hardening`，分支 `fix/video-chain-hardening-ios`（视频链路那批已在本地提交 00e94400，本卡在其上继续）。只在这棵工作树里写，**不要 commit、不要 push、不要开 PR**。
- 级别：T1，P0。目标进 1.0(48) 候选。
- 只改学员教练页聊天时间线相关文件（`Modules/StudentKit/Sources/StudentKit/Features/Coach/`，必要时 `Modules/ChatUI`），不要动视频上传那批代码。

## 现场

学员（TestFlight 1.0(46)，真机 iOS 27）进底部「教练」页，时间线完全为空（没有聊天、没有计划通知卡、没有反馈卡，显示「跟某某打个招呼」的空状态）。输入「111」点发送，App 立刻退回桌面。线上遥测是 SIGABRT，不是 Swift trap；那段时间该学员没有任何消息入库，说明进程在请求发出前就没了；待发消息只在内存里，重开后又是空时间线，所以每次都崩。录屏逐帧看，直到最后一帧界面都没更新过（气泡没出现、输入框没清空）。有历史消息的学员不受影响。

## 已有的复现（确定性，不是崩溃本身）

模拟器 `iPhone 17e`（UDID `215ACED4-6274-47FA-8F65-0BEF6979DF72`，**iOS 27.2**），发版线编出的 `MeetPR-DemoStudent`，启动参数 `-student-empty-state empty-conversation`：进「教练」页 → 点输入框 → 输入 111 → 点发送。结果：空状态消失、输入框清空，但时间线一片空白，气泡不可见；手指滑一下列表，气泡和时间分隔才出现。同样步骤在 `iPhone 17e-26.5-temp`（UDID `7540ED27-FF4D-4FE5-8532-57AFF883E685`，iOS 26.5）上气泡立即可见。截图在 `~/Projects/scratch/p0-crash-20261210/ios-chat-27.2/`。

也就是说「空状态 → 第一行」这次界面更新在 iOS 27 上把滚动位置算错了。真机上用旧 SDK 编的包表现为框架内部中止，模拟器上表现为空白。崩溃本身在模拟器上没有复现出来。

## 已排查过的

- 发送链路（`ChatSendCoordinator`、`ConversationViewModel.sendText`、时间线条目 id、三处 `Dictionary(uniqueKeysWithValues:)`、`ChatRelativeTime.separators`）逐行读过，没有会崩的写法；SIGABRT 也排除了 Swift trap。
- 只有空时间线才走到的独特路径，都在 `StudentBlackGoldChatView.swift`（提交 21ac0784 引入的进入定位逻辑）：
  - `timelineStatus` 里的空状态带 `.containerRelativeFrame(.vertical)`，是 `LazyVStack`（带 `.scrollTargetLayout()`）的子视图；发送时它被移除，同一次更新里 `ForEach` 插入第一行，内容高度从「视口高 + 内边距」骤降为一行。
  - 第 330、336 行两个 `onChange` 在同一帧都把 `scrollPosition` 从 nil 改成新行的 id，叠加 `.defaultScrollAnchor(.bottom)` 和键盘弹起。

## 要做的

1. **先把上面的复现写成会红的自动化测试。** 首选 UI 测试（跑在 iOS 27.2 的 `iPhone 17e` 上）：空会话场景 → 输入并发送 → 不做任何滑动，断言刚发的消息气泡存在且在可视区域内（可命中，frame 落在时间线视口里）。在当前代码上必须红。如果 UI 测试基础设施不可行，说明原因并给出等价的、能在 27.2 上稳定变红的替代手段。
2. **定位并修复。** 一次改一个变量，确认是哪一处导致 27.2 上位置错误（空状态的 `containerRelativeFrame` 子视图在懒加载栈内被移除 / 两个 `onChange` 同帧写 `scrollPosition` / 首次从 nil 指向新插入的行 / `defaultScrollAnchor`）。把正确的那个原因写进 JOURNAL。修法要从结构上避开这次危险的过渡，而不是加延时碰运气。可考虑的方向：空状态不放进懒加载栈和滚动目标布局里（时间线为空时在滚动容器之外渲染）；第一条消息插入时不在同一事务里改滚动位置。
3. **外观不许变。** 空状态的位置、大小、文案与现在一致（键盘收起和弹起两种情况都对照截图）；有历史消息时的进入定位行为（21ac0784 的未读反馈定位、回到底部）不许回退，`StudentChatTimelineTests` 等现有测试保持通过。
4. **同类排查。** 同一个空时间线里发第一条图片、第一条独立视频、第一条训练组分享，走的是同一条过渡，一并验证；`Modules/ChatUI/Sources/ChatUI/ConversationView.swift`（教练端 / 通用会话视图）有相同结构的空状态和滚动定位，确认它在 27.2 上是否有同样的问题，有就一起修，没有就写明依据。

## 验收标准

1. iOS 27.2 的 `iPhone 17e` 上：空会话发第一条文字，气泡立即可见，不需要滑动；进程存活。新测试先红后绿。
2. iOS 26.5 的 `iPhone 17e-26.5-temp` 上同样通过（不回退）。
3. 空状态外观前后截图一致；有历史消息的演示学员（默认启动，不带空状态参数）进教练页的定位与改前一致。
4. 第一条图片 / 视频 / 训练组分享在 27.2 上同样可见（做不到自动化的至少手动验一遍并截图）。
5. ChatUI 与 StudentKit 的聊天相关测试通过；strict SwiftLint、swift-format 通过；App 在两台 17e 上都能编译。

## 交付

- 代码改动留在工作区（不 commit）。
- 新建 `docs/journal/2026-12-10-chat-first-message-ios.md`：复现、逐个变量的排除记录、根因、修法、先红后绿的证据、没做到的地方。
- `NEXT-RELEASE.md` 登记一行 1.0(48) 候选。
- 说明一点并写进 JOURNAL：模拟器上修好的是「位置算错」这个可复现的症状；真机上的崩溃是否同因，只能等 48 发出后由那位学员或真机复验确认。不要把它写成「崩溃已修复」。
- 回合结束即终止，最终回复必须是完整报告。
