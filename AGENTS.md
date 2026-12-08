# XTools

A macOS menu-bar app that hosts a growing collection of small system utilities, one per tab. Each tool is isolated in its own folder; the shell (menu bar + settings-style window) is shared. The visual language is lifted from the sibling app **AnyDrag** so the two read as one family.

## Tech Stack
- Swift 5.9, macOS 13.0+. AppKit shell (menu bar, window controller); the UI is SwiftUI hosted in an `NSHostingController`.
- XcodeGen (`project.yml`) generates the Xcode project.
- Sparkle (auto-update) + Aptabase (anonymous analytics) — both wired up but **inert/placeholder** until real keys/feed are configured (see below).
- Not sandboxed (`com.apple.security.app-sandbox = false`) — required to enumerate and signal other processes and read LaunchAgent/Daemon plists.
- Localized: English + Simplified Chinese (`Localizable.strings` + `LocalizationOverride`; SwiftUI reads them through the `L(_:)` helper).

## Architecture
```
XTools/Sources/
├─ App/        main.swift · AppDelegate · MenuBarController · UpdateController
├─ Core/       FileLog · LocalizationOverride · Preferences · Analytics · LLM · Input (hotkeys, Accessibility)   (shared infra)
├─ UI/         AppChrome (visual language) · MainWindowController + MainView ·
│              GeneralPage · AboutPage · XTool (protocol) · ToolRegistry · AppState
└─ Tools/
   ├─ LaunchManager/   ← the first tool, fully self-contained
   └─ PopBar/          ← placeholder page only: Pop Bar moved to the standalone QDuo app
```

### The tool abstraction (how to add a tool)
1. Create `Sources/Tools/<Name>/`.
2. Implement `XToolModule` on a `<Name>Tool` class: a `static let info = ToolInfo(id:titleKey:symbol:color:group:)`, optional `pageVisibilityChanged(_:)` for work that feeds the page (see below), optional `activate()`/`shutdown()` for app-lifetime background work (rare), and `makeRootView()`.
3. Add one `ToolEntry` to `ToolRegistry.all`.

Tools are compiled-in "plugins" the user adds or removes in **General › Tools** (persisted by `ToolSelection`, key `tools.enabled.v1`):
- A tool that is not added is **never instantiated** — no store, no timers, no system hooks, no sidebar row, no Dashboard card (the Dashboard gates each card *and its scan* on the owning tool id). That is why the sidebar/settings read the static `ToolInfo`, never an instance.
- Adding at runtime: `AppState.setAdded` creates the tool and calls `activate()`. Removing: calls `shutdown()` and drops the instance. So `shutdown()` must stop **everything** the tool started (and anything holding an unretained pointer to the tool's objects must be torn down before they are released).
- First run (key absent): every tool counts as added, to keep the old behavior. Once the user has chosen, a tool shipped later is **not** added until they switch it on.
- Code outside a tool must look tools up with `appState.tool(for:)` and handle `nil` (e.g. the menu bar's ROG section).

**A page that is not on screen does no work** (the user's rule, restated 2026-12-08). "On screen" = the
tool is the selected sidebar item AND the window is really visible (not closed — closing only orders it
out —, minimised, fully covered, display asleep, session inactive); `AppState.updateVisiblePage` computes
it from `MainWindowController`'s occlusion/sleep tracking and calls the tool's `pageVisibilityChanged(_:)`.
- Scans, polling, hardware/IOKit watching and update checks that only feed the page start on `true` and
  stop on `false` — never in `activate()`. A page's periodic refresh uses `.refreshWhileOnScreen(every:)`,
  never `Timer.publish(...).autoconnect()` + `.onReceive` (that kept firing with the window closed).
- `activate()` is only for work whose job is not the page: ROG Keyboard (keeps the keyboard's profile in
  step), the Tmux hotkey palette, Guardian rules (opt-in; idle with no rules).
- Why it matters: on 2026-12-08 the Device Tree, running with its window closed, rescanned every USB /
  audio / camera device 11 times in 90 s for a phone flapping on USB, shortly before an IOUSBHostFamily
  kernel panic.

The sidebar, routing, and lifecycle are all driven by the registry — the shell never hard-codes a tool. `AppState` owns the added tool instances and the current `SidebarItem` selection. The built-in **General** and **About** pages sit below the tools.

### Launch Manager (first tool)
Finds and cleans up "ghost" background processes left running after an app is quit (e.g. Baidu Netdisk's `netdisk_service`), manages LaunchAgents/Daemons, and runs user-defined **Guardian** rules.

- `ProcessScanner` — `sysctl(KERN_PROC_ALL)` + `proc_pidpath` (paths normalized to symlink-resolved real paths so every comparison is canonical).
- `LaunchInventory` — parses the three launchd dirs' plists directly (world-readable, so root daemons are inventoried too).
- `ResidualDetector` + `KnownApps` — groups helpers by owning `.app` bundle whose main app isn't running; classifies offender/benign/unknown (Apple system bundles and known updaters are marked benign, never auto-suggested).
- `GuardianReaper` — app-lifetime enforcer. Event trigger (NSWorkspace app-terminated) + 10s poll. Reaps **user-level** helpers only (SIGTERM→SIGKILL); root helpers are surfaced/counted but need the on-demand privileged path. Rules are **opt-in**, persisted per-tool via `GuardianRuleStore`.
- `ProcessReaper` / `PrivilegedRunner` / `LaunchControl` — kill (user direct, root via one admin password prompt), bootout, and disable-by-moving-plist-aside (never deletes; backs up to `.bak`).

**Scope (v1):** user-level continuous guardian + on-demand root cleanup (password prompt). Continuous *root* reaping needs a separately-installed privileged helper — deferred to v2.

## Build & Run
```bash
brew install xcodegen
xcodegen generate
scripts/run.sh                    # kill old → build → relaunch (Debug), always via `open`
scripts/run.sh --tab now-playing  # …and pre-select a tool tab (for screenshots)
# or: open XTools.xcodeproj  then Cmd+R
```
- The Debug build is `XTools-Debug.app` (bundle id `me.xueshi.xtools.debug`).
- Logs: `~/Library/Logs/XTools/XTools.log` (`tail -F` it).
- **Always launch via `open`**, never a raw-binary/`nohup` direct-exec — the latter comes up behind other windows and won't foreground cleanly. The window opens on launch regardless (no env var needed).
- To pre-select a tab for a screenshot: `open <app> --args --tab <tool-id>` (e.g. `--tab now-playing`). The app reads `--tab` from argv; the legacy `XTOOLS_TAB` env var still works too.
- Tests: `xcodebuild test -project XTools.xcodeproj -scheme XTools -destination 'platform=macOS'` (a second or two). The `XToolsTests` target is **not** hosted in the app — XTools installs global input monitors at launch, so a test host would wake all of that on every run. Files under test are compiled straight into the bundle instead, which means **a new file under test has to be added to the target's `sources` in `project.yml`**. Keep it to code that is pure calculation; anything needing the live app belongs in a UI check you hand the user.

## Release / CI
- `.github/workflows/build.yml` (modeled on AnyDrag): PRs to `main` and manual `workflow_dispatch` validate an unsigned universal build; pushing a `v*` tag does the full **sign → notarize → DMG → Sparkle-sign → appcast.xml → GitHub Release**. Steps degrade gracefully when secrets are absent.
- Cut a release with `scripts/bump-version.sh` (bumps `project.yml`, commits, tags `vYY.MM.<build>`), then push the tag.
- **Sparkle auto-update is wired**: dedicated EdDSA key (keychain account `xtools`); public key in `Info.plist` (`SUPublicEDKey`); private key is the GitHub secret `SPARKLE_EDDSA_KEY` (set). `SUEnableAutomaticChecks` is on; the feed is published to the GitHub release's `appcast.xml`.

### Secrets still required for a SIGNED public release (add in repo Settings → Secrets)
- `MAC_CERTS_P12_BASE64` + `MAC_CERTS_P12_PASSWORD` — Developer ID Application cert (.p12 → base64).
- `APPLE_ID`, `APPLE_TEAM_ID` (`584KQTRF3B`), `APP_SPECIFIC_PASSWORD` — for `notarytool`.
- Without these, a tag build still produces a DMG but **unsigned/un-notarized** (Gatekeeper-blocked → Sparkle updates won't install).

## Other placeholders
- `XTools/Sources/Core/Analytics.swift`: real Aptabase `appKey` (currently `A-XX-…` → inert).

## Conventions
- Truthfulness: only claim "works" for paths actually run & observed. Root continuous-reap is explicitly NOT implemented (v2).
- Data safety: never delete a plist — move it to `.bak`. Never auto-kill without an opt-in Guardian rule.
- Keep tools isolated: a tool owns its models/services/store/view + persistence inside its folder; `Core`/`UI` hold only shared infra.
