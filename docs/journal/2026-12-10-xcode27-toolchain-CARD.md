# 任务卡：发版线适配 Xcode 27.2（让 CI 恢复绿）

先读仓根 `CLAUDE.md` 顶部发版路标、`AGENTS.md`、`CONTEXT.md`（有则读），再读本卡。

- 仓库：`/Users/david/Projects/apps/MeetPR-wt-xcode27`，分支 `fix/xcode27-toolchain`（基于 `origin/release/1.0`@33c286db）。只在这棵工作树里写，**不要 commit、不要 push、不要开 PR**。
- 级别：T2（依赖版本变更）。目标：先于 #554 合入发版线，1.0(48) 的前置。
- 模拟器：只准用 `iPhone 17e`（UDID `215ACED4-6274-47FA-8F65-0BEF6979DF72`，iOS 27.2）和 `MeetPR-CI`（CI 专用，仅在复现 CI 步骤时用）。不要新建模拟器，不要用 iPhone 17 / iPhone 17 Pro。
- 网络：沙箱里拉不了新依赖。ViewInspector 0.10.5 我已经在主机上解析过，SwiftPM 全局缓存里有；如果解析仍然失败，带原始报错写进报告，不要换别的来源。

## 背景

2026-12-10 这台 Mac（同时是本仓 CI 的自建运行器）升到了 Xcode 27.2 / macOS 27 SDK。之后：

1. `Modules/StudentKit/Sources/StudentKit/Features/TodayWorkout/AllDaySetRow.swift` 有一处表达式类型推断超时，整个 App 和依赖 StudentKit 的包都编不过。
2. CI 的 `Swift Build & Test`（`.github/workflows/ci.yml`，对各包跑 `swift test --parallel --enable-code-coverage`）在 `AppShellTests` 里崩溃：`Swift/arm64e-apple-macos.swiftinterface:3613: Fatal error: Can't unsafeBitCast between types of different sizes`，来自测试库 ViewInspector（四个包都锁在 `exact: "0.10.3"`）。
3. 另一张卡在 `iPhone 17e`（当时是 iOS 26.5）上跑 StudentKit 全量时有 27 项失败，在未改动的发版线上同样失败。

PR #554（视频链路加固 + 聊天修复）因此 CI 红。David 12/10 决定：先把工具链适配做掉、CI 恢复绿，再合 #554。

## 已经做的（工作区里已有，接着用）

- 四个 `Package.swift`（DesignSystem、CoachKit、AppShell、StudentKit）的 ViewInspector 已从 0.10.3 改为 `exact: "0.10.5"`。试验结果：DesignSystem 在 0.10.5 下能完整跑完（84 项，10 处断言失败，没有崩溃）。失败项都抛在 `LocalizationCatalogTestSupport.simplifiedChinese(` 上，例如 `labelsAreStable()`、`"ExerciseCard summary includes failed-set suffix"`。0.10.5 是否消除了 AppShell 的崩溃还没验证（AppShell 依赖 StudentKit，先要过第 1 项）。

## 要做的

1. **编译。** `AllDaySetRow.swift` 的修法已经在另一个分支上做好并验证过渲染像素不变：直接取那一个文件，`git checkout origin/fix/video-chain-hardening-ios -- Modules/StudentKit/Sources/StudentKit/Features/TodayWorkout/AllDaySetRow.swift`，不要自己重写（两个分支内容一致，后面变基才不会冲突）。然后全量编译 App 和各包，新冒出来的同类编译错误按「拆表达式、加显式类型、行为不变」处理并列进 JOURNAL。
2. **ViewInspector 崩溃。** 确认 0.10.5 下 `AppShellTests` 及其它包不再崩溃。如果 0.10.5 仍然崩：定位是哪些测试触发（通常是读取 `GeometryProxy` 等内部布局类型的检视），只对这些测试做最小处理，并在 JOURNAL 写明原因；不要整包跳过。同步更新 Xcode 工程的 `Package.resolved`（如有）。
3. **逐项处置所有失败的测试**（各包 `swift test` 与 `StudentKitValidation` 在模拟器上的失败都算）。每一项先归类，再处理：
   - **A 类：测试基础设施或写法问题**（例如本地化目录读取方式在新工具链下变了、ViewInspector 检视路径变了、断言依赖了旧系统的格式化输出）。修测试或测试支持代码。
   - **B 类：产品在新系统上的行为真的变了**（界面文案、布局、可访问性文本、日期与数字格式、状态流转等在 iOS 27 / macOS 27 上与预期不同）。**不许靠改断言让它变绿。** 不在本卡修产品代码，把每一项写成清单：测试名、预期、实际、涉及的源码位置、你判断的用户可见影响。对应测试用 Swift Testing 的已知问题标注（`withKnownIssue` 或等价方式，带一句原因和日期）保留在套件里，这样 CI 能绿，问题也不会被忘掉。
   - 拿不准归哪类的，按 B 类处理。
   - `LocalizationCatalogTestSupport.simplifiedChinese` 这一簇很可能是同一个根因，先查它。
4. **CI 步骤本地复演。** 按 `ci.yml` 里 `Swift Build & Test` 的实际命令（各包 `swift test --parallel --enable-code-coverage`、之后的 `xcodebuild` 步骤）在本机跑一遍，全部通过。注意 `--parallel` 与你平时的 `--no-parallel` 不同，要用 CI 的参数验证。
5. **不要做的事**：不改任何产品行为；不升级 ViewInspector 以外的依赖；不改 CI 工作流去跳过测试或把失败设为允许；不动 `MARKETING_VERSION` / build 号。

## 约束

- 交付红线：已上线功能不得失效。本卡只应包含编译修复、测试与测试支持代码、依赖版本这三类改动；如果发现必须改产品源码才能过，停下来写进报告。
- `.xcstrings` 不要改；Xcode 自动改写的无关条目不要留在工作区。
- 调试日志带前缀 `[DEBUG-x27]`，交卷前清零。

## 验收标准

1. `MeetPR-DemoStudent` 与 `MeetPR`（或 CI 用的方案）在 Xcode 27.2 下编译通过。
2. 按 CI 命令本地复演 `Swift Build & Test` 全部通过，贴出每个包的通过数。
3. JOURNAL 里有完整的失败项处置表：每项归 A 或 B、怎么处理的。B 类清单单列。
4. strict SwiftLint、swift-format、`git diff --check` 通过。

## 交付

- 代码改动留在工作区（不 commit）。
- 新建 `docs/journal/2026-12-10-xcode27-toolchain.md`：做了什么、失败项处置表、B 类清单、没做到的地方。
- `NEXT-RELEASE.md` 在 1.0(48) 的「本版将包含」下登记一行。
- 回合结束即终止：最终回复必须是完整报告，不要以提问或「我会继续」收尾；没人能回答问题，遇到障碍自己换路并如实记录。
