# 111 · iOS 移除训练页休息圆环气泡（T1 / P1）

删除首次气泡、显示判定、回调、已看状态与三语文案。保留每账号首次设置盘、guide 埋点和原有计时交互。
旧 JSON 的 pendingHint 由 Codable 忽略。沿用设置盘已看标记、两档时长、震动和提示音，继续写 didUseRing 供旧版回装解码。
先改 RestRingActivityTests 和 RestRingModelTests，覆盖收起只剩圆环、按账号仅弹一次、guide 及旧记录（含 pendingHint 为 true、false 和缺键）。
7 个 Swift 文件的 swift-format 和 SwiftLint 严格检查通过，0 违规。
未跑构建、单测或模拟器验收。测试结果待收货方补。
