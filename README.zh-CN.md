<p align="center">
  <img src="logo.svg" width="128" alt="Eave 图标：暖纸面方砖上方的曜石黑挑檐与信号橙灯珠，檐下是精密蓝与墨色终端提示符">
</p>

<h1 align="center">Eave</h1>

<p align="center">
  住在 Mac 刘海里的 AI 编程助手控制面，带一个本地用量仪表盘。
</p>

<p align="center">
  <a href="https://github.com/kbfx1234/eave/releases/latest/download/Eave.dmg">下载 Apple Silicon 版</a> |
  <a href="https://github.com/kbfx1234/eave/releases">历史版本</a> |
  <a href="README.md">English</a>
</p>

<p align="center">
  <img src="docs/images/readme-hero-zh.png" width="900" alt="Eave 灵动岛列出 Cursor、Claude Code、Codex 和 Gemini 的会话">
</p>

Eave 只支持 macOS。哪个任务还在跑、哪个在等你处理，点开就能看到，也能直接跳回它所在的终端或应用。

## 灵动岛

界面风格叫 Obsidian & Paper：从刘海展开的黑色外壳，里面是纸白色卡片。

- **全部、活跃、用量** 三个页签，分别看所有会话、正在忙的会话和用量。
- **两档宽度。** 标准卡片 420pt，代码和 Diff 展开到 500pt。
- **实时卡片。** 审批、提问和任务完成都有对应卡片，看清命令或 Diff 后直接处理，不用离开手头的工作。
- **外接屏**没有刘海时显示为悬浮胶囊。

<p align="center">
  <img src="docs/images/readme-approval-zh.png" width="49%" alt="审批卡片显示文件修改的 Diff，下方是拒绝和允许一次按钮">
  <img src="docs/images/readme-question-zh.png" width="49%" alt="提问卡片给出三个状态管理库选项">
</p>

## 用量仪表盘

<p align="center">
  <img src="docs/images/readme-usage-zh.png" width="668" alt="用量页签：7 天总量、分模型用量和 20 天活动热力图">
</p>

- **Claude Code 与 Codex**，根据本地历史记录计算：最近 7 天与之前 7 天对比、各模型的 Prompt / Cache / Out Token、缓存命中率、20 天活动热力图，以及按公开 API 价格估算的费用。
- **订阅限额**：Claude 和 Codex。Claude 限额默认关闭，开启后 Eave 会从钥匙串读取 Claude Code 登录信息并向 Anthropic 查询。
- **Kiro**：账户额度，以及近 5 小时和今日用掉的 credits。

## 编程助手与终端

Eave 通过各工具的 Hook 或插件机制接入，支持 Claude Code、Codex（CLI 与桌面端）、Kiro CLI v3、Cursor、Gemini CLI、GitHub Copilot、OpenCode、MiMo、Pi、Oh My Pi、OpenClaw、Cline、Grok CLI、Qwen Code、Kimi Code、Qoder、Factory、CodeBuddy 等。完整列表和接入状态见 **设置 → Hooks**。

- **Codex。** 桌面端对话与 CLI 会话分开显示。能拿到对话 ID 时，点卡片打开对应的桌面端对话。
- **Kiro CLI v3。** 无需指定 Eave agent 即可上报会话。CLI 3.4 及以上的待审请求显示在岛上，点一下回到原会话处理。
- **跳回原处。** 可定位到会话所在的 cmux 面板或 Rex 终端块，能识别 T3 Code 托管的会话，也能激活 Ghostty、iTerm2、WezTerm、kitty、Warp、终端等应用。
- **还有：** SSH 远端主机、推送通知与 Webhook、全局快捷键、提示音。

## 安装

需要运行 macOS 14 Sonoma 或更高版本的 Apple Silicon Mac。

1. 打开 `Eave.dmg`，将 `Eave.app` 拖到「应用程序」。
2. 启动 Eave，跟着首次引导走，或在 **设置 → Hooks** 检查各工具。如果 Codex 提示审查新 Hook，在 Codex 里确认 Eave 的条目。
3. 打开一个编程助手会话，发送一条消息，点击灵动岛。

目前没有自动更新。升级时先退出 Eave，再用新版覆盖安装。确认安装包来源无误后，首次启动若被 macOS 拦截，可按系统指引单独放行，见 [Apple 支持](https://support.apple.com/zh-cn/102445)。

## 从 CodeIsland 迁移

在你选择之前，Eave 不会改动任何属于 CodeIsland 的东西。首次引导和 **设置 → Hooks** 里有一张迁移卡片，提供两个选项：

- **导入偏好。** 只复制白名单里的项目：显示、声音、快捷键、远端主机和自定义 CLI 设置。推送与 Webhook 目标、自动批准名单、各工具开关和开机启动不导入。
- **切换 Hooks。** Eave 先备份要改的每个配置，装上自己的 Hook，再移除 CodeIsland 的。如果 Eave 的 Hook 装不上，原来的保持不动。

Hook 健康检查还能找出同时挂着两款应用的工具并修复。`~/.codeisland/` 永远不会被自动删除，确认一切正常后自行清理。

切换前后注意：

1. 先退出 CodeIsland。它运行时会把自己的 Hook 写回去。
2. 迁移只改本机。自动连接的 SSH 远端主机会在旧 Hook 旁边装上 Eave 的 Hook。请到远端删掉 CLI 配置里的 CodeIsland Hook 条目，再删除 `~/.codeisland/codeisland-remote-hook.py`。
3. 钉钉或飞书机器人如果校验自定义关键词，把关键词改为 `Eave`。

## 从源码构建

需要 Xcode 26 或更高版本（应用图标要求）。

```bash
git clone https://github.com/kbfx1234/eave.git
cd eave
./build.sh
open .build/release/Eave.app
swift test
```

## 致谢与许可证

Originally derived from [wxtsky/CodeIsland](https://github.com/wxtsky/CodeIsland) (MIT License).

Eave 采用 [MIT 许可证](LICENSE)。[更新日志](CHANGELOG.md)包含改名之前的历史。
