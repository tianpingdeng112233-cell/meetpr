# 下个 TestFlight 版本 — 进行中

> 本文件在 `release/1.0` 分支上，记录下一个内测包的内容与进度。
> 发版模型及权威规则见 [AGENTS.md §发版直推流](./AGENTS.md)。

## 🎯 目标：1.0 (51)
- 基底为已上传的 `beta/1.0-50`（`b75c7ccd`）。工程 build 现为 50，切包前升到 51。

## 本版将包含

- **伤病信息单独同意**（P1，T2，spec 126，[#566](https://github.com/tianpingdeng112233-cell/meetpr/pull/566) · 4d9eb837，David 2026-12-15 放行）。学员在问卷和「我的」里填伤病信息前须单独勾选同意，可随时撤回，撤回即删除；存量伤病信息不视为已授权，老用户升级后弹一次授权弹层，同意前教练看不到。[实装与截图](docs/journal/2026-12-14-126-injury-consent-ios.md)
  - 后端 [MeetPR-backend#554](https://github.com/tianpingdeng112233-cell/MeetPR-backend/pull/554) 已于 2026-12-15 上国内生产（迁移 0105 已应用，镜像 `b7d1705`），`INJURY_CONSENT_ENFORCED` 保持关闭。
  - 伤病告知版本已改为 `v2.4`，国内版告知卡的政策链接直达伤病一节（[#567](https://github.com/tianpingdeng112233-cell/meetpr/pull/567)，2026-12-15 已合）。线上政策仍是 v2.3，该锚点要等 v2.4 上线才存在。
  - **切包前必须**：真后端联调。
  - **上线约束**：后端开关要在新包可下载前打开，并与隐私政策 v2.4 同一天上线，否则「教练暂时看不到」的文案不成立。
  - 合并时最新提交 `ce5320a0` 的 CI 尚在排队，合并后该次运行（49468399640）通过。

## 在途（未落线，落线后挪到上一节）

- **学员操作埋点和「分享训练组」**（P1，T2，spec 127，[iOS #564](https://github.com/tianpingdeng112233-cell/meetpr/pull/564)）。David 于 2026-12-15 指定排入 1.0 (51)。当前为草稿，未合并，未入包。[功能提交 CI](https://github.com/tianpingdeng112233-cell/meetpr/actions/runs/49255781270) 已通过。
  - 聊天选组时自动附带已有视频，仍须点发送。附件失败可重试，不静默改发纯数据。
  - 发版前须单独批准迁移 [0104](https://github.com/tianpingdeng112233-cell/MeetPR-backend/blob/28dee073b3b52c979feeafed18732f4dfce4c0c2/db/migrations/0104-analytics.sql)。先迁移，再部署[后端 #553](https://github.com/tianpingdeng112233-cell/MeetPR-backend/pull/553) 的兼容接口，核对旧端兼容、目标组挂片及埋点入库去重。
  - 新版隐私政策发布后须重新征得同意，同意前不采集、不补记。主会话逐项验收，T2 合并待 David 放行。关联安卓 rn#294、工作台 plan-web#266、官网 site#24。
- **隐私政策 v2.4 与同意版本号**（meetpr-site#25，草稿）。David 2026-12-15 定：两端同意弹窗版本号跟 v2.4 换，值取 v2.4 生效日，切包当天定死并写进 `AnalyticsRootModifier.swift` 的 `currentNoticeVersion`；老用户升级后再弹一次「隐私政策已更新」。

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
- [ ] **1.0(50) 发布后补验**:Apple、Google 登录在真机上「不勾被拦、勾了能进」(是否试过未确认);相册视频去拍摄地点的真机抽查。
- [ ] **1.0(49) 发布后补验**:真账号举报提交与停用账号登录拦截;解绑后服务端撤权;真机录像后在相册说明窗点「暂不」的路径;帮助与反馈的真实投递(国内发信切阿里云前反馈邮件仍经 Resend);带历史的老学员升级后第一屏。
- [ ] **1.0(48) 发布后补验**:真机在空的教练会话发第一条消息不再闪退(模拟器只复现并修了「位置算错」,真机 SIGABRT 是否同因未确认);录完视频立刻锁屏再回来能自动送达;iOS 17 机型(如 iPhone 12)同样走一遍;新 SDK 下全 App 走查。
- [ ] **1.0(47) 发布后补验**:学员真机上相册选空间音频视频首次上传即送达;46 上卡成红色的旧视频升级后点重试能从原片重新导出送达。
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
