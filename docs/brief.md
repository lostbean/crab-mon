# crab-mon — concept brief

Status: reviewed for four rounds with fresh reviewers (eight concept reviewers, plus a robustness reviewer in round 4). The review did not converge: the last clean round count is 0 of the 2 required. The user stopped the review and asked to build. Every decision, with its reason, is in `crab-mon-decisions.md`.

## 1. Problem

People who use several Claude accounts across Claude Code and Claude Desktop have three gaps.

- **They can't see their limits.** To see an account's 5-hour and weekly usage, they run `/usage` in a session of that account, one account at a time.
- **They can't tell Desktop instances apart.** A second Desktop instance (`open -n -a Claude --args --user-data-dir=…`) looks the same as the first in Cmd-Tab, the Dock and its windows, so they can't tell which account is in front.
- **Accounts drift unnoticed.** Two config dirs end up on the same account, or a Desktop instance is on an account no Code dir uses.
  - On the author's Mac, Desktop's built-in sessions all write into the default Code dir, whichever instance started them.

On top of this, projects run in parallel, many with dozens of agent worktrees nested inside the repo. Each project's worktrees, branches, Claude sessions, processes and ports are found by hand with `git`, `lsof` and `ps`. Existing tools each cover one piece:
- Stats and iStat Menus: system load;
- CodexBar and ccusage: Claude usage;
- `lsof` and `git`.

None of them ties accounts to their own Desktop instances and to a per-project view.

## 2. Hypothesis

A macOS menu bar app that anyone can install or build gives three things:
- per-account usage;
- hotkey switching between profiles, where a profile pairs a Code config dir with a Desktop data dir;
- continuous account-drift detection and a per-project view of watched checkouts.

It stays within a measured resource budget. If it works, multi-account users stop running `/usage` per account, stop guessing which Desktop window is which, and catch account drift within 10 s. It is worth doing now because the author runs several accounts and many parallel agent worktrees every day, and the pain is daily.

## 3. Goals and no-goals

### Goals (measurable; see Exams in §4)

- **Usage.** For each active opted-in account whose Desktop is saving usage, or whose Code token is valid (Claude Code refreshes it while in use in a terminal; it lasts 8 h, see `probe-findings.md`), the weekly figure is at most 21 min old: Desktop saves every 5 to 15 min. Otherwise the figure is shown stale with its age. It matches `/usage` read in the same minute within 1 point.
- **Switching.** Each profile hotkey focuses the right Desktop instance within 1 s. This includes instances crab-mon did not launch, with the default instance running beside others. The frontmost profile is highlighted.
- **Drift.** A profile half that changes account, signs out, or loses its Keychain item raises a warning within 10 s, naming the half and the fix. A sign-out never shows as a match.
- **Projects.** Watched-checkout status is current within 2 s of opening the dropdown. Worktrees and branches are listed with their last change. Live sessions are attached to their worktree. Ports match `lsof` at tab open or refresh.
- **Genericity.**
  - On a clean macOS user account with Claude's defaults, first run proposes exactly one profile and needs no edits.
  - On other layouts, everything comes from discovery or Settings: non-default dirs, Code-only, Desktop-only, API-key login, a Desktop app outside `/Applications`.
- **Budget**, per architecture:
  - dropdown closed: average CPU < 0.5% of one core, average wakeups ≤ 1/s, no `git status`, and physical footprint (RSS also counts shared system libraries; measured 21 MB footprint against 70 MB RSS in W2):
    - < 40 MB until the dropdown is first opened;
    - < 80 MB once every tab has been shown. The first drawing of each tab leaves memory in Apple's frameworks (Swift type metadata, method caches, text and SF Symbol caches, graphics buffers) that lasts as long as the process. Closing the dropdown or releasing its views gives none of it back. Measured on the Release build in W8: 27 MB before the first opening, 58 MB after every tab, 76 MB at the peak of a 9 h trace with daily use;
  - dropdown open: CPU < 3%, and physical footprint < 80 MB from 2 s after opening. Each opening first draws the window into graphics buffers sized to it, a burst of about +30 MB that lasts under 2 s and is not counted. Measured on the Release build in W8 with the 520 pt popover: 72–95 MB during the burst, 48–60 MB once settled, on every tab. Halving the height took about 14 MB off the burst.
- **Robustness.**
  - No child process outlives its deadline, and none is left 10 s after the popover closes.
  - Every failure class shows its own state.
  - A crash loop lands in safe mode.
  - A 24 h trace that includes an agent build stays within budget.

### No-goals

- No actions on repos or processes.
- No history beyond the current window.
- No remote machines.
- No disk sizes.
- No GPU or power readings.
- No migration of existing dirs.
- No token refresh by crab-mon itself. Claude Code may be asked to renew its own login, when the user turns that on.
- No Keychain ACL changes.
- No user-overridable adapter file.
- No Mac App Store build.
- No reading of process environments.

## 4. Constraints

### Platform

- macOS 14 or later, universal binary (arm64 and x86_64).
- Swift, AppKit, two `NSStatusItem`s with `NSPopover` hosting SwiftUI.
- Unsandboxed.
- The bundle id and release signing team are fixed for the app's life.

### Distribution

- A public source repo (`lostbean/crab-mon` on GitHub) that builds with Xcode.
- A Developer ID signed, notarized release on GitHub Releases. Pushing a `v*` tag runs the release workflow, which calls `scripts/release.sh`. The script builds a universal app with the hardened runtime and a timestamped signature, notarizes and staples it, and writes the appcast. It runs the same way on a Mac that has the identity. Without notary credentials or a Sparkle key it skips those steps and says so.
- Source builds are ad-hoc signed without the hardened runtime: under it, library validation refuses the ad-hoc signed Sparkle.framework and the app does not launch.
- Updates through Sparkle 2 (2.11.0) with EdDSA-signed appcasts. The appcast is an asset of the latest release, so the feed URL is fixed. Checking for updates is opt-in, and the updater is off in source builds: their Info.plist carries no feed URL or public key, so it never starts.
- The release workflow's secrets: the Developer ID certificate and its password, an App Store Connect API key for notarization, and the Sparkle private key. Its variables: the team ID and the Sparkle public key.
- A Homebrew cask later.

### Usage source and the terms risk

- The usage source is the undocumented OAuth usage endpoint that Claude Code's `/usage` calls. Using a subscription token outside Claude Code may breach Anthropic's consumer terms.
- Polling is off per account until the user opts in, and the opt-in shows that risk.
- Request rate: 48–288 a day per account.
- Hosts: an allowlist of Anthropic HTTPS hosts is compiled in.

### Secrets

- Tokens are read only by spawning `/usr/bin/security find-generic-password -s <item> -w` with a 5 s timeout. Only the token field is parsed; the rest is dropped.
- Tokens stay in memory only and are never logged.
- Readers keep only their named fields: `accountUuid`, `lastKnownAccountUuid`, session-file fields.
- No emails are stored.
- "Copy diagnostics" is redacted, and `$HOME` is shown as `~`.

### Writes outside crab-mon's own folder

- the login item;
- new profile dirs.

(A Desktop theme write was dropped: Desktop has no per-instance theming, see `probe-findings.md`.)

### Claude internals

All undocumented Claude details live in one Swift adapter module:
- the endpoint and its response fields;
- Keychain naming: no suffix for the default; otherwise the first 8 hex of SHA-256 of the literal `CLAUDE_CONFIG_DIR` string; plus what `-overflow-*` and `-write-check` are;
- state-file locations and `oauthAccount`;
- `config.json` and `lastKnownAccountUuid`;
- `plan-usage-history.json`;
- `sessions/<pid>.json`;
- the Desktop bundle id and the main and helper process layout;
- `--user-data-dir`;
- `claude-code*/`;
- the CLI install layouts.

Fixes to the adapter ship as app releases.

### Error states, per source

- offline
- transient
- token expired
- no usage source: no Claude Code login is found for the account
- login on another account: the Code login the account's profile uses holds a different account. The default config dir is shared with Claude Desktop's built-in Claude Code, which can switch it, so the next step says so and suggests a config dir of the profile's own
- not available for this plan or login type
- access denied (Keychain or TCC)
- timed out
- git not installed
- named git errors
- contract changed: only after a 200, or a readable file, fails to parse twice

Each state shows one line of next step and a link to Diagnostics.

### Isolation

- Each source has its own actor and deadline:

  | Source | Deadline |
  |---|---|
  | `security` | 5 s |
  | HTTP | 15 s |
  | git status | 10 s |
  | git lists | 5 s |

- At most 4 git processes run at once.
- Process groups are killed on timeout, popover close or quit.
- Nothing slow runs on the CPU sampling tick.

### Exams

**Budget.** Measured with Instruments and `powermetrics`, at the reference load: about 1100 processes and about 30 listeners, run twice:
- N = 3 profiles, M = 20 watched checkouts on the author's machine;
- N = 1, M = 0 on a clean user account.

**Genericity.** Fixtures for each case:
- a stray `~/.claude/.claude.json`;
- default halves on different accounts (mismatch raised, not pinned);
- Code-only;
- Desktop-only;
- API key.

**Part 1:**
- usage matches `/usage`;
- polling off sends zero requests, checked by request count;
- hotkeys work with the default instance beside a second one;
- embedded sessions map to their Desktop profile;
- drift, sign-out and item deletion each warn within 10 s;
- the frontmost highlight follows Cmd-Tab;
- failure injection works for every error class;
- secret hygiene: no token, email or raw config text in logs or diagnostics;
- auto-update while two instances run.

**Part 2:**
- a 24 h trace within budget, including an agent build;
- status on open matches `git status`;
- ports match `lsof`;
- "unknown" is shown, never a false "clean";
- the only outside writes are the two in the list above.

**CI** (GitHub macOS runners, at macOS 14 and the latest):
- readers run against redacted per-version fixtures;
- the `security` reader runs against a temporary keychain;
- the usage client runs against a Debug-only stub;
- git readers run against generated repos (reftable, submodules, sparse, bare, linked worktree, dubious ownership);
- discovery runs against a fake Claude install tree;
- the parsers are fuzzed;
- a nightly job installs the latest Claude Code, native and npm, starts it signed out in an empty config dir (`claude mcp serve`), and checks with `crab-probe --contract-pid` that crab-mon still recognizes the process: its install-layout rule and its process kind.

### First build task (2-day time box; done, results in `probe-findings.md`)

- Confirm the silent `security` read for the native, npm, Homebrew and Desktop-embedded installs. Fallback: prompt once per token rotation if accepted, otherwise no usage for that install method.
- Find out what the overflow and write-check items are.
- Measure the token lifetime. If it is under 24 h, drop "without opening a session" from Impact.
- Check whether embedded sessions write `oauthAccount` into `~/.claude.json`.
- Check whether `oauthAccount` survives `/logout`.
- Record the statusline `rate_limits` payload shape.
- Check per-instance theming.
- Confirm the CLI process names per install method.

### Cost

These are guesses:
- first build task: 2 days;
- part 1: about 2 weeks;
- part 2: about 2 weeks;
- release work: 2–3 days, plus $99 a year for Developer ID;
- maintenance: half a day per breaking Claude change, reviewed whenever the nightly contract job fails.

## 5. Settled decisions

### Profiles

- **What a profile is.** A display name, a color, an optional hotkey, an expected account, and either or both halves:
  - one or more accepted `CLAUDE_CONFIG_DIR` strings;
  - a Desktop data dir.

  crab-mon never moves or renames dirs.
- **The default profile is fixed:**
  - `CLAUDE_CONFIG_DIR` is absent, and `$HOME/.claude` belongs to it;
  - its state file is exactly `$HOME/.claude.json` (`*.tmp.*` and `*.bak*` files are ignored);
  - its Keychain item has no suffix;
  - its Desktop instance has no `--user-data-dir`.

  crab-mon never exports `CLAUDE_CONFIG_DIR` for the default profile.
- **Discovery** proposes profiles; the user confirms each one. It looks at:
  - directories only;
  - a non-default dir only when it is signed in (`oauthAccount` present, or a matching Keychain item);
  - hashed common spellings matched to Keychain items, most recent first;
  - Desktop data dirs that hold a `config.json`;
  - the running Desktop instances.

  Each new account is named after the profile that expects it, then after a profile it was only seen in, with the half added. Two accounts never get the same name, and a cleared name is stored as none.

  Orphan items are listed by name and age, and never proposed. Ambiguous pairings and mismatched halves are shown as explicit choices and never pinned silently.
- **Login kind** per Code dir: OAuth subscription, API key or cloud provider, or unknown. Only OAuth gets usage and account warnings.

### Account check

- On the 5 s tick, one `stat` per watched file; a file is re-read and scanned only when its inode, size or mtime changed, and a read caught mid-write keeps the last value. FSEvents was dropped in W3: the default state file sits directly in `$HOME`, FSEvents watches recursively, and watching `$HOME` would wake crab-mon on every write under it.
- An early-stopping scan for the account ID.
- The Code half's sign-out is also checked through the Keychain item's presence: name and date only. The item is looked up when the login keychain file's stamp changes (deleting an item rewrites the file), when the Code state file changes, and every 60 s.
- Embedded sessions write into the default Code dir, so the default half's check shows "shared with Desktop" while they run, if the first build task shows they write `oauthAccount`. An account other than the expected one still warns: every Desktop instance's embedded sessions share that dir, so a second instance can switch it to its own account.
- Warnings name the half and the fix. They can be acknowledged and re-raise only on change.
- "Re-pin expected account" is an action.
- Other states: "No expected account", "missing", "unassigned instance".

### Launch and switch

- Desktop is found by its bundle id. Settings show the resolved path and version; a running copy is preferred, then the newest.
- Instances are identified from main processes only, with argv taken from KERN_PROCARGS2 as a single `--flag=value` argument.
- A hotkey activates the instance, or launches it only while the `--user-data-dir` reader is healthy. For a profile with no Desktop half, the hotkey opens its terminal. Hotkeys are optional, never assigned by default, and need ⌘, ⌃ or ⌥; one another app holds shows as "in use".
- Hotkeys use Carbon `RegisterEventHotKey`.
- "Open terminal" writes one `.command` file per profile under crab-mon's folder and opens it with the app chosen in Settings, or the user's default app for that file type when none is chosen. The choices are the apps macOS lists as able to open `.command` files, so no terminal is named in crab-mon. A chosen app that is no longer installed falls back to the default and says so.

### Usage

- crab-mon has its own client. CodexBar's source is used only as a reference.
- The polling switch is per account and shared across that account's profiles.
- Cadence: every 5 min while the account has a live session or is frontmost, every 30 min when idle (adjustable from 5 to 60 min). On dropdown open, fetch only when the last reading is older than 5 min. Backoff on 429: until the wait is over, opening the dropdown, waking, or restarting reads only Desktop's figures, and only a click on Refresh asks the endpoint. `rate-limits.json` keeps the waits across restarts.
- Monotonic timers; after wake, polls are jittered 0–60 s; polling pauses while offline.
- Stale figures are accepted and shown dimmed with their age.
- Desktop's `plan-usage-history.json` is read first; the Code token and the endpoint are used only when its last sample is over 16 min old. The file needs no token, but Desktop writes it only for some time after its menu bar icon was opened, so an account with no current source says to click that icon. Only samples of the account's organization count, and a figure older than its own window is dropped. The 5 s tick stats the file, so new figures show at once.
- Opt-in, off by default: when a Code login has expired, crab-mon runs `claude -p /usage` in its own folder, with no session saved and no plugin, hook or MCP server. Claude Code renews and stores its own token; the command calls no model. It runs at most once an hour per account, in practice once per 8 h token.
- A reading is stale once it is older than one normal poll plus 16 min. A failed poll does not make a younger reading stale.
- Time-to-limit:
  - 5-hour window: a fit over the last 60 min;
  - weekly window: at this week's average rate, from the second day or once 20% is used;
  - running out: when a window would reach its limit before the reset, or reset with under 5% left;
  - unused quota: from the third day, when that rate would leave over 25% of the week unused. The 5-hour window is never judged unused, since most of them are.

### Sessions

- From each config dir's `sessions/<pid>.json`, kept only while the PID is alive and its `procStart` matches.
- Embedded sessions are mapped by process ancestry to their Desktop main process, then to its data dir.
- Claude processes with no session file are counted as "unmapped" by an ordered rule list. The rules match on the exe glob, the argv[0] basename and the argv[1] glob. npm releases from late 2026 ship a native binary at `@anthropic-ai/claude-code/bin/` instead of running node on a script; both layouts count as npm.
- Only the current uid's processes are considered. No environment is read.

### Watched checkouts

- The user adds folders, each with a depth, stopping at the first checkout. There are no defaults. A folder that is itself a checkout gets depth 0, a folder of checkouts depth 1; depth goes up to 4. Hidden folders and build or dependency folders (`node_modules`, `target`, `build`, `.venv` and similar) are not descended into.
- On add, from the folder picker, the folder is listed once in context, so a TCC prompt appears then.
- Checkouts are deduplicated by the absolute `--git-common-dir`.
- `git status` runs on dropdown open, for the watched checkouts plus each worktree with a live session, at most 4 at a time; closing the dropdown kills the runs still going.
- Other worktree rows show status when expanded.
- Every git call carries `--no-optional-locks` and `core.fsmonitor=false`, runs with `HOME`, `LC_ALL=C` and no terminal prompt, so status never rewrites the index and no hook runs.
- A status that fails shows "unknown" with its reason, never "clean": another owner (git's dubious-ownership refusal), a bare repository, a timeout, access denied, or git's first error line.
- The Projects tab lists checkouts changed within the active window or with a live session first, newest change first; the rest fold under one row. Each row shows the main worktree's status, live sessions, extra active worktrees, active branches and the last change; expanded, it lists each worktree with its status and the active branches.
- Worktree and branch lists come from `for-each-ref` and `worktree list --porcelain`. They refresh on FSEvents of ref-bearing paths only, with 5 s latency and at most one refresh per checkout per 30 s.
- Last change is the commit time. Prunable worktrees show as "missing".
- Git is used only after checking that a real git exists: the configured path, then Homebrew, Nix and `/usr/local` locations, and `/usr/bin/git` only when `xcode-select -p` names developer tools that hold git, so the command-line-tools install dialog never appears. The git is chosen in Settings from a menu: Automatic, each git found in those places named by its source (Homebrew, Nix, Xcode command line tools), or Choose…, an open panel that shows hidden files. `git --version` is recorded in Diagnostics.

### Processes and ports

- Processes whose cwd is inside a watched worktree are grouped as `claude`, `node`, `beam.smp`, other, by the executable's name or argv[0]'s basename: the native install names its binary after the version. node running the claude-code package counts as `claude`. The count comes from a 60 s pass that runs only while checkouts are watched, reads each process's cwd through libproc, and reads argv only for processes inside a worktree.
- Ports: the user's own listening TCP sockets via libproc, on tab open and on refresh. There is no count of other owners.
- The Ports tab groups listeners by worktree, then by process. Worktrees with fixed ports come first, processes outside every worktree last. Ports in the dynamic range (49152–65535) are counted, not listed, and processes holding only those fold into one line per group: on the author's machine one BEAM node held over 1,400. A port reachable from other machines is marked; clicking a port opens `http://localhost:<port>`.

### UI

- The app icon is a crab whose body is the menu bar's two usage rings, blue for the week and orange for the 5-hour window, with coral claws, on navy. Its source is `App/Icon/AppIcon.svg`; `scripts/render-icon.sh` renders the icon set, whose PNGs are committed so builds need no Inkscape.
- One status item, the author's call in W8: Claude usage, then CPU and memory while that setting is on. Worktrees, branches and ports live only in the dropdown.
- The item draws levels, not numbers:
  - each opted-in account is a ring pair in its profile's color, the outer ring the week and the inner one the 5-hour window. The rings never change hue, since amber is also a profile color; a dot in the middle turns amber when either window reaches 80% and red from 95%;
  - the week's arc continues to where this pace ends the week, in the profile's color at half strength, or in red when the week runs out. A stale reading has no forecast;
  - a warning sign follows a ring pair when a finding is under 24 hours away: red when a window runs out, in the text color when much of the week would go unused. It is never amber, a profile color and the leading ⚠︎'s. It widens the item, which only this and the leading ⚠︎ do for usage;
  - a ring pair is faded when its reading is stale, a ring is dashed while it has no reading, and the inner ring is left out when the reading has no 5-hour window;
  - the frontmost profile's account is underlined, one dashed ring stands for polling off, and ⚠︎ leads while a warning is open;
  - CPU and memory are each a moving histogram of the last five minutes, CPU first and with no symbol, to keep the item narrow: ten thin columns, one per 30 s holding that half-minute's peak, newest on the right, amber from 80% and red from 95%, sampled every 5 s. A half-minute with no sample, as after sleep, is an empty column; rings stay for Claude usage alone, so the two kinds read apart at a glance.
- The exact figures are in the item's accessibility label and in the dropdown. Everything is drawn by layers, at a fixed width per account, so updates never relayout the menu bar.
- A hidden item on a notched display is detected by geometry, not window occlusion: it is hidden when it has no window, lies off its screen, or starts left of the menu bar area right of the notch. The check runs a few seconds after the item appears, when the screens change, and when the popover opens; it does not poll.
- While the item is hidden the popover can't be reached, so an alert offers warning notifications once per launch. Declining stops the offer for good.
- Warning notifications post each open warning once per launch.
- The dropdown is a popover (W3), not a native menu:
  - open warnings come first, as banners with their fix and Re-pin and Dismiss buttons;
  - one card per account with polling on: 5-hour and weekly bars, the weekly bar continued to its forecast, one line saying when the limit is hit at this pace, how little or how much would be left, or when the week resets, with the menu bar's warning sign in the last 24 hours, the reading's age, any problem with its next step, and a Code and a Desktop chip per profile, amber when that half drifts;
  - an account with polling off is one dashed row with a Turn on button;
  - accounts have user names; two accounts with one name are told apart by their ID's last 4 characters.
- Dropdown tabs: Accounts, Projects, Ports, System, Diagnostics. A tab appears once its wave is built. A problem line links to Diagnostics; while offline, a banner says figures resume when the network is back.
- Settings is one window, opened by Settings… in the dropdown's footer, with a toolbar of two tabs in the macOS settings style, both grouped forms:
  - Profiles edits each profile: name, color (a swatch that opens the palette), hotkey, Open terminal and Remove. It names the Claude Desktop in use and offers Find profiles again…;
  - General is the closed list of settings: the idle fetch interval, whether CPU and memory show, the active window in days, the git path, the app that opens profile terminals, warning notifications, and, in release builds, daily update checks with a Check now button.

  The profile name is the only name the user edits. An account card is titled by the names of the profiles that expect its account, joined with "+", and its menu's Edit profile… opens the Profiles tab. An account no profile expects, as in a wrong-account warning, keeps the name discovery gave it.

  The System tab shows only CPU and memory. Watched folders are edited in the Projects tab.
- First run: discovery, then confirm, then add watched folders.
- "Active" means changed within 7 days, adjustable.

### Reliability

- Safe mode after 2 launches in a row that ended within 30 s without a clean quit. Safe mode runs no source and shows one item that says why, with Copy diagnostics and Start normally. `launches.json` keeps the last 10 launches.
- Versioned settings in `settings.json`, backed up to `backups/` before each migration (version 1 was `profiles.json`; version 3 adds watched folders; version 4 adds merging, notifications and update checks, all off, and later the terminal app, unset; an added field with a default needs no new version). A newer or unreadable file is refused and left untouched.
- Each source runs on its own queue. A pass running past 10 s marks the source timed out, and no second pass starts until it returns.
- Child processes run in their own process group, are killed as a group at their timeout, and are counted while alive; Diagnostics shows any still alive.
- Parsers never crash on external data.

### Diagnostics

- per-source state and the last 20 transitions;
- the session-to-profile table;
- each profile's strings, Keychain item names and dates, and hashed account IDs;
- the default state file's account history;
- each watched checkout with its worktree and branch counts and any git problem;
- orphan items;
- live child processes;
- crab-mon's own CPU time, memory footprint and wakeups;
- versions: app, macOS, architecture, locale, signing team, git (from W6), Desktop's path and version, and Claude Code's version from live sessions, split into CLI and in Desktop.

The report is redacted: the home folder shows as `~`, account IDs as short hashes, and no token, email or config text appears. Copy diagnostics copies the same text.

## 6. Rejected alternatives, each with its reason

- **Refreshing tokens in crab-mon:** it can sign Claude Code out, and it writes the user's credentials. Renewal through Claude Code was rejected too, and later accepted as an opt-in: the author uses only Desktop, with its menu bar icon off, which leaves no other source.
- **A Keychain ACL grant ("Always Allow" for crab-mon):** Claude Code's rewrites drop it, and it is a write outside crab-mon's folder.
- **Local JSONL logs as the usage source:** they miss Desktop and web usage, and they can be many GB.
- **The statusline `rate_limits` hook (contested):** figures arrive only while a session renders, and it writes each Code dir's `settings.json`.
- **A statusline hybrid (contested):** the same writes, and two sources to reconcile.
- **Migrating (moving and renaming) existing dirs:** it breaks outside references (shell aliases, plugin files, URL handlers), and it needs a crash-safe log and a guarded undo.
- **Migrating into or out of the default slot:** the Keychain item cannot move.
- **Tracking PIDs from launch:** it fails for instances started elsewhere and after a crab-mon restart.
- **A renamed copy of Claude.app:** it breaks the code signature and auto-update.
- **Recursive repo discovery with a skip list:** it walks dependency trees, and the skip list rots.
- **libgit2, or a hand-written `.git` reader:** a C dependency, or a reimplementation that breaks on packed-refs, reftable and `commondir`.
- **Event-driven `git status` while closed:** nobody sees it, and nested agent worktrees flood events.
- **Matching ignore rules in crab-mon:** it amounts to a hand-written gitignore engine.
- **Disk sizes:** not needed.
- **A startup contract probe:** it can't probe most internals, and it duplicates per-source health.
- **A user-overridable adapter file:** it can redirect tokens and spawn arbitrary binaries, it shadows shipped fixes, and most internals are algorithms, not data.
- **Reading process environments for session mapping:** they hold tokens, and session files plus process ancestry give the same mapping.
- **A privileged helper for other users' ports:** a root daemon only to name sockets.
- **Counting other owners' listeners:** it needs a second port mechanism.
- **Forking CodexBar:** profiles, switching and project monitoring don't fit its structure.
- **Dropping Mac load in favor of Stats (contested):** the user wants it, and it is the cheapest source.
- **`MenuBarExtra`:** three independent items with their own popover sizing are hard to drive from it.
- **Rust with Tauri:** a webview per popover costs tens of MB.
- **Rust with AppKit bindings:** no SwiftUI, and hand-written Objective-C bridging.
- **The Mac App Store:** the sandbox forbids reading other processes and other apps' files, and spawning `security`.
- **Polling on by default:** a terms risk the user hasn't chosen.
- **A go/no-go gate before part 2 (contested):** the user wants it all built.
- **Separate status items for usage, resources and work:** first chosen so the notch could hide only part of the app. Reversed by the author in W8, who kept only usage and resources in the bar; drawn as rings, the item is under half its former width.
- **Percentages in the menu bar:** the author chose rings over figures in W8. Mocked and set aside: twin level bars, stacked meters, and battery capsules with a CPU trace.
- **A per-process "language servers" group:** a name list that rots.
- **A popover in a helper process that quits on close:** it would give back the memory each tab's first drawing leaves, but it costs a few hundred milliseconds per opening and an IPC boundary for every view. The author restated the closed budget instead in W8.
- **One closed-state footprint figure of 60 MB:** it assumed memory returns when the dropdown closes. Apple's frameworks keep what each tab's first drawing allocates, so the 9 h trace reached 76 MB with no leak.
- **An open-dropdown footprint limit on the peak:** every opening holds graphics buffers sized to the window for under 2 s, which no view change avoids. A smaller popover shrinks the burst but shows less at once, so the author chose to measure from 2 s after opening instead in W8.

## 7. Open questions

- **The review did not converge.** Round 4 still had 20 majors, all answered. No clean round has been run on the final concept. Re-review the design, once it is written, before or during the build.
- **Contested, kept by the user:**
  - Mac load duplicates Stats (simp-2-3).
  - The statusline `rate_limits` could replace the endpoint or complement it while sessions run (simp-3-1, inv-4-3).
  - The usage item shows weekly, not the limit closest to running out (comp-2-9).
  - Part 2 has no go/no-go gate (simp-4-1).
- **Resolved by the first build task** (see `probe-findings.md`; still open: the silent read for npm, Homebrew and embedded installs, `oauthAccount` after `/logout`, and the statusline payload):
  - Is the `security` read silent for each install method?
  - What are the overflow and write-check items?
  - The token lifetime.
  - Do embedded sessions write `oauthAccount` into the default state file?
  - Does `oauthAccount` survive `/logout`?
  - Does per-instance theming exist?
  - The CLI process names per install method.
- **Terms of service:** whether Anthropic's consumer terms allow third-party use of the usage endpoint. Polling stays opt-in until this is known.
