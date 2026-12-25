<p align="center">
  <img src="logo.svg" width="128" alt="Eave icon: an obsidian overhanging eave with an orange beacon sheltering a blue and ink terminal prompt on a warm paper tile">
</p>

<h1 align="center">Eave</h1>

<p align="center">
  A control surface for AI coding agents in your Mac's notch, with a local usage dashboard.
</p>

<p align="center">
  <a href="https://github.com/kbfx1234/eave/releases/latest/download/Eave.dmg">Download for Apple Silicon</a> |
  <a href="https://github.com/kbfx1234/eave/releases">Releases</a> |
  <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <img src="docs/images/readme-hero.png" width="900" alt="The Eave island listing sessions from Cursor, Claude Code, Codex and Gemini">
</p>

Eave runs on macOS only. It shows which agent is working, which one is waiting for you, and takes you back to the terminal or app it runs in.

## The island

The interface uses a look called Obsidian & Paper: a black shell that grows out of the notch, with paper-white cards inside.

- **All, Active and Usage** tabs switch between every session, the busy ones, and your usage.
- **Two widths.** Cards are 420 pt wide, and widen to 500 pt for code and diffs.
- **Live cards** for approvals, questions and finished turns. Read the command or diff, then answer without leaving what you are doing.
- **External displays** without a notch get a floating pill.

<p align="center">
  <img src="docs/images/readme-approval.png" width="49%" alt="An approval card showing the diff of a file edit, with Deny and Allow once buttons">
  <img src="docs/images/readme-question.png" width="49%" alt="A question card with three options for a state management library">
</p>

## Usage dashboard

<p align="center">
  <img src="docs/images/readme-usage.png" width="668" alt="The Usage tab with seven-day totals, per-model usage and a 20-day activity heatmap">
</p>

- **Claude Code and Codex**, computed from their local history: the last 7 days against the 7 before, Prompt, Cache and Out tokens per model, cache hit rate, a 20-day activity heatmap and an estimated API cost at public rates.
- **Plan limits** for Claude and Codex. Claude limits are off until you turn them on, because Eave then reads the Claude Code sign-in from Keychain and asks Anthropic.
- **Kiro** account quota, plus credits used in the last 5 hours and today.

## Agents and terminals

Eave connects through each tool's hooks or plugin system. Supported tools include Claude Code, Codex (CLI and Desktop), Kiro CLI v3, Cursor, Gemini CLI, GitHub Copilot, OpenCode, MiMo, Pi, Oh My Pi, OpenClaw, Cline, Grok CLI, Qwen Code, Kimi Code, Qoder, Factory and CodeBuddy. **Settings → Hooks** shows the full list and the state of each one.

- **Codex.** Desktop conversations stay separate from CLI sessions, and a card opens its Desktop conversation when Eave has the thread ID.
- **Kiro CLI v3.** Sessions report without selecting the Eave agent. With Kiro CLI 3.4 or later, pending approvals show on the island and take you to the original session to answer.
- **Jumping back.** Eave focuses the cmux surface or the Rex terminal block a session runs in, recognizes sessions hosted by T3 Code, and activates Ghostty, iTerm2, WezTerm, kitty, Warp, Terminal and other terminals.
- **Also:** SSH remote hosts, push notifications and webhooks, global shortcuts and sound cues.

## Install

You need an Apple Silicon Mac with macOS 14 (Sonoma) or later.

1. Open `Eave.dmg` and drag `Eave.app` to Applications.
2. Launch Eave and follow the first-run guide, or check your tools in **Settings → Hooks**. If Codex asks you to review new hooks, approve the Eave entries in Codex.
3. Start an agent session, send a prompt, and click the island.

Automatic updates are off. To update, quit Eave and replace the app with a newer release. If macOS blocks the first launch of a verified download, allow that app individually. See [Apple Support](https://support.apple.com/en-us/102445).

## Moving from CodeIsland

Eave changes nothing that belongs to CodeIsland until you ask. The first-run guide and **Settings → Hooks** show a migration card with two choices:

- **Import preferences.** Only an allow-list is copied: display, sound, shortcut, remote host and custom CLI settings. Push and webhook targets, auto-approval lists, per-tool switches and Launch at Login are not.
- **Switch hooks.** Eave backs up each config it edits, installs its own hooks, then removes CodeIsland's. If Eave's hooks fail to install, CodeIsland's stay.

The hook health check also finds tools hooked into both apps and can fix them. `~/.codeisland/` is never deleted. Remove it yourself once everything works.

Before and after you switch:

1. Quit CodeIsland first. While it runs, it adds its hooks back.
2. Migration only changes this Mac. An SSH host that connects automatically gets Eave's hooks next to the old ones. On that host, remove the CodeIsland hook entries from the CLI configs, then delete `~/.codeisland/codeisland-remote-hook.py`.
3. If a DingTalk or Feishu bot checks a custom keyword, change the keyword to `Eave`.

## Build from source

Use Xcode 26 or later, which the app icon requires.

```bash
git clone https://github.com/kbfx1234/eave.git
cd eave
./build.sh
open .build/release/Eave.app
swift test
```

## Attribution and license

Originally derived from [wxtsky/CodeIsland](https://github.com/wxtsky/CodeIsland) (MIT License).

Eave is distributed under the [MIT License](LICENSE). The [changelog](CHANGELOG.md) includes the history from before the rename.
