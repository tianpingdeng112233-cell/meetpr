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
