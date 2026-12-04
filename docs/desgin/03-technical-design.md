# 鸿蒙端客户端技术架构设计（v1.0 初版）

本文档严格遵循根目录 [AGENTS.md](../../AGENTS.md) 中的 HarmonyOS / ArkTS 开发规范，并对齐主仓库 `taskReminder` 的云端协议（`SCHEMA_VERSION = "3.0.0"`，在线聊天 `v3.1.1+`）。

---

## 1. 总体分层架构

```mermaid
flowchart TB
    subgraph UI["表现层（ArkUI V2 @ComponentV2 + Navigation）"]
        Pages["主壳页 Index（Tabs + NavPathStack）"]
        Views["业务子页 NavDestination（今日 / 待办 / 便签 / 聊天 / 我的 / 登录）"]
        Comps["公共组件（TaskCard / StickyCard / SyncBadge / QuickAddSheet）"]
    end

    subgraph State["状态管理层（@ObservedV2 + AppStorageV2）"]
        AuthStore["AuthStore（登录态 / 用户信息 / 健康探测）"]
        SyncStore["SyncStore（同步状态码 / serverSeq / 变更版本号）"]
        TaskStore["TaskStore（待办 / 循环 / 提醒记录响应式列表）"]
        ChatStore["ChatStore（会话列表 / 内存消息缓存 / 未读数）"]
    end

    subgraph Services["领域服务层（纯 ArkTS，严格静态类型）"]
        HttpSvc["HttpClient（RCP Session + 401 单飞续期拦截）"]
        SyncEngine["SyncEngine（350ms 防抖分批 Push + 游标 Pull + LWW）"]
        SseSvc["SseClient（NetworkKit requestInStream + UTF-8 流式行解析）"]
        RemSvc["ReminderScheduler（NotificationKit + reminderAgentManager 配额对账）"]
        ChatSvc["ChatService（REST + event: chat 路由 + afterId 补拉）"]
        Pure["Pure Core（lww / normalize / time / recurrence / nlp / sseParser）"]
    end

    subgraph Data["数据与系统能力层"]
        RDB["ArkData RelationalStore（account_<userId>.db）"]
        Prefs["ArkData Preferences（deviceId / serverUrl / 主题 / 勿扰）"]
        Asset["Asset Store Kit（refreshToken 硬件级加密存储）"]
        NetConn["NetworkKit connection（网络切换监听）"]
    end

    UI --> State
    State --> Services
    Services --> Pure
    Services --> Data
```

---

## 2. 路由与状态管理设计（ArkUI V2）

### 2.1 状态管理原则
- 全仓新代码一律使用 **ArkUI V2**（`@ComponentV2`、`@ObservedV2`、`@Trace`、`@Local`、`@Param`、`@Event`、`@Provider`、`@Consumer`、`@Computed`），严禁混用 V1 装饰器。
- 全局单例 Store 通过 `AppStorageV2.connect(...)` 托管，只对真正驱动 UI 刷新的字段添加 `@Trace`。
- 列表渲染：待办、提醒记录、聊天消息流统一采用 `LazyForEach` + 自定义 `BasicDataSource<T>`，并绑定稳定业务 `id` 作为键值生成器。

### 2.2 `Navigation` + `NavPathStack` 路由规划
在 `pages/Index.ets` 中初始化唯一 `NavPathStack` 并通过 `@Provider('navPathStack')` 向下注入，全部二级页面均作为 `NavDestination` 注册：

| 路由名（`RouteName`） | 页面组件 | 入参 DTO | 说明 |
| :--- | :--- | :--- | :--- |
| `LoginPage` | `views/auth/LoginView.ets` | `LoginRouteParam` | 服务器配置、健康检查与登录（清栈进入） |
| `ForcePasswordPage` | `views/auth/ForcePasswordView.ets` | 无 | 首次登录强制改密 |
| `GlobalSearchPage` | `views/search/GlobalSearchView.ets` | 无 | 聚合搜索待办、循环与便签 |
| `TaskDetailPage` | `views/tasks/TaskDetailView.ets` | `{ taskId: string }` | 待办详情与全字段编辑 |
| `RecurringDetailPage` | `views/recurring/RecurringDetailView.ets` | `{ recurringId?: string }` | 循环提醒新建/编辑/临时提醒 |
| `StickyDetailPage` | `views/stickies/StickyDetailView.ets` | `{ taskId: string }` | 便签全屏阅读与编辑 |
| `ChatThreadPage` | `views/chat/ChatThreadView.ets` | `{ conversationId: string }` | 单聊/群聊/公共大厅对话页 |
| `ChatGroupPage` | `views/chat/ChatGroupView.ets` | `{ conversationId: string }` | 群信息、改名、成员增删与退群/解散 |
| `ChatContactsPage` | `views/chat/ChatContactsView.ets` | `{ mode: 'direct' \| 'group' }` | 通讯录选人发起私聊或建群 |
| `CalendarPage` | `views/more/CalendarView.ets` | 无 | 月/周日历视图 |
| `RecordsPage` | `views/more/RecordsView.ets` | 无 | 提醒历史记录与批量清理 |
| `StatsPage` | `views/more/StatsView.ets` | 无 | 数据统计与排行 |
| `CompletedPage` | `views/more/CompletedView.ets` | 无 | 已办事项归档 |
| `TrashPage` | `views/more/TrashView.ets` | 无 | 回收站恢复与永久删除 |
| `SettingsDetailPage` | `views/mine/SettingsDetailView.ets` | `{ section: string }` | 勿扰、通知代理、服务器与设备会话管理 |

---

## 3. 本地分层存储与数据库 schema 设计

### 3.1 存储职责隔离

| 组件 | 存储内容 | 安全与隔离约束 |
| :--- | :--- | :--- |
| **Asset Store Kit**（`@kit.AssetStoreKit`） | 当前账号 `refreshToken`（别名 `taskreminder_refresh_<userId>`） | `ACCESSIBILITY = DEVICE_FIRST_UNLOCKED`；`accessToken` 仅驻留内存，不落盘 |
| **ArkData `preferences`** | `deviceId`（`harmony-<uuid>`）、`serverUrl`、`activeUserId`、`themeMode`、勿扰起止时间、`chatNotificationEnabled`、`chatSoundEnabled` | 轻量本机配置，写入后 `flush()`，严禁写入密码或 Token |
| **ArkData `relationalStore`** | 按账号分库：`account_<userId>.db`（`SecurityLevel.S2` 或 `S3`） | 切换账号/登出时关闭旧库句柄；**严禁存入聊天消息表** |

### 3.2 `account_<userId>.db` 核心表结构（与 `SCHEMA_VERSION = "3.0.0"` 对齐）

1. **`tasks`（22 个同步列，与桌面端 1:1 映射）**：
   - 主键 `id TEXT PRIMARY KEY`
   - 核心业务列：`description`, `type`, `status`, `created_at`, `completed_at`, `reminder_time`, `updated_at`, `deleted_at`, `tags`, `priority`, `due_at`, `sort_order`, `project`, `urgent`
   - 便签相关列：`sticky_content`, `sticky_color`, `sticky_pos_x`, `sticky_pos_y`, `sticky_is_open`, `sticky_width`, `sticky_height`
   - **写入铁律**：本地编辑任务或便签只执行字段级 `UPDATE`；接收远端同步行时用 `SELECT` 检查存在性后做字段级 `UPDATE` 或 `INSERT`，**严禁盲目 `INSERT OR REPLACE`** 防止抹掉桌面端坐标/宽高/开关列或未来扩展列。
2. **`recurring_tasks`（25 个同步列）**：
   - `id`, `description`, `type`, `status`, `created_at`, `completed_at`, `interval_minutes`, `last_triggered`, `next_trigger`, `is_paused`, `start_time`, `end_time`, `updated_at`, `deleted_at`, `repeat_mode`, `schedule_time`, `schedule_weekday`, `schedule_day`, `cron_expression`, `schedule_weekdays`, `tags`, `ends_on`, `remaining_count`, `temp_trigger`, `temp_replaces`。
3. **`reminder_records`（9 个同步列）**：
   - `id`, `reminder_id`, `description`, `type`, `trigger_time`, `close_time`, `action`, `updated_at`, `deleted_at`。
4. **本地同步辅助表（不参与云端上传）**：
   - `sync_meta(key TEXT PRIMARY KEY, value TEXT NOT NULL)`：保存 `server_seq`、`last_sync_at`、`schema_version`、`last_pull_at`。
   - `sync_pending(table_name TEXT NOT NULL, row_id TEXT NOT NULL, updated_at TEXT NOT NULL, PRIMARY KEY (table_name, row_id))`：记录本机待推送的脏行队列，推送成功后按事务移除。
   - `reminder_agent_map(item_key TEXT PRIMARY KEY, system_reminder_id INTEGER NOT NULL, trigger_at TEXT NOT NULL)`：维护业务条目（`task:<id>` / `recurring:<id>`）到系统代理提醒 ID 的映射，供增量对账撤销使用。

---

## 4. 网络通信、同步引擎与 SSE 实现方案

### 4.1 REST 客户端（`@kit.RemoteCommunicationKit`）
- 封装单一 `ApiClient` 持有 `rcp.Session`：
  - 统一拼接 `serverUrl + '/api/v1'`，自动注入 `Authorization: Bearer <accessToken>`。
  - **401 单飞（Single-Flight）续期机制**：并发请求同时收到 `401` 时，仅发起一次 `POST /api/v1/auth/refresh`，其余请求复用同一个 `Promise<string>` 等待新令牌并自动重试一次；若续期仍失败（401 / 会话吊销），清空凭据并广播 `auth_required` 事件。
  - 超时分层：常规接口 30s，同步 Push/Pull 接口 60s。
- **明文 HTTP 适配**：在 `entry/src/main/resources/base/profile/network_config.json` 配置 `network-security-config`，兼容团队自建内网/IP `http://` 服务，并在登录与设置页提示安全风险。

### 4.2 双向同步引擎（`SyncEngine`）
- **写穿防抖推送（Push）**：本地任意业务表变更提交事务时同步写入 `sync_pending`，启动 350ms 防抖计时器；触发时按 **单批 ≤ 200 行且估算 JSON ≤ 1 MB** 分批调用 `POST /api/v1/sync/push`（对齐 `SyncChangeSet::split_into_batches`）。若服务端返回 `serverWins`，立即用服务端胜出行按 LWW 覆盖本地。
- **游标增量拉取（Pull）**：循环调用 `GET /api/v1/sync/pull?since=<serverSeq>&limit=500`，在单事务内按 LWW 规则（`effectiveCompareTime = max(updated_at, deleted_at) ?? fallback`，仅严格大于 `incoming > existing` 时覆盖）落库并过滤无实质变化行（防推送回声），待 `hasMore === false` 后原子推进 `serverSeq`。
- **耗时隔离**：全量首次拉取（如数千条历史记录）的 JSON 解析与 LWW 预计算可放入 `@kit.ArkTS` `taskpool`（顶层 `@Concurrent` 纯函数），避免阻塞 UI 主线程。

### 4.3 SSE 实时事件流（`@kit.NetworkKit`）
- 使用 `http.createHttp().requestInStream(url, options)` 订阅 `GET /api/v1/sync/events`（携带 `Authorization` 与 `Accept: text/event-stream`）。
- **UTF-8 流式分块解码器（`SseLineDecoder`）**：
  - 维护持久化 `util.TextDecoder.create('utf-8')` 实例并传入 `{ stream: true }`，结合残留行缓冲按 `\n` 切分，彻底规避多字节中文字符跨 TCP 分片被截断乱码的问题。
  - 解析 `event:` 与 `data:`：
    - 默认同步事件（`SyncEventPayload`）：若 `deviceId !== 本机 deviceId && serverSeq > 本地游标`，触发增量 Pull。
    - `event: chat`（`ChatEventPayload`）：分发至 `ChatService` 处理 `message_created`、`message_recalled`、`conversation_updated`、`conversation_read`、`presence_changed`。
- **前后台与断网生命周期**：
  - `EntryAbility.onBackground()`：标记进入后台状态，容忍或主动释放 SSE 连接（调用 `httpRequest.destroy()`）。
  - `EntryAbility.onForeground()` 与 `connection.createNetConnection()` 网络可用回调：立即以 **指数退避（1s → 2s → 4s → … → 上限 30s）+ ±20% 随机抖动** 重连 SSE，并立刻执行一次 `syncPull()` 与当前活跃聊天会话的 `afterId` 增量补拉。

---

## 5. 提醒调度与通知机制（HarmonyOS 专项）

### 5.1 权限与受控能力前置
在 `entry/src/main/module.json5` 声明：
- `ohos.permission.INTERNET`
- `ohos.permission.GET_NETWORK_INFO`
- `ohos.permission.PUBLISH_AGENT_REMINDER`（需同步在华为开发者中心 AGC 为 `top.ylfty.taskreminder` 申请并获批**「代理提醒」开放能力**）

### 5.2 配额滚动对账算法（`ReminderScheduler`）
系统对单应用有效代理提醒有数量上限（超限返回 `1700002`），因此采用**滚动窗口对账策略**：
1. 设定窗口上限 `MAX_AGENT_SLOTS = 25`。
2. 收集本地未完成、未删除、未来时间点（含 7 天内错过待补发提醒只在前台提示、不注册过去时间的代理提醒）的待办与未暂停循环提醒（优先取 `tempTrigger`，否则取 `nextTrigger`；不认识的 `repeatMode` 跳过不调度）。
3. 结合勿扰时段规则，按触发时间升序截取前 25 条目标计划。
4. 对比 `reminder_agent_map`：
   - 不在目标计划中或触发时间已变化的条目 → `reminderAgentManager.cancelReminder(sysId)`。
   - 新增或变更后的条目 → 构造 `ReminderRequestCalendar` 调用 `reminderAgentManager.publishReminder(req)`（先检查 `notificationManager.isNotificationEnabled()`，未授权时记录降级状态，不重复抛 `1700001`）。
5. 触发时机：冷启动、切前台、本地增删改待办/循环、远端同步 Pull 有实际变更、修改勿扰设置。

---

## 6. 关键边界校验与单元测试规划（Hypium）

所有跨端一致性纯逻辑必须剥离系统 Context 依赖，置于 `entry/src/main/ets/common/` 与 `entry/src/main/ets/services/sync/`，并在 `entry/src/test/` 下编写对应的 `.test.ets` 单元测试（经 `hvigorw test` 本地直接执行）：

| 纯逻辑模块 | 单元测试文件 | 必须覆盖的边界用例 |
| :--- | :--- | :--- |
| `common/time.ets` | `Time.test.ets` | 业务本地时间 `YYYY-MM-DDTHH:MM[:SS[.fff]]` 解析格式化；聊天 UTC RFC 3339 转本地时区；测试时间桩注入 |
| `common/normalize.ets` | `Normalize.test.ets` | `normalizeTags`（10 个上限 / 24 字符 / `#` 与逗号过滤 / 大小写去重）、`normalizeProject`（32 字符 / `@`）、`normalizePriority`（0..=3）、`resolveStickyColor`（空串与未知值映射绿色） |
| `models/kinds.ets` | `Kinds.test.ets` | 未知枚举字符串（如 `BIWEEKLY`、`ARCHIVED`）反序列化与序列化原样保留不丢值 |
| `services/sync/lww.ets` | `Lww.test.ets` | `max(updated_at, deleted_at)` 回退 `created_at/trigger_time`；严格大于胜出；相等保留已有；`EXPIRED_TOMBSTONE_TIME` 永久删除裁决 |
| `services/sync/batch.ets` | `SyncBatch.test.ets` | 单批 200 行 / 1 MB 拆分；单条超大便签不被丢弃 |
| `services/sync/sseParser.ets` | `SseParser.test.ets` | 中文 UTF-8 多字节跨块截断拼接；多行 `data:` 与 `event: chat` 正确路由；心跳空行忽略 |
| `common/recurrence.ets` | `Recurrence.test.ets` | 8 种模式下次触发计算；每周位掩码与 `scheduleWeekday` 同步；结束条件与临时提醒替代逻辑 |
| `common/chatFormat.ets` | `ChatFormat.test.ets` | 消息正文规范化（保缩进、去首尾空行、4000 字限制）；链接分段解析仅放行 `http(s)` 拒绝 `javascript:` |

---

## 7. 首批代码落地顺序建议（MVP 开发拆解）

1. **基础底座**：配置 `module.json5` 权限与 `network_config.json`；初始化深浅双套 `color.json`；替换模板 `Index.ets` 为 `@ComponentV2` 壳页与 `Navigation`。
2. **纯函数与模型层**：落地 `common/` 与 `models/`（含 DTO、枚举、LWW、分批、SSE 解码）并跑通首批 Hypium 本地单测。
3. **存储与认证层**：实现 `AssetStore` 凭据封装、`Preferences` 本机配置、`RdbManager` 按账号建表与迁移；实现 `ApiClient` 与 `LoginView`（打通真实云端登录与健康检查）。
4. **同步引擎与主视图**：打通增量 Pull / 防抖 Push / SSE 实时通知；按 Stitch 视觉稿依次实现「今日」「待办 + 快速添加」「便签」「我的」。
5. **代理提醒与联调验收**：接入 `NotificationKit` + `reminderAgentManager` 滚动对账，完成浅色/深色主题、避让区、弱网离线与 Windows 桌面端双向同步联调。
