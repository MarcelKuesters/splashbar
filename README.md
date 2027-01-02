# SplashBar

**Language: English | [Deutsch](README.de.md)**

A tiny macOS menu bar app to control a local [Splash](https://github.com/incoai/splash)
inference server: start/stop/restart the `launchctl` service, watch the model's
GPU memory footprint, see the model that is actually loaded, switch between
published Splash releases, and jump straight to the built-in chat page.

The status dot in the menu bar does the talking:

| Dot | State | Meaning |
|-----|-------|---------|
| 🟢 green | serving | model loaded, answering requests |
| 🔵 blue | idle | loaded but unloaded to save memory (re-loads in ~5 s) |
| 🟠 orange | loading | server up, pulling the model in |
| ⚪ gray | stopped | agent stopped, memory freed |

The menu below is shown in German because that is SplashBar's development
language; all menus follow the macOS system language and are localized in
seven languages (de, en, fr, es, ja, zh, ru).

![The SplashBar menu](docs/menu.png)

## Why SplashBar exists at all

SplashBar grew out of daily work with the **Hermes agent** — built to form a
stable pair with **Splash** as the local inference server. The reason:
Hermes' own backup feature didn't convince me, and when a Python-venv
environment got shot or the agent was stuck in an LLM loop, manual recovery
was simply too slow. In an emergency every minute counts — SplashBar cuts
recovery down to seconds, so an incident barely becomes production downtime.

If the Hermes agent should ever be *completely* broken: Splash keeps running
and the **emergency chat in the browser** takes over — you can even use it to
repair the agent with its own help. Together that makes a solid local agent
that, with Qwen4-35B-A3B, is no longer too dumb to handle my daily tasks. :-)

## What it does

- Is the safety belt for the **Hermes agent**: hourly APFS snapshots,
  one-click recovery in seconds — exactly what I was missing in Hermes' own
  backup feature (broken Python venvs, endless manual fiddling in an
  emergency)
- Emergency fallback: if Hermes stops working entirely, Splash stays up and
  the browser emergency chat helps you get back on your feet
- Shows the Splash server state in the menu bar (● green = serving, blue = idle,
  orange = loading model, gray = stopped)
- Reads the real memory footprint via `footprint(1)` — the model lives in
  GPU/phys_footprint, not in RSS
- Start / Stop (frees RAM + VRAM) / Restart without opening Terminal
- **Crash watchdog** restarts the server automatically after an unexpected
  crash (backoff against crash loops); two LaunchAgent modes: SplashBar
  manages the agent (default) or **"External agent — read-only"** when you
  maintain it yourself and want SplashBar to never write your plist.
  Quitting still stops the external server — a `KeepAlive` agent respawns it
  right away and reloads the model — so SplashBar asks for confirmation first
- Opens the chat UI at `http://127.0.0.1:8080` and the server log
- Downloads models from Hugging Face with live progress and SHA-256
  verification — each download fetches the complete package (the GGUF, its
  vision projector and the family's DFlash2 draft — for Qwen4 that lives at
  incoai) and places it in the standard Hub cache, where Splash finds it
  even offline. The catalog ships Qwen4-35B-A3B (1M-token context) with
  folder-split packages; the model picker derives `:VARIANT` ids from
  snapshot subfolders as well. Beyond the TSV mirror it lists
  Qwen4-35B-A3B-Uncensored (AtomicChat's edit of Qwen4) with root-level
  split shards; the picker collapses the split suffix from their file
  names. Download sessions ignore the URL cache: an interrupted transfer
  no longer poisons its retries.
- Selects the model ID passed to `splash serve --model`
- Chooses the context size passed to `splash serve --max-context` (auto = the model's native window)
- Optionally passes an API key and an allowed host to the server
- Shows the Splash version **actually running** (the line refreshes whenever
  the menu opens and flags a stale server after e.g. `brew upgrade`), and can
  switch between the globally installed Splash and published stable GitHub
  releases; release versions are downloaded to `~/.splashbar/splash-versions`
  and used by SplashBar only, without touching your PATH. Versions bundled
  with the app run straight from the bundle — the standard version is always
  available, no download, no network; additional versions (newer releases or
  older ones for testing) the user can download on demand into
  `~/.splashbar/splash-versions`
- **Keeps Splash up to date on its own**: a daily check compares your version
  with the latest published Splash release; newer ones download in the
  background (SHA-256 verified) and wait in the menu as a one-click entry —
  the switch itself always asks first, so you can finish running requests
  before the server restarts. Cleaning up the replaced version is an opt-in
  checkbox, never automatic. Toggleable in Settings
- Shows the model that is currently loaded (live, from the server's `/v1/models`)
- Shows the SplashBar version at the top of the menu
- Keeps a working state of Hermes, Splash and the models on disk — automatic
  APFS snapshots (copy-on-write, so they take no extra space) plus a TAR
  export for the worst case; one click restores the last known-good state
  in about 20–30 seconds
- Lets you move the model cache itself (the Hugging Face directory Splash
  reads, passed as `HF_HUB_CACHE`) in the settings

No dependencies, no installer, no daemon of its own — a handful of Swift
files, built with the Swift toolchain that ships with macOS.

### How it relates to Splash's own menu bar app

Splash's own macOS app [is getting a native menu bar menu](https://github.com/incoai/splash/pull/699):
an open pull request replaces its window-style panel with AppKit's
`NSStatusItem` + `NSMenu` — the standard macOS menu, with drag-to-select and
keyboard navigation — and adds a Start item for the last-picked (or only) model.
SplashBar is a separate app that needs none of the Splash UI — it only drives
the `splash` executable and opens the chat page in your browser. Use both, or
just SplashBar if you prefer one compact native menu with the four-state
status dot, the real memory footprint, version switching, and model
backup/restore.

## Requirements

- macOS 26.4+ (matching the Splash engine)
- [Splash](https://github.com/incoai/splash) — **SplashBar ships with Splash
  1.9.2 bundled**: the bundled version is the standard and runs straight from
  the app bundle, no pre-install, no download, no network needed. Alternatively
  point it at a Splash already installed and running as the launchd agent
  `local.llm.splash`, or pick stable GitHub releases in the version menu —
  SplashBar manages those copies in `~/.splashbar/splash-versions` without
  touching your PATH
- Each release ships **two DMG variants**: `SplashBar.dmg` bundles Splash 1.9.2
  (recommended — works offline right away) and `SplashBar-Lite.dmg` ships the
  app alone (~1 MB, no bundled runtime) for people who run Splash via
  Homebrew or their own agent; the Lite app downloads versions on demand
  through its version menu, and offers the latest release by itself when no
  Splash is installed
- `footprint` tool from Apple's `dev-tools` package (for the memory readout;
  without it the app still works, just shows no number)

## Build & run

```sh
bash build.sh            # builds /Applications/SplashBar.app + launch agent, starts it
```

The build script also (re)registers the `local.splashbar` LaunchAgent so
SplashBar auto-starts at login, and keeps the splash agent's `RunAtLoad`
in sync with the app's **Launch at login** setting — with it off, the splash
executable no longer starts at login on its own; the menubar app remains the
only controller of the splash executable.

### Configuration

Open **Settings …** from the SplashBar menu to configure your Splash
installation. Settings are saved for the current macOS user and take effect
without rebuilding the app. [The full reference for every setting](docs/SETTINGS.md)
([German](docs/SETTINGS.de.md))
covers where each one applies and how "Save" propagates to the LaunchAgent.

| Setting | Default |
|---------|---------|
| Launch at login | Matches what is on disk — also gates the splash executable's auto-start at login |
| Update Splash automatically | On — daily check, background download, switch only after confirmation |
| Server URL (chat and API health check) | `http://127.0.0.1:8080` |
| Splash LaunchAgent label | `local.llm.splash` |
| Splash LaunchAgent plist | `~/Library/LaunchAgents/local.llm.splash.plist` |
| Splash log | `~/Library/Logs/Splash/splash.log` |
| Status refresh interval | 5 seconds |
| API request timeout | 2 seconds |
| Idle memory threshold | 3 GB |
| Splash model ID | Read from the LaunchAgent; empty until configured |
| Context size (--max-context) | Auto — the argument is left out |
| API key | None — travels as `SPLASH_API_KEY` (Splash 1.8.0+) or `--api-key`, stored in the Keychain |
| Allowed host (--allowed-host) | None — the argument is left out |
| Additional model search folder | None |
| Model cache directory | `~/.cache/huggingface/hub` (the Hugging Face default) |

The server URL is shared by the chat shortcut and the `/v1/models` health
check. Paths may start with `~` to refer to your home directory. Choose a
suggested model or enter a custom repository ID such as
`mlx-community/Qwen3.8-27B-4bit` in the editable model field.
Saving a new model or a different context size updates the configured Splash
LaunchAgent. If the server is already loaded, SplashBar asks: restart it to
apply the changes immediately, or save the changes and apply them the next
time the server starts, without interrupting the running instance. If the
server is stopped, the LaunchAgent is prepared and the next **Start**
action starts it.

The context size caps the window available per conversation; `Auto` lets
Splash keep the model's native window when memory allows and is not written
to the LaunchAgent at all.

The API key and the allowed host are optional. When set, they are written to
the Splash LaunchAgent — for Splash 1.8.0+ the key travels as the
`SPLASH_API_KEY` environment variable (invisible to `ps`), on older versions
as an `--api-key` flag; when empty, nothing is written. The key itself is
stored encrypted in the macOS Keychain (not the plaintext settings file) and
is sent as an HTTP header from inside the app — it never appears in a command
line where other processes could read it with `ps`.

Saving settings no longer clobbers hand-maintained configuration (since
1.4.11): `--host`, `--allowed-host` and the key carrier are only rewritten
on a real change. If the key lives only in the LaunchAgent plist and the
app's field is empty, the app probes without it first — the status dot turns
orange even though the server runs; enter the key in the app field once and
the health check sends it as an `x-api-key` header.

The model list scans the Hugging Face cache used by Splash (`HF_HUB_CACHE`,
`HF_HOME/hub`, or `~/.cache/huggingface/hub`) and LM Studio's
`~/.lmstudio/models` folder. An optional additional folder can be entered in
settings or selected with **Browse …** in the folder picker; the model
lists are rescanned immediately after choosing it. It is scanned alongside
those standard locations. Models found in these folders are listed by
repository ID. The selector is one list headed with the installed Splash
version: every model found on this Mac appears in it, and the compatibility
verdict is shown on each entry — legacy `*-Splash` packages, for example, are
marked incompatible with Splash 1.3.1 or newer, other discovered repositories
as unverified unless they are one of the built-in model suggestions. A local
folder being found does not by itself guarantee that its model format is
supported by the installed Splash version. A separate editable field accepts
a custom repository ID.

The **Model cache directory** setting controls where the model files actually
live: it is written to the Splash LaunchAgent as `HF_HUB_CACHE`, so Splash
downloads and reads its models there instead of in the Hugging Face default.
An empty field uses the default. Moving the directory is a one-time step —
existing model files must be copied or moved there (or restored from a
backup) before the next model load.

**Choose Splash version …** loads the stable releases from the official
GitHub Releases API. The first entry is the Splash installed on your system
(for example via Homebrew), checked against the `splash` executable on your
PATH; the remaining entries are stable releases that include the macOS ARM64
runtime archive and its SHA-256 checksum. If the release list cannot be
loaded (no network, or GitHub is down), SplashBar lists the versions already
installed in `~/.splashbar/splash-versions` instead; versions that are
installed locally are marked `(installed)`. Selecting a release version
downloads the archive (with a progress bar) and extracts it to
`~/.splashbar/splash-versions/<version>` — nvm-style, with every version
kept side by side for later switching. SplashBar uses these local copies
internally only; nothing else on your system, including your PATH, is
modified. SplashBar asks before the switch and restarts a loaded server
afterward; a stopped server remains stopped. Check model compatibility before
switching; Splash 1.3.1, for example, no longer loads the older `*-Splash`
packages. After confirming a version change, SplashBar shows a progress window. While
the archive is being downloaded the window offers a **Cancel** button;
confirming the cancellation aborts the download, deletes the partially
created `~/.splashbar/splash-versions/<version>` directory, and keeps the
previously active Splash version selected. If the operation fails, the window
points to a detailed log with command output and the application stack trace
in `~/Library/Logs/SplashBar/`.

### Hermes backup & restore

SplashBar keeps a working state of Hermes, Splash and the models on disk —
via APFS snapshots (copy-on-write: fast, no extra disk space) and via a TAR
archive for the worst case.

**Automatic snapshots (opt-in):** off by default. The **Automatic
snapshots** item in the **Backup** submenu (checkmark = on) turns the
automatic backup on; the app then creates a local snapshot of the data
volume every hour, plus a daily anchor. The last 24 hourly and 7 daily
snapshots are kept. On the first activation the app runs a self-test
(create, mount, check, delete a snapshot); if it fails, the hint names
the concrete cause — a denied mount means Full Disk Access is missing
(the dialog explains the re-grant steps), otherwise (e.g. a VM without
real APFS) it points at the volume. Details are in the **Backup log**;
switching the item off and on again repeats the self-test. Turning it
off stops future snapshots only — existing ones stay restorable.

**What is protected:** `~/.hermes`, `~/.splashbar`,
`~/Library/Application Support/splash` and the model cache
(`~/.cache/huggingface` by default) — the complete Hermes and Splash setup
including the downloaded models.

**Menu:** all backup actions live grouped in the **Backup** submenu (its
own separator-delimited block in the main menu, opening like “Show
log”):

- **Automatic snapshots** — turns the automatic snapshot backup on or off
  (checkmark = on; shows the age of the last automatic snapshot). Off by
  default.
- **Last known good** (last entry in the submenu) — restores the last
  snapshot that passed the health checks (gateway + Splash server). One
  click, confirmed, done: the restore runs in two phases — phase 1 copies
  from the mounted snapshot into a staging directory while the system
  keeps running (no race with live writers), phase 2 stops the services,
  moves the current state to a quarantine (`~/.splashbar-quarantine/restore-<timestamp>`,
  kept as a rollback path — only the most recent one remains) and swaps
  the staged copy in with plain renames, then
  restarts the services and verifies health. Downtime: seconds, not
  minutes.
- **Reset folder or app …** — restores a single folder, app, or file
  from a snapshot. Pick the snapshot, then browse the snapshot directly
  in a file dialog — Time Machine style, you see what was there at that
  point; even already-deleted folders are still visible and selectable.
  The selection is reset in place: the folder itself is never moved. The
  current content is saved to a temporary quarantine first, then the
  snapshot state is rsynced over it — an exact rollback: newer files are
  removed too (they sit in the quarantine until the operation ends). If
  the reset fails, the app rolls back automatically from the quarantine;
  on success the quarantine is removed again — nothing is left behind.
  Hermes and Splash keep
  running unless the folder belongs to their state. Excluded: the home
  folder and any ancestor (they contain the quarantine — a reset would
  run into itself), plus system paths and external volumes.
- **Snapshots …** — lists every available snapshot with its age; you can
  restore any of them.
- **Back up now** — takes a snapshot immediately (and sets the "last known
  good" anchor when everything is healthy).
- **Export state …** — TAR archive of the whole state into
  `~/SplashBar-Backups/` (for transport, or the case where APFS itself
  caused the damage). Without the ~20 GB of models by default, optionally
  included.
- **Restore state …** — pick a TAR archive in a file dialog and restore it
  (the counterpart of "Export state …"): the same two-phase flow with
  quarantine safety as the snapshot restore. The worst-case path — new
  disk, new Mac, no snapshots left — and for playing back a backup copied
  from an external drive.
- **Backup log** — protocol of every snapshot, restore and export action
  (`~/.splashbar/backup.log`), with a "Clear log" button.

**Permission:** Mounting a snapshot for a restore requires **Full Disk
Access** for SplashBar (System Settings → Privacy & Security → Full Disk
Access). After every app update macOS must re-confirm the grant — this is
not a serious security risk, just read access to your own data volume.
If the permission is missing, the restore shows a dialog with
step-by-step instructions; there is deliberately no workaround around it
(a launchd job runs as the same user and hits the same macOS control).

**Headless CLI** (e.g. when the app itself is down):

```sh
/Applications/SplashBar.app/Contents/MacOS/SplashBar --status
/Applications/SplashBar.app/Contents/MacOS/SplashBar --self-test
/Applications/SplashBar.app/Contents/MacOS/SplashBar --snapshot
/Applications/SplashBar.app/Contents/MacOS/SplashBar --restore-dry
/Applications/SplashBar.app/Contents/MacOS/SplashBar --check-update
```

`--restore-dry` walks the complete restore chain (mount the snapshot, copy
every path to a temp dir) without changing anything — ideal to verify the
chain works before you actually need it.

A Time Machine backup to an external drive remains a sensible third,
Mac-independent level — the snapshots here live on the data volume and do
not help if the drive dies.

## Uninstall

```sh
launchctl bootout gui/$(id -u)/local.splashbar
rm ~/Library/LaunchAgents/local.splashbar.plist /Applications/SplashBar.app
```

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Bug reports and feature requests are
welcome — open an issue, especially if your Splash install lives at a
different port or label.

## License

MIT — see [LICENSE](LICENSE).
