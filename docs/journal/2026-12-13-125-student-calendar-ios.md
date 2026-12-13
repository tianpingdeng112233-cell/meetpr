# 125 学员训练日历 · iOS

2026-12-13，基于 `origin/release/1.0` 的 `558626e3`，分支 `feat/125-student-calendar`。[规格与验收表](../../specs/125-student-calendar/SPEC.md)。David 已于 2026-12-13 验收双端实装截图，授权两端同时进入 P1 下一班车。iOS 目标为 `release/1.0` 的 1.0（50）。

## 入口与范围

原有「成长 → 历史记录」打开同一个只读日历，延续 107 下线训练页历史链接的决定。保留 119 未绑定状态的访问边界。进入记录后临时隐藏壳底栏，返回还原。月历用公历日期，计划的 UTC 日期字段与本地训练日按日期分量比对。真实训练日优先展示，计划日留可跳转的标记。个人历史、额外组和自加动作继续使用原有记录，视频走已有回放及重试服务。

## 验收截图

iPhone 17e，MeetPR-DemoStudent 加载一周五练的隔离示例，参数为 `-demo-showcase -calendar-five-days`，回放用 `-demo-showcase-video` 指定本地示例片段。图片直接采自模拟器。统计、详情、视频按钮均为应用内实现。Android 对应卡在 meetpr-rn 的 `docs/journal/2026-12-13-125-android.md`。

| 页面 | 浅色 | 暗色 |
| --- | --- | --- |
| 默认首屏 | [浅色](evidence/125-ios/light-focus.png) | [暗色](evidence/125-ios/dark-focus.png) |
| 缩小看整月 | [浅色](evidence/125-ios/light-month.png) | [暗色](evidence/125-ios/dark-month.png) |
| 年历 | [浅色](evidence/125-ios/light-year.png) | [暗色](evidence/125-ios/dark-year.png) |
| 已完成训练详情 | [浅色](evidence/125-ios/light-detail.png) | [暗色](evidence/125-ios/dark-detail.png) |
| 进行中与未达标组 | [浅色](evidence/125-ios/light-active.png) | [暗色](evidence/125-ios/dark-active.png) |
| 第 1 组视频回放 | [浅色](evidence/125-ios/light-video.png) | [暗色](evidence/125-ios/dark-video.png) |
| 月统计 | [浅色](evidence/125-ios/light-stats-month.png) | [暗色](evidence/125-ios/dark-stats-month.png) |
| 年统计 | [浅色](evidence/125-ios/light-stats-year.png) | [暗色](evidence/125-ios/dark-stats-year.png) |

已复走日期切换、从年历选中 12 月、切换缩放、[水平拖动](evidence/125-ios/light-horizontal.png)、[相邻待练详情](evidence/125-ios/light-pending.png)、[跨年连续滚动](evidence/125-ios/light-scroll.png)。横滑曾在抬手时误入行详情，改为手势优先后重走相同路径，轻点可进详情，拖动只移日历。12 月 4 日直腿硬拉第 1 组点绿色摄像头，视频上下文是 135 kg × 6、RPE 7，关闭后仍展开原组。

同一示例数据两端月统计为 73,009.5 kg、86 分钟、17 条、+12.5 kg，年统计为 2,562,899.5 kg、87 分钟、493 条、+62.5 kg。时长缺少独立秒表记录，使用同一个训练日的首末有效组估算，仅有正区间的完成日纳入平均。示例使用独立三项历史，避免训练变式再次生成估算点。

## 测试与边界

- Swift Testing 先红后绿。投影、统计和缩放先验证缺失实现，补录混入时长、六行月份首轮均失败，修正后 8 项通过。
- `swift test --package-path Modules/StudentKit` 跑完 1,529 项，3 个已有 known issues，均在个人资料展示测试，无新增失败。XcodeBuildMCP 在 iPhone 17e 上构建运行通过，现有警告位于本卡未改的文件。
- 27 个改动 Swift 文件已通过 swift-format 与 SwiftLint strict，git diff --check 通过。
- 未验证生产上传或跨设备同步。iOS 模拟器已验单双轴拖动和月按钮缩放切换，双指锚点和尺寸由单测覆盖，尚未在 iPhone 手动捏合。Android 模拟器已验证双指。未用真实学员账号做升级或线上写入，切包前仍应抽验老学员首屏。

## 截图验收后复核

- 测试先复现成长已加载时日历断网一直转圈、下一周期漏项、同日多练合并、补记正午误计时、学员原报被教练评分替换。加载失败回用已加载的本人记录，保留当前周期的成长数据，日历另读 handoff 的已发布周期。有计划快照时按所属训练日分开。无快照的计划组缺少 planDayId，按日期展示个人历史，同日同动作自加组保留各自的组和视频。旧缓存可缺省新字段，训练写入协议不变。
- 复审使用 0074 约束下的实际空归属夹具，先复现热身动作导致其他正式组被隐藏、错误拆分场次和代填污染估算，再逐一转绿。仅热身的动作不会吞掉同日其他记录。053 的导入组保留重量、次数、可信估算，填充和导入均不计实际容量与时长。
- 已解绑时不读教练计划、不提供失败重传。已送达的视频仍可查看，新一次上传失败不遮掉旧片。接口只返回最近 100 条 ready 附件，未能证明完整性的时间段标明下限或缺数。本机有上传成功时间优先使用，否则以附件创建日期近似，跨日时可能有偏差。五练样例直接提供完整视频集，493 条是示例值。
- 日历相关 21 项在上海、洛杉矶时区分别通过。CoreModels 169 项、Networking 167 项、StudentKit 1,529 项均通过，包含上述 3 项已知问题。双端审查依据为已批准的设计、仓内规格和验收清单。无后端、数据库结构、版本号或签名改动。

## 收货

- Standards 独立初审及两轮复审。断网回退、解绑边界、训练日、原报强度、视频缺数及热身组遮挡均已复核。iOS 无剩余阻塞。旧计划外键在后端 0034 已改成删除保护，0031 的删除置空行为不代表现行写入。没有触碰服务端或存量数据。
- Spec 独立初审及两轮复审。iOS 的多周期、同日归属、导入基线和统计核对通过。已逐项核对待提交的源码和测试与最终受审版本一致。Android 结果单独记录在其同号卡。
