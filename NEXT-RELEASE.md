# 下个 TestFlight 版本 — 进行中

> 本文件在 `release/1.0` 分支上，记录下一个内测包的内容与进度。
> 发版模型及权威规则见 [AGENTS.md §发版直推流](./AGENTS.md)。

## 🎯 目标：1.0 (45)
- 基底为已上传的 `beta/1.0-44`（`42fc9d06`），工程 build 为 44。升号前核对归档机和发布 CI 均达到 Xcode 27 与 iOS 27 SDK 门槛。

## 本版将包含

- P1 候选：训练视频导出中断后，点「重试上传」会从保存在本机的原片重新导出并送达原组。[重试验收](docs/journal/2026-12-01-101-interrupted-video-retry.md)

- P1 候选：学员录制训练视频时可在开录前和重拍时切换前后镜头。[验收记录](docs/journal/2026-12-01-068-camera-flip.md)
- P1 候选：剪辑训练视频时，拖动起点或终点可实时看到对应画面，松手停在选定边界。[实屏验收](docs/journal/2026-12-01-trim-handle-preview.md)

- P1 候选：学员首次加一组或加热身组时，新增行会左滑露出「删除」再收回。开启「减弱动态效果」时显示文字提示。[实装记录](docs/journal/2026-11-30-112-first-added-set-swipe-hint.md)
- 学员进入「教练」时直接看到首条未读反馈，全部已读时显示最新一条。慢加载的聊天和视频封面不会把首屏拉去另一段对话。[验收记录](docs/journal/2026-11-30-108-coach-tab-entry.md)
- P1 候选：全天一览左滑删除带视频的额外组时，可确认一起删除。[后端 #444](https://github.com/tianpingdeng112233-cell/MeetPR-backend/pull/444) 已在国内 staging 完成 0092 迁移、部署与实测。[iOS 验收记录](docs/journal/2026-11-30-092-extra-set-video-removal.md)
- **国内版后端地址换成 `https://app.meetpr.cn`（#513，T1/P1）**：`BuildConfig` 与 pbxproj 两处换地址，ATS 配置未动。老地址 `http://121.40.160.241:3000` 长期保留，已装的包不受影响。2026-11-30 在 iPhone 17e 上从已登录、带训练历史的 1.0(44) 覆盖升级：登录态与首屏保留，请求全部走新域名，实时通道握手成功且 200 秒未重连。[实装记录](docs/journal/2026-11-30-app-domain-base-url.md)

## 延期候选（未排期，前置解锁后另行排期）

⚖️ 2026-08-09 收尾 1.0(18) 时登记,08-23 收尾 1.0(21)、10-02 收尾 1.0(23)、10-18 收尾 1.0(24)、1.0(25)、11-02 收尾 1.0(30)、11-04 收尾 1.0(31)、11-05 收尾 1.0(32)、11-07 收尾 1.0(33)、11-08 收尾 1.0(35)、11-11 收尾 1.0(37) 时顺延。**登记在此不等于已排期**,下次切包前重新核。

- **#496 法律文本 v2026-12-01 与重新同意（iOS）**：首启提示同时列隐私政策与用户协议、法律版本变化时老用户重新同意、国内/Global 登录页与教练「我的」加用户协议链接。原提交 `44ab7fb1` 已落线，2026-11-28 David 圈选 1.0(44) 时决定不随本班发，已在发版线 revert。重新上车 = revert 那笔 revert，并重跑 AppShell/CoachKit 测试（CoachRootView 与 #508 有相邻改动）。线上 `meetpr.app/terms` 已是 v1.0、2026-12-01 生效。[实装记录](docs/journal/2026-11-24-legal-consent-ios.md)

- **收 ATS 明文豁免（接 #513）**：国内版已改用 https 域名，`NSAllowsArbitraryLoads` 仍开着。收紧前要先确认视频、头像、封面等资源地址全部是 https，且老地址下线计划已定。旧 hold/https-migration-2026-07-09 分支不复活。
- **spec 062 学员端统一收件口**:SPEC 已落仓(8639ce9,Draft/T3),实装未开工,待排期。
- **学员端 wellness 五档量表 + energy 档(PR #273,CI 绿)**:硬前置 backend #95(迁移 0047)
  合并+部署 staging,否则旧后端 `.strict()` 把 `energy` 400 掉。顺序:#95 → 部署 → #273。
  另有 chip 观感待 David 看截图定。
- ~~spec 061 补练/事后顺延~~:已作废(08-07 被推进制换制取代,#275/#104 已关,防复活)。

## 📋 长期挂账(每次切包前复核)
- [ ] **推进制老包尾巴(P0 2026-08-10 后续)**:≤1.0(17) 学员练完不写 completion(auto 已下线),
      拖久了升级即游标回卷小号复发(0059 只回填到 08-09)。止血=催升级;根治随 W2 教练分诊
      重定义一并拍(必要时二次回填)。事故与修复台账见 backend db/MIGRATIONS-APPLIED.md 0059 条。
- [ ] 067 APNs 验收:既有 APNs Auth Key 已存 Bitwarden；09-14 预检 SAE 的 PUSH_ENABLED=true、五个 APNS_* 存在，
      但 APNS_ENV=sandbox；TestFlight production 配置与实际送达待验收。
- [ ] 捞回队列余项:per-set 逐组目标 / rename-student / #215'/#217' 裁剪卡(等 Claude)/
      #234a 非 UI 拆包(等 Claude),状态见 [AGENTS.md §发版直推流](./AGENTS.md) 捞回队列表
- [ ] 注册页「学员 · 自己练」空壳待拍板:发版线上是否先藏起这一档(solo 波冻结在 main)。
      详见 RELEASES.md 1.0(14) §已知问题
- [ ] gym-day 残留对齐:今日 tab 头条/周历高亮仍午夜翻篇(纯视觉),待全量对齐 spec
- [x] CI 减灾:本机磁盘定期清扫 ✅2026-08-21 已上线(launchd `com.david.disk-janitor` 每小时,
      清扫四类白名单+15G 水位通知;实装在 ~/ClaudeConfig 33036e0,卡见 scratch/card-disk-janitor-2026-08-21.md)

## 收尾约定
archive 上传后:把「本版将包含」挪进 RELEASES.md 作 1.0(N) 一节,清空本文件、目标号 +1。
