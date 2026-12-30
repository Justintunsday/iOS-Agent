# Flash ↔ TUTU · agent-sync v1

默认关闭。仅在用户明确授权后部署。普通消息与 Dot 委派仍走原有路径。Flash 需要澄清时，对尚无本机快照且已授权的范围分别排队查询，当前回复不等待 Dot。新快照通过会话卡片和下一轮 Flash 上下文生效。进展来自协作者，不能替代 agentd 任务状态、审批或执行回执。

## Dot 端

1. 在已授权的 dots-bridge 账户新建独立订阅，精确匹配通道 `agent-sync` 和 `app.message.created`，只处理下述签名查询。使用单独订阅 ID，保留普通通道、原有 Bearer 鉴权与 TLS。每对设备和订阅使用独立随机密钥，至少 32 字节。密钥只交给受信任的本地签名程序，不放入模型上下文、聊天或仓库。
2. 从事件取得 request_id 和 text。text 是 UTF-8 JSON，只有 body 和 mac。body 是下述 UTF-8 JSON 原始字节的标准带填充 Base64，mac 为 HMAC-SHA256(密钥字符串的 UTF-8 字节, body 的 ASCII 字节) 小写十六进制。先常量时间验签，再解码。禁止重新序列化后验签。桥接服务需保持 text 不变，支持按通道收件、按消费者 ACK、按 idempotency_key 去重。签名不提供加密。
3. 仅接收 version 1、source flash、message_type agent_query、已授权 conversation_id 与 scope。收到重复 message_id 时复用已有结果。只从用户批准共享的资料形成简短答案。禁止导出私聊、内部指令、密钥或工具指令。用同一通道的 reply 回传，保留 request_id，source 改为 tutu，message_type 改为 answer，复制 correlation_id、conversation_id 和 scope，分配新 UUID 与时间戳，重新签名。不要回复 answer 或 push。
4. 主动更新走 push，correlation_id 用任务 ID 或独立事件 UUID。task_status 只配 progress，memory_sync 只配 preferences，correction 按被纠正范围发送。每个订阅、会话、scope 共用递增正整数 revision。每次发送完整快照，进展有多个任务时合并成一份摘要。旧版本忽略，同版本先到者保留。user_request 是保留类型，同步通道拒收，绝不转成本地用户请求。

```json
{"version":1,"message_id":"35064212-56FB-470E-86DA-20EAA38927CE","conversation_id":"example","source":"flash","message_type":"agent_query","correlation_id":"opaque-key","timestamp":1798610000,"scope":"background","payload":{"revision":0,"text":"latest"}}
```

timestamp 为 Unix 秒，允许快钟 300 秒。报文上限 8192 字节，回复正文上限 2048 UTF-8 字节。scope 为 background 背景、progress 进展、preferences 授权偏好或 advice 建议。查询不携带用户文本。订阅端须自行建立会话 ID 与授权项目的对应关系。无对应关系时不要推断或回传私密信息。

## agentd 端

在 agentd 的状态目录（PERSONAL_AGENT_STATE_DIR 或 mobile 家目录下 Library/Application Support/PersonalAgent）创建仅 mobile 可读写的 agent-sync.local.json，权限 0600。替换所有示例值，使用现有桥接地址、普通通道与消费者标识。grants 只列用户逐项授权的本机会话。删除文件并重启 agentd 可停用，撤销提供商授权也会阻止后续共享。已写入的 Inbox 留存在本机，撤权不等于删除历史。

```json
{
  "bridge":{"baseURL":"https://bridge.example.invalid","channel":"mobile-main","consumerID":"ios-agentd-primary","providerID":"openai-dot","modelID":"dot-bridge-v1","requestTimeoutSeconds":15},
  "access":{"subscription":"replace-me","secret":"replace-me","grants":{"example":["background","progress"]}}
}
```

由部署方安全提供 agentd 环境 DOTS_BRIDGE_API_KEY 和现有 FLASH_BASE_URL、FLASH_API_KEY。此进程不会自动读取前端 Keychain。若尚无授权，在同一状态目录环境以 mobile 身份交互执行，每条覆盖对应提供商和模型的现有范围，核对后输入 ALLOW。

```sh
agentd --consent-provider openai-dot --model dot-bridge-v1
agentd --consent-provider deepseek --model deepseek-chat --messages
```

第一条仅允许 minimal_context。普通 Dot 委派还需 --messages。只有明确允许长期记忆时才为相应提供商增加 --memory，且需在 grants 中增加 preferences。Flash 的记忆授权还涉及本地已确认且匹配模型范围的记忆。修改配置后重启服务。不要向聊天发送任何密钥。

网络失败采用 2 至 300 秒退避，正常每 10 秒轮询。发送先落 Outbox，HTTP 202 只代表提交。接收先写 Inbox 后 ACK，失败重投保留相同 ID。对无效签名、无权限或不支持的类型丢弃并推进游标。业务答案未到不代表任务失败。未提供 Dot 端托管签名器，部署前需按上述规则配置对端。真实订阅、断网时长与后台耗电尚未联调。
