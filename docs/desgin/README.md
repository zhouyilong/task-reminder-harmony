# 「轻醒 · 任务提醒」HarmonyOS 版初版设计总览

> 版本：v1.0 初版设计基线  
> 目标包名：`top.ylfty.taskreminder`（HarmonyOS Stage 模型 / SDK `26.0.1`）  
> 关联后端与桌面端基线：`taskReminder`（协议 `SCHEMA_VERSION = "3.0.0"`，在线聊天 `v3.1.1+`）

本目录沉淀「轻醒 · 任务提醒」鸿蒙客户端的初版产品功能架构、界面视觉设计（已通过 Stitch 完成 7 张核心移动端界面稿并落地本地截图与 HTML 原型）以及客户端技术落地方案。

---

## 文档导航

| 文档 | 核心内容 |
| :--- | :--- |
| [01-functional-architecture.md](./01-functional-architecture.md) | **功能架构与产品设计**：与桌面端 10 大视图的移动端信息架构映射、8 大模块规格、核心业务流程与分阶段里程碑（v1.0 / v1.1 / v1.2） |
| [02-ui-design-system.md](./02-ui-design-system.md) | **UI 设计规范与 Stitch 视觉稿**：深浅双主题色彩令牌（对齐桌面端 `styles.css`）、6 色便签色板、布局与安全区规范、7 张核心页面拆解与状态定义 |
| [03-technical-design.md](./03-technical-design.md) | **客户端技术架构设计**：ArkUI V2 + Navigation 路由、ArkData RDB 分库与前向兼容策略、Asset Store 凭据隔离、RCP/SSE 同步引擎、代理提醒滚动调度器 |

---

## Stitch 界面设计资产总览

- **Stitch 项目名称**：`轻醒 · 任务提醒 HarmonyOS 初版设计`
- **Stitch Project ID**：`11588699141884363375`
- **Stitch Design System**：`assets/1468f813e18f4c50b8c7830b504955d2`（`轻醒 · 极简团队任务提醒`）

| 序号 | 界面名称 | 对应模块 | 本地截图 | 本地 HTML 原型 | Stitch Screen ID |
| :---: | :--- | :--- | :--- | :--- | :--- |
| 01 | 今日时间线主页 | Tab 1 · 今日 | [01-today.png](./stitch/01-today.png) | [01-today.html](./stitch/html/01-today.html) | `fae2479a90ba4eb9a802202005c3cde6` |
| 02 | 待办清单与筛选 | Tab 2 · 待办 | [02-tasks.png](./stitch/02-tasks.png) | [02-tasks.html](./stitch/html/02-tasks.html) | `3164e1c1a6d749eb97113a70efa8180a` |
| 03 | 云端便签画廊 | Tab 3 · 便签 | [03-stickies.png](./stitch/03-stickies.png) | [03-stickies.html](./stitch/html/03-stickies.html) | `cbe5f4a45e29477ba8079d770dd0a377` |
| 04 | 团队聊天会话列表 | Tab 4 · 聊天 | [04-chat-list.png](./stitch/04-chat-list.png) | [04-chat-list.html](./stitch/html/04-chat-list.html) | `450ec2d4b74c419ea4a7c592348b01b1` |
| 05 | 聊天对话与消息转待办 | 聊天二级页 | [05-chat-thread.png](./stitch/05-chat-thread.png) | [05-chat-thread.html](./stitch/html/05-chat-thread.html) | `62d05b4008fd4d6990f85d0d961ba9aa` |
| 06 | 我的与更多功能中心 | Tab 5 · 我的 | [06-mine.png](./stitch/06-mine.png) | [06-mine.html](./stitch/html/06-mine.html) | `6c14ae3c785a4f1981f3b943287d514c` |
| 07 | 云端登录与服务器配置 | 启动/鉴权拦截 | [07-login.png](./stitch/07-login.png) | [07-login.html](./stitch/html/07-login.html) | `d93040b09f954607aee417e20f0bcd96` |

---

## 与桌面端（`taskReminder`）的核心架构对齐原则

1. **云端优先 + 本地离线可用**：鸿蒙端以云端同步账号为主路径（无历史 WebDAV 负担），本地通过 ArkData `relationalStore` 维护完整账号镜像库与待推队列，断网仍可查看、勾选与新建待办/便签，联网后自动增量推拉。
2. **协议 100% 兼容、绝不污染桌面数据**：严格遵守 `SCHEMA_VERSION = "3.0.0"`、`harmony-` 设备前缀、LWW 冲突裁决与墓碑删除规范；桌面端专用的便签窗口坐标/宽高/开关列在鸿蒙端原样保留回传；不认识的枚举值与循环模式原样保留、不调度、不改写。
3. **移动端信息架构重塑**：将桌面端 10 个平级侧边栏视图与 5 个独立子窗口，收敛为移动端单手友好的 **5 个底部一级 Tab（今日 / 待办 / 便签 / 聊天 / 我的）+ 「我的」二级宫格 + 半模态面板**；当服务端 `chatEnabled === false` 时自动隐藏「聊天」Tab（降级为 4 Tab）。
4. **鸿蒙原生能力与安全合规**：使用 Asset Store Kit 加密存 `refreshToken`；使用 Notification Kit + Background Tasks Kit（`reminderAgentManager`）做配额滚动代理提醒；尊重后台冻结机制，切前台与恢复网络时自动指数退避重连 SSE 并补拉增量；客户端严禁出现任何 Web 管理后台（`admin-web`）入口。
