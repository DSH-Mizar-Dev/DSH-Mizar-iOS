# Changelog

## 1.0.4 (45) — 2026-12-30

- 会话流改用 `narrative.v1`：多段叙事与助手消息交错、叙事抽屉、四类通知卡片、顶部状态坞的子 Agent / 任务入口与实时活动焦点。
- Apple Design：新增会话信息（Session Info）、会话文件页与预览 Diff 开关；状态坞 Git diff 阅读；输入舱与多模态消息细节优化。
- 新增 Antigravity CLI 引擎（第八个 Agent 目标），统一 Antigravity / AGY 显示名称；统一 Claude Code 选择器目标页。
- 修复 OpenCode 64 位序号精度与活跃会话刷新、宿主已停止的最新回合恢复、模型目录失败与实时停止状态；归档会话只读提示。
- 技能面板源码预览、Git 详情卡片滚动与界面导览残留修复。
- 修复 WebSocket 信令通道在 socket 关闭后 pump 循环不退出、偶发卡住测试的问题。
- 修复 P2P 同时 punch 时的会话协调竞态与重复 ServerHello 覆盖已有 session 的问题。

## 1.0.3 (44) — 2026-12-18

- 修复 App Store 订阅扣款后账户仍显示免费的问题（交易改发 `jwsRepresentation`，恢复购买透传真实错误）。
