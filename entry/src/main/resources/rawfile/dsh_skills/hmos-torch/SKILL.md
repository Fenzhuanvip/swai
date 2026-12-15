---
name: "hmos-torch"
description: "HarmonyOS NEXT 原生手电筒控制技能（基于 @kit.CameraKit，无需相机权限）。通过统一网关 hmos_service(service=\"torch\") 控制设备闪光灯开关、自动模式与状态查询。触发词：\"打开手电筒\"、\"关闭手电筒\"、\"开关手电筒\"、\"手电筒状态\"。"
---

# HarmonyOS NEXT 手电筒控制指南（`torch`）

```json
{
  "service": "torch",
  "action": "<action>",
  "params": {}
}
```

## 支持的 Action
- `on`：打开手电筒
- `off`：关闭手电筒
- `toggle`：切换当前开关状态
- `auto`：自动补光模式（若设备支持）
- `status`：查询硬件支持、支持模式与当前开关状态
- `set`：按参数设置模式，`params: { "mode": "on" | "off" | "auto" }`

> 注意：如相机被其他应用占用或应用完全退后台，可能返回 `7400102`，提示用户关闭相机类应用或将 Swai 保持在前台后重试。
