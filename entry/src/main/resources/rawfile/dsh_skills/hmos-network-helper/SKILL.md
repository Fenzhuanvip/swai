---
name: "hmos-network-helper"
description: "OpenHarmony 端侧网络请求、路由排查与 API 调试指南。核心规则：系统终端基于 toybox 没有安装 curl 或 wget，所有网络请求必须使用原生 web_fetch 工具。"
---

# OpenHarmony 网络请求与环境指南

## 1. 关键约束
- 设备终端没有 `curl` 或 `wget`，所有 HTTP/HTTPS 请求请调用原生 `web_fetch` 工具。

## 2. 网络状态排查
```bash
ifconfig
netstat -rn
```
