---
name: "hmos-notify"
description: "HarmonyOS NEXT 本地系统通知技能（基于 @kit.NotificationKit）。通过统一网关 hmos_service(service=\"notify\") 发送系统顶部横幅通知、查询和清理 Swai 发出的通知（不涉及系统闹钟或倒计时）。触发词：\"发一条系统通知\"、\"通知我\"、\"推送横幅通知\"、\"清理通知\"。"
---

# HarmonyOS NEXT 本地系统通知指南（`notify`）

所有本地横幅通知操作通过原生网关 `hmos_service` 调用（与系统后台保活通知严格隔离，不会误删保活通知）：

```json
{
  "service": "notify",
  "action": "<action>",
  "params": { ... }
}
```

## 支持的 Action 与参数
1. **`send`**：发送一条本地系统横幅通知。
   - 必填：`title`（标题）与 `text`（正文，兼容 `content`/`message`）
   - 可选：`additional_text`（附加说明）、`id`（整数 `>= 50000`）、`slot_type`（`"service"` 默认 | `"social"` | `"content"` | `"customer"`）
   - 示例：`{ "service": "notify", "action": "send", "params": { "title": "任务已完成", "text": "周报已生成并保存到公共目录" } }`
2. **`list`**：列出当前活跃的 Swai 通知（自动排除系统保活通知）。`params: {}`
3. **`cancel`**：取消指定 ID 的 Swai 通知。`params: { "id": 50000 }`
4. **`cancel_all`**：清空全部 Swai 通知（保留后台保活通知）。`params: {}`
