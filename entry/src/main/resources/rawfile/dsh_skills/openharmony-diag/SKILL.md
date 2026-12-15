---
name: "openharmony-diag"
description: "OpenHarmony 设备与系统服务状态深度诊断技能。基于官方调测工具（hidumper, hilog, param, power-shell）排查系统状态、窗口图层、进程内存/CPU占用、系统属性与崩溃故障。"
---

# OpenHarmony 设备与服务状态诊断指南（官方调测规范）

当用户需要排查系统问题、崩溃、图层或资源占用时，请遵循以下标准流程：

## 1. 窗口与图层诊断 (hidumper)
```bash
hidumper -l
hidumper -s WindowManagerService -a '-a' | head -n 60
hidumper -s RenderService -a "fps" 2>/dev/null || true
```

## 2. 日志检索与实时诊断 (hilog)
- 必须使用 `hilog -x` 非阻塞模式，直接执行 `hilog` 会永久挂起：
```bash
hilog -x -P <pid> | tail -n 50
hilog -x -T <tag> | tail -n 50
```

## 3. 内存与进程资源诊断
- 进程内存：`hidumper --mem <pid>`
- 系统资源：`top -b -n 1` 或 `hidumper --cpu`
- 进程存活：`pidof <bundleName>`

## 4. 系统属性 (param) 与崩溃日志 (faultlog)
```bash
param get const.product.model
param get const.build.version
ls -lt /data/log/faultlog/temp/ | head -n 15
```
