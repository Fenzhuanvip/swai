---
name: "hmos-device"
description: "HarmonyOS NEXT 原生设备状态查询、剪贴板写入、触觉震动与窗口显示控制技能。通过统一网关 hmos_service(service=\"device\") 查询电量/网络/音量/设备信息、写剪贴板、触发震动或保持屏幕常亮。触发词：\"查电量\"、\"手机状态\"、\"网络IP\"、\"复制到剪贴板\"、\"震动一下\"、\"保持常亮\"、\"调亮屏幕\"。"
---

# HarmonyOS NEXT 设备状态与工具指南（`device`）

```json
{
  "service": "device",
  "action": "<action>",
  "params": { ... }
}
```

## 支持的 Action 与参数
1. **`status`**：聚合返回电量、充电状态、温度、设备型号/系统版本、网络载体与 IP、媒体/铃声/闹钟音量、静音模式、亮屏与省电模式。`params: {}`
2. **`battery`** / **`network`**：单独查询电池或网络状态。`params: {}`
3. **`clipboard_set`**：写入系统剪贴板（零权限；注意系统不支持静默读取剪贴板）。
   - `params: { "text": "要复制的文本", "mime_type": "plain" }`（`mime_type` 可选 `"plain"` | `"html"` | `"uri"`）
4. **`vibrate`**：触发触觉震动。
   - 时长模式：`params: { "duration_ms": 300, "usage": "notification" }`（`duration_ms`: 10-5000）
   - 预置模式：`params: { "preset_id": "haptic.clock.timer", "count": 1, "usage": "alarm" }`
5. **`stop_vibrate`**：停止当前震动。`params: {}`
6. **`keep_screen_on`**：控制应用窗口防息屏。`params: { "enabled": true }`
7. **`window_brightness`**：调节 Swai 应用窗口亮度（`0.0..1.0`，传 `-1` 恢复跟随系统）。`params: { "brightness": 0.8 }`
