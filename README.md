<div align="center">

**English** · [Polski](README.pl.md)

# ClaudeRotate

**All your Claude accounts, one click away. Free, open source, 100% local.**

[![Build](https://github.com/mateuszcopik7/ClaudeRotate/actions/workflows/build.yml/badge.svg)](https://github.com/mateuszcopik7/ClaudeRotate/actions/workflows/build.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

[**Download for Mac**](https://github.com/mateuszcopik7/ClaudeRotate/releases/latest) · [**Download for Windows (beta)**](https://github.com/mateuszcopik7/ClaudeRotate/releases/latest)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/panel-dark.png">
  <img src="docs/panel-light.png" width="340" alt="The ClaudeRotate panel with three example accounts and their limits">
</picture>

<sub>Example data.</sub>

</div>

> Unofficial. Not made, approved or supported by Anthropic. "Claude" is a trademark of Anthropic.

## Everything stays on your computer

- **ClaudeRotate makes no network connections.** No server, no account, no tracking, no update check.
- **It never decrypts your logins.** It moves them as closed files that only Claude can open.
- **Limits are read from files Claude already saved on your disk.** Nothing is asked online.
- **You can check it.** [`scripts/check-local.sh`](scripts/check-local.sh) fails the build if network code appears. The Mac tests also run with the network blocked.

Claude itself still talks to Anthropic, as it always does.

## What it does

| | Mac | Windows (beta) |
|---|:---:|:---:|
| Unlimited Claude Desktop accounts | ✓ | ✓ |
| Unlimited Claude Code profiles, several open at once | ✓ | ✓ |
| Switch from the menu bar or tray | ✓ | ✓ |
| 5-hour and weekly limits for each account | ✓ | ✓ |
| Clean up caches and finished worktrees | ✓ | ✓ |
| Stop leftover dev servers | ✓ | – |
| Import from Multi Claude and `Claude-*` folders | ✓ | – |
| Import `claude-switch` CLI profiles | ✓ | ✓ |

Claude Desktop runs one account at a time. Your Code sessions and settings on disk stay in place; only the login changes.

## Install

**Mac** (macOS 14 or newer, Apple silicon or Intel)

1. Download `ClaudeRotate-mac.zip`, unzip it, move the app to Applications.
2. Open it. macOS will block it, because the app is not notarized by Apple.
3. Go to **System Settings → Privacy & Security** and click **Open Anyway**.

**Windows 10 or 11 (beta)**

1. Download `ClaudeRotate-windows-beta.exe` and run it.
2. SmartScreen may warn you, because the file is not signed. Choose **More info → Run anyway**.

> **Beta means:** the Windows version passes automatic tests with made-up data, but has not been tried with a real Claude login yet. A failed switch is undone automatically. Still, you may have to log in again. [Tell us how it went.](https://github.com/mateuszcopik7/ClaudeRotate/issues)

The Mac version is early too. Its switching method has been used with two real accounts, but this exact release has only passed the automatic tests.

Prefer to trust nobody? Compare `SHA256SUMS.txt`, or build it yourself (below).

## Use

1. Log in to Claude as usual. The account appears in ClaudeRotate by itself.
2. Choose **Add → Claude account**. Claude restarts on its login screen. Log in to the next account.
3. Click an account to switch to it. Claude restarts already logged in.

**Switching quits Claude, so finish running Code sessions first.**

Do not use **Log out** inside Claude to change accounts. That ends the saved login.

## Good to know

- **Limits can be old.** They are only as fresh as Claude's last save, so the panel shows their age. From what we have seen, Claude saves them about every 15 minutes and pauses when you have not opened Claude's own menu bar icon for a day.
- **`?` means Claude has not saved limits for that account yet.** A team shared by two accounts can show limits for only one of them.
- **Clean up never selects anything for you.** Folders go to the Trash. Worktrees with unsaved changes or commits that exist nowhere else are not offered.
- **Claude can change its file format** in any update. If something looks wrong, ClaudeRotate stops and puts your login back.
- **Use only accounts that are yours**, and follow [Anthropic's terms](https://www.anthropic.com/legal/consumer-terms).

## Where your data is

| | Mac | Windows |
|---|---|---|
| Saved logins | `~/Library/Application Support/ClaudeRotate` | `%LOCALAPPDATA%\ClaudeRotate` |
| Claude Code profiles | `~/.claude-rotate` | `%USERPROFILE%\.claude-rotate` |

**Uninstall:** quit the app, delete it, then delete those folders. Deleting them removes the saved logins. Never share them: they hold your logins.

## Build it yourself

```bash
./mac/build.sh
```

```powershell
dotnet publish windows -c Release -o build
```

The Mac version is plain Swift with no packages. The Windows version is C# on .NET 10 with no packages.

## License

[MIT](LICENSE)
