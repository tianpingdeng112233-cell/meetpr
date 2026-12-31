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

## 返修 1

基线 `f7a234d4`。真实缓存副本重放，`swift test --package-path Modules/StudentKit -j 2 --no-parallel --filter tmpReplay`。下文省略 UUID 和时分秒。临时测试只打印结果，判断依据是 STATE。

```text
RANGE 2026-11-15…2027-01-01  last 2026-12-25  handoff nil
PLANLOGS ok 131
STATE error Action failed. Try again later
```

定位证据（改实现前）：

- v3 文件有 `handoff.current_plan_id`，与 `cycle_id` 相同。解码后 handoff 仍在，条目为 past 和 current，后者 ID 等于当前周期，但 `currentPlanID` 为 nil。上轮造的计划没有 handoff，绕过了 ID 比较。
- `loadRepositoryPlan → applyPlan → resolveSelection → planLogs → readPlanLogs` 首读就走了 `fetchAllLogs`。探针记录 `ledger exact 2026-11-15 2027-01-02 nil`，已有文件排他结束日为 2027-01-01。`fetchLedger` 重抛 URLError(-1004)，进入 `handleLoadError`，没到 `loadDaySnapshot`。直接读同一范围则是 `ledger plan … Optional(131)`。
- `MeetPRCodec` 的 `convertFromSnakeCase` 把键转成 `currentPlanId`。网络 DTO 声明了映射，缓存模型用合成键 `currentPlanID`，可选值缺失时静默变 nil。只在临时副本把该键改为 `currentPlanID`，不动日期、计划内容和组文件，首读即变为 `ledger plan … Optional(131)`，进入 snapshot。全历史对账仍未命中，最终 `STATE ok Optional(11)`。

修复只在 `StudentPlanHandoff.CodingKeys` 声明 `currentPlanID = "currentPlanId"`，保持磁盘键 `current_plan_id`。训练页判定条件、缓存查找、鉴权、取消与权威性标志均未修改。恢复原版 TmpReplay、移除探针后重跑，使用原始缓存的未改副本：

```text
RANGE 2026-11-15…2027-01-01  last 2026-12-25  handoff Optional(与 cycleID 相同)
PLANLOGS ok 131
STATE ok Optional(11)
```

正式回归 `OfflinePlanLogTests/coldStartWithCachedHandoffAndApprovedSkip`，自造 past 和 current 两条接续摘要、已批准跳过的第二天、第一天的已记组。模拟联网后读写真实文件，次日新建仓储、队列与 ViewModel，均以 `dayID: nil` 加载。空队列走默认选日，另一个参数在同日断网续记 105 kg 后走待传计划。验证原组 ID、接续、选日、跳过状态、组数与待传数。

```text
修前 pending → false / true 均为 state = .error("Action failed. Try again later")
✘ Test coldStartWithCachedHandoffAndApprovedSkip(pending:) with 2 test cases failed after 0.279 seconds with 8 issues.
✔ Test coldStartWithCachedHandoffAndApprovedSkip(pending:) with 2 test cases passed after 0.291 seconds.
```

复核 `TodayWorkoutViewModel.load` 读取路径：

- 普通、预载和待传计划都进入 `applyPlan`。`resolveSelection` 为默认选日或核对跳过状态读组，`loadDaySnapshot` 复用同周期、同发布时间的快照，未命中仍经 `planLogs`。切到下一周期也会核对 ID，非当前周期和未过最后推荐日都只读精确范围。
- 上次重量按所选日查前 84 天，网络失败返回空。全历史对账和待修派生数据仍用 `fetchAllLogs` 查 1970 至今，离线缺文件时跳过或留待重试。重量参考另读 e1RM 历史。没有发现第二个因跨日缺组文件而阻塞页面的位置。
- 只有 `readPlanLogs` 调用 `fetchPlanLogs`。发送、完成确认、视频确认、硬拉迁移和导出的短范围拒绝测试均通过。精确优先、同起点、账号、401/403、停用、切号、取消、非权威结果、自加组及待传组的原断言保留。

删除 TmpReplay 后串行定向验证：StudentKit 135 项通过（7 suites，6.888 秒），Networking 计划缓存 7 项通过（0.026 秒）。两个改动 Swift 文件经 SwiftLint 和 swift-format 严格检查通过，`git diff --check` 通过。独立只读审查一轮，Standards 0 项，Spec 0 项。

未验真 App、模拟器、真实后端、全量和 CI。若旧版重存时已实际丢失 `current_plan_id`，本次不推断当前周期，仍只读精确范围。真实缓存未入仓，未 commit、push 或开 PR。

## 收货（主持方，2026-12-31）

- 全量：StudentKit 2288、CoreModels 173、Networking 185 条通过。
- `iPhone 17e`，真实包接本机后端，计划最后一天 12/25、当天 12/31，把缓存文件的结束日期改早一天来模拟「昨天存的」：改前整页「加载失败」；第一版修复仍然失败；返修后覆盖安装、断网打开正常，之前记的组在。断网再记一组，重开还在；恢复网络后传上去，每组一条，没有重复。
- 没验到：真的等过一夜再开（用改缓存日期代替）、真机。
