# 学员相册多声道剪辑首次上传

范围为训练页相册选片、编辑确认、AAC 导出与首次上传。版本基线为 beta/1.0-46，素材均为合成训练视频。

## 原因与更改

build 46 默认档的 reader 输出保留了源声道数，writer 请求最多双声道。原 iPhone 17e（iOS 27.2）对 4 和 6 声道均在 append_audio 返回 AVFoundation -11800。相同画面的双声道对照成功。现在 reader 按 writer 的目标声道数输出 PCM，系统先降混再编码 AAC。常规档保留单声道或立体声，弱网小档继续输出单声道，日志的目标码率与声道数取自实际配置。

## 首次上传验收

在系统「照片」将一条 8 秒 HEVC + 5.1 PCM 剪到 5.08 秒，声音只放在中置声道。原 build 46 从训练页导入及预览成功，点上传后显示失败，服务端没有收到初始化请求。同机安装修复候选后，在另一个未附视频的训练组选择同一条剪辑，只点一次上传。该组显示已附视频，本机服务仅收到一次初始化、一次 PUT 和一次 complete。收件 1,827,398 字节，H.264 与立体声 AAC 均为 5.083333 秒，音轨均方音量为 -14.0 dB。

模拟器复核真实 AVFoundation writer，修改前 1/2 声道成功、4/6 声道均报 append_audio。macOS writer 能隐式降混，因此跨平台回归另行读取真实 reader 的首个 PCM 样本。旧实现交付 6 声道，目标断言 2 失败。候选 1,432 项 StudentKit 测试通过，含普通/小档真实写入失败的配置上报。独立 Standards 与 Spec 复核通过。

## 已测边界

模拟器使用发布线的原生裁剪及导出实现，分别测试整段和二次裁剪，再由正常档产物生成弱网小档并解码检查。22 份有效素材共 44 次正常导出、44 次小档导出通过，含 8–192 kHz PCM、5.1 声道、静音、旋转、HDR、4K60、120 fps、变帧率、不在关键帧处开始和 120 秒上限。这些是媒体管线样本；端到端送达证据见上节。纯音轨负对照被拒绝。另一个 ProRes 422 LT 样本在该模拟器的实际导出与系统独立解码均失败，系统 reader 报 -11833，系统 720p 导出报 -11838；相同文件在 macOS 系统 reader 可读。模拟器现象无法判定真机兼容性。

## 仍需真机复验的系统相册编辑

在同一条剪短的合成片叠加旋转、静音和滤镜后，训练页系统选片器仍显示正确缩略图。选中后未进入 MeetPR 编辑页，页面提示「视频处理失败」，本机后端未收到新上传。系统 assetsd 在生成编辑版时记录 com.apple.photos.error 47007 / NSCocoaErrorDomain 4097，VideoConversionService 在 AVAssetWritingPlanner 与 NUVideoExporter 中崩溃。选片器的 PhotosFileProvider 记录 PHAssetExportRequestErrorDomain 0 / PHPhotosErrorDomain -1。另一个 48 kHz 素材仅加滤镜也记录了系统编辑版生成失败。

在模拟器对同一项分别请求 current、compatible、automatic，在两分钟观察窗内都没有收到对应的可读编辑文件。改传修改前的原片会违反裁剪与静音的预期。下次内部 iOS 27.2.1 真机验收使用合成素材，分别从空训练组导入仅剪短、仅滤镜、剪短叠加旋转和静音的版本，核实首次上传及收件的时长、画面方向、滤镜和静音。该问题独立于本 PR 修复的音频降混；学员现场是否同因尚未证实。

## 滤镜专项复查

iPhone 17e / iOS 27.2。系统 VideoConversionService 因 AVAssetWritingPlanner 的 minimumSegmentFrameCount > 0 参数断言退出。两份源片由模拟器原生 AVFoundation 读取均为 30 fps，帧间隔 1/30 秒。使用隔离 PhotoKit 探针分别请求当前视频、播放项、导出会话、已应用编辑的内容输入和 fullSizeVideo，滤镜样本在观察窗内均未交付成片。普通剪短对照的四个可用接口都在 3 秒内产出了视频。同一复合编辑素材若请求可自行应用编辑指令的输入，系统立即返回 8 秒横向有声原片和编辑指令；相册记录的目标却是 5.084 秒竖屏，包含暖色滤镜、裁剪和静音。

另用已有完整编辑内容的合成文件作阳性对照。将原素材取 1.2 至 6.2 秒、旋转 90 度、去音轨并应用黑白滤镜，再导入模拟器相册。从绳索划船第 3 组首次选片上传，本地后端收到一次初始化、一次 PUT、一次完成，收件 1,797,770 字节，时长 5 秒、720×1280、无音轨。150 帧解码后的像素散列全部匹配。该对照验证上传后保真，原生「照片」的暖色滤镜故障仍开放。此轮未修改发布代码。

## 四声道与空间音频复验（2026-12-09）

David 指定优先修四声道。新 iPhone 默认录空间音频，文件常带一条四声道 APAC 轨和一条双声道 AAC 兼容轨，所以另做三份合成样本：纯四声道 PCM、APAC 在前加 AAC、APAC 在后。同一导出管线在 iPhone 17e（iOS 27.2）上对比：build 46 对纯四声道、只有 APAC、APAC 在前三种都在 append_audio 报 AVFoundation -11800；AAC 在前的对照两边都成功。修复后四种全部导出成功。

从学员训练页对纯四声道样本和 APAC 在前样本分别做「照片」剪短 → 空训练组选片 → 只点一次上传。本机服务对两条各收到一次 initiate、一次 PUT、一次 complete，训练页显示已附视频，未点重试。收件均为 H.264 + 48 kHz 双声道 AAC，约 4.4 秒，均方音量 −16.4 dB。截图顶部的失败条是此前测试遗留的旧记录。[照片剪辑](evidence/album-quad-audio/photos-trim.png) · [四声道首次上传](evidence/album-quad-audio/quad-first-upload.png) · [空间音频首次上传](evidence/album-quad-audio/spatial-first-upload.png)

合并 release/1.0 后，StudentKit 导出相关 35 项测试通过。APAC 样本只在模拟器管线验证，真机空间音频仍需内部 iOS 27.2.1 设备复验。
