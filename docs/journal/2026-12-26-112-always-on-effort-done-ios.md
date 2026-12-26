# Spec 112 修订 · 全天一览强度快选与完成键 · iOS

2026-12-26，Claude 派卡，T1 / P1。工作树 `MeetPR-wt-112r`，分支 `feat/112-always-on-effort-done`，起点 `963af6e4`。按 [修订](../../specs/112-keypad-function-keys/SPEC.md#2026-12-26-修订强度快选常驻--完成键) 和 [定稿](../../specs/112-keypad-function-keys/approved-keypad-2026-12-26.html) 实装。未切分支、提交、推送、开 PR 或更新发布台账。

## 实装

- DesignSystem 的 `MeetPRAllDayNumberPad.swift`、`MeetPRAllDayPadActions.swift`、`MeetPRNumberPad.swift`。三格都显示 44 pt 等分强度条，RPE 九档、RIR 六档。标题左侧 14 pt 半粗，右侧 12 pt，动作名与组号和提示分开，优先保留后两者。右下为 success 实底白勾和完成文案。旧数字面板保持原入口和间距。
- StudentKit 的 `AllDayKeypadActions.swift`、`AllDayKeypadEditing.swift`、`WorkoutKeypadCell.swift`、`WorkoutKeypadOverlay.swift`。每次打开格子创建一份动作和输入状态。跨格快选从最新草稿读选中值，通过本组强度格的 `apply(_:to:)` 写入，沿用草稿、待同步、偏好与埋点。当前格仍按原输入状态编辑，面板标识仍为 `cell.id`。跨格埋点比较点按前后的强度，重复点同一值不重复记修改。
- 完成先同步 `dismiss()` 结算并清空会话，阻止同一按钮第二次生效。任务执行时重新核对当天、当前组、处方组和未记录状态，调用行首圆圈已有的 `cycleSetResult(id:)`，沿用其重量校验、震动、休息、收尾与失败处理。已完成、已失败、自加热身、额外组和自加动作只收起。删除 `onEffort`、`openAllDayEffort` 与旧功能键选中样式。
- StudentKit 的 `Resources/Localizable.xcstrings`。复用 `student.allDay.done`（完成 / 完成 / Done）、`student.loadType.set`。将原 `student.warmup.context` 缩为热身组号，三语各一个占位符。没有新增 key、依赖或存储变更。
- 测试改动为 `NumberPadShortcutTests.swift`、`WorkoutKeypadSessionTests.swift`。仅修订第 4 条取代旧第四键跳转断言，改为转发完成操作。保留加组、上下填充、收起、九档及点 8.5 写入等原断言。

## 先红后绿

XcodeBuildMCP 的 `swift_package_test` 按工作树内包绝对路径依次调用。未指定 scheme、模拟器、并行参数。以下列等价命令，计数取 Swift Testing 原始日志末行。

| 定向命令 | 红测 | 绿测 |
| --- | --- | --- |
| `swift test --package-path Modules/DesignSystem --filter NumberPadShortcutTests` | 重量和次数两例找不到 9 个快选。第二轮找不到 `numberPad.done` | 首轮 8 项过，最终 9 项过。覆盖两种强度、三格、具体档位、标题、四键、旧面板隔离 |
| `swift test --package-path Modules/StudentKit --filter WorkoutKeypadSessionTests` | 跨格选 8 后强度、偏好、埋点、选中和切格等 7 个断言失败 | 6 项过。实际按键 12 → 8 → 0 得 120 / RPE 8。快选后首次覆盖、次数中途选 RIR 0、双向字段隔离、切格与待同步均过 |
| 同一 StudentKit 过滤器 | 组号与提示未分离、未收键盘、休息与保存未触发，共 5 个问题 | 标题与双击测试通过。未加结果判断时，已完成及失败两例触发循环，共 7 个断言失败。加判断后 10 项过 |
| `swift test --package-path Modules/StudentKit --filter 'WorkoutKeypadSessionTests\|AllDayDirectEditingTests\|WorkoutKeypadAccessibilityTests\|keypadEndsOneEditAndFillCountsOnlyChangedRows'` | 汇总回归 | 28 项过。含断网抛错后重连排空队列、内存仓库读取完成值并与圆圈对照。正向异步断言等条件，80 ms 窗口仅观察是否重复循环 |

## 交卷检查

- `swift test --package-path Modules/DesignSystem` 一次，87 项、19 套件通过。
- `swift test --package-path Modules/StudentKit` 一次，1909 项、116 套件通过，3 个既有 known issues，分别在 MyProfileV3PresentationTests、ProfileSummaryFormatterTests、ProfileDetailPagesTests。工具摘要只计 130，原始日志末行是 `Test run with 1909 tests in 116 suites passed after 38.523 seconds with 3 known issues.`
- 全量原始日志在本机 `~/Library/Developer/XcodeBuildMCP/workspaces/MeetPR-wt-112r-69b9b53a35ba/logs/` 下的 `swift_package_test_2026-12-26T04-01-43-197Z_pid97455_7442bf60.log` 和 `swift_package_test_2026-12-26T04-01-44-697Z_pid97455_08f0a772.log`。
- `git diff --name-only -- '*.swift' | xargs swiftlint lint --strict`，9 文件 0 违规。`git diff --name-only -- '*.swift' | xargs swift format lint --strict` 和 `git diff --check` 通过。
- Python 报 `ModuleNotFoundError: No module named 'opencc'`。pip 网络被拒，提权安装返回 `approval request failed`。沿用 135 / 138 的 OpenCC-JS cn → twp 适配，调用仓内 `scripts/generate-zh-hant.py` 的 `translate_tree` 和词表。JS 字典重建简体专用字表时对「划船」误报，改用仓内已提交的 `scripts/zh-hant/simplified-only.txt`。在该适配下 `--check --keys student.warmup.context student.allDay.done student.loadType.set` 通过。未运行原生 Python OpenCC 全库检查。

## Standards

只读核对未发现硬性违规。已把首次完成方式的断言移到观察窗前，三个无圆圈组分别按行 ID 核对待同步重量，复测通过。

## Spec

只读核对未发现阻塞项。自动测试覆盖修订的面板结构、快选、完成、离线队列和一键改。按卡未装机或运行模拟器。360 宽滚动避让、长名与英繁文本的实际截断、深浅色截图、触感与动画、带历史的老学员升级首屏留给 Claude 收货。断网测试使用真实队列与内存仓库，未连真实服务端。未改安卓、教练、网页、历史数据或后端。

## 收货（Claude，2026-12-26）

- 亲读全量 diff；`swift test` DesignSystem 87、StudentKit 1909 全过（默认并行），SwiftLint 严格模式 0 违规。
- iPhone 17e 并排演示包冷启动正常。逐项看过：重量格输入 12 → 点 RPE 9 → 按 0 得 120 / RPE 9，光标不动；一键改向下只改重量并提示「已改下方 2 组的重量」；点「完成」变绿、键盘收起、休息自动开始；已完成组改次数后再点「完成」仍为已完成；RIR 六格与标题；英文加深色排版放得下。
- 未验：真机震动、真实服务端断网重连、老学员覆盖升级第一屏、VoiceOver、超长动作名实屏截断。
