# 国内版学员登录只提示邮箱

2026-12-17 · P1 · `fix/student-login-email-only` · 基底 `origin/release/1.0` @ `f1eb5f9f` · 按 12 月 17 日任务卡更新 spec 124 的国内版占位文字。未提交、未推送。

## 扫描与复查

从仓根执行。第一条命令按仓根一级路径汇总匹配行数，再核对应用源码、资源、无障碍标签和帮助文案。把下面的 `HEAD` 换成 `f1eb5f9f` 可在以后复查改前状态。

```sh
git grep -IinE '手机号|手機號|phone' -- . | cut -d: -f1 | cut -d / -f1 | sort | uniq -c
git grep -IinE '手机号|手機號|phone' HEAD -- 'Modules/*/Sources/*' MeetPR Widgets USER-GUIDE.html ':!*.md'
git grep -IinE '手机号|手機號|phone' -- 'Modules/*/Sources/*' MeetPR Widgets USER-GUIDE.html ':!*.md'
git grep -IinE '手机号|手機號|phone' -- '*.xcstrings'
git grep -IinE '手机|手機|电话|電話|短信|簡訊|\bmobile\b|\bsms\b' -- 'Modules/*/Sources/*' MeetPR Widgets USER-GUIDE.html ':!*.md'
git grep -nE 'AuthFlowView\(|\bLoginView\(|GlobalLoginView\(|AuthPhoneField\(|accountPlaceholder|auth.emailPlaceholder|phoneTaken|loginInstructions|phoneInputHint|AppShellStrings.invalidCredentials|\.accessibility(Label|Hint|Identifier)\(.*[pP]hone' -- 'Modules/*/Sources/*.swift' MeetPR
git grep -IinE '手机号 / 邮箱|手機號碼 / 電子郵件|Phone number / Email' -- 'Modules/*/Sources/*' MeetPR Widgets USER-GUIDE.html ':!*.md'
```

应用范围 188 → 185 行，其中字符串目录 48 → 45 行，按键去重 22 → 21 个。旧组合占位复查 0 行。命中包括字段名、注释、`iPhone` 和 `microphone`。下表按键合并三语，另列扩大搜索的命中。

## 文案与无障碍

`RootView` → `AuthFlowView` → `GlobalLoginView(buildTrack: .china)`。账号框 `global.login.email` 的无障碍标签沿用 `auth.account`（账号／帳號／Account）。Global 登录、注册、找回密码继续用 `auth.emailPlaceholder`（you@example.com）。账号安全页无手机号提示。

| AppShell 键 | 处理与依据 |
| --- | --- |
| `auth.accountPlaceholder` | 当前学员端唯一暗示可用手机号登录的文案。简体「手机号 / 邮箱」改「邮箱」，繁体「手機號碼 / 電子郵件」改「電子郵件」，英文「Phone number / Email」改「Email」。 |
| `appShell.login.instructions` | 保留旧 LoginView 的手机号登录说明。当前两条登录路由都不创建该页。 |
| `appShell.auth.phoneNumber` | 保留旧 AuthPhoneField 标签及其无障碍标签，`login.phone` 是该旧控件的标识。 |
| `appShell.auth.phoneInputHint` | 保留旧 AuthPhoneField 的无障碍输入提示。现役 GlobalEmailField 不引用它。 |
| `appShell.auth.phoneHelper` | 保留旧 AuthFormViewModel 的 11 位号码提示。 |
| `appShell.auth.invalidPhone` | 保留旧表单号码格式错误。当前账号框使用 `auth.invalidEmail`。 |
| `appShell.auth.invalidPhoneWithPrefix` | 保留旧表单 +86 校验错误。当前表单使用 `auth.validationError`。 |
| `appShell.auth.invalidCredentials` | 保留旧表单手机号或密码错误。当前表单使用 `auth.invalidCredentials`，提示邮箱或密码错误。 |
| `appShell.auth.phoneTaken` | 保留旧注册错误。当前流程将 `.phoneTaken` 映射为 `auth.unavailable`，邮箱已注册用 `auth.emailTaken`。 |

| 其他键 | 保留原因 |
| --- | --- |
| `student.setSyncLogoutBody` | 退出确认说记录留在本机，下次登录续传。 |
| `student.setSyncFailedBody` | 同步失败后记录仍在本机。 |
| `student.compliance.faq.phone.question`、`student.compliance.faq.phone.answer` | ComplianceSettingsGroup 的换机问答，提示用同一个账号登录，未指定手机号。 |
| `student.compliance.faq.video.answer` | 帮助说明视频保存在本机，可联网重试。 |
| `student.videoAttachment.incompleteFile`、`student.videoMissingBody` | 分别说明下载原片到手机、从相册找回本机丢失的视频。 |
| `student.cameraRecorderView.copy002`、`student.cameraRecorderView.copy003` | 相机及麦克风权限与设置指引。 |
| `student.compliance.microphone`、`student.compliance.microphone.purpose`、`permission.notice.record.title` | 麦克风权限名、录音用途和录制提示。 |
| `coach.import.pickFileDescription` | CoachKit 专用，从手机导入计划表。 |
| `permission.notice.album.purpose`（扩搜「手机／手機」） | 存入手机相册。其他扩搜命中为表中已有键的中文译文。 |

## 兼容代码与其余命中

- 保留 AppShellStrings、LoginView、AuthPhoneField、AuthFormViewModel 的旧手机号表单（+86、示例号码、键盘、校验和错误映射），以及 Session+PhoneAuth、AuthRepository 的登录注册、号码转换、内存仓库与刷新逻辑。Session+GlobalAuth 仅注释提到旧流程。GlobalAuthViewModels 的错误处理见上表。
- 保留 Networking 的 APIClient+Auth、AuthDTOs 和 CoreModels 的 User 字段及编解码。`phone ?? email ?? ""` 沿用旧槽位，AuthRepository+Global 内存实现也用该字段。RootView、ProfileIdentity 仅将已有标识用于资料展示，保留老账号显示。
- DemoShowcase、DemoShowcaseScreen、DemoUserSeed、DemoAuthRepository、ProfileDemoScene、StudentDemoSeed 是演示数据或接口。MeetPRTextField 预览和 DesignSystemDemo 的 Phone 是组件示例。均保留。
- CoreModels 的 exercise-search-zh-Hant.json 中「手機號碼」映射到「手机号」用于搜索归一化。RestRingSettingsDisk 的 iphone 是图标名。SetEntrySheet、SetEntryRPEScale、AccessoryLogCard、WeightEntryPanel 中是屏宽注释。
- AppPermission、RecorderSessionWorker、三语 InfoPlist.strings 仅涉及麦克风。Info.plist、GlobalInfo.plist 和工程设置另有 iPhone 平台名。Widgets 和 USER-GUIDE.html 未命中。
- 其余命中来自测试、构建脚本及配置、DEMO-SHOWCASE.html 的设备外框、历史文档和设计稿（含 spec 124）。均不进入当前登录提示，原样保留。

## 验证

- 先在 AppShell 的 GlobalAuthViewTests 新增 `chinaLoginAccountPlaceholderOnlySuggestsEmail`。ViewInspector 读取账号框的 TextField.prompt，核对渲染结果与本地化键，再逐语核对字面值。改前 1 项失败，3 条断言分别读到上述旧值。仅改目录 3 个译文后定向 1/1 通过。
- XcodeBuildMCP `swift_package_test` 全量 AppShell 共 169 项，168 通过、0 失败、1 按 `BuildConfig.coachAppEnabled` 跳过（`enabledCoachAppRestoresCoachDestination`）。
- `MeetPR.xcodeproj` · `MeetPR` · Debug（CN）· 仅 `iPhone 17e`（iOS 27.2）。XcodeBuildMCP `test_sim` 用 `xcodebuild build-for-testing` 和 `test-without-building` 跑完整 scheme，关闭并行测试，12/12 通过。构建有未改文件的既有并发警告。单独启动时首次误带测试专用的覆盖率参数，移除后 `build_run_sim` 成功。
- 同一安装包切换启动语言，逐屏查看截图及无障碍树。`global.login.email` 分别为「账号／邮箱」「帳號／電子郵件」「Account／Email」，3/3 完整无截断。简体注册、找回密码页均显示「邮箱」和 you@example.com。登录框输入 11 位示例号码后报「请输入有效的邮箱地址」，未提交登录。
- 两个测试文件均通过 SwiftLint 和 swift-format 严格检查。解析目录并与基底比对，仅上述 3 个值变化。登录逻辑、Global、版本与 build 号均未改。
- 本机临时证据在 `/private/tmp/meetpr-email-only-20261217-evidence/`，含 `red.log`、`green.log`、`full.log`、`xcode-tests.txt` 和 `zh-Hans.jpg`、`zh-Hant.jpg`、`en.jpg`、`register.jpg`、`forgot.jpg`、`invalid.jpg`。

## Standards

独立只读审查无违规。按建议写清首条命令的统计范围。

## Spec

独立只读审查未发现遗漏或越界。模拟器及全量测试结果见上。
