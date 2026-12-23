// BackupManager.swift
//
// Hermes-Backup: APFS-Snapshot-Sicherungen der SplashBar-Verwaltungszustände
// (Hermes, SplashBar, Splash-Server-State, Sprachmodelle) plus TAR-Export.
//
// Design (entschieden mit Marcel, Nov 2026):
//  - 24 stündliche Snapshots (rollierend) + 7 tägliche Anker ("known good").
//  - Alles intern auf dem APFS-Data-Volumen (Copy-on-Write, minimaler
//    Speicherplatz). Externe Platten sind bewusst nicht Teil des Systems.
//  - Time Machine ist keine Voraussetzung: `tmutil localsnapshot` bzw.
//    `tmutil snapshot` erzeugen lokale Snapshots unabhängig davon. Ein
//    Selbsttest beim ersten Start prüft, ob der Mechanismus auf dem System
//    funktioniert, und blendet das Ergebnis im Menü ein.
//  - Restore zweiphasig: Phase 1 kopiert aus dem gemounteten Snapshot in
//    ein Staging-Verzeichnis, während das System läuft (kein Race mit
//    Live-Schreibern wie der Hermes-Desktop-App). Phase 2 stoppt Gateway +
//    Splash, schiebt den Live-Zustand in die Quarantäne (~/.splashbar-
//    quarantine, wird nie gelöscht) und schiebt das Staging per Rename ein,
//    dann Start und Health-Check. Downtime: Sekunden statt Minuten.
//  - Alle Operationen laufen ohne Administratorrechte.

import Foundation
import AppKit

// MARK: - State

struct SnapshotEntry: Codable, Equatable {
    let name: String     // com.apple.TimeMachine.YYYY-MM-DD-HHMMSS.local
    let uuid: String
    let date: Date
}

struct BackupState: Codable {
    var configured = false
    /// User toggle for the periodic automatic snapshots (menu item
    /// "Autosnapshots", checkmark = on). Optional on purpose: state files
    /// written by older builds have no such key, and a non-optional field
    /// would make the synthesized decoder throw keyNotFound — which would
    /// discard the whole decoded state (anchors included). Absent counts
    /// as off: the feature is opt-in.
    var autoSnapshotsEnabled: Bool?
    var selfTestPassed: Bool?
    var lastKnownGood: SnapshotEntry?
    var hourly: [SnapshotEntry] = []   // newest first
    var daily: [SnapshotEntry] = []    // newest first
    var lastBackupAt: Date?
    var lastDailyAt: Date?
    var lastTickAt: Date?
}

// MARK: - BackupManager

/// Outcome of a restore or export operation: success or failure plus a
/// human-readable detail (display-ready, also used in the log).
struct BackupOutcome: Equatable {
    let ok: Bool
    let detail: String
    static func ok(_ detail: String) -> BackupOutcome { BackupOutcome(ok: true, detail: detail) }
    static func fail(_ detail: String) -> BackupOutcome { BackupOutcome(ok: false, detail: detail) }
}

/// Why the APFS self-test failed. `.mountDenied` means TCC blocked
/// mount_apfs ("Operation not permitted"): Full Disk Access is missing —
/// a permissions problem, not a volume problem. The setup dialog shows the
/// re-grant steps for it instead of the generic "real APFS only" hint.
enum SelfTestFailure: String {
    case noDataVolume
    case createFailed
    case mountDenied
    case mountFailed
    case contentMissing
}

final class BackupManager {

    static let shared = BackupManager()

    // Limits
    static let hourlyLimit = 24
    static let dailyLimit = 7
    /// Täglicher Anker wird ab dieser Uhrzeit (lokal) erzeugt.
    static let dailyHour = 3

    // Geschützte Pfade. `homeRelative` ist für den TAR-Export (Relative-
    // Pfade im Archiv, damit der Export auf jedem Mac unter $HOME landet).
    struct ProtectedPath {
        let id: String
        let label: String          // localization key
        let absolute: String
        let homeRelative: String?
    }

    // MARK: configuration (set by the app at startup)

    private var modelCacheDirectory = ""
    private var splashLabel = "local.llm.splash"
    private var splashPlistPath = ""
    private var gatewayLabel = "ai.hermes.gateway"
    private var serverURL = SplashBarSettings.defaultServerURL

    /// Called on the main queue with a short log line for the Backup-Log view.
    var onLog: ((String) -> Void)?

    private var state = BackupState()
    private var queue = DispatchQueue(label: "local.splashbar.backup", qos: .utility)
    private var isBusy = false
    /// Why the most recent self-test failed — the setup dialog shows the
    /// Full-Disk-Access remedy for `.mountDenied` instead of the generic
    /// "real APFS only" hint. nil = passed or not run yet.
    private(set) var lastSelfTestFailure: SelfTestFailure?
    /// Set by mountSnapshot when the mount was denied by TCC
    /// ("Operation not permitted") — i.e. Full Disk Access is missing.
    private var lastMountDenied = false

    private var stateURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".splashbar")
            .appendingPathComponent("backup-state.json")
    }
    private var logURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".splashbar")
            .appendingPathComponent("backup.log")
    }
    private var quarantineRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".splashbar-quarantine")
    }

    private init() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: stateURL),
           let decoded = try? decoder.decode(BackupState.self, from: data) {
            state = decoded
        }
    }

    // MARK: setup

    /// Wires the manager into the app. Called once at startup; every
    /// parameter has a working default so a bare `configure(serverURL:)`
    /// (CLI mode) is enough.
    func configure(modelCacheDirectory: String = SplashBarSettings.defaultModelCacheDirectory,
                   splashLabel: String = "local.llm.splash",
                   splashPlistPath: String = "",
                   serverURL: URL = SplashBarSettings.defaultServerURL) {
        self.modelCacheDirectory = (modelCacheDirectory as NSString).expandingTildeInPath
        self.splashLabel = splashLabel
        self.splashPlistPath = (splashPlistPath as NSString).expandingTildeInPath
        self.serverURL = serverURL
    }

    var isConfigured: Bool { state.configured }
    /// User-facing on/off switch for the periodic automatic snapshots (the
    /// "Autosnapshots" menu item). Old state files without the key count
    /// as off — the feature is opt-in.
    var autoSnapshotsEnabled: Bool { state.autoSnapshotsEnabled ?? false }
    var selfTestResult: Bool? { state.selfTestPassed }
    var lastKnownGoodEntry: SnapshotEntry? { state.lastKnownGood }
    var lastBackupDate: Date? { state.lastBackupAt }

    /// Turns the periodic automatic snapshots on or off (menu toggle).
    /// The first activation — and any re-activation while the last
    /// self-test failed (the dialog's retry path: fix the permission,
    /// toggle off/on) — also runs the self-test and forces an immediate
    /// first snapshot (enable()); later activations just resume the rhythm
    /// — a snapshot that is due (older than ~55 minutes) follows within
    /// one tick. Turning the feature off stops future snapshots only;
    /// existing snapshots and the known-good anchor stay restorable.
    /// Returns the self-test result when an activation ran one,
    /// nil otherwise. Call from a background thread when the self-test may
    /// run (it mounts and probes a snapshot).
    @discardableResult
    func setAutoSnapshots(_ enabled: Bool) -> Bool? {
        state.autoSnapshotsEnabled = enabled
        if enabled, (!state.configured || state.selfTestPassed == false) {
            return enable()
        }
        saveState()
        return nil
    }

    /// Turns periodic backup on (first activation of the menu toggle, a
    /// re-activation after a failed self-test, or the CLI --self-test) and
    /// runs the self-test.
    /// Returns whether APFS snapshots actually work on this machine —
    /// the UI shows a cause-specific hint when they don't (missing Full
    /// Disk Access vs. a genuine volume problem).
    @discardableResult
    func enable() -> Bool {
        state.configured = true
        state.lastBackupAt = nil   // force an immediate first snapshot
        // Run on the backup queue: a refresh-timer tick racing the
        // self-test would call tmutil inside the same second, adopt the
        // same snapshot, anchor it — and the self-test's cleanup would
        // then delete the anchor (seen 12.12.: "known-good purged"
        // right after "backup: daily"). The serial queue keeps the two
        // creators apart; createSnapshot additionally refuses to adopt a
        // same-second pre-existing snapshot.
        let passed = queue.sync { runSelfTest() }
        state.selfTestPassed = passed
        saveState()
        return passed
    }

    /// Persists state (call after mutating `state` on the backup queue).
    private func saveState() {
        do {
            try FileManager.default.createDirectory(
                at: stateURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(state)
            try data.write(to: stateURL, options: .atomic)
        } catch {
            appendLog("state save failed: \(error.localizedDescription)")
        }
    }

    func appendLog(_ line: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let text = "\(stamp) \(line)\n"
        do {
            try FileManager.default.createDirectory(
                at: logURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            if let handle = try? FileHandle(forWritingTo: logURL) {
                handle.seekToEndOfFile()
                handle.write(text.data(using: .utf8)!)
                try? handle.close()
            } else {
                try text.write(to: logURL, atomically: false, encoding: .utf8)
            }
        } catch {}
        onLog?(text.trimmingCharacters(in: .newlines))
    }

    func readLog() -> String {
        (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
    }

    /// Truncates the backup log (user-initiated, to follow fresh errors).
    func clearLog() {
        try? "".write(to: logURL, atomically: true, encoding: .utf8)
    }

    /// The protected paths that exist on this machine right now.
    func protectedPaths() -> [ProtectedPath] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var paths: [ProtectedPath] = [
            ProtectedPath(id: "hermes", label: "backup.path.hermes",
                          absolute: home + "/.hermes", homeRelative: ".hermes"),
            ProtectedPath(id: "splashbar", label: "backup.path.splashbar",
                          absolute: home + "/.splashbar", homeRelative: ".splashbar"),
            ProtectedPath(id: "splash", label: "backup.path.splash",
                          absolute: home + "/Library/Application Support/splash",
                          homeRelative: "Library/Application Support/splash"),
        ]
        if !modelCacheDirectory.isEmpty,
           modelCacheDirectory.hasPrefix(home + "/") {
            let rel = String(modelCacheDirectory.dropFirst(home.count + 1))
            paths.append(ProtectedPath(id: "models", label: "backup.path.models",
                                       absolute: modelCacheDirectory,
                                       homeRelative: rel))
        } else if !modelCacheDirectory.isEmpty {
            paths.append(ProtectedPath(id: "models", label: "backup.path.models",
                                       absolute: modelCacheDirectory, homeRelative: nil))
        }
        return paths.filter { FileManager.default.fileExists(atPath: $0.absolute) }
    }

    // MARK: APFS snapshot primitives

    private var dataVolumeDisk: String?

    /// The APFS disk identifier of the Data volume (e.g. "disk3s1").
    func discoverDataVolume() -> String? {
        if let cached = dataVolumeDisk { return cached }
        let result = runCommand("/usr/sbin/diskutil", ["info", "/System/Volumes/Data"])
        guard result.status == 0 else { return nil }
        for line in result.output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("Device Identifier:") {
                let id = trimmed
                    .replacingOccurrences(of: "Device Identifier:", with: "")
                    .trimmingCharacters(in: .whitespaces)
                dataVolumeDisk = id
                return id
            }
        }
        return nil
    }

    func listSnapshots() -> [SnapshotEntry] {
        guard let disk = discoverDataVolume() else { return [] }
        let result = runCommand("/usr/sbin/diskutil", ["apfs", "listSnapshots", disk])
        guard result.status == 0 else { return [] }
        var entries: [SnapshotEntry] = []
        var uuid: String?
        for line in result.output.split(separator: "\n") {
            // diskutil prefixes continuation lines with "|   "; trimming
            // whitespace alone keeps the pipe and hides every "Name:" line
            // except the last block's — which made the list show one entry.
            let trimmed = line.trimmingCharacters(
                in: CharacterSet(charactersIn: "|").union(.whitespaces))
            if trimmed.hasPrefix("+-- ") {
                uuid = trimmed.dropFirst(4).trimmingCharacters(in: .whitespaces)
            } else if trimmed.hasPrefix("Name:"), let uuid {
                let name = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if let date = Self.date(fromSnapshotName: name) {
                    entries.append(SnapshotEntry(name: name, uuid: uuid, date: date))
                }
            }
        }
        return entries.sorted { $0.date > $1.date }
    }

    /// Creates a local APFS snapshot. Returns the new entry, or nil on failure.
    @discardableResult
    func createSnapshot() -> SnapshotEntry? {
        // tmutil names snapshots after the second they were created and
        // reports success without creating anything when a snapshot for
        // the current second already exists. Adopting that pre-existing
        // snapshot and later deleting it would destroy one another path
        // just created and anchored (seen 12.12.: the self-test probe and
        // the first tick's daily anchor were the same snapshot). So:
        // remember the names before the call and only adopt a name that
        // is new; on a same-second collision, wait for the next second.
        for attempt in 0..<3 {
            let before = Set(listSnapshots().map { $0.name })
            var result = runCommand("/usr/bin/tmutil", ["localsnapshot"])
            if result.status != 0 {
                // `tmutil snapshot` is the undocumented fallback that works
                // without an active Time Machine configuration.
                result = runCommand("/usr/bin/tmutil", ["snapshot"])
            }
            guard result.status == 0 else {
                appendLog("snapshot create failed: \(result.output.trimmingCharacters(in: .whitespacesAndNewlines))")
                return nil
            }
            // Output contains: "Created local snapshot with date: 2026-11-29-122530"
            guard let stamp = Self.snapshotStamp(in: result.output) else {
                appendLog("snapshot create: could not parse date from output")
                return nil
            }
            let name = "com.apple.TimeMachine.\(stamp).local"
            // diskutil's list lags a moment behind the creation.
            var adopted: SnapshotEntry?
            var collided = false
            for _ in 0..<5 {
                if let found = listSnapshots().first(where: { $0.name == name }) {
                    if before.contains(name) {
                        collided = true   // pre-existing — not ours to keep
                    } else {
                        adopted = found
                    }
                    break
                }
                Thread.sleep(forTimeInterval: 0.5)
            }
            if let adopted {
                appendLog("snapshot created: \(name)")
                return adopted
            }
            if collided {
                if attempt < 2 {
                    appendLog("snapshot create: \(name) pre-existed — retrying next second")
                    Thread.sleep(forTimeInterval: 1.05)
                    continue
                }
                appendLog("snapshot create: \(name) pre-existed twice — giving up")
                return nil
            }
            if let date = Self.date(fromSnapshotName: name) {
                let entry = SnapshotEntry(name: name, uuid: "", date: date)
                appendLog("snapshot created (uuid unknown): \(name)")
                return entry
            }
            return nil
        }
        return nil
    }

    /// Mounts a snapshot read-only under ~/Library/Caches/SplashBar/Snapshot.
    /// Returns the mount point on success.
    ///
    /// The mount runs through `launchctl asuser` (same user, launched by
    /// launchd). TCC still applies — a mount therefore requires Full Disk
    /// Access for the app, which an ad-hoc re-sign after every update
    /// invalidates; the mount error dialog tells the user how to re-grant
    /// it. There is no bypass: a launchd job runs as the same user and hits
    /// the same TCC check (verified live).
    func mountSnapshot(_ name: String) -> String? {
        lastMountDenied = false
        let mountPoint = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/SplashBar/Snapshot")
        // Clean a stale mount first (umount is a no-op if nothing is mounted).
        unmountSnapshot()
        do {
            try FileManager.default.createDirectory(
                at: mountPoint, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        let uid = getuid()
        var result = runCommand(
            "/bin/launchctl",
            ["asuser", "\(uid)", "/sbin/mount_apfs",
             "-s", name, "/System/Volumes/Data", mountPoint.path])
        if result.status == 0 { return mountPoint.path }
        appendLog("mount (direct) failed: " +
                  result.output.trimmingCharacters(in: .whitespacesAndNewlines))
        // A snapshot can only be mounted once. If a leftover mount of the
        // same snapshot exists anywhere (e.g. an aborted restore from an
        // earlier app run), unmount it and retry once.
        if result.output.contains("busy") {
            let mounts = runCommand("/sbin/mount", []).output
            for line in mounts.split(separator: "\n") {
                guard line.contains(name), let mp = line.split(separator: " ")
                    .first(where: { $0.hasPrefix("/") }) else { continue }
                let stale = String(mp)
                _ = runCommand("/bin/launchctl",
                               ["asuser", "\(uid)", "/sbin/umount", stale])
                appendLog("unmounted stale mount of \(name): \(stale)")
            }
            result = runCommand(
                "/bin/launchctl",
                ["asuser", "\(uid)", "/sbin/mount_apfs",
                 "-s", name, "/System/Volumes/Data", mountPoint.path])
            if result.status == 0 { return mountPoint.path }
            appendLog("mount (retry) failed: " +
                      result.output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        // No launchd fallback: a launchd job runs as the same user and hits
        // the same TCC check, so it cannot bypass a missing Full Disk Access
        // grant (verified live: identical "Operation not permitted"). The
        // mount error dialog instead tells the user how to re-grant access.
        appendLog("mount failed: " +
                  result.output.trimmingCharacters(in: .whitespacesAndNewlines))
        if result.output.localizedCaseInsensitiveContains("not permitted") {
            lastMountDenied = true   // TCC denial — Full Disk Access missing
        }
        return nil
    }

    /// True when the path is a mounted read-only filesystem (i.e. our
    /// snapshot mount point is actually mounted).
    private func isMounted(_ path: String) -> Bool {
        var fs = statfs()
        guard statfs(path, &fs) == 0 else { return false }
        return fs.f_flags & UInt32(MNT_RDONLY) != 0
    }

    func unmountSnapshot() {
        let mountPoint = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/SplashBar/Snapshot").path
        let uid = getuid()
        _ = runCommand("/bin/launchctl",
                       ["asuser", "\(uid)", "/sbin/umount", mountPoint])
    }

    func deleteSnapshot(_ entry: SnapshotEntry) {
        guard let disk = discoverDataVolume(), !entry.uuid.isEmpty else {
            appendLog("delete skipped (no uuid): \(entry.name)")
            return
        }
        let result = runCommand(
            "/usr/sbin/diskutil",
            ["apfs", "deleteSnapshot", disk, "-uuid", entry.uuid])
        appendLog("delete \(entry.name): status \(result.status)")
    }

    // MARK: service control

    private func launchctl(_ args: [String]) -> CommandResult {
        runCommand("/bin/launchctl", args)
    }

    func stopServices() {
        let uid = getuid()
        for label in [gatewayLabel, splashLabel] {
            let result = launchctl(["bootout", "gui/\(uid)/\(label)"])
            appendLog("bootout \(label): status \(result.status)")
        }
    }

    func startServices() {
        let uid = getuid()
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let agents: [(label: String, plist: String)] = [
            (gatewayLabel, home + "/Library/LaunchAgents/\(gatewayLabel).plist"),
            (splashLabel, splashPlistPath),
        ]
        for agent in agents {
            guard FileManager.default.fileExists(atPath: agent.plist) else {
                appendLog("start skipped, no plist: \(agent.label)")
                continue
            }
            let result = launchctl(["bootstrap", "gui/\(uid)", agent.plist])
            // 1501 = "service already loaded", that is fine.
            appendLog("bootstrap \(agent.label): status \(result.status)")
        }
    }

    /// Gateway process is up and the splash server answers on its URL.
    /// Retries briefly — right after a (re)start or under heavy disk I/O a
    /// single 5-second curl can time out and mark a perfectly healthy
    /// machine as sick, which would silently block the known-good anchor.
    func healthCheck() -> (gateway: Bool, splash: Bool) {
        let uid = getuid()
        for _ in 0..<3 {
            let gw = launchctl(["print", "gui/\(uid)/\(gatewayLabel)"])
            let gateway = gw.status == 0 && gw.output.contains("state = running")
            let splashURL = serverURL.absoluteString
            let http = runCommand("/usr/bin/curl",
                                  ["-s", "-o", "/dev/null", "-w", "%{http_code}",
                                   "--max-time", "5", splashURL])
            let code = http.output.trimmingCharacters(in: .whitespacesAndNewlines)
            let splash = Int(code) ?? 0
            let splashOK = splash >= 200 && splash < 500
            if gateway && splashOK { return (gateway, splashOK) }
            Thread.sleep(forTimeInterval: 2)
        }
        // Return the last probe's verdict.
        let gw = launchctl(["print", "gui/\(uid)/\(gatewayLabel)"])
        let gateway = gw.status == 0 && gw.output.contains("state = running")
        let http = runCommand("/usr/bin/curl",
                              ["-s", "-o", "/dev/null", "-w", "%{http_code}",
                               "--max-time", "5", serverURL.absoluteString])
        let code = http.output.trimmingCharacters(in: .whitespacesAndNewlines)
        let splash = Int(code) ?? 0
        return (gateway, splash >= 200 && splash < 500)
    }

    // MARK: self test

    /// Verifies the whole snapshot chain works on this machine: create,
    /// mount, inspect, unmount, delete. Safe to run at startup.
    func runSelfTest() -> Bool {
        lastSelfTestFailure = nil
        guard discoverDataVolume() != nil else {
            appendLog("selftest: no APFS data volume found")
            lastSelfTestFailure = .noDataVolume
            return false
        }
        guard let probe = createSnapshot() else {
            appendLog("selftest: snapshot creation failed")
            lastSelfTestFailure = .createFailed
            return false
        }
        guard let mountPoint = mountSnapshot(probe.name) else {
            appendLog("selftest: mount failed")
            lastSelfTestFailure = lastMountDenied ? .mountDenied : .mountFailed
            deleteSnapshot(probe)
            return false
        }
        // The snapshot root contains /Users/<user> — check the home dir exists.
        let homeInSnapshot = mountPoint + "/" +
            FileManager.default.homeDirectoryForCurrentUser.path
        let ok = FileManager.default.fileExists(atPath: homeInSnapshot)
        unmountSnapshot()
        deleteSnapshot(probe)
        appendLog(ok ? "selftest: OK" : "selftest: mount content missing")
        if !ok { lastSelfTestFailure = .contentMissing }
        return ok
    }

    // MARK: periodic work

    /// Driven by the app's refresh timer. Cheap when nothing is due.
    /// No-op unless the user turned the automatic snapshots on (the
    /// "Autosnapshots" menu toggle) — the feature is opt-in.
    func tick() {
        guard state.configured, state.autoSnapshotsEnabled ?? false, !isBusy else { return }
        queue.async { [weak self] in
            self?.performTick()
        }
    }

    private func performTick() {
        let now = Date()
        if let last = state.lastTickAt, now.timeIntervalSince(last) < 30 { return }
        state.lastTickAt = now

        // Drop entries that Time Machine has purged in the meantime.
        let onDisk = Set(listSnapshots().map { $0.name })
        state.hourly = state.hourly.filter { onDisk.contains($0.name) }
        state.daily = state.daily.filter { onDisk.contains($0.name) }
        if let good = state.lastKnownGood, !onDisk.contains(good.name) {
            state.lastKnownGood = nil
            appendLog("known-good snapshot purged by system")
        }

        // Hourly snapshot: due when the last one is older than ~55 minutes.
        let hourlyDue: Bool
        if let last = state.lastBackupAt {
            hourlyDue = now.timeIntervalSince(last) >= 55 * 60
        } else {
            hourlyDue = true
        }

        // Daily anchor: due after 03:00 local, once per day.
        var calendar = Calendar.current
        calendar.timeZone = TimeZone.current
        let startOfDay = calendar.startOfDay(for: now)
        let dailyCutoff = calendar.date(byAdding: .hour, value: Self.dailyHour, to: startOfDay)!
        let dailyDue = state.lastDailyAt.map { $0 < dailyCutoff } ?? true

        if hourlyDue || dailyDue {
            isBusy = true
            defer { isBusy = false }
            guard let entry = createSnapshot() else {
                saveState()
                return
            }
            let health = healthCheck()
            let isHealthy = health.gateway && health.splash
            if dailyDue {
                state.daily.insert(entry, at: 0)
                state.lastDailyAt = now
                if isHealthy { state.lastKnownGood = entry }
            } else {
                state.hourly.insert(entry, at: 0)
                if isHealthy { state.lastKnownGood = entry }
            }
            state.lastBackupAt = now

            // Enforce the rolling limits.
            while state.hourly.count > Self.hourlyLimit {
                let oldest = state.hourly.removeLast()
                deleteSnapshot(oldest)
            }
            while state.daily.count > Self.dailyLimit {
                let oldest = state.daily.removeLast()
                deleteSnapshot(oldest)
            }
            appendLog("backup: \(dailyDue ? "daily" : "hourly") \(entry.name) healthy=\(isHealthy)")
        }
        saveState()
    }

    // MARK: restore from snapshot

    /// Restores all protected paths from a snapshot.
    /// `dryRun` mounts and copies into a quarantine dir instead of the real
    /// locations and does not touch the services.
    func restore(from entry: SnapshotEntry,
                 dryRun: Bool,
                 progress: @escaping (String) -> Void,
                 completion: @escaping (BackupOutcome) -> Void) {
        guard !isBusy else {
            completion(.fail("busy"))
            return
        }
        isBusy = true
        queue.async { [weak self] in
            guard let self else { return }
            defer { self.isBusy = false }
            let result = self.performRestore(entry: entry, dryRun: dryRun, progress: progress)
            self.saveState()
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }

    /// Sockets are ephemeral IPC files (the gateway keeps its own
    /// `gateway.sock` and a per-PID tick socket in `~/.hermes`). openrsync
    /// fails with `mkstempsock: Invalid argument` when it tries to copy
    /// them, and the owning services recreate them on start anyway — so
    /// list every socket inside the snapshot source and exclude it from
    /// the restore copy.
    private func socketExcludes(in source: String) -> [String] {
        var excludes: [String] = []
        let root = URL(fileURLWithPath: source)
        // The enumerator may resolve symlinks (e.g. /tmp → /private/tmp),
        // so strip whichever form of the root the enumerated paths use.
        let rootResolved = root.resolvingSymlinksInPath().path
        let rootPlain = root.path
        guard let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.fileResourceTypeKey]) else {
            return excludes
        }
        for case let fileURL as URL in enumerator {
            guard (try? fileURL.resourceValues(
                    forKeys: [.fileResourceTypeKey]))?.fileResourceType
                    == .socket else {
                continue
            }
            let rel: String
            if fileURL.path.hasPrefix(rootResolved + "/") {
                rel = String(fileURL.path.dropFirst(rootResolved.count + 1))
            } else if fileURL.path.hasPrefix(rootPlain + "/") {
                rel = String(fileURL.path.dropFirst(rootPlain.count + 1))
            } else {
                continue
            }
            excludes += ["--exclude", rel]
        }
        return excludes
    }

    private func performRestore(entry: SnapshotEntry,
                                dryRun: Bool,
                                progress: (String) -> Void) -> BackupOutcome {
        func fail(_ message: String, restartServices: Bool) -> BackupOutcome {
            appendLog("restore \(dryRun ? "dry-run " : "")FAILED: \(message)")
            if restartServices { startServices() }
            return .fail(message)
        }

        // Mount first, while everything still runs — a mount failure must
        // not take the services down.
        guard let mountPoint = mountSnapshot(entry.name) else {
            return fail("mount", restartServices: false)
        }
        defer { unmountSnapshot() }

        // Two-phase restore. Phase 1 stages every path from the read-only
        // snapshot into a staging dir while the system keeps running —
        // Hermes' desktop app and other writers stay undisturbed, so rsync
        // never races a live directory (the desktop app writes into
        // ~/.hermes constantly and made a direct copy fail). Phase 2 stops
        // the services once, quarantines each live path and swaps the
        // staged copy in with plain same-volume renames — seconds instead
        // of a full copy while the gateway is down.
        let stamp = Int(Date().timeIntervalSince1970)
        let workDir = dryRun
            ? FileManager.default.temporaryDirectory
                .appendingPathComponent("splashbar-restore-\(stamp)")
            : quarantineRoot.appendingPathComponent("restore-\(stamp)")
        let staging = workDir.appendingPathComponent("staging")
        do {
            try FileManager.default.createDirectory(
                at: staging, withIntermediateDirectories: true)
        } catch {
            return fail("work dir: \(error.localizedDescription)",
                        restartServices: false)
        }

        // Phase 1: stage every path from the (read-only) snapshot.
        var staged: [(id: String, absolute: String)] = []
        for path in protectedPaths() {
            // The snapshot root is the data volume, so the absolute path
            // maps 1:1 inside the mount (works for caches outside $HOME too).
            let source = mountPoint + path.absolute
            guard FileManager.default.fileExists(atPath: source) else {
                continue
            }
            // `label` is a localization key the UI translates for display.
            progress("copy:\(path.label)")

            let destination = staging.appendingPathComponent(path.id).path
            let result = runCommand("/usr/bin/rsync",
                                    ["-a"] + socketExcludes(in: source)
                                    + [source + "/", destination + "/"])
            guard result.status == 0 else {
                try? FileManager.default.removeItem(at: workDir)
                return fail("rsync \(path.id): \(result.output.trimmingCharacters(in: .whitespacesAndNewlines))",
                            restartServices: false)
            }
            staged.append((path.id, path.absolute))
        }
        guard !staged.isEmpty else {
            try? FileManager.default.removeItem(at: workDir)
            return fail("nothing to restore in snapshot", restartServices: false)
        }

        if dryRun {
            // Verification only — drop the staged copy again.
            try? FileManager.default.removeItem(at: workDir)
            let detail = staged.map { $0.id }.joined(separator: ", ")
            appendLog("restore dry-run OK: \(entry.name) paths=[\(detail)]")
            return .ok(detail)
        }

        // Phase 2: stop the services, quarantine each live path and swap
        // the staged copy in. A rename either happens or it doesn't, so
        // every step is recoverable; on failure the affected path is
        // rolled back from the quarantine before the services restart.
        progress("stop")
        appendLog("restore: stopping services")
        stopServices()
        for path in staged {
            progress("swap:\(path.id)")
            let aside = workDir.appendingPathComponent(path.id).path
            do {
                try FileManager.default.moveItem(atPath: path.absolute, toPath: aside)
                appendLog("quarantine: \(path.id) -> \(aside)")
            } catch {
                // The path may not exist yet; a fresh copy is still fine.
                appendLog("quarantine \(path.id) skipped: \(error.localizedDescription)")
            }
            do {
                // The running SplashBar app itself writes into ~/.splashbar
                // (state, log) and can recreate the directory between the
                // quarantine and this rename — remove such a fresh copy so
                // the staged directory can move in.
                try? FileManager.default.removeItem(atPath: path.absolute)
                try FileManager.default.moveItem(
                    atPath: staging.appendingPathComponent(path.id).path,
                    toPath: path.absolute)
                appendLog("swapped: \(path.id)")
            } catch {
                // Roll this path back from the quarantine.
                try? FileManager.default.removeItem(atPath: path.absolute)
                if FileManager.default.fileExists(atPath: aside) {
                    do {
                        try FileManager.default.moveItem(atPath: aside, toPath: path.absolute)
                        appendLog("rollback \(path.id)")
                    } catch {
                        appendLog("rollback \(path.id) FAILED: \(error.localizedDescription)")
                    }
                }
                try? FileManager.default.removeItem(at: workDir)
                return fail("swap \(path.id): \(error.localizedDescription)",
                            restartServices: true)
            }
        }
        try? FileManager.default.removeItem(at: staging)

        pruneQuarantine()
        progress("start")
        appendLog("restore: starting services")
        startServices()
        // Give the services a moment, then verify.
        var healthy = healthCheck()
        for _ in 0..<20 where !(healthy.gateway && healthy.splash) {
            Thread.sleep(forTimeInterval: 3)
            healthy = healthCheck()
        }
        guard healthy.gateway || healthy.splash else {
            appendLog("restore: health check failed")
            return fail("health", restartServices: false)
        }

        let detail = staged.map { $0.id }.joined(separator: ", ")
        appendLog("restore OK: \(entry.name) paths=[\(detail)]")
        return .ok(detail)
    }

    // MARK: path restore (single folder or app)

    /// Normalizes a user-picked path for a path restore and rejects paths a
    /// snapshot restore must not touch. Accepts both the live form
    /// ("/Applications/Foo.app") and the explicit Data-volume form
    /// ("/System/Volumes/Data/Applications/Foo.app") and returns the
    /// Data-volume-absolute form ("/Applications/Foo.app"). Returns nil for
    /// the volume root, the firmlink stub areas ("/System", "/Volumes",
    /// the swap dir) — those are either not on the Data volume or must not
    /// be reset from a data snapshot.
    static func normalizedRestorePath(_ raw: String) -> String? {
        var p = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty else { return nil }
        let dataPrefix = "/System/Volumes/Data"
        if p == dataPrefix { return nil }
        if p.hasPrefix(dataPrefix + "/") {
            p = String(p.dropFirst(dataPrefix.count))
        }
        p = (p as NSString).standardizingPath
        guard p.hasPrefix("/") else { return nil }
        if p == "/" { return nil }
        for refused in ["/System", "/Volumes", "/private/var/vm", "/cores"]
        where p == refused || p.hasPrefix(refused + "/") { return nil }
        return p
    }

    /// Size of a path inside a mounted snapshot, in bytes (`du -sk`).
    func snapshotPathSize(mountPoint: String, absolutePath: String) -> Int64? {
        let result = runCommand("/usr/bin/du", ["-sk", mountPoint + absolutePath])
        guard result.status == 0 else { return nil }
        // du prints "<KB>\t<path>" — the first token is the size.
        guard let first = result.output.split(
                whereSeparator: { $0 == "\t" || $0 == " " || $0 == "\n" }).first,
              let kb = Int64(first) else { return nil }
        return kb * 1024
    }

    /// Free bytes on the Data volume (for the "is there room?" check).
    func freeSpaceOnDataVolume() -> Int64? {
        var fs = statfs()
        guard statfs("/System/Volumes/Data", &fs) == 0 else { return nil }
        return Int64(fs.f_bavail) * Int64(fs.f_bsize)
    }

    /// True when macOS protects the path with a "deny delete" ACL — the
    /// TCC-protected standard folders (Desktop, Documents, Downloads).
    /// Such folders cannot be renamed or moved, NOT EVEN WITH Full Disk
    /// Access (verified live 23.12.: `mv` of an ACL-protected folder
    /// returns "Permission denied" while content operations inside it
    /// work). The path restore therefore resets their content in place
    /// instead of swapping the folder.
    func isRenameBlocked(_ path: String) -> Bool {
        let result = runCommand("/bin/ls", ["-lde", path])
        guard result.status == 0 else { return false }
        return result.output.contains("deny delete")
    }

    /// True when the path CONTAINS this app's quarantine root — i.e. the
    /// home folder itself or any of its ancestors (/Users, /). Resetting
    /// such a folder would copy/move a tree into its own quarantine
    /// subdirectory (recursion into itself) and reset the app's own live
    /// state underneath the running app. The home folder also carries the
    /// "deny delete" ACL, so it would take the in-place branch and hit
    /// exactly that recursion. Rejected with a clear hint instead.
    func containsQuarantineRoot(_ path: String) -> Bool {
        let q = quarantineRoot.path
        return q == path || q.hasPrefix(path + "/")
    }

    /// Restores ONE folder or app from a snapshot — the "Ordner oder App
    /// zurücksetzen …" feature (design 23.12., Marcel). `livePath` is a
    /// Data-volume-absolute path (e.g. "/Applications/Foo.app"); the same
    /// path exists inside the mounted snapshot, so the mapping is 1:1.
    /// Services are only stopped (and health-checked) when the path touches
    /// a protected path; otherwise the quarantine + rename swap runs while
    /// everything keeps running. A path that does not exist live yet is
    /// simply copied in (no quarantine step).
    func restorePath(from entry: SnapshotEntry,
                     at livePath: String,
                     dryRun: Bool = false,
                     progress: @escaping (String) -> Void,
                     completion: @escaping (BackupOutcome) -> Void) {
        guard !isBusy else {
            completion(.fail("busy"))
            return
        }
        isBusy = true
        queue.async { [weak self] in
            guard let self else { return }
            defer { self.isBusy = false }
            let result = self.performPathRestore(entry: entry, livePath: livePath,
                                                 dryRun: dryRun, progress: progress)
            self.saveState()
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }

    private func performPathRestore(entry: SnapshotEntry,
                                    livePath: String,
                                    dryRun: Bool,
                                    progress: (String) -> Void) -> BackupOutcome {
        // Refuse the home folder (or any ancestor): it contains this app's
        // quarantine root, so a reset would copy/move a tree into its own
        // quarantine (recursion) and reset the app's live state underneath
        // the running app. Fail before mounting — nothing heavy happens.
        guard !containsQuarantineRoot(livePath) else {
            appendLog("path restore FAILED: refused (path contains the quarantine root): \(livePath)")
            return .fail("the home folder cannot be reset as a whole")
        }
        // Mount first, while everything still runs — a mount failure must
        // not take anything down.
        guard let mountPoint = mountSnapshot(entry.name) else {
            appendLog("path restore \(dryRun ? "dry-run " : "")FAILED: mount")
            return .fail(lastMountDenied ? "mount_denied" : "mount")
        }
        defer { unmountSnapshot() }

        let source = mountPoint + livePath
        guard FileManager.default.fileExists(atPath: source) else {
            appendLog("path restore \(dryRun ? "dry-run " : "")FAILED: not in snapshot: \(livePath)")
            return .fail("not_in_snapshot")
        }
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: source, isDirectory: &isDir)

        let stamp = Int(Date().timeIntervalSince1970)
        let workDir = dryRun
            ? FileManager.default.temporaryDirectory
                .appendingPathComponent("splashbar-path-restore-\(stamp)")
            : quarantineRoot.appendingPathComponent("path-restore-\(stamp)")
        let staging = workDir.appendingPathComponent("staging")
        let payload = staging.appendingPathComponent("payload")
        do {
            try FileManager.default.createDirectory(
                at: payload, withIntermediateDirectories: true)
        } catch {
            return .fail("work dir: \(error.localizedDescription)")
        }

        // Phase 1: stage from the read-only snapshot while the system keeps
        // running (same rationale as the full restore: no race with live
        // writers). A directory is copied by its contents; a single file is
        // copied under its own name.
        progress("copy:\(livePath)")
        let rsyncSource = isDir.boolValue ? source + "/" : source
        let result = runCommand("/usr/bin/rsync",
                                ["-a"] + socketExcludes(in: source)
                                + [rsyncSource, payload.path + "/"])
        guard result.status == 0 else {
            try? FileManager.default.removeItem(at: workDir)
            return .fail("rsync: \(result.output.trimmingCharacters(in: .whitespacesAndNewlines))")
        }

        if dryRun {
            try? FileManager.default.removeItem(at: workDir)
            appendLog("path restore dry-run OK: \(entry.name) path=\(livePath)")
            return .ok(livePath)
        }

        // Phase 2: swap. The live path is moved aside (quarantine, never
        // deleted) and the staged copy is renamed in. Services are only
        // stopped when the path touches a protected path — for an app
        // bundle or a Homebrew directory everything keeps running.
        let touchesProtected = protectedPaths().contains { p in
            livePath == p.absolute || livePath.hasPrefix(p.absolute + "/")
        }
        if touchesProtected {
            progress("stop")
            appendLog("path restore: stopping services (\(livePath) touches protected state)")
            stopServices()
        }

        let liveExisted = FileManager.default.fileExists(atPath: livePath)
        // macOS-protected folders (Desktop/Documents/Downloads carry a
        // "deny delete" ACL) cannot be renamed — even Full Disk Access
        // does not lift that (verified live 23.12.). For those the
        // content is reset IN PLACE instead: old content first goes to
        // the quarantine (never delete), then the staged snapshot
        // content is rsync'd over it. The folder itself (inode, ACL,
        // permissions) stays untouched; --delete removes files added
        // after the snapshot.
        let renameBlocked = isDir.boolValue && isRenameBlocked(livePath)

        if renameBlocked {
            appendLog("path restore: in-place mode (macOS-protected folder): \(livePath)")
            if liveExisted {
                let quarantined = workDir.appendingPathComponent("quarantined")
                do {
                    try FileManager.default.createDirectory(
                        at: quarantined, withIntermediateDirectories: true)
                } catch {
                    appendLog("path restore FAILED: quarantine copy: \(error.localizedDescription)")
                    if touchesProtected { startServices() }
                    try? FileManager.default.removeItem(at: workDir)
                    return .fail("quarantine: \(error.localizedDescription)")
                }
                progress("quarantine")
                let qResult = runCommand("/usr/bin/rsync",
                    ["-a"] + socketExcludes(in: livePath)
                    + [livePath + "/", quarantined.path + "/"])
                guard qResult.status == 0 else {
                    let detail = qResult.output.trimmingCharacters(in: .whitespacesAndNewlines)
                    appendLog("path restore FAILED: quarantine copy: \(detail)")
                    if touchesProtected { startServices() }
                    try? FileManager.default.removeItem(at: workDir)
                    return .fail("quarantine: \(detail)")
                }
                appendLog("path restore quarantine copy: \(livePath) -> \(quarantined.path)")
            }
            progress("swap:\(livePath)")
            let swapResult = runCommand("/usr/bin/rsync",
                ["-a", "--delete", payload.path + "/", livePath + "/"])
            guard swapResult.status == 0 else {
                let detail = swapResult.output.trimmingCharacters(in: .whitespacesAndNewlines)
                appendLog("path restore FAILED: in-place swap: \(detail)")
                if touchesProtected { startServices() }
                return .fail("swap: \(detail)")
            }
            appendLog("path restore swapped (in place): \(livePath)")
        } else {
            let aside = workDir.appendingPathComponent("aside")
            if liveExisted {
                do {
                    try FileManager.default.moveItem(atPath: livePath, toPath: aside.path)
                    appendLog("path restore quarantine: \(livePath) -> \(aside.path)")
                } catch {
                    appendLog("path restore FAILED: quarantine: \(error.localizedDescription)")
                    if touchesProtected { startServices() }
                    try? FileManager.default.removeItem(at: workDir)
                    return .fail("quarantine: \(error.localizedDescription)")
                }
            }
            do {
                // A running app can recreate the path between quarantine and
                // swap (the full restore hit this with ~/.splashbar) — remove a
                // fresh copy so the staged payload can move in.
                if liveExisted {
                    try? FileManager.default.removeItem(atPath: livePath)
                }
                if isDir.boolValue {
                    try FileManager.default.moveItem(atPath: payload.path, toPath: livePath)
                } else {
                    let fileName = (livePath as NSString).lastPathComponent
                    try FileManager.default.moveItem(
                        atPath: payload.appendingPathComponent(fileName).path, toPath: livePath)
                }
                appendLog("path restore swapped: \(livePath)")
            } catch {
                // Roll this path back from the quarantine.
                appendLog("path restore FAILED: swap: \(error.localizedDescription)")
                try? FileManager.default.removeItem(atPath: livePath)
                if liveExisted, FileManager.default.fileExists(atPath: aside.path) {
                    do {
                        try FileManager.default.moveItem(atPath: aside.path, toPath: livePath)
                        appendLog("path restore rollback: \(livePath)")
                    } catch {
                        appendLog("path restore rollback FAILED: \(livePath): \(error.localizedDescription)")
                    }
                }
                if touchesProtected { startServices() }
                try? FileManager.default.removeItem(at: workDir)
                return .fail("swap: \(error.localizedDescription)")
            }
        }
        try? FileManager.default.removeItem(at: staging)

        pruneQuarantine()
        if touchesProtected {
            progress("start")
            appendLog("path restore: starting services")
            startServices()
            var healthy = healthCheck()
            for _ in 0..<20 where !(healthy.gateway && healthy.splash) {
                Thread.sleep(forTimeInterval: 3)
                healthy = healthCheck()
            }
            guard healthy.gateway || healthy.splash else {
                appendLog("path restore: health check failed")
                return .fail("health")
            }
        }
        appendLog("path restore OK: \(entry.name) path=\(livePath)")
        return .ok(livePath)
    }

    /// Restores a state from a TAR archive exported by `export(…)` (the
    /// "Zustand sichern …" feature). The archive is verified, extracted into
    /// a staging dir while the system keeps running, then the same Phase-2
    /// swap as the snapshot restore applies: stop services, quarantine the
    /// live state, rename the staged dirs in, restart and health-check.
    func importArchive(at archive: URL,
                       progress: @escaping (String) -> Void,
                       completion: @escaping (BackupOutcome) -> Void) {
        guard !isBusy else {
            completion(.fail("busy"))
            return
        }
        isBusy = true
        queue.async { [weak self] in
            guard let self else { return }
            defer { self.isBusy = false }
            self.importArchiveSync(at: archive, progress: progress,
                                   completion: completion)
        }
    }

    private func importArchiveSync(at archive: URL,
                                   progress: (String) -> Void,
                                   completion: @escaping (BackupOutcome) -> Void) {
        func fail(_ message: String, restartServices: Bool) {
            appendLog("import FAILED: \(message)")
            if restartServices { startServices() }
            DispatchQueue.main.async { completion(.fail(message)) }
        }

        // Verify the archive actually holds the expected state paths.
        let list = runCommand("/usr/bin/tar", ["-tf", archive.path])
        guard list.status == 0 else {
            fail("archive unreadable: \(list.output.trimmingCharacters(in: .whitespacesAndNewlines))",
                 restartServices: false)
            return
        }
        let names = list.output.split(separator: "\n").map(String.init)
        let covered = protectedPaths().filter { path in
            guard let rel = path.homeRelative else { return false }
            return names.contains { $0 == rel || $0.hasPrefix(rel + "/") }
        }
        guard !covered.isEmpty else {
            fail("archive contains none of the protected paths", restartServices: false)
            return
        }
        appendLog("import \(archive.lastPathComponent) paths=[\(covered.map { $0.id }.joined(separator: ", "))]")

        let stamp = Int(Date().timeIntervalSince1970)
        let workDir = quarantineRoot.appendingPathComponent("import-\(stamp)")
        let staging = workDir.appendingPathComponent("staging")
        do {
            try FileManager.default.createDirectory(
                at: staging, withIntermediateDirectories: true)
        } catch {
            fail("work dir: \(error.localizedDescription)", restartServices: false)
            return
        }

        // Phase 1: extract the archive into the staging dir.
        progress("copy:backup.path.archive")
        let extract = runCommand(
            "/usr/bin/tar",
            ["-xf", archive.path, "-C", staging.path,
             "--exclude", "*.sock"])
        guard extract.status == 0 else {
            try? FileManager.default.removeItem(at: workDir)
            fail("extract: \(extract.output.trimmingCharacters(in: .whitespacesAndNewlines))",
                 restartServices: false)
            return
        }

        // Phase 2: stop services, quarantine live paths, swap staged in.
        progress("stop")
        appendLog("import: stopping services")
        stopServices()
        for path in covered {
            progress("swap:\(path.id)")
            let aside = workDir.appendingPathComponent(path.id).path
            do {
                try FileManager.default.moveItem(atPath: path.absolute, toPath: aside)
                appendLog("quarantine: \(path.id) -> \(aside)")
            } catch {
                appendLog("quarantine \(path.id) skipped: \(error.localizedDescription)")
            }
            do {
                // The running SplashBar app itself writes into ~/.splashbar
                // and can recreate the directory between the quarantine and
                // this rename — remove such a fresh copy so the staged
                // directory can move in.
                try? FileManager.default.removeItem(atPath: path.absolute)
                try FileManager.default.moveItem(
                    atPath: staging.appendingPathComponent(path.homeRelative ?? path.id).path,
                    toPath: path.absolute)
                appendLog("swapped: \(path.id)")
            } catch {
                try? FileManager.default.removeItem(atPath: path.absolute)
                if FileManager.default.fileExists(atPath: aside) {
                    do {
                        try FileManager.default.moveItem(atPath: aside, toPath: path.absolute)
                        appendLog("rollback \(path.id)")
                    } catch {
                        appendLog("rollback \(path.id) FAILED: \(error.localizedDescription)")
                    }
                }
                try? FileManager.default.removeItem(at: workDir)
                fail("swap \(path.id): \(error.localizedDescription)", restartServices: true)
                return
            }
        }
        try? FileManager.default.removeItem(at: staging)

        pruneQuarantine()
        progress("start")
        appendLog("import: starting services")
        startServices()
        var healthy = healthCheck()
        for _ in 0..<20 where !(healthy.gateway && healthy.splash) {
            Thread.sleep(forTimeInterval: 3)
            healthy = healthCheck()
        }
        guard healthy.gateway || healthy.splash else {
            appendLog("import: health check failed")
            DispatchQueue.main.async { completion(.fail("health")) }
            return
        }

        let detail = covered.map { $0.id }.joined(separator: ", ")
        appendLog("import OK: \(archive.lastPathComponent) paths=[\(detail)]")
        DispatchQueue.main.async { completion(.ok(detail)) }
    }

    /// Keeps only the 3 most recent quarantine directories (~21 GB worst
    /// case at 7 GB per state — quarantine is disk space, not free safety).
    private func pruneQuarantine() {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: quarantineRoot,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return }
        let dated = items.compactMap { url -> (URL, Date)? in
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? Date.distantPast
            return (url, date)
        }.sorted { $0.1 > $1.1 }
        for (dir, _) in dated.dropFirst(3) {
            try? fm.removeItem(at: dir)
            appendLog("quarantine pruned: \(dir.lastPathComponent)")
        }
    }

    /// Manual snapshot ("Jetzt anlegen"). Counts as an hourly snapshot and
    /// becomes the known-good anchor when the services are healthy.
    func manualSnapshot(completion: @escaping (SnapshotEntry?, Bool) -> Void) {
        guard !isBusy else {
            DispatchQueue.main.async { completion(nil, false) }
            return
        }
        isBusy = true
        queue.async { [weak self] in
            guard let self else { return }
            defer { self.isBusy = false }
            guard let entry = self.createSnapshot() else {
                self.saveState()
                DispatchQueue.main.async { completion(nil, false) }
                return
            }
            let health = self.healthCheck()
            let isHealthy = health.gateway && health.splash
            self.state.hourly.insert(entry, at: 0)
            self.state.lastBackupAt = Date()
            if isHealthy { self.state.lastKnownGood = entry }
            while self.state.hourly.count > Self.hourlyLimit {
                self.deleteSnapshot(self.state.hourly.removeLast())
            }
            self.saveState()
            self.appendLog("manual snapshot \(entry.name) healthy=\(isHealthy)")
            DispatchQueue.main.async { completion(entry, isHealthy) }
        }
    }

    // MARK: TAR export / import

    /// Exports the protected paths (optionally including the model cache)
    /// as a TAR archive. `homeRelative` paths are archived relative to $HOME.
    func export(includeModels: Bool,
                extraHomePaths: [String] = [],
                to destination: URL,
                isCancelled: @escaping () -> Bool = { false },
                progress: @escaping (String) -> Void,
                completion: @escaping (BackupOutcome) -> Void) {
        guard !isBusy else {
            completion(.fail("busy"))
            return
        }
        isBusy = true
        queue.async { [weak self] in
            guard let self else { return }
            defer { self.isBusy = false }
            // The "models" protected path (the whole HF hub cache) is never
            // part of the base set: it is added explicitly below, either in
            // full ("alle Modelle") or as a single model dir ("aktuelles
            // Modell", via extraHomePaths).
            let allPaths = self.protectedPaths()
            let paths = allPaths.filter {
                $0.homeRelative != nil && $0.id != "models"
            }
            guard !paths.isEmpty else {
                DispatchQueue.main.async {
                    completion(.fail("no paths"))
                }
                return
            }
            progress("tar")
            let home = FileManager.default.homeDirectoryForCurrentUser
            // bsdtar's pax format cannot archive sockets (the gateway's
            // gateway.sock comes and goes) and chokes on some extended
            // attributes — both would abort the whole export.
            var args = ["--exclude", "*.sock", "--no-xattrs",
                        "-cf", destination.path, "-C", home.path]
            for path in paths {
                args.append(path.homeRelative!)
            }
            if includeModels,
               let models = allPaths.first(where: { $0.id == "models" }),
               let rel = models.homeRelative {
                args.append(rel)
            }
            // Single model dirs for the "current model only" scope.
            args += extraHomePaths
            let result = runCommand("/usr/bin/tar", args, isCancelled: isCancelled)
            let outcome: BackupOutcome
            if result.status == 0 {
                self.appendLog("export OK: \(destination.lastPathComponent)")
                outcome = .ok(destination.lastPathComponent)
            } else {
                self.appendLog("export FAILED: \(result.output)")
                try? FileManager.default.removeItem(at: destination)
                outcome = .fail(result.output.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            DispatchQueue.main.async {
                completion(outcome)
            }
        }
    }

    /// Lists export archives (state-*.tar) in ~/SplashBar-Backups, newest first.
    func listExports() -> [URL] {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("SplashBar-Backups")
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else {
            return []
        }
        return files
            .filter { $0.hasPrefix("state-") && $0.hasSuffix(".tar") }
            .sorted { $0 > $1 }
            .map { dir.appendingPathComponent($0) }
    }

    // MARK: helpers

    private static func date(fromSnapshotName name: String) -> Date? {
        // com.apple.TimeMachine.2026-11-29-122530.local
        let pattern = #"com\.apple\.TimeMachine\.(\d{4})-(\d{2})-(\d{2})-(\d{2})(\d{2})(\d{2})\.local"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(name.startIndex..., in: name)
        guard let match = regex.firstMatch(in: name, range: range) else { return nil }
        func group(_ i: Int) -> Int? {
            guard let r = Range(match.range(at: i), in: name) else { return nil }
            return Int(name[r])
        }
        var components = DateComponents()
        components.year = group(1)
        components.month = group(2)
        components.day = group(3)
        components.hour = group(4)
        components.minute = group(5)
        components.second = group(6)
        var calendar = Calendar.current
        calendar.timeZone = TimeZone.current
        return calendar.date(from: components)
    }

    private static func snapshotStamp(in output: String) -> String? {
        let pattern = #"Created local snapshot with date: (\d{4}-\d{2}-\d{2}-\d{6})"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(output.startIndex..., in: output)
        guard let match = regex.firstMatch(in: output, range: range),
              let r = Range(match.range(at: 1), in: output) else { return nil }
        return String(output[r])
    }

    /// Menu label for "last known good": the base label plus the snapshot's
    /// age, or the plain label when no anchor exists yet.
    func knownGoodMenuTitle() -> String {
        guard let good = state.lastKnownGood else {
            return tr("menu.backup.knowngood")
        }
        return tr("menu.backup.knowngood") + " (" + relativeAge(good.date) + ")"
    }

    /// Menu label for the "Autosnapshots" toggle: the base label, plus the
    /// age of the last automatic snapshot while the feature is on. The
    /// checkmark state (on/off) is set by the app from autoSnapshotsEnabled.
    func autosnapMenuTitle() -> String {
        guard autoSnapshotsEnabled, let last = state.lastBackupAt else {
            return tr("menu.backup.autosnap")
        }
        return tr("menu.backup.autosnap") + " (" + relativeAge(last) + ")"
    }

    /// Short human-readable age for the menu ("vor 42 min").
    func relativeAge(_ date: Date) -> String {
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 60 { return tr("backup.age.now") }
        if seconds < 3600 { return tr("backup.age.minutes", seconds / 60) }
        if seconds < 86400 { return tr("backup.age.hours", seconds / 3600) }
        return tr("backup.age.days", seconds / 86400)
    }
}
