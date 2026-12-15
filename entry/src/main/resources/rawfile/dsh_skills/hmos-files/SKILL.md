---
name: "hmos-files"
description: "HarmonyOS NEXT 系统「文件管理」与「图库」打通技能（基于 CoreFileKit DOWNLOAD 模式与 MediaLibraryKit）。通过统一网关 hmos_service(service=\"files\") 直接向系统文件管理可见目录（Download/<包名>/）写入文本、Markdown、文档、图片与二进制文件，支持将图片/视频保存到系统图库相册、另存为自定义目录及从文件管理/相册导入文件。触发词：\"保存到手机\"、\"导出文件\"、\"文件管理\"、\"存到下载目录\"、\"保存图片到相册\"、\"存到图库\"、\"导入文件\"。"
---

# HarmonyOS NEXT 系统「文件管理」与「图库」读写指南

应用私有工作区（`workspace/`）仅供 AI 内部临时脚本与代码处理，**系统「文件管理」无法看到私有沙箱**。  
只要用户需要把文本、文档、表格、图片或任意生成物保存到手机且在系统「文件管理」或「图库」中可见，统一调用原生网关工具 `hmos_service`：
```json
{
  "service": "files",
  "action": "<action>",
  "params": { ... }
}
```
**严禁**用 `bash` 强写 `/storage/media/100/local/files/...`（既依赖无线调试，又不会刷新系统文件管理与图库索引）。

---

## 1. 三种存储场景怎么选

1. **写入文本 / Markdown / 文档 / 图片文件到系统「文件管理」（默认主力，免弹窗静默连写）**：
   - 使用 `write_text` / `export_file` / `write_binary`；
   - 底层走官方 `DocumentViewPicker(DocumentPickerMode.DOWNLOAD)`，自动写入系统公共目录 `Download/com.shuwei.shellbridge/`（支持自动建子目录如 `notes/`、`images/`）；
   - 用户可在手机 **「文件管理 → 浏览 → 我的手机 → Download → com.shuwei.shellbridge（Swai）」** 实时查看、分享或导出，且卸载 App 后文件保留。
2. **保存图片 / 视频直接进系统「图库/相册」**：
   - 使用 `save_to_gallery`（底层走 `photoAccessHelper.showAssetsCreationDialog`，免受限权限）；
   - 系统会弹出一次原生保存确认框，用户点击允许后立即进入「图库」相册并刷新索引（方便微信/小红书发图）。
3. **另存到用户指定的任意目录 / 从手机导入文件到工作区**：
   - 另存为：`save_as`（拉起系统目录选择器）；
   - 导入外部文件/图片给 AI 分析：`pick_files`（自动拷贝到 `workspace/imports/`）。

---

## 2. 支持的 Action 与参数契约

1. **`get_public_dir`**：初始化并查看系统文件管理公共目录路径与顶层文件列表。
   - `params`: `{}`
2. **`write_text`**：向系统文件管理公共目录直接写入 UTF-8 文本（`.txt` / `.md` / `.json` / `.csv` / `.html` 等）。
   - `params`: `{ "path": "notes/会议纪要.md", "content": "# 标题\n...", "append": false }`
3. **`read_text`**：读取公共目录中的文本文件。
   - `params`: `{ "path": "notes/会议纪要.md", "max_chars": 12000 }`
4. **`export_file` / `write_binary`**：把沙箱已生成的文件（如 Python `PIL` 生成的图片、下载的 PDF/音频）或 Base64 二进制直接写入公共目录。
   - 拷贝沙箱文件：`{ "source_path": "poster.png", "dest_path": "images/poster.png" }`
   - 直接写 Base64：`{ "dest_path": "images/qr.png", "base64": "data:image/png;base64,..." }`
5. **`list_files`**：浏览公共目录或子目录中的文件。
   - `params`: `{ "subpath": "", "recursive": false }`
6. **`delete_file`**：删除公共目录中的文件或子目录（严禁删除根目录）。
   - `params`: `{ "path": "notes/old.txt", "recursive": false }`
7. **`save_to_gallery`**：将图片或视频保存到系统「图库」相册（支持单张、批量或 Base64）。
   - 单张/批量：`{ "source_path": "poster.png" }` 或 `{ "source_paths": ["a.png", "b.jpg"] }`
   - Base64 直存：`{ "base64": "...", "filename": "chart.png" }`
8. **`save_as`**：拉起系统「另存为」界面让用户任选目标目录。
   - `params`: `{ "source_path": "report.pdf", "filename": "季度报告.pdf" }`（也支持直接传 `content` 或 `base64`）
9. **`pick_files`**：拉起系统文件管理器或相册选择器，将用户选中的文件拷贝导入 `workspace/imports/` 供后续分析。
   - 选文档：`{ "mode": "document", "max_count": 5, "suffixes": [".pdf", ".txt", ".md"] }`
   - 选图片/视频：`{ "mode": "photo", "media_type": "image", "max_count": 5 }`

---

## 3. 标准操作规范（SOP）

1. **先生产、再落盘公共目录**：
   - 如需用 Python `PIL` / `matplotlib` 生成图表或海报，先通过 `offline_code` 生成到私有 `workspace/`（如 `output/chart.png`），再调用 `hmos_service(service="files", action="export_file", ...)` 写入系统文件管理；若用户明确希望「存到相册/图库」，再调用 `save_to_gallery`（也可以两处都存，按用户意图选择）。
2. **清晰告知用户去哪里找文件**：
   - 每次写入成功后，务必把返回的 `fileManagerLocation`（即 **「文件管理 → 浏览 → 我的手机 → Download → com.shuwei.shellbridge/...」**）或「系统图库」清晰告知用户，避免用户只看到沙箱路径找不到文件。
3. **删除前二次确认**：
   - 调用 `delete_file`（尤其 `recursive: true` 删除目录）前，若用户未在当前轮明确点名待删路径，须先 `list_files` 核对并向用户确认。
