# 学员休息倒计时首次提示 · iOS

同一学员在本机看过设置盘或操作气泡后，再进训练页应跳过已经看过的部分。验收覆盖直接离开、重启、切换账号、旧版升级和手动打开设置。

## 复现与修复

从真实 UserDefaults 读取同一学员的配置，重建训练会话。旧实现只在手动收起设置时记下首次设置，只在操作圆环时消除气泡。回归测试两次复现同一失败：收起设置后直接离开，重开时气泡仍为可见。

设置盘与气泡各自通过实际视图的 onAppear 确认展示。气泡在当次可见期间保留。若首次设置被其他弹窗抢占且尚未显示，仍会顺延。旧版本保存过设置的记录直接跳过引导，保留原休息时长和声音、震动偏好。沿用本机按学员 UUID 存储的范围。

## 验证

StudentKit 串行全量 1,398 项通过。6 个 Swift 文件均通过 SwiftLint 与 swift-format 严格检查。

- Standards 独立审查通过，检查了账号隔离、旧记录可解码和视图生命周期。
- Spec 独立审查通过，检查了两处训练入口、已看后直接离开、升级以及手动设置。

iPhone 17e（iOS 26.5）运行 MeetPR-DemoStudent，使用独立验收 bundle ID 和正式 UserDefaults 存储。首次出现设置盘时直接终止 App。第二次冷启动只看到气泡，未触碰圆环便再次终止。第三次冷启动只剩圆环，长按仍能打开设置。

[首次设置](evidence/111-rest-introduction/first-visit.jpg) · [第二次打开](evidence/111-rest-introduction/first-hint.jpg) · [第三次打开](evidence/111-rest-introduction/reopened.jpg) · [长按设置](evidence/111-rest-introduction/manual-settings.jpg)
