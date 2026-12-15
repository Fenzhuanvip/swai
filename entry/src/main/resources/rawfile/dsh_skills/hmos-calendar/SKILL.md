---
name: "hmos-calendar"
description: "HarmonyOS NEXT 原生系统日历与日程管理技能（基于 Calendar Kit）。通过统一网关 hmos_service(service=\"calendar\") 实现日历账户管理与日程的查询、创建、批量添加、修改、删除、重复日程展开与提醒设置。触发词：\"创建日程\"、\"添加日程\"、\"查日程\"、\"明天有什么安排\"、\"修改日程\"、\"删除日程\"、\"日历提醒\"。"
---

# HarmonyOS NEXT 系统日历与日程管理指南（Calendar Kit）

所有系统日历与日程管理操作统一通过原生网关工具 `hmos_service` 调用（底层直连 ArkTS `@kit.CalendarKit`）：
```json
{
  "service": "calendar",
  "action": "<action>",
  "params": { ... }
}
```
**严禁**为了创建或修改日程去启动系统日历 App 做模拟点击，除非需要查看其他应用创建的非本应用日程（见下方权限作用域说明）。

---

## 1. 支持的 Action 与参数契约

### A. 日历账户管理
1. **`list_calendars`**：查询全部可见日历账户（含默认日历与自建日历）。
   - `params`: `{}`
2. **`create_calendar`**：创建自定义日历账户（如工作、学习计划）。
   - `params`: `{ "name": "swai-work", "display_name": "工作计划", "calendar_type": "local", "enable_reminder": true, "color": "#0A59F7" }`
   - `calendar_type` 可选：`local`（默认）、`email`、`birthday`、`caldav`、`subscribed`。
3. **`update_calendar_config`**：修改日历提醒开关或颜色。
   - `params`: `{ "calendar_id": 2, "enable_reminder": true, "color": "#FF6B00" }`（也可用 `calendar_name`）。
4. **`delete_calendar`**：删除指定自定义日历账户（默认系统日历受保护禁止删除）。
   - `params`: `{ "calendar_id": 2 }` 或 `{ "calendar_name": "swai-work" }`

### B. 日程管理（CRUD）
5. **`query_events`**：查询日程（不传 `calendar_id` 时自动汇总所有可见日历）。
   - `params`:
     - `start_time` / `end_time`：推荐传带时区 ISO-8601（如 `"2026-12-04T00:00:00+08:00"`）、`"YYYY-MM-DD HH:mm"` 或毫秒时间戳；
     - `expand_recurring`：布尔值，默认 `true`（当同时指定 `start_time` 与 `end_time` 时优先调用 `queryEventInstances` 展开重复日程的每个实例）；
     - `title`：按标题关键词过滤；
     - `event_ids`：按日程 ID 数组过滤；
     - `calendar_id` / `calendar_name`：可选，限定单个日历。
6. **`add_event`**：创建单条日程并返回 `eventId`（默认写入系统默认日历并同步显示到系统日历 App）。
   - `params`:
     - `title`（必填）：日程标题；
     - `start_time`（必填）：开始时间（ISO-8601 或毫秒时间戳）；
     - `end_time`（可选）：结束时间，不填默认普通日程 +1 小时、全天日程 +24 小时；
     - `reminder_minutes`（强烈建议显式填写）：距开始前提前提醒分钟数数组，例如 `[15]`（提前 15 分钟）、`[0]`（准时提醒）、`[15, 60]`；**不传该字段则系统日历默认不提醒**；
     - `event_type`：`"normal"`（普通日程，默认）或 `"important"`（重要日/纪念日）；
     - `is_all_day`：是否全天日程（布尔值）；
     - `is_lunar`：是否农历日程（布尔值）；
     - `location`：地点字符串（如 `"3楼会议室A"`）或对象 `{ "location": "...", "longitude": 116.3, "latitude": 39.9 }`；
     - `description`：备注/议程详情；
     - `time_zone`：默认 `"Asia/Shanghai"`；
     - `attendees`：参会人数组 `[{ "name": "张三", "email": "zhangsan@example.com", "role": "participant" }]`；
     - `recurrence`：重复规则对象 `{ "frequency": "daily"|"weekly"|"monthly"|"yearly", "interval": 1, "count": 10, "expire": "2026-12-31T23:59:59+08:00", "days_of_week": [1, 3, 5] }`；
     - `calendar_id` / `calendar_name`：可选目标日历。
7. **`add_events`**：批量创建多条日程。
   - `params`: `{ "calendar_id"?: 1, "events": [ { "title": "...", "start_time": "...", ... }, ... ] }`
8. **`update_event`**：修改已有日程（ArkTS 侧自动执行「先读后合并」，未传入的字段保持原值不丢失）。
   - `params`: `{ "event_id": 101, "title"?: "...", "start_time"?: "...", "end_time"?: "...", "reminder_minutes"?: [30], ... }`
9. **`delete_event`**：删除单条或批量日程。
   - `params`: `{ "event_id": 101 }` 或 `{ "event_ids": [101, 102] }`
10. **`edit_event_ui`**：拉起系统日历原生新建界面并预填字段，交由用户可视化编辑确认。
   - `params`: 同 `add_event`。

---

## 2. 标准执行流程（SOP）

1. **准确换算相对时间**：
   - 用户说「明天下午 3 点」「下周一上午」「今晚 8 点半」时，务必先对照系统当前日期时间（东八区 `+08:00`）换算为精确的 ISO-8601 时间字符串（例如 `"2026-12-04T15:00:00+08:00"`），不要猜测年份或星期。
2. **创建日程前检查冲突与提醒**：
   - 创建会议/重要日程前，先调用 `query_events` 查看目标时间段是否已有冲突日程；若有冲突，如实提醒用户。
   - 只要用户提到「提醒我」或未明确说「不要提醒」，默认设置 `reminder_minutes: [15]`（若用户指定如「提前半小时」「到点提醒」，对应设为 `[30]` 或 `[0]`）。
   - 除非用户明确要求创建「生日/纪念日/重要日」，否则一律使用 `event_type: "normal"`。
3. **修改与删除先查 ID**：
   - 修改或删除日程前，先用 `query_events` 查出准确的 `event_id` 与日程标题/时间，核对无误后再操作。
4. **验证并简明回执**：
   - 创建/修改成功后，向用户清晰反馈：日程标题、本地起止时间、提醒设置、所属日历及 `eventId`。

---

## 3. 权限作用域与异常处理

- **首次调用动态授权**：首次操作会触发系统「允许 Swai 访问日历」弹窗；若返回 `201 (Permission denied)`，请引导用户在「系统设置 → 应用 → Swai → 权限 → 日历」中开启读写权限，或使用 `edit_event_ui` 跳转系统日历界面创建。
- **普通日历权限作用域（`READ_CALENDAR` / `WRITE_CALENDAR`）**：
  - Swai 创建的日程会自动同步显示在手机「系统日历」App 中并正常触发系统提醒；
  - 受 HarmonyOS 安全沙箱限制，普通权限下 `query_events` 仅返回 Swai 本身写入的日程（默认日历及自建日历），**无法直接读取用户在系统日历手动创建或其他三方 App 写入的日程**。若用户发现某条他手动建的日程未被查到，应清晰说明该权限边界（如需查看，可询问用户是否改用 `ui` 打开系统日历查看）。

---

## 4. 停手确认边界

- **删除操作必须二次确认**：执行 `delete_event`（尤其是批量 `event_ids` 删除）或 `delete_calendar` 前，若用户未在当前轮次明确列出待删具体日程，应先查询列出目标条目并向用户确认后再执行删除。
