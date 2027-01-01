# 视频测试素材取帧时的 SIGSEGV · 2027-01-01

Claude 派卡，T1，分支 `fix/video-fixture-pixel-buffer`，起点 `2f23be15`，PR 目标 `release/1.0`。仅限测试素材及本记录。

## 1 · 反馈环

判据为 SwiftPM helper 收到 SIGSEGV，且新报告和现场栈相符。普通抛错、匹配零测试或编译失败均另计。
核读 `swiftpm-testing-helper-2027-01-01-033341.ips`，macOS 27.2.1，地址 0，
`CVPixelBufferPool::createPixelBuffer +2388` ← `CVPixelBufferPoolCreatePixelBuffer` ←
`VideoExportFixture.swift:162,135,46,24` ← `BarSpeedRecoveryTests.swift:149`。
同一快照里 VideoToolbox preparationQueue 也在取缓冲，无法辨认是否同一个池。

临时 Swift Testing 用例 `fixturePixelBufferStress` 通过 throwing task group 调用真实的
`VideoExportFixture.make`。每轮 16 份无音轨 H.264，各 30 帧，12 份 320×180、4 份 1280×720。
每份检查源文件存在，随后清理临时目录。用例按轮输出带前缀的进度。

```sh
pgrep -fl swiftpm-testing-helper; pgrep -fl swift-build; uptime
swift test --package-path Modules/StudentKit --scratch-path .build-fx --filter fixturePixelBufferStress
```

每次 SwiftPM 重活前执行首行。沙箱的两条 pgrep 均报 `Cannot get process list`，申请提权返回
`approval request failed`。补查 XcodeBuildMCP 的 SwiftPM 进程列表与临时目录下 SwiftPM 构建锁
（只读打开，非阻塞探测共享锁，实测能识别本次运行中的 .build-fx 独占锁）。无法据此排除所有独立进程。
负载或占用超限每 60 秒重查，上限 20 分钟。首次负载 15.92，等待后 7.53 才启动。单次只跑一个命令。

| 同一命令，临时测试的并发数 | 轮数 | 素材数 | 结果 |
| --- | ---: | ---: | --- |
| 16 | 100 | 1,600 | 退出 0，81.043 s |
| 32，仅并发数翻倍 | 100 | 3,200 | 退出 0，170.600 s |

## 2 · 复现和最小化

两组共 144,000 帧。没复现，没有新同栈 .ips。真实分配路径已覆盖，但没有稳定红灯，
无法判断最小并发、尺寸、帧数或其他编码会话是否必要。按卡走未复现分支。

## 3 · 按优先级列出可证伪预测

1. 若 adaptor 池内部后备分配异常导致空指针，直接创建缓冲后同一压力下应消失原取池栈。
2. 若 writer 已提前失败，取缓冲前应能观察到非 writing 状态，保护应将其转为抛错。
3. 若是编码线程与素材共享池的竞争，单个长视频就有机会触发，或复现时能看到同池并发分配。
4. 若特定 BGRA 尺寸本身足以触发，串行重复固定配置也应能复现。

## 4 · 单变量观测

对照第一组，仍用原池和相同 16 并发参数，仅在每帧申请缓冲前读取一次 writer.status，
异常时向 stderr 写入 `[DEBUG-fx01] before allocation`、帧号与状态码。保留原重试逻辑。
原压力命令 100 轮，退出 0，52.497 s，48,000 次取帧前检查未见异常日志。含探针在内，
改动分配方式之前共 300 轮、6,400 份素材、192,000 帧。未观察到假设 2 的预测信号，
也无法排除状态在取样之后变化。没有同栈崩溃可用于区分其余预测，四条均未证实。

## 5 · 测试素材加固

**未复现，这是按栈做的加固，不是已证实的修复。** 无合适 seam 能在 5 秒内确定地触发同栈崩溃。
不保留概率性压力测试，不加固定延时测试或串行闸。没有证据证明需要限制并行度。

先运行 `rg -n 'pixelBufferPool|CVPixelBufferPoolCreatePixelBuffer' -g '*.swift'`，全仓仅三处。
下表行号均来自修改前的工作树。

| 文件 | 原位置 | 处理 |
| --- | --- | --- |
| `Modules/StudentKit/Tests/StudentKitTests/Features/VideoUpload/VideoExportFixture.swift` | 161–162 | 使用配置宽高和 32BGRA 直接分配，去掉池重试及 usleep，保留高熵填充 |
| 同目录 `HDRVideoExportFixture.swift` | 58、72 | 用同一组宽高和 10-bit 双平面视频范围格式配置 adaptor 与直接分配，保留 HLG 附件 |
| `Modules/ChatUI/Tests/ChatUITests/VideoBadgeExportFixture.swift` | 172、176 | 使用原始尺寸和 32BGRA 直接分配，保留方向标记与双音轨 |

保留阶段 4 探针，仅切换到 CVPixelBufferCreate，原压力命令 16 并发 100 轮通过，50.118 s。
随后移除探针，三处视频循环在等待就绪时检查 writer，取缓冲前和 append 前都校验 writing。
失败沿用 StudentKit 的 FixtureError.unavailable 或 ChatUI 的 writer.error 和既有 fallback。
不改产品代码、调用方断言、音轨、编码和时间戳。直接分配只移除了测试素材对 adaptor 池的调用，
不能保证 VideoToolbox 内部不会使用其他池。

## 6 · 复测和清理

最终代码重跑阶段 1 的 16 并发命令，退出 0。输出尾部如下。

```text
[DEBUG-fx01] start round 100
✔ Test fixturePixelBufferStress() passed after 73.071 seconds.
✔ Test run with 1 test in 0 suites passed after 73.071 seconds.
```

删除临时 FixtureStressTests.swift 后依次运行下列命令，均退出 0。

```sh
swift test --package-path Modules/StudentKit --scratch-path .build-fx --filter VideoUpload
swift test --package-path Modules/StudentKit --scratch-path .build-fx --filter BarSpeed
swift test --package-path Modules/StudentKit --scratch-path .build-fx --filter 'barSpeedFrameTimeUsesTheDisplayedSample|albumHDRExportConvertsToSDR|videoExportProducesReadableFastStartMP4|highBitrate1080pExportMeetsDeliveryBudget|[bB]arSpeed|[vV]ideoExport|[vV]ideoUpload|[pP]assthrough|[aA]lbum'
swift test --package-path Modules/ChatUI --scratch-path .build-fx --filter VideoBadgeExporterTests
swift format lint --strict --configuration .swift-format --recursive Modules/StudentKit/Tests
swiftlint lint --strict --config .swiftlint.yml Modules/StudentKit/Tests
swift format lint --strict --configuration .swift-format Modules/ChatUI/Tests/ChatUITests/VideoBadgeExportFixture.swift
swiftlint lint --strict --config .swiftlint.yml Modules/ChatUI/Tests/ChatUITests/VideoBadgeExportFixture.swift
git diff --check
```

| 过滤条件 | Swift Testing 汇总 | 核实项 |
| --- | --- | --- |
| VideoUpload | 110 项，3.134 s | 无失败 |
| BarSpeed | 26 项，0.695 s | 17 通过，9 项按既有开关跳过。现场用例 barSpeedFrameTimeUsesTheDisplayedSample 通过，0.694 s |
| StudentKit 补充组合 | 186 项，4.220 s | 与前两组有重叠，含跳过项。现场用例、H.264 可读性、10-bit HLG 转 BT.709、1080p 高码率用例均实际通过 |
| VideoBadgeExporterTests | 2 项，1.611 s | 方向、双音轨、时长、角标和两种尺寸通过 |

两组 swift-format 无诊断，SwiftLint 均 0 violations。清理后 `grep -rn '\[DEBUG-' Modules`
及阶段 5 同类检索均无输出（退出 1）。未生成新 helper 崩溃报告。
本地只跑上述筛选，未跑全量覆盖率 CI。未修改 .gitignore、旧台账或 NEXT-RELEASE，未 commit、push 或开 PR。

启动前无 .build-fx。结束时 `git ls-files -- .build-fx` 为空，删除请求返回
`approval request failed`，改用 mv 将 1.4 GiB 构建缓存保留在
`/private/tmp/meetpr-fixture-fx.zqnCAPHf/.build-fx`。工作树内没有 .build-fx，
`git status --short` 仅显示上述三个测试文件和本记录。

### T1 独立只读复核 · 一轮

- Standards 轴 0 项。三个文件的尺寸、格式、状态保护和错误传播符合仓规。
- Spec 轴 0 项。三处同类调用均已处理，未改产品代码或调用方断言。

### 收货（Claude，2027-01-01）

读了全量 diff。在最终代码上重跑：`swift test --package-path Modules/StudentKit --filter 'VideoUpload|BarSpeed'` 136 项通过；
`swift test --package-path Modules/ChatUI --filter VideoBadgeExporterTests` 2 项通过；三个改动文件 swift-format 严格模式与 SwiftLint 无诊断。
结论不变：崩溃没有复现，这是按栈做的加固。顺带修掉一处隐患：原来 writer 中途失败时，等待就绪的循环不会退出。
合入后若同栈崩溃再现，说明问题在 VideoToolbox 自己的池里，下一步是让素材生成在进程内串行。
