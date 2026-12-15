# 126 学员端伤病授权 · iOS

2026-12-14 · T2 / P1 · `feat/126-injury-consent-ios`，基线 `origin/release/1.0` @ `9d0e07ff`。Claude 派卡，保留工作区供收货。

## 授权推导

本人 GET 明确给出 `injury_consent` 时始终以服务端为准，包括有内容的 pending 和无内容的 granted。DTO 保留缺字段信息，领域模型读取状态时才做兼容推导。旧后端或关开关的响应若缺字段或为 null，部位非空或说明去掉首尾空白后非空就按 granted 展示，否则为 none。这保留了旧版可编辑、可见的行为，不会把老响应误当 pending 触发补同意。推导不写授权事件，不虚构日期或版本。教练能否看到由后端控制，客户端不推断开关值。

| 状态 | 编辑与入口 | 首次弹层 |
| --- | --- | --- |
| none | 勾选前锁定，取消即清空。入口显示「未填写」 | 无 |
| granted | 可直接编辑，按原型计全部已选部位，只有说明显示「已填写」，空白显示「未填写」 | 无 |
| pending | 金点、金边和「待授权」，已填内容只读，接受或确认删除后更新 | 根部实际展示才按 userId 标记，关闭不发请求 |

授权版本沿用后端 #554 测试里的 `v2.2`。问卷保存退出仅在本机保留伤病草稿，不持久化勾选授权。完成时未勾不上传这两项，也不无声覆盖服务端历史资料。勾选后先 PUT 授权，再写资料，最后完成问卷。授权失败阻止后续写入，允许重试。授权与资料写入是两个独立请求，后者失败时前者可能已经成功，可重试幂等 PUT。删除只走 DELETE，204 后立即清空本机快照，再 GET 校准。

## 改动清单

- CoreModels 增加 `InjuryConsent`、删除原因和授权快照。RepositoryContracts 增加学员写操作。教练使用的 `OnboardingProfileReading` 未改。
- Networking 的 `OnboardingProfileDTO` 编解码授权对象，`APIClient+Onboarding` 添加 PUT、DELETE，复用 204 处理和 URLQueryItem。
- StudentKit 的后端仓储、内存仓储、Demo 和测试替身接入同一契约。问卷与伤病记录共用 `InjuryFieldsSection`、`InjuryNoticeCard`，隐私政策复用 `LegalLinks.privacy(for: BuildConfig.buildTrack)` 和 `inAppWebLinks()`。
- `ProfileMenuValues`、`StudentMenuRow` 处理状态文案和金点描边。伤病记录入口直达三态页面。根部 `InjuryPromptHost` 与「我的」共用 `MyProfileViewModel`。拒绝与撤回共用确认弹窗，取消保留数据，弹层关闭只记已展示。
- 问卷、资料页、补授权弹层及反馈文案进入 StudentKit 三语表。未改 CoachKit、项目配置、版本、发版账本或旧 JOURNAL。

## 测试证据

全部使用 XcodeBuildMCP 的 SwiftPM 包工具，按各包绝对目录运行。没有选 scheme、模拟器或设备。每次执行前核对 `df -h /System/Volumes/Data` 并以 KiB 校验 6 GiB 下限，确认没有遗留 .build，再编译，结束即用 `swift package reset` 清理本次输出并复查。首次 Networking 的直接清理命令被环境拦下，已改用 SwiftPM clean/reset，验空通过。

### 红灯

- Networking · `OnboardingDTOTests.swift` 先报 `value of type 'OnboardingProfile' has no member 'injuryConsent'`。
- StudentKit · `InjuryConsentTests.swift` 先报 `cannot find 'InjuryConsentPresentation' in scope` 和 `ProfileMenuValues ... has no member 'isInjuryPending'`。首次复跑有 3 个行文案断言失败，核对了编译后实际语言，修正三语表顺序并改用仓内 studentTestLocale 和 studentCopy。
- 问卷测试先报 `OnboardingDraft ... has no member 'injuryConsentChecked'`。资料页先报 `MyProfileViewModel ... has no member 'removeInjuries'` 和 `saveInjuries`。

### 绿灯

按 Swift Testing 原始日志末行统计。日志位于本机 `~/Library/Developer/XcodeBuildMCP/workspaces/MeetPR-wt-126-8573a301df40/logs/`。

| 包 | swift build | swift test | 测试日志尾号 |
| --- | --- | --- | --- |
| CoreModels | 通过 | 169 通过 | 47df3c8f |
| RepositoryContracts | 通过 | 6 通过 | d778d317 |
| Networking | 通过 | 169 通过 | df8ab134 |
| StudentKit | 通过 | 1,540 通过，3 个既有 known issues | 8d07f922 |

```text
✔ Test injuryConsentDecodesServerDecisionAndLegacyProfiles() passed after 0.057 seconds.
✔ Test injuryConsentUsesTypedReasonsAndEmpty204Responses() passed after 0.044 seconds.
✔ Test injuryConsentControlsEditingMenuAndOneTimePrompt() passed after 0.113 seconds.
✔ Test injuryConsentPromptIsScopedToStudentAndDismissalDoesNotReject() passed after 4.435 seconds.
✔ Test injuryConsentUncheckedClearsBothFieldsAndAllowsCompletion() passed after 4.372 seconds.
✔ Test injuryConsentRejectionAndWithdrawalClearOnlyInjuries() passed after 4.616 seconds.
✔ Test injuryConsentIsOnlySentOnCheckedCompletion() passed after 6.877 seconds.
━ Test run with 1540 tests in 105 suites passed after 7.049 seconds with 3 known issues.
```

StudentKit 工具摘要显示 126，以上采用原始日志的 Swift Testing 总数。3 个已知问题来自原有英文伤病摘要的单复数断言，见 ProfileSummaryFormatterTests、MyProfileV3PresentationTests、ProfileDetailPagesTests。StudentKit 构建仍有 VideoUploadServices 与 TrainingReminderScheduling 两处既有警告，未改这两个文件。

35 个变更 Swift 文件通过 `swiftlint lint --strict` 和 `swift format lint --configuration .swift-format --strict`，`git diff --check` 通过。35 个新增词条均有简中、繁中和英文，简中逐条与原型文本比对通过。最后复查 Modules 下无 .build，磁盘可用 12 GiB。

## 收货边界

按派卡未启动模拟器、未运行整工程 xcodebuild 或 UI 测试。未做真实后端、教练端联调和深浅色截图验收。授权接口测试使用注入的 HTTP transport，覆盖请求体、鉴权、两种删除原因和空 204。

UI 测试在 [InjuryConsentUITests.swift](../../scripts/ui-tests/InjuryConsentUITests.swift)。现有独立 runner 的生成脚本 [prepare-student-chat-project.rb](../../scripts/ui-tests/prepare-student-chat-project.rb) 固定引用聊天用例，收货时可在临时副本中把源文件名换为 InjuryConsentUITests.swift，和测试文件放在同一临时目录生成 runner。使用 iPhone 17e 上的 DemoStudent（com.meetpr.app），用例自带 `-spec088-profile injury-wizard`，独立内存资料直达真实问卷第 4 步，覆盖初始禁用、勾选后可编辑、取消后重勾为空。未修改发版工程。

## 2026-12-14 · 第 1 轮互审返修

仍在 `feat/126-injury-consent-ios` 工作区，未提交。沿用问卷、资料页 ViewModel、ViewInspector、测试仓储和 HTTP transport。以下摘自本机 SwiftPM 原始日志，括号中为文件尾号。切号测试只用测试生成的 UUID 作为模拟身份。

### 红测输出

问卷本次授权后取消勾选（1342d4c9）。原实现跳过撤回，撤回应失败时仍调用完成接口。

```text
↳   harness.repo.removals → []
↳   harness.repo.completeCallCount → 4
✘ Test injuryConsentUncheckedRetryWithdrawsOnlyThisWizardsGrant() failed after 0.028 seconds with 4 issues.
```

首次授权后资料 PUT 失败（3c06bc2a）。未 GET 校准授权时间，ViewInspector 仍读到已同意及可见性文案，缺重试提示。

```text
Expectation failed: !texts.contains(StudentStrings.localized(.injuryVisibility))
Expectation failed: !texts.contains(StudentStrings.localized(.injuryGranted))
Expectation failed: texts.contains(message)
✘ Test injuryConsentFailedFirstSaveKeepsDraftSeparateFromServerGrant() failed after 0.072 seconds with 4 issues.
```

授权响应前切号（27e226c9，aab1d4d4）。HTTP transport 记录到两个入口都以新账号写资料，问卷还继续完成。授权时取消任务也未挡住资料写入。

```text
Expectation failed: model.phase != .completing
Expectation failed: model.state.profile?.userId == student
✘ Test injuryConsentAccountSwitchStopsProfileAndWizardWrites(wizard:) with 2 test cases failed after 0.026 seconds with 5 issues.
✘ Test injuryConsentCancellationDuringGrantStopsDraftWrite() failed after 0.023 seconds with 2 issues.
```

普通编辑器拆分（5d6b4cb0）。先加 ViewInspector 路由测试，覆盖六种卡片，编译红灯。

```text
ProfileHomeNavigationTests.swift:16:35: error: cannot find 'StandardProfileEditor' in scope
```

两页错误串用（52688a37）。普通资料报错出现在伤病页，随后伤病失败也覆盖了普通资料错误。

```text
Expectation failed: !texts.contains(profileError)
Expectation failed: model.saveError == nil
↳   model.saveError → "Your injury information hasn’t been saved. Please try again."
✘ Test injuryConsentSaveErrorsStayInTheirOwnEditor() failed after 0.069 seconds with 2 issues.
```

### 返修结果与绿测

- 问卷只在本次 ViewModel 收到授权 PUT 成功后记标记。未勾重试时先 DELETE withdraw，失败留标记且停止完成流程，成功清标记。历史 granted、pending 和授权请求失败都不会单独触发删除。补测了授权后资料 PUT 失败和 complete 失败两条路径。
- 伤病页将 GET 快照与编辑草稿分开。首次保存失败会重新 GET，保留草稿和三语重试提示。即使授权已落库，也只保留撤回入口，隐藏已同意和可见性卡片。ViewInspector 验证同一草稿重试成功后恢复卡片。
- 问卷和资料页通过 OnboardingRepository.scoped(to:) 绑定发起学员。后端仓储取 token 前后检查当前账号；两个连续写入任务随视图消失取消，并在请求之间检查取消状态。切号回归使用注入的 SessionStateReader 和 HTTP transport，两个入口均只发出 A 的授权请求。
- 普通资料使用独立 StandardProfileEditor。performSave 统一防重入、错误重置、成功刷新和退出清理。伤病页和补同意弹层只读 injuryError，普通编辑器只读 saveError。
- 阶段绿测日志尾号按顺序为 c785331f、2cc0bb5a、9b77882d、ef8a93e8、3d217433。SwiftLint 首轮提示问卷完成方法复杂度和行数、测试文件行数超限。已提取 saveCompleteDraft 并拆出 OnboardingWizardInjuryConsentTests 后复验。

| 受影响包 | swift build 日志 | swift test 日志 | Swift Testing 原始结果 |
| --- | --- | --- | --- |
| RepositoryContracts | be4fc28c | b6005971 | 6 通过 |
| StudentKit | 97175103 | 9c35a37a | 1,548 通过，3 个既有 known issues |

```text
✔ Test injuryConsentAccountSwitchStopsProfileAndWizardWrites(wizard:) with 2 test cases passed after 4.605 seconds.
✔ Test injuryConsentFailedFirstSaveKeepsDraftSeparateFromServerGrant() passed after 4.596 seconds.
✔ Test injuryConsentUncheckedCompletionPreservesHistory(status:) with 2 test cases passed after 4.776 seconds.
✔ Test injuryConsentUncheckedRetryWithdrawsOnlyThisWizardsGrant() passed after 6.900 seconds.
━ Test run with 1548 tests in 105 suites passed after 7.279 seconds with 3 known issues.
```

本轮新增 8 个 Swift Testing 测试。3 个既有问题仍是上文记录的英文伤病摘要断言。37 个工作区改动 Swift 文件全部通过 swiftlint lint --strict 和 swift format lint --configuration .swift-format --strict，git diff --check 通过。36 个伤病词条均为 manual 且含简中、繁中、英文。仅使用 SwiftPM，无 scheme、模拟器或整工程构建。两个包已分别 swift package reset，复查 Modules/*/.build 无残留，磁盘可用约 12 GiB。

互审第 4 条按派卡保留客户端文案。开关须在新包可下载前开启，由 Claude 记录到 PR 和部署单。模拟器 UI、截图及真实后端联调仍待收货。

## 2026-12-14 · 第 2 轮互审返修

仍为 Claude 派卡，`feat/126-injury-consent-ios` @ `9d0e07ff` 工作区，不提交、不推送。本节取代上一轮关于问卷授权归属及撤回时机的结论。按末尾两项 P1 和本轮指定方案，在问卷 ViewModel、按账号存取的 JSON 草稿、测试仓储及上一轮账号切换 transport 验证。

### 红测输出

以下为 XcodeBuildMCP 工作区 SwiftPM 原始日志摘录，括号内为日志尾号。

1. 幂等授权成功后资料写入失败（e03fd9d1）。进入时 granted 和 pending 都错误触发删除。无快照或旧响应缺授权字段也误删。

```text
↳   repo.removals → [CoreModels.InjuryConsent.Removal.withdraw]
↳   saved?.injuryNotes → nil
✘ Test injuryConsentSuccessfulGrantPreservesHistoryAfterProfileFailure(status:) with 2 test cases failed after 0.102 seconds with 6 issues.
✘ Test injuryConsentMissingServerDecisionNeverWithdraws(legacyProfile:) with 2 test cases failed after 0.102 seconds with 2 issues.
```

2. 授权和资料 PUT 成功、complete 失败后重建 ViewModel（f6cd83d6）。草稿时间与服务端相同、服务端比草稿新 200 秒，两种情形都未恢复本次新增授权。

```text
↳ resumed.draft.injuryConsentChecked → false
↳   repo.removals → []
✘ Test injuryConsentResumesOwnGrantAfterRestart(newerServer:) with 2 test cases failed after 0.026 seconds with 4 issues.
```

3. 改为断言取消当下的结果（78f6ded1）。原路径等完成时才撤回，取消当下没有请求，失败也无法保留勾选。保存并退出后再次打开仍有授权。

```text
↳   harness.repo.removals → []
↳ model.draft.injuryConsentChecked → false
✘ Test injuryConsentUncheckWithdrawsImmediatelyAfterProfileWriteFailure() failed after 0.100 seconds with 1 issue.
✘ Test injuryConsentWithdrawalFailureKeepsCheckAndAllowsRetry() failed after 0.101 seconds with 7 issues.
✘ Test injuryConsentResumesOwnGrantAfterRestart(newerServer:) with 2 test cases failed after 0.102 seconds with 12 issues.
```

4. 复核补测。撤回已生效但响应丢失，重启后再次授权（8a7865d6）。草稿目录不可写时仍发起新授权（684267fe）。

```text
↳   repo.grants → 2
✘ Test injuryConsentRestartAfterLostWithdrawalResponseDoesNotGrantAgain() failed after 0.025 seconds with 5 issues.
↳   harness.repo.grants → 1
↳   model.saveBanner → nil
✘ Test injuryConsentDoesNotStartNewGrantWithUnwritableDraft() failed after 0.004 seconds with 3 issues.
```

### 修复及复核

- CoreModels 只读暴露服务端明确记录的状态。进入问卷时只认本人已加载快照中的显式 none。普通展示继续兼容旧响应。历史 granted、pending、无快照、缺字段均不因 PUT 成功取得撤回权限。此时取消只清本地，未勾完成的两项伤病字段均为 absent。
- 新授权 PUT 成功后立即把可选标记 `grantedInThisWizard` 随账号草稿写盘，再保存资料。普通勾选仍不持久化。旧草稿缺键可读。服务端资料较新也不会覆盖本地标记。续填时凭标记恢复勾选，明确 pending 时不沿用撤回权限，明确 none 时也清空已失效的伤病草稿。
- 取消本次新增授权立即通过绑定发起账号的仓储 DELETE withdraw。成功才清标记、勾选、内容并落盘。请求失败保持勾选和内容，复用三语保存失败提示与 toast，可重试。保存退出与完成均无需补删。账号 A 授权后切至 B 的 transport 回归确认未向 B 发起撤回。
- **Standards** 只读复核两项建议已落实。统一用 runStepTask 防重入。新授权前先确认草稿可写，标记落盘失败提示错误。服务端成功和本地文件写入无法原子提交，两者之间若进程退出或磁盘突发故障，重启可能缺少最新标记。
- **Spec** 原两条阻塞回归通过。复核发现的撤回响应丢失后重授权问题已补红测并修复，复审通过。

### 绿测与资源

阶段绿测日志依次为 06267fc3、9f31fbdd、d3528e9f、73060487、4cddb876。最终授权专项 d43c5d62 共 17 项通过。全包以 Swift Testing 原始日志为准。

| 包 | swift build | swift test | 原始结果 |
| --- | --- | --- | --- |
| CoreModels | 411fc8c0 | baad9d59 | 169 通过 |
| StudentKit | ecc0c76f | 44858403 | 1,553 通过，3 个既有 known issues |

```text
✔ Test run with 169 tests in 2 suites passed after 0.040 seconds.
✔ Test injuryConsentSuccessfulGrantPreservesHistoryAfterProfileFailure(status:) with 2 test cases passed after 6.086 seconds.
✔ Test injuryConsentUncheckWithdrawsImmediatelyAfterProfileWriteFailure() passed after 6.706 seconds.
✔ Test injuryConsentWithdrawalFailureKeepsCheckAndAllowsRetry() passed after 6.857 seconds.
✔ Test injuryConsentResumesOwnGrantAfterRestart(newerServer:) with 2 test cases passed after 6.991 seconds.
━ Test run with 1553 tests in 105 suites passed after 7.200 seconds with 3 known issues.
```

既有 3 项仍为上文所列英文摘要断言。工作区 37 个变更 Swift 文件全部通过 swiftlint lint --strict 和 swift format lint --configuration .swift-format --strict，git diff --check 通过。只对上述两包运行 SwiftPM，未设置工程、scheme、设备或模拟器，未跑 xcodebuild、UI 或真实后端联调。磁盘检查均高于 6 GiB，逐包 swift package reset 后复查 Modules/*/.build 无残留，余 12,760,000 KiB。

## 第 3 轮互审后 Claude 接管返修（2026-12-15，David 拍板「Claude 接管修」）
- `load()` 把「拉取成功但无资料（404）」与「请求失败」分开：前者是明确的 `none`，后者是未知。新学员首次问卷勾选授权后取消，可以撤回本次授权。
- 重启恢复时，只有服务端明确返回 `granted` 才恢复勾选；状态未知时勾选保持不勾、标记保留。此时不勾完成会先发幂等的 `DELETE withdraw`，再完成问卷，避免撤回响应丢失后被静默重新授权。
- 旧后端（响应里没有授权字段）仍不当作 `none`，不会发 DELETE。
- 测试：原 `injuryConsentMissingServerDecisionNeverWithdraws` 把错误行为固定住了，拆成「旧响应不撤回」与「首次无资料可撤回」两条；新增「状态未知时不重新授权」。在改前逻辑上两条新测试都是红的（共 6 个断言失败），改后通过。StudentKit 全量 1555 通过，保留 3 个既有 known issues；swift-format strict 与 swiftlint 无输出。
- 最终复审续修：带标记重启时，后端应答了但缺授权字段（旧后端）就丢弃标记、不发 DELETE、不恢复勾选；补「旧响应 + 自己的授权标记」测试，改前红、改后绿。未知状态测试改为断言两次 withdraw。StudentKit 1556 通过。

## Claude 收货（2026-12-15，iPhone 17e，MeetPR-DemoStudent）
- 新增演示启动参数 `-spec126-injury pending|granted|none`：只改演示种子的授权状态，用来在模拟器上复现老用户补同意。正式配置不受影响。
- 问卷第 4 步：不勾时字段锁住；勾上后可以填；取消勾选会清空并提示（01–03）。
- 老用户第一屏弹出补同意弹层（04）。点 × 关闭后提示去「我的 → 伤病记录」，「我的」行显示金点「待授权」和金边（05）。重启后不再弹：UserDefaults 里有 `injuryConsent.shown.<userId> = true`。
- 伤病记录页：待授权横幅（06）→ 同意后变成已同意卡片和日期（07）→ 撤回时二次确认，点取消数据还在，确认后清空回到未填写（08–09）。
- 深色模式下的弹层、「不同意」二次确认、待授权行见 10–12：点取消回到弹层，确认后显示「已删除伤病信息」。
- UI 测试：用 `scripts/ui-tests/prepare-student-chat-project.rb` 在临时目录生成独立 runner，把源文件换成 InjuryConsentUITests.swift，`testStepFourRequiresConsentForNotesAndAreas` 通过（** TEST SUCCEEDED **）。
- 没做：对着真实后端联调，以及教练端「未填写」的显示。这两项要等后端 #554 合并并部署到 staging。
