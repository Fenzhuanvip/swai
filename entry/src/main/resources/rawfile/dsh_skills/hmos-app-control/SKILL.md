---
name: "hmos-app-control"
description: "OpenHarmony 应用管理与能力自动化调度工具。基于官方 aa（Ability助手）与 bm（包管理器）实现应用安装/卸载、生命周期调度、包信息查询与多开分身支持。"
---

# OpenHarmony 应用包管理与调度指南（官方调测规范）

## 1. 包管理器 (bm) 与包名发现
- 切勿猜测 Android 包名（例如鸿蒙支付宝为 `com.alipay.mobile.client`，小红书为 `com.xingin.xhs_hos`，美团为 `com.sankuai.hmeituan`，淘宝为 `com.taobao.taobao4hmos`）。
- 推荐直接调用 `ui(action="list_apps", contains_text="...")` 或在 bash 执行：
```bash
bm dump -a | grep -i <keyword>
bm dump -n <bundleName> | grep -o '"mainAbility":"[^"]\+"' | head -n 1
```

## 2. Ability 助手 (aa)
```bash
# 启动应用主身（-u 100 优先指定主用户，若仍出现「选择打开方式」弹窗则用 ui 点击主实例）
aa start -a EntryAbility -b <bundleName> -u 100
# 强制停止应用
aa force-stop <bundleName>
```
- 禁止使用 `aa start -A ohos.want.action.viewData` 打开外部浏览器访问网页，所有网页任务请用内置 `browser_*` 工具。
