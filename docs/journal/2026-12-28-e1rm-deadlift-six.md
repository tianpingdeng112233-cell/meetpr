# 卡 D · 硬拉 6 次计入 e1RM

2026-12-28 · P1 · 目标 1.0(57) · `feat/e1rm-deadlift-six` · 基点 `a89d9564`。按卡留在工作区，不提交、不推送。

## 规则与升级

- 跟教练、自己练和推荐重量共用 `E1RMEligibility`。硬拉上限调至 6 次，深蹲与卧推仍为 10 次。未动公式、表、窗口、异常阈值、曲线或 build 号。
- 旧重建及换表仍按各自标记执行。学员首页状态进入 `.ready` 后，针对本地持久化仓储运行独立补算。成功后写 `e1rm-migration.e1rm-deadlift-six-v1.<学员 UUID 小写>`。
- 以组记录 ID 排除已存点和重复记录，按 `loggedAt` 排列，优先使用教练校准 RPE。可信度由此前可信实测硬拉点和 `E1RMPolicy.anomalyVerdict` 判定。只追加新点，保留原点、重量基线、PR 事件及其他学员数据，不走 PR 生成和推送路径。
- 发请求前取得学员快照，写入时用 `ifUnchangedSince` 校验版本，检查与原子保存都在同一个仓储 actor 内。缓存回退、异常、取消和版本冲突不写完成标记，留待下次启动重试。

## 返修 · 2026-12-28 · 离线推荐重量

收货全量测试发现 `AllDayWeightRangeOfflineTests.swift` 中两条旧断言仍把 6 次硬拉当作超限。本次只改该测试文件并追加本节，未改生产代码。

- 离线编辑和服务端同步两条路径都改用 7 次验证旧的 3 次估算失效，按新边界重命名用例。同步记录中 RPE 为 6 或未填时仍不推荐。
- 新增正向断言。把 115 kg × 3 @8 离线改为 115 kg × 6 @8 后，下一训练日的 3 次 @8 处方显示 `122.5–130 kg`。
- 全仓复查测试代码和测试数据，未发现其他把 6 次硬拉排除的断言。`ImportedBaselineTestSupport.swift` 的 5 次限制用于构造旧历史。spec 053 和 106 的历史验收文字保留原样。

本次只运行指定的 StudentKit 定向测试，退出码 0。

```sh
swift test --package-path Modules/StudentKit --cache-path Modules/StudentKit/.build/cache --skip-update --disable-sandbox --jobs 3 --filter 'AllDayWeightRangeOffline|E1RM|RPEWeightRange'
```

```text
✔ Test sixRepDeadliftRecalculatesTheRangeFromTheOldTriple() passed after 2.200 seconds.
✔ Test sevenRepDeadliftInvalidatesTheOldTriple() passed after 2.191 seconds.
✔ Test syncedSevenRepsOrIneligibleRPEInvalidateTheStoredDeadliftEstimate() passed after 2.448 seconds.
✔ Suite AllDayWeightRangeOfflineTests passed after 23.427 seconds.
✔ Test run with 147 tests in 8 suites passed after 23.428 seconds.
```

## 模拟器补验：1.0(56) 老用户覆盖升级（2026-12-28）

iPhone 17e，本机后端（staging `df661ef`），自造老学员 8 周 40 组，与安卓补验同一份数据。老包是 `beta/1.0-56` 代码，新包编自 `3b5282a2`。

| 硬拉当日最佳 | 11/06 | 11/13 | 11/20 | 11/27 | 12/04 | 12/11 | 12/18 | 12/25 |
|---|---|---|---|---|---|---|---|---|
| 升级前 | 188.3 | 191.1 | 无 | 无 | 197.3 | 无 | 无 | 无 |
| 升级后 | 188.3 | 191.1 | 190.8 | 197.2 | 200.4 | 无 | 209.9 | 210.0 |

- 12/11 只有 7 次和 8 次。逐点与安卓、教练端接口相同，总和 496.8 → 509.5，周五 6 次 @8 推荐 150–160 → 160–170 kg。
- 本地点 27 条变 36 条，新增 9 条全是 6 次；原 27 条和重量基线逐字段未变。深蹲、卧推各 8 个点不变。
- 断网升级后首开正常，不补点也不写完成标记；联网后重开补齐 9 条。
- 老版已有的两条 PR（一条来自没有 e1RM 点的 6 次组）升级后逐字段未变。新版记 175×6 为 222.6，180×7 不进曲线。
- 不掉登录，无崩溃报告。断网时成长页显示「加载失败」，56 同样如此，不是本次引入。
- 未验：真机；与 #643 合并后的第一屏。
