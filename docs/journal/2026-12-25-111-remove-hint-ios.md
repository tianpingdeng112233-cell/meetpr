# 111 · iOS 移除训练页休息圆环气泡（T1 / P1）

删除首次气泡、显示判定、回调、已看状态与三语文案。保留每账号首次设置盘、guide 埋点和原有计时交互。
旧 JSON 的 pendingHint 由 Codable 忽略。沿用设置盘已看标记、两档时长、震动和提示音，继续写 didUseRing 供旧版回装解码。
先改 RestRingActivityTests 和 RestRingModelTests，覆盖收起只剩圆环、按账号仅弹一次、guide 及旧记录（含 pendingHint 为 true、false 和缺键）。
7 个 Swift 文件的 swift-format 和 SwiftLint 严格检查通过，0 违规。
未跑构建、单测或模拟器验收。测试结果待收货方补。

## 首次提醒
仅首次自动弹盘时，黑罩按真圆环全局坐标透出原环，内侧显示三语长按提醒。减弱动态时不扩散。
按实测文字与圆环矩形避让圆盘，安全区放不下时隐藏提醒。点两处均由黑罩保存收起。
沿用已看记录、guide 和保存路径。未恢复气泡，长按、齿轮均无提醒。
在 RestRingActivityTests 和 RestRingModelTests 先写用例，覆盖入口、点击、减弱动态、文案和避让。
6 个 Swift 文件通过仓内 swift-format 与 SwiftLint 严格检查，0 违规。
未跑构建、单测和模拟器验收。测试结果待收货方补。

## 收货（12-25）
CI 全绿（含 StudentKit 全量测试）。iPhone 17e 演示包亲眼看过：首次亮环与提醒、点亮着的圆环收起且不开始计时、长按重开无提醒、重启不再弹；深色、英文、繁体各看过首次画面。
收货时把文字与设置盘的间距统一成 12，与安卓一致。
未验：真机、VoiceOver、减弱动态的实际画面、小屏 iPhone（避让只有单测覆盖，安卓 360×640dp 已亲看）、老学员覆盖升级第一屏。
