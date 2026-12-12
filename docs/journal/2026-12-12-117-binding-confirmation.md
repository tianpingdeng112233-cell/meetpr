# 117 解绑确认

先读 CONTEXT.md。12 月 12 日双端审查 B6。目标是只结束学员看到并确认的那一次绑定。以绑定页面、待同步后的动作、BindGateViewModel、真实请求适配器为测试 seam。确认时冻结绑定申请 ID，向 POST /student/unbind 传 expected_binding_id。另一设备已换绑或同教练重绑时 409 BINDING_CHANGED 刷新，不改用新 ID 自动重试。待同步、成功静默、旧版登录和数据保留不变。Out of Scope 包括改动绑定规则、页面布局及客户端降级空请求。后端 084 先部署，客户端随后发包。

## 实装与验收

AccountSecuritySheets 确认框保存绑定 ID 和显示名。待组同步后仍携原 ID，服务器拒绝后重读当前绑定，不对新绑定重试。RepositoryContracts、网络与演示实现同步。后端配套 [#550](https://github.com/tianpingdeng112233-cell/MeetPR-backend/pull/550) 兼容旧客户端。新客户端不发送空请求。

先以旧接口跑用例观察失败，再验学生主动解绑、等队列排空时关系已变、同教练重新绑定及网络层请求体与 409 解码。整合后 StudentKit 101 套 1508 项通过，含 3 项个人资料既有已知问题。修改文件通过 SwiftLint 和 swift-format 严格检查。独立 Standards、Spec 复核无新增阻塞。未使用真实账号，跨设备联调仍需在对应环境部署后进行。
