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
