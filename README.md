<p align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="128" height="128" alt="crab-mon icon">
</p>

<h1 align="center">crab-mon</h1>

<p align="center">
  A macOS menu bar app for people who use more than one Claude account across Claude Code and Claude Desktop.
</p>

<p align="center">
  <a href="https://github.com/lostbean/crab-mon/releases/latest">Download</a> ·
  <a href="docs/brief.md">Design brief</a> ·
  <a href="LICENSE">MIT license</a>
</p>

<p align="center">
  <img src="docs/images/menu-bar.png" width="500" alt="The menu bar item: a ring pair per account, then CPU and memory histograms">
</p>

## What it does

- **Usage for every account at a glance.** Each account is a pair of rings in the menu bar, the outer ring for the week and the inner one for the 5-hour window. They keep the profile's color; a dot in the middle turns amber at 80% and red at 95%, and the rings fade when the figures are old. The week's arc continues, fainter, to where your current pace will leave it: the gap is what goes unused, and red means you'll run out or finish with under 5% to spare. A warning sign joins the rings in the last 24 hours before you run out, or before a reset that would leave over a quarter of your week unused. The dropdown shows the exact figures, when each window resets, and when you'll hit the limit at your current pace.
- **Profiles and hotkeys.** A profile pairs a Claude Code config folder with a Claude Desktop instance. Press its hotkey to start or switch to that profile's Desktop, or open a terminal already set up for its Code folder.
- **Account drift warnings.** If a profile ends up signed in to the wrong account, crab-mon tells you within seconds.
- **Your checkouts.** Watch a folder of git repos to see each checkout's worktrees, branches and uncommitted changes, which Claude sessions run in it, and which ports its processes listen on.
- **Your Mac's load.** The last five minutes of CPU and memory, as two small histograms next to the rings.

<table>
  <tr>
    <td><img src="docs/images/accounts.png" width="360" alt="The Accounts tab: one card per account with 5-hour and weekly bars"></td>
    <td><img src="docs/images/projects.png" width="360" alt="The Projects tab: watched checkouts with worktrees, branches and changes"></td>
  </tr>
  <tr>
    <td align="center">Accounts</td>
    <td align="center">Projects</td>
  </tr>
</table>

<p align="center">
  <img src="docs/images/settings.png" width="528" alt="Settings, Profiles tab: each profile's name, color, hotkey and folders">
</p>

## Install

1. Download `crab-mon-<version>.zip` from the [latest release](https://github.com/lostbean/crab-mon/releases/latest). It is signed and notarized.
2. Unzip it and move `CrabMon.app` to `/Applications`.
3. Open it. On first launch it looks for your Claude Code folders and Desktop instances and proposes a profile for each; you confirm the ones you want.

crab-mon needs macOS 14 or later, and Claude Code, Claude Desktop, or both.

To get new versions, turn on **Check for updates daily** in Settings → General.

## Usage figures, and a caveat

crab-mon first reads the usage figures Claude Desktop saves on your Mac. Desktop saves them only for a while after you click its menu bar icon, so click it when an account's figures go stale. If there is no icon, turn on the menu bar setting in Claude Desktop's Settings: with it off, Desktop saves nothing. Or turn on **Renew expired logins** in Settings → General: when a login has expired, crab-mon has Claude Code renew it by running its `/usage` command, which uses no tokens. When they aren't current, crab-mon reads usage from the same endpoint Claude Code's `/usage` command calls. That endpoint is undocumented and can change, and using a subscription token outside Claude Code may breach Anthropic's consumer terms. So usage polling is **off for each account** until you turn it on, and turning it on says so. Everything else works without it.

When polling is on, crab-mon:
- reads each account's token from the Keychain only when Desktop's figures aren't current and only to make that request, keeps it in memory, and never logs it;
- talks only to Anthropic's HTTPS hosts;
- stores no emails.

It writes only to its own folder, `~/Library/Application Support/crab-mon`, plus the login item and any new profile folders you ask it to create.

## Build from source

You need Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
xcodegen
```

```bash
xcodebuild -project CrabMon.xcodeproj -scheme CrabMon -configuration Release build
```

`scripts/gate.sh` runs the formatter check, the tests and the app build, as CI does. Source builds are ad-hoc signed and don't update themselves.

The screenshots above come from a debug build's demo mode, with made-up profiles and a folder of sample repos: launch the debug app with `-crabmonDemo YES -crabmonAppearance dark`, and add `-crabmonDemoFolder <path>` to watch sample checkouts.

## Status

Early, and used daily by its author. [docs/brief.md](docs/brief.md) holds the design: what it does, why, and what was decided against. Issues and pull requests are welcome.
