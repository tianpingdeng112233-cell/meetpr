# 下个 TestFlight 版本 — 进行中

> 本文件在 `release/1.0` 分支上，记录下一个内测包的内容与进度。
> 发版模型及权威规则见 [AGENTS.md §发版直推流](./AGENTS.md)。

## 🎯 目标：1.0 (47)
- 基底为已发布的 `beta/1.0-46`（`d0fdf29b`），工程 build 已升到 47。2026-12-09 David 选定与安卓 CN 同批切包，沿用归档机 macOS 26.4.1 / Xcode 26.6 / iOS 26.5 SDK（上传会带 90725 提示，2027-04 前不拦截），切完再升级工具链。
- **2026-12-09 上传受阻**：`beta/1.0-47` @ `1c5ad505` tag CI 绿，Archive 已成功（Organizer 12-09 06:21），Distribute 报 `No Account for Team` / 无 iOS Distribution 证书。原因是开发者账号正在从个人迁移到公司（Apple Developer Support 案例 103028635482，12-08 邮件），迁移完成前无法访问 Certificates, Identifiers & Profiles。迁移完成后先核对团队 ID 是否变化：未变则用该 Archive 重新 Distribute，变了则按新团队重签重打。

## 本版将包含

- 修复学员从相册上传四声道和 5.1 声道剪辑时，首次导出音频失败的问题。[验收记录](docs/journal/2026-12-08-training-album-surround-audio.md)
- 训练视频导出中途被打断（杀 App、切走）后，点「重试上传」或重开 App 会从本机保留的原片重新导出并送达原组，不再反复失败或传出残片。[重试验收](docs/journal/2026-12-01-101-interrupted-video-retry.md)
- spec 123 学员可在成长页记录和编辑比赛成绩、查看裁判灯与 GL 分。九把试举在录入页和详情页等宽排列，e1RM 曲线只显示训练数据。「我的比赛」页新增无装备成绩走势（总成绩 | GL），最好成绩与 PR 标只算无装备，没有无装备成绩时显示装备赛最好成绩。「我的」页去掉比赛行，目标比赛在原地编辑。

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
- [ ] **1.0(46) 发布后补验**:断网超过 65 分钟后恢复的视频送达;升级前带未同步组、带历史失败视频的老学员从 1.0(45) 覆盖升级后第一屏。
- [ ] **推进制老包尾巴(P0 2026-08-10 后续)**:≤1.0(17) 学员练完不写 completion(auto 已下线),
      拖久了升级即游标回卷小号复发(0059 只回填到 08-09)。止血=催升级;根治随 W2 教练分诊
      重定义一并拍(必要时二次回填)。事故与修复台账见 backend db/MIGRATIONS-APPLIED.md 0059 条。
- [ ] 067 APNs 验收:既有 APNs Auth Key 已存 Bitwarden；09-14 预检 SAE 的 PUSH_ENABLED=true、五个 APNS_* 存在，
      但 APNS_ENV=sandbox；TestFlight production 配置与实际送达待验收。
- [ ] 捞回队列余项:per-set 逐组目标 / rename-student / #215'/#217' 裁剪卡(等 Claude)/
      #234a 非 UI 拆包(等 Claude),状态见 [AGENTS.md §发版直推流](./AGENTS.md) 捞回队列表
- [x] 注册页「学员 · 自己练」空壳:带身份卡的旧 SignupView 已无入口并于 spec 120（#526）删除,现网注册只开学员 ✅2026-12-06
- [ ] gym-day 残留对齐:今日 tab 头条/周历高亮仍午夜翻篇(纯视觉),待全量对齐 spec
- [x] CI 减灾:本机磁盘定期清扫 ✅2026-08-21 已上线(launchd `com.david.disk-janitor` 每小时,
      清扫四类白名单+15G 水位通知;实装在 ~/ClaudeConfig 33036e0,卡见 scratch/card-disk-janitor-2026-08-21.md)

## 收尾约定
archive 上传后:把「本版将包含」挪进 RELEASES.md 作 1.0(N) 一节,清空本文件、目标号 +1。
