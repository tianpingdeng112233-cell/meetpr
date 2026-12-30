# 卡 148-iOS — 帧率埋点 + 60 帧回归测试（iOS 学员端）

先读仓根 `CONTEXT.md`（有则读），再读 `specs/148-student-video-60fps/SPEC.md` 全文、`specs/127-student-telemetry/WIRE.md`、`specs/122-weak-network-video-upload/SPEC.md` §5。本卡是 SPEC 在 iOS 端的全部实装，验收范围以 SPEC「验收清单 · iOS」为准，不得自定。

## 目标

iOS 相机已经是 60 帧，本卡不改相机。做两件事：每条训练视频确认上传时，把来源和帧率档记进现有埋点；用测试钉住「60 帧的片经过正常档上传仍是 60 帧、小档仍是 30 帧」。

## 分支与环境

- 工作树：`~/Projects/apps/MeetPR-wt-148`，分支 `feat/148-student-video-60fps`，基于 `origin/release/1.0`。不碰 `main`。
- 模拟器只用 `iPhone 17e`。不新建模拟器，不用别的机型。
- JOURNAL 写在 `docs/journal/2026-12-30-148-ios.md`，返修追加在同一文件。
- 不 commit、不 push、不开 PR；改完把改动留在工作树里，由主持方收货后提交。
- 这台机器磁盘紧：不新建 DerivedData 之外的大构建目录；一次只跑一个重构建；全量测试前先看交换和负载，别和别的全量测试叠着跑。

## 文件范围

`Modules/StudentKit/Sources/StudentKit/Features/VideoUpload/`：

- 埋点：`VideoSubmission.swift`、`VideoUploadManager+Delivery.swift`（两处发 `delivery` / `confirm` 的地方），以及一个新的帧率分档纯函数。
- 需要把「来源是相机还是相册」传到发 `confirm` 的地方时，沿现有调用链传参。
- 文档：`specs/127-student-telemetry/WIRE.md` 的 `delivery` 一行。
- 测试：`Modules/StudentKit/Tests/StudentKitTests/Features/VideoUpload/`。

不碰：`Camera/` 下的采集与编码参数、`VideoUploadTier.swift` 的小档规格、`AVFoundationVideoExporter*.swift` 的导出行为（只加测试，不改实现）、`BarSpeed*`（测速）、后端。

## 约束

1. 只有国内版（`buildTrack == .china`）的 `confirm` 带 `source` 和 `fps`；Global 版发出的属性与改动前逐字段相同。
2. `fps` 量的是学员确认上传的那条片子的本机源文件（相机刚录完的文件，或相册选的原片）的视频主轨帧率，进入剪辑或回看页时预先读好，分档按 SPEC R3.2。`confirm` 在点击时立即发出，不延后、不补发；点击时还没读到就记 `unknown`。
3. 读帧率和发埋点不得让上传失败、卡住或迟迟不开始；任何一步出错都吞掉并记 `unknown`，不向上抛。
4. 不改上传记录的持久化结构。如果拿不到来源就必须改持久化结构，停下来在 JOURNAL 写明并回报，不要自己加字段。
5. 只有 `stage=confirm` 带这两个字段；`linked`、`retry`、`failed` 等不带。自动重试仍然不产生新的 `confirm`。
6. 沿用 spec 127 的同意规则：现有 recorder 不发的时候，本卡也不发。
7. 不加任何界面、文案、开关。debug 日志带唯一前缀 `[148]`，不要留下临时调试 UI。
8. 后端要先支持这两个字段（backend 110）。本卡不依赖后端先合，但联调要等 110 部署到 staging；没部署时在 JOURNAL 写明「联调未做」。

## 验收标准

按 SPEC「验收清单 · iOS」逐条给证据。其中：

- 真机相机那一条由主持方和 David 做，本卡只需保证不改相机。
- 模拟器 `iPhone 17e` 的相册路径：用 `ffmpeg` 生成 60 帧和 30 帧各一条素材（不用真人视频，素材不进仓），导入模拟器相册，走上传，用 `ffprobe` 查成品。

## 测试 seam（先红后绿）

1. 帧率分档纯函数：26.9、27、29.97、30、33、33.1、53.9、54、59.94、60、66、66.1、0、负数、非有限值。
2. `delivery.confirm` 的属性：相机来源、相册来源、Global 版不带、读帧率失败记 `unknown`、其他 stage 不带。挂在现有 recorder 的测试替身上。
3. 导出器的 macOS 主机测试：60 帧源走正常档直通仍 60 帧；60 帧源被迫转码（例如码率超限）仍 60 帧；小档 30 帧。`VideoUploadTierTests`、`VideoPassthroughEligibilityTests` 里已有的同类用例优先复用。

## 交付

工作树里的改动、JOURNAL、先红后绿的测试输出、每条验收的证据（命令输出或截图路径）。没验到的写明没验到，不写成通过。
