# 111 · iOS 轻点休息圆环打开设置

2026-12-27 · T1 / P1 · `feat/111-tap-to-open` · 基线 `4a7af5a6`。按 [12 月 27 日修订](../../specs/111-rest-timer-ring/SPEC.md) 与同目录交互稿实施。未修改发版台账。

## 改动

- 待机轻点打开普通设置，不显示首次提醒，不启动计时、通知或震动。计时中轻点展开倒计时盘，齿轮进设置，原截止时间不变。结束态轻点回待机。打开两种圆盘沿用 `open`。
- 删除长按任务、轻震、读屏附加操作和轻点时间上限。保留按下即时放大。移动距离一旦超过 8pt 就保持拖动，移回原点也不触发轻点。外观、拖动限位和位置键沿用现网。
- `tap()` 不接收时长或动作。Session 启动必传触发组，Model 启动必传组 ID。产品唯一调用仍在 `TodayWorkoutViewModel.cycleSetResult`。未改打勾条件、通知与锁屏实现、设置或已看标记格式。
- 首次提醒改用 `restRingTapToReopen`，简繁英分别为「点击可再次打开」「點擊可再次打開」「Tap to reopen」。待机读屏用现有设置名与下次时长，计时中沿用原名，结束态复用结束文案。

## 红测与回归

沿用三个 Swift Testing 文件和 ViewInspector。手势事件时间相隔 1 秒，倒计时推进用注入时钟。没有靠固定等待判定成功。

- 待机轻点首轮输出 `Test run with 1 test in 0 suites failed after 0.085 seconds with 7 issues.`。其中 `session.presentation → nil`、`session.model.phase → .running`、`Expectation failed: controller.events.isEmpty`。控制器收到 225 秒 start，埋点为 start。修复后第一轮 40 项通过。
- 手势和读屏首轮输出 `Test run with 2 tests in 0 suites failed after 0.094 seconds with 5 issues.`。两种状态松手后均为 `session.presentation → nil`，未收到 open，待机名称也不匹配。修复后两项通过。
- 拖动边界的纯状态测试首次编译输出 `error: cannot find 'RestRingTouch' in scope`。接入手势判定后，正好 8pt、斜向越界、移回原点均通过。
- 提醒文案首轮输出 `restRingTapCueCopy(language:expected:) with 3 test cases failed after 0.050 seconds with 3 issues.`。三种语言都读到旧文案。
- 旧账号测试直接写入隔离的 `meetpr.student.rest_ring.v1.<studentID>`，已看且已用，主项 240 秒、辅助项 90 秒、两开关都关。进页只显示待机圆环，原始数据未重写，打开设置再收起后所有字段相同。

## 验证

SwiftPM 在 `Modules/StudentKit` 下串行执行测试和构建，单次限制 2 个并发任务。首次联网取依赖失败，改用工作树内的本机缓存副本解析既有 ViewInspector 0.10.5。未改依赖。测试筛选条件如下。

```sh
swift test -j 2 --disable-sandbox --cache-path .build/cache --skip-update --filter 'restRing|TodayWorkoutRestTimerTests|checkedSet|allDayCompletionNeverStartsRest|allDayRetainsPreferencesWithoutStartingTheirTimers|currentRestUsesTheJustCheckedSet|backgroundExpiryKeepsNotification|timerTracksActualStart'
```

- 清理前测试输出 `Test run with 44 tests in 1 suite passed after 0.197 seconds.`。包括计时中和待机按住一秒、拖动无操作、实际齿轮按钮进设置后推进 12 秒、结束态轻点、旧账号与三语。控制器 spy 检查待机轻点无 start、update、end、setAlerts 调用。
- 随后 `swift build -j 2 --target StudentKit --disable-sandbox --cache-path .build/cache --skip-update` 输出 `Build complete! (2.10秒)`。有缓存权限与旧选项弃用警告，冷编译还报告了范围外的既有警告。
- 9 个 Swift 文件通过 `swift format lint --strict` 和 `swiftlint lint --strict --no-cache`，0 违规。`git diff --check` 通过。
- 全仓忽略大小写扫描任务给出的九项，产品、测试和文案目录 0 命中。仅 107、111 旧规格或旧稿、2026-11-17 的 111 日志和 RELEASES.md 命中，均未改动。对比 JSON，除首次提醒换键换文案和移除启动文案外，其余 1652 项未变。

## 独立审查（一轮）

- Standards 指出埋点测试注入时机和遗留参数。已在启动前注入独立记录器，断言计时中为 start、open，待机仅 open，复跑通过。
- Spec 未发现行为偏差。收货方批准扩围后，已删除 `RestTimerOverlay.swift` 原第 10 行的 `exercise` 属性、`TodayWorkoutView.swift` 原第 271 行和 `RestRingActivityTests.swift` 第 20、43、73、160、336 行的对应实参。`currentRestExercise` 仍用于埋点、圆环显示判断和时长计算，予以保留。
- 清理后复跑同一筛选集，输出 `Test run with 44 tests in 1 suite passed after 0.490 seconds.`。StudentKit 编译输出 `Build complete! (0.94秒)`。10 个 Swift 文件通过严格 swift format lint 和 SwiftLint，0 违规。

## 未验

依派卡未跑全仓测试、模拟器、真机或 CI。未实测外观、三语截断、VoiceOver 朗读、拖动贴边与重启后位置、触感、音效、锁屏、通知和覆盖安装。手势为合成事件，升级为隔离存储回归。

## 收货（12-27，Opus）

iPhone 17e 演示包亲眼看过：首次盘与「点击可再次打开」（简、繁、英不截断）；待机轻点只开设置；按住 6 秒连拍，期间不弹、松手才开；第 1 组打勾立刻倒数；计时中按住 0.9 / 1.5 / 2.2 秒松手都展开圆盘；`+15s`、齿轮进设置改时长与开关时倒计时没停、结束回待机；深浅两色。

老用户升级：旧包（build 55，同包名）里改成主项 3:15、关提示音，原地覆盖新包后第一屏只有待机圆环，不重弹，设置原样。圆环拖到左侧后重开、再覆盖安装，位置都还在。

触摸被吞（12-28 更正，不是 App 问题，不修）：收货时两次遇到圆盘刚收起、紧接着的触摸没反应，build 55 旧包也一样。12-28 在 iPhone 17e 上用临时探针记录真实触摸时刻：弹层收起后 21–36 毫秒，下面的打勾圈就能接到触摸（8 轮）；上一次抬手后约 36、85、133 毫秒再按下，都正常打勾；丢掉的只有自动点按工具在抬手后几毫秒内又按下的那种，那时弹层还没拆完，触摸没送到 App。没有弹层时同样的连点不丢。真人换个位置再点做不到这么快。探针已撤，未提交。

StudentKit 全量 1936 项通过（3 项 known issue）。未验：真机、VoiceOver 实际朗读、触感、锁屏与灵动岛。
