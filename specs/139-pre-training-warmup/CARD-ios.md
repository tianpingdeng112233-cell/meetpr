# 139 卡 · iOS 学员端：练前热身

先读仓根 `CONTEXT.md`、`AGENTS.md`，再读同目录 `SPEC.md` 全文与 `student.png`、`prototype.html`；契约读 MeetPR-backend `specs/098-pre-training-warmup/SPEC.md` §2.7、§2.8。

- **级别 / 节奏**：T2 / P1，随 1.0(56)。分支 `feat/139-pre-training-warmup`，base `origin/release/1.0`。两端同一批。PR 等 David「放行」，不自合。
- **文件范围**：`APIClient` 的请求头与计划接口、计划解码模型与 `StudentPlanProjection`、`StudentPlanRepository`（后端与内存两份实现）、训练页标题行与新的热身页、待发存储、演示数据、文案、对应测试。
- **顺手可复用**：「完成今日训练」按钮样式、训练页色板、`SetSync` 里按账号隔离与重试时机的做法（不要把热身塞进组同步队列）。
- **约束**：不加新依赖。本次是 Claude 派的任务卡，走 feature 分支 + PR，不是 `AGENTS.md` 里 David 直驱小修的发版直推流。模拟器只用 `iPhone 17e`，不新建、不改用其他机型；整包编译与模拟器验收由主代理做。磁盘低于 4G 停下报告。
- **测试**：按 SPEC §8 先写红测试再实装；全量测试只在最后跑一次。
- **交付**：`docs/journal/2026-12-26-139-ios.md`；不 commit、不 push；最终回复写清改动文件、测试结果、没做完的项。

## 不做

SPEC 的 Out of Scope。切包、上传、改 NEXT-RELEASE。
