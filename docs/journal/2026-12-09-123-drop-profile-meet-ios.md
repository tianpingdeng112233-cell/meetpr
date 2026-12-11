# Spec 123 · 目标比赛原地编辑

工作树 `feat/123-drop-profile-meet`，起点 `e53fc768`。本卡改动保留在工作区。

## 改动

- 「我的资料」保留「关于我」「伤病记录」「设置」的原有顺序。旧版资料卡同步移除比赛行，删除该行的目的地、摘要和专属本地化文案。
- 「我的比赛」的「设下一场」在比赛列表上打开 sheet。训练倒计时和等待首份计划时的「填写比赛」都在训练页打开同一个 sheet。
- 每次打开读取当前学员资料，已有目标回填原值，没有资料时可直接新建目标。沿用原编辑器的字段、校验、移除确认与写入接口。
- 写入期间锁住关闭按钮和下滑退出。成功后关闭编辑器，通过现有比赛数据刷新机制重读成长页比赛列表和训练页倒计时。

## 回归与审查

资料首页和旧版资料卡先红，分别复现多出的比赛行及编辑链接。回归用例覆盖加载、失败、无资料、已有资料四种首页状态，并点击「设下一场」、现有目标的倒计时和空态「填写比赛」，确认它们各自打开本页编辑器。

Standards 审查提出保存中可提前关闭；修复后独立复核通过。Spec 审查通过。

## iPhone 17e 验收

独立测试 App 载入本工作树的 StudentRootView 和内存仓库，使用英文界面。以已有日期、IPF 83 kg 的学员进入训练页，倒计时显示 5 天，点开已回填的日期与级别，保存后仍在训练页。成长页「设下一场」改为 93 kg 后回到「我的比赛」列表。训练空态的「填写比赛」能打开同一编辑器；确认移除后倒计时消失，在同一空态重新设为当天后立即显示 Meet day。

以 12 月 5 日已过期目标再次启动，成长页显示 Results pending。在训练空态编辑并保存为 12 月 9 日后，训练页显示 Meet day，成长页改为 Record a meet。资料页仅列 About me、Injury history、Settings。[模拟器截图](evidence/123-drop-profile-meet-ios.jpg)

## 验证结果

- StudentKit 串行全量测试共 101 个套件、1451 项，全部通过。首次在受限 shell 运行时，媒体等用例报错；使用 XcodeBuildMCP 串行重跑完整测试，两次全绿。
- 严格 SwiftLint 检查全部 22 个变动 Swift 文件，0 项违规。swift-format 严格检查与 git diff --check 均通过。
- MeetPR scheme 的 Debug 构建在 iPhone 17e 成功。构建使用指定的 MeetPR-smoke-meet123 和 SourcePackages 缓存，并传入 -disableAutomaticPackageResolution 与 -skipPackageUpdates。
