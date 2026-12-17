---
name: codex-account-switcher
description: Maintain and publish the macOS Codex Account Switcher app. Use when Graham asks to tweak, build, package, sanitize, or publish the menu-bar account switcher.
---

# Codex Account Switcher Skill

Use this skill for the local/public Codex Account Switcher project.

## Project Location

Work from the root of this repository.

## Important Public-Safety Rules

- Follow the provider CLI, Terms of Service, and no-direct-API rules in [AGENTS.md](AGENTS.md).

- Never commit `~/.codex/auth.json`, `~/.codex/accounts/`, `registry.json`, tokens, account IDs, real account emails, or usage snapshots.
- Never commit `build/` or module caches.
- Public account initials must be generic: use the first alphanumeric character from each account email unless the app user sets a custom label.
- Switch commands should use email queries, not numeric selectors like `01` or `02`.

## Build

```bash
./build.sh
```

## Install Locally

```bash
./install.sh
```

## Behavior Summary

- Manual Codex account switching uses an offline `codex-auth` registry. Usage and reset credits come from the official Codex App Server for the active account.
- Reset redemption requires confirmation. The app checks the new quota and credit state after redemption.
- Claude sign-in uses Claude Code. Claude and Cursor usage open the respective dashboard, and Cursor Analytics imports user-selected CSVs.
- Follow ChatGPT uses a user LaunchAgent.

## Troubleshooting Notes

- For a local Codex registry check, use `codex-auth list --skip-api --json` under a network-denied sandbox. Check the official Codex CLI independently for sign-in issues.
- Verify with `./run-tests.sh`, `./build.sh` and `./install.sh`. Confirm the running process is from `/Applications/AI Account Switcher.app`.
