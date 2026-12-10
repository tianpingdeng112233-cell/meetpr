# 学员教练页空会话首条消息定位

2026-12-10 · T1 / P0 · 1.0(48) 候选 · 工作区基线 `00e94400`。两台 iPhone 17e 的模拟器验收覆盖首条消息的位置和进程存活。TestFlight 46 的真机 SIGABRT 是否同因，待 48 发出后由原学员或真机复验。[任务卡](2026-12-10-chat-first-message-ios-CARD.md)

## 复现和定位

用 `MeetPR-DemoStudent` 启动 `-student-empty-state empty-conversation`，打开「教练」，输入并发送 `111`，全程不滚动。先写 XCUITest 检查进程、气泡可命中且 frame 完整落在时间线内，再改布局。27.2 基线录屏里问候消失、草稿清空，时间线仍空白；两秒后的辅助功能树显示气泡顶边在 500.3 pt，时间线范围为 105…396 pt。首次红测为 `/tmp/chat-first-xc-base.xcresult`，带坐标的红测为 `/tmp/chat-first-base-x4.xcresult`，四次中一次真实越界。27.2 基线切到训练页再返回、收起键盘后发送时，气泡可见；保留焦点的测试只断言视口和气泡，不依赖软键盘可见。26.5 基线在相同步骤下可见。[红绿对照](evidence/2026-12-10-chat-first-message/first-text.png)

| 单次改变的条件 | 观测 |
|---|---|
| 去掉 pending 数量变化时的滚动写入 | 录屏末帧可见，单次结果不能定位双写为根因。 |
| 在上一步基础上去掉消息末项变化时的滚动写入 | 录屏末帧同样可见。 |
| 基线只移除底部默认锚点 | 录屏中首条消息出现在上方，改变了原有定位。 |
| 基线只移除问候的视口等高约束 | 录屏中首条消息可见，但问候位置改变。 |
| 把问候放到滚动视图的 overlay，保留空会话的 ScrollView | 27.2 仍有越界，气泡顶边 517.3 pt，视口底边 396 pt。 |
| 在同一位置单独渲染问候，首行到达时才创建 ScrollView | 27.2 连续四次气泡顶边均为 331.3 pt，26.5 连续两次通过。 |

早期探针的 `scrollViews.firstMatch` 还会匹配键盘候选条，录屏里可见的气泡也可能报找不到。修正后的断言用首条文字所属的滚动视图作为视口。个别基线运行未完成发送或通过，对这些轮次不计位置回归。诊断以同一次操作的录屏、视口和气泡坐标为准。

问题定位在沿用空时间线的滚动容器：键盘已弹起时，从占满视口的问候切换到矮小的首行，旧容器可将已存在的行留在视口下方。仅移动问候到 overlay 仍可复现。修法是在确定初始定位且会话确实为空时单独显示原问候，第一行出现后才创建原有的滚动时间线。首帧在当下的键盘高度布局。保留历史会话的默认底部锚点、未读反馈定位和后续消息滚动；没有增加延时。实验没有分辨出 SwiftUI 内部是哪条路径算错了偏移。

## 验证

- `/tmp/chat-first-regression-27.xcresult` 为 4/4，`/tmp/chat-first-regression-26.xcresult` 为 2/2。27.2 使用独立 runner 重跑三次也均通过（`/tmp/chat-first-cold-fix.xcresult`）。27.2 原始 PNG 中，空会话键盘收起时 y=105…685 pt、弹起时 y=105…396 pt 的时间线区域像素差均为 0。默认演示学员有历史时，计划、对话和反馈行的位置一致。[空态](evidence/2026-12-10-chat-first-message/empty-state.png) · [历史](evidence/2026-12-10-chat-first-message/history.png)
- 27.2 的图片、独立视频、训练组卡片与通用会话首条文字均可见。用测试夹具注入本地 JPEG、短 MP4 和组数据，走真实发送与渲染。补验的 JPEG 已解码为 240 × 160 pt，顶边 217.3 pt，底边 377.3 pt，完全落在 105…396 pt 视口。通用 `ConversationView` 本来就在有内容时才创建滚动时间线。26.5 也验证了同四类和首条文字。[同类截图](evidence/2026-12-10-chat-first-message/keyboard-attachments.jpg)
- `swift test --package-path Modules/ChatUI` 在主机 105/105 通过。26.5 的 StudentKit 聊天相关用例按语言分开跑，zh-Hans 14 个、en 1 个通过。未分语言的运行受进程本地化影响；额外 iOS 全量聊天包还有与本卡无关的视频徽章导出、尺寸断言失败。各端通过数分开统计。
- 两个指定 destination 的 `MeetPR-DemoStudent` 构建通过。对聊天实现和 UI 测试运行 `swiftlint lint --strict`（0 违规）、`xcrun swift-format lint --strict`、`git diff --check`，均通过。

## 复跑命令

从仓根运行，使用已安装的 xcodeproj Ruby gem。UI runner 与产品工程独立。

```sh
GEM_HOME="$(brew --prefix cocoapods)/libexec" ruby scripts/ui-tests/prepare-student-chat-project.rb /tmp/ChatFirst48.xcodeproj
for sim in 215ACED4-6274-47FA-8F65-0BEF6979DF72 7540ED27-FF4D-4FE5-8532-57AFF883E685; do
  xcodebuild -project MeetPR.xcodeproj -scheme MeetPR-DemoStudent -destination "platform=iOS Simulator,id=$sim" -derivedDataPath /tmp/ChatFirst48App build
  xcrun simctl install "$sim" /tmp/ChatFirst48App/Build/Products/DemoStudent-iphonesimulator/MeetPR.app
  xcodebuild -project /tmp/ChatFirst48.xcodeproj -scheme StudentChatUI -destination "platform=iOS Simulator,id=$sim" -parallel-testing-enabled NO -only-testing:StudentChatUI/StudentChatFirstMessageTests/testFirstTextIsVisibleWithoutScrolling -test-iterations 4 test
done
swift test --package-path Modules/ChatUI
swiftlint lint --strict Modules/StudentKit/Sources/StudentKit/Features/Coach/StudentBlackGoldChatView.swift scripts/ui-tests/StudentChatFirstMessageTests.swift
xcrun swift-format lint --strict Modules/StudentKit/Sources/StudentKit/Features/Coach/StudentBlackGoldChatView.swift scripts/ui-tests/StudentChatFirstMessageTests.swift
```

### 独立验证命令与日志

主机的 105/105 结果来自 XcodeBuildMCP 的 `swift_package_test(packagePath: "Modules/ChatUI", parallel: false)`。StudentKit 的 26.5 测试用 `StudentKitValidation` 的 `-testLanguage zh-Hans -testRegion CN` 与 `-testLanguage en -testRegion US` 分开执行。两台模拟器的完整 xcodebuild 调用、逐条 `-only-testing` 选择器及实际日志路径保存在[本次本机命令清单](evidence/2026-12-10-chat-first-message/verification-commands.txt)。额外全量运行还有三个与本卡无关的视频徽章测试失败，见 `/tmp/card48/packages.xcresult`。

独立夹具使用 `[CHAT48-FIXTURE]` 打印气泡与视口的坐标。两条本机验证流程曾共用 XCTest runner 标识，导致一次复跑中断，该次整体结果排除在首条文字红绿统计之外。新 runner 使用聊天定位专用 bundle ID。图片复核覆盖本地素材交给聊天后的渲染，未走物理相机。

补验本地 JPEG 时，另一个独立图片宿主曾超时。使用正式 Demo 的学生页面、仅替换测试素材来源和独立 runner 重新执行 `-only-testing:StudentChatUI/StudentChatFirstMessageTests/testPhoto`，27.2 单独运行 1/1 通过。图片解码、完整位于视口及可命中均已验证。另一个宿主的测试素材为竖图，实际宽度 134.7 pt，原先要求宽度超过 150 pt 的断言误报。改为等待解码后高度超过 150 pt 后，实际图片高 240 pt，位于视口内。该宿主在 27.2 的图片、独立视频、训练组分享、通用会话和历史入口合计 5/5 通过（`/tmp/chat-first-sweep-portrait.xcresult`）。[夹具实测截图](evidence/2026-12-10-chat-first-message/first-attachments.png)

### 工作区补验

26.5 中文模拟器合跑 ChatUI 和 StudentKit 相关用例，`/tmp/card48/packages-final.xcresult` 共 130 项，126 通过。三个视频徽章失败项为 `exportPlacesCardInFrame(_:)`、`exportPreservesVideoContract()`、`largerMarkKeepsCardHeight()`。第四项 `chatVideoLabelUsesEnglishExerciseNameInEnglishLocale()` 在中文环境返回中文，在另一次英文模拟器验证中通过。主机的隔离缓存运行中也观察到两项徽章导出报 AVFoundation -11834，跳过该 suite 后 103/103 通过。英文聊天与历史定位专项 6/6 通过。两项视频附修的先红后绿与兼容性结果见[视频 JOURNAL](2026-12-10-video-chain-hardening-ios.md)。

```sh
CLANG_MODULE_CACHE_PATH="$PWD/.build/verify/cache" swift test --package-path Modules/ChatUI --disable-sandbox --scratch-path .build/ChatUI --no-parallel --skip VideoBadgeExporterTests
.build/verify/student-test --no-parallel --filter 'chatVideoLabelUsesEnglishExerciseNameInEnglishLocale|studentChatHistoryPagingPrependsOlderMessagesAndReturnsStableAnchor|coachTabEntryWaitsForBothSourcesBeforeChoosingFirstUnreadOrLatest|entryAnchorCompensatesForPosterResizeAndReleasesForNativeScrolling|feedbackReadVisibilityMatchesMockupFiftyFivePercentBoundary|studentChatTimelineMergesAllFourPresentationKindsByTimestamp'
```
