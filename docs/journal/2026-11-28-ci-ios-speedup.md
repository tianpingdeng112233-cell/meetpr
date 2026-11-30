# iOS CI 的 SwiftPM 增量编译

2026-11-28，`ci/ios-speedup` @ `a19b9240`。启动目录已实际写入并删除临时文件。[任务卡](../cards/2026-11-28-ci-ios-speedup.md)

## 实现

`swift test`、`swift build` 与覆盖率查询共用 `$HOME/Library/Caches/meetpr-ci/spm/<包名>`。checkout 保留默认清理行为。缓存由一台自托管 runner 串行使用。覆盖率汇总用本次开始时间过滤旧 JSON，防止失败或中断后展示上次结果。

准备步骤对本次检出的 9 个模块 manifest 与受 Git 跟踪的 `Package.resolved` 计算 SHA-256。指纹缺失或变化、磁盘占用超过 10 GB、运行引用匹配 `refs/tags/beta/*` 时，先清空整个 SwiftPM 编译缓存再写入指纹。

## 本地验收

- 在临时仓库中执行 workflow 的准备脚本，仅替换缓存根路径。相同输入连续运行保留两个包的哨兵文件。分别修改一个 manifest、修改受跟踪的锁文件、移除指纹、设置 beta tag，均清除了两个包的哨兵，邻接文件保留。
- 用模拟的 `du -sk` 输出验证容量边界。9,765,625 KiB（10 GB）保留缓存，9,765,626 KiB 全清。未分配大文件。
- `actionlint` 未能运行。按要求设置 PATH 后，`brew install actionlint` 在创建 `/opt/homebrew/var/homebrew/locks/packages.arm64_tahoe.jws.json.download.lock` 时返回 `Operation not permitted`。回退命令 `go run github.com/rhysd/actionlint/cmd/actionlint@latest` 返回 `command not found: go`。Homebrew 缓存与日志均重定向到临时目录。
- YAML 解析、改动脚本的 `bash -n` 与 ShellCheck 0.11.0 均通过。对比解析后的 YAML，触发器、concurrency、runs-on、两个 lint job、xcodebuild 和其余原有步骤内容一致。

## 计时条件

在指定 worktree 逐字提取 `Test Swift packages` 的 shell 片段，在工作树外的同一个临时 scratch 内连跑两次。原样执行分别在 **0.63 秒**和 **0.55 秒**以状态 1 结束。两轮均在首包 Analytics 求值 manifest 时遇到 `sandbox-exec: sandbox_apply: Operation not permitted`，未开始测试。

补测使用同一 shell 片段、同一组九个包与 Swift 6.3.3。仅本地调用 SwiftPM 时添加 `--disable-sandbox` 和临时 `--cache-path`，依赖从只读源复制到临时目录。保留外层沙箱并记录每包退出码，允许失败后继续跑后续包以取得整组耗时。计时只含包测试步骤，准备缓存与覆盖率汇总单独执行。

| 九包补测 | 墙钟耗时 | 包测试结果 |
| --- | ---: | --- |
| 首轮，空 scratch | 793.49 秒 | 6 通过，3 失败 |
| 次轮，复用同一 scratch | 91.38 秒 | 6 通过，3 失败 |

次轮节省 702.11 秒（88.5%）。两轮失败的包相同：AppShell 的 Keychain 写后读断言、ChatUI 的 AVFoundation 编码（`Cannot Encode`）、StudentKit 的后台视频上传等测试（含 `TimeoutError`）。

两轮覆盖率表一致。Analytics 19%、CoachKit 36%、CoreModels 89%、DesignSystem 25%、Networking 75%、RepositoryContracts 7%。三个失败包均为 `n/a`。另用带时间戳的两个 JSON 验证，旧报告显示 `n/a`，本轮报告显示 42%。

验毕已删除整个临时目录，以及 SwiftPM 在本次测试中生成的四份忽略锁文件。最终工作区仅多出 workflow 改动与本篇 JOURNAL，任务卡为启动时已有的未跟踪文件。

## 审查与待验

一轮独立审查中，Standards 无发现。Spec 指出初稿将 10 GB 写成了 10 GiB，已按十进制修正并重新通过边界验证。待收货方在实际 PR 连跑两轮，核实第二轮相对 571 秒基线的耗时、九包绿灯及各包数字覆盖率。
