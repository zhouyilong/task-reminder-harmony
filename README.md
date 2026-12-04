# 轻醒 · 任务提醒（HarmonyOS）

「轻醒 · 任务提醒」鸿蒙客户端，面向团队内部分发，对接 [taskReminder](https://github.com/zhouyilong/taskReminder) 自托管云端服务，实现鸿蒙端与桌面端（Windows）的数据实时同步与提醒触达。

---

## 基本信息

- **应用名称**：轻醒 · 任务提醒（桌面图标简称：轻醒）
- **应用包名（`bundleName`）**：`top.ylfty.taskreminder`
- **分发方式**：团队内部分发
- **服务端 / 桌面端主仓库**：[zhouyilong/taskReminder](https://github.com/zhouyilong/taskReminder)

---

## 计划支持的核心能力

- **云端账号与多端同步**：对接现有云端 REST API（JWT / Refresh Token）、游标增量拉取、写穿推送（LWW + 墓碑冲突裁决）与 SSE 实时推送；设备标识约定使用 `harmony-` 前缀。
- **待办与循环提醒**：今日时间线、待办管理、循环提醒查看与处理、系统本地通知触达。
- **便签同步**：与桌面端共享云端便签内容，支持随时查看与记录。
- **团队在线聊天**：接入现有云端聊天能力（私聊、群聊、公共大厅、消息转待办与新消息提醒）。

---

## 开发环境（待完善）

- **IDE**：DevEco Studio
- **开发语言**：ArkTS / ArkUI（HarmonyOS NEXT）

> 当前为仓库初始化阶段，后续将在本仓库提交鸿蒙工程代码、接口对接说明与内部构建分发文档。
