# 127 学员训练统计与分享训练组 · iOS

2026-12-14 · T2 / P1 · [规格](../../specs/127-student-telemetry/SPEC.md) · [验收清单](../../specs/127-student-telemetry/ACCEPTANCE.md) · [协议](../../specs/127-student-telemetry/WIRE.md) · [讨论记录索引](../../specs/127-student-telemetry/TRACE.md)

基线为 origin/release/1.0 的 0f8b3df5（#561）。远端 docs/126-injury-consent 已占 126，本卡改用 127，技术分支 codex/student-telemetry-126 不改号。沿用 1.0 (50) 候选清单，未切包。跨端同一规格，以下只记录本仓实装和自测。合并须等 David。

## 操作和边界

- A1 使用原有「使用数据说明」弹层，原正文和链接不变，保留明确同意或暂不同意。对照官网 origin/master 的 b956e6b，版本为 2.3。原「知道了」和 2.2 均不构成有效同意，拒绝后仍能使用业务。登录页原来的链接文案不能当作行为采集授权。没有增加注册弹窗、登录拦截或重新启用延期的 #496。DemoStudent 不采集。未同意时不创建分析队列、诊断和独立反馈，授权后不补记之前的冷启。同意只覆盖行为分析，用户主动提交体验反馈走原独立接口。
- A2 登录状态改变时失效旧许可，按环境、同意版本、账号和登录代次隔离。冷启动恢复同一代次可重发，事件保留入队时的版本和 build。旧无归属队列保持原样，禁止套用新账号。已签名批次和独立反馈使用 X-MeetPR-Event-Auth，缺凭证不发送。服务端须先兼容独立反馈增加的 app_version 和 build。业务离线队列和分析队列分离。
- A3 由 Analytics 生产编码器生成两份合成样本供后端 PostgreSQL 临时库回放。本仓不访问线上库。真实入库、去重和故障验收以 085 的证据为准。
- A4 绑定申请、资料、回顾、成长按真实动作归因，取消与浏览不充当成功。训练页从首次有效操作开始，写组成功或进入可靠业务队列才记结果。区分逐组、整动作、长按补全、先记录再长按、补录、原始完成来源与后改。静默补齐由权威数据核对。键盘按有效编辑结算，批量目标的 field_edit 共用 fill 的 operation_id，单切 RPE/RIR 不作为清空。计时器沿用实际开始、调整与结束信号。
- A5 录制按设备就绪、实际开录、镜头、权限和中断记录，开录耗时从就绪起算。剪辑基线采用系统选区。用户确认发送时冻结业务目标和 send_id，导出失败沿同一 ID。普通组携带计划组和动作序号，自加动作按实际训练日、动作和序号。绑定后沿用真实日志，自动续传不算新确认，手动重试、换片、移除分列。客户端上传完成不能证明送达，1h、24h 和观察不足以服务端首次就绪和目标挂接对账。
- A6 文字前台停留和视频封面可见分别判断，加载失败不算完成组入口展示。点评主动点击、打点、标注加载与停留按会话记录。动作留言在创建会话前记确认，建会话失败和后续发送共用访问标识。聊天、动作留言、选组分列，不读正文。后续教练有消息与明确同组关联、后续训练次数复用由后端分开核对。
- A7 / A7b 保留原选组范围。对照本人 scope=all 当天已完成或失败且非 assumed 的真实日志，加载失败和没有记录分开。旧接口没有 ready_video_id 时兼容视频墙，列表截断或本地已上传与服务端结果冲突时禁止降为仅数据。计划组有片须等真实日志挂接，失败需显式重试，未绑草稿引导回训练页重试。完成后候选缺失待独立跟踪，未看到可分享组不能推断记录丢失。
- A8 上线前复核政策对新增互动分类、业务 UUID 关联和留存的披露，国内和 Global 均需核对。保护门禁包括服务端 085 / 0104 先行、人工确认和 T2 合并。若需回退，停止新版采集并回退应用，保留业务记录、原始队列和增量结构。不发布、不迁移、不删除数据。A9–A11 的网页和数据库验收分别在前后端仓办理。

## 模拟器

XcodeBuildMCP 指定 iPhone 17e（iOS 27.2），MeetPR-DemoStudent，仅合成学员数据。查看 [聊天加号菜单](evidence/127-ios/plus-open.jpg)、[未选择时按钮禁用](evidence/127-ios/picker-ready.jpg)、[选中计划组后仍须明确发送](evidence/127-ios/selected.jpg)。没有向真实教练发送消息，有视频、失败和重试走模拟传输测试。未做真机拍摄、生产账号升级、跨设备弱网上传或线上查询。

## 回归和证据

- 先红后绿，AnalyticsAPITests 首先复现未同意仍产生反馈、签名头缺失和反馈版本缺失，EventFlusherTests 首先复现切换账号后重试持有旧批次。StudentTelemetryTests 首先复现逐组和整动作混淆。新增接口先以未实现的编译失败验证，再用生产模块对相同输入核对事件。测试只使用合成数据。日志目录 /tmp/mpr126-ios，原始样本 /tmp/mpr126-ios.json 和 /tmp/mpr126-ios-legacy.json。
- 收货指出补录入口自调用，已恢复原 attemptKey 和每轮写入槽位重置逻辑。补充同意冷启动、批填关联、目标冲突、待绑重试、普通组和自加动作确认、可见性与建会话失败的定向返修。
- 08:12 远端 release/1.0 更新至 df3630d5。核实 #563 只增加伤病同意的规格和词汇，无本卡业务代码变化。独立复核又发现 scope=all 混合响应含孤立组时整页解码失败。mixedScopeKeepsCandidatesWhenARecordedSetHasLostItsPlan 先复现 logs[1].planExerciseId 为 null 的解码错误，修复后保留完整计划组和自加组。孤立组只提供 ID、日期与结果摘要给分母，不生成候选。detachedLogsAffectOnlyCoverageOnTheirRecordedDay 核对排除 assumed、异日并保留失败组。
- Swift Testing 实跑 Analytics 34、AppShell 158、ChatUI 125、Networking 168 通过。最后一轮独立反馈签名和版本见 current-analytics.log。同意版本、冷启、登录代次和两个地区提示见 shell-stable.log。计划组挂片、失败重试和建会话确认见 chat-current2.log。孤立组修复前后见 orphan-proper-red.log 和 orphan-green.log。
- StudentKit 并发全量中 TodayWorkoutQuickLogTests 已通过。旧视频诊断测试曾把未同意当作可写入队列，本轮因门禁收紧失败。改为显式同意的正常测试，另加无同意时不创建事件目录的负例。并发时多条上传异步等待同时超时，按原断言串行复跑，未放宽等待条件。详情见 student-full.log 和 student-serial.log。
- StudentKit 以 swift test --package-path Modules/StudentKit --no-parallel --jobs 4 -Xswiftc -gnone 复跑 1,541 项通过，含 3 项原有个人资料 known issue。TodayWorkoutQuickLogTests、上传队列竞态、无同意视频诊断、选组、键盘和点评定向断言均通过。五模块共 2,026 项。94 个变更 Swift 文件的 SwiftLint strict、swift-format strict 和 git diff --check 均通过。
- iPhone 17e 的 DemoStudent 测试宿主仅使用内存仓库。原配置依赖包未开 @testable，单次 test_sim 传 ENABLE_TESTABILITY=YES、SWIFT_OPTIMIZATION_LEVEL=-Onone、SWIFT_COMPILATION_MODE=incremental、-parallel-testing-enabled NO、-only-testing:MeetPRTests/AnalyticsNoticeHostTests。未改发版配置。3/3 通过。XCTest 附件来自 test_sim_2026-12-14T08-30-48-721Z_pid49643_56d4c84a.xcresult。
- [同意提示](evidence/127-ios/AnalyticsNotice.png) 可见暂不同意、同意和原政策链接。宿主单独加载真实弹层，没有切换真实账户或开启 Demo 分析。[补记三组](evidence/127-ios/QuickLog.png) 使用原 QuickLogSheet 和 TodayWorkoutViewModel.quickLog，核对三条真实内存记录。当前版本全天训练列表不挂旧补记按钮，未擅自恢复入口，未声称由训练首屏点入。
- 对照 [自动附片](evidence/127-ios/Attached.png) 与 [失败重传提示](evidence/127-ios/Retry.png)，两种状态下均没有去掉视频的控件。宿主真实选组后、未点发送时出站队列为空。与 ChatUI 的 failedAttachmentMustRecoverBeforeRetrySendsSameIntent 联合验证失败不会仅发送数据，重试仍用同一个意图。

## 发版线更新至 7fa1ccb1

- 初次提交 eee9bced 后 #558 进入 release/1.0。与其合并时保留两个地区的政策和服务条款链接、CN 正文、聊天与训练视频去定位。旧版 2026-12-12 的许可保留原值，只有本卡明确同意 2.3 才采集。拒绝记录只避免同版重复提示。旧键、历史布尔许可和演示模式均不能开启采集。#559 仍为其他独立候选，若合并，需复核授权时机和账号隔离，不能重复提示。
- 合并时旧判断接口无法表达拒绝和新许可，扩展 558 的版本测试先遇到缺少注入 defaults 及记录选择的错误。把决定写入和启动判断接入同一隔离存储后，AppShell 159 项两次通过。日志 558-red.log、558-green.log、558-release-shell.log。没有修改发版编译设置。
- iPhone 17e 上按相同宿主参数重验 3/3。更新[同意截图](evidence/127-ios/AnalyticsNotice.png)，两链接、同意和暂不同意均可见，正文未截断。源附件 test_sim_2026-12-14T08-45-58-409Z_pid99402_2733041d.xcresult。双地区正文与链接见组件测试，英文和繁体披露仍按发版清单复核。
- 去定位、视频上传等聚焦 12 项通过。未改变 #558 无法解析视频元数据时的既有处理，测试覆盖 MOV、MP4 样例，不承诺任意文件均可识别。独立 Standards 和 Spec 复审通过。
- [旧提交 CI](https://github.com/tianpingdeng112233-cell/meetpr/actions/runs/49245257576) 与本地编译并行时，前台中断和元数据取消两个自动重试测试在等待 uploaded 时超时。保留原测试和等待条件，合并后原样并行聚焦 3 轮各 2 项通过，约 1.02 秒。最终 CI 依最新提交判定。
- StudentKit 合并后串行 1547 项通过，含原有 3 项已知问题。合计五模块 2033 项。见 558-final-student.log。

## 并行执行时的前台判断

- 旧提交与 [cdb53a97 的 CI](https://github.com/tianpingdeng112233-cell/meetpr/actions/runs/49247846976) 两次完整并行均在 VideoExportInterruptionTests 的前台中断和元数据取消两例超时。两条路径在故障与自动重试之间各读两次前台状态，中间实际等待至少一秒。macOS 不用 UIKit，但读取固定的 true 时也在等待 MainActor。保留 iOS 的隔离和前台判定，macOS 直接异步返回原结果。没有修改用例、断言、超时、重试机制及 CI。
- 本地抽取原 getter，用单独进程占住主执行器至多 400ms。同时读 macOS 的常量，修改前等待约 398ms，修改后不足 1 微秒。原 2 例本地并行修改前超时，修改后每轮都通过。独立 Standards 与 Spec 复核通过。
- 多项目同时编译时，另有涉及主线程回调的上传测试超时。先后两批 19 和 22 个相关测试按原并行参数聚焦均通过。没有改变背景回调线程。整套 StudentKit 串行 1547 项通过。待负载降低后按 CI 原命令 swift test --package-path Modules/StudentKit --parallel --enable-code-coverage 完整 1547 项通过（8.276s，含 3 个既有已知问题），上述两例分别 1.546s 和 1.634s。见 /tmp/mpr126-ios/ci-local-fix-clean.log。并行负载仍可能影响同机测试。
- release/1.0 的 789a0e95 已含 #562，对照确认 PrivacyInfo.xcprivacy 增补 UserID 的分析用途。未改动该清单。

## 发版线合入 #559、#562 并切出 1.0 (50) 后

- 本轮同步至 release/1.0 已有的 b75c7ccd，替代上文对 #559 的预判。这里的代码不在 beta/1.0-50 标签中。本任务没有改动工程版本、隐私清单、签名或标签，未切包。保留 #559 登录、注册及 Apple、Google 登录前必勾，匿名和演示不弹。旧会话仅在启动恢复且开屏结束后显示更新提示。使用 #559 的版本键，旧 2026-12-12 和布尔许可不打开分析。登录成功并保存凭证后才写 2026-12-14，通过会话回调启用，不沿用 124 同意前排队的旧规则。恢复时暂不同意仍可训练，同版不重复提示。
- 集成先复现旧 PrivacyConsent.confirmPrivacyNotice 接口失效。改由已完成登录的状态变化回调统一绑定，测试直接核对凭证完成后首次发布会话时的同意版本。首次合并 166 项通过，再加未决冷启不能跟随下次主动登录的失败用例，改为只认启动时已有同意、原登录代次的启动，重测 AppShell 167 项通过。见 /tmp/mpr126-ios/559-{red,green,switch-red,switch-green}.log。五模块合计 2041 项，含 3 项既有已知问题。
- iPhone 17e 上 DemoStudent 合成宿主 3/3，更新[隐私政策已更新](evidence/127-ios/AnalyticsNotice.png)截图，服务条款、隐私政策、暂不同意和同意均完整。test_sim_2026-12-14T09-33-46-551Z_pid99402_2f7a1cac.xcresult。账号恢复及未登录不弹由组件和会话测试验证，不用真实账号或线上服务。Standards 与 Spec 独立静态复核通过。即将发版时仍须核对披露、真机升级及视频弱网。

## 2026-12-15 进入 51 在途清单，同步发版线已合并的 #566

- David 确认 50 已发，指定本卡随 51。见 [50 与 51 台账](https://github.com/tianpingdeng112233-cell/meetpr/commit/a362265a4f52a25b871c94bd0f03499dce5a3c13)。台账同步后的 [d97cfd50 检查](https://github.com/tianpingdeng112233-cell/meetpr/actions/runs/49468387092) 三项通过。#564 仍是候选草稿。T2 合并、0104 与后端上线各按原门禁，此次未执行。
- 之后发版线合入 #566，4d9eb837 与 d97cfd50 在 OnboardingWizardView 冲突。保留编辑态的唯一 onChange(initial: true) 及 #566 的任务取消、撤回失败提示和忙时保护。未读取伤病字段。冲突时观察者唯一性检查失败，处理后通过。
- 以 a362265a 比较两边，除本段记录外，交集 5 个文件的增删逐行一致，其余文件与各自来源内容一致。四个 Swift 文件的严格 SwiftLint、swift-format 均通过。本地 swift test 串行运行 StudentKit 1569 项通过（含原有 3 项已知问题），Analytics 34 项通过。日志在 /tmp/mpr126-ios/51-566-{StudentKit,Analytics}.log。
- Standards 独立静态复核通过，5 个交集文件逐字节匹配，1570 个本地化键无重复。Spec 独立静态复核通过，步骤仅传序号和枚举，伤病授权逻辑保留。此轮未新增 UI，也未重新走真机流程。以新提交 CI 为准。

## A12 · 2026-12-15 国内同意弹窗与 51 版本交接

- [50 的同意版本](https://github.com/tianpingdeng112233-cell/meetpr/blob/b75c7ccd298d10edb552e65d22cec8a2636c76cb/Modules/AppShell/Sources/AppShell/AnalyticsRootModifier.swift#L80) 是 2026-12-12。草稿 c0e7dd22 的 2026-12-14 保持有效，唯一定义移回 [AnalyticsRootModifier.currentNoticeVersion](../../Modules/AppShell/Sources/AppShell/AnalyticsRootModifier.swift#L12)。切 51 和 CN26 当天等 Claude 主会话通知 v2.4 正式生效日，同步替换此处与 [Android LEGAL_VERSION](https://github.com/tianpingdeng112233-cell/meetpr-rn/blob/afdb69b299cad89163dd17ec96d0fdab55151bb7/src/analytics/legal.ts#L7)，对照正式政策再验两种旧版本升级。未改政策正文、伤病授权、工程版本或签名。
- 三语资源首段测试先失败 6 个断言，补国内首段后通过。与 c0e7dd22 按字节对照，除三处前缀及空行外整份资源不变。升级用例先因缺少注入版本和统一入口失败，随后通过。模拟过渡版本过期使用 UUID，未指定未来日期。恢复的合成会话在作出决定前出现提示，同意或暂不同意后反复重建弹窗判定与冷启不再提示。未登录、演示和开屏不弹。
- AppShell 168 项、Analytics 35 项通过。当前许可无效时，公开入口不构造事件核心。真实事件队列和替身网络未产生文件或请求。同意后只收到一条新 screen_view，撤权后无新增。Standards 首轮指出发送端没有沿用测试套件，复核还发现新队列测试隔离不足。现按套件共享读写及实时许可，独立隔离队列测试会话和崩溃回调，复核通过。Spec 复核通过。测试日志见 /tmp/mpr126-ios/v24-{copy-red,copy-green,policy-red,policy-green,permit-red,permit-green,shell,analytics-final}.log。
- MeetPR-DemoStudent / DemoStudent，iPhone 17e，iOS 27.2。沿用本卡合成宿主，中文和英文各 2 项通过，附件来自 05-44-19-861Z 的 269b0031 和 05-43-03-600Z 的 348793e0。实看国内[中文](evidence/127-ios/51-zh-AnalyticsNotice.png)、[英文](evidence/127-ios/51-en-AnalyticsNotice.png)，深色大字中文[首段](evidence/127-ios/51-zh-AnalyticsNoticeLarge.png)和[末尾](evidence/127-ios/51-zh-AnalyticsNoticeLargeEnd.png)、英文[首段](evidence/127-ios/51-en-AnalyticsNoticeLarge.png)和[末尾](evidence/127-ios/51-en-AnalyticsNoticeLargeEnd.png)可滚动，按钮和两链接不随之移动。海外[中文](evidence/127-ios/51-zh-AnalyticsNoticeGlobal.png)和[英文](evidence/127-ios/51-en-AnalyticsNoticeGlobal.png)无新增文案。组件测试分别检查两链接地址和两个按钮动作。未连接线上服务，未做真实账号升级。
- [上一提交 CI](https://github.com/tianpingdeng112233-cell/meetpr/actions/runs/49470530891) 在 StudentKit 有 14 个视频上传用例超时。未改这些代码或等待时间，按用例名并行复跑 14 项全过，见 /tmp/mpr126-ios/v24-video.log。新提交须另验远端 CI。

## 2026-12-15 · 51 版本回归

- David 已指定 v2.4 正式生效日为 2026-12-15，替代前段待定的说明。#564 同步包含 #566 和 #567 的 release/1.0（f668feeb），伤病相关 5 个源码与测试文件保持原样。只改行为统计版本的唯一常量，CN26 同步使用相同日期。
- A12 使用隔离的 UserDefaults 和恢复会话，分别从 12-12 同意、12-14 同意与 12-14 拒绝升级。每个初态分别选同意和暂不同意。旧运行值下六组用例有 14 处断言失败，切换正式值后 AppShell 168 项通过。首次显示、三次重绘、冷启动、再次进入、撤权后即时停发均符合预期。未登录不弹。日志为 /tmp/mpr126-ios/v24-actual-{red,green}.log。
- 与 [上次 CI](https://github.com/tianpingdeng112233-cell/meetpr/actions/runs/49473789995) 比较，弹窗组件、资源和 Analytics 发送实现未变。重新按字节检查国内简繁英首段及原文、海外文案通过。沿用上节 iPhone 17e 截图与隔离队列验证。无真实账号操作，未切包。SwiftLint 和 swift-format 严格检查、独立 Standards 和 Spec 复核均通过。

### 51 发版线收货

2026-12-15 在 [#553 国内部署](https://github.com/tianpingdeng112233-cell/MeetPR-backend/actions/runs/49477833126) 和兼容检查通过后，[#564](https://github.com/tianpingdeng112233-cell/meetpr/pull/564) 合并到 release/1.0。202bbcf6 与 [CI 3/3 通过](https://github.com/tianpingdeng112233-cell/meetpr/actions/runs/49477118637) 的 f853c4ba 工作树完全一致。git merge-base 核实包含 f668feeb，未放宽视频上传时限，未改 build、标签或归档。
