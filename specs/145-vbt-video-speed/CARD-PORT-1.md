# 卡 P1 · 145 VBT 测速：把测速引擎的核心搬成原生代码（iOS 用 Swift，Android 用 Kotlin，各做一遍）

先读仓根 `CONTEXT.md`，再读同目录 `SPEC.md` 的「引擎接缝」「开关」两节，再读本卡。David 2026-12-30 说「开始搬」；参考实现 2026-12-31 定在 0.3.2（测量行为同 0.3.1）。

## 目标

电脑上的参考实现（JavaScript）对一段灰度画面算出来的每一次速度，原生代码对同一段画面算出来的要一致。本卡只做「灰度帧进、结果出」的核心，用 15 组程序画的固定样例验收，全程在电脑上跑单元测试。

本卡**不接进 App**：不读视频文件、不替换假引擎、不改任何界面。那两步在卡 P2。所以本卡合入后，App 的行为与现网逐字节相同，开关继续关着。

## 参考实现（只读，不改）

- 在本机、不在本仓：`~/Documents/Codex/2026-12-29/vbt/work/acc`，分支 `improve/vbt-accuracy`，以提交 `ada0db0` 的 `tracker-core.js`、`vbt-engine.js` 为准（2026-12-31 更新，原为 `1b5f2a7`）。引擎 `0.3.2-spike`，口径 `barpath-v5`。0.3.2 相对 0.3.1 只多一处：取建议圈的返回带横竖比 `aspect`，测量不变。
- 同目录的 `docs/specs/vbt-port-01.md` 是算法一方写的移植说明，`docs/vbt-engine.md` 是接口与样例说明。两份都要读；与本卡冲突时以本卡为准，并在交卷说明里指出冲突。
- 任务是**原样搬**，不是改进。觉得能写得更好的地方记进交卷说明，不要动。

要搬的三块（以函数名为准，行号只作参考）：

1. 跟踪：`FaceTracker`（含 `locateHub`、内窗 `local`、`step`、`track`、`observations`、`finish`）、标尺 `resolveScale`、`analyzeTracked`，以及它们用到的 `inspectRim`、`rotationModel`、`hasTexture`、通用小函数和标定。
2. 分析：`analyze` 及其全部辅助函数（含 `observedRackTurn`、`observedEdge`、`movingBeforeTurn`、硬拉落地反弹后的重接、出架识别）。
3. 封装：`vbt-engine.js` 的 `measure`、`suggestCircle`、拍摄原因判定、次数约束、`toIOS` / `toAndroid`。

不搬：只给网页研究台用的函数（`fitContain`、`cssToVideo`、`videoToCss`、`planAnalysisPlaybackRate`、`planAnalysisScale`、`planPlateAnalysisScale`）、`bartrack.html`、`eval/`、`tools/`。

## 分四步做，每步单独能验

| 步 | 做什么 | 怎么算过 |
|---|---|---|
| 0 | 测试里读固定样例（`meta.json`、`frames.gray.gz`、`request.json`、`stages.json`、`expected.json`），和按容差比对的工具 | 拿参考值自己比自己全过；改坏一个数会红 |
| 1 | 跟踪 | 15 组样例的逐帧 `stages.samples`：`valid` 完全一致，x、y 各差不超过 0.5 像素 |
| 2 | 分析 | 只用磁盘上的 `request.json`、`meta.json`、`stages.json` 喂原生分析，结果与 `expected.json` 逐项对上，不许有放过字段的清单。这一步把分析和跟踪隔开验 |
| 3 | 封装，灰度帧进、结果出 | 15 组样例端到端对上，含拒测和零次的样例（错误码完全一致） |
| 3b | 取建议圈 | 15 组对 `suggestion.json`：同一帧，圆心和半径各 ±1 像素，横竖比逐值相同（参考定的容差是 ±0.05），没有建议的那组返回无建议 |

固定样例在参考仓的 `fixtures/engine-golden/synthetic/`（15 组、每组 6 个文件，约 3 MB，全是程序画的，没有真人；`stages.json` 的位置不舍入，`suggestion.json` 是参考实际给出的建议圈），原样拷进本仓的测试资源。容差写在每个 `expected.json` 的 `tolerances` 里：次数、原因、置信度档位、错误码完全一致；起止时刻 ±0.02 秒；速度 ±0.005 m/s；行程 ±0.3 cm；速度损失 ±0.5 个百分点。**容差不许改**，对不上就是没搬对。

## 放在哪

- iOS：新开一个本地包 `Modules/BarPath`（产品名 `BarPath`），只依赖 Foundation（可以用系统自带的 Accelerate），不依赖任何其他模块、界面框架或视频框架。本卡不让任何别的模块依赖它。CI 会自动对 `Modules/*` 跑 `swift test`。
- Android：纯 Kotlin、能用纯 JVM 的 JUnit 跑的一层，放在哪按仓里现有原生代码的规矩定；本卡不从 JS 调用它。

对外只留一个入口：给宽、高、逐帧灰度（8 位无符号，行优先，无行尾补齐）、每帧的呈现时间和 `request`（裁剪起止、圈、直径、期望次数、动作类别），可取消、回报 0 到 1 的进度，返回结果或错误码；另一个入口取建议圈。帧用「按序号取一帧」的方式提供，不要求调用方把整段画面放在一个数组里（卡 P2 要把内存峰值压在 150 MB 内）。

## 约束

**数值**

- 运算用 64 位浮点。凡参考里存进定型数组的地方，按该数组的类型在写入那一刻舍入（`Float32Array`：降采样每层的输出、三处 Sobel 的两轴、建议圈的投票逐票写回；`Uint8ClampedArray`：四舍六入五成双再钳到 0–255）。位置清单见参考仓 `docs/specs/vbt-port-01.md`。
- 固定的方向表（建议圈的 64 个方向、盘缘投票的 96 个方向）照参考算出的值写成常量，不在端上现算；其余三角、反三角、指数、对数在 Android 用 `StrictMath`。原因：各平台数学库末位不同，会让并列的票翻一档。
- JavaScript 的 `Math.round` 是「五入向正无穷」（`Math.round(-0.5)` 得 0，`Math.round(2.5)` 得 3）；Swift 的 `rounded()` 默认远离零。逐处核对，别整体替换。
- `x | 0` 是向零截断。参考里 `null` 和「没给」有区别的地方用可空类型表达，不用 0 或 −1 顶替。
- 参考里带比较函数的 `sort` 都依赖稳定排序，原生端用稳定排序。
- 循环顺序、求和顺序照参考写。不为了快换成向量化求和，除非能证明结果仍在容差内并附证据。
- 坐标约定：圆心 x 除以宽、y 除以高，**半径也除以宽**。
- 调用跟踪器的一方必须用 `finish()` 返回的帧，不能直接读中间的 `samples`。

**接口**

- 结果带上 `toIOS` / `toAndroid` 输出的全部字段，包括现在界面不显示的：`count`（数到几次、记录几次、是否相符）、`meanThreshold` 那一组、逐次 `confidence` / `confidenceScore` / `confidenceReasons`、`diagnostics`。
- 拒测时把参考的错误码原样带出（`BAD_CIRCLE`、`NO_TEXTURE`、`TRACK_LOST`、`NO_REPS`、`SEED_TIME_GAP`、`BAD_SOURCE`、`BAD_FRAME`、`BAD_TRIM`）。
- `engineVersion`、`metricVersion` 必须等于参考的字符串。
- 函数划分、命名、顺序尽量贴着参考，每个函数上面注明对应参考的函数名，方便以后按差异搬。

**数据与安全**

- 本仓是公开的。真人训练视频、从它们导出的帧、轨迹、读数，一律不进仓、不进 PR、不进日志。能进仓的只有那 15 组程序画的样例。
- 本卡不碰任何真人片子（真人片对照在卡 P2）。
- 不引入图像识别库或新的第三方依赖。

**机器**

- 这台电脑内存和磁盘都紧：只跑新包自己的测试（iOS `swift test --package-path Modules/BarPath`），不编整个 App，不开模拟器；两端不同时编译。
- 守仓内 lint 与格式化配置。
- 先写会红的测试，再实现。Codex 不提交、不推。

## 验收标准

1. 15 组固定样例三层（跟踪、分析、端到端）全部在容差内，交卷附每组的最大偏差表。
2. 把任一处实现改坏（例如稳定排序换成不稳定、`Math.round` 换成默认舍入），至少有一组样例变红；交卷写明试过哪两处。
3. 取消：分析中途取消能在 0.3 秒内停下并抛出取消，不留任何状态。
4. 新包自己的测试在电脑上跑完的秒数（15 组端到端），照实报。
5. App 的任何现有文件都没改（除了 CI 自动发现所需的最少改动，若有，逐条列出）。
6. 交卷说明（`docs/journal/2026-12-31-145-port-1-<端>.md`）写清：没搬的函数、和参考写法不同的地方及原因、发现的参考实现疑点、待拍板项。

## 测试 seam

- 样例装载与容差比对工具（步 0）。
- 跟踪器：灰度帧 → 逐帧位置（步 1）。
- 分析：逐帧位置 → 每次动作（步 2）。
- 对外入口：灰度帧 + 请求 → 结果或错误码（步 3）。这是最高层，卡 P2 的假视频源也接在这里。

不在这四处之外加测试 seam。

## Out of Scope

- 读原片（转正、缩到长边 640、取亮度、用每帧的呈现时间）、内存与耗时实测、真人片对照、临时文件清理：卡 P2。
- 替换 `SampleBarSpeedEngine` / `sample-engine.ts`、把新字段存进本机结果：卡 P2。
- 圈片页（椭圆、确认建议圈、放大与细调）：卡 C。这是打开开关前必须过的一项。
- 每个错误码对学员说什么话：产品文案，等 David 定。
- 改算法、调参数、改容差、显示置信度、打开开关、动后端。
