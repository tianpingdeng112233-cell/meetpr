# 过了最后推荐日期，次日断网重开训练页

2026-12-31 · T2 / P1 · `fix/offline-next-day` · 开工基线 `cd8edcc6`，目标 `release/1.0`。按派卡只交工作树。

## 复现与对照

用 `swift test --package-path Modules/StudentKit -j 2 --no-parallel --filter OfflinePlanLogTests/offlineNextDay` 跑首条红测。最后推荐日为 10 月 13 日，14 日模拟联网，真实记录仓储写临时目录，15 日以新仓储和新 ViewModel 断网读取。

```text
state = .error("Action failed. Try again later")
reopened.displayedPlan?.cycleID → nil
reopened.currentDrafts?.filter(\.completed).map(\.loggedSetID) → nil
Test run with 1 test in 1 suite failed after 0.213 seconds with 2 issues.
```

同日重开通过，跨 1 天和 5 天各失败两项，离线再记一组的测试停在恢复原组。起点固定为 10 月 10 日，`planRange` 上限随当天移动，转成 UTC 排他结束日后从 16 日变成 17 日。临时对照仅把原记录按 17 日结束另存，页面即恢复。对照已移除。

## 修改和边界

- `readPlanLogs` 仅在当前计划已过最后推荐日时走 `fetchPlanLogs`。沿用原请求和精确缓存，仅连接失败且精确未命中时，按同学员、同起点、严格更早的最大结束日选一份。只读，不改文件名、格式或写入策略。
- 读取前后检查账号与取消，核对每条记录归属。两项权威性标志均为 false，按原请求范围叠加自加记录，训练页再恢复本机队列。
- 401、403、停用、切号、取消均拒绝。直接验证发送、完成确认、视频确认、硬拉迁移和导出均不使用短范围。通用 `fetchAllLogs` 和历史页策略不变。
- 同次加载的 `historyForReconciliation` 也会因 `1970-01-01...now()` 跨日未命中，断网时跳过对账。上次重量按所选训练日回看 84 天，失败返回空。计划、动作库、自加记录、队列的文件名均不随当天变化。未发现第二处同类整页阻塞。

## 本机验证

SwiftPM 串行定向测试，StudentKit 50 条通过（7 suites，2.848 秒），Networking 17 条通过（0.067 秒）。同日、跨 1 天和 5 天均恢复原组。次日离线记 105 kg 后从文件重建队列，显示两组，仍待上传一组。6 个 Swift 文件通过 SwiftLint 与 swift-format 严格检查，`git diff --check` 通过。

测试模拟网络响应与断网，未接真实后端、未整包构建、未启动模拟器、未跑全量或 CI。未提交、推送或开 PR。
