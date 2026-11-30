# 卡：iOS CI 提速（SPM 编译产物持久化，打 tag 时全量）

级别 T1｜仓 MeetPR｜分支 `ci/ios-speedup`（基于 origin/release/1.0 a19b9240）｜worktree `/Users/david/Projects/apps/MeetPR-wt-ci-speed`

先读仓根 CONTEXT.md（有则读）。

## 背景
`.github/workflows/ci.yml` 的 `swift` job 跑在 David 的 Mac 自托管 runner（`~/actions-runner-meetpr`）上，整个 job 约 13 分钟，其中 "Test Swift packages" 一步 571 秒。workflow 注释写着"自托管机上 _work 和 SwiftPM 缓存会在运行之间保留"，但实测 `_work/meetpr/meetpr/Modules/*/.build` 的创建时间正好是当次运行时间：`actions/checkout` 默认的 `git clean -ffdx` 每次都把 `.build` 删掉，于是每次从零编译。

## 目标
- 把 `swift test` / `swift build` 的编译产物放到工作区外的固定目录（`--scratch-path`，例如 `$HOME/Library/Caches/meetpr-ci/spm/<包名>`），让 PR 运行增量编译。源码目录照旧每次清干净，**不要**改成 `clean: false`。
- "Coverage summary" 里用 `swift test --show-codecov-path` 的地方要用同一个 scratch path，否则拿不到覆盖率。
- 自动全清，满足任一条件就先删掉该缓存目录再编：
  1. 各 `Modules/*/Package.swift` 与 `Package.resolved` 的内容哈希和上次不同（哈希存在缓存目录里）；
  2. 缓存目录总大小超过 10GB；
  3. 本次运行由 `beta/*` tag 触发。这次就是"完整版"，切包前从零编一遍。
- 不新增 push 触发。iOS 不跑合并后运行是 David 7/10 定的（见 workflow 顶部注释），完整版就用现有的 tag 运行。

## 文件范围
只改 `.github/workflows/ci.yml`，同时更新里面那段"缓存会保留"的注释，让它符合事实。

## 约束
- 不改触发条件、concurrency、`runs-on`、`lint-format` / `lint-swiftlint` 两个 job，也不改 xcodebuild 测试命令。
- 同一时间只有一个自托管 runner，可以假设缓存目录不会被并发写。如果在 JOURNAL 里顺手标注这个前提，更好。
- 不加新的第三方 action。

## Out of Scope
xcodebuild DerivedData 的处理（已经能在运行间保留，101 秒）、换 runner、按改动的包跳过测试、xcbeautify。

## 验收标准
1. 本地 actionlint 零报错。
2. 在 worktree 里用 workflow 里同样的命令连跑两次 "Test Swift packages"（指向一个临时 scratch 目录），第二次明显比第一次快；在 JOURNAL 里记下两次的耗时。改一下某个 `Package.swift` 的哈希输入（或用脚本模拟），确认会触发全清。
3. 收货方（Opus）开 PR 后：PR 上连着两次运行，第二次的 "Test Swift packages" 明显低于 571 秒，Coverage summary 表里每个包都有数字，不是 n/a。

## 测试 seam
workflow 里的 shell 片段本身就是 seam：本地用同样的命令跑两次，对比耗时和全清逻辑；最后以 PR 上的真实运行为准。

## 交付
- JOURNAL 写到 `docs/journal/2026-11-28-ci-ios-speedup.md`。
- 沙箱里 commit/push 做不了，改完留在工作区，由 Opus 提交并开 PR。
- 模拟器若要用，只能用 `iPhone 17e`（本卡应该用不到）。
