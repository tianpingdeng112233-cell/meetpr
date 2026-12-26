# 132 · iOS 周条任意高度拖动
2026-12-26 · T1 / P1 · fix/132-any-height · 基线 e2bf82ec · [返修卡](../../specs/132-cross-week-dates/CARD-ios-any-height.md)

- WeekDateDrag 只看横向位置判断落点、箭头和锁定。浮圈夹取、450 ms 翻周保持原样。
- 从拿起到松手用 DragGesture.Value.time 计时。不到 300 ms 且总竖向位移绝对值更大时弹回，不改期、不提示。
- TrainingWeekCalendarTests 第一轮红灯为远处预览、右侧边界失效及翻周超时，修复后 20/20 通过。
- 第二轮红灯为快划误改期、误提示及移动总数多一次。修复后 21/21 通过，含 299/300 ms、慢拖、斜向等距、回原日与箭头锁定。
- swift test --package-path Modules/StudentKit --filter TrainingWeek -j 3，附 --disable-sandbox --cache-path "$PWD/.build/132h/cache" --skip-update，复用本机 ViewInspector 缓存。日志在 .build/132h/{red,green1,red2,green2}.log。
- 两个 Swift 文件的 swiftlint lint --strict --no-cache、swift format lint --strict 和 git diff --check 通过。
- 按卡未跑全量、整包、模拟器或真实账号。实机手感、28 → 27 实拖与提示留收货验证。未提交、推送或开 PR。
