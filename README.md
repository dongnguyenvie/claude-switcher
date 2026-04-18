# Claude Switcher (macOS)

Native SwiftUI app for running multiple Claude Code accounts on one Mac. Swap
the active `~/.claude.json` in a click, launch per-account terminals via a
shell alias, and import existing `~/.claude-*` dirs from other setups.

![Claude Switcher main window](docs/screenshot.png)

## Features

- **Account switching** — swap `~/.claude.json` + `~/.claude/` between saved
  slots. The outgoing account is auto-saved back to its slot first, so no
  session state is lost.
- **Add Account** — creates `~/.claude-<slug>`, opens Terminal with
  `claude auth login` then the REPL, and auto-imports the new slot the
  moment the directory reaches viable state (~22 KB `.claude.json` +
  `sessions/` populated).
- **Terminal alias** — per-account shell alias
  (`alias claude-<name>='CLAUDE_CONFIG_DIR=~/.claude-<name> claude'`)
  installed/removed from `~/.zshrc` with idempotent marker comments.
- **Import** — from a detected `~/.claude-*` directory, an arbitrary
  directory, or a `.zip` archive previously produced by Export.
- **Export** — zip a slot into a shareable archive (config + home dir +
  manifest).
- **Usage readout** — runs `claude /usage` against each account's native
  `CLAUDE_CONFIG_DIR` (where the keychain entry actually lives) and parses
  session / week limits.
- **Menu bar** — compact dropdown with current account, one-click switch,
  next-account rotation, and sync-sessions.

## Requirements

- macOS 13 Ventura or later
- Swift 5.9+ toolchain (Xcode 15+ or Command Line Tools)
- `claude` CLI on `PATH` (Claude Code ≥ 2.1)

## Build & run

```bash
cd ClaudeSwitcherApp
swift run -c release
```

For a bundled `.app`:

```bash
./scripts/build.sh            # → build/ClaudeSwitcher.app
./scripts/build.sh --open     # build and launch
./scripts/build.sh --install  # build and copy to /Applications
```

The script compiles in release mode, assembles the bundle with `Info.plist`,
and ad-hoc code-signs it.

## First launch

If `~/.claude.json` already exists (you've used `claude` before):

1. Click **Save current as…** to import your active session as the first slot.

If this is a fresh Mac:

1. Click **Add Account** → give it a display name (e.g. *Nolan Account*).
2. A Terminal window opens running `claude auth login`; complete OAuth in the
   browser, paste the code, then let the REPL finish first-run init.
3. The slot auto-imports when the dir is populated. Type `/exit` or close
   the window.

## How data flows

```
~/.claude.json            ← live config the CLI uses
~/.claude/                ← live session/project state
~/.claude-<name>/         ← per-account native dir (keychain is bound here;
                            always the dir actually authed against)
~/.claude-accounts/       ← app storage
  ├── <name>.json         ← slot copy of .claude.json
  ├── <name>-dir/         ← slot copy of the home dir (minus caches)
  ├── <name>.usage.json   ← cached usage readout
  ├── .current            ← marker for the currently-active slot name
  └── .current_index      ← rotation index (compatible with claude-next.sh)
```

Switching copies the outgoing slot back first, then restores the target.
Alias usage operates directly on `~/.claude-<name>/` without touching the
live `~/.claude.json` — so you can run multiple accounts from different
terminal windows concurrently.

## Keychain binding

Claude Code derives the keychain service name from a SHA-256 of
`CLAUDE_CONFIG_DIR`. That means credentials are tied to the **path** they
were authed against. The app preserves this by:

- Keeping the original `~/.claude-<name>/` dir around (never deleted on
  import).
- Running `/usage` against `~/.claude-<name>/` rather than the slot copy.
- The alias always sets `CLAUDE_CONFIG_DIR=~/.claude-<name>`.

Copied slot dirs under `~/.claude-accounts/` carry no credentials — they're
scaffolding for the swap.

## Layout

```
Sources/ClaudeSwitcher/
├── ClaudeSwitcherApp.swift       # App entry: WindowGroup + MenuBarExtra
├── Models/
│   └── Account.swift
├── Services/
│   ├── AccountManager.swift      # Slot CRUD, switching, sync, Add Account
│   ├── ImportExportService.swift # Detection, directory/zip import, export
│   ├── LoginLauncher.swift       # Opens Terminal via .command file
│   ├── AliasService.swift        # ~/.zshrc alias install / uninstall
│   └── UsageService.swift        # PTY-driven `claude /usage` parser
└── Views/
    ├── MainWindowView.swift      # NavigationSplitView + toolbar
    ├── AccountListView.swift     # Sidebar rows
    ├── AccountDetailView.swift   # Detail pane
    ├── AliasCardView.swift       # Per-account alias install UI
    ├── MenuBarContent.swift      # Menu bar dropdown
    ├── AddAccountSheet.swift     # Display name → slug preview
    ├── SaveAccountSheet.swift    # Save current / rename
    ├── ImportSheet.swift         # Name chooser for imports
    └── FirstRunView.swift        # Empty-state
```

## Notes

- All filesystem work lives in `AccountManager` and `ImportExportService` —
  no shelling out to bash for the core operations.
- Data layout is identical to the original shell scripts in
  `../claude-code-multi-account-switch/`, so the app and the CLI scripts
  coexist safely; either can drive the other's slots.
- Terminal launches use a temporary `.command` file in
  `/tmp/claude-switcher/` rather than AppleScript, so Add Account works
  without triggering the macOS Automation permission prompt.
- Heavy file copies on switch run on a detached task so the UI stays
  responsive (no beachball on Activate).
