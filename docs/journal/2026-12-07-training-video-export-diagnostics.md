# 学员训练视频导出诊断

已上传的 1.0 (45) 在转为 `VideoUploadError.exportFailed` 时丢失系统错误。沿用该版导出流程，在现有 `client_error` 事件中记录最终失败的步骤、系统错误域缩写和有符号码。新日志从包含此改动的版本起生效，候选为 1.0 (46)。

## 线上定位

按实际发布的 build 查询。以下只读查询按服务器接收时间统计近 7 天的错误，结果无需关联学员身份。

```sql
SELECT props->>'code' AS code, count(*) AS occurrences, max(ts_server) AS last_seen
FROM events
WHERE platform = 'ios' AND build = '46' AND name = 'client_error'
  AND props->>'code' LIKE 'video.export.%'
  AND ts_server >= now() - interval '7 days'
GROUP BY props->>'code'
ORDER BY last_seen DESC
```

- `video.export.video_tracks.AV_-11829.OSSTATUS_-12848` 表示 AVFoundation 读取视频轨道时失败，主错误码为 -11829，底层 OSStatus 为 -12848。这是合成损坏文件的测试结果。学员真机原因待新版事件确认。
- `start_reader`、`append_video`、`append_audio`、`finish_writer` 等步骤可区分读写启动、样本写入和写入收尾。系统没有给错误码时保留具体检查，例如 `video_writer` 表示 writer 拒绝视频输入，`dimensions` 表示视频尺寸无效。
- 域来自固定映射。未知域显示为 `UNKNOWN`，保留数值。底层错误最多一层，超过后端 64 字符限制时只保留主码。路径、文件名、异常描述和视频内容不进入事件。
- 沿用原队列和隐私设置。用户取消和自动回退成功时不产生导出失败事件。视频进入上传阶段后的网络失败仍由原上传日志处理。

## 验证

- 红灯：同一合成损坏 MOV 在旧导出路径只得到 `video.export.EXPORT_FAILED`，与直接读取 AVFoundation 返回的主码不符。绿灯：改动后真实队列得到 `video.export.video_tracks.AV_-11829.OSSTATUS_-12848`。
- 原 iPhone 17e，iOS 27.2，StudentKit scheme。损坏文件的真实系统码、写入错误嵌套/长度边界、训练上传管理器自动上报三项均通过。第三项从 `VideoUploadManager.enqueue` 送入合成的纯音轨文件，时长检查通过后记录进入 failed，队列恰有一条 `video.export.select_track`。
- Standards 复核通过。补齐了上传管理器生产入口的集成回归和八种本地检查的独立步骤。Spec 复核通过。透传与转码保留分支错误，原错误类型、重试分类和残片清理沿用 build 45。
- StudentKit 全量 1,400 项通过，改动 Swift 文件的 swiftlint strict 与 swift-format strict 通过。

## 8 kHz 音轨修复

在 iPhone 17e（iOS 27.2）上，8 秒的合成 HEVC 视频配 8 kHz 单声道 PCM 音轨，build 45 从学员训练页选片可稳定复现上传前失败。配相同视频轨和 48 kHz 音轨的对照可正常上传。8 kHz 的失败发生在写入音频样本，AVFoundation 返回 -11861，底层 OSStatus 为 -12651。

AAC 转码统一向 writer 请求 48 kHz、96 kbps，输出为单声道或双声道；符合直通条件的素材仍复用原始音频样本。8 kHz 单声道公开导出测试在旧配置返回 Cannot Encode Media，修改后保留完整时长、声道与 AAC 音轨。

一旦创建 AAC 编码配置，写入器相关的失败事件在原有 code 尾部携带配置。例 `video.export.append_audio.AV_-11861.OSSTATUS_-12651.8000A48B96C1`。8000 为输入采样率（Hz），A48 指 AAC 48 kHz，B96 为 96 kbps，C1 为单声道。读取配置前的错误及直通阶段没有 AAC 输出配置。事件仍为同一条 client_error，不传原片、路径、视频名称或异常描述。特殊错误码超长时保留固定域缩写，整数仍过长时用 z 前缀的有符号 36 进制编码；空间不足时省略底层码。

原 iPhone 17e（iOS 27.2）覆盖安装到原隔离 QA App，从学员训练页用同一条 8 秒合成 MOV 实测。第 2 组经相册和编辑页直接上传，第 3 组上传时本机分片服务注入 HTTP 503，训练页点“立即重试”后上传。该操作还重新导出并传完原 build 45 遗留的第 1 组失败项。三个不同组均收到 complete，且三条本地记录均为 uploaded。三份实际收到的文件各 2,878,911 字节；均有 8.000 秒视频及 8.000 秒 48 kHz 单声道 AAC，解码后的音轨哈希相同。

定向回归 4 项通过。故意移除输出目录触发真实写入器启动错误，上报代码包含输入采样率、实际请求的输出配置和原生错误链。Standards 与 Spec 独立复核通过，改动 Swift 文件 strict lint/format 通过。

补充验证：StudentKit 串行 1,404 项通过，首次并行和 CI 在录像保存的 backgroundTimeout 用例遇到相同的时序断言。该用例原用 1 秒导出和 100 ms 退场模拟编码器；并行负载下导出可先返回。测试改为在编码开始时进入后台、收到保存原片信号后结束模拟导出，并保留超时保护。独立复核确认漏取消或回退过晚仍会触发断言。此次调整仅更改测试编排。
