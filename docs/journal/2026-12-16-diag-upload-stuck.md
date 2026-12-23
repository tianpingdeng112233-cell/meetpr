**线上根因未定位。** 49 和 HEAD 均已复现分片 HTTP 400 后本机停止自动重试、远端会话保留。该学员两批视频更符合批量中断后恢复时机不同，但仅凭 uploading 和时间戳无法判定客户端有没有重试。

## Phase 1 · 反馈环通过

指定目录试写成功。49 的 97a92c80 是标签对象，指向 d544235d。用 macOS SwiftPM 跑真实 VideoUploadManager，隔离文件、内存仓储、模拟导出和网络，固定时钟。工作树根复跑如下，前三行准备快照，再首次编译，最后一行是已跑的热循环。

```sh
T=Modules/StudentKit/Tests/StudentKitTests/Features/VideoUpload/US16Tests.swift
mkdir -p .us16/49 && git archive beta/1.0-49 Modules | tar -xf - -C .us16/49
cp "$T" ".us16/49/$T"
cd .us16/49/Modules/StudentKit
CLANG_MODULE_CACHE_PATH="$PWD/.build/cache" swift test --disable-sandbox --filter us16Session
CLANG_MODULE_CACHE_PATH="$PWD/.build/cache" swift test --disable-sandbox --skip-build --filter us16Session
```

实际首次编译用 XcodeBuildMCP swift_package_test。热循环无人值守，约 2 秒，49 连续 3/3 红。脱敏输出如下。

```text
calls=["initiate:1:setlog-<省略>.mp4", "part:1"] abort=0 scheduled=0 timers=false,false
✘ Test run with 1 test in 0 suites failed after 0.027 seconds with 1 issue.
```

## Phase 2 · 最小复现通过

一个已绑定组，发起成功，首片仅一次 400，等上传任务结束，共用仓储换新管理器，时钟推进 50 小时再冷启动恢复。3 片减至 2 片再减至 1 片均红，去掉 400 转绿。最小触发只需一片。50 小时是恢复检查点，未模拟系统后台调度或真实 OSS。断言捕捉无 complete、abort、重发、新建、后台调度和重试定时器。此红测标记远端悬挂，spec 122 允许确定性失败等待人工处理，修复策略仍待决定。

## Phase 3 · 已先排序再探测

|假设|证伪方式|对线上数据的预测|当前证据|
|---|---|---|---|
|1 批量中断后缺少恢复机会，包括划掉 App|确认原机同账号已多次恢复且有 PUT，可排除持续无机会|13 日 19:19 附近恢复、旧 URL 403、重建。14 日后缺少活跃和 PUT|9 组同步换会话，间隔超签名 1 小时。没打勾不能证明没打开|
|2 确定性分片错误进入终态|换 503 应恢复自动重试。原机持续 pending 且重发则排除该终态|part_http400 等、media_upload failed、本机 failed|精确复现，线上缺错误码|
|3 同一会话持续退避|网络恢复且签名有效应续传|网络错误、同一对象多次 PUT、本机 pending|503 对照成立。跨两天仍无换签需解释|
|4 owner 配额满阻塞后续新建|核对被拒时占用和响应体|当时至少 10 条活跃及 UPLOAD_QUOTA_EXCEEDED|14 日三条都已建成，配额不能直接解释它们停住|

## Phase 4 · 探针完成，真机待证

- H1/H3 同样先 503，冷启动时仅改变首个 PUT 结果。成功则原会话 complete，403 则 abort → initiate → PUT → complete，复现 13 日批次的顺序。持续 503 则同会话再发，timer=true。未验证强退。
- H2 49 的 BackgroundVideoPartUploader.swift:342 将非 2xx 转为状态码，UploadFailureClassification.swift:62 将 400 判为 actionable。VideoUploadManager+Failure.swift:213 附近传入 abandonsRemoteSession=false，+Retry.swift:193、241 写 failed 并跳过废弃，+Restore.swift:55、84 前台与冷启动均跳过 failed。探针见 video.upload.part_http400。只加手动重试，模拟服务接受原 URL 后完成。
- H4 注入 initiate 429 后仍 pending，冷启动再次 initiate。后端 origin/staging@8d3b2b3 的 src/routes/uploads/index.ts:249 在插入前按 owner 跨类型计数。分片直传 OSS 不更新行，complete 校验失败也可不改行。13 日那条 14:05 已更新的 aborted 应单列，不能把九条都算作晚间中止。
- 49 的 VideoProcessingDiagnostics.swift:101 另发 client_error，按本地视频和 code 去重，无附件 ID。事件缺失不能排除失败。调试前缀已 grep，Swift 零残留。

## 49 与 HEAD

aef93356 的 VideoUpload 变动 28 文件，+766/−84，新增送达埋点，失败分类和恢复过滤仍在，同测 3/3 红。iOS chat_video 在 ChatVideoUpload.swift 捕错后主动清理，进程中断仍可能残留。安卓 RN origin/main@10eed62 的 manager.ts 也跳过 failed，存在类似风险，未实测。

## 需要 David 做的事

先跑以下只读 SQL，绑定 $1 为 owner UUID。仅回传脱敏结果。组号和文件号是查询内编号，49 文件名含本地视频 ID，同组同文件号支持原视频重建。当前占用不代表历史峰值。

```sql
SELECT kind,status,count(*) FROM attachments
WHERE owner_id=$1 GROUP BY kind,status;

SELECT dense_rank() OVER(ORDER BY set_log_id) AS grp,
 CASE WHEN filename IS NOT NULL THEN dense_rank() OVER(ORDER BY filename) END AS file_no,
 kind,status,size_bytes,part_count,
 created_at AT TIME ZONE 'Asia/Shanghai' AS created_bj,
 updated_at AT TIME ZONE 'Asia/Shanghai' AS updated_bj
FROM attachments WHERE owner_id=$1 AND
 (created_at >= '2026-12-13 00:00+08' OR status <> 'ready')
ORDER BY created_at;

SELECT ts_client AT TIME ZONE 'Asia/Shanghai' AS client_bj,
 ts_server AT TIME ZONE 'Asia/Shanghai' AS server_bj,
 build,name,props->>'cold' AS cold,props->>'stage' AS stage,
 props->>'code' AS code,props->>'bytes' AS bytes
FROM events WHERE user_id=$1 AND ts_client >= '2026-12-13 00:00+08'
 AND ts_client < '2026-12-17 00:00+08' AND
 (name IN ('app_open','screen_view') OR
 (name='media_upload' AND props->>'context'='set_log') OR
 (name='client_error' AND props->>'code' LIKE 'video.upload.%'))
ORDER BY ts_client,seq;
```

优先补三条对应 OSS PUT 时间、分片号、状态码和 API complete/abort/429 响应码。原机先保留现场，勿卸载或清缓存。记录上次打开和是否划掉，稳定 Wi-Fi 下带时间录屏，打开原组先不点重试，观察 2 分钟，记录灰色等待、橙色失败或送达，再只重试一条。另用测试账号真机在首片未完时分别锁屏和划掉，超过 1 小时再打开，对照回传时间线，去掉签名 URL 和身份信息。

## 工作树

仅新增红测 Modules/StudentKit/Tests/StudentKitTests/Features/VideoUpload/US16Tests.swift 和报告 docs/journal/2026-12-16-diag-upload-stuck.md。临时快照已移除。未改业务代码，未连接线上，未做 Phase 5/6，未提交、推送或开 PR。
