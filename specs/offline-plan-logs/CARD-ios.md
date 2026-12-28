# 断网重开能看到计划和已打的勾 · iOS

先读仓根 `CONTEXT.md`、`CLAUDE.md`。T1/T2 修复，改动尽量小，不顺手重排旧代码。本卡已由主持会话查清根因，不用重走排障，但先写红测坐实。

## 现象（真包 iPhone 17e 连真后端已复现，1.0(56) 同样）

联网看过计划，断网杀掉 App 重开，训练页整页「加载失败 / 操作失败，请稍后重试」。计划自己的缓存（`StudentPlanCache`）读得到，失败的是训练记录：`BackendStudentTrainingLogRepository.fetchLedger`，由 `TodayWorkoutViewModel.readPlanLogs` 调用。

三个触发条件：

- **A 改过日期**（已复现）：缓存文件名含起止日期，只认完全相同。挪动计划最后一练后 `planRange` 的上限变了，旧文件在也不用。
- **B 今天超过计划最后一练**（代码推断）：上限是 `max(last, now) + 1 天`，隔天就变。
- **C 登录令牌过期**（代码推断，可能最常见）：`fetchLedger` 先 `try await session.accessToken()`，在缓存兜底的 `do` 之外。令牌剩余不足 60 秒就会联网换新（线上默认 15 分钟），断网时抛 `URLError`，连完全匹配的缓存都走不到。`Session+StateReader.swift`、`Session.performRefresh`。

**C 的真正根子（主持会话已查）**：换令牌时网络失败，`NetworkingAuthRepository` 把系统的 `URLError` 换成了 `AuthRepositoryError.network`，`Session.accessToken()` 原样抛出。而 StudentKit 各处判断断网只认 `URLError`，看不到 AppShell 的类型。所以令牌过期加断网时，会依次挡在：

- `BindOfflineRecovery.restore(after:)`：绑定检查 `.failed`，学员连训练页都进不去。
- `BackendStudentPlanRepository.fetchPlan(id:)`（`error is URLError`）：有未上传打勾的学员重开走 `loadPendingPlan`，读不到已缓存的计划。
- `loadExerciseCatalog`、`TodayWorkoutViewModel.isConnectivityFailure`、`WeekDateSession.submit` 的重试判断同理。
- `fetchLedger`：令牌在 `do` 之外，见上。

首选在一处改：`Session` 对外给令牌时，把「网络原因换不了令牌」还原成 `URLError`（尽量保留原始错误码，超时仍是超时）。登录页、登出、停用等直接用 `AuthRepositoryError` 的地方行为不变。`AuthRepositoryError.decoding`、`.server(5xx)` 是换令牌时服务器坏了，不是登录失效，也不许踢回登录页；它们该不该退用缓存，按「请求训练记录时服务器 500 会怎样」对齐，即用完全匹配的缓存。

## 要的行为

1. 断网（请求或换令牌时的网络类错误，含超时）时，先用完全匹配的缓存；没有就退用同一学员本机已有的训练记录缓存。
2. 选哪份：必须从计划范围的起点或更早开始，且写入时已包含当时全部已知记录（不是那种结束日早于写入日的历史窗口）。符合的里面取最新写入的。别只按写入时间挑，近期窗口文件会让早先练完的组看起来没做。没有符合的就当没有缓存。
3. 只认同一账号：文件按学员编号匹配，返回前仍过 `requireCurrentStudent`。切账号途中不许把上一个账号的记录交出去。
4. 退用的结果 `isAuthoritative: false`、`isCompleteLedger: false`。逐个核对用到这两个标志的地方：不得据此判某组没做过、自动补记、弹计划通知、修正历史统计。不得写回任何缓存文件。
5. 没上传的打勾、自己加的组照旧叠在上面，不丢不重；联网后只交一次。
6. 联网后照常刷新成服务器数据，页面从旧数据更新过来。
7. 完全没有可用缓存时，行为和现在一样。
9. 服务器返回 5xx 或解析失败时，现在会用完全匹配的缓存，这个行为必须保留。已有测试 `httpResponseDoesNotUseExactOrOlderFiles` 里 500 的预期写反了，改成仍返回完全匹配的缓存；401、403 不用。
10. 网络不通、超时都算「暂时换不了令牌」，不能把学员踢回登录页，也不能清掉已记住的绑定。
11. 退用「范围对不上」的旧缓存，只给训练页读计划记录用。`fetchAllLogs` 还有别的调用者：导出训练数据、待上传队列、完成确认、视频完成确认、成长曲线。这些不得因为本次改动悄悄拿到旧范围的数据；导出尤其不行，宁可照旧提示失败。
8. 登录真的失效（`authenticationExpired`、401/403、停用、退出登录）和任务取消时不许退用缓存，照旧处理。

## 不做

- 接口接上但一直不回时长时间转圈：老问题，已挂账，不碰超时设置。
- 不改计划缓存的格式、历史页、缓存文件格式和文件名；不加迁移。
- 不改版本号，不动界面和文案。

## 测试

先红后绿，优先加在现有的仓储测试与 `TodayWorkoutViewModel` 测试里：A、B、C 各一条端到端（联网加载→断网→新建对象模拟重开→看到计划和已完成的组）；选择规则（近期窗口不能胜过覆盖起点的旧文件、结束日早于写入日的不选）；串号；退用后不写缓存；没上传的一组叠加后联网只交一次，并单独有一条「令牌过期断网时打勾→进待上传队列→网络恢复、换到新令牌→只交一次」；绑定检查在令牌过期断网时进得去训练页（用真 `Session`）；有未上传打勾时重开也能看到计划；导出不拿旧范围数据；第 8 条各类错误；没有缓存时仍报错。时间用注入的时钟，不要真睡眠等待，用例在机器很忙时也要稳。

只跑相关测试，`swift test --parallel --num-workers 4` 最多一个在跑；本机还有别的会话在编包，不跑全量、不编 App、不碰任何模拟器。跑 `swiftlint lint --strict` 和 `xcrun swift-format lint --strict`，只拆代码不加 disable 注释。

不 commit、不 push、不开 PR。记录写 `docs/journal/2026-12-28-offline-plan-logs.md`，15 行以内。最后回复完整报告：改动文件、A/B/C 各自的红绿输出、第 4 条逐处核对的结论、拿不准的地方。

## 补充（14:05，与前文冲突处以这里为准）

- 改动要能拆成两个独立提交：**A** 令牌过期加断网（`Session` 还原网络错误、`fetchLedger` 取令牌失败时可用完全匹配的缓存）；**B** 日期范围对不上时退用旧记录。A 不得依赖 B。报告里写明每个文件、每条测试属于哪一个。先做完 A。
- A 只还原「网络不通、超时」这一类，且原始错误确实是 `URLError`。换令牌时的 401/403、限流 429、服务器 5xx、解码错误，全部保持现在的行为，不新增退用缓存。`NetworkingAuthRepository` 会把别的错误也归进 `.network`，不能照单全收。
- 必测（真 `Session`）：过期断网冷启动能进训练页，看到计划和已打的勾；有未上传打勾时也看得到；恢复网络换新成功后只交一次；换新被明确拒绝时照旧退回登录。
- **还原只能放在对外给令牌的出口**（`Session: SessionStateReader.accessToken()`，以及 `APIClient` 401 后换令牌的回调），不能放进 `performRefresh` 或 `AuthRepository`。`bootstrap` 的 `shouldKeepCachedSession(afterBootstrapRefreshError:)` 只认 `AuthRepositoryError`，收到 `URLError` 会判成要清登录，等于断网重开就把学员踢回登录页。必须有一条真 `Session` 测试锁住：过期加断网 `bootstrap` 后仍是已登录，且令牌和刷新令牌都还在。
