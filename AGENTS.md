# 仓库指南（HarmonyOS 版）

本仓库为「轻醒 · 任务提醒」的 HarmonyOS 客户端（包名 `top.ylfty.taskreminder`），面向团队内部分发，对接自托管云端服务（主仓库 `taskReminder`），实现鸿蒙端与桌面端（Windows）的数据实时同步、提醒触达与在线聊天。

> 官方技术文档基准：华为开发者联盟文档中心 <https://developer.huawei.com/consumer/cn/doc/doccenter>（开发或查阅 API 行为、权限受控说明及新特性时，一律以该文档中心为准）。

---

## 1. 工程信息与模块组织

### 1.1 当前工程基线
- **运行系统与模型**：HarmonyOS Stage 模型（`apiType: "stageMode"`，`runtimeOS: "HarmonyOS"`）。
- **SDK 与工具链版本**：`build-profile.json5` / `oh-package.json5` / `hvigor-config.json5` 当前为 `26.0.1`（HarmonyOS SDK 26.x 采用 SemVer 字符串格式）。
  - 须严格满足：`compatibleSdkVersion <= targetSdkVersion <= compileSdkVersion`。
  - 如需兼容更低版本鸿蒙真机（如 `6.0.0(20)` 等），下调 `compatibleSdkVersion` 后，调用更高版本新增 API 时必须使用运行时能力检测（如 `deviceInfo.apiAvailable()` 或 `canIUse()`）兜底。
- **应用标识（不可随意修改）**：
  - `bundleName`：`top.ylfty.taskreminder`（`AppScope/app.json5`）
  - 应用名称：轻醒 · 任务提醒（桌面图标简称：轻醒）
  - `entry` 模块设备类型当前为 `["phone"]`（后续扩展折叠屏 / 平板时再补充 `tablet` 并补齐响应式断点适配）。
- **编译严格模式**：`build-profile.json5` 已启用 `caseSensitiveCheck: true` 与 `useNormalizedOHMUrl: true`，导入路径严格区分大小写，禁止混用旧版非规范 OHMUrl。

### 1.2 推荐目录结构（`entry/src/main/ets/`）
随着业务落地，代码统一按分层组织，避免把网络、数据库与 UI 逻辑堆在页面文件中：

```text
entry/src/main/
├── ets/
│   ├── entryability/          # EntryAbility（窗口创建、主题模式、冷热启动参数、前后台生命周期）
│   ├── entrybackupability/    # EntryBackupAbility（应用备份恢复入口）
│   ├── common/                # 常量、时间工具、规范化纯函数、日志封装（hilog）、错误处理
│   ├── models/                # 领域模型、强类型枚举（含未知值保留）、DTO 与 @ObservedV2 状态类
│   ├── data/
│   │   ├── rdb/               # ArkData RelationalStore 建表、迁移与 DAO（按账号隔离）
│   │   ├── prefs/             # ArkData Preferences 本机非敏感配置
│   │   └── secret/            # Asset Store Kit 敏感凭据（Refresh Token）
│   ├── services/
│   │   ├── http/              # 网络客户端（RCP / NetworkKit）、401 自动续期拦截
│   │   ├── auth/              # 登录、续期、登出、个人资料与密码
│   │   ├── sync/              # LWW 冲突裁决、增量 Pull/Push、SSE 事件流监听与断线补拉
│   │   ├── reminder/          # 本地提醒调度、NotificationKit 与 BackgroundTasksKit 代理提醒
│   │   └── chat/              # 在线聊天 REST 与 SSE 事件处理（纯云端，不入同步库）
│   ├── stores/                # AppStorageV2 / PersistenceV2 全局与模块级状态容器
│   ├── pages/                 # 主壳页（Index，承载 Navigation 根容器与底部 Tabs）
│   ├── views/                 # 业务子页（NavDestination：今日、待办、循环、便签、聊天、设置等）
│   └── components/            # 可复用 UI 组件（@ComponentV2）
├── resources/
│   ├── base/
│   │   ├── element/           # color.json（浅色默认令牌）、string.json、float.json
│   │   ├── media/             # 图标与图片资源
│   │   └── profile/           # main_pages.json、backup_config.json、network_config.json
│   └── dark/
│       └── element/           # color.json（深色主题令牌，与 base 同名 1:1 对齐）
└── module.json5               # Ability、权限声明与路由元数据
```

---

## 2. 构建、检查与测试命令

> 本地开发使用 DevEco Studio；命令行构建与 CI 使用 `hvigorw`、`ohpm`、`codelinter` 与 `hdc`（通常位于 DevEco Studio 安装目录的 `tools/` 与 `plugins/codelinter/` 下，配置 `PATH` 后可直接在仓库根目录执行）。

- **安装依赖**：`ohpm install`
- **清理构建**：`hvigorw clean --no-daemon`
- **编译调试 HAP**：`hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon`
- **编译发布包（内部分发 HAP / APP）**：
  - `hvigorw assembleHap --mode module -p product=default -p buildMode=release --no-daemon`
  - `hvigorw assembleApp --mode project -p product=default -p buildMode=release --no-daemon`
- **静态代码检查（Code Linter）**：
  - 全量检查：`codelinter -c code-linter.json5`
  - 增量检查（提交前推荐）：`codelinter -c code-linter.json5 --incremental`
- **单元测试（Hypium：`@ohos/hypium` + `@ohos/hamock`）**：
  - 本地单元测试（纯逻辑，无需真机，位于 `entry/src/test/*.test.ets`）：`hvigorw test`
  - 设备端测试（涉及 RDB / UI / 系统 Kit，位于 `entry/src/ohosTest/ets/test/*.test.ets`）：`hvigorw onDeviceTest -p module=entry -p coverage=true`
  - 测试文件**必须**以 `.test.ets` 结尾，并在对应 `List.test.ets` 中注册。

---

## 3. HarmonyOS / ArkTS 开发规范与最佳实践

### 3.1 ArkTS 严格静态类型约束
ArkTS 为面向 ArkCompiler AOT 优化的严格静态类型语言，**禁止沿用宽松的 TypeScript 习惯**：
- **禁止 `any` 与 `unknown`**（`arkts-no-any-unknown`）：所有变量、参数、返回值必须有明确类型；通用容器或错误对象使用具体接口、`Object` 或 `BusinessError`。
- **禁止无类型对象字面量**（`arkts-no-untyped-obj-literals`）：所有对象字面量（包括嵌套子对象）必须对应已声明的 `interface` 或 `class`；禁止匿名内联对象类型（如 `profile: { age: number }`）。
- **禁止动态属性与反射式操作**：避免 `for..in`、`delete`、动态下标访问普通对象属性（键值映射一律使用 `Map<K, V>` 或 `Record<string, T>`）。
- **JSON 反序列化显式校验**：`JSON.parse` 结果须转换为明确的 DTO 接口，并对可选字段、空值与枚举未知值做安全解析，禁止未经校验直接假定字段非空。
- **安全规范**：严格遵守 `code-linter.json5` 中的 `@security/*` 与 `@performance/recommended` 规则，禁止使用不安全的哈希/加密算法（如 MD5/SHA-1/弱 AES 模式）；加密与摘要统一使用 `@kit.CryptoArchitectureKit` 的安全算法。

### 3.2 ArkUI 状态管理（统一使用 V2）
新页面与业务组件**统一采用 ArkUI 状态管理 V2**（官方推荐演进方向，支持属性级精准观测与深度观察）：
- **核心装饰器**：
  - 组件：`@ComponentV2`
  - 数据模型：`@ObservedV2` + `@Trace`（仅对驱动 UI 渲染的属性加 `@Trace`，避免过度观测）
  - 内部状态：`@Local`
  - 父子通信：`@Param`（只读入参，必传配合 `@Require`）+ `@Event`（子向父回调），坚持单向数据流
  - 跨层级共享：`@Provider` / `@Consumer`
  - 派生状态：`@Computed`、`@Monitor`
  - 进程级 / 持久化状态：`AppStorageV2.connect(...)` 与 `PersistenceV2.globalConnect(...)`（仅 `@Trace` 属性变化触发落盘）。
- **严禁混用 V1 与 V2**：同一组件树与状态链路中禁止混用 `@State`/`@Prop`/`@Link`/`@Observed`（V1）与 `@ComponentV2`/`@ObservedV2`/`@Local`/`@Param`（V2）。（脚手架生成的 `entry/src/main/ets/pages/Index.ets` 为 V1 占位模板，开始业务开发时直接切换为 `@ComponentV2`。）
- **数组与列表刷新**：修改数组内容或整体替换后，确保通过新引用或被 `@Trace` 观测的数组方法更新；长列表使用 `LazyForEach`（配合 `IDataSource`）+ 稳定唯一键，避免 `ForEach` 渲染大量条目卡顿。

### 3.3 路由导航与 UIContext
- **使用 `Navigation` + `NavPathStack` + `NavDestination`**：禁止使用已演进淘汰的 `@ohos.router` 做页面跳转。
- **路由栈唯一性**：每个 `Navigation` 容器绑定独立的 `NavPathStack` 实例，可通过根组件 `@Provider` / 子页 `@Consumer` 共享，或由路由管理服务封装跳转与参数传递。
- **禁止使用已废弃的全局 `getContext(this)`**（API 18 起废弃）：在组件内统一通过 `this.getUIContext().getHostContext()` 获取上下文并判空后断言为 `common.UIAbilityContext`；在 Ability 生命周期内直接使用 `this.context` 或注入的 `ApplicationContext`。
- **日志规范**：统一使用 `@kit.PerformanceAnalysisKit` 的 `hilog`（按模块定义固定 `DOMAIN` 与 `TAG`），禁止在生产代码残留 `console.log`；敏感数据（密码、Token、完整聊天内容）一律用 `%{private}s` 或脱敏输出，禁止明文打印。

### 3.4 并发与性能
- **Actor 并发模型**：UI 主线程严禁执行耗时 I/O、大批量同步 JSON 解析或大量数据库循环写入。
- **TaskPool**：耗时计算（如全量同步数据转换、大量记录过滤）使用 `@kit.ArkTS` 的 `taskpool` + 顶层 `@Concurrent` 函数（单次任务应 < 3 分钟）。
- **Sendable**：跨线程高频传递的大对象可声明 `@Sendable` class 减少拷贝开销，并发读写配合 `ArkTSUtils.locks.AsyncLock` 保护。

### 3.5 深浅色主题、设计令牌与沉浸式适配
- **视觉体系对齐桌面端**：颜色体系与 `taskReminder` 主仓库保持一致的品牌识别（主色 `#5282FF`、成功 `#2CC97E`、警告 `#F5A623`、危险/加急 `#F05A5E`、深色背景 `#0E1422`/`#151E30`、浅色模式配套高对比度表面色与文字层级）。
- **双资源目录驱动**：
  - 浅色默认值定义在 `entry/src/main/resources/base/element/color.json`，深色值同名定义在 `entry/src/main/resources/dark/element/color.json`。
  - UI 中一律引用 `$r('app.color.xxx')` 或系统分层参数 `$r('sys.color.xxx')`，**禁止在 `.ets` 中硬编码色值**，禁止用 `if (isDark)` 手动拼色。
  - 主题切换通过 `ApplicationContext.setColorMode(ConfigurationConstant.ColorMode.*)` 控制（默认 `COLOR_MODE_NOT_SET` 跟随系统，支持手动切浅色/深色）。
- **沉浸式与安全避让区**：
  - 背景色/底图容器使用 `.expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])`（扩展安全区的组件不设固定像素宽高，使用百分比）。
  - 顶部标题栏、底部导航栏与输入框通过窗口避让区（`window.getWindowAvoidArea` 监听 `TYPE_SYSTEM` / `TYPE_NAVIGATION_INDICATOR` / `TYPE_KEYBOARD`）或 `safeAreaPadding` 避让，防止内容被状态栏、挖孔区、底部小白条或软键盘遮挡。

### 3.6 ArkUI 组件避坑约束
- **`bindSheet` 半模态关闭按钮防重叠（高频踩坑）**：
  - `bindSheet` 默认 `showClose: true`，系统会在半模态右上角悬浮绘制圆形 `×` 关闭按钮。
  - 若 Sheet 内容顶部自行实现了操作栏/右侧按钮（如「完成」「保存」「取消」「关闭」等），**必须在 `SheetOptions` 中显式设置 `showClose: false`**，禁止让自绘按钮与系统 `×` 重叠。
  - 若保留系统自带 `×` 按钮（`showClose` 未设为 `false`），则**严禁**在顶部右侧放置任何文字或按钮，且标题行必须预留右侧避让内边距（如 `.padding({ right: 44 })`）。
- **单色 SVG 图标 `.fillColor()` 着色约束**：
  - HarmonyOS `Image` 组件的 `.fillColor(...)` 仅对 SVG 的 `fill` 路径生效，**不会**改变 `stroke` 描边颜色。需要随主题或背景动态变色的 SVG 图标必须使用纯 `fill` 路径（如 `fill="#000000"` 配合 `fill-rule="evenodd"`），禁止使用 `fill="none" stroke="..."`。

---

## 4. 存储安全、网络通信与后台提醒机制

### 4.1 本地分层存储与凭据隔离
| 数据类别 | 推荐组件 | 约束说明 |
| :--- | :--- | :--- |
| 敏感凭据（`refreshToken` 等） | **Asset Store Kit**（`@kit.AssetStoreKit`） | 系统硬件级加密存储；`ACCESSIBILITY` 推荐 `DEVICE_FIRST_UNLOCKED`；**严禁**将 `refreshToken` 明文存入 `Preferences` 或 SQLite。`accessToken` 仅存内存。 |
| 业务同步数据（待办、循环提醒、提醒记录、同步游标与待推队列） | **ArkData `relationalStore`**（`@kit.ArkData`） | 按账号分库隔离（如 `account_<userId>.db`），设置合适的 `SecurityLevel`（如 `S2`/`S3`）；切换账号或登出时切换/关闭活动库句柄，防止跨账号串号。 |
| 本机非敏感配置（服务器地址、设备 ID、主题、通知偏好） | **ArkData `preferences`**（`@kit.ArkData`） | 轻量级 KV 存储，写入后及时 `flush()`；不存放大列表或敏感令牌。 |

- **备份能力注意**：`entry/src/main/resources/base/profile/backup_config.json` 当前开启 `allowToBackupRestore: true`；敏感凭据留在 Asset Store 不随普通文件泄露，后续如涉及本地数据库迁移须评估是否需自定义 `EntryBackupAbility` 或排除临时缓存目录。

### 4.2 网络通信、SSE 与网络安全配置
- **权限声明**：在 `entry/src/main/module.json5` 的 `requestPermissions` 中声明 `ohos.permission.INTERNET` 与 `ohos.permission.GET_NETWORK_INFO`。
- **常规 REST 请求**：优先使用 **Remote Communication Kit**（`@kit.RemoteCommunicationKit` 的 `rcp.createSession()`，内置连接池与拦截器）统一封装 BaseURL、`Authorization: Bearer <accessToken>` 注入、401 单飞（Single-Flight）自动续期重试与统一 `ApiErrorBody` 解析；也可使用 `@kit.NetworkKit` 的 `http` 模块。
- **SSE 实时事件流（`/api/v1/sync/events`）**：
  - 使用 `@kit.NetworkKit` 的 `http.createHttp().requestInStream(...)` 订阅 `dataReceive` / `dataEnd` 事件。
  - **UTF-8 分块安全解码**：网络分片可能截断多字节中文字符，必须保留字节缓冲或使用 `util.TextDecoder.create('utf-8')` 的流式解码能力按行切分，正确解析 `event:` 与 `data:` 字段，断开时必须调用 `httpRequest.destroy()` 释放连接。
- **明文 HTTP 策略（`network_config.json`）**：
  - 自托管服务端可能以 `http://`（内网或自定义端口）部署；HarmonyOS 网络框架默认或按配置限制明文 HTTP（拦截错误码如 `1007900201`）。
  - 需在 `entry/src/main/resources/base/profile/network_config.json` 明确配置 `network-security-config`（生产优先 HTTPS，内网/自建 HTTP 场景按需配置 `cleartextTrafficPermitted`，并做好界面明文传输提示）。

### 4.3 后台冻结、长连接与提醒触达
- **切后台断连是系统常态**：HarmonyOS 会在应用退至后台短时间（数十秒内）挂起进程并冻结网络，SSE 长连接必然断开。
  - **禁止滥用长时任务保活**：不得为闲置 SSE 违规申请 `ohos.permission.KEEP_BACKGROUND_RUNNING`。
  - **正确策略**：切后台主动释放或容忍 SSE 断开；在 `UIAbility.onForeground()` 及网络状态恢复回调（`connection.createNetConnection`）时，以**指数退避 + 随机抖动**重连 SSE，并立刻执行一次增量 `GET /api/v1/sync/pull` 与聊天 `afterId` 补拉，确保零漏数据。
- **本地通知（Notification Kit：`@kit.NotificationKit`）**：
  - 发送任何通知或发布代理提醒前，必须先通过 `notificationManager.isNotificationEnabled()` / `notificationManager.requestEnableNotification(context)` 获取用户通知授权。
  - 前台新聊天消息与提醒事件应按用户免打扰/勿扰设置决定是否发本地通知与提示音。
- **后台定时提醒（Background Tasks Kit：`@kit.BackgroundTasksKit` 的 `reminderAgentManager`）**：
  - 应用被冻结或杀进程后仍需准时提醒待办与循环提醒，应使用系统**代理提醒**（`REMINDER_TYPE_CALENDAR` / `REMINDER_TYPE_ALARM` / `REMINDER_TYPE_TIMER`）。
  - **受控能力前置要求**：
    1. `module.json5` 声明 `ohos.permission.PUBLISH_AGENT_REMINDER`；
    2. 必须在华为开发者中心（AGC）为 `top.ylfty.taskreminder` 申请并获批**“代理提醒”开放能力**，否则发布接口会被系统受控拦截；
    3. 先取得 Notification Kit 通知授权（否则报 `1700001`）。
  - **配额滚动调度**：系统对单应用生效中的代理提醒总数有上限（超限报 `1700002`）。客户端应维护本地提醒调度窗口——仅向系统注册未来最近 N 条待触发提醒（例如按时间排序取前 20~30 条），每次打开应用、编辑任务或同步完成时做全量对账（撤销已取消/已完成的代理提醒，补齐新进入窗口的提醒）。
- **离线聊天推送（演进预留）**：若未来需要在应用被完全杀掉后实时收到聊天推送，需接入华为 **Push Kit**（`@kit.PushKit`）并在 `taskReminder` 服务端补充厂商推送通道。

---

## 5. 与云端服务（`taskReminder`）的协议与业务一致性约束

鸿蒙端与桌面端（Windows）共用同一套自托管云端后端（协议基线见 `taskReminder/crates/core/src/` 与 `taskReminder/server/src/routes/`）。所有实现**必须严格遵守以下跨端契约**，避免污染桌面端或服务端数据：

### 5.1 认证、设备标识与健康检查
- **API 前缀**：`/api/v1`（服务端地址允许用户配置，规范化去掉末尾 `/` 并校验 `http://` / `https://` 前缀）。
- **设备标识**：登录 `POST /api/v1/auth/login` 提交的 `deviceId` **必须使用 `harmony-` 前缀**（如 `harmony-<uuid>`，首次安装生成并持久化在 `Preferences`），`deviceName` 填写可读设备名称（如品牌 + 型号）。
- **健康检查与特性探测**：启动或切换服务器时调用 `GET /api/v1/health`，读取 `schemaVersion`（当前 `"3.0.0"`）、`chatEnabled`（缺省按 `false` 处理，控制聊天入口显隐）与 `syncFeatures`（v3.2.0 声明 `["task.reminderOffsets", "recurring.repeatOptions"]`，旧服务端缺省视为空，控制扩展循环规则、提前提醒与多次提醒的可用性）。
- **令牌续期**：`POST /api/v1/auth/refresh` 使用 `refreshToken` 换取新令牌；若返回 401/会话失效，清理本地凭据并进入登录态拦截（`auth_required`）。
- **严禁内嵌管理后台**：与桌面端一致，鸿蒙客户端**不得出现任何指向 Web 管理后台（`admin-web`）的入口、链接或地址**。

### 5.2 同步表结构、LWW 冲突裁决与墓碑规则
- **三张业务同步表**（JSON 字段均为 `camelCase`，与 `SCHEMA_VERSION = "3.0.0"` 及服务端 v3.2.0 扩展列对齐）：
  - `tasks`（23 个同步列，含 v3.2.0 三态扩展列 `reminderOffsets`；`type` 对应任务类型；便签桌面坐标/宽高/开关列在移动端不可展示时须**原样保留回传**，不得置零覆盖桌面端布局）。
  - `recurring_tasks`（26 个同步列，含 v3.2.0 三态扩展列 `repeatOptions`）。
  - `reminder_records`（9 个同步列）。
- **增量同步协议**：
  - 拉取：`GET /api/v1/sync/pull?since=<serverSeq>&limit=500`，循环拉取直到 `hasMore === false` 再推进本地游标 `serverSeq`。
  - 推送：`POST /api/v1/sync/push`（写穿防抖约 350ms；分批上限单批 200 行或估算 1 MB JSON），服务端返回 `serverWins` 时须用服务端胜出行覆盖本地。
  - SSE 监听：`GET /api/v1/sync/events`（需鉴权），收到业务同步事件后若 `deviceId !== 本机 deviceId` 且 `serverSeq > 本地游标`，触发增量 Pull。
- **LWW 冲突裁决规则（与 `crates/core/src/lww.rs` 完全一致）**：
  - 单行有效比较时间 = `max(updated_at, deleted_at)`；均为空或无效时回退 `created_at`（`reminder_records` 回退 `trigger_time`）。
  - 仅当 `incoming > existing`（严格大于）时覆盖；时间戳相等时保留已有数据，避免无意义覆盖与推送回声。
- **墓碑与删除规则**：
  - 业务删除一律软删除：写入 `deleted_at` 与 `updated_at`，**禁止直接物理 `DELETE`**。
  - 回收站“永久删除”：将 `deleted_at` 设为 `"1970-01-01T00:00:00"`（`EXPIRED_TOMBSTONE_TIME`）并刷新 `updated_at`，推送至云端后由清理任务按保留期（云端同步模式 60 天）物理清理。
- **前向兼容铁律**：
  - 强类型字符串枚举（`TaskStatus`、`TaskType`、`RepeatMode`、`ReminderKind`、`ReminderAction` 及聊天枚举）遇到本版本**不认识的值必须原样保留**，不可回退成默认值写回云端；不认识的循环模式本机只展示、不调度、不改写。
  - 更新本地 SQLite 同步行时，禁止盲目使用 `INSERT OR REPLACE` 抹掉未识别列或桌面端专用同步列（如 `sticky_pos_x/y/width/height/is_open`），应采用字段级 `UPDATE` 或先读后合并写入。

### 5.3 时间格式与字段规范化（与桌面端 1:1 对齐）
- **时间格式区分（高危踩坑点）**：
  - **待办、循环提醒、提醒记录**：使用本地业务时间字符串 `YYYY-MM-DDTHH:MM:SS`（不含时区后缀，解析兼容 `YYYY-MM-DDTHH:MM` 与带毫秒格式）。全仓统一通过 `common/time` 工具获取当前时间，便于单测固定时间。
  - **在线聊天消息与会话时间**：服务端一律返回 **UTC RFC 3339** 时间戳，前端展示时转换为本地时区。
- **业务字段规范化**（对齐 `crates/core/src/models.rs`）：
  - **标签（`tags`）**：最多 10 个，单个最多 24 字符；去首尾空白、去前导 `#`/`＃`、剔除中英文逗号与控制字符，按大小写不敏感去重；同步行中以英文逗号 `,` 拼接存储。
  - **项目（`project`）**：最多 32 字符；去首尾空白、去前导 `@`/`＠` 与控制字符。
  - **优先级（`priority`）**：整数钳位在 `0..=3`（0 无、1 低、2 中、3 高）。
  - **便签颜色（`stickyColor`）**：合法值为 `""`（默认，展示为绿色规则同桌面端）或 `"yellow" | "blue" | "green" | "pink" | "purple" | "gray"`；不认识的值原样保留、按默认色展示。
  - **每周循环位掩码**：`scheduleWeekdays` 按 `周一 = bit0 (1)` … `周日 = bit6 (64)` 编码，写入时同步填写 `scheduleWeekday`（其中最早一天）以兼容旧端。
  - **截止时间与提醒时间**：调度看 `reminderTime`，展示与排序优先 `dueAt`（`dueAt ?? reminderTime`）。

### 5.4 在线聊天约束（对齐 v3.1.1）
- **纯云端存储**：聊天会话与消息只存云端 MySQL，**绝不写入业务同步表**，不参与 LWW 同步，与 `SCHEMA_VERSION` 无关。
- **接口与实时事件**：
  - REST 路由：`/chat/contacts`、`/chat/conversations`（含 `/direct`、`/group`、`/{id}`、`/{id}/members`、`/{id}/messages`、`/{id}/read`、`/messages/{msgId}/recall`）。
  - SSE 复用 `/api/v1/sync/events`，聊天使用独立事件名 `event: chat`，载荷按 `type` 区分：`message_created`、`message_recalled`、`conversation_updated`、`conversation_read`、`presence_changed`。
- **关键规则**：
  - 内置公共大厅固定 ID 为 `"public-lobby"`。
  - 发消息生成唯一 `clientMsgId`（≤ 64 字符）保证弱网重试幂等；单条消息 ≤ 4000 字符（保留行首缩进，去首尾空行与行尾空白）；群名 ≤ 40 字符；撤回时限 120 秒。
  - 断线恢复按最后消息 ID 调 `afterId` 补拉，保证不丢消息。
  - 渲染安全：消息正文分段解析纯文本与链接，禁止直接拼 HTML 渲染；外部链接仅放行 `http://` / `https://` 并交系统浏览器打开。

---

## 6. 版本管理、提交与验收规范

- **版本号同步**：每次发布内部版本时同步更新 `AppScope/app.json5` 中的 `versionCode`（单调递增整数）与 `versionName`（SemVer，如 `1.0.0`），并更新变更记录。
- **纯函数优先可测**：LWW 裁决、同步分批、标签/项目规范化、时间解析、循环规则与 SSE 行解析等纯逻辑必须抽离至独立 `.ets` 模块，不依赖 UI 与系统 Context，并在 `entry/src/test/` 下编写对应的 Hypium 本地单元测试。
- **改动验收清单**：
  1. 通过 `codelinter -c code-linter.json5` 无新增 error；
  2. 通过 `hvigorw test` 与 `hvigorw assembleHap` 编译无报错；
  3. 涉及 UI 改动须同时验证**浅色模式与深色模式**、状态栏/底部导航栏/键盘避让区，以及无网络/弱网异常态。
- **提交规范**：提交信息使用简短中文祈使句（如 `feat: 接入云端登录与 AssetStore 凭据存储`、`fix: 修复 SSE 中文分块解码截断`）；涉及云端协议依赖变更时在提交说明中注明对应的服务端最低版本。
