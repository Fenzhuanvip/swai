---
name: "wechat-ui-automation"
description: "面向 HarmonyOS NEXT 原生微信（com.tencent.wechat）的 UI 自动化操作技能：处理分身弹窗选择打开方式、搜索联系人、查看会话摘要、切换 微信/通讯录/发现/我 页面、发送消息及严格的风控/资金停手边界。"
---

# 微信 (HarmonyOS NEXT) UI 自动化操作技能

## 入口
- 包名：`com.tencent.wechat`，入口 Ability：`EntryAbility`（主框架实测 `pagePath: pages/WechatAppPage`）。
- 启动命令：`ui(action="launch_app", bundle_name="com.tencent.wechat")`（默认 `clone_index=0` 自动处理「选择打开方式」主微信分身弹窗并返回首屏交互树）。
- 仅当用户明确要求“用微信1/小号/分身”时传 `clone_index=1`。

## 步骤
### 场景 A：切换底部主标签（微信 / 通讯录 / 发现 / 我）
1. 在 `pages/WechatAppPage` 上查看底部标签文本节点（`微信`、`通讯录`、`发现`、`我`），或查看顶部导航标题 `id="WeTopNavigationBarCenterTitle_..."` 判断当前所在标签页。
2. 调用 `ui(action="find_and_click", bundle_name="com.tencent.wechat", text="<目标标签名>")` 切换。

### 场景 B：搜索联系人 / 群聊并查看或发送消息
1. 若目标会话在当前列表不可见，先在树中查找顶部右上角搜索图标节点（`@ref` / `desc` / `id`）；若无文字标签，调用 `capture_screen` 看准放大镜图标坐标后 `click_point` 点击。
2. 调用 `ui(action="input_text", bundle_name="com.tencent.wechat", content="<联系人或群名>", clear_first=true)` 输入检索词。
3. 在返回的交互树中用 `@ref` 点击**列表结果项**（而非顶部输入框本身）；若列表文字缺失，改用 `ui(action="ocr", bundle_name="com.tencent.wechat")` 或 `capture_screen` 定位点击。
4. 进入会话后，先核对顶部导航栏标题确认为目标联系人/群名：
   - **只读汇总**：读取列表可见文本 / OCR 文字，必要时适度 `swipe(direction="down"|"up")` 翻看。
   - **发送消息（须在用户明确要求发给谁和发什么之后）**：若底部显示「按住 说话」，先用 `capture_screen` 确认左侧键盘切换图标后点击切换；再调用 `ui(action="input_text", bundle_name="com.tencent.wechat", content="<消息正文>", auto_send=false)`（已原生支持 `RichEditor`），确认草稿与发送授权无误后再点「发送」或传 `auto_send=true`。

### 场景 C：进入朋友圈或小程序
- 点击底部 `发现` → 点击 `朋友圈`；小程序入口优先通过顶部搜索框搜索进入。

## 容易出错的地方
- **只看文字会漏掉图标**：鸿蒙微信顶部搜索/加号/相机等图标多为无文本 `SymbolGlyph`/`Image`，若树节点无明确 `@ref`，直接调用 `capture_screen` 看图点击，绝不盲猜坐标。
- **搜索结果防误点输入框**：搜索词与结果联系人名字相同，务必选择列表项（`@ref` 或非输入框节点），避免点回顶部搜索框。
- **分身识别**：如遇「选择打开方式」弹窗，默认选第 1 个主微信（无角标），勿点带 `iconMark` 的分身项（除非用户明确要求）。

## 怎样算办成（核实证据）
- 切换页面：顶部标题 `WeTopNavigationBarCenterTitle_...`（或页面 `pagePath`）已变为目标名称。
- 发送消息：底部输入框已清空，且消息区最新可见文本或 `capture_screen` 中已出现本次发出的消息内容。
- 汇总/查询：陈述内容全部来自实际读取到的节点文本、OCR 或截图，不得臆测。

## 什么时候停下交给用户
- 任何**微信支付、发红包、转账、收款确认**页面；
- **首次向外部联系人/群发送重要、不可撤回或敏感内容前**（若用户仅要求“起草”或存在同名候选，必须停下确认）；
- 遇到登录扫码、滑块风控验证、账号安全提示、或密码/验证弹窗。
