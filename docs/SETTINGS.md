# Settings Reference

**Language: English | [Deutsch](SETTINGS.de.md)**

SplashBar is a **controller** for a local Splash inference server — and it
brings the standard runtime along: Splash 1.9.2 is bundled under
`Contents/Resources/splash-versions/` and runs straight from the app, with no
separate install needed. It works on top of two independent subsystems, and
almost every setting belongs to exactly one of them:

```
        SplashBar app (menu bar)
         │                    │
   [launchd + plist]      [HTTP API]
   "who starts the       "how the app talks
    server, stops it,     to the running
    where it logs"        server: status, model, chat"
         │                    │
    Splash server on 127.0.0.1:8080
```

There are 15 settings in 6 groups.

## 1. App — "does SplashBar itself start at login?"

| Setting | Default | What it does |
|---|---|---|
| **Launch at login** | matches what is on disk | SplashBar's *own* LaunchAgent — `~/Library/LaunchAgents/local.splashbar.plist`, installed by `build.sh`. **Off:** the app unloads the agent and **removes the plist file** (booting out is skipped when the agent's process is the running app instance, which would terminate the app). **On:** the app recreates the file; it holds no user state (fixed label and executable path), so removing it loses nothing. The change takes effect at the **next login** — the agent is never bootstrapped from the running app, because that would start a second instance. **It also controls the LLM server:** the server agent's `RunAtLoad` key is kept in sync with this toggle (by the app on every save, on every refresh, and by `build.sh`), so the splash executable only auto-starts at login when the app starts too — and can supervise it. **Off** → the server agent stays on disk (it holds the serve configuration used by **Start**/**Stop**) but with `RunAtLoad=false`; the executable then starts only via the menu |

## 2. Connection — "where is the server?"

| Setting | Default | What it does |
|---|---|---|
| **Server URL** | `http://127.0.0.1:8080` | Target of the health check (`GET /v1/models`), the model picker, and the chat shortcut. **Important:** if the URL does not point at localhost/127.0.0.1, the LaunchAgent features (start, stop, model, context) are disabled with a warning — launchd can only manage local services |
| **API timeout** | 2 s | Time budget for the health probe (`URLSession`, timeout set in code). No 200 back within the budget → the server counts as not answering: the dot shows orange (loading) while the launchd process is alive, gray (stopped) once it is gone. Deliberately low, so a dead server is shown as such quickly instead of appearing slow |
| **Refresh interval** | 5 s | How often the app polls for status, footprint, and the loaded model. Larger = quieter, smaller = fresher |

## 3. Launch — "how does the server start?" (localhost only)

| Setting | Default | What it does |
|---|---|---|
| **LaunchAgent label** | `local.llm.splash` | The launchd service name — the address used for start/stop/status. Changing it requires the old plist to be removed first (otherwise the save is rejected) |
| **LaunchAgent plist** | `~/Library/LaunchAgents/local.llm.splash.plist` | The file that defines how `splash serve` is started — the only piece that survives reboots. SplashBar **rewrites** this file on every save — *except in **External agent — read-only** mode* (next row). Its `RunAtLoad` key follows the **Launch at login** toggle (group 1): **on** → the server starts at every login together with the app; **off** → the executable no longer auto-starts, and the menu's **Start** is the only way to launch it |
| **External agent — read-only** | off | For when the LaunchAgent should *not* be managed by SplashBar (e.g. your own wrapper script with `KeepAlive`, or a tailnet-wide `--host`). **On:** SplashBar **never writes** the plist — no `RunAtLoad` sync, no serve-argument/`KeepAlive` enforcement on save, no auto-repair. It reads the agent (status) and starts/stops it via `launchctl`; you maintain it. The crash watchdog is **off** in this mode. **Off** (default): SplashBar manages the agent as above. |
| **Update Splash automatically** | on | Daily check of the published Splash releases (at launch, then hourly attempts throttled to one successful GitHub API call per day, so restarts never hammer the API and an offline launch is retried). A newer version downloads in the background into `~/.splashbar/splash-versions` (SHA-256 verified) and appears as a persistent menu entry; **the switch always asks first** — the dialog warns that the server restarts and running requests are cut, and offers an opt-in checkbox to delete the replaced version afterwards (never automatic; only versions in `~/.splashbar` are ever deletable, never the bundle). The check is skipped in External agent read-only mode and for an installed global version — there you own the lifecycle. With the global version selected but no `splash` on your PATH (a fresh Lite install), the check offers the latest release instead |
| **Log path** | `~/Library/Logs/Splash/splash.log` | Where launchd writes the server's stdout/stderr (`StandardOutPath`/`StandardErrorPath`). "Open log" in the menu opens this file |

In addition, the **version selector** in the menu (a menu entry, not a
settings field) switches between the global Splash install on the user's PATH
(Homebrew, …) and stable GitHub releases, which are downloaded to
`~/.splashbar/splash-versions/<version>` and used by SplashBar only, without
touching the PATH. The selector lists the **three newest** GitHub releases
plus every installed and bundled version; older releases stay available
directly from GitHub if you need them. Versions bundled with the app
(`Contents/Resources/splash-versions/`) also appear in the selector (marked as
the standard) and run straight from the bundle — no download, works offline.
`~/.splashbar/splash-versions` is thus optional: it only holds additional
versions you download yourself (newer releases or older ones for testing). The
selection is stored with the settings but changes the LaunchAgent's executable
path directly — it never needs a "Save".

**Crash watchdog (managed mode only):** if the server dies unexpectedly
(running → stopped, without you pressing **Stop**), SplashBar restarts it
via `launchctl` — with a backoff (at most 3 attempts per 5 minutes, then
it shows "Splash crashed — restart failed") so a hard failure (e.g. a
model that OOMs on every load) cannot loop. Every attempt is logged to the
backup log. In **External agent — read-only** mode the watchdog is off
(you own the lifecycle).

## 4. Model & context — "what does the server load?"

| Setting | Default | What it does |
|---|---|---|
| **✓ Compatible with Splash x.y** | — | One list of every model that is actually on this Mac: the Splash install directory, the Hugging Face hub cache (variant IDs are derived from the snapshot's GGUF file names), the extra path and LM Studio directories. Selection only, not editable. DFlash2 draft repositories and bare repo IDs whose variant is known are hidden |
| **Custom model ID** | empty = auto | Free field for anything else (e.g. a Hugging Face ID) → written as `--model` into the plist. Empty lets Splash pick its default |
| **Context size** | Automatic | Sets `--max-context` (16K–256K). **Automatic** omits the flag entirely → Splash sizes its KV cache from the free RAM at startup (this is why you can see e.g. 180K on a 36 GB machine). A pinned value gives predictable, reproducible RAM usage |
| **Model cache directory** | `~/.cache/huggingface/hub` | Where Splash reads the model weights from — the Hugging Face hub cache. Written as the `HF_HUB_CACHE` environment variable into the plist, so all future downloads (and existing weights) resolve there. Point it at a visible home folder to see the model files; an empty field falls back to the standard location. The directory is created automatically |

### Downloading models ("Download models…" in the menu)

The menu opens a dedicated download window — not part of the settings —
with a catalog of the supported GGUF models (Qwen4-35B-A3B, Qwen3.6-35B-A3B,
Qwen3.8-27B, Muse-Glimmer-1.5-30B, Inkling-2-Mini, Ternary-Bonsai-2.5-27B —
the mirror of Splash 1.9.2's suggested-models.tsv, plus Qwen4-35B-A3B-Uncensored (AtomicChat's edit of Qwen4, root-level split shards)) and the smaller quant
variants for smaller Macs. Each row states its download size and RAM
requirement, and the catalog picks, per model, the variant that fits the
Mac's memory.

- A download fetches the **complete package**: the variant's GGUF, exactly
  one vision projector (a GGUF whose name holds `mmproj`, BF16 preferred)
  and the DFlash2 draft of the family the engine reports for the model
  (Ternary-Bonsai-2.5-27B is a ternary quantization of
  Qwen3.8-27B and uses its draft; Inkling-2-Mini has its own draft at
  incoai; Muse-Glimmer-1.5-30B uses Meta's own draft under meta-models
  and is served from Splash 1.9.0 on).
- Files land in the standard Hugging Face hub cache
  (`blobs/<sha256>` + snapshot symlinks + `refs/main`), verified against
  the SHA-256 the Hub reports — so `splash serve` finds everything even
  when it runs offline (`HF_HUB_OFFLINE`).
- Progress is live per file, the log goes to `~/.splashbar/downloads.log`,
  failed transfers resume where they stopped (across app restarts), and
  **Delete…** removes a model — the active one is protected, and the
  family's draft goes away with its last model.

### Where the model actually lives

Three layers, and only the first one is the real data:

```
~/.cache/huggingface/hub/models--<org>--<model>/…      ← the weights (GBs)
~/Library/Application Support/Splash/models/.resolved/  ← symlinks into the cache
~/Library/Application Support/Splash/models/<org>/<m>  ← a symlink to .resolved
```

Deleting the Application Support tree is harmless (it is rebuilt from the
cache on the next start); deleting the hub cache breaks the model until it is
downloaded again. See **Backups** below for the offline way back.

## 5. Access — "who may talk to the server?"

| Setting | Default | What it does |
|---|---|---|
| **API key** | none | Written into the plist for Splash **1.8.0+** as the `SPLASH_API_KEY` environment variable (not readable via `ps`), on older versions as an `--api-key` flag; sent as an `x-api-key` header on every health check and model probe, so a server started with a key still reads as green instead of "unreachable". **Secure storage:** the key lives encrypted in the Keychain, never in the plaintext settings file; older installs migrate automatically on first start. Status probes run over URLSession with the header set in code — the key never appears in a process command line and cannot be read via `ps` |
| **Allowed host** | none | Written as `--allowed-host`; the server only accepts requests from this host (useful when the port is not bound to loopback). An empty value removes the flag |

Both fields are stored in the plist in plain text — fine for a
loopback-only server, but do not point a keyed server at the network
with a key you care about. **Exception:** the API key itself lives
encrypted in the Keychain; only the `--api-key` reference in the plist
is plain text (see above).

**Externally maintained key:** When the key is written into the LaunchAgent
plist by hand (e.g. after a LAN move) but the app's field is empty, the app
probes without it first — the server answers 401 and the status dot turns
orange even though the server runs fine. Fix: enter the key in the app field
once. Since 1.4.11 an externally maintained key carrier (flag or env) also
survives saving settings — only what the save actually changed is rewritten.

## 6. Monitoring — "what does the dot color mean?"

| Setting | Default | What it does |
|---|---|---|
| **Idle threshold** | 3.0 GB | Footprint cutoff: the server is running but its peak RAM stays *below* this line and no request is active → "idle" (blue). Above it → "busy" (green). On a machine whose model footprint at rest is higher than the default, raise the value to match |

## How "Save" works

```
Save → validate everything → ① app settings into UserDefaults
                                    (defaults read local.splashbar,
                                     incl. launch-at-login)
                           → ② rewrite the LaunchAgent plist
                              (--model, --max-context, --api-key (pre-1.8),
                               --allowed-host, log path, label,
                               EnvironmentVariables: HF_HUB_CACHE + SPLASH_API_KEY on 1.8.0+)
                           → ③ "Apply and restart?"
                               → "save, apply later" defers the restart;
                               "apply" = stop + bootout + bootstrap
                           → ④ (re)create or remove the app's own
                               local.splashbar.plist, if the toggle changed,
                               and sync the splash agent's RunAtLoad to it
```

- **Active immediately** (app-only, no server restart needed): server URL,
  timeout, refresh interval, idle threshold
- **Active on next start** (because of ③): model, context size, API key,
  allowed host, model cache directory, plist paths, label

## Where settings are stored

- **App preferences** (URL, timeout, refresh, idle, model, context, API key,
  allowed host, model cache directory, selected version, paths, launch-at-login): macOS UserDefaults,
  domain `local.splashbar` — inspect with `defaults read local.splashbar`
- **App's own LaunchAgent** (launch-at-login): `~/Library/LaunchAgents/local.splashbar.plist` —
  created/removed by the app and by `build.sh` (which skips the (re)install when the
  setting is off, and patches the splash agent's `RunAtLoad` to match it)
- **Server launch configuration**: the LaunchAgent plist from group 3 — the
  source of truth for how `splash serve` is started. Editing the plist by hand
  works for most keys, and since 1.4.11 a "Save" in the app no longer clobbers
  hand-maintained values: `--host` and `--allowed-host` are only rewritten on a
  real change (or when the flag is missing), and an empty API-key field no
  longer destroys an existing key carrier — a hand-maintained LAN bind (e.g.
  `--host 0.0.0.0`) and a hand-set key survive the save. `RunAtLoad` is still
  re-synced with the launch-at-login toggle on every save *and* on every
  refresh, so a hand edit there reverts.
- **Hermes backup**: `~/.splashbar/backup-state.json` (the snapshot
  anchor), `~/.splashbar/backup.log` (the protocol), quarantines under
  `~/.splashbar-quarantine/` (see below) and `~/SplashBar-Backups/*.tar`
  (manual state exports)

## Hermes backup (APFS snapshots)

The safety net for a broken Hermes state: SplashBar keeps local APFS
snapshots of the data volume via `tmutil`/`diskutil`/`mount_apfs`
(copy-on-write: fast, no extra disk space), plus a TAR export for the
worst case.

- **Opt-in:** automatic snapshots are off by default; the **Automatic
  snapshots** item in the **Backup** submenu (checkmark = on) turns them
  on and off. Switching off only stops future snapshots — existing ones
  and the anchor stay restorable.
- **Rhythm:** hourly, plus a daily anchor. The last 24 hourly and
  7 daily snapshots are kept. The first activation runs a self-test
  (create, mount, check, delete), and so does every re-activation after a
  failed one; a denied mount shows the Full-Disk-Access re-grant steps
  instead of the generic hint. Time Machine itself is irrelevant.
- **Protected paths:** `~/.hermes`, `~/.splashbar`,
  `~/Library/Application Support/splash` and the model cache.
- **Last known good:** the anchor that last passed the health checks
  (gateway `running`, Splash server answering). The menu entry of the same
  name (last item in the Backup submenu) restores exactly that state.
- **Reset folder or app …:** restores a single folder, app, or file
  from a snapshot — pick the snapshot, then browse the snapshot directly
  in a file dialog (Time Machine style; even deleted folders are still
  visible). The selection is reset in place — the folder itself is never
  moved. The current content goes to a temporary quarantine first
  (`path-restore-<timestamp>`), then the snapshot state is rsynced over
  it: an exact rollback, newer files are removed (they sit in the
  quarantine until the operation ends). If the reset fails, the app
  rolls back automatically; on success the quarantine is removed.
  Services are only stopped when the path
  touches a protected path. Excluded: the home folder and all ancestors
  (they contain the quarantine — recursion), plus system paths and
  external volumes. Headless: `--restore-path <path>`.
- **Restore flow (two-phase):** phase 1 copies from the mounted snapshot
  into a staging directory while the system keeps running (no race with
  live writers like the Hermes desktop app). Phase 2: stop services →
  per path: move the current state to a quarantine
  (`~/.splashbar-quarantine/restore-<timestamp>`, kept as a rollback
  path — only the most recent one remains) → swap the staged copy in
  with renames → start
  services → health check (20 × 3 s). Downtime: seconds, not minutes. A
  failure rolls the affected path back from the quarantine.
- **Permission:** mounting a snapshot requires Full Disk Access for
  SplashBar. After every app update macOS must re-confirm the grant; the
  error dialog explains the steps (System Settings → Privacy & Security →
  Full Disk Access → SplashBar off/on → restart the app).
- **Self-test:** on the first activation of the toggle (create/mount/
  check/delete a snapshot) and via CLI. Only available on real APFS.
- **Export state …:** TAR export of all paths into `~/SplashBar-Backups/`
  (model cache optional) — the level for disk failure and transport that
  snapshots do not cover.
- **Restore state …:** pick a TAR archive in a file dialog and restore it
  (the counterpart of "Export state …") — the same two-phase flow with a
  quarantine (`import-<timestamp>`), rollback and health check. The
  worst-case path: new disk, new Mac, no snapshots left.
- **Headless CLI:** `SplashBar --status | --self-test | --snapshot |
  --restore-dry | --restore-path <path> | --check-update` (see README,
  "Hermes backup & restore").

A Time Machine or other disk backup of `~/` remains a sensible third,
Mac-independent level — the snapshots here live on the data volume.

## Notes

- On every start the app reconciles the on-disk state with the stored
  launch-at-login preference: if launch-at-login is off, the app's own agent
  is removed when it exists again (for example because `build.sh` was run
  with an older version), and the splash agent's `RunAtLoad` is set to false
  — so with the toggle off, **nothing** auto-starts at login. `build.sh`
  applies the same reconciliation at build time, covering the gap until the
  app next runs.
- The chat shortcut, the model picker, and the context/model menu all read
  from the **running** server's `/v1/models` — not from the settings — so they
  always reflect what the server actually has loaded.
- A remote server URL works for monitoring and chat, but the server lifecycle
  (start/stop/version/model/context) is always local-only.
- SplashBar-managed versions live in `~/.splashbar/splash-versions/`;
  deleting a folder removes that version from the selector. A release archive
  is downloaded, SHA-256-verified, and extracted to a staging directory before
  it is moved into place, so a half-finished download never corrupts an
  existing version. A bundled version is not copied: it is the standard
  version and runs straight from `Contents/Resources/splash-versions/`.
