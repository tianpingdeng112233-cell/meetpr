# 断网重开恢复计划和打勾 · iOS
2026-12-28 · T2 / P1 · [任务卡](../../specs/offline-plan-logs/CARD-ios.md) 含 14:05 补充 · `fix/offline-plan-logs` @ `6199c568`。
**A 令牌**　换新保留原始连接错误码，只在取令牌与 401 重试出口还原。冷启动保留登录、令牌和绑定，明确拒绝仍退出。取令牌断网可读同账号精确缓存。
**B 日期**　只有训练页的 `fetchPlanLogs` 能在断网且精确未命中时读旧范围。要求覆盖起点且排他上限晚于写入 UTC 日。按写入时间取新，同刻先选上限晚、再选起点早。
旧范围两标志均为 false，只读叠加待上传和自加组。保护已完成日、回执和通知。恢复精确范围或联网后更新同日记录并保留编辑。通用读取、导出、确认和统计不取旧范围。
**红测**　改尾日、跨日、换新超时各失败 2 项。真 Session 5 测 9 项失败，含绑定失败和打勾失败。另复现错标缓存、取消、同日来源双向切换。
**独立验证**　仅 A 通过 AppShell 22、StudentKit 14 条定向测试，9 文件严格检查通过。恢复 B 后逐文件核对 SHA-256。
**首轮绿测**　AppShell 22、StudentKit 103 条定向测试全过。12 个 Swift 文件通过 SwiftLint 和 swift-format 严格检查，`git diff --check` 通过。
**审查**　Standards 和 Spec 独立初审、两轮定向复审均已收敛。补齐账号归属、取消优先和旧范围往返精确缓存的同日刷新保护。
**证据**　本机 `Modules/StudentKit/.build/offline-plan-logs/` 留有 `red-*.log`、`final-*.log`、`A.patch` 与接在 A 后的 `B.patch`。清理构建缓存会移除。
未编 App，未开模拟器，未跑全量，未改 build 号。无 commit、push 或 PR。
**返修 A**　记录请求发出后仅拒绝取消和认证类失败。取令牌及 401 换新仍只还原连接错误，加入 `dataNotAllowed` 和 `internationalRoamingOff`，TLS 仅在请求记录失败时可读精确文件。
**返修 B**　旧范围限训练页连接错误。精确与仅旧范围的 18 种组合全过。实际撤下指定 B.patch 后与独立 A 的 9 文件一致，打回后 12 文件 SHA-256 全部吻合。
**返修验证**　`revision-red-*.log` 复现 A 仓储 5 项、真 Session 7 项和 B 误取旧范围 2 项失败。A 独立 AppShell 22、StudentKit 15，A+B 最终 22、105 全过，见 `revision-green-*.log`。两项严格检查、Standards 和 Spec 复审通过。
**合并范围**　本次只合 A。B（日期范围对不上时退用旧记录）留到下一班，上文 B 的内容指未合入的补丁。独立审查 A 未发现登录失效被放行或重复提交的新路径。
