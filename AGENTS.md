# AI Account Switcher Project Notes

Terms and ownership: [GLOSSARY.md](GLOSSARY.md).

This project is a sanitized public version of Graham's local Codex Account Switcher menu-bar app.

Rules for future work:

- Use official provider CLIs, documented local interfaces, or user-exported data. The app must not call provider APIs directly, including for usage and resets.
- Before proposing any direct provider API integration, check the current official CLI documentation for the exact operation and the provider's current Terms of Service for the intended authentication, access, and data handling. Record both findings with official links. Use the supported CLI when available. A direct integration requires explicit user approval and clear permission under the provider's terms. Keep it out of the app when either is missing.
- Do not commit local Codex auth files, account registries, tokens, account IDs, email addresses, or build artifacts.
- Keep `build/`, `.swiftpm/`, `.build/`, and module caches ignored.
- The public toolbar account label must remain generic: use the first alphanumeric character from the email address unless the user sets a custom label in the app.
- Keep switching based on account email queries, not padded numeric selectors such as `01` or `02`.
- The app depends on `codex-auth`; do not vendor or copy private `~/.codex/accounts` data into the repository.
- Build verification is `./build.sh`.
- Install verification is `./install.sh`, then confirm the app runs from `/Applications/AI Account Switcher.app` (renamed in this fork; executable and bundle id unchanged).
- Current app release is v3.0 / build 3000: a full macOS 27 Liquid Glass redesign (AccountPanelView.swift, glass components in PanelComponents.swift, PanelTheme in Models.swift), a performance pass (cached codex-auth path, state-gated panel rebuilds, event-driven relaunch and process waits), and removal of the retired API mode and hidden legacy menu. It keeps transactional verified switching, rollback, active-account reset-credit redemption, the lifecycle monitor, privacy-safe diagnostics and the non-executing Route B prototype.
- The GitHub Pages site in docs/ and the README artwork are generated from demo-mode captures (CODEX_ACCOUNT_SWITCHER_DEMO=1, CODEX_ACCOUNT_SWITCHER_DEMO_SCENARIO=two|four, CODEX_ACCOUNT_SWITCHER_APPEARANCE=dark|light).

Potential v2.5 idea:

- Consider a separate "Cheap Agent" / Route B mode instead of trying to make a third-party model fully replace Codex Desktop.
- The app could store provider profiles in Keychain and launch a local helper that exposes only a limited, tested tool set: selected MCP calls, simple file/folder checks, Ego Browser or Chrome browser reads/clicks, page scraping, and harmless draft/check workflows.
- Treat each third-party model as capability-tested rather than trusted by default. Show capability states such as chat only, MCP-safe, browser-safe, and live-ops unsafe.
- Require smoke tests before enabling browser or MCP use: open/read a page, perform a harmless click/type, call one selected MCP, process the tool result, and continue coherently.
- Keep native Codex as the fallback and default for public, irreversible, account-sensitive, or upload/send tasks such as Traxsource, Kit, Prime, SoundCloud, Bandcamp, invoices, and account switching.
- Keep all provider keys, local routing files, account emails, and actual auth state out of the public repository.
- The minimal prototype now implements profile selection only. It stores a public profile ID in `UserDefaults`; provider execution, key entry, and tool enablement remain disabled.

## Build, install, run

- `./build.sh` compiles every `Sources/*.swift` except `LifecycleMonitor.swift` (built separately) and copies the logos and `Resources/analytics-pricing.json`. A new source file needs no registration; a new resource needs a `cp` line in `build.sh`.
- `./run-tests.sh` compiles and runs the Infrastructure, Analytics, Provider and Codex suites from fresh Foundation-only production sources. Keep domain logic independent of AppKit and update the pure-source list for new domain files.
- Install: quit the running app, replace `/Applications/AI Account Switcher.app`, open it. `open` on an already-running app only activates it, so a stale binary keeps running; always `pkill -f CodexAccountSwitcher` first. After relaunch confirm the process start time.
- If the app runs but has no menu-bar item, kill and relaunch; it has happened once without a code cause.
- When the working tree is unfinished, ship through a clean worktree (`tmp/wt`), then `git update-ref refs/heads/main`, push, remove the worktree.
- Commits are conventional (`feat:`, `fix:`, `docs:`), end with the Co-Authored-By line, and are pushed to the fork's `main`.

## Verifying UI

- Verify UI changes with `./scripts/render-panels.sh`: tracked `Tests/PanelRendering.swift` renders all five modes in dark/light using synthetic data into `build/panel-render`. Inspect the images; a clean build alone does not verify layout. Older ignored `tmp/render*` harnesses may use retired APIs.
- Environment switches for the real app: `CODEX_ACCOUNT_SWITCHER_SHOW_PANEL=1`, `..._SHOW_SETTINGS=1`, `..._DEMO=1`, `..._CELEBRATE=1` (fires the reset toast and confetti once, two seconds after launch).
- A screenshot of the live panel needs the status item clicked; the menu bar has many third-party items, so find ours by its text.

## UI rules (Vitesse dark)

- Colours come from `PanelTheme` in `Models.swift`; never hard-code a colour in a view. Dark panel `#121212`, tiles `#1E1E1E`, accent `#4D9375`, text `#CECABE`.
- Accounts are flat rows (no cards, no circle letters): 22pt header, 18pt usage bars, hairline dividers, a green dot on the active account, inactive rows dim everything except their buttons to 50% alpha.
- Remaining percent is shown, not used percent. Resets show the largest unit plus hours from one day up: `45m`, `4h`, `3d 4h`.
- Dialogs must go through `NSAlert.runAbovePanel()` or they open behind the menu panel.
- Panel width is `AccountSwitcherPanelView.panelWidth` (452); everything lays out from it.
- A glass/blur background and a Glass opacity slider were tried and reverted at the user's request. Do not reintroduce them unprompted.

## Providers

- **Codex** uses `codex-auth list --skip-api --json` for the local account list. Keep list fallbacks local-only. Run third-party `codex-auth` commands in a network-denied `sandbox-exec` profile. Use explicit email queries for switching and removal. Sign in through the official Codex CLI, with a local account-list sync before and after login. Usage and reset credits come from [Codex App Server](https://learn.chatgpt.com/docs/app-server) over stdio for the verified active ChatGPT account. Missing windows stay unknown. Confirm consumption with the user, verify the active identity on the same App Server session, and reuse the idempotency key when manually retrying an uncertain spend. Manual Refresh, and an automatic read every 15 minutes, read saved accounts’ quota in isolated temporary Codex homes using offline codex-auth exports without refresh tokens. Verify each unique email on the same App Server session. Never switch the shared login for refresh. Keep reset credits active-only.
- **Claude** uses [Claude Code CLI](https://code.claude.com/docs/en/cli-reference) for `claude auth status` and `claude auth login`. An opt-in [Claude Code status line](https://code.claude.com/docs/en/statusline) locally supplies the 5-hour and weekly windows when the session reports them. Preserve the existing status-line command and cache only numeric quota and timestamps. The Usage and Resets buttons open [Claude Settings > Usage](https://claude.ai/settings/usage). Claude Code manages its own credentials. See [Claude Code legal and compliance](https://code.claude.com/docs/en/legal-and-compliance).
- **Config folders** (`ConfigFolders.swift`): `~/.codex` and `~/.claude` plus `-` or `_` plus `work`, `personal`, `01`, `02` load by default; users add others in Settings. Codex folders run App Server with that `CODEX_HOME` and the real `HOME`. Match them to codex-auth rows by email; unlisted ones are display-only (`CodexAccount.configFolder`), with no switching, removal or reset credits. Use the token-free export only for accounts without a readable folder. A Claude folder fills a free Personal or Team slot, otherwise it is display-only.
- **Client identity**: `clientInfo.name` stays `ai_account_switcher`. The [App Server docs](https://learn.chatgpt.com/docs/app-server) use it to identify the client in compliance logs, so never send another app's name. The same page allows local and open-source apps to keep using App Server auth, recommends moving to Sign in with ChatGPT, and does not permit commercial or hosted services.
- **Claude quota** uses the Agent SDK control protocol (`initialize`, `get_usage` with `skip_behaviors`) with the user's unmodified Claude Code CLI, and never sends a prompt. [Claude's terms](https://code.claude.com/docs/en/legal-and-compliance) direct Agent SDK developers to API keys and forbid collecting, storing or intermediating Claude.ai credentials, so never read or forward tokens.
- **OpenCode** uses `opencode service status`, then `opencode api get /api/experimental/usage/limits`, only while the service runs. The endpoint is experimental. The [Go usage endpoint](https://opencode.ai/docs/go/) needs the user's key, so do not call it directly.
- **Grok Build** is the new name for Cursor; code identifiers and preference keys keep `cursor`. T3 Code reads its quota from an undocumented internal endpoint with a bearer token. Keep that out: there is no official documentation for it, and the [terms](https://cursor.com/terms-of-service) (1.5) forbid extracting data from the service. Its CLI has no usage command as of 2026-12.
- **Grok Build data** detects the installation locally. Usage opens the [dashboard](https://cursor.com/dashboard/usage). Analytics imports token counts from a CSV selected by the user. The app does not read Cursor credential stores. See [Cursor's Terms of Service](https://cursor.com/en-US/terms-of-service).
- The menu bar shows every saved Codex account (active first; inactive ones from the saved quota) and every known Claude account, each labelled when its provider has several. The Accounts tab has a switch and an alias per account. Both offer Off, 5-hour, Weekly and Both. Usage reminders and reset celebrations use the verified active Codex account.

## Analytics

- Ported from TokenTracker (MIT, `github.com/xiufengsun/TokenTracker`); keep the credit in `README.md`. The spec we followed is `tmp/analytics-spec.md`.
- Engine files are `Analytics*.swift` (Controller, Scanner, parsers, SnapshotBuilder, Pricing, Projects, State, Support, Zstd); the panel contract is `AnalyticsModels.swift` (`AnalyticsProviding`, `AnalyticsSnapshot`). The UI only talks to the contract.
- State lives in `~/Library/Application Support/AI Account Switcher/analytics/state.plist` (version 2; a version bump forces a full rescan, about 100 s). First scan peaks near 1 GB; incremental scans take 2 to 20 s.
- Tokens are bucketed per UTC half hour keyed `source|model`; files keep inode/offset cursors with head/tail fingerprints; duplicates are removed with hashed sets. `.jsonl.zst` rollouts use the built-in zstd decoder, which must never trap on corrupt input (it was fuzzed with 20,000 corrupt files).
- Numbers differ from TokenTracker on purpose: Claude is about 40% higher because Agent SDK lines are counted, and edit-session counts are higher because TokenTracker's duplicate-id bug is fixed here. Codex matches on most days.
- The tab shows: total tokens with source split, summary tiles, top 5 models, a 6-month activity heatmap, usage trend, daily/projects breakdown. Retired session-efficiency computation and state fields are removed; version-2 stores ignore their old keys without a full rescan.
- Arithmetic on log-derived integers uses saturating helpers; a plain `+` on file data can trap.

## Limit reset celebration

- `LimitResetWatcher` (pure, tested) tracks the lowest remaining percent per window since the last reset and reports a reset when it was at or below 20% and has refilled by 50 points. First observation never fires. `Celebration` shows the toast and confetti as click-through windows anchored under the status item. Both are toggles in Settings > Automation, on by default.

## Review workflow

- Non-trivial changes get a cross-provider read-only review through T3 `delegate_task` (codex, `gpt-6.1-sol`), then every finding is verified before being fixed. Two rounds found integer traps, zstd overflows, unbounded line memory, dedup eviction and stale-period bugs.

## Open items

- T3 Code and Cursor keep using the old Codex account after a switch: their long-running `codex app-server` processes load the account once. Needs a restart strategy the user has not chosen.

## Desktop (Space) restore on relaunch

`restartCodexApp` remembers the Space of the Codex window (`SpaceRestorer`, private CGS calls), switches that display to it while `open` launches the app, then switches back. Setting "Reopen on same desktop" (`reopenOnSameDesktop`, default on) turns it off. macOS blocks moving another process's windows between Spaces (`CGSMoveWindowsToManagedSpace` is a no-op), so switching the visible Space is the only working route.

## Ownership after the refactor

- `main.swift` starts the app. `AppDelegate.swift` owns lifecycle and refresh coordination; `AppDelegate+*.swift` groups the UI workflows by feature.
- `CodexCommands` owns CLI discovery and execution. Offline `codex-auth` owns the local registry and snapshots, `CodexClient` owns App Server transport and parsing, and `CodexModels` owns usage/reset rules. Percent fields are remaining values.
- `AccountPanelState` is the complete render input and rebuild key; callbacks live in `AccountPanelActions`. Feature views consume that state rather than reading preferences themselves.
- `AppPreferences` owns persisted setting keys and labels. `RefreshPolicy` contains shared refresh timing rules.
- `DesktopApplication` owns the ChatGPT desktop identity used by both the app and lifecycle monitor. Shell bundle identity and signing are in `scripts/app-bundle.sh`.
- See `docs/untangle-decisions.md` for the refactor's compatibility decisions and validation evidence.
