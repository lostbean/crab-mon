# First build task: probe findings

Run `swift run crab-probe` to repeat these checks on any Mac. It prints only yes/no answers, names, dates, sizes and short hashes.

First run: 2026-12-13, macOS 27.2.1, arm64, Claude Code native install 2.1.346, Claude Desktop with two instances.

| Question (brief §4) | Finding | Consequence |
|---|---|---|
| Is the `security` read silent? | Yes for every Claude credential item. Each read takes 15–25 ms and shows no prompt (native install). | The read path stands. npm, Homebrew and Desktop-embedded installs are still untested; the nightly CI job and the fixtures cover them. |
| What are the `-overflow-*` and `-write-check` items? | The overflow items are not JSON and are the same size as each other. The base item held the complete JSON credential. `-write-check` is not a credential. | The reader uses the base item only. A base item that is not JSON shows `contract changed`. Overflow and write-check items are ignored. |
| How long does a token last? | `expiresAt` is 8.00 h after the item's last refresh, on every item that was not rewritten for other reasons. The base item also stores MCP logins, so its modification date moves for other reasons too. | Lifetime is under 24 h, so the claim "without opening a session" is dropped. Usage stays live for accounts used through Claude Code in the last 8 h. Older figures are stale and show their age. |
| Do embedded sessions write into the default state? | Yes, by strong evidence. Both Desktop instances' embedded sessions write session files into the default config dir (`entrypoint=claude-desktop`), and the default state file and its siblings have held the Desktop accounts. | The default profile's Code-half account check shows "shared with Desktop" while embedded sessions run. Sessions are told apart by `entrypoint` and by process ancestry. |
| Does `oauthAccount` survive `/logout`? | Not tested: it needs a real sign-out. | Keychain item presence (name and date) stays a second signal. This is a manual exam in W3. |
| What shape is the statusline `rate_limits` payload? | Not tested: it needs a rendering session. | Contested alternative only, so nothing is blocked. |
| Does per-instance Desktop theming exist? | No. `config.json` carries only `darkMode` and `userThemeMode` (light or dark). | The Desktop theme feature is dropped, along with its outside write. |
| What are CLI process names? | The native install runs `~/.local/share/claude/versions/<semver>`, so the kernel name is the version and argv[0] is `claude`. The Desktop-embedded CLI runs `<data-dir>/claude-code-fixed/a/claude.app/Contents/MacOS/claude`, with kernel name `claude`. | Sessions are classified by exe path glob and argv[0], never by kernel name. |
| Bonus | Newer credential items carry `claudeAiOauth.accountUuid`. | Orphan items can be tied to an account in Diagnostics, as a hashed ID. |
| When does Desktop save usage? (2026-12-22) | Desktop's code appends its own usage figures to `plan-usage-history.json` every 5 min, or 15 min when its icon was not opened in the last half hour, and stops once the icon has not been opened for a number of hours set by Anthropic's server. With the icon turned off (`preferences.menuBarEnabled` false in `claude_desktop_config.json`) it saves nothing. On the author's Mac both files stopped 7.7 days earlier, when both icons were last opened. Samples carry the organization, `fh` and `sd` percentages and no reset times; the author's hold no `fh`. | Desktop is the first usage source, and an account without a current source says to click Desktop's icon. |
