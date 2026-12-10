# Xcode 27.2 发版线适配 · 2026-12-10

分支 `fix/xcode27-toolchain` 基于 `origin/release/1.0` 的 `33c286db`。本卡为 1.0(48) 待合入候选。Xcode 27.2 (27B52)、Swift 6.4.2。工作树已通过创建并删除临时文件的检查。

## 编译与依赖

- `AllDaySetRow.swift` 直接来自 `origin/fix/video-chain-hardening-ios`，两个 Git blob 同为 `4fca087778e6580f60d3b003e9afdf579da04248`。
- AppShell、CoachKit、DesignSystem、StudentKit 的测试依赖固定为 ViewInspector 0.10.5。0.10.3 在 AppShell 触发的 unsafeBitCast 崩溃已消失。工程 Package.resolved 的三个产品依赖沿用原锁定版本。
- 首轮用 Xcode 27.2 编译 MeetPR-DemoStudent（17e / iOS 27.2）和 MeetPR（MeetPR-CI / iOS 26.5），应用测试 11/11，覆盖 419/922 行。签名、构建号 47、CI 工作流和 xcstrings 沿用发版线版本。
- **权宜做法及跟进**：MeetPRTests 直接构造 StudentRootView 时，链接器找不到 Analytics.WorkoutSource 的 nominal type descriptor。泛型包装仍构造同一个根视图，避开测试目标对具体类型销毁代码的引用。待检查 MeetPRTests 到 Analytics 的目标链接关系，在修正链接或升级工具链后恢复直接构造，并重跑应用测试。

## 失败项处置

| 归类 | 首轮表现 | 处置与证据 |
|---|---|---|
| A · 编译和测试库 | AllDaySetRow 类型推断超时；AppShell 的 ViewInspector 崩溃 | 取指定分支原文件，升级四处测试依赖；两个应用方案编译，AppShell 完成测试。 |
| A · 资源查询 | 指定简中却取到英文；原 macOS 宿主可通过，Xcode 27 编译 catalog 后暴露 | 明确指定语言的资源契约直接读取对应编译后 lproj，与规格字面值比对。展示测试在实际资源语言下运行产品入口，简中、繁中、英文分别启动全量套件。 |
| A · 格式化与插值 | 测试制造了 `1 sets`、`Waiting 1 hours`、`週Mon·Wed` 等组合 | 对齐资源与格式化语言。分别验证英文 .one/复数键、占位符、组数、等待小时数、星期与标点。StudentStringsTests 已移除整函数已知问题块。 |
| A · 预期独立性 | 待办时间、负荷标签、计划提示的期望曾引用被测产品函数 | 改用三语规格字面值，包括「2 小时前」「自选重量」「自重」。按夹具区分动作名、用户输入和可本地化标签；用户输入保留原字。 |
| A · 系统服务 | 隔离进程内 Keychain 往返及 AVFoundation 导出失败 | 保留存储和编码断言，原生宿主验证。逐项列于附表。 |
| B1 · 永久删除确认 | 繁中给出「登出」 | 保留一条精确断言，见下表。 |
| B2 · 单侧肩伤 | 英文标题及备注使用复数部位名 | 三处分别验证正确字面值，仅在命中各自已知错串时登记。 |

**对首轮分类的更正。** iOS 上资源语言由 bundle 协商；给 String(localized:bundle:locale:) 传格式化 locale 不会切换 lproj。旧的 DEBUG macOS 垫片只在结果仍以 `student.` 起头时从源 catalog 取指定语言。SwiftPM 现在产出编译后的 lproj，返回真实译文，旧垫片不再进入。英文运行中显式混用中文 locale 的提醒测试可复现 `周Mon·Wed·Fri`；按实际界面语言调用后，三个独立进程均通过。

源码中确有显式 locale。TrainingWeekStrip、MeetWeightStrip 等视图转发界面环境，StudentDemoSeed 在构造双语演示字段时通过 fixtureName 选取指定 lproj。这些调用没有复现首轮所报的线上混文案。初始模拟器的 27 个失败函数、98 条失败断言及 macOS 首轮 StudentKit 的 100 个失败函数为历史观测数。

**DEBUG macOS 测试支持的唯一源码调整。** TodayWorkoutPresentation 和 WorkoutCompletionPresentation 的隐式组数路径没有 locale 注入点。StudentStrings.replacing 的双参数重载仅在 `#if DEBUG && os(macOS)` 编译，有编译资源时从 bundle 语言选择单复数，无对应 lproj 则走原 .current 路径。删除新增条件块后，文件与基线逐字节相同，SHA-256 为 `04de93de9fc2333256b382fa95251b0165e4e0c492d41280f2918b10bfb900ef`。用同一套工具链、CoreModels 模块、真实 MeetCopy 和生成的 bundle accessor 独立编译前后版本，Mach-O 的 `__TEXT,__text` 逐字节相同：iOS 模拟器 Debug 540872 字节、Release 461892 字节，macOS Release 497704 字节。原始哈希在 `.build/x27/repair/logs/compiled-bytes.log`。

## 保留的已知问题

返修前有 5 处 withKnownIssue 语法位置，包装展开到 44 个测试中的 66 个测试调用点。返修后有 3 处语法位置，4 个测试各有 1 个断言，涉及 2 个产品问题。撤去 54 个直接语言错配包装调用、5 个组数包装调用、3 个周期格包装调用，以及教练等待时间标注。原先 3 个真实调用点保留，另将曾误作英文期望的单肩备注改为正确期望并精确标注。三个旧模拟器结果记录的已知断言数依次为简中 97、繁中 178、英文 126，本轮分别为 0、1、3。

| 项 | 测试断言 | 正确预期与实际 | 产品调用及影响 |
|---|---|---|---|
| B1 · 繁中 | [AccountLedgerTests · deleteAccountRequiresExactConfirmationWord](../../Modules/StudentKit/Tests/StudentKitTests/Features/MyProfile/AccountLedgerTests.swift) | 确认词应表达永久删除。资源实际为「登出」，简中「注销」，英文 “Delete account”。 | [删除确认表单](../../Modules/StudentKit/Sources/StudentKit/Features/MyProfile/AccountSecuritySheets.swift) 显示并要求输入这个词，[ViewModel](../../Modules/StudentKit/Sources/StudentKit/Features/MyProfile/AccountSecurityViewModels.swift) 放行删除。资源键 student.accountSecurityViewModels.copy001 的繁中值自 1b985255 起已在发版线。 |
| B2 · 英文 | [MyProfileV3PresentationTests · profileV3PresentationKeepsRetainedProfileValuesWithReadiness](../../Modules/StudentKit/Tests/StudentKitTests/Features/MyProfile/MyProfileV3PresentationTests.swift) | `Shoulder injury` → `Shoulders injuries` | [个人页伤病标签](../../Modules/StudentKit/Sources/StudentKit/Features/MyProfile/MyProfileV3Presentation.swift) 把复数部位名填入 `{0} injuries`。 |
| B2 · 英文 | [ProfileDetailPagesTests · profileHealthRowsKeepSummariesAndExistingDestinations](../../Modules/StudentKit/Tests/StudentKitTests/Features/MyProfile/ProfileDetailPagesTests.swift) | `Shoulder injury` → `Shoulders injuries` | [健康详情行](../../Modules/StudentKit/Sources/StudentKit/Features/MyProfile/ProfileDetailPage.swift) 显示同一伤病标签。 |
| B2 · 英文 | [ProfileSummaryFormatterTests · injuriesSummaryCombinesNotesAndAreas](../../Modules/StudentKit/Tests/StudentKitTests/Features/MyProfile/ProfileSummaryFormatterTests.swift) | `Left shoulder impingement (Shoulder)` → `Left shoulder impingement (Shoulders)` | [资料卡](../../Modules/StudentKit/Sources/StudentKit/Features/MyProfile/ProfileCardsSection.swift) 展示 [伤病摘要](../../Modules/StudentKit/Sources/StudentKit/Features/MyProfile/OnboardingSummaryFormatter.swift)，单侧备注使用了复数部位名。 |

## 验证

iPhone 17e（215ACED4-6274-47FA-8F65-0BEF6979DF72），iOS 27.2。StudentKitValidation 三轮均开覆盖率，同一设备逐轮运行。

| 语言 | 正常通过 | 已知失败 | 意外失败 | 跳过 | 总数 |
|---|---:|---:|---:|---:|---:|
| 简中 zh-Hans/CN | 1451 | 0 | 0 | 0 | 1451 |
| 繁中 zh-Hant/TW | 1450 | 1 | 0 | 0 | 1451 |
| 英文 en/GB | 1448 | 3 | 0 | 0 | 1451 |

下表列 macOS 各包验证。正常通过不含已知失败、跳过。六个包在受限进程中使用工作树缓存和 `--disable-sandbox` 运行 manifest，测试保留 CI 的 `--parallel --enable-code-coverage`。三个需要原生服务的包使用主机 SwiftPM 并行测试。

| Swift 包 | 正常通过 | 已知失败 | 原有跳过 | 验证方式 |
|---|---:|---:|---:|---|
| Analytics | 30 | 0 | 0 | 并行＋覆盖率 |
| AppShell | 139 | 0 | 1 | 主机并行 |
| ChatUI | 105 | 0 | 0 | 主机并行 |
| CoachKit | 496 | 0 | 0 | 并行＋覆盖率 |
| CoreModels | 168 | 0 | 0 | 并行＋覆盖率 |
| DesignSystem | 84 | 0 | 0 | 并行＋覆盖率 |
| Networking | 164 | 0 | 0 | 并行＋覆盖率 |
| RepositoryContracts | 6 | 0 | 0 | 并行＋覆盖率 |
| StudentKit | 1456 | 3 | 0 | 主机并行，共 1459 个测试 |

**验证边界。** David 在本轮返修前已在主机按 CI 原命令跑通九包。本轮九包均尝试 workflow 原命令 `swift test --package-path "$package" --scratch-path "$scratch" --parallel --enable-code-coverage`，当前会话在 manifest 阶段得到 `sandbox-exec: sandbox_apply: Operation not permitted`。首轮受限进程实测 AppShell 3 项 Keychain/角色恢复测试失败，ChatUI 2 个导出测试（3 个参数用例）失败，StudentKit 至少 5 项媒体测试无法编码后停滞。原生 SwiftPM 宿主运行这三包可使用这些系统服务，其工具接口不支持本工具链的覆盖率参数。首轮 CI 的 xcodebuild 原命令也因 SourcePackages 缓存不可写返回 74，改用工作树 DerivedData 在专用设备完成应用测试。返修后的九包原命令同条件全绿和远端 CI 状态仍待验证。工作树无提交、无推送。

全仓 strict SwiftLint 检查 1516 个文件，0 项违规。递归 strict swift-format、模块边界检查和 git diff --check 均以 0 退出。两位只读审查者已复核代码，Standards 和 Spec 的返修意见均已关闭。三语 xcresult 位于 `.build/x27/repair/verified-{zh-Hans,zh-Hant,en}.xcresult`，包日志及字节比对见 `.build/x27/repair/logs/`，首次应用测试见 `.build/x27/TestResults2.xcresult`。

## 初始失败逐项索引

按最初失败时显示的函数名或测试标题索引，参数化用例去重。A 项列出修复或宿主复核方式；含 B 类断言的测试标出对应编号。部分测试在返修时更名以反映实际运行语言。

| 分类 | 包 | 最初的失败测试 | 处置 |
|---|---|---|---|
| A | AppShell | [`loginViewRendersPhonePasswordAndSubmitButton()`](../../Modules/AppShell/Tests/AppShellTests/Auth/AuthFlowSnapshotTests.swift) | 将渲染值与编译后的当前语言资源比较，再从源 catalog 校验简中。 |
| A | AppShell | [`validatesChineseNationalPhoneNumbers()`](../../Modules/AppShell/Tests/AppShellTests/Auth/AuthFormViewModelTests.swift) | 将渲染值与编译后的当前语言资源比较，再从源 catalog 校验简中。 |
| A | AppShell | [`cachedCoachIsBlockedBeforeRefresh()`](../../Modules/AppShell/Tests/AppShellTests/Auth/CoachAppGateTests.swift) | 隔离进程中 Keychain 写入/读回失败；主机套件通过，保留真实存储和断言。 |
| A | AppShell | [`keychainTokenStoreRoundTripsCachedUser()`](../../Modules/AppShell/Tests/AppShellTests/Auth/TokenStoreTests.swift) | 隔离进程中 Keychain 写入/读回失败；主机套件通过，保留真实存储和断言。 |
| A | AppShell | [`keychainTokenStoreSavesReadsAndClearsTokens()`](../../Modules/AppShell/Tests/AppShellTests/Auth/TokenStoreTests.swift) | 隔离进程中 Keychain 写入/读回失败；主机套件通过，保留真实存储和断言。 |
| A | ChatUI | [`export preserves orientation, audio, duration, and burns the badge into every segment`](../../Modules/ChatUI/Tests/ChatUITests/VideoBadgeExporterTests.swift) | AVFoundation 导出在受限进程报 -11834；相同测试在主机正常编码。保留原测试。 |
| A | ChatUI | [`exportPlacesCardInFrame(_:)`](../../Modules/ChatUI/Tests/ChatUITests/VideoBadgeExporterTests.swift) | AVFoundation 导出在受限进程报 -11834；相同测试在主机正常编码。保留原测试。 |
| A | CoachKit | [`orders videos, unread, missed training, then applications`](../../Modules/CoachKit/Tests/CoachKitTests/Features/Dashboard/CoachTodayTodoListTests.swift) | 分别校验两小时的待办排序与完整文字、一小时的单数文案。以三语字面值作期望，并使格式化语言与资源一致。 |
| A | CoachKit | [`muscleGroupTextCoversAllEightAllowedGroups()`](../../Modules/CoachKit/Tests/CoachKitTests/Features/Shared/CoachStudentFormattingReadinessTests.swift) | 按顺序校验八个肌群的本地化显示名。 |
| A | CoachKit | [`statusTextFlipsToOverdueCopyPastExpectedEnd()`](../../Modules/CoachKit/Tests/CoachKitTests/Features/StudentDetail/EvaluationBannerViewModelTests.swift) | 校验已逾期两天的完整插值文本。 |
| A | CoachKit | [`detailDefinesFiveSectionsInSpecOrder()`](../../Modules/CoachKit/Tests/CoachKitTests/Features/StudentDetail/StudentDetailViewModelTests.swift) | 按顺序校验五个分区的本地化显示名。 |
| A | CoachKit | [`completionIssuesFlagsZeroWeightThenClearsWhenFilled()`](../../Modules/CoachKit/Tests/CoachKitTests/Planning/PlanningCoachPolishTests.swift) | 用夹具的训练日 1、3、5、三个动作名及对应语言的完整缺重量提示校验顺序和内容。 |
| A | CoachKit | [`weightEntryBasesOfferOneRMAndSameDayMainTopWeight()`](../../Modules/CoachKit/Tests/CoachKitTests/Planning/WeightEntryPanelTests.swift) | 140 kg 来自同日深蹲主项，修正误写为卧推的测试夹具期望。 |
| A | DesignSystem | [`labelsAreStable()`](../../Modules/DesignSystem/Tests/DesignSystemTests/AppearanceTests.swift) | 读取当前资源包核对渲染值，再独立核对简中 catalog、插值及嵌套参数。 |
| A | DesignSystem | [`Accessibility text matches empty, collar-only, and loaded branches`](../../Modules/DesignSystem/Tests/DesignSystemTests/PlateBreakdownTests.swift) | 读取当前资源包核对渲染值，再独立核对简中 catalog、插值及嵌套参数。 |
| A | DesignSystem | [`ExerciseCard partial recorded sets still produce a receipt`](../../Modules/DesignSystem/Tests/DesignSystemTests/W1ContractTests.swift) | 读取当前资源包核对渲染值，再独立核对简中 catalog、插值及嵌套参数。 |
| A | DesignSystem | [`ExerciseCard summary includes failed-set suffix`](../../Modules/DesignSystem/Tests/DesignSystemTests/W1ContractTests.swift) | 读取当前资源包核对渲染值，再独立核对简中 catalog、插值及嵌套参数。 |
| A | DesignSystem | [`Product/presentation defaults are mapped without data defaults`](../../Modules/DesignSystem/Tests/DesignSystemTests/W1ContractTests.swift) | 读取当前资源包核对渲染值，再独立核对简中 catalog、插值及嵌套参数。 |
| A | StudentKit | [`dashboardLiftSubtitlesUseWholeLocalizedPhrases()`](../../Modules/StudentKit/Tests/StudentKitTests/ConcatenatedLabelsTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`trainingDayNamesUseWholeLocalizedPhrases()`](../../Modules/StudentKit/Tests/StudentKitTests/ConcatenatedLabelsTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`activeCoachContextUsesBindNameAndChineseFallback()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/Bind/BindGateChatWiringTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`firstRunWelcomeTitleUsesSpecifiedNameRule(name:language:expected:)`](../../Modules/StudentKit/Tests/StudentKitTests/Features/Bind/BindGateViewModelFirstRunTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`invalidCodeShowsFieldErrorAndWritesNoStash()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/Bind/EnterCodeViewModelTests.swift) | 对照当前语言的无效邀请码提示，继续验证输入保留及无缓存写入。 |
| A | StudentKit | [`CN retains its invitation paste label and action`](../../Modules/StudentKit/Tests/StudentKitTests/Features/Bind/InviteCodeEntryTests.swift) | 从 StudentKit 生成的资源符号读取按钮文本，并照常点击验证回调。 |
| A | StudentKit | [`spec095PendingSubtitleHandlesEmptyNamedAndCoachNamesInAllLocales()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/Bind/PendingBindViewModelTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`waitingDescriptionClampsClockSkewToZero()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/Bind/PendingBindViewModelTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`waitingDescriptionFormatsMinutesHoursDays()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/Bind/PendingBindViewModelTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`chatVideoLabelUsesEnglishExerciseNameInEnglishLocale()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/Dashboard/StudentChatTimelineTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`chatVideoLabelUsesSameOneBasedSetNumberAsFeedbackArchive()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/Dashboard/StudentChatTimelineTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`activeEvaluationShowsCountdownAndProgress()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/Evaluation/EvaluationPeriodViewModelTests.swift) | 按当前语言校验评估期提示，保留日期与进度断言。 |
| A | StudentKit | [`overdueShowsNeutralClosingCopyWithoutNegativeHint()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/Evaluation/EvaluationPeriodViewModelTests.swift) | 按当前语言校验评估期提示，保留日期与进度断言。 |
| A | StudentKit | [`feedbackVideoSummaryDisplaysFirstZeroBasedSetAsOne()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/FeedbackInbox/FeedbackVideoPresentationTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`feedbackVideoSummaryDropsMissingParts()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/FeedbackInbox/FeedbackVideoPresentationTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`feedbackVideoSummaryUsesEnglishExerciseNameInEnglishLocale()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/FeedbackInbox/FeedbackVideoPresentationTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`changePasswordValidatesLocallyAndMapsMismatch()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/MyProfile/AccountLedgerTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`deleteAccountFailureKeepsLocalStateAndAllowsRetry()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/MyProfile/AccountLedgerTests.swift) | 成功/重试路径使用页面要求的确认词；繁中词义另列 B。 |
| A、B1 | StudentKit | [`deleteAccountRequiresExactConfirmationWord()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/MyProfile/AccountLedgerTests.swift) | 成功/重试路径使用页面要求的确认词；繁中词义另列 B。 |
| A | StudentKit | [`profileV3PresentationKeepsCustomTimerWithoutReadiness()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/MyProfile/MyProfileV3PresentationTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A、B2 | StudentKit | [`profileV3PresentationKeepsRetainedProfileValuesWithReadiness()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/MyProfile/MyProfileV3PresentationTests.swift) | 按实际资源语言校验保留资料、导航和伤病摘要。英文单肩标签单列 B2。 |
| A | StudentKit | [`profileAboutRowsKeepOrderValuesAndExistingEditors()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/MyProfile/ProfileDetailPagesTests.swift) | 按界面语言检视行标题，保留行顺序、点击及跳转断言。 |
| A、B2 | StudentKit | [`profileHealthRowsKeepSummariesAndExistingDestinations()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/MyProfile/ProfileDetailPagesTests.swift) | 按实际资源语言校验保留资料、导航和伤病摘要。英文单肩标签单列 B2。 |
| A | StudentKit | [`profileInjuryHistoryTitleMatchesMenuAndDetailInAllLanguages()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/MyProfile/ProfileDetailPagesTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`profileMenuValuesKeepExistingSummariesAndExplicitEmptyValues()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/MyProfile/ProfileHomePresentationTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`backgroundSummaryFormatsYearsAndStances()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/MyProfile/ProfileSummaryFormatterTests.swift) | 固定三种语言的完整资料摘要，包括数值、顺序及空态。 |
| A | StudentKit | [`basicsSummaryFormatsGenderAgeHeightWeight()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/MyProfile/ProfileSummaryFormatterTests.swift) | 固定三种语言的完整资料摘要，包括数值、顺序及空态。 |
| A | StudentKit | [`emptyProfileSummariesFallBackToPlaceholder()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/MyProfile/ProfileSummaryFormatterTests.swift) | 固定三种语言的完整资料摘要，包括数值、顺序及空态。 |
| A、B2 | StudentKit | [`injuriesSummaryCombinesNotesAndAreas()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/MyProfile/ProfileSummaryFormatterTests.swift) | 独立校验备注及单侧肩伤的完整字面值。英文复数偏差列入 B2。 |
| A | StudentKit | [`A single Sunday uses Calendar weekday one`](../../Modules/StudentKit/Tests/StudentKitTests/Features/MyProfile/TrainingReminderTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`Multiple weekdays produce one deterministic request each`](../../Modules/StudentKit/Tests/StudentKitTests/Features/MyProfile/TrainingReminderTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`Summary is localized in Chinese and English`](../../Modules/StudentKit/Tests/StudentKitTests/Features/MyProfile/TrainingReminderTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`retiredV1TokensStillResolveLabels()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/Onboarding/EquipmentPrefillTests.swift) | 按界面语言校验旧设备标识的显示名，保留原标识映射。 |
| A | StudentKit | [`day detail renders source index zero as set one`](../../Modules/StudentKit/Tests/StudentKitTests/Features/SetNumberSurfaceTests.swift) | 在界面当前语言查找第 1 组，验证源索引 0、序号和记录内容。 |
| A | StudentKit | [`feedback detail renders source index zero as set one`](../../Modules/StudentKit/Tests/StudentKitTests/Features/SetNumberSurfaceTests.swift) | 在界面当前语言查找第 1 组，验证源索引 0、序号和记录内容。 |
| A | StudentKit | [`history entries render source index zero as set one`](../../Modules/StudentKit/Tests/StudentKitTests/Features/SetNumberSurfaceTests.swift) | 在界面当前语言查找第 1 组，验证源索引 0、序号和记录内容。 |
| A | StudentKit | [`history extra sets use the standard result format without a checkmark`](../../Modules/StudentKit/Tests/StudentKitTests/Features/SetNumberSurfaceTests.swift) | 在界面当前语言查找第 1 组，验证源索引 0、序号和记录内容。 |
| A | StudentKit | [`self-added history uses standard exercise typography and numbered result rows`](../../Modules/StudentKit/Tests/StudentKitTests/Features/SetNumberSurfaceTests.swift) | 在界面当前语言查找第 1 组，验证源索引 0、序号和记录内容。 |
| A | StudentKit | [`set entry sheet renders a source-zero draft as set one`](../../Modules/StudentKit/Tests/StudentKitTests/Features/SetNumberSurfaceTests.swift) | 在界面当前语言查找第 1 组，验证源索引 0、序号和记录内容。 |
| A | StudentKit | [`rangesBodyweightAndEffortPrescriptions(sample:)`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/AllDaySummaryTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`resolvedPercentageAndEmptyAddedExercise()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/AllDaySummaryTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`exerciseMessageUsesAnIconAndCenteredDialogCopy()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/AllDayWalkthrough3Tests.swift) | 查找对应语言的已批准控件文字，保留点击、图标及布局断言。 |
| A | StudentKit | [`percentagePrescriptionRemainsAtTheEndOfEachExpandedSet()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/AllDayWalkthrough3Tests.swift) | 查找对应语言的已批准控件文字，保留点击、图标及布局断言。 |
| A | StudentKit | [`localizedLabelsAndPoundsNeverAlterComparisons()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/CycleOutlookPlanTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`percentageAnchorsAndRangeUpperBoundsUseTrainingPolicy()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/CycleOutlookPlanTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`rirUsesEquivalentRPEForLoadAndScore()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/CycleOutlookPlanTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`matchesApprovedReference(fixture:)`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/CycleOutlookTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`cardsMatchApprovedCopyWithoutCrossReferencingTheOtherScale()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/EffortExplainerTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`hintUsesRemainingRepsWithoutRPEConversion()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/EffortExplainerTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`exerciseNoteCardLabelsStudentMessageAndKeepsWireBody()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/ExerciseNoteCardTests.swift) | 按当前语言查找备注标题，并验证教练/学员原始消息内容。 |
| A | StudentKit | [`heterogeneousPrescriptionsKeepEachWeightAndDisplayNumber()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/HeroPrescriptionRowsTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`bodyweightCompactRowsUseTheHeaderUnitAlongsideFixedRows()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/LoadTypePresentationTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`bareBarWithoutCollarUsesExactEmptyBarCopy()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/SetEntryPlateMathTests.swift) | 按界面语言核对空杆、卡扣、杠铃片组合的重量与提示。 |
| A | StudentKit | [`collarOnlyLoadReadsAsCollarOnly()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/SetEntryPlateMathTests.swift) | 按界面语言核对空杆、卡扣、杠铃片组合的重量与提示。 |
| A | StudentKit | [`groupedPlateCopyAndCollarSuffixAreExact()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/SetEntryPlateMathTests.swift) | 按界面语言核对空杆、卡扣、杠铃片组合的重量与提示。 |
| A | StudentKit | [`descriptionMapsEveryHalfStepToRIRCopy()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/SetEntryRPEScaleTests.swift) | 按界面语言逐项核对每半步 RPE 对应的说明和边界值。 |
| A | StudentKit | [`logoutCountIsInterpolatedInEveryLanguage()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/SetSyncLogoutTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`setVideoUploadIndicatorAccessibilityLabelsAreDistinct()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/SetVideoUploadIndicatorStyleTests.swift) | 对照当前语言的可访问性状态名称，继续验证不同状态可区分。 |
| A | StudentKit | [`completionPresentsCelebrationWhileSendingThenConfirmsReceipt()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/TodayWorkoutCompletionInFlightTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`completionSendingReceiptIsLocalizedInBothLanguages()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/TodayWorkoutCompletionInFlightTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`partialRealLogResumesRecordingHero()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/TodayWorkoutPresentationTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`lowBarStudentGetsSquatTitleForLowBarVariationDay()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/TodayWorkoutTitleResolverTests.swift) | 在当前语言中验证训练日标题和动作名称匹配。 |
| A | StudentKit | [`todayWorkoutViewModelExplainsServerRecordingFailure()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/TodayWorkoutViewModelTests.swift) | 核对当前语言的错误或重试文案，保留会话、训练记录及草稿状态断言。 |
| A | StudentKit | [`todayWorkoutViewModelKeepsWorkoutAndDraftWhenRecordingFails()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/TodayWorkoutViewModelTests.swift) | 核对当前语言的错误或重试文案，保留会话、训练记录及草稿状态断言。 |
| A | StudentKit | [`todayWorkoutViewModelMapsExpiredSessionDuringLoadToLoginMessage()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/TodayWorkoutViewModelTests.swift) | 核对当前语言的错误或重试文案，保留会话、训练记录及草稿状态断言。 |
| A | StudentKit | [`todayWorkoutViewModelMapsExpiredSessionDuringSaveToLoginMessage()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/TodayWorkoutViewModelTests.swift) | 核对当前语言的错误或重试文案，保留会话、训练记录及草稿状态断言。 |
| A | StudentKit | [`todayWorkoutViewModelMapsGenericLoadFailureToRetryMessage()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/TodayWorkoutViewModelTests.swift) | 核对当前语言的错误或重试文案，保留会话、训练记录及草稿状态断言。 |
| A | StudentKit | [`pageOrdersCompletedBeforeHeroAndRestoresAfterCancellation()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/TrainingFlowTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`futureDayUnlockCopyUsesPreviousTrainingDayName()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/TrainingTabRedesignTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`cellsUseDatesOrBehindAndAccessibleSequenceCodes()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/TrainingWeekPresentationTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`weekStatusUsesLocalizedPluralOnlyForCurrentWeek()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/TrainingWeekPresentationTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`aggregatesCompletedRowsUsingMockupCompletionRules()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/WorkoutCompletionPresentationTests.swift) | 为各语言分别校验完成回执，保留 PR、组数、重量及状态边界。 |
| A | StudentKit | [`coachNameContainingRoleIsNotDuplicated(_:)`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/WorkoutCompletionPresentationTests.swift) | 为各语言分别校验完成回执，保留 PR、组数、重量及状态边界。 |
| A | StudentKit | [`missingStreakStaysHiddenAtThePresentationBoundary()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/WorkoutCompletionPresentationTests.swift) | 为各语言分别校验完成回执，保留 PR、组数、重量及状态边界。 |
| A | StudentKit | [`personalRecordRequiresMoreWeightOrEqualWeightWithMoreReps()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/WorkoutCompletionPresentationTests.swift) | 为各语言分别校验完成回执，保留 PR、组数、重量及状态边界。 |
| A | StudentKit | [`planComparisonIncludesBoundariesAboveAndBelow()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/WorkoutCompletionPresentationTests.swift) | 为各语言分别校验完成回执，保留 PR、组数、重量及状态边界。 |
| A | StudentKit | [`wholeNumberMainRPEDropsTheDecimalWhileAverageKeepsIt()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TodayWorkout/WorkoutCompletionPresentationTests.swift) | 为各语言分别校验完成回执，保留 PR、组数、重量及状态边界。 |
| A | StudentKit | [`meetStripCopyUsesGenericMeetAndTodayInAllLanguages()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TrainingHistory/MeetWeightStripPresentationTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`progressMenuValuesCoverLoadedEmptyAndUnreadStates()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/TrainingHistory/ProgressMenuTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`Cancelling video export removes its partial output`](../../Modules/StudentKit/Tests/StudentKitTests/Features/VideoUpload/AVFoundationVideoExporterTests.swift) | 受限进程的 AV 编码不可用；保留真实媒体测试，在主机复核。 |
| A | StudentKit | [`Eligible source is remuxed without re-encoding its video samples`](../../Modules/StudentKit/Tests/StudentKitTests/Features/VideoUpload/AVFoundationVideoExporterTests.swift) | 受限进程的 AV 编码不可用；保留真实媒体测试，在主机复核。 |
| A | StudentKit | [`Video export preserves the full portrait preferred transform`](../../Modules/StudentKit/Tests/StudentKitTests/Features/VideoUpload/AVFoundationVideoExporterTests.swift) | 受限进程的 AV 编码不可用；保留真实媒体测试，在主机复核。 |
| A | StudentKit | [`Video export produces a readable, fast-start H.264 MP4 without upscaling`](../../Modules/StudentKit/Tests/StudentKitTests/Features/VideoUpload/AVFoundationVideoExporterTests.swift) | 受限进程的 AV 编码不可用；保留真实媒体测试，在主机复核。 |
| A | StudentKit | [`passthroughTrimKeepsOnlySamplesFromTheSelectedRange()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/VideoUpload/PassthroughVideoTrimExporterTests.swift) | 受限进程的 AV 编码不可用；保留真实媒体测试，在主机复核。 |
| A | StudentKit | [`passthroughTrimOfAShortSourceKeepsTheWholeClip()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/VideoUpload/PassthroughVideoTrimExporterTests.swift) | 受限进程的 AV 编码不可用；保留真实媒体测试，在主机复核。 |
| A | StudentKit | [`passthroughTrimOutputNeverOvershootsTheSelectionCap()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/VideoUpload/PassthroughVideoTrimExporterTests.swift) | 受限进程的 AV 编码不可用；保留真实媒体测试，在主机复核。 |
| A | StudentKit | [`setOrdinalIsInterpolatedInBothLanguages()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/VideoUpload/SetEntryVideoPlayerTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`uploadNotificationRequestsNormalAuthorizationAndUsesAggregateCopy()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/VideoUpload/UploadFailureNotificationTests.swift) | 按界面语言核对上传失败数量、通知标题及正文。 |
| A | StudentKit | [`preparingControlsShowProgressWithoutActions()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/VideoUpload/VideoAttachmentV3StateTests.swift) | 按界面语言查找准备进度文本，验证操作控件的显隐。 |
| A | StudentKit | [`viewModelExposesUploadDurationLimitAndProcessingErrors()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/VideoUpload/VideoAttachmentViewModelTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`realMediaTrimHandoffUsesEditedURLForEveryReviewConsumer()`](../../Modules/StudentKit/Tests/StudentKitTests/Features/VideoUpload/VideoTrimCompletionTests.swift) | 沙箱中的真实媒体夹具无法编码；主机全量复跑通过。 |
| A | StudentKit | [`allDayProjectionKeepsExplicitWeightAndEffort(mode:)`](../../Modules/StudentKit/Tests/StudentKitTests/Repository/AllDayProjectionTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`legacyMarkerBodyweightJSONDecodesAndProjectsWithoutRPE10()`](../../Modules/StudentKit/Tests/StudentKitTests/Repository/StudentPlanIntensityProjectionTests.swift) | 使用界面当前语言的固定样本，核对负荷、次数、RPE/RIR 和摘要。 |
| A | StudentKit | [`legacyMarkerBodyweightProjectionIgnoresCompatibilityRPE(note:)`](../../Modules/StudentKit/Tests/StudentKitTests/Repository/StudentPlanIntensityProjectionTests.swift) | 使用界面当前语言的固定样本，核对负荷、次数、RPE/RIR 和摘要。 |
| A | StudentKit | [`loadTypeLegacyProjectionDoesNotInventIntensity(mode:targetRPE:)`](../../Modules/StudentKit/Tests/StudentKitTests/Repository/StudentPlanIntensityProjectionTests.swift) | 使用界面当前语言的固定样本，核对负荷、次数、RPE/RIR 和摘要。 |
| A | StudentKit | [`loadTypeLegacyProjectionKeepsCanonicalIntensityRange(mode:)`](../../Modules/StudentKit/Tests/StudentKitTests/Repository/StudentPlanIntensityProjectionTests.swift) | 使用界面当前语言的固定样本，核对负荷、次数、RPE/RIR 和摘要。 |
| A | StudentKit | [`loadTypeLegacyProjectionKeepsRIRPercentageAndIncompleteRange(mode:)`](../../Modules/StudentKit/Tests/StudentKitTests/Repository/StudentPlanIntensityProjectionTests.swift) | 使用界面当前语言的固定样本，核对负荷、次数、RPE/RIR 和摘要。 |
| A | StudentKit | [`holdTitleAndAccessibilityLabelMatchInAllLanguages()`](../../Modules/StudentKit/Tests/StudentKitTests/Repository/StudentPlanRepositoryTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`accessoryPercentageSubtitleExplainsThatNoConversionOccurs()`](../../Modules/StudentKit/Tests/StudentKitTests/StudentIntensityFormattingTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`e1RMAndFallbackSubtitlesNameTheAnchorActuallyUsed()`](../../Modules/StudentKit/Tests/StudentKitTests/StudentIntensityFormattingTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`heroUsesPercentageAsPrimaryTextWithoutFabricatedRPE()`](../../Modules/StudentKit/Tests/StudentKitTests/StudentIntensityFormattingTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`heterogeneousSetsSummarizeAsCountOnly()`](../../Modules/StudentKit/Tests/StudentKitTests/StudentIntensityFormattingTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`mixedLegacyAndNewFormSetsSummarizeAsCountOnly()`](../../Modules/StudentKit/Tests/StudentKitTests/StudentIntensityFormattingTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`resolvedPercentageShowsApproximateWeightAndOriginalAnchor()`](../../Modules/StudentKit/Tests/StudentKitTests/StudentIntensityFormattingTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`topSetMarkingAndSubtitleResolveAcrossRowsOfTheSameExercise()`](../../Modules/StudentKit/Tests/StudentKitTests/StudentIntensityFormattingTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`topSetRowAndBackoffRefreshFromWaitingToResolvedInPlace()`](../../Modules/StudentKit/Tests/StudentKitTests/StudentIntensityFormattingTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`uniformSetsKeepNamedSummary()`](../../Modules/StudentKit/Tests/StudentKitTests/StudentIntensityFormattingTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`unresolvedTopSetShowsSemanticInstructionWithoutPrefill()`](../../Modules/StudentKit/Tests/StudentKitTests/StudentIntensityFormattingTests.swift) | 按资源包所选语言核对对应文案，保留字段、插值和行为断言。 |
| A | StudentKit | [`Critical Chinese copy remains byte-identical`](../../Modules/StudentKit/Tests/StudentKitTests/StudentStringsTests.swift) | 从指定语言的编译资源读取文案，与独立规格字面值比较。 |
| A | StudentKit | [`Critical English copy is available`](../../Modules/StudentKit/Tests/StudentKitTests/StudentStringsTests.swift) | 从指定语言的编译资源读取文案，与独立规格字面值比较。 |
| A | StudentKit | [`Dynamic Chinese templates preserve the original result`](../../Modules/StudentKit/Tests/StudentKitTests/StudentStringsTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
| A | StudentKit | [`English count copy selects singular and plural catalog entries`](../../Modules/StudentKit/Tests/StudentKitTests/StudentStringsTests.swift) | 核对英文 lproj 中的单复数模板和占位符，并独立校验真实替换结果。 |
| A | StudentKit | [`English count copy uses the designated placeholder`](../../Modules/StudentKit/Tests/StudentKitTests/StudentStringsTests.swift) | 核对英文 lproj 中的单复数模板和占位符，并独立校验真实替换结果。 |
| A | StudentKit | [`actionableVideoFailureCopy(language:expected:)`](../../Modules/StudentKit/Tests/StudentKitTests/StudentStringsTests.swift) | 从指定语言的编译资源读取文案，与独立规格字面值比较。 |
| A | StudentKit | [`videoFailureNoticeAndBanner(language:title:bannerSuffix:)`](../../Modules/StudentKit/Tests/StudentKitTests/StudentStringsTests.swift) | 从指定语言的编译资源读取文案，与独立规格字面值比较。 |
| A | StudentKit | [`traditionalStudentWeekdayAndReminderUseWeekCharacter()`](../../Modules/StudentKit/Tests/StudentKitTests/TraditionalChinesePresentationTests.swift) | 使用资源包选定的界面语言调用原展示逻辑，以各语言规格字面值校验完整结果。三种语言分别启动 StudentKitValidation。 |
