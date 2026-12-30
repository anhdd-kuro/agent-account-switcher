<p align="center">
  <img src="assets/readme-hero.png" alt="Agent Account Switcher: the Accounts panel with Codex, Claude and Grok Build limits, next to the menu bar item" width="100%">
</p>

<h1 align="center">Agent Account Switcher</h1>

<p align="center">
  Codex and Claude Code quota in the Mac menu bar, with OpenCode Go limits and quick access to Grok Build usage.<br>
  Switch between saved Codex accounts from the Accounts tab.
</p>

<p align="center">
  <a href="#build-from-source"><strong>Build from source</strong></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/lordydord/Codex-Account-Switcher">Upstream project</a>
  &nbsp;·&nbsp;
  <a href="CHANGELOG.md">What’s new</a>
</p>

<p align="center">
  <img alt="Version 3.0" src="https://img.shields.io/badge/version-3.0-0B6BDE?style=flat-square">
  <img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14%2B-22335C?style=flat-square&logo=apple&logoColor=white">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-AppKit-5F4670?style=flat-square&logo=swift&logoColor=white">
  <img alt="MIT licence" src="https://img.shields.io/badge/licence-MIT-22335C?style=flat-square">
</p>

---

## What it does

If you use Codex with more than one ChatGPT account, you know the routine: a limit runs out mid-task, you sign out, sign in to another account, and hope it has room. Codex Account Switcher takes care of that from the menu bar.

- **See the limits of every Codex account.** The menu bar and Accounts tab show the 5-hour and weekly limits reported by the official Codex CLI. Hide an account from the menu bar or give it an alias in the **Accounts** tab.
- **Switch between saved Codex accounts.** The app verifies the change, restores the previous account if verification fails, and relaunches ChatGPT.
- **View Codex reset credits by account.** The Resets tab shows the last verified count and expiry dates for inactive accounts. Spending a credit requires switching to that account and confirming.
- **See Claude Code and OpenCode Go quota, and open Grok Build usage.** Grok Build (formerly Cursor) plan usage opens in its dashboard.
- **Read extra config folders.** Accounts signed in to folders such as `~/.codex-work` or `~/.claude-personal` appear automatically.

<table>
  <tr>
    <td width="33%" valign="top"><img src="assets/screenshot-accounts.png" alt="Accounts tab preview"></td>
    <td width="33%" valign="top"><img src="assets/screenshot-analytics.png" alt="Analytics tab with monthly token totals by source, top models, an activity heatmap and a usage trend"></td>
    <td width="33%" valign="top"><img src="assets/screenshot-settings.png" alt="Settings tab preview"></td>
  </tr>
  <tr>
    <td align="center"><sub>Accounts</sub></td>
    <td align="center"><sub>Analytics</sub></td>
    <td align="center"><sub>Settings</sub></td>
  </tr>
</table>

## New in 3.0

A ground-up redesign for macOS 27, and a much lighter app underneath.

- **Liquid Glass throughout.** One glass panel with a standard toolbar and tabs, in light and dark.
- **Limits you can read at a glance.** Rings for the active account, slim meters for the rest.
- **A calmer menu bar item.** A small usage ring that only turns red when you’re nearly out.
- **Faster.** Switches finish seconds sooner, the panel opens instantly, and the app does far less in the background.

Read the [full release notes](docs/release-notes/v3.0.md).

Click **Refresh** in **Accounts** to check quota for all saved Codex accounts without switching. Automatic refresh and reset credits use only the active account. Manual refresh uses a local, offline `codex-auth export` in a private temporary folder. Each saved ChatGPT login runs in a separate Codex App Server session without its refresh token. The app checks the email before reading limits and removes the temporary files afterward. If verification or refresh fails, previous readings remain visible until expiry. Sign in again if the saved login has expired. [Codex App Server rate limits](https://learn.chatgpt.com/docs/app-server#6-rate-limits-chatgpt)

## Config folders

The app loads `~/.codex` and `~/.claude` folders whose names end in `-` or `_` plus `work`, `personal`, `01` or `02`, for example `~/.codex_work`. Add any other folder in **Settings → Codex accounts → Config folders** or **Settings → Claude accounts → Config folders**. The official CLI reads each folder with `CODEX_HOME` or `CLAUDE_CONFIG_DIR` set, and keeps managing its own sign-in. A Codex account that is only in a folder shows its quota but cannot be switched to until you add it to codex-auth.

## OpenCode

The Accounts tab shows OpenCode Go 5-hour, weekly and monthly limits while the OpenCode service is running. The app asks the local `opencode` CLI and does not start the service or read its keys. The menu bar switch is off by default.

## Claude and Grok Build

In **Settings → Claude accounts → Local usage**, choose **Connect…** to read the quota that [Claude Code sends to its status line](https://code.claude.com/docs/en/statusline). The app preserves your existing status line. It shows the 5-hour and weekly windows reported after a Claude Code reply. Choose **Disconnect…** to restore the original command. Sessions with a different `CLAUDE_CONFIG_DIR` use separate settings. Use [Claude Usage and Resets](https://claude.ai/settings/usage) for reset actions.

Click the Personal or Team account row to switch profiles. Terminal opens for sign-in if the profile needs it. To start Claude Code with a specific profile, choose **Open Claude Personal in Terminal** or **Open Claude Team in Terminal** from the More menu. To make new `claude` commands in zsh follow the selected profile, go to **Settings → Claude accounts → Terminal profile → Link**. Reopen existing shells once. An explicit `CLAUDE_CONFIG_DIR` takes precedence in linked shells. The link sets `CLAUDE_CONFIG_DIR` before each command, so it also works when a terminal such as cmux wraps `claude`. [Claude Code multiple accounts](https://code.claude.com/docs/en/authentication#log-in-with-multiple-accounts)

Claude Code reads its profile only when it starts, so a running session keeps its account. Apps that start Claude Code themselves, such as [T3 Code](https://github.com/pingdotgg/t3code/blob/main/docs/user/providers-claude.md) or an IDE, do not read the selection. Give them one provider entry per profile folder, for example a T3 Claude instance with `CLAUDE_CONFIG_DIR` set to `~/.claude-personal`.

The app refreshes quota for both saved Claude Code profiles every five minutes using Claude Code’s local control protocol. No prompt is sent. Click **Refresh** in **Accounts** to update them immediately. Both require Claude Code 2.1.332 or later. Percentages show remaining quota.

To import quota for two Claude accounts, open **Settings → Claude accounts → Usage & Resets → Import quota…**. The active account defaults to the configuration it is already signed into. For the other account, use its own config folder as shown in the popover. If that folder has no login yet, run `CLAUDE_CONFIG_DIR=/path/to/config claude auth login` with the folder shown and sign in to that account. Run the copied [Claude Code `/usage` command](https://code.claude.com/docs/en/commands) in Terminal. Use Claude Code 2.1.273 or later for the structured quota report.

The Accounts tab shows available quota for both accounts. The **Usage & Resets** popover also lists both and controls their menu bar visibility. The menu bar shows both by default; the switches in the **Accounts** tab hide either one. Personal appears before Team. **Menu bar → Claude → Both** shows all reported time windows. Imported snapshots expire at the reported reset or after six hours. Run the copied command again to refresh them. The app keeps only the quota numbers and timestamps from the report.

In the switcher’s **Accounts** or **Settings** tab, **Usage Dashboard** opens [Grok Build usage](https://cursor.com/dashboard/usage) on the Cursor site. To add its token counts to Analytics, export a usage CSV there and select **Import Usage CSV…** in Settings.

## Analytics tab (fork addition)

Token usage from the local Codex and Claude Code logs (`~/.codex/sessions`, `~/.codex/archived_sessions`, `~/.claude/projects`), ported from [TokenTracker](https://github.com/xiufengsun/TokenTracker) (MIT):
total tokens and estimated USD cost per day, week, month or the last 24 months, a six-month heatmap, a usage trend by model, top models, a daily and per-project breakdown.

- Logs are only read. The index lives in `~/Library/Application Support/AI Account Switcher/analytics/`; the first build reads every log (about 100 s for 14 GB), later refreshes read only new bytes.
- Compressed Codex rollouts (`.jsonl.zst`) are decoded by a built-in zstd decoder.
- Prices come from `Resources/analytics-pricing.json` (TokenTracker's curated and LiteLLM prices for GPT, Codex, o-series and Claude). A "≥" marks totals that include an unpriced model.

## Install

1. [Build from source](#build-from-source), or download an upstream build from [Releases](https://github.com/lordydord/Codex-Account-Switcher/releases/latest) (Codex only), and move **AI Account Switcher** to Applications.
2. The app isn’t notarised yet, so the first time, right-click it and choose **Open**.
3. Install [codex-auth](https://www.npmjs.com/package/@loongphy/codex-auth) and use **Add Codex Account** in the app for each ChatGPT account. The app opens the official Codex sign-in and imports the completed sign-in into the local account list.

   ```bash
   npm install -g @loongphy/codex-auth
   ```

**You’ll need:** macOS 14 or later (designed for macOS 27), the ChatGPT desktop app in Applications, codex-auth, and an up-to-date [Codex CLI](https://developers.openai.com/codex/cli) for usage and reset credits.

Each release includes a SHA-256 checksum so you can check the download.

## How switching works

Every switch follows the same routine:

1. Save the current session, so nothing is lost.
2. Ask codex-auth to change account, then confirm the new account really is active.
3. If it isn’t, restore the previous account and explain what happened.
4. Quit and reopen ChatGPT on the new account.

Reset credits work the same careful way: using one always asks first. The app never retries a spend on its own, and only reports success once ChatGPT confirms the limit was reset.

## Privacy

- The app uses the sign-ins codex-auth already keeps on your Mac. It adds no telemetry, no adverts and no extra account.
- The app asks the official Codex CLI about usage and reset credits over a local stdio connection. Claude sign-in is managed by Claude Code. Grok Build CSV imports are read from disk.
- This repository contains no credentials, tokens, account IDs or real email addresses. Every screenshot uses demo accounts.
- **Diagnostics** in the ••• menu copies a health report you can share, without tokens or account IDs.

## Build from source

You’ll need the Xcode command line tools.

```bash
git clone https://github.com/anhdd-kuro/agent-account-switcher.git
cd agent-account-switcher
./run-tests.sh      # infrastructure, analytics, provider and Codex checks
./build.sh          # builds build/AI Account Switcher.app
./install.sh        # copies it to /Applications
```

[Before/after architecture](docs/diagrams/refactor-before-after.html) · [Refactor decisions](docs/untangle-decisions.md)

`./package-release.sh` creates a verified release zip and checksum. `./scripts/render-panels.sh` renders every panel mode in dark and light using synthetic data.

<details>
<summary>Project layout</summary>

```text
Sources/main.swift                App entry point
Sources/AppDelegate*.swift        Lifecycle, refresh and feature workflows
Sources/Codex*.swift              Offline account registry helper, Codex App Server and domain rules
Sources/Claude*.swift             Claude Code CLI sign-in and session status
Sources/AccountPanelView.swift    Panel shell; feature bodies are in *PanelView.swift
Sources/PanelModels.swift         Panel render state and callbacks
Sources/AppPreferences.swift      Persisted settings and account labels
Sources/Analytics*.swift          Incremental log scanning, reports and charts
Sources/LifecycleMonitor.swift    Follows ChatGPT's application lifecycle
Tests/                            Synthetic behavioral tests and offscreen rendering
scripts/                          Bundle helpers and panel rendering
docs/                             The website (GitHub Pages)
```

</details>

## Licence

MIT. See [LICENSE](LICENSE). The Analytics engine and pricing data are adapted from [TokenTracker](https://github.com/xiufengsun/TokenTracker), MIT.

Codex Account Switcher is an independent open-source project. It isn’t affiliated with or endorsed by OpenAI.
