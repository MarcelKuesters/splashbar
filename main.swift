import Cocoa
import UniformTypeIdentifiers
import UserNotifications

struct SplashBarSettings {
    /// Read from Info.plist at runtime (build.sh sets CFBundleShortVersionString);
    /// the fallback covers running the binary outside of a bundle (e.g. from Xcode).
    static let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        ?? "0.1.1"
    /// Sentinel for the Splash installation found on the user's PATH (for
    /// example a Homebrew install). Any other value is a version that SplashBar
    /// downloads itself into `~/.splashbar/splash-versions/<version>`.
    static let globalVersion = "global"
    static let defaultLaunchdLabel = "local.llm.splash"
    /// The LaunchAgent that makes SplashBar *itself* start at login (installed
    /// by build.sh). Managed by the "Launch at login" setting; its contents are
    /// fixed, so it can be removed and recreated freely.
    static let appAgentLabel = "local.splashbar"
    static var appAgentPlistPath: String {
        NSHomeDirectory() + "/Library/LaunchAgents/\(appAgentLabel).plist"
    }
    static let defaultServerURL = URL(string: "http://127.0.0.1:8080")!
    static let defaultLogPath = NSHomeDirectory() + "/Library/Logs/Splash/splash.log"
    static let defaultRefreshInterval: TimeInterval = 5
    static let defaultRequestTimeout: TimeInterval = 2
    static let defaultIdleThresholdGB = 3.0
    static let defaultModelID = ""
    static let defaultMaxContext = ContextSize.auto
    static let defaultAPIKey = ""
    static let defaultAllowedHost = ""
    /// Where the Hugging Face hub cache lives. Splash reads this directory from
    /// the HF_HUB_CACHE environment variable (via huggingface_hub); the default
    /// is the standard location. Changing it redirects all future model
    /// downloads without touching Splash.
    static let defaultModelCacheDirectory = NSHomeDirectory() + "/.cache/huggingface/hub"

    private enum Key {
        static let versionLabel = "versionLabel"
        static let launchdLabel = "launchdLabel"
        static let serverURL = "serverURL"
        static let agentPlistPath = "agentPlistPath"
        static let logPath = "logPath"
        static let refreshInterval = "refreshInterval"
        static let requestTimeout = "requestTimeout"
        static let idleThresholdGB = "idleThresholdGB"
        static let modelID = "modelID"
        static let additionalModelsPath = "additionalModelsPath"
        static let maxContext = "maxContext"
        static let apiKey = "apiKey"
        static let allowedHost = "allowedHost"
        static let modelCacheDirectory = "modelCacheDirectory"
        static let selectedVersion = "selectedVersion"
        static let launchAtLogin = "launchAtLogin"
        static let agentReadOnly = "agentReadOnly"
        static let autoUpdateSplash = "autoUpdateSplash"
    }

    var versionLabel: String
    var launchdLabel: String
    var serverURL: URL
    var agentPlistPath: String
    var logPath: String
    var refreshInterval: TimeInterval
    var requestTimeout: TimeInterval
    var idleThresholdGB: Double
    var modelID: String
    var additionalModelsPath: String
    var maxContext: ContextSize
    var apiKey: String
    var allowedHost: String
    var modelCacheDirectory: String
    var selectedVersion: String
    /// Whether SplashBar itself starts at login (its own LaunchAgent).
    var launchAtLogin: Bool
    /// "External agent" mode (issue #21 point 2): SplashBar only READS the
    /// server's LaunchAgent (status + Start/Stop via launchctl) and never
    /// writes its plist — no RunAtLoad sync, no serve-argument/KeepAlive
    /// enforcement on save, no auto-repair re-pointing. For people who run
    /// their own agent (e.g. a KeepAlive wrapper serving a tailnet). Default
    /// off = SplashBar manages the agent as before; the crash watchdog only
    /// runs in managed mode.
    var agentReadOnly: Bool
    /// Download and offer newer Splash releases automatically (daily check,
    /// background download, user-confirmed switch). Default on; the bundled
    /// version stays the offline floor. See scheduleAutoUpdateChecks().
    var autoUpdateSplash: Bool

    /// `readAPIKey: false` skips the Keychain: headless CLI modes that never
    /// use the key (e.g. --check-update) must not block on an access prompt,
    /// which an ad-hoc-signed rebuild raises again for the same item.
    init(defaults: UserDefaults = .standard, readAPIKey: Bool = true) {
        versionLabel = Self.appVersion
        launchdLabel = defaults.string(forKey: Key.launchdLabel) ?? Self.defaultLaunchdLabel
        serverURL = URL(string: defaults.string(forKey: Key.serverURL) ?? "") ?? Self.defaultServerURL
        agentPlistPath = defaults.string(forKey: Key.agentPlistPath)
            ?? NSHomeDirectory() + "/Library/LaunchAgents/\(launchdLabel).plist"
        logPath = defaults.string(forKey: Key.logPath) ?? Self.defaultLogPath
        refreshInterval = defaults.object(forKey: Key.refreshInterval) as? Double ?? Self.defaultRefreshInterval
        requestTimeout = defaults.object(forKey: Key.requestTimeout) as? Double ?? Self.defaultRequestTimeout
        idleThresholdGB = defaults.object(forKey: Key.idleThresholdGB) as? Double ?? Self.defaultIdleThresholdGB
        modelID = defaults.string(forKey: Key.modelID) ?? Self.defaultModelID
        additionalModelsPath = defaults.string(forKey: Key.additionalModelsPath) ?? ""
        maxContext = ContextSize(rawValue: defaults.string(forKey: Key.maxContext) ?? "") ?? Self.defaultMaxContext
        // Key lives in the Keychain (issue #21, 5b); a legacy plaintext
        // value migrates on first read and is removed from the plist.
        if readAPIKey {
            APIKeyStore.migrateIfNeeded(defaults: defaults)
            apiKey = APIKeyStore.read()
        } else {
            apiKey = ""
        }
        allowedHost = defaults.string(forKey: Key.allowedHost) ?? Self.defaultAllowedHost
        modelCacheDirectory = defaults.string(forKey: Key.modelCacheDirectory) ?? Self.defaultModelCacheDirectory
        // Fresh installs default to the bundled standard version when the
        // app ships one — "always working" without any download — else the
        // global PATH install as before.
        selectedVersion = defaults.string(forKey: Key.selectedVersion)
            ?? (bundledSplashVersions().first ?? Self.globalVersion)
        // First start (no stored value yet): follow what is actually on disk,
        // so the checkbox matches the current launch-at-login behavior.
        launchAtLogin = defaults.object(forKey: Key.launchAtLogin) as? Bool
            ?? FileManager.default.fileExists(atPath: Self.appAgentPlistPath)
        agentReadOnly = defaults.object(forKey: Key.agentReadOnly) as? Bool ?? false
        autoUpdateSplash = defaults.object(forKey: Key.autoUpdateSplash) as? Bool ?? true
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(versionLabel, forKey: Key.versionLabel)
        defaults.set(launchdLabel, forKey: Key.launchdLabel)
        defaults.set(serverURL.absoluteString, forKey: Key.serverURL)
        defaults.set(agentPlistPath, forKey: Key.agentPlistPath)
        defaults.set(logPath, forKey: Key.logPath)
        defaults.set(refreshInterval, forKey: Key.refreshInterval)
        defaults.set(requestTimeout, forKey: Key.requestTimeout)
        defaults.set(idleThresholdGB, forKey: Key.idleThresholdGB)
        defaults.set(modelID, forKey: Key.modelID)
        defaults.set(additionalModelsPath, forKey: Key.additionalModelsPath)
        defaults.set(maxContext.rawValue, forKey: Key.maxContext)
        APIKeyStore.write(apiKey) // Keychain — never back into the plaintext plist
        defaults.removeObject(forKey: Key.apiKey)
        defaults.set(allowedHost, forKey: Key.allowedHost)
        defaults.set(modelCacheDirectory, forKey: Key.modelCacheDirectory)
        defaults.set(selectedVersion, forKey: Key.selectedVersion)
        defaults.set(launchAtLogin, forKey: Key.launchAtLogin)
        defaults.set(agentReadOnly, forKey: Key.agentReadOnly)
        defaults.set(autoUpdateSplash, forKey: Key.autoUpdateSplash)
    }
}

struct CommandResult {
    var status: Int32
    var output: String
}

final class VersionChangeDiagnostics {
    private let lock = NSLock()
    private var fileURL: URL?

    func begin(version: String) -> URL? {
        lock.lock()
        defer { lock.unlock() }

        let directory = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Logs/SplashBar", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let timestamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let suffix = String(UUID().uuidString.prefix(8))
            let url = directory.appendingPathComponent("version-change-\(timestamp)-\(suffix).log")
            let header = "SplashBar version change to \(version)\nStarted: \(Date())\nmacOS: \(ProcessInfo.processInfo.operatingSystemVersionString)\n\n"
            try header.write(to: url, atomically: true, encoding: .utf8)
            fileURL = url
            return url
        } catch {
            fileURL = nil
            return nil
        }
    }

    func record(_ text: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let fileURL, let data = (text + "\n").data(using: .utf8),
              let handle = try? FileHandle(forWritingTo: fileURL) else { return }
        defer { try? handle.close() }
        do {
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } catch { }
    }

    func currentURL() -> URL? {
        lock.lock()
        defer { lock.unlock() }
        return fileURL
    }

    func end() {
        lock.lock()
        defer { lock.unlock() }
        fileURL = nil
    }
}

let versionChangeDiagnostics = VersionChangeDiagnostics()

struct SplashRelease {
    var version: String
    var archiveURL: String
    var checksumURL: String
    /// Archive size in bytes, from the GitHub API. Zero when unknown.
    var size: Int = 0
}

struct LocalModel {
    var id: String
    var source: String
}

final class ModelSelectionCoordinator: NSObject, NSTextFieldDelegate {
    let compatibleField: NSComboBox
    let customField: NSTextField

    init(compatibleField: NSComboBox, customField: NSTextField) {
        self.compatibleField = compatibleField
        self.customField = customField
    }

    @objc func modelListChanged(_ sender: NSComboBox) {
        clearSelection(in: compatibleField)
        customField.stringValue = ""
    }

    func controlTextDidChange(_ notification: Notification) {
        clearSelection(in: compatibleField)
    }

    private func clearSelection(in field: NSComboBox) {
        let selectedIndex = field.indexOfSelectedItem
        if selectedIndex >= 0 { field.deselectItem(at: selectedIndex) }
        field.stringValue = ""
    }
}

let suggestedModelIDs = [
    "mlx-community/Qwen3.8-27B-4bit",
    "mlx-community/Qwen3.6-35B-A3B-4bit",
    "unsloth/Qwen3.8-27B-GGUF:UD-Q4_K_M",
    "unsloth/Qwen3.6-35B-A3B-GGUF:UD-Q4_K_M"
]

func versionComponents(_ version: String) -> [Int]? {
    guard let range = version.range(of: #"\d+(?:\.\d+){1,2}"#, options: .regularExpression) else { return nil }
    let parts = version[range].split(separator: ".").compactMap { Int($0) }
    return parts.isEmpty ? nil : parts
}

func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult? {
    guard let left = versionComponents(lhs), let right = versionComponents(rhs) else { return nil }
    for index in 0..<max(left.count, right.count) {
        let l = index < left.count ? left[index] : 0
        let r = index < right.count ? right[index] : 0
        if l < r { return .orderedAscending }
        if l > r { return .orderedDescending }
    }
    return .orderedSame
}

/// True when `candidate` is strictly newer than `current` — both sides must
/// parse as versions, so an unparseable string never triggers an action.
func versionIsNewer(_ candidate: String, than current: String) -> Bool {
    compareVersions(candidate, current) == .orderedDescending
}

/// UserDefaults keys for the automatic-update runtime state (machine state,
/// not user settings). One GitHub API call per day is the throttle.
let kLastSplashUpdateCheck = "lastSplashUpdateCheck"
let kPendingUpdateVersion = "pendingUpdateVersion"
let kUpdateCheckInterval: TimeInterval = 24 * 3600
/// How often the timer asks; the stored timestamp, written only after a
/// successful fetch, keeps real checks to one per kUpdateCheckInterval. A
/// failed check (offline, GitHub down) is retried at the next tick.
let kUpdateTimerInterval: TimeInterval = 3600

func compatibilityLabel(for modelID: String, splashVersion: String) -> String {
    guard versionComponents(splashVersion) != nil else { return tr("model.compat.unknown") }
    if modelID.hasSuffix("-Splash") {
        return compareVersions(splashVersion, "1.3.0") != .orderedDescending
            ? tr("model.compat.until")
            : tr("model.compat.incompat")
    }
    if suggestedModelIDs.contains(modelID) {
        return compareVersions(splashVersion, "1.1.0") != .orderedAscending
            ? tr("model.compat.ok")
            : tr("model.compat.unverified")
    }
    return tr("model.compat.unknown")
}

func modelPayloadExists(in directory: URL) -> Bool {
    guard let children = try? FileManager.default.contentsOfDirectory(
        at: directory,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
    ) else { return false }
    func isPayload(_ child: URL) -> Bool {
        let ext = child.pathExtension.lowercased()
        if ["gguf", "safetensors", "mlx", "bin", "onnx"].contains(ext) { return true }
        if child.lastPathComponent == "config.json" || child.lastPathComponent == "model.safetensors.index.json" { return true }
        return false
    }
    if children.contains(where: isPayload) { return true }
    // LM Studio stores some Splash-era packages in target/ and draft/ subfolders.
    for child in children {
        guard ["target", "draft", "weights", "model"].contains(child.lastPathComponent.lowercased()) else { continue }
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: child.path, isDirectory: &isDirectory), isDirectory.boolValue,
           let nested = try? FileManager.default.contentsOfDirectory(at: child, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]),
           nested.contains(where: isPayload) {
            return true
        }
    }
    return false
}

func localModels(in rootPath: String, source: String) -> [LocalModel] {
    let root = URL(fileURLWithPath: expandedPath(rootPath), isDirectory: true).standardizedFileURL
    guard FileManager.default.fileExists(atPath: root.path) else { return [] }
    var found: [LocalModel] = []
    var visited = Set<String>()

    func add(_ id: String) {
        guard id.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*(?::[A-Za-z0-9._-]+)?$"#, options: .regularExpression) != nil,
              visited.insert(id).inserted else { return }
        found.append(LocalModel(id: id, source: source))
    }

    if root.lastPathComponent.hasPrefix("models--") {
        // Strip ONLY the leading "models--" prefix: an owner such as
        // "meta-models" contains "models--" again inside the folder name,
        // and a global replace would swallow it and break the owner/repo
        // split (the repo would silently drop out of the scan).
        let components = String(root.lastPathComponent.dropFirst("models--".count))
            .components(separatedBy: "--")
        if components.count >= 2 && modelPayloadExists(in: root) {
            add("\(components[0])/\(components.dropFirst().joined(separator: "--"))")
        }
    } else if modelPayloadExists(in: root) {
        let parts = root.pathComponents
        if parts.count >= 2 { add("\(parts[parts.count - 2])/\(parts[parts.count - 1])") }
    }

    // Hugging Face Hub cache: models--publisher--repository/snapshots/<revision>/...
    if let entries = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
        for entry in entries where entry.lastPathComponent.hasPrefix("models--") {
            // Only the leading prefix goes — see the note in the branch
            // above; owners like "meta-models" would otherwise break here.
            let components = String(entry.lastPathComponent.dropFirst("models--".count))
                .components(separatedBy: "--")
            guard components.count >= 2 else { continue }
            let snapshots = entry.appendingPathComponent("snapshots", isDirectory: true)
            let hasSnapshot = ((try? FileManager.default.contentsOfDirectory(atPath: snapshots.path)) ?? []).contains {
                modelPayloadExists(in: snapshots.appendingPathComponent($0, isDirectory: true))
            }
            if hasSnapshot {
                let bareID = "\(components[0])/\(components.dropFirst().joined(separator: "--"))"
                add(bareID)
                // Derive the variant suffix from the snapshot's GGUF names
                // ("Qwen3.6-35B-A3B-UD-Q4_K_M.gguf" -> UD-Q4_K_M), so the
                // picker offers the same ID Splash installed under.
                let repoName = components.dropFirst().joined(separator: "--")
                var base = repoName
                for suffix in ["-GGUF", "-gguf"] where base.hasSuffix(suffix) {
                    base = String(base.dropLast(suffix.count))
                }
                for snapshot in ((try? FileManager.default.contentsOfDirectory(atPath: snapshots.path)) ?? []) {
                    let files = (try? FileManager.default.contentsOfDirectory(atPath: snapshots.appendingPathComponent(snapshot, isDirectory: true).path)) ?? []
                    for file in files where file.hasSuffix(".gguf") {
                        let stem = String(file.dropLast(5))
                        // Vision projectors ("…-mmproj-BF16.gguf") are not
                        // quant variants; Splash excludes them from target
                        // selection, so they must not become :VARIANT ids.
                        // LoRA adapters ("…-Uncensored-LoRA.gguf", "…-Repair-
                        // LoRA.gguf") are companions beside a model, never
                        // standalone targets — skip them like mmproj.
                        guard stem.lowercased().contains("mmproj") == false,
                              stem.lowercased().contains("lora") == false,
                              stem.hasPrefix(base + "-") else { continue }
                        var variant = String(stem.dropFirst(base.count + 1))
                        // Split parts ("…-AD-Q4_K_M-00001-of-00002") are one
                        // variant across numbered shards; without collapsing
                        // the suffix every shard becomes its own :VARIANT id
                        // and the picker lists the same model once per part.
                        if let range = variant.range(of: #"-\d+-of-\d+$"#, options: .regularExpression) {
                            variant = String(variant[..<range.lowerBound])
                        }
                        guard !variant.isEmpty else { continue }
                        add("\(components[0])/\(repoName):\(variant)")
                    }
                    // Folder-split layouts (Qwen4's GGUF): the variant names
                    // a SUBFOLDER of the snapshot holding the split parts,
                    // which no root file names. Splash selects such a folder
                    // by :VARIANT, so offer the ID the same way.
                    let snapshotURL = snapshots.appendingPathComponent(snapshot, isDirectory: true)
                    for sub in ((try? FileManager.default.contentsOfDirectory(atPath: snapshotURL.path)) ?? []) {
                        let subURL = snapshotURL.appendingPathComponent(sub, isDirectory: true)
                        var isDir: ObjCBool = false
                        guard FileManager.default.fileExists(atPath: subURL.path, isDirectory: &isDir), isDir.boolValue else { continue }
                        let servable = ((try? FileManager.default.contentsOfDirectory(atPath: subURL.path)) ?? [])
                            .filter { $0.hasSuffix(".gguf") }
                            .filter { name in
                                // MTP heads and importance matrices are
                                // companions beside a model, never targets.
                                let s = name.lowercased()
                                return !s.hasPrefix("mtp-") && !s.hasPrefix("imatrix")
                            }
                        guard !servable.isEmpty else { continue }
                        add("\(components[0])/\(repoName):\(sub)")
                    }
                }
            }
        }
    }

    // LM Studio and custom roots: publisher/repository/weights (or a direct model folder).
    let enumerator = FileManager.default.enumerator(
        at: root,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles, .skipsPackageDescendants]
    )
    while let item = enumerator?.nextObject() as? URL {
        if item.pathComponents.contains(where: { $0.hasPrefix("models--") }) {
            enumerator?.skipDescendants()
            continue
        }
        let depth = item.pathComponents.count - root.pathComponents.count
        guard depth >= 2 else { continue }
        guard depth <= 4 else {
            enumerator?.skipDescendants()
            continue
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: item.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
        if modelPayloadExists(in: item) {
            let relative = item.pathComponents.dropFirst(root.pathComponents.count)
            let parts = Array(relative)
            if parts.count >= 2 {
                add("\(parts[parts.count - 2])/\(parts[parts.count - 1])")
            } else if parts.count == 1 {
                let parent = root.lastPathComponent
                if parent.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil {
                    add("\(parent)/\(parts[0])")
                }
            }
            enumerator?.skipDescendants()
        }
    }
    return found
}

func availableLocalModels(additionalPath: String) -> [LocalModel] {
    var paths: [(String, String)] = []
    if let cache = ProcessInfo.processInfo.environment["HF_HUB_CACHE"], !cache.isEmpty {
        paths.append((cache, "Hugging Face"))
    } else if let home = ProcessInfo.processInfo.environment["HF_HOME"], !home.isEmpty {
        paths.append((URL(fileURLWithPath: home).appendingPathComponent("hub").path, "Hugging Face"))
    }
    paths.append((NSHomeDirectory() + "/.cache/huggingface/hub", "Splash / Hugging Face"))
    paths.append((NSHomeDirectory() + "/.lmstudio/models", "LM Studio"))
    if !additionalPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        paths.append((additionalPath, tr("model.source.additional")))
    }

    var results: [LocalModel] = []
    var seen = Set<String>()
    for (path, source) in paths {
        for model in localModels(in: path, source: source) where seen.insert(model.id).inserted {
            results.append(model)
        }
    }
    return results.sorted { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }
}

func availableModelChoices(additionalPath: String, splashVersion: String, preserving selectedModelID: String?) -> [String] {
    // Only models that are actually on this Mac; suggestions that were
    // never downloaded are noise in a picker.
    var models = availableLocalModels(additionalPath: additionalPath)
    // Draft repositories are not servable main models. The -DFlash2 suffix
    // covers the incoai drafts; a catalog entry's resolved draft repo is
    // filtered too — Glimmer's draft lives under meta-models and ends in
    // -assistant, which no suffix rule would catch.
    let draftRepos = Set(ModelCatalog().allEntries.map { draftRepoID(for: $0.id) })
    models.removeAll { $0.id.lowercased().hasSuffix("-dflash2") || draftRepos.contains($0.id) }
    // A repo scanned without its variant is redundant when a variant of the
    // same repo is present.
    let variantIDs = Set(models.map(\.id).filter { $0.contains(":") })
    models.removeAll { model in
        !model.id.contains(":") && variantIDs.contains { $0.hasPrefix(model.id + ":") }
    }
    if let selectedModelID, !selectedModelID.isEmpty, !models.contains(where: { $0.id == selectedModelID }) {
        models.append(LocalModel(id: selectedModelID, source: tr("model.source.selected")))
    }
    return models.sorted { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }.map(\.id)
}

/// Runs `executable` with `arguments` and captures its combined output.
/// `isCancelled` is polled while the process runs; once it returns true the
/// process is terminated (SIGTERM, then SIGKILL if it lingers) and the
/// result carries the process's termination status.
func runCommand(
    _ executable: String,
    _ arguments: [String],
    isCancelled: @escaping () -> Bool = { false }
) -> CommandResult {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments

    let outputURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("splashbar-command-\(UUID().uuidString).log")
    guard FileManager.default.createFile(atPath: outputURL.path, contents: nil),
          let outputFile = try? FileHandle(forWritingTo: outputURL) else {
        return CommandResult(status: -1, output: "Could not create command output file")
    }
    defer { try? FileManager.default.removeItem(at: outputURL) }
    process.standardOutput = outputFile
    process.standardError = outputFile

    do {
        try process.run()
        while process.isRunning {
            if isCancelled() {
                process.terminate()
                let deadline = Date().addingTimeInterval(5)
                while process.isRunning, Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.1)
                }
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
                process.waitUntilExit()
            }
            if process.isRunning {
                Thread.sleep(forTimeInterval: 0.25)
            }
        }
        process.waitUntilExit()
        try outputFile.close()
        let output = (try? String(contentsOf: outputURL, encoding: .utf8)) ?? ""
        versionChangeDiagnostics.record("$ \(executable) \(arguments.map(shellQuote).joined(separator: " "))\nexit status: \(process.terminationStatus)\n\(output)")
        return CommandResult(status: process.terminationStatus, output: output.trimmingCharacters(in: .whitespacesAndNewlines))
    } catch {
        try? outputFile.close()
        let message = error.localizedDescription
        versionChangeDiagnostics.record("$ \(executable) \(arguments.map(shellQuote).joined(separator: " "))\nprocess launch error: \(message)")
        return CommandResult(status: -1, output: message)
    }
}

func executablePath(_ name: String, candidates: [String]) -> String? {
    if let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
        return found
    }
    let found = sh("command -v \(shellQuote(name))")
    return found.isEmpty ? nil : found
}

/// The Splash executable visible on the user's PATH (for example the
/// Homebrew install). SplashBar only reads this location, never writes to it.
func globalSplashExecutablePath() -> String? {
    executablePath("splash", candidates: ["/opt/homebrew/bin/splash", "/usr/local/bin/splash"])
}

/// Root of the versions SplashBar manages itself, nvm-style.
func splashVersionsDirectory() -> URL {
    URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent(".splashbar", isDirectory: true)
        .appendingPathComponent("splash-versions", isDirectory: true)
}

/// The `splash` executable of a version SplashBar downloaded itself.
func localSplashExecutablePath(forVersion version: String) -> String? {
    guard version.range(of: #"^\d+(?:\.\d+){1,3}$"#, options: .regularExpression) != nil else { return nil }
    let path = splashVersionsDirectory()
        .appendingPathComponent(version, isDirectory: true)
        .appendingPathComponent("splash")
        .path
    return FileManager.default.isExecutableFile(atPath: path) ? path : nil
}

/// The executable SplashBar launches for a self-managed version: the copy
/// bundled with the app — the standard, always available without any
/// download — else the user's downloaded copy under
/// `~/.splashbar/splash-versions` (additional versions), else nil.
func splashExecutablePath(forVersion version: String) -> String? {
    if let bundled = bundledSplashVersionDirectory(forVersion: version) {
        return bundled.appendingPathComponent("splash").path
    }
    return localSplashExecutablePath(forVersion: version)
}

/// The executable SplashBar launches for the current selection: the user's
/// global install for `global`, otherwise the bundled standard or the
/// locally downloaded version.
func selectedSplashExecutablePath(selectedVersion: String) -> String? {
    if selectedVersion == SplashBarSettings.globalVersion {
        return globalSplashExecutablePath()
    }
    return splashExecutablePath(forVersion: selectedVersion)
}

/// Marker files every extracted release must contain.
private let splashVersionMarkers = ["install/launcher.py", "python/bin/python3", "release.json"]

/// Whether a version directory holds the files a usable Splash needs.
func versionMarkersPresent(in directory: URL) -> Bool {
    for marker in splashVersionMarkers {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(
            atPath: directory.appendingPathComponent(marker).path,
            isDirectory: &isDirectory
        ), !isDirectory.boolValue else { return false }
    }
    return true
}

/// Whether the markers are present in `~/.splashbar/splash-versions/<version>`.
func localVersionIsComplete(_ version: String) -> Bool {
    let directory = splashVersionsDirectory().appendingPathComponent(version, isDirectory: true)
    return versionMarkersPresent(in: directory)
}

/// The Splash versions bundled with the app itself, under
/// `Contents/Resources/splash-versions/<version>`, newest first. The
/// newest is the app's standard version: it runs straight from the bundle
/// — always available, no download, no network — and is offered in the
/// version selector even when the GitHub release list cannot be loaded.
/// Only complete copies (markers + executable wrapper) are listed.
func bundledSplashVersions() -> [String] {
    guard let resources = Bundle.main.resourceURL else { return [] }
    let root = resources.appendingPathComponent("splash-versions", isDirectory: true)
    guard let entries = try? FileManager.default.contentsOfDirectory(
        at: root, includingPropertiesForKeys: [.isDirectoryKey]
    ) else { return [] }
    return entries
        .map { $0.lastPathComponent }
        .filter { version in
            version.range(of: #"^\d+(?:\.\d+){1,3}$"#, options: .regularExpression) != nil
                && bundledSplashVersionDirectory(forVersion: version) != nil
        }
        .sorted { lhs, rhs in
            guard let result = compareVersions(lhs, rhs), result != .orderedSame else { return lhs > rhs }
            return result == .orderedDescending
        }
}

/// The bundled copy of `version`, or nil when the app ships no complete
/// copy of it. "Complete" means the markers a downloaded release must carry
/// plus an executable `splash` wrapper — the standard version runs straight
/// from here, so a half-copied or wrapper-less directory never resolves.
/// (build.sh generates the wrapper for release builds; the release archives
/// themselves ship none.)
func bundledSplashVersionDirectory(forVersion version: String) -> URL? {
    guard version.range(of: #"^\d+(?:\.\d+){1,3}$"#, options: .regularExpression) != nil else { return nil }
    guard let resources = Bundle.main.resourceURL else { return nil }
    let directory = resources
        .appendingPathComponent("splash-versions", isDirectory: true)
        .appendingPathComponent(version, isDirectory: true)
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory),
          isDirectory.boolValue,
          versionMarkersPresent(in: directory),
          FileManager.default.isExecutableFile(
            atPath: directory.appendingPathComponent("splash").path) else { return nil }
    return directory
}

/// The versions SplashBar has downloaded into `~/.splashbar/splash-versions`,
/// newest first. Staging leftovers and other non-version entries are ignored.
func localSplashVersions() -> [String] {
    let directory = splashVersionsDirectory()
    guard let entries = try? FileManager.default.contentsOfDirectory(
        at: directory,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
    ) else { return [] }
    var isDirectory: ObjCBool = false
    let versions = entries
        .filter {
            $0.lastPathComponent.range(of: #"^\d+(?:\.\d+){1,3}$"#, options: .regularExpression) != nil
                && FileManager.default.fileExists(atPath: $0.path, isDirectory: &isDirectory)
                && isDirectory.boolValue
        }
        .map(\.lastPathComponent)
    return versions.sorted { lhs, rhs in
        guard let result = compareVersions(lhs, rhs), result != .orderedSame else { return lhs > rhs }
        return result == .orderedDescending
    }
}

/// The release archives ship no `splash` executable; Homebrew generates one
/// as a wrapper around the bundled Python interpreter. We do the same so the
/// extracted directory is self-contained and works from any working directory.
func writeSplashVersionWrapper(in versionDirectory: URL) -> Bool {
    let wrapper = versionDirectory.appendingPathComponent("splash")
    let script = """
    #!/bin/sh
    DIR="$(cd "$(dirname "$0")" && pwd)"
    export PYTHONDONTWRITEBYTECODE=1
    exec "$DIR/python/bin/python3" -u "$DIR/install/launcher.py" "$@"
    """
    do {
        try Data(script.utf8).write(to: wrapper, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapper.path)
        return true
    } catch {
        return false
    }
}

func formatBytes(_ bytes: Int) -> String {
    let gb = Double(bytes) / 1_073_741_828
    if gb >= 1 { return String(format: "%.1f GB", gb) }
    let mb = Double(bytes) / 1_048_576
    if mb >= 1 { return String(format: "%.0f MB", mb) }
    return String(format: "%.0f KB", Double(bytes) / 1024)
}

/// Appends a timestamped line to ~/.splashbar/downloads.log so download
/// progress and failures stay visible after the window is closed.
func appendDownloadLog(_ line: String) {
    let url = URL(fileURLWithPath: NSHomeDirectory() + "/.splashbar/downloads.log")
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .medium)
    if let handle = FileHandle(forWritingAtPath: url.path) {
        handle.seekToEndOfFile()
        handle.write(Data("[\(stamp)] \(line)\n".utf8))
        try? handle.close()
    } else {
        try? Data("[\(stamp)] \(line)\n".utf8).write(to: url)
    }
}

/// The total size of a folder's regular files, for the backup progress bar.
/// Hidden files are included on purpose: the model cache keeps its references
/// in dot directories and all of them belong into a backup.
func folderSize(of url: URL) -> Int64 {
    let fileManager = FileManager.default
    guard let enumerator = fileManager.enumerator(
        at: url,
        includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]
    ) else { return 0 }
    var total: Int64 = 0
    while let item = enumerator.nextObject() as? URL {
        guard let values = try? item.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true else { continue }
        total += Int64(values.fileSize ?? 0)
    }
    return total
}

// Localizes a key from the app's .lproj resources. The development language is
// German; if the user's system language has no translation file, AppKit falls
// back to it automatically (see CFBundleDevelopmentRegion in Info.plist).
// Missing keys resolve to the key itself, which keeps gaps visible.
func tr(_ key: String, _ args: CVarArg...) -> String {
    let format = Bundle.main.localizedString(forKey: key, value: key, table: nil)
    guard !args.isEmpty else { return format }
    // Never hand the format string to Core Foundation: on macOS 27,
    // String(format:locale:arguments:) mangles String arguments (%s reads a
    // dangling C buffer, so it prints garbage or crashes with
    // EXC_BAD_ACCESS). The backup confirm dialog hit exactly that.
    return formatSwift(format, args)
}

/// Substitutes %s, %@, %d, %ld, %llu, %f, %lf and their N$ positional
/// forms, in pure Swift. The N$ form lets one value appear twice ("~26.5 GB
/// ... needs ~26.5 GB of free space") without duplicating the argument.
func formatSwift(_ format: String, _ args: [CVarArg]) -> String {
    var out = ""
    var seq = 0
    var i = format.startIndex
    while i < format.endIndex {
        let c = format[i]
        if c != "%" {
            out.append(c)
            i = format.index(after: i)
            continue
        }
        var j = format.index(after: i)
        var position: Int?
        if j < format.endIndex, format[j].isNumber {
            var digits = ""
            while j < format.endIndex, format[j].isNumber {
                digits.append(format[j])
                j = format.index(after: j)
            }
            if j < format.endIndex, format[j] == "$" {
                position = Int(digits)
                j = format.index(after: j)
            }
        }
        while j < format.endIndex, format[j].isNumber
                || (format[j] == "." && format.index(after: j) < format.endIndex) {
            j = format.index(after: j)
        }
        guard j < format.endIndex, "s@dflluXx".contains(format[j]) else {
            out.append("%")  // Not a directive (e.g. "100% of") — keep it.
            i = format.index(after: i)
            continue
        }
        let index = position.flatMap { $0 - 1 }
            .flatMap { $0 >= 0 && $0 < args.count ? $0 : nil }
            ?? (seq < args.count ? seq : nil)
        if position == nil { seq += 1 }
        if let index { out.append(renderArgument(args[index], format[j])) }
        i = format.index(after: j)
    }
    return out
}

private func renderArgument(_ arg: CVarArg, _ conversion: Character) -> String {
    if let s = arg as? String { return s }
    if String(conversion) == "f" || String(conversion) == "lf", let d = arg as? Double {
        return d.formatted()
    }
    return "\(arg)"
}

func availableSplashReleases() -> [SplashRelease] {
    var releases: [SplashRelease] = []
    for page in 1...10 {
        let url = "https://api.github.com/repos/incoai/splash/releases?per_page=100&page=\(page)"
        let response = runCommand("/usr/bin/curl", [
            "--fail", "--silent", "--show-error", "--location",
            "--header", "Accept: application/vnd.github+json",
            "--header", "X-GitHub-Api-Version: 2022-11-28",
            url
        ])
        guard response.status == 0,
              let data = response.output.data(using: .utf8),
              let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        if entries.isEmpty { break }

        for entry in entries where (entry["draft"] as? Bool) != true && (entry["prerelease"] as? Bool) != true {
            guard let version = entry["tag_name"] as? String,
                  version.range(of: #"^\d+(?:\.\d+){1,3}$"#, options: .regularExpression) != nil,
                  let assets = entry["assets"] as? [[String: Any]] else { continue }
            let archiveName = "splash-\(version)-arm64-macos26.tar.gz"
            guard let archiveAsset = assets.first(where: { $0["name"] as? String == archiveName }),
                  let archive = archiveAsset["browser_download_url"] as? String,
                  let checksum = assets.first(where: { $0["name"] as? String == archiveName + ".sha256" })?["browser_download_url"] as? String,
                  archive.hasPrefix("https://github.com/incoai/splash/releases/download/"),
                  checksum.hasPrefix("https://github.com/incoai/splash/releases/download/") else { continue }
            releases.append(SplashRelease(
                version: version,
                archiveURL: archive,
                checksumURL: checksum,
                size: archiveAsset["size"] as? Int ?? 0
            ))
        }
        if entries.count < 100 { break }
    }

    return releases.sorted { lhs, rhs in
        let left = lhs.version.split(separator: ".").compactMap { Int($0) }
        let right = rhs.version.split(separator: ".").compactMap { Int($0) }
        for index in 0..<max(left.count, right.count) {
            let leftPart = index < left.count ? left[index] : 0
            let rightPart = index < right.count ? right[index] : 0
            if leftPart != rightPart { return leftPart > rightPart }
        }
        return lhs.version > rhs.version
    }
}

func splashVersionString(of executable: String?) -> String {
    guard let executable else { return tr("model.notinstalled") }
    let result = runCommand(executable, ["--version"])
    return result.status == 0 ? result.output : tr("model.versionunknown")
}

func readAgentPlist(at path: String) -> [String: Any]? {
    let url = URL(fileURLWithPath: expandedPath(path))
    guard let data = try? Data(contentsOf: url),
          let value = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else {
        return nil
    }
    return value as? [String: Any]
}

/// Reads a simple `--flag <value>` (or `--flag=<value>`) pair from a
/// LaunchAgent argument list. Returns nil when the flag is absent or its
/// value is empty.
func argumentValue(_ flag: String, in arguments: [String]) -> String? {
    var text: String?
    if let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) {
        text = arguments[index + 1]
    } else if let joined = arguments.first(where: { $0.hasPrefix(flag + "=") }) {
        text = joined.components(separatedBy: "=").dropFirst().joined(separator: "=")
    }
    guard let text = text, !text.isEmpty else { return nil }
    return text
}

func modelID(in arguments: [String]) -> String? {
    argumentValue("--model", in: arguments)
}

/// Reads `--max-context` from a LaunchAgent argument list (accepts both
/// `--max-context 16K` and `--max-context=16K`). Returns nil when the flag
/// is absent; that is equivalent to `.auto`.
func contextSize(in arguments: [String]) -> ContextSize? {
    argumentValue("--max-context", in: arguments).flatMap {
        ContextSize(rawValue: $0.trimmingCharacters(in: .whitespaces).uppercased())
    }
}

/// Adds or updates a simple `--flag <value>` serve argument in a LaunchAgent
/// argument list (accepts both `--flag value` and `--flag=value`). An empty
/// value removes the flag so the argument is left out entirely.
func upsertServeArgument(_ flag: String, _ value: String, into arguments: inout [String]) {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
        if let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) {
            arguments.removeSubrange(index...index + 1)
        } else if let index = arguments.firstIndex(where: { $0.hasPrefix(flag + "=") }) {
            arguments.remove(at: index)
        }
        return
    }
    if let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) {
        arguments[index + 1] = trimmed
    } else if let index = arguments.firstIndex(where: { $0.hasPrefix(flag + "=") }) {
        arguments[index] = "\(flag)=\(trimmed)"
    } else {
        arguments += [flag, trimmed]
    }
}

/// Removes a serve flag together with its value in both spellings
/// ("--flag value" and "--flag=value"), including a dangling flag without
/// a value. Used when a setting moves to a different carrier (the API key
/// from a command-line flag to the plist's environment on Splash 1.8.0+).
func removeServeArgument(_ flag: String, from arguments: inout [String]) {
    while let index = arguments.firstIndex(of: flag) {
        if arguments.indices.contains(index + 1) {
            arguments.removeSubrange(index...index + 1)
        } else {
            arguments.remove(at: index)
        }
    }
    while let index = arguments.firstIndex(where: { $0.hasPrefix(flag + "=") }) {
        arguments.remove(at: index)
    }
}

/// Splash 1.8.0+ reads the API key from the SPLASH_API_KEY environment
/// variable by default (serve CLI: "(default: SPLASH_API_KEY)"), so the key
/// can travel in the plist's EnvironmentVariables instead of the server's
/// command line, where any same-user process could read it via ps. Older
/// versions keep the --api-key flag; "global" (an unknown PATH version)
/// stays conservative with the flag as well.
func splashVersionTakesEnvAPIKey(_ version: String) -> Bool {
    let parts = version.split(separator: ".").compactMap { Int($0) }
    guard parts.count >= 2 else { return false }
    if parts[0] != 1 { return parts[0] > 1 }
    return parts[1] >= 8
}

@discardableResult
func sh(_ cmd: String) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/zsh")
    p.arguments = ["-c", cmd]
    let out = Pipe()
    p.standardOutput = out
    let err = Pipe()
    p.standardError = err
    do { try p.run() } catch { return "" }
    // Drain BOTH pipes while the child runs: a pipe buffer holds ~64 KB, so
    // a command that writes more blocks on write — and reading only after
    // waitUntilExit() then deadlocks (each side waits for the other; the old
    // code never read stderr at all, same failure mode). stdout is drained
    // on this thread, stderr in parallel until EOF (availableData returns
    // empty once the write end closes); only then wait for the exit.
    let errDone = DispatchGroup()
    errDone.enter()
    DispatchQueue.global(qos: .utility).async {
        while !err.fileHandleForReading.availableData.isEmpty {}
        errDone.leave()
    }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    errDone.wait()
    p.waitUntilExit()
    return (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
}

func shellQuote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

/// URLSession-based probe: returns the HTTP status and the body. The API key
/// is set as a request header IN CODE — it never appears in a process command
/// line, where any same-user process could read it via ps (issue #21, 5b).
func httpProbe(_ url: URL, authKey: String, timeout: TimeInterval) -> (code: Int, body: String) {
    var request = URLRequest(url: url)
    request.timeoutInterval = timeout
    request.cachePolicy = .reloadIgnoringLocalCacheData
    if !authKey.isEmpty {
        request.setValue(authKey, forHTTPHeaderField: "x-api-key")
    }
    let done = DispatchSemaphore(value: 0)
    var code = 0
    var body = Data()
    let task = URLSession.shared.dataTask(with: request) { data, response, _ in
        code = (response as? HTTPURLResponse)?.statusCode ?? 0
        body = data ?? Data()
        done.signal()
    }
    task.resume()
    _ = done.wait(timeout: .now() + timeout + 5)
    task.cancel()
    return (code, String(data: body, encoding: .utf8) ?? "")
}

/// API key storage: the Keychain instead of the plaintext UserDefaults plist
/// (issue #21, 5b). The app itself creates the item, so reading it back never
/// prompts.
enum APIKeyStore {
    static let service = "local.splashbar"
    static let account = "api-key"

    private static var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func read() -> String {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func write(_ value: String) {
        SecItemDelete(baseQuery as CFDictionary)
        guard !value.isEmpty else { return }
        var add = baseQuery
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    /// One-time migration from older builds: a key stored in the plaintext
    /// UserDefaults plist moves into the Keychain and is deleted there.
    static func migrateIfNeeded(defaults: UserDefaults) {
        if read().isEmpty, let legacy = defaults.string(forKey: "apiKey"), !legacy.isEmpty {
            write(legacy)
        }
        if defaults.string(forKey: "apiKey") != nil {
            defaults.removeObject(forKey: "apiKey")
        }
    }
}

func serverAddress(for url: URL) -> String {
    let host = url.host() ?? "Server"
    let displayHost = host.contains(":") ? "[\(host)]" : host
    let defaultPort: Int? = switch url.scheme?.lowercased() {
    case "http": 80
    case "https": 443
    default: nil
    }
    let port = url.port ?? defaultPort
    return port.map { "\(displayHost):\($0)" } ?? displayHost
}

func expandedPath(_ path: String) -> String {
    (path as NSString).expandingTildeInPath
}

enum ServerState { case running, idle, loading, stopped }

/// Context window limits for `splash serve --max-context`. Splash parses the
/// value case-insensitively (K = 1024 tokens, up to 256K); "auto" is the
/// model's native window when memory holds it.
enum ContextSize: String, CaseIterable {
    case auto = "AUTO"
    case c_16k = "16K"
    case c_32k = "32K"
    case c_64k = "64K"
    case c_128k = "128K"
    case c_192k = "192K"
    case c_256k = "256K"

    /// Title for the settings UI. The numeric sizes are the same in every
    /// language; only "auto" is localized.
    var displayName: String {
        if self == .auto { return tr("context.auto") }
        return rawValue
    }
}

// Splash Engine memory appears in phys_footprint, not RSS.
func footprintGB(_ pid: String) -> Double {
    let out = sh("footprint -p \(shellQuote(pid)) 2>/dev/null | awk '/phys_footprint:/ {print $2, $3; exit}'")
    let parts = out.split(separator: " ")
    guard parts.count == 2, let value = Double(parts[0]) else { return 0 }
    switch parts[1] {
    case "GB": return value
    case "MB": return value / 1024
    case "KB": return value / 1048576
    default: return 0
    }
}

class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let uid = getuid()
    var settings = SplashBarSettings()
    var item: NSStatusItem!
    let statusLine = NSMenuItem(title: tr("status.checking"), action: nil, keyEquivalent: "")
    let modelLine = NSMenuItem(title: tr("status.modelchecking"), action: nil, keyEquivalent: "")
    let memLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let appVersionLine = NSMenuItem(title: "SplashBar v" + SplashBarSettings.appVersion, action: nil, keyEquivalent: "")
    let versionLine = NSMenuItem(title: tr("status.versionchecking"), action: nil, keyEquivalent: "")
    var startItem: NSMenuItem!
    var stopItem: NSMenuItem!
    var restartItem: NSMenuItem!
    var versionItem: NSMenuItem!
    var timer: Timer?
    var isUpdatingSplash = false
    var isQuitting = false
    // Automatic Splash updates (scheduleAutoUpdateChecks): menu entry for a
    // downloaded-but-not-yet-switched update, the releases from the last
    // check, the daily timer, and the background-download state shown in the
    // version line.
    var updateReadyItem: NSMenuItem!
    var lastCheckedReleases: [SplashRelease] = []
    var autoUpdateTimer: Timer?
    var isAutoDownloading = false
    var autoDownloadingVersion = ""
    var isCheckingForUpdate = false
    // Crash watchdog (managed mode only): brings the server back after an
    // unexpected death, with a backoff so a hard failure cannot loop. Every
    // field here is touched on the main thread (apply() / the menu actions).
    private var userInitiatedStop = false
    private var watchdogPausedUntil = Date.distantPast
    private var lastProbeState: ServerState?
    private var watchdogAttempts: [Date] = []
    private var watchdogGaveUp = false
    var versionProgressWindow: NSWindow?
    var versionProgressText: NSTextField?
    var versionProgressSpinner: NSProgressIndicator?
    var versionProgressBar: NSProgressIndicator?
    private let versionDownloadLock = NSLock()
    private var versionDownloadActive = false
    private var versionDownloadCancelled = false
    private var versionDownloadVersionText = ""
    var versionLogButton: NSButton?
    var versionCancelButton: NSButton?
    var versionCloseButton: NSButton?
    var versionProgressLogURL: URL?
    var activeModalAlertWindow: NSWindow?
    var activeModalCloseResponse: NSApplication.ModalResponse = .alertSecondButtonReturn
    var additionalModelsPathField: NSTextField?
    var compatibleModelsField: NSComboBox?
    var customModelIDField: NSTextField?
    var settingsSplashVersion = "?"
    
    /// Manages model downloads from Hugging Face.
    private var downloadManager: DownloadManager?
    private var downloadProgressWindow: NSWindow?
    private var downloadProgressText: NSTextField?
    private var downloadProgressBar: NSProgressIndicator?
    private var downloadCancelButtons: [String: NSButton] = [:]  // modelID -> button
    private var downloadProgressBars: [String: NSProgressIndicator] = [:]  // modelID -> per-row bar
    private var downloadSizeLabels: [String: NSTextField] = [:]  // modelID -> per-row size label
    private var downloadLoggedPercent: [String: Int] = [:]  // modelID -> last logged 10% step
    var downloadLoggedComplete = Set<String>()
    
    // Download progress window variables
    var modelDownloadProgressWindow: NSWindow?
    var modelDownloadProgressText: NSTextField?
    var modelDownloadProgressBar: NSProgressIndicator?
    var modelDownloadProgressSpinner: NSProgressIndicator?
    var modelDownloadProgressModelID: String?
    
    var target: String { "gui/\(uid)/\(settings.launchdLabel)" }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let agentPlist = readAgentPlist(at: settings.agentPlistPath),
           let arguments = agentPlist["ProgramArguments"] as? [String] {
            if let configuredModel = modelID(in: arguments), configuredModel != settings.modelID {
                settings.modelID = configuredModel
                settings.save()
            }
            if let configuredContext = contextSize(in: arguments), configuredContext != settings.maxContext {
                settings.maxContext = configuredContext
                settings.save()
            }
            // The API key travels in the plist's EnvironmentVariables on
            // Splash 1.8.0+ and as a --api-key flag on older versions;
            // adopt whichever form the plist carries.
            let configuredAPIKey: String?
            if splashVersionTakesEnvAPIKey(settings.selectedVersion),
               let environment = agentPlist["EnvironmentVariables"] as? [String: String] {
                configuredAPIKey = environment["SPLASH_API_KEY"]
            } else {
                configuredAPIKey = argumentValue("--api-key", in: arguments)
            }
            if let configuredAPIKey, configuredAPIKey != settings.apiKey {
                settings.apiKey = configuredAPIKey
                settings.save()
            }
            if let configuredAllowedHost = argumentValue("--allowed-host", in: arguments), configuredAllowedHost != settings.allowedHost {
                settings.allowedHost = configuredAllowedHost
                settings.save()
            }
        }

        // Hermes backup: configure the snapshot manager. The periodic
        // automatic snapshots are opt-in: nothing runs until the user turns
        // on the "Autosnapshots" menu item (default off, see
        // BackupManager.setAutoSnapshots). The self-test runs at that
        // moment, not at launch.
        BackupManager.shared.configure(
            splashPlistPath: ("~/Library/LaunchAgents/local.llm.splash.plist" as NSString)
                .expandingTildeInPath,
            serverURL: settings.serverURL)

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let image = NSImage(systemSymbolName: "brain", accessibilityDescription: "Splash") {
            image.isTemplate = true
            item.button?.image = image
            item.button?.imagePosition = .imageLeft
        }

        let menu = NSMenu()
        menu.delegate = self
        statusLine.isEnabled = false
        modelLine.isEnabled = false
        memLine.isEnabled = false
        menu.addItem(appVersionLine)
        menu.addItem(statusLine)
        menu.addItem(modelLine)
        menu.addItem(memLine)
        menu.addItem(versionLine)
        menu.addItem(.separator())
        startItem = add(menu, tr("menu.start"), #selector(start))
        stopItem = add(menu, tr("menu.stop"), #selector(stop))
        restartItem = add(menu, tr("menu.restart"), #selector(restart))
        menu.addItem(.separator())
        _ = add(menu, tr("menu.chat"), #selector(openChat))
        // "Protokoll" submenu: show and clear the server log.
        let logItem = NSMenuItem(title: tr("menu.log"), action: nil, keyEquivalent: "")
        let logMenu = NSMenu(title: tr("menu.log"))
        let openLogItem = NSMenuItem(title: tr("menu.log.open"), action: #selector(openLog), keyEquivalent: "")
        openLogItem.target = self
        logMenu.addItem(openLogItem)
        let clearLogItem = NSMenuItem(title: tr("menu.log.clear"), action: #selector(clearServerLog), keyEquivalent: "")
        clearLogItem.target = self
        logMenu.addItem(clearLogItem)
        logItem.submenu = logMenu
        menu.addItem(logItem)
        // "Backup" submenu: every backup action in one grouped block
        // (design 11.12., Marcel) — a separator-delimited item in the main
        // menu that opens like "Protokoll anzeigen". Inside: the
        // Autosnapshots toggle, the snapshot actions, state export/import,
        // the backup log, and finally the one-click restore of the last
        // healthy snapshot ("Zuletzt bekannt gut").
        let backupItem = NSMenuItem(title: tr("menu.backup.title"), action: nil, keyEquivalent: "")
        let backupMenu = NSMenu(title: tr("menu.backup.title"))
        autosnapItem = add(backupMenu, tr("menu.backup.autosnap"), #selector(toggleAutoSnapshots))
        backupMenu.addItem(.separator())
        _ = add(backupMenu, tr("menu.backup.snapshot"), #selector(snapshotList))
        _ = add(backupMenu, tr("menu.backup.now"), #selector(backupNow))
        _ = add(backupMenu, tr("menu.backup.state"), #selector(exportState))
        _ = add(backupMenu, tr("menu.backup.import"), #selector(importState))
        // "Backup-Log" submenu: show and clear the backup log, mirroring the
        // server-log submenu above.
        let backupLogItem = NSMenuItem(title: tr("menu.backup.log"), action: nil, keyEquivalent: "")
        let backupLogMenu = NSMenu(title: tr("menu.backup.log"))
        let openBackupLogItem = NSMenuItem(title: tr("menu.log.open"), action: #selector(showBackupLog), keyEquivalent: "")
        openBackupLogItem.target = self
        backupLogMenu.addItem(openBackupLogItem)
        let clearBackupLogItem = NSMenuItem(title: tr("backup.log.clear"), action: #selector(clearBackupLog(_:)), keyEquivalent: "")
        clearBackupLogItem.target = self
        backupLogMenu.addItem(clearBackupLogItem)
        backupLogItem.submenu = backupLogMenu
        backupMenu.addItem(backupLogItem)
        backupMenu.addItem(.separator())
        backupKnownGoodItem = add(backupMenu, tr("menu.backup.knowngood"), #selector(restoreKnownGood))
        // "Ordner oder App zurücksetzen …" (design 23.12., Marcel): a
        // SEPARATE tool next to the full restore — the user picks any
        // folder or app on the live system and resets it from a snapshot.
        // The full restore above stays untouched (protected paths only).
        backupMenu.addItem(.separator())
        _ = add(backupMenu, tr("menu.backup.path"), #selector(restorePathFlow))
        backupItem.submenu = backupMenu
        menu.addItem(.separator())
        menu.addItem(backupItem)
        menu.addItem(.separator())
        _ = add(menu, tr("menu.download"), #selector(downloadModel))
        _ = add(menu, tr("menu.settings"), #selector(configure))
        versionItem = add(menu, tr("menu.version"), #selector(chooseSplashVersion))
        // Automatic-update entry: hidden until a newer Splash is downloaded
        // and waiting for the user's confirmation (showUpdateReadyDialog).
        updateReadyItem = add(menu, "", #selector(showUpdateReadyDialog))
        updateReadyItem.isHidden = true
        menu.addItem(.separator())
        _ = add(menu, tr("menu.quit"), #selector(quit))
        item.menu = menu
        // Launch-time auto-repair: a selection that no longer resolves falls
        // back to the bundled standard, and a LaunchAgent still pointing at a
        // gone executable is re-pointed — before the first status read.
        // External-agent mode manages its own agent, so no auto-repair.
        if !settings.agentReadOnly {
            repairVersionSelectionIfBroken()
        }
        // Automatic Splash updates: launch-time check (throttled to 24 h via
        // the stored timestamp) plus a daily timer while running. Debug hook
        // for UI testing: defaults write local.splashbar debugForceUpdateReady
        // -string <version> stages the ready state for a locally resolvable
        // version without waiting for a new release.
        if let forced = UserDefaults.standard.string(forKey: "debugForceUpdateReady"),
           bundledSplashVersionDirectory(forVersion: forced) != nil || localVersionIsComplete(forced) {
            UserDefaults.standard.set(forced, forKey: kPendingUpdateVersion)
        }
        scheduleAutoUpdateChecks()
        refresh()
        refreshSplashVersion()
        timer = Timer.scheduledTimer(withTimeInterval: settings.refreshInterval, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    func add(_ menu: NSMenu, _ title: String, _ selector: Selector) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        menuItem.target = self
        menu.addItem(menuItem)
        return menuItem
    }

    func menuWillOpen(_ menu: NSMenu) {
        refresh()
        refreshSplashVersion()
    }

    func refresh() {
        // While quitting, the dot stays orange ("killing the instance") no
        // matter what the state probe reports until the app is gone.
        guard !isQuitting else { return }
        refreshUpdateReadyItem()
        // Periodic backup work (24 hourly + 7 daily snapshots). Cheap no-op
        // when nothing is due; does its real work on the backup queue.
        BackupManager.shared.tick()
        // Keep the backup menu labels current: the "Autosnapshots" toggle
        // (checkmark + age of the last automatic snapshot) and the
        // "last known good" anchor age.
        updateBackupMenuItems()
        // Reconcile the on-disk state with the stored launch-at-login
        // preference: build.sh or another tool may have created or changed
        // the files although the user turned the feature off.
        // - the app's own agent must not exist when the preference is off,
        // - the splash agent's RunAtLoad must match the preference, so the
        //   splash executable only starts on its own at login when the app
        //   starts too (and can supervise it). With the preference off and
        //   RunAtLoad true, launchd would launch the executable at login
        //   while this app — its only controller — is not running.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            if !self.settings.launchAtLogin {
                self.applyLaunchAtLogin(false)
            }
            // External-agent mode: never touch the server agent's plist.
            if !self.settings.agentReadOnly {
                self.syncAgentRunAtLogin(self.settings.launchAtLogin)
            }
        }
        let currentSettings = settings
        let serviceTarget = target
        DispatchQueue.global(qos: .utility).async {
            let pid = sh("launchctl print \(shellQuote(serviceTarget)) 2>/dev/null | awk '$1==\"pid\" {print $3; exit}'")
            var state = ServerState.stopped
            var memoryGB: Double = 0
            var model = ""
            if !pid.isEmpty {
                // The server may be configured for a non-loopback host (e.g.
                // 0.0.0.0 with an API key), but the probe must always reach
                // loopback: keep the scheme and port of the configured URL,
                // force the host to 127.0.0.1.
                var healthComponents = URLComponents(url: currentSettings.serverURL, resolvingAgainstBaseURL: false)
                healthComponents?.host = "127.0.0.1"
                let healthURL = (healthComponents?.url ?? currentSettings.serverURL)
                    .appendingPathComponent("v1")
                    .appendingPathComponent("models")
                let probe = httpProbe(healthURL, authKey: currentSettings.apiKey, timeout: currentSettings.requestTimeout)
                let child = sh("pgrep -P \(shellQuote(pid)) | head -1")
                memoryGB = footprintGB(child.isEmpty ? pid : child)
                if probe.code == 200 {
                    model = self.modelLabel(fromModelsJSON: probe.body)
                    state = memoryGB < currentSettings.idleThresholdGB ? .idle : .running
                } else {
                    state = .loading
                }
            }
            DispatchQueue.main.async { self.apply(state, memoryGB, model) }
        }
    }

    /// Parsed das gerade geladene Modell aus dem /v1/models-Body (z. B.
    /// "unsloth/Qwen4-35B-A3B-GGUF") und haelt die Menuezeile mit einer
    /// Kuerzung auf 34 Zeichen schmal. Der Transport laeuft ueber httpProbe
    /// (URLSession, Header im Code — kein Key in der Kommandozeile).
    func modelLabel(fromModelsJSON body: String) -> String {
        guard let data = body.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else { return "" }
        if let entries = dict["data"] as? [[String: Any]] {
            if let id = entries.first?["id"] as? String, !id.isEmpty { return truncate(id) }
        }
        if let models = dict["models"] as? [[String: Any]] {
            if let name = models.first?["name"] as? String, !name.isEmpty { return truncate(name) }
        }
        return ""
    }

    /// Hält die Menüzeile schmal: IDs länger als 34 Zeichen werden gekürzt.
    private func truncate(_ s: String) -> String {
        return s.count <= 34 ? s : String(s.prefix(33)) + "…"
    }

    /// The colored dot appended to the menu-bar icon.
    func setDot(_ color: NSColor) {
        item.button?.attributedTitle = NSAttributedString(
            string: " ●",
            attributes: [.foregroundColor: color, .font: NSFont.systemFont(ofSize: 9)]
        )
    }

    func apply(_ state: ServerState, _ memoryGB: Double, _ model: String = "") {
        evaluateWatchdog(state)
        let color: NSColor
        switch state {
        case .running:
            color = .systemGreen
            statusLine.title = tr("status.running", serverAddress(for: settings.serverURL))
        case .idle:
            color = .systemBlue
            statusLine.title = tr("status.idle", Int(settings.refreshInterval))
        case .loading:
            color = .systemOrange
            statusLine.title = tr("status.loading")
        case .stopped:
            color = .systemGray
            statusLine.title = watchdogGaveUp
                ? tr("status.watchdog.gaveup")
                : tr("status.stopped")
        }
        memLine.title = state == .stopped
            ? tr("status.memfree")
            : tr("status.mem", memoryGB)
        modelLine.title = model.isEmpty
            ? tr("status.modelnone")
            : tr("status.model", model)
        setDot(color)
        startItem.isEnabled = state == .stopped && !isUpdatingSplash
        stopItem.isEnabled = state != .stopped && !isUpdatingSplash
        restartItem.isEnabled = state != .stopped && !isUpdatingSplash
        versionItem.isEnabled = !isUpdatingSplash && !isAutoDownloading
    }

    /// `splash --version` of the executable the current selection uses.
    func splashVersion() -> String {
        splashVersionString(of: selectedSplashExecutablePath(selectedVersion: settings.selectedVersion))
    }

    /// Short version string of the install found on the user's PATH, or the
    /// "not installed" label. Used for the "Global" entry of the version menu.
    func globalVersionString() -> String {
        guard let executable = globalSplashExecutablePath() else { return tr("model.notinstalled") }
        let result = runCommand(executable, ["--version"])
        guard result.status == 0 else { return tr("model.versionunknown") }
        return result.output.replacingOccurrences(of: "Splash ", with: "")
    }

    /// Version of the server process actually serving `settings.serverURL`,
    /// read from the path of its interpreter (Homebrew's
    /// `Cellar/splash/<v>/` or SplashBar's `splash-versions/<v>/`). The
    /// installed `splash --version` can differ: an upgrade does not restart
    /// a running server. Nil when no server is running or the path carries
    /// no version.
    func runningSplashVersion() -> String? {
        let port = settings.serverURL.port ?? (settings.serverURL.scheme == "https" ? 443 : 80)
        let record = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/Splash/runtime/serve-\(port).json")
        guard let data = try? Data(contentsOf: record),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let pid = (json["pid"] as? NSNumber)?.intValue, pid > 0 else { return nil }
        let result = runCommand("/bin/ps", ["-o", "command=", "-p", String(pid)])
        // A stale record can name a recycled pid: only a Splash server counts.
        guard result.status == 0, result.output.contains("server.server"),
              let range = result.output.range(
                of: #"/(?:splash|splash-versions)/\d+(?:\.\d+){1,3}/"#, options: .regularExpression)
        else { return nil }
        return result.output[range]
            .split(separator: "/").last.map(String.init)
    }

    func refreshSplashVersion() {
        DispatchQueue.global(qos: .utility).async {
            // `splash --version` prints "Splash 1.8.2"; status.version
            // already says "Splash: ", so show the bare number.
            let installed = self.splashVersion().replacingOccurrences(of: "Splash ", with: "")
            var title = installed
            if let running = self.runningSplashVersion() {
                title = running == installed || versionComponents(installed) == nil
                    ? running
                    : tr("status.versionstale", running, installed)
            }
            DispatchQueue.main.async {
                if self.isAutoDownloading, !self.autoDownloadingVersion.isEmpty {
                    self.versionLine.title = "⬇ " + tr("version.autodownloading", self.autoDownloadingVersion)
                } else {
                    self.versionLine.title = tr("status.version", title)
                }
            }
        }
    }

    // MARK: - Automatic Splash updates

    /// UserDefaults-backed runtime state of the auto-update feature (see the
    /// kLastSplashUpdateCheck / kPendingUpdateVersion constants). Machine
    /// state, not user settings — dropping it is always harmless.
    func pendingUpdateVersion() -> String? {
        UserDefaults.standard.string(forKey: kPendingUpdateVersion)
    }

    func setPendingUpdateVersion(_ version: String?) {
        if let version {
            UserDefaults.standard.set(version, forKey: kPendingUpdateVersion)
        } else {
            UserDefaults.standard.removeObject(forKey: kPendingUpdateVersion)
        }
        DispatchQueue.main.async { self.refreshUpdateReadyItem() }
    }

    /// Shows/hides the "ready — switch" menu entry. Hidden in read-only mode:
    /// a version switch would rewrite the external agent's plist, which that
    /// mode forbids (same rule as the version menu). A pending version that
    /// vanished from disk is dropped instead of offered.
    func refreshUpdateReadyItem() {
        guard let updateReadyItem else { return }
        // Under the global selection a pending version only exists because
        // no global install was found (versionForUpdateCheck), so any
        // release counts as newer.
        let baseline = settings.selectedVersion == SplashBarSettings.globalVersion
            ? "0.0" : settings.selectedVersion
        guard !settings.agentReadOnly, settings.autoUpdateSplash,
              let version = pendingUpdateVersion(),
              splashExecutablePath(forVersion: version) != nil,
              versionIsNewer(version, than: baseline) else {
            // Drop a pending version that vanished from disk or that the
            // user already reached by switching manually; keep it (hidden)
            // in read-only mode or while auto-update is turned off.
            if !settings.agentReadOnly, settings.autoUpdateSplash,
               let version = pendingUpdateVersion(),
               splashExecutablePath(forVersion: version) == nil
                || !versionIsNewer(version, than: baseline) {
                UserDefaults.standard.removeObject(forKey: kPendingUpdateVersion)
            }
            updateReadyItem.isHidden = true
            return
        }
        updateReadyItem.title = tr("version.ready", version)
        updateReadyItem.isHidden = false
        updateReadyItem.isEnabled = !isUpdatingSplash && !isAutoDownloading
    }

    /// Schedules the daily update check: one run at launch — throttled to
    /// 24 h through the stored timestamp so restarts never hammer the GitHub
    /// API — plus a repeating 24 h timer. The app typically runs for weeks at
    /// a time, so the timer is the main driver (Marcel, 17.12.).
    /// The version the update check compares against: the selected release,
    /// or "0.0" when the global install is selected but missing (a fresh
    /// Lite install without Homebrew Splash), so the latest release is
    /// downloaded and offered instead of leaving the app with nothing to run.
    /// Nil when a global install exists: the user manages that one.
    func versionForUpdateCheck() -> String? {
        if settings.selectedVersion == SplashBarSettings.globalVersion {
            return globalSplashExecutablePath() == nil ? "0.0" : nil
        }
        return settings.selectedVersion
    }

    func scheduleAutoUpdateChecks() {
        checkForSplashUpdateIfNeeded()
        autoUpdateTimer = Timer.scheduledTimer(withTimeInterval: kUpdateTimerInterval, repeats: true) { [weak self] _ in
            self?.checkForSplashUpdateIfNeeded()
        }
    }

    /// One auto-update check cycle. Skips when auto-update is off, in
    /// external-agent read-only mode (no version switches allowed there), on
    /// the global version (the user manages that Splash themselves), within
    /// the 24 h throttle, or during a manual version change/download. Network
    /// errors stay silent — the next daily run retries.
    func checkForSplashUpdateIfNeeded() {
        guard settings.autoUpdateSplash, !settings.agentReadOnly,
              versionForUpdateCheck() != nil,
              !isVersionDownloadActive(), !isUpdatingSplash,
              !isCheckingForUpdate, !isAutoDownloading else { return }
        let last = UserDefaults.standard.object(forKey: kLastSplashUpdateCheck) as? Date
        if let last, Date().timeIntervalSince(last) < kUpdateCheckInterval { return }
        isCheckingForUpdate = true
        // Only the network fetch runs in the background; AppDelegate state
        // (settings, lastCheckedReleases, the download flags) is read and
        // written on the main thread alone.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let releases = availableSplashReleases()
            DispatchQueue.main.async {
                guard let self else { return }
                self.isCheckingForUpdate = false
                self.handleFetchedSplashReleases(releases)
            }
        }
    }

    /// Main-thread half of a check. An empty list means the fetch failed:
    /// the timestamp stays untouched so the next timer tick retries.
    func handleFetchedSplashReleases(_ releases: [SplashRelease]) {
        guard let latest = releases.first else { return }
        UserDefaults.standard.set(Date(), forKey: kLastSplashUpdateCheck)
        lastCheckedReleases = releases
        // Settings may have changed while the fetch ran.
        guard settings.autoUpdateSplash, !settings.agentReadOnly,
              let current = versionForUpdateCheck(),
              versionIsNewer(latest.version, than: current) else { return }
        if let pending = pendingUpdateVersion(),
           !versionIsNewer(latest.version, than: pending) {
            return // the pending update already is the latest
        }
        // Already on disk from an earlier run? Then only the pending state
        // (menu entry + notification) is missing.
        if localVersionIsComplete(latest.version)
            || bundledSplashVersionDirectory(forVersion: latest.version) != nil {
            setPendingUpdateVersion(latest.version)
            postUpdateReadyNotification(latest.version)
            return
        }
        guard !isVersionDownloadActive(), !isUpdatingSplash else { return }
        startAutoDownload(latest.version, releases: releases)
    }

    /// Background download of a newer release — deliberately without the
    /// progress window (the menu's version line shows the state); the sha256
    /// verification comes from the existing ensureLocalVersion path. On
    /// success the version is staged as pending and the user is notified;
    /// nothing is ever switched automatically.
    func startAutoDownload(_ version: String, releases: [SplashRelease]) {
        isAutoDownloading = true
        autoDownloadingVersion = version
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let error = self.ensureLocalVersion(version, releases: releases)
            DispatchQueue.main.async {
                self.isAutoDownloading = false
                self.autoDownloadingVersion = ""
                if let error {
                    appendDownloadLog("Auto-Update: Download von Splash \(version) fehlgeschlagen: \(error)")
                } else {
                    self.setPendingUpdateVersion(version)
                    self.postUpdateReadyNotification(version)
                    appendDownloadLog("Auto-Update: Splash \(version) heruntergeladen und geprüft — bereit zum Wechseln.")
                }
            }
        }
    }

    /// Posts the "update ready" banner via UserNotifications. Authorization
    /// is requested lazily — only when the first update is actually ready, so
    /// the system prompt appears in context instead of at launch. Denied or
    /// missing: the persistent menu entry remains the fallback, nothing is
    /// lost. (UNUserNotificationCenter instead of the deprecated
    /// NSUserNotification API to keep the build warning-free.)
    func postUpdateReadyNotification(_ version: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = tr("update.notify.title", version)
            content.body = tr("update.notify.body")
            // Trigger nil = deliver immediately; the per-version identifier
            // keeps repeat deliveries from piling up.
            let request = UNNotificationRequest(
                identifier: "splash-update-ready-\(version)",
                content: content, trigger: nil)
            center.add(request, withCompletionHandler: nil)
        }
    }

    /// Confirmation before switching to a downloaded update: switching
    /// restarts the server, so in-flight LLM requests would be cut — the
    /// dialog gives the user time to finish them; "Later" is the default.
    /// The cleanup checkbox is opt-in (Marcel, 17.12.: no automatic
    /// deletions) and only offers the replaced version when it lives in
    /// ~/.splashbar — the bundle and the running version are never touched.
    @objc func showUpdateReadyDialog() {
        guard let version = pendingUpdateVersion() else { return }
        // switchToSplashVersion expects to own the version change: never
        // start a second one while a manual switch or a download runs.
        guard !isUpdatingSplash, !isAutoDownloading, !isVersionDownloadActive() else {
            NSSound.beep()
            return
        }
        guard !settings.agentReadOnly else {
            let alert = NSAlert()
            alert.messageText = tr("version.readonly.title")
            alert.informativeText = tr("version.readonly.detail")
            alert.addButton(withTitle: tr("settings.cancel"))
            _ = runClosableAlert(alert)
            return
        }
        // The version the switch replaces — deletable only when it lives in
        // ~/.splashbar (a bundled standard is never removed).
        let previous = settings.selectedVersion
        let canDeletePrevious = previous != version && localSplashVersions().contains(previous)

        let alert = NSAlert()
        alert.messageText = tr("update.alert.title", version)
        alert.informativeText = tr("update.alert.detail")
        var cleanupCheck: NSButton?
        if canDeletePrevious {
            let check = NSButton(checkboxWithTitle: tr("update.alert.cleanup", previous), target: nil, action: nil)
            check.state = .off // opt-in: an unchecked box deletes nothing
            alert.accessoryView = check
            cleanupCheck = check
        }
        alert.addButton(withTitle: tr("update.alert.later")) // first button = default
        alert.addButton(withTitle: tr("update.alert.switch"))
        let response = runClosableAlert(alert, closeAs: .alertFirstButtonReturn)
        guard response == .alertSecondButtonReturn else { return }

        let deletePrevious = cleanupCheck?.state == .on
        // Same busy state as chooseSplashVersion; switchToSplashVersion
        // clears it through finishVersionChange().
        isUpdatingSplash = true
        versionItem.isEnabled = false
        startItem.isEnabled = false
        stopItem.isEnabled = false
        restartItem.isEnabled = false
        updateReadyItem.isEnabled = false
        // Pending is cleared only on success, so a failed or cancelled
        // switch keeps offering the update.
        switchToSplashVersion(version, releases: lastCheckedReleases) { [weak self] in
            self?.setPendingUpdateVersion(nil)
            appendDownloadLog("Auto-Update: Wechsel auf Splash \(version) erfolgreich.")
            if deletePrevious, localSplashVersions().contains(previous) {
                let directory = splashVersionsDirectory()
                    .appendingPathComponent(previous, isDirectory: true)
                do {
                    try FileManager.default.removeItem(at: directory)
                    appendDownloadLog("Auto-Update: Alte Version \(previous) gelöscht (Auswahl im Bestätigungsdialog).")
                } catch {
                    appendDownloadLog("Auto-Update: \(previous) konnte nicht gelöscht werden: \(error.localizedDescription)")
                }
            }
        }
    }

    func isLoaded() -> Bool {
        !sh("launchctl print \(shellQuote(target)) >/dev/null 2>&1 && echo yes").isEmpty
    }

    @objc func start() {
        // A manual start clears the stop intent and the watchdog's give-up
        // state; the pause window covers the brief start-up.
        userInitiatedStop = false
        watchdogGaveUp = false
        watchdogAttempts = []
        pauseWatchdog()
        DispatchQueue.global().async {
            // Bootstrap the agent when it is not loaded, then kick the job
            // when no process is running: with a RunAtLoad=false agent the
            // bootstrap alone would leave the job loaded but inert, so the
            // explicit kickstart is what starts the executable in every
            // configuration.
            if !self.isLoaded() {
                sh("launchctl bootstrap gui/\(self.uid) \(shellQuote(expandedPath(self.settings.agentPlistPath)))")
            }
            if self.servicePID(self.target) == nil {
                sh("launchctl kickstart \(shellQuote(self.target))")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.refresh() }
        }
    }

    @objc func stop() {
        // The user asked for the server to stay down: the watchdog must not
        // resurrect it. (Cleared again by a manual start.)
        userInitiatedStop = true
        pauseWatchdog()
        DispatchQueue.global().async {
            // bootout unloads the job entirely — with a KeepAlive agent
            // launchd would otherwise respawn the process right after a
            // plain SIGTERM, making "Stop" look dead. If a process somehow
            // survives (job in an odd state bootout cannot touch), fall back
            // to the plain kill. Control, not a plist write — also fine in
            // "external agent" mode. Start re-bootstraps, so this stays
            // reversible from the menu.
            sh("launchctl bootout \(shellQuote(self.target))")
            if self.servicePID(self.target) != nil {
                sh("launchctl kill SIGTERM \(shellQuote(self.target))")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.refresh() }
        }
    }

    @objc func restart() {
        pauseWatchdog()
        DispatchQueue.global().async {
            self.bringServiceUp()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.refresh() }
        }
    }

    /// Brings the splash service up: ALWAYS reloads the LaunchAgent definition
    /// (bootout when loaded, then bootstrap) and kickstarts the job when no
    /// process is running. A plain `kickstart -k` on a loaded job restarts the
    /// CACHED definition — launchd never re-reads the plist on kickstart, so
    /// after a plist change without a real unload (e.g. "apply later" in the
    /// settings) it would silently bring back the old arguments/environment.
    /// Shared by the manual restart and the crash watchdog so both use one
    /// launchctl sequence. Runs on a background thread (it shells out to
    /// launchctl and may wait for a running server to shut down).
    func bringServiceUp() {
        if isLoaded() {
            sh("launchctl bootout \(shellQuote(target))")
            // Bootout can return while a process is still winding down; wait
            // until the job is really gone, else the bootstrap below fails
            // with a duplicate service name and the stale definition stays.
            let deadline = Date().addingTimeInterval(30)
            while isLoaded() && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
        sh("launchctl bootstrap gui/\(uid) \(shellQuote(expandedPath(settings.agentPlistPath)))")
        if servicePID(target) == nil {
            sh("launchctl kickstart \(shellQuote(target))")
        }
    }

    /// Holds the crash watchdog off for a short window while an app-driven
    /// service action (stop/start/restart/settings-apply) is in flight, so the
    /// transient "stopped" state during a kill-and-start is not mistaken for a
    /// crash. Call on the main thread.
    private func pauseWatchdog(_ seconds: TimeInterval = 20) {
        watchdogPausedUntil = Date().addingTimeInterval(seconds)
    }

    /// Crash watchdog (managed mode only), driven from apply() on the main
    /// thread with the freshly probed state. Detects an UNEXPECTED death — was
    /// running/idle, now stopped, and not a user stop, not an app-driven
    /// change, not inside a pause window — and restarts the service with a
    /// backoff: at most 3 attempts per 5 minutes, then it gives up (the menu
    /// shows the manual-start hint) so a hard failure such as a model that
    /// OOMs on every load cannot loop. Every attempt is logged to the backup
    /// log. In "external agent" mode the user owns the lifecycle, so the
    /// watchdog stays out entirely.
    private func evaluateWatchdog(_ newState: ServerState) {
        let previous = lastProbeState
        lastProbeState = newState

        // Server is alive: clear the give-up hint. A stable run also ages the
        // restart budget out of the 5-minute window on its own.
        if newState == .running || newState == .idle {
            if watchdogGaveUp {
                watchdogGaveUp = false
                BackupManager.shared.appendLog("watchdog: server is back up")
            }
            return
        }

        guard !settings.agentReadOnly else { return }
        guard !isUpdatingSplash, !userInitiatedStop else { return }
        guard Date() >= watchdogPausedUntil else { return }
        // Only an unexpected death: previously a pid existed (running, idle
        // between requests, or mid model-load) and now the job has none. A
        // crash during the model load must be caught too — with the old
        // running/idle-only gate the app sat on an orange dot forever while
        // the server was actually dead.
        guard let prevState = previous,
              prevState == .running || prevState == .idle || prevState == .loading,
              newState == .stopped else { return }

        let now = Date()
        watchdogAttempts.removeAll { now.timeIntervalSince($0) > 300 }
        guard watchdogAttempts.count < 3 else {
            watchdogGaveUp = true
            BackupManager.shared.appendLog(
                "watchdog: gave up after 3 restart attempts in 5 min — manual start required")
            return
        }
        watchdogAttempts.append(now)
        BackupManager.shared.appendLog(
            "watchdog: server died unexpectedly — restart attempt \(watchdogAttempts.count)/3")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.bringServiceUp()
        }
    }

    @objc func openChat() { NSWorkspace.shared.open(settings.serverURL) }

    @objc func openLog() {
        NSWorkspace.shared.open(URL(fileURLWithPath: expandedPath(settings.logPath)))
    }

    /// Empties the Splash server log. Truncates in place (not delete) so the
    /// running launchd job keeps writing into the same file.
    @objc func clearServerLog() {
        let alert = NSAlert()
        alert.messageText = tr("menu.log.clear")
        alert.informativeText = tr("menu.log.clear.confirm")
        alert.addButton(withTitle: tr("backup.log.clear"))
        alert.addButton(withTitle: tr("settings.cancel"))
        guard runClosableAlert(alert) == .alertFirstButtonReturn else { return }
        let path = expandedPath(settings.logPath)
        if let fh = FileHandle(forWritingAtPath: path) {
            try? fh.truncate(atOffset: 0)
            try? fh.close()
        } else {
            FileManager.default.createFile(atPath: path, contents: nil)
        }
        BackupManager.shared.appendLog("server log cleared")
    }

    @objc func configure() {
        let currentSplashVersion = splashVersion()
        let alert = NSAlert()
        alert.messageText = tr("settings.title")
        alert.informativeText = tr("settings.info", currentSplashVersion)
        alert.addButton(withTitle: tr("settings.save"))
        alert.addButton(withTitle: tr("settings.cancel"))

        let compatibleModelField = NSComboBox()
        let customModelField = NSTextField(string: "")
        let additionalPathField = NSTextField(string: settings.additionalModelsPath)
        let modelCacheField = NSTextField(string: settings.modelCacheDirectory)
        let urlField = NSTextField(string: settings.serverURL.absoluteString)
        let agentLabelField = NSTextField(string: settings.launchdLabel)
        let plistField = NSTextField(string: settings.agentPlistPath)
        let logField = NSTextField(string: settings.logPath)
        let refreshField = NSTextField(string: String(settings.refreshInterval))
        let timeoutField = NSTextField(string: String(settings.requestTimeout))
        let idleField = NSTextField(string: String(settings.idleThresholdGB))
        let contextField = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 0, height: 0), pullsDown: false)
        contextField.addItems(withTitles: ContextSize.allCases.map { $0.displayName })
        contextField.selectItem(withTitle: settings.maxContext.displayName)
        let apiKeyField = NSTextField(string: settings.apiKey)
        let allowedHostField = NSTextField(string: settings.allowedHost)
        let launchAtLoginField = NSButton(checkboxWithTitle: tr("settings.field.launchatlogin"), target: nil, action: nil)
        launchAtLoginField.state = settings.launchAtLogin ? .on : .off
        let agentReadOnlyField = NSButton(checkboxWithTitle: tr("settings.field.agentreadonly"), target: nil, action: nil)
        agentReadOnlyField.state = settings.agentReadOnly ? .on : .off
        let autoUpdateField = NSButton(checkboxWithTitle: tr("settings.field.autoupdate"), target: nil, action: nil)
        autoUpdateField.state = settings.autoUpdateSplash ? .on : .off
        compatibleModelField.isEditable = false
        compatibleModelsField = compatibleModelField
        customModelIDField = customModelField
        settingsSplashVersion = currentSplashVersion
        refreshModelLists(additionalPath: settings.additionalModelsPath, preserving: settings.modelID)

        let modelSelectionCoordinator = ModelSelectionCoordinator(
            compatibleField: compatibleModelField,
            customField: customModelField
        )
        compatibleModelField.target = modelSelectionCoordinator
        compatibleModelField.action = #selector(ModelSelectionCoordinator.modelListChanged(_:))
        customModelField.delegate = modelSelectionCoordinator

        let fields: [(String, NSView)] = [
            ("", launchAtLoginField),
            ("", agentReadOnlyField),
            ("", autoUpdateField),
            (tr("settings.field.url"), urlField),
            (tr("settings.field.compatible", currentSplashVersion), compatibleModelField),
            (tr("settings.field.custom"), customModelField),
            (tr("settings.field.context"), contextField),
            (tr("settings.field.apikey"), apiKeyField),
            (tr("settings.field.allowedhost"), allowedHostField),
            (tr("settings.field.agent"), agentLabelField),
            (tr("settings.field.plist"), plistField),
            (tr("settings.field.log"), logField),
            (tr("settings.field.refresh"), refreshField),
            (tr("settings.field.timeout"), timeoutField),
            (tr("settings.field.idle"), idleField),
            (tr("settings.field.addpath"), additionalPathField),
            (tr("settings.field.modelcache"), modelCacheField)
        ]

        let form = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: CGFloat(fields.count) * 38 + 20))
        for (index, entry) in fields.enumerated() {
            let (title, field) = entry
            let y = CGFloat(fields.count - index - 1) * 38 + 6
            let label = NSTextField(labelWithString: title)
            label.frame = NSRect(x: 0, y: y, width: 230, height: 24)
            field.frame = NSRect(x: 237, y: y, width: index == fields.count - 1 ? 385 : 475, height: 24)
            form.addSubview(label)
            form.addSubview(field)
        }

        additionalModelsPathField = additionalPathField
        let browseButton = NSButton(title: tr("settings.browse"), target: self, action: #selector(chooseAdditionalModelsPath(_:)))
        browseButton.frame = NSRect(x: 630, y: 6, width: 82, height: 24)
        browseButton.bezelStyle = .rounded
        form.addSubview(browseButton)
        
        alert.accessoryView = form

        guard runClosableAlert(alert) == .alertFirstButtonReturn else { return }

        let serverText = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let requestedModel = [compatibleModelField.stringValue, customModelField.stringValue]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""
        let requestedContext = ContextSize.allCases
            .first { $0.displayName == (contextField.titleOfSelectedItem ?? "") } ?? .auto
        let requestedAPIKey = apiKeyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let requestedAllowedHost = allowedHostField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let additionalModelsPath = additionalPathField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let requestedLaunchAtLogin = launchAtLoginField.state == .on
        let requestedAgentReadOnly = agentReadOnlyField.state == .on
        let requestedAutoUpdate = autoUpdateField.state == .on
        let modelCacheDirectory = modelCacheField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let serverURL = validatedServerURL(serverText),
              requestedModel.isEmpty || validatedModelID(requestedModel),
              agentLabelField.stringValue.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil,
              !plistField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !logField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let refreshInterval = Double(refreshField.stringValue), refreshInterval.isFinite,
              refreshInterval >= 1, refreshInterval <= 3600,
              let requestTimeout = Double(timeoutField.stringValue), requestTimeout.isFinite,
              requestTimeout > 0, requestTimeout <= 60,
              let idleThresholdGB = Double(idleField.stringValue), idleThresholdGB.isFinite,
              idleThresholdGB > 0, idleThresholdGB <= 1024 else {
            showSettingsError()
            return
        }

        var updated = settings
        let currentLaunchAtLogin = settings.launchAtLogin
        updated.launchAtLogin = requestedLaunchAtLogin
        updated.agentReadOnly = requestedAgentReadOnly
        updated.autoUpdateSplash = requestedAutoUpdate
        let oldDefaultPlist = NSHomeDirectory() + "/Library/LaunchAgents/\(settings.launchdLabel).plist"
        updated.launchdLabel = agentLabelField.stringValue
        updated.agentPlistPath = plistField.stringValue
        if updated.agentPlistPath == oldDefaultPlist {
            updated.agentPlistPath = NSHomeDirectory() + "/Library/LaunchAgents/\(updated.launchdLabel).plist"
        }
        updated.serverURL = serverURL
        updated.logPath = logField.stringValue
        updated.refreshInterval = refreshInterval
        updated.requestTimeout = requestTimeout
        updated.idleThresholdGB = idleThresholdGB
        updated.additionalModelsPath = additionalModelsPath
        updated.maxContext = requestedContext
        updated.apiKey = requestedAPIKey
        updated.allowedHost = requestedAllowedHost
        updated.modelCacheDirectory = modelCacheDirectory.isEmpty
            ? SplashBarSettings.defaultModelCacheDirectory
            : modelCacheDirectory

        // The URL currently stored in the settings. When it differs from the
        // validated one, the LaunchAgent's --port argument is rewritten and a
        // running server is restarted so the new address takes effect.
        let currentServerUrl = settings.serverURL
        let agentArguments = readAgentPlist(at: updated.agentPlistPath)?["ProgramArguments"] as? [String] ?? []
        let currentAgentModel = modelID(in: agentArguments)
        let serverUrlChanged = serverURL != currentServerUrl
        let modelChanged = !requestedModel.isEmpty && requestedModel != currentAgentModel
        let currentAgentContext = contextSize(in: agentArguments) ?? .auto
        let contextChanged = requestedContext != currentAgentContext
        // The API key travels in the plist's EnvironmentVariables on Splash
        // 1.8.0+ and as a --api-key flag on older versions — compare against
        // whichever form the selected version uses.
        let agentEnvironment = readAgentPlist(at: updated.agentPlistPath)?["EnvironmentVariables"] as? [String: Any] ?? [:]
        let plistAPIKey = splashVersionTakesEnvAPIKey(updated.selectedVersion)
            ? (agentEnvironment["SPLASH_API_KEY"] as? String ?? "")
            : (argumentValue("--api-key", in: agentArguments) ?? "")
        let apiKeyChanged = requestedAPIKey != plistAPIKey
        let allowedHostChanged = requestedAllowedHost != (argumentValue("--allowed-host", in: agentArguments) ?? "")
        // The cache directory lives in the plist's EnvironmentVariables (HF_HUB_CACHE).
        let modelCacheChanged = agentEnvironment["HF_HUB_CACHE"] as? String != expandedPath(updated.modelCacheDirectory)

        // External-agent mode never writes the plist, so the whole
        // apply-arguments/restart block is skipped; the settings themselves
        // are still saved below.
        if !updated.agentReadOnly,
           serverUrlChanged || modelChanged || contextChanged || apiKeyChanged || allowedHostChanged || modelCacheChanged {
            // 60 s, not the default 20: a loaded 20+ GB model can take tens of
            // seconds to shut down, and the watchdog must not see the teardown
            // as a crash (and with the .loading gate it would).
            pauseWatchdog(60)
            guard isValidServerUrl(serverURL, apiKey: requestedAPIKey) else {
                showSettingsError(tr("settings.error.agent"))
                return
            }
            let oldTarget = "gui/\(uid)/\(settings.launchdLabel)"
            let serviceLoaded = !sh("launchctl print \(shellQuote(oldTarget)) >/dev/null 2>&1 && echo yes").isEmpty
            // A loaded service is restarted by default so the new LaunchAgent
            // arguments take effect immediately; "save and apply later" keeps
            // the instance running and defers them to the next start.
            var restartLoadedService = serviceLoaded
            if serviceLoaded {
                let restartAlert = NSAlert()
                restartAlert.messageText = tr("model.restart")
                restartAlert.informativeText = tr("model.restart.detail")
                restartAlert.addButton(withTitle: tr("model.restart.switch"))
                restartAlert.addButton(withTitle: tr("settings.applylater"))
                restartAlert.addButton(withTitle: tr("settings.cancel"))
                // The window's close button aborts the save like Cancel,
                // never like the middle "apply later" button.
                let response = runClosableAlert(restartAlert, closeAs: .alertThirdButtonReturn)
                if response == .alertSecondButtonReturn {
                    restartLoadedService = false
                } else if response != .alertFirstButtonReturn {
                    return
                }
            }

            if let error = applyServeArguments(
                requestedModel,
                context: requestedContext,
                settings: updated,
                previousSettings: settings,
                restartLoadedService: restartLoadedService
            ) {
                showSettingsError(error)
                return
            }
            if modelChanged {
                updated.modelID = requestedModel
            }
        }

        updated.save()
        settings = updated
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: settings.refreshInterval, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        // The login agent belongs to the app itself, not to the server, so the
        // toggle is applied directly: it takes effect at the next login and
        // needs no server restart. The splash agent's RunAtLoad follows the
        // same toggle, so the executable never starts at login on its own.
        if requestedLaunchAtLogin != currentLaunchAtLogin {
            applyLaunchAtLogin(requestedLaunchAtLogin)
            // External-agent mode: don't touch the server agent's RunAtLoad.
            if !updated.agentReadOnly {
                syncAgentRunAtLogin(requestedLaunchAtLogin)
            }
        }
        refresh()
    }

    /// (Re)creates or removes the LaunchAgent that makes SplashBar itself
    /// start at login. The agent's contents are fixed (label, executable path,
    /// RunAtLoad), so removing it when the toggle is off loses no user state,
    /// and enabling simply writes the file back. launchd reads the file at the
    /// next login, which is when the change takes effect. The agent is
    /// therefore never bootstrapped from here: that would start a second
    /// SplashBar instance while this one is running. A loaded service is
    /// booted out when turning the feature off, unless its process is this
    /// very app instance — booting that out would terminate the app, so in
    /// that case only the file is removed. The splash agent's RunAtLoad is a
    /// separate concern handled by `syncAgentRunAtLogin`; callers that change
    /// the toggle should run both.
    func applyLaunchAtLogin(_ enabled: Bool) {
        let label = SplashBarSettings.appAgentLabel
        let serviceTarget = "gui/\(uid)/\(label)"
        let plistPath = SplashBarSettings.appAgentPlistPath
        let fileManager = FileManager.default
        let isLoaded = !sh("launchctl print \(shellQuote(serviceTarget)) >/dev/null 2>&1 && echo yes").isEmpty
        let serviceOwnsThisProcess = isLoaded && servicePID(serviceTarget) == String(getpid())

        if enabled {
            let agent: [String: Any] = [
                "Label": label,
                "ProgramArguments": [Bundle.main.executableURL?.path
                    ?? "/Applications/SplashBar.app/Contents/MacOS/SplashBar"],
                "RunAtLoad": true,
                "KeepAlive": false,
                "ProcessType": "Interactive"
            ]
            do {
                let url = URL(fileURLWithPath: plistPath)
                try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let data = try PropertyListSerialization.data(fromPropertyList: agent, format: .xml, options: 0)
                try data.write(to: url, options: .atomic)
            } catch {
                showSettingsError(tr("settings.error.launchatlogin", error.localizedDescription))
            }
            return
        }

        if isLoaded, !serviceOwnsThisProcess {
            _ = runCommand("/bin/launchctl", ["bootout", serviceTarget])
        }
        try? fileManager.removeItem(atPath: plistPath)
    }

    /// Keeps the splash agent's `RunAtLoad` key in sync with the launch at
    /// login preference, so the splash executable only starts on its own at
    /// login when the menubar app starts too (and can supervise the server).
    /// With the preference off, a `true` left behind by an older build or a
    /// hand edit would make launchd launch the executable at login while the
    /// app — its only controller — is not running. Only that one key is
    /// touched, and the file is rewritten only when it differs, so this is
    /// cheap enough to run on every refresh. A missing agent file (the server
    /// is started without one) is a no-op.
    func syncAgentRunAtLogin(_ enabled: Bool) {
        let plistURL = URL(fileURLWithPath: expandedPath(settings.agentPlistPath))
        guard let data = try? Data(contentsOf: plistURL),
              let value = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              var plist = value as? [String: Any] else { return }
        // launchd starts a job at load time when RunAtLoad is absent, so an
        // absent key counts as true.
        let current = (plist["RunAtLoad"] as? Bool) ?? true
        guard current != enabled else { return }
        plist["RunAtLoad"] = enabled
        do {
            try FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let out = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try out.write(to: plistURL, options: .atomic)
        } catch {
            // Best effort: the preference itself is stored either way, and
            // the next refresh retries the sync.
        }
    }

    /// Launch-time auto-repair, covering the two ways the version setup can
    /// break:
    /// 1. The selected version no longer resolves to an executable (an app
    ///    update replaced the bundled version, `~/.splashbar` was removed) →
    ///    fall back to the bundled standard version and persist it.
    /// 2. The selection resolves, but the LaunchAgent still points at an
    ///    executable that is gone (the downloaded version directory was
    ///    deleted, an app update moved the bundle) → re-point the agent at
    ///    the resolved executable.
    /// A running server is never disturbed. A loaded but idle (or failed) job
    /// is re-bootstrapped and — because RunAtLoad may be false — kickstarted
    /// so the repair takes effect immediately; an unloaded job picks the new
    /// definition up when the user presses Start.
    func repairVersionSelectionIfBroken() {
        let selected = settings.selectedVersion
        guard selected != SplashBarSettings.globalVersion else { return }

        var effectivePath = splashExecutablePath(forVersion: selected)
        if effectivePath == nil,
           let fallback = bundledSplashVersions().first,
           let bundled = bundledSplashVersionDirectory(forVersion: fallback) {
            effectivePath = bundled.appendingPathComponent("splash").path
            var updated = settings
            updated.selectedVersion = fallback
            updated.save()
            settings = updated
        }
        guard let effectivePath else { return }

        let plistURL = URL(fileURLWithPath: expandedPath(settings.agentPlistPath))
        guard FileManager.default.fileExists(atPath: plistURL.path) else { return }
        let currentFirst = (readAgentPlist(at: plistURL.path)?["ProgramArguments"] as? [String])?.first
        if currentFirst != effectivePath {
            _ = pointAgentAt(effectivePath)
        }

        // Apply now when the job is loaded but not running: bootout + bootstrap
        // reload the repaired definition, the kickstart covers RunAtLoad=false.
        // A running job keeps its cached launchd definition — applying the new
        // one would need a bootout that kills the server, which this never does.
        if isLoaded(), servicePID(target) == nil {
            _ = runCommand("/bin/launchctl", ["bootout", target])
            _ = runCommand("/bin/launchctl", [
                "bootstrap", "gui/\(uid)", expandedPath(settings.agentPlistPath),
            ])
            if servicePID(target) == nil {
                _ = runCommand("/bin/launchctl", ["kickstart", target])
            }
        }
    }

    func validatedModelID(_ text: String) -> Bool {
        text.range(of: #"^[A-Za-z0-9][A-Za-z0-9._/-]*(?::[A-Za-z0-9._-]+)?$"#, options: .regularExpression) != nil
            && !text.split(separator: "/").contains("..")
    }

    /// Validates the server URL for the LaunchAgent-based features.
    /// Loopback addresses are always allowed; 0.0.0.0 binds to every
    /// interface, so it is only accepted together with an API key — a
    /// keyless server must never be reachable from the whole network.
    func isValidServerUrl(_ url: URL, apiKey: String) -> Bool {
        var host = (url.host ?? "").lowercased()
        host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if ["localhost", "127.0.0.1", "::1"].contains(host) { return true }
        return host == "0.0.0.0" && !apiKey.trimmingCharacters(in: .whitespaces).isEmpty
    }

    func applyServeArguments(
        _ selectedModel: String,
        context: ContextSize,
        settings updatedSettings: SplashBarSettings,
        previousSettings: SplashBarSettings,
        restartLoadedService: Bool
    ) -> String? {
        let path = expandedPath(updatedSettings.agentPlistPath)
        let oldPath = expandedPath(previousSettings.agentPlistPath)
        if restartLoadedService && path != oldPath {
            return tr("validate.labelfirst")
        }

        let fileManager = FileManager.default
        let plistURL = URL(fileURLWithPath: path)
        let oldData = try? Data(contentsOf: plistURL)
        var plist: [String: Any] = [:]
        if let oldData {
            guard let value = try? PropertyListSerialization.propertyList(from: oldData, options: [], format: nil),
                  let dictionary = value as? [String: Any] else {
                return tr("validate.plist")
            }
            plist = dictionary
        }

        var arguments = plist["ProgramArguments"] as? [String] ?? []
        if arguments.isEmpty {
            guard let splashPath = selectedSplashExecutablePath(selectedVersion: updatedSettings.selectedVersion) else {
                return tr("validate.noagent")
            }
            // splash serve requires --model; a newly created agent without
            // one could never start, so no context flag alone is not enough.
            guard !selectedModel.isEmpty else {
                return tr("validate.modelrequired")
            }
            let port = updatedSettings.serverURL.port ?? 8080
            arguments = [splashPath, "serve", "--port", String(port)]
        } else if !arguments.contains("serve") && !arguments.contains(where: { URL(fileURLWithPath: $0).lastPathComponent == "splash" }) {
            return tr("validate.badplist")
        }

        let port = String(updatedSettings.serverURL.port ?? 8080)
        if let index = arguments.firstIndex(of: "--port"), arguments.indices.contains(index + 1) {
            arguments[index + 1] = port
        } else if let index = arguments.firstIndex(where: { $0.hasPrefix("--port=") }) {
            arguments[index] = "--port=\(port)"
        } else {
            arguments += ["--port", port]
        }

        // Only rewrite --host when THIS save changed the URL's host (or the
        // flag is absent): an argument an external tool maintains (e.g. a
        // hand-added "--host 0.0.0.0" for LAN serving) must survive a model
        // switch, which saves every other setting unchanged.
        let host = String(updatedSettings.serverURL.host() ?? "127.0.0.1")
        let hostChanged = host != (previousSettings.serverURL.host() ?? "127.0.0.1")
        if hostChanged || argumentValue("--host", in: arguments) == nil {
            if let index = arguments.firstIndex(of: "--host"), arguments.indices.contains(index + 1) {
                arguments[index + 1] = host
            } else if let index = arguments.firstIndex(where: { $0.hasPrefix("--host=") }) {
                arguments[index] = "--host=\(host)"
            } else {
                arguments += ["--host", host]
            }
        }

        // A cleared model field leaves any existing --model argument untouched.
        if !selectedModel.isEmpty {
            if let index = arguments.firstIndex(of: "--model"), arguments.indices.contains(index + 1) {
                arguments[index + 1] = selectedModel
            } else if let index = arguments.firstIndex(where: { $0.hasPrefix("--model=") }) {
                arguments[index] = "--model=\(selectedModel)"
            } else {
                arguments += ["--model", selectedModel]
            }
        }

        // "auto" means "let Splash decide", so the flag is left out entirely.
        if context == .auto {
            if let index = arguments.firstIndex(of: "--max-context"), arguments.indices.contains(index + 1) {
                arguments.removeSubrange(index...index + 1)
            } else if let index = arguments.firstIndex(where: { $0.hasPrefix("--max-context=") }) {
                arguments.remove(at: index)
            }
        } else {
            if let index = arguments.firstIndex(of: "--max-context"), arguments.indices.contains(index + 1) {
                arguments[index + 1] = context.rawValue
            } else if let index = arguments.firstIndex(where: { $0.hasPrefix("--max-context=") }) {
                arguments[index] = "--max-context=\(context.rawValue)"
            } else {
                arguments += ["--max-context", context.rawValue]
            }
        }

        // Optional serve arguments: written only when the user entered a
        // value, removed entirely when the field is empty.
        // API key: Splash 1.8.0+ takes it from the SPLASH_API_KEY environment
        // variable (invisible in ps) instead of the --api-key flag; whichever
        // form is NOT in use is removed so a previous configuration leaves no
        // trace. Exception: an EMPTY app field must not destroy a carrier the
        // plist already holds — a key maintained externally (hand-added flag
        // for LAN serving) survives a model switch. Trade-off: a key once set
        // in the app and later cleared also survives, since the two carriers
        // are indistinguishable from here.
        let plistCarriesAPIKey = argumentValue("--api-key", in: arguments) != nil
            || (plist["EnvironmentVariables"] as? [String: String])?["SPLASH_API_KEY"] != nil
        if !updatedSettings.apiKey.isEmpty || !plistCarriesAPIKey {
            if splashVersionTakesEnvAPIKey(updatedSettings.selectedVersion) {
                var keyEnvironment = plist["EnvironmentVariables"] as? [String: String] ?? [:]
                if updatedSettings.apiKey.isEmpty {
                    keyEnvironment.removeValue(forKey: "SPLASH_API_KEY")
                } else {
                    keyEnvironment["SPLASH_API_KEY"] = updatedSettings.apiKey
                }
                plist["EnvironmentVariables"] = keyEnvironment
                removeServeArgument("--api-key", from: &arguments)
            } else {
                upsertServeArgument("--api-key", updatedSettings.apiKey, into: &arguments)
                if var keyEnvironment = plist["EnvironmentVariables"] as? [String: String] {
                    keyEnvironment.removeValue(forKey: "SPLASH_API_KEY")
                    plist["EnvironmentVariables"] = keyEnvironment
                }
            }
        }
        // allowed-host: same keep-what-this-save-didn't-change principle.
        if updatedSettings.allowedHost != previousSettings.allowedHost
            || argumentValue("--allowed-host", in: arguments) == nil {
            upsertServeArgument("--allowed-host", updatedSettings.allowedHost, into: &arguments)
        }

        plist["Label"] = updatedSettings.launchdLabel
        plist["ProgramArguments"] = arguments
        // The splash executable is owned by this app, so it must not be
        // launched by launchd at login unless the app starts too (and can
        // supervise the server): RunAtLoad mirrors the launch-at-login
        // preference instead of a fixed true.
        plist["RunAtLoad"] = updatedSettings.launchAtLogin
        plist["KeepAlive"] = false
        plist["ProcessType"] = "Interactive"
        plist["StandardOutPath"] = expandedPath(updatedSettings.logPath)
        plist["StandardErrorPath"] = expandedPath(updatedSettings.logPath)

        // Splash resolves its Hugging Face cache through huggingface_hub, which
        // honors HF_HUB_CACHE. Pointing it at the configured directory lets the
        // user keep (or move) model downloads to a visible home folder without
        // touching Splash. Create the directory so a fresh location works on
        // the very next model load.
        var environment = plist["EnvironmentVariables"] as? [String: String] ?? [:]
        environment["HF_HUB_CACHE"] = expandedPath(updatedSettings.modelCacheDirectory)
        plist["EnvironmentVariables"] = environment
        try? FileManager.default.createDirectory(
            atPath: expandedPath(updatedSettings.modelCacheDirectory),
            withIntermediateDirectories: true
        )

        let oldTarget = "gui/\(uid)/\(previousSettings.launchdLabel)"
        let newTarget = "gui/\(uid)/\(updatedSettings.launchdLabel)"
        if newTarget != oldTarget && !sh("launchctl print \(shellQuote(newTarget)) >/dev/null 2>&1 && echo yes").isEmpty {
            return tr("validate.labeltaken")
        }

        if restartLoadedService {
            // A loaded model takes a few seconds to shut down; booting out
            // while it is still winding down leaves the service "exiting",
            // and the bootstrap below then fails with a duplicate service
            // name. So stop the process for real before unloading. A failed
            // kill is not fatal: the bootout below falls back to today's
            // behavior in that case.
            if servicePID(oldTarget) != nil {
                _ = runCommand("/bin/launchctl", ["kill", "SIGTERM", oldTarget])
                _ = waitForServiceToStop(oldTarget)
            }
            let stopped = runCommand("/bin/launchctl", ["bootout", oldTarget])
            guard stopped.status == 0 else {
                return tr("validate.stopfailed", stopped.output)
            }
        }

        do {
            try fileManager.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let logURL = URL(fileURLWithPath: expandedPath(updatedSettings.logPath))
            try fileManager.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: plistURL, options: .atomic)
        } catch {
            if restartLoadedService {
                _ = runCommand("/bin/launchctl", ["bootstrap", "gui/\(uid)", oldPath])
            }
            return tr("validate.savfailed", error.localizedDescription)
        }

        guard restartLoadedService else { return nil }
        let started = runCommand("/bin/launchctl", ["bootstrap", "gui/\(uid)", path])
        guard started.status == 0 else {
            if let oldData {
                try? oldData.write(to: plistURL, options: .atomic)
            } else {
                try? fileManager.removeItem(at: plistURL)
            }
            _ = runCommand("/bin/launchctl", ["bootstrap", "gui/\(uid)", oldPath])
            return tr("validate.startfailed", started.output)
        }
        // A RunAtLoad=false agent is loaded but inert after the bootstrap;
        // "apply and restart" means the server must come back with the new
        // arguments, so kick the job when nothing is running yet.
        if servicePID(newTarget) == nil {
            _ = runCommand("/bin/launchctl", ["kickstart", newTarget])
        }
        return nil
    }

    func validatedServerURL(_ text: String) -> URL? {
        guard let components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              components.host != nil,
              components.query == nil,
              components.fragment == nil else { return nil }
        return components.url
    }

    func showSettingsError(_ message: String = tr("settings.invalid.detail")) {
        let error = NSAlert()
        error.messageText = tr("settings.invalid")
        error.informativeText = message
        error.addButton(withTitle: tr("settings.ok"))
        _ = runClosableAlert(error)
    }

    /// `closeAs` is the response the window's close button produces when the
    /// modal session ends. Two-button alerts map it to their second (cancel)
    /// button, which is the least committal one; three-button alerts must be
    /// told explicitly, since their second button is an actual action.
    @discardableResult
    func runClosableAlert(
        _ alert: NSAlert,
        closeAs closeResponse: NSApplication.ModalResponse = .alertSecondButtonReturn
    ) -> NSApplication.ModalResponse {
        let window = alert.window
        window.styleMask.insert(.closable)
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        if let closeButton = window.standardWindowButton(.closeButton) {
            closeButton.isHidden = false
            closeButton.isEnabled = true
            closeButton.target = self
            closeButton.action = #selector(closeModalAlert(_:))
        }
        activeModalAlertWindow = window
        activeModalCloseResponse = closeResponse
        let response = alert.runModal()
        activeModalAlertWindow = nil
        return response
    }

    @objc func closeModalAlert(_ sender: NSButton) {
        let window = sender.window ?? activeModalAlertWindow
        NSApp.stopModal(withCode: activeModalCloseResponse)
        window?.orderOut(nil)
    }

    @objc func chooseAdditionalModelsPath(_ sender: NSButton) {
        guard let field = additionalModelsPathField else { return }
        let panel = NSOpenPanel()
        panel.title = tr("model.pick.title")
        panel.message = tr("model.pick.message")
        panel.prompt = tr("model.pick.prompt")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.treatsFilePackagesAsDirectories = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true

        let currentPath = expandedPath(field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
        var isDirectory: ObjCBool = false
        if !currentPath.isEmpty,
           FileManager.default.fileExists(atPath: currentPath, isDirectory: &isDirectory),
           isDirectory.boolValue {
            panel.directoryURL = URL(fileURLWithPath: currentPath, isDirectory: true)
        } else {
            panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        }

        if panel.runModal() == .OK, let selectedURL = panel.url {
            field.stringValue = selectedURL.path
            refreshModelLists(additionalPath: selectedURL.path, preserving: currentSelectedModelID())
        }
    }

    func currentSelectedModelID() -> String? {
        [compatibleModelsField?.stringValue, customModelIDField?.stringValue]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })
    }

    func refreshModelLists(additionalPath: String, preserving selectedModelID: String?) {
        guard let compatibleField = compatibleModelsField,
              let customField = customModelIDField else { return }

        // One list: every model that is on this Mac. The compatibility
        // verdict lives in the label, not in a second selector.
        let models = availableModelChoices(
            additionalPath: additionalPath,
            splashVersion: settingsSplashVersion,
            preserving: selectedModelID
        )
        compatibleField.removeAllItems()
        compatibleField.addItems(withObjectValues: models)
        compatibleField.placeholderString = tr("model.placeholder")
        compatibleField.stringValue = ""
        customField.stringValue = ""

        guard let selectedModelID, !selectedModelID.isEmpty else { return }
        if models.contains(selectedModelID) {
            compatibleField.selectItem(withObjectValue: selectedModelID)
        } else {
            customField.stringValue = selectedModelID
        }
    }

    @objc func chooseSplashVersion() {
        // External-agent (read-only) mode never writes the plist — and a
        // version switch re-points the LaunchAgent's executable there. Block
        // it with an explanation instead of switching (or silently failing).
        if settings.agentReadOnly {
            let alert = NSAlert()
            alert.messageText = tr("version.readonly.title")
            alert.informativeText = tr("version.readonly.detail")
            runClosableAlert(alert)
            return
        }
        // A background auto-download shares ensureLocalVersion's download
        // state; a manual switch now would race it for the same directory.
        guard !isAutoDownloading else {
            NSSound.beep()
            return
        }
        isUpdatingSplash = true
        statusLine.title = tr("status.searchingreleases")
        versionItem.isEnabled = false
        startItem.isEnabled = false
        stopItem.isEnabled = false
        restartItem.isEnabled = false

        DispatchQueue.global(qos: .userInitiated).async {
            let releases = availableSplashReleases()
            let localVersions = localSplashVersions()
            let bundledVersions = bundledSplashVersions()
            DispatchQueue.main.async {
                // The GitHub release list, the locally installed versions and
                // the versions bundled with the app are merged into one
                // selector: releases that are also present locally are marked
                // (installed), and locally installed or bundled versions
                // missing from the release list are offered as well. Bundled
                // versions keep a fresh install selectable when the release
                // list cannot be loaded at all (no network, GitHub down) —
                // they seed ~/.splashbar without any download; without any
                // entry there is nothing to select.
                // The picker offers the three newest upstream releases plus
                // every version installed or bundled locally; the full
                // GitHub history (back to 1.0) is noise nobody switches to
                // from here — older versions stay downloadable by hand from
                // GitHub. The download path still receives the full list.
                let releaseVersions = Array(releases.prefix(3).map(\.version))
                let offlineVersions = Array(Set(localVersions + bundledVersions))
                let mergedVersions = (releaseVersions
                    + offlineVersions.filter { !releaseVersions.contains($0) })
                    .sorted { lhs, rhs in
                        guard let result = compareVersions(lhs, rhs), result != .orderedSame else { return lhs > rhs }
                        return result == .orderedDescending
                    }
                guard !mergedVersions.isEmpty else {
                    self.finishVersionChange()
                    self.showSettingsError(tr("settings.error.releases"))
                    return
                }

                let selector = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 340, height: 28), pullsDown: false)
                let globalTitle = tr("version.global.title", self.globalVersionString())
                let globalItem = NSMenuItem(title: globalTitle, action: nil, keyEquivalent: "")
                globalItem.representedObject = SplashBarSettings.globalVersion
                selector.menu?.addItem(globalItem)
                for version in mergedVersions {
                    // The bundled standard carries its own marker; an
                    // additionally downloaded copy of the same version does
                    // not change what the selector launches.
                    let suffix = bundledVersions.contains(version)
                        ? tr("version.bundled")
                        : (localVersions.contains(version) ? tr("version.installed") : "")
                    let item = NSMenuItem(title: version + suffix, action: nil, keyEquivalent: "")
                    item.representedObject = version
                    selector.menu?.addItem(item)
                }

                // Preselect the current selection; a selection that is no
                // longer offered (or a missing global install) falls back to Global.
                let currentSelection = self.settings.selectedVersion
                if currentSelection == SplashBarSettings.globalVersion {
                    selector.selectItem(at: 0)
                } else if let index = mergedVersions.firstIndex(of: currentSelection) {
                    selector.selectItem(at: index + 1)
                } else {
                    selector.selectItem(at: 0)
                }

                let alert = NSAlert()
                alert.messageText = tr("version.pick.title")
                alert.informativeText = tr("version.pick.detail", self.splashVersion())
                alert.accessoryView = selector
                alert.addButton(withTitle: tr("version.switch"))
                alert.addButton(withTitle: tr("settings.cancel"))
                guard self.runClosableAlert(alert) == .alertFirstButtonReturn else {
                    self.finishVersionChange()
                    return
                }
                // The item's represented object (not its display title, which
                // carries the (installed) suffix) is the version to switch to.
                let version = selector.menu?.item(at: selector.indexOfSelectedItem)?.representedObject as? String
                    ?? SplashBarSettings.globalVersion
                self.switchToSplashVersion(version, releases: releases)
            }
        }
    }

    /// The PID of the service's process, or nil when the service is not
    /// running — including when it is loaded but idle (a loaded agent with
    /// no process shows no usable `pid` line, or `pid = 0`).
    func servicePID(_ serviceTarget: String) -> String? {
        let result = runCommand("/bin/launchctl", ["print", serviceTarget])
        guard result.status == 0 else { return nil }
        for line in result.output.split(separator: "\n") {
            let parts = line.split(separator: "=").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0] == "pid", let pid = Int(parts[1]), pid > 0 {
                return String(parts[1])
            }
        }
        return nil
    }

    func waitForServiceToStop(_ serviceTarget: String, timeout: TimeInterval = 30) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if servicePID(serviceTarget) == nil { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return servicePID(serviceTarget) == nil
    }

    /// Switches the Splash version SplashBar uses. `version` is either
    /// `SplashBarSettings.globalVersion` (the Splash install found on the
    /// user's PATH, e.g. via Homebrew) or a concrete release version, which
    /// SplashBar downloads itself into `~/.splashbar/splash-versions/<version>`
    /// and launches from there. The user's PATH is never modified.
    func switchToSplashVersion(_ version: String, releases: [SplashRelease], onSuccess: (() -> Void)? = nil) {
        let isGlobal = version == SplashBarSettings.globalVersion
        let logURL = versionChangeDiagnostics.begin(version: version)
        versionChangeDiagnostics.record("Selected Splash version: \(version)")
        let initialText = isGlobal
            ? tr("version.activating", globalVersionString())
            : tr("version.installing", version)
        showVersionProgress(version: version, initialText: initialText)

        DispatchQueue.global(qos: .userInitiated).async {
            let serviceTarget = self.target
            let wasLoaded = self.isLoaded()
            let previousVersion = self.splashVersion()
            var errorText: String?
            var restartText: String?
            var agentChanged = false

            // 1. The bundled standard version runs straight from the app
            // bundle — nothing to install, its wrapper ships with the bundle
            // (generated at build time; never write into Contents at
            // runtime). Every other version is used from
            // ~/.splashbar/splash-versions; download the missing pieces
            // first. Its wrapper is a generated file, so it is (re)created
            // in any case.
            if !isGlobal, errorText == nil {
                if let bundled = bundledSplashVersionDirectory(forVersion: version) {
                    versionChangeDiagnostics.record(
                        "Version \(version) is bundled — launching from \(bundled.path) without an install step.")
                } else {
                    let versionDirectory = splashVersionsDirectory()
                        .appendingPathComponent(version, isDirectory: true)
                    if !localVersionIsComplete(version) {
                        if let error = self.ensureLocalVersion(version, releases: releases) {
                            errorText = error
                        }
                    }
                    if errorText == nil {
                        _ = writeSplashVersionWrapper(in: versionDirectory)
                    }
                }
            }

            // A confirmed download cancel aborts the whole version change:
            // the previously active version stays selected, and the partially
            // created version directory was already removed.
            if errorText != nil, self.isVersionDownloadCancelled() {
                versionChangeDiagnostics.record("Download cancelled by the user; the version directory was removed.")
                versionChangeDiagnostics.end()
                DispatchQueue.main.async {
                    self.finishVersionChange()
                    self.completeVersionProgress(message: tr("version.cancelled", version), error: nil, logURL: nil)
                }
                return
            }

            // 2. Resolve the executable the selection points at.
            let executablePath = selectedSplashExecutablePath(selectedVersion: version)
            if errorText == nil, executablePath == nil {
                errorText = isGlobal
                    ? tr("version.error.notfound")
                    : tr("version.error.wrapper", version)
            }
            guard errorText == nil, let executablePath else {
                let briefError = tr("version.error.install")
                versionChangeDiagnostics.record("ERROR: \(briefError)")
                versionChangeDiagnostics.record("Application stack trace:\n\(Thread.callStackSymbols.joined(separator: "\n"))")
                versionChangeDiagnostics.end()
                DispatchQueue.main.async {
                    self.finishVersionChange()
                    self.completeVersionProgress(error: briefError, logURL: logURL)
                }
                return
            }

            // 3. Persist the selection.
            self.showVersionPhase(tr("version.activating", version), spinner: true)
            var updated = self.settings
            updated.selectedVersion = version
            updated.save()
            self.settings = updated

            // 4. The executable path in the LaunchAgent definition changes,
            // so a loaded service must be unloaded and re-bootstrapped.
            let currentAgentPath = readAgentPlist(at: self.settings.agentPlistPath)?["ProgramArguments"] as? [String]
            if currentAgentPath?.first != executablePath {
                agentChanged = true
                if wasLoaded {
                    // A loaded agent may have no running process (for example
                    // after Stop); `launchctl kill` would then fail and abort
                    // the whole switch, so only signal an actually running one.
                    if self.servicePID(serviceTarget) != nil {
                        let stopped = runCommand("/bin/launchctl", ["kill", "SIGTERM", serviceTarget])
                        if stopped.status != 0 || !self.waitForServiceToStop(serviceTarget) {
                            errorText = tr("version.error.stopstuck", stopped.output)
                        }
                    } else {
                        versionChangeDiagnostics.record("Service has no running process; skipping the kill step.")
                    }
                    if errorText == nil {
                        let unloaded = runCommand("/bin/launchctl", ["bootout", serviceTarget])
                        if unloaded.status != 0 {
                            errorText = tr("version.error.unloadfailed", unloaded.output)
                        }
                    }
                }
                if errorText == nil, let pointError = self.pointAgentAt(executablePath) {
                    errorText = pointError
                }
                if errorText == nil, wasLoaded {
                    let started = runCommand("/bin/launchctl", ["bootstrap", "gui/\(self.uid)", expandedPath(self.settings.agentPlistPath)])
                    if started.status != 0 {
                        restartText = tr("version.error.notstarted", started.output)
                    }
                }
            } else {
                versionChangeDiagnostics.record("No change: the LaunchAgent already points at \(executablePath).")
            }

            // 5. Report.
            let installedVersion = self.splashVersion()
            versionChangeDiagnostics.record("Previous version: \(previousVersion)")
            versionChangeDiagnostics.record("Version after the switch: \(installedVersion)")
            if let errorText { versionChangeDiagnostics.record("ERROR: \(errorText)") }
            if let restartText { versionChangeDiagnostics.record("ERROR: \(restartText)") }
            if errorText != nil || restartText != nil {
                versionChangeDiagnostics.record("Application stack trace:\n\(Thread.callStackSymbols.joined(separator: "\n"))")
            }
            versionChangeDiagnostics.end()

            let failureText = [errorText, restartText].compactMap { $0 }.joined(separator: "\n\n")
            let displayName = installedVersion.replacingOccurrences(of: "Splash ", with: "")
            let successMessage = !agentChanged && failureText.isEmpty
                ? tr("version.alreadyactive", displayName)
                : tr("version.success", installedVersion)
            let briefError = restartText != nil
                ? tr("version.error.restart")
                : tr("version.error.install")

            DispatchQueue.main.async {
                self.finishVersionChange()
                self.versionLine.title = tr("status.version", displayName)
                self.refresh()
                if failureText.isEmpty {
                    self.completeVersionProgress(message: successMessage, logURL: logURL)
                    onSuccess?()
                } else {
                    self.completeVersionProgress(error: briefError, logURL: logURL)
                }
            }
        }
    }

    func finishVersionChange() {
        isUpdatingSplash = false
        versionItem.isEnabled = true
        refresh()
    }

    func showVersionProgress(version: String, initialText: String) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 230),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = tr("window.title")
        window.isReleasedWhenClosed = false

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 540, height: 230))
        let text = NSTextField(wrappingLabelWithString: initialText)
        text.frame = NSRect(x: 24, y: 76, width: 492, height: 130)
        text.font = .systemFont(ofSize: 14)
        content.addSubview(text)

        let bar = NSProgressIndicator(frame: NSRect(x: 24, y: 44, width: 400, height: 20))
        bar.style = .bar
        bar.isIndeterminate = false
        bar.minValue = 0
        bar.maxValue = 1
        bar.isHidden = true
        content.addSubview(bar)

        let spinner = NSProgressIndicator(frame: NSRect(x: 436, y: 38, width: 20, height: 20))
        spinner.style = .spinning
        spinner.isIndeterminate = true
        spinner.startAnimation(nil)
        content.addSubview(spinner)

        let cancelButton = NSButton(title: tr("version.cancel"), target: self, action: #selector(cancelVersionDownload))
        cancelButton.frame = NSRect(x: 24, y: 18, width: 82, height: 28)
        cancelButton.bezelStyle = .rounded
        cancelButton.isHidden = true
        content.addSubview(cancelButton)

        let logButton = NSButton(title: tr("version.progresslog"), target: self, action: #selector(openVersionChangeLog))
        logButton.frame = NSRect(x: 268, y: 18, width: 150, height: 28)
        logButton.isHidden = true
        content.addSubview(logButton)

        let closeButton = NSButton(title: tr("settings.close"), target: self, action: #selector(closeVersionProgress))
        closeButton.frame = NSRect(x: 426, y: 18, width: 82, height: 28)
        closeButton.bezelStyle = .rounded
        closeButton.isHidden = true
        content.addSubview(closeButton)

        window.contentView = content
        versionProgressWindow = window
        versionProgressText = text
        versionProgressBar = bar
        versionProgressSpinner = spinner
        versionLogButton = logButton
        versionCancelButton = cancelButton
        versionCloseButton = closeButton
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func completeVersionProgress(message: String? = nil, error: String? = nil, logURL: URL?) {
        versionProgressSpinner?.stopAnimation(nil)
        versionProgressSpinner?.isHidden = true
        versionProgressBar?.stopAnimation(nil)
        versionProgressBar?.isHidden = true
        versionCancelButton?.isHidden = true
        versionProgressText?.stringValue = error.map { briefError in
            tr("version.error.text", briefError, logURL?.path ?? tr("version.error.donelog"))
        } ?? (message ?? tr("version.progressdone"))
        versionProgressLogURL = logURL
        versionLogButton?.isHidden = error == nil || logURL == nil
        versionCloseButton?.isHidden = false
        if error != nil, logURL == nil {
            versionProgressText?.stringValue += "\n\n\(tr("version.error.donelog"))"
        }
    }

    @objc func openVersionChangeLog() {
        if let versionProgressLogURL {
            NSWorkspace.shared.open(versionProgressLogURL)
        }
    }

    @objc func closeVersionProgress() {
        versionProgressWindow?.close()
        versionProgressWindow = nil
        versionProgressText = nil
        versionProgressBar = nil
        versionProgressSpinner = nil
        versionLogButton = nil
        versionCancelButton = nil
        versionCloseButton = nil
        versionProgressLogURL = nil
    }

    /// The progress window's cancel button, shown while a release download
    /// is running. The user must confirm the cancellation first; only then
    /// is the download killed and the partially created version directory
    /// deleted.
    @objc func cancelVersionDownload() {
        // Only an in-flight download can be cancelled; if it has finished in
        // the meantime the claim below fails and nothing happens.
        guard isVersionDownloadActive() else { return }

        let version = versionDownloadVersion()
        let alert = NSAlert()
        alert.messageText = tr("version.cancelconfirm.title", version)
        alert.informativeText = tr("version.cancelconfirm.detail", version)
        alert.addButton(withTitle: tr("version.cancelconfirm.confirm"))
        alert.addButton(withTitle: tr("version.cancelconfirm.keep"))
        // Closing the dialog keeps the download running (least committal).
        guard runClosableAlert(alert) == .alertFirstButtonReturn else { return }

        guard claimVersionDownloadCancellation() else {
            return  // The download finished while the user was deciding.
        }
        // Immediate feedback while the background thread terminates curl and
        // removes the version directory.
        showVersionPhase(tr("version.cancelling", version), spinner: true)
    }

    /// Updates the progress window text and shows the spinner (indeterminate
    /// phase). Must be called on the main thread.
    func showVersionPhase(_ text: String, spinner: Bool) {
        versionProgressText?.stringValue = text
        versionProgressSpinner?.isHidden = !spinner
        versionProgressBar?.isHidden = spinner
        versionCancelButton?.isHidden = true
    }

    /// Updates the download progress bar. Must be called on the main thread.
    func showVersionDownloadProgress(_ version: String, downloaded: Int, total: Int) {
        // A queued update from before a confirmed cancel must not unhide the
        // bar or the cancel button again.
        guard !isVersionDownloadCancelled() else { return }
        versionProgressSpinner?.isHidden = true
        versionProgressBar?.isHidden = false
        versionCancelButton?.isHidden = false
        if total > 0 {
            versionProgressBar?.isIndeterminate = false
            versionProgressBar?.minValue = 0
            versionProgressBar?.maxValue = Double(total)
            versionProgressBar?.doubleValue = Double(min(downloaded, total))
            versionProgressText?.stringValue = tr(
                "version.downloading", version, formatBytes(downloaded), formatBytes(total)
            )
        } else {
            versionProgressBar?.isIndeterminate = true
        }
    }

    /// Sets whether the download progress poller runs. Starting a download
    /// also clears the cancellation flag of any earlier run.
    func setVersionDownloadActive(_ active: Bool) {
        versionDownloadLock.lock()
        defer { versionDownloadLock.unlock() }
        versionDownloadActive = active
        if active { versionDownloadCancelled = false }
    }

    func isVersionDownloadActive() -> Bool {
        versionDownloadLock.lock()
        defer { versionDownloadLock.unlock() }
        return versionDownloadActive
    }

    func isVersionDownloadCancelled() -> Bool {
        versionDownloadLock.lock()
        defer { versionDownloadLock.unlock() }
        return versionDownloadCancelled
    }

    /// The version whose download is in flight, for the cancel dialog.
    func versionDownloadVersion() -> String {
        versionDownloadLock.lock()
        defer { versionDownloadLock.unlock() }
        return versionDownloadVersionText
    }

    func setVersionDownloadVersion(_ version: String) {
        versionDownloadLock.lock()
        versionDownloadVersionText = version
        versionDownloadLock.unlock()
    }

    /// Atomically claims the right to cancel: succeeds only while the
    /// download is still running. The poller then stops and the download
    /// loop sees the cancellation and cleans up.
    func claimVersionDownloadCancellation() -> Bool {
        versionDownloadLock.lock()
        defer { versionDownloadLock.unlock() }
        guard versionDownloadActive else { return false }
        versionDownloadActive = false
        versionDownloadCancelled = true
        return true
    }

    // MARK: - Hermes backup and restore (emergency fallback)
    //
    // The whole working state — Hermes, SplashBar, Splash server state and
    // the model cache — lives in a few dot-directories. APFS snapshots of
    // the data volume give a copy-on-write safety net: 24 rolling hourly
    // snapshots plus 7 daily anchors ("last known good"), independent of
    // Time Machine. A restore stops the services, swaps the protected paths
    // against a snapshot (old state goes to quarantine, never deleted),
    // restarts them and runs a health check. The TAR export ("Zustand
    // sichern") is the transportable copy for total-failure scenarios.

    private let backupLock = NSLock()
    private var backupRunning = false
    private var backupCancelled = false
    private var backupProgressWindow: NSWindow?
    private var backupProgressText: NSTextField?
    private var backupLogTextView: NSTextView?
    private var backupProgressBar: NSProgressIndicator?
    private var backupProgressSpinner: NSProgressIndicator?
    private var backupCancelButton: NSButton?
    private var backupCloseButton: NSButton?
    private var backupProgressPoller: Timer?
    private var autosnapItem: NSMenuItem?
    private var backupKnownGoodItem: NSMenuItem?

    func modelBackupsDirectory() -> URL {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("SplashBar-Backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Existing backup archives, newest first. The file names embed the
    /// creation timestamp (models-<unixtime>.tar), so a lexical sort is a
    /// chronological sort.
    func listModelBackups() -> [URL] {
        let directory = modelBackupsDirectory()
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        )) ?? []
        return files
            .filter { $0.pathExtension == "tar" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// The Hugging Face cache directories needed to serve the configured
    /// model: the model repo itself and — because Splash uses the DFlash2
    /// draft for speculative decoding — the family's draft repo
    /// (draftRepoID: incoai/<family>-DFlash2, or the full repo an override
    /// names), if it is in the cache. The `:VARIANT`
    /// part of a model ID names a file inside the repo, not a directory.
    func currentModelScopeURLs() -> [URL] {
        let raw = settings.modelID
        guard !raw.isEmpty else { return [] }
        let repo = raw.components(separatedBy: ":").first ?? raw
        let cache = currentModelCacheURL()
        var dirs = [cache.appendingPathComponent(
            "models--" + repo.replacingOccurrences(of: "/", with: "--"))]
        // The draft lives in its own repo, named after the REPORTED family
        // (see draftFamilyOverrides — Ternary-Bonsai maps to Qwen3.8-27B;
        // Qwen4 needs no override, its draft lives at incoai since 1.8.0).
        let draft = cache.appendingPathComponent(draftCacheFolder(for: raw))
        if FileManager.default.fileExists(atPath: draft.path) {
            dirs.append(draft)
        }
        return dirs.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// The Hugging Face cache directory holding the configured model, if it
    /// exists — e.g. .cache/huggingface/hub/models--unsloth--Qwen3.6-35B-A3B-GGUF.
    /// The `:VARIANT` part of a model ID names a file inside the repo, not a
    /// directory of its own.
    func currentModelDirectoryURL() -> URL? {
        currentModelScopeURLs().first
    }

    /// The Hugging Face cache directory the server uses.
    func currentModelCacheURL() -> URL {
        URL(fileURLWithPath: expandedPath(settings.modelCacheDirectory))
    }

    func setBackupRunning(_ running: Bool) {
        backupLock.lock()
        defer { backupLock.unlock() }
        backupRunning = running
        if running { backupCancelled = false }
    }

    func isBackupRunning() -> Bool {
        backupLock.lock()
        defer { backupLock.unlock() }
        return backupRunning
    }

    func claimBackupCancellation() -> Bool {
        backupLock.lock()
        defer { backupLock.unlock() }
        guard backupRunning else { return false }
        backupCancelled = true
        return true
    }

    func isBackupCancelled() -> Bool {
        backupLock.lock()
        defer { backupLock.unlock() }
        return backupCancelled
    }

    /// Exports the managed state — Hermes, SplashBar, Splash server state,
    /// and (optionally) the model cache — as a transportable TAR archive in
    /// ~/SplashBar-Backups. This is the copy for the worst case: new Mac,
    /// dead disk. The APFS snapshots are the day-to-day safety net.
    @objc func exportState() {
        let paths = BackupManager.shared.protectedPaths()
        guard !paths.isEmpty else {
            let alert = NSAlert()
            alert.messageText = tr("backup.error.empty")
            alert.informativeText = tr("backup.error.empty.detail",
                                      FileManager.default.homeDirectoryForCurrentUser.path)
            runClosableAlert(alert)
            return
        }
        let totalBytes = paths.reduce(Int64(0)) { $0 + folderSize(of: URL(fileURLWithPath: $1.absolute)) }
        let modelsBytes = paths.first(where: { $0.id == "models" })
            .map { folderSize(of: URL(fileURLWithPath: $0.absolute)) } ?? 0
        let stateBytes = totalBytes - modelsBytes
        let modelDirs = currentModelScopeURLs()
        let currentBytes = modelDirs.reduce(Int64(0)) { $0 + folderSize(of: $1) }

        let confirm = NSAlert()
        confirm.messageText = tr("export.title")
        confirm.informativeText = tr("export.confirm",
                                     formatBytes(Int(stateBytes)),
                                     formatBytes(Int(currentBytes)),
                                     formatBytes(Int(modelsBytes)))
        confirm.addButton(withTitle: tr("export.start.current", formatBytes(Int(currentBytes))))
        confirm.addButton(withTitle: tr("export.start.withModels", formatBytes(Int(modelsBytes))))
        confirm.addButton(withTitle: tr("export.start.noModels"))
        confirm.addButton(withTitle: tr("settings.cancel"))
        let response = runClosableAlert(confirm)

        // What goes into the archive: state only, state + the model that is
        // running right now together with its DFlash2 draft (keeps the
        // export self-contained at a sane size — without the draft Splash
        // serves the model without speculative decoding), or state + the
        // whole cache. If the current model is not in the cache (custom
        // path), fall back to state only.
        let (exportModels, extraHomePaths): (Bool, [String])
        switch response {
        case .alertFirstButtonReturn:
            let home = FileManager.default.homeDirectoryForCurrentUser
            let rels = modelDirs.compactMap { dir -> String? in
                guard dir.path.hasPrefix(home.path + "/") else { return nil }
                return String(dir.path.dropFirst(home.path.count + 1))
            }
            (exportModels, extraHomePaths) = (false, rels)
        case .alertSecondButtonReturn:
            (exportModels, extraHomePaths) = (true, [])
        case .alertThirdButtonReturn:
            (exportModels, extraHomePaths) = (false, [])
        default:
            return
        }

        let destination = modelBackupsDirectory()
            .appendingPathComponent("state-\(Int(Date().timeIntervalSince1970)).tar")
        // What the bar actually has to fill: state plus whatever model scope
        // was chosen. Counting the whole cache into "no models" would leave
        // the bar stuck at ~25 %.
        let archiveBytes = stateBytes
            + (exportModels ? modelsBytes : (extraHomePaths.isEmpty ? 0 : currentBytes))
        setBackupRunning(true)
        showBackupProgress(tr("export.progress"), totalBytes: archiveBytes, destination: destination)

        BackupManager.shared.export(
            includeModels: exportModels,
            extraHomePaths: extraHomePaths,
            to: destination,
            isCancelled: { [weak self] in self?.isBackupCancelled() ?? false },
            progress: { _ in }
        ) { [weak self] result in
            guard let self else { return }
            self.setBackupRunning(false)
            self.finishBackupProgressUI()
            if result.ok {
                self.backupProgressText?.stringValue = tr("export.done", destination.path)
            } else {
                self.backupProgressText?.stringValue = self.backupResultText(
                    result: CommandResult(status: 1, output: result.detail),
                    cancelled: self.isBackupCancelled(),
                    success: tr("export.done", destination.path),
                    failure: tr("backup.error"),
                    unknown: tr("backup.error.unknown")
                )
            }
            self.backupCancelButton?.isHidden = true
            self.backupCloseButton?.isHidden = false
        }
    }

    /// Restores a state from a TAR archive chosen by the user (the counterpart
    /// of "Zustand sichern …"): file dialog, confirmation with the archive
    /// size, then the same progress window and quarantine-safety as the
    /// snapshot restore. This is the worst-case path — new Mac, dead disk.
    @objc func importState() {
        let dialog = NSOpenPanel()
        dialog.title = tr("menu.backup.import")
        dialog.canChooseFiles = true
        dialog.canChooseDirectories = false
        dialog.allowsMultipleSelection = false
        dialog.directoryURL = modelBackupsDirectory()
        // Modern replacement for the deprecated allowedFileTypes: a dynamic
        // type built from the "tar" extension keeps the same filtering.
        if let tar = UTType(filenameExtension: "tar") {
            dialog.allowedContentTypes = [tar]
        }
        guard dialog.runModal() == .OK, let archive = dialog.url else { return }

        // What the archive actually contains — shown in the confirmation so
        // the user knows which parts of the state will be replaced.
        let names = BackupManager.shared.protectedPaths()
            .filter { FileManager.default.fileExists(atPath: $0.absolute) }
            .map { tr($0.label) }
            .joined(separator: ", ")
        let confirm = NSAlert()
        confirm.messageText = tr("import.title")
        confirm.informativeText = tr("import.confirm",
                                     archive.lastPathComponent,
                                     names)
        confirm.addButton(withTitle: tr("restore.start"))
        confirm.addButton(withTitle: tr("settings.cancel"))
        guard runClosableAlert(confirm) == .alertFirstButtonReturn else { return }

        setBackupRunning(true)
        // Indeterminate bar: the archive extraction has no reliable
        // byte-by-byte total to poll.
        showBackupProgress(tr("restore.progress.snapshot"),
                           totalBytes: nil,
                           destination: nil)

        BackupManager.shared.importArchive(at: archive, progress: { _ in }) { [weak self] result in
            guard let self else { return }
            self.setBackupRunning(false)
            self.finishBackupProgressUI()
            if result.ok {
                self.backupProgressText?.stringValue = tr("import.done",
                                                          archive.lastPathComponent,
                                                          result.detail)
            } else if result.detail == "mount" {
                self.backupProgressText?.stringValue = tr("restore.error.mount")
            } else {
                self.backupProgressText?.stringValue = tr("import.error")
            }
            self.backupCancelButton?.isHidden = true
            self.backupCloseButton?.isHidden = false
        }
    }

    /// Refreshes the backup menu items inside the "Backup" submenu: the
    /// "Autosnapshots" toggle (checkmark = on, plus the age of the last
    /// automatic snapshot) and the "last known good" restore label (anchor
    /// age). Runs on the main thread from refresh(); reads a copy of the
    /// manager state, so a concurrent backup-queue write can only make a
    /// label one tick stale.
    private func updateBackupMenuItems() {
        let manager = BackupManager.shared
        autosnapItem?.state = manager.autoSnapshotsEnabled ? .on : .off
        autosnapItem?.title = manager.autosnapMenuTitle()
        backupKnownGoodItem?.title = manager.knownGoodMenuTitle()
    }

    /// Toggles the periodic automatic snapshots on/off (menu "Autosnapshots",
    /// checkmark = on; default off — the feature is opt-in). Turning it off
    /// only stops future snapshots; existing ones and the anchor stay
    /// restorable. The first activation runs the self-test in the background
    /// (the menu item stays disabled while it works) and alerts on failure,
    /// mirroring the former first-launch behaviour; the feature stays on
    /// either way.
    @objc func toggleAutoSnapshots() {
        let manager = BackupManager.shared
        let turningOn = !manager.autoSnapshotsEnabled
        // The self-test can take seconds — first activation AND re-activation
        // after a failed one (the dialog's retry path) both go the background
        // route, so the main thread never blocks on tmutil/mount.
        if turningOn, (!manager.isConfigured || manager.selfTestResult == false) {
            autosnapItem?.isEnabled = false
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let passed = manager.setAutoSnapshots(true)
                DispatchQueue.main.async {
                    self?.autosnapItem?.isEnabled = true
                    self?.updateBackupMenuItems()
                    if passed == false {
                        let alert = NSAlert()
                        if manager.lastSelfTestFailure == .mountDenied {
                            // TCC denial — show the Full Disk Access remedy
                            // instead of the generic "real APFS only" hint.
                            alert.messageText = tr("setup.backup.fda.title")
                            alert.informativeText = tr("setup.backup.fda")
                        } else {
                            alert.messageText = tr("setup.backup.title")
                            alert.informativeText = tr("setup.backup.fail")
                        }
                        self?.runClosableAlert(alert)
                    }
                }
            }
        } else {
            manager.setAutoSnapshots(turningOn)
            updateBackupMenuItems()
        }
    }

    /// Lists all APFS snapshots and offers a restore of the selected one.
    @objc func snapshotList() {
        let entries = BackupManager.shared.listSnapshots()
        guard !entries.isEmpty else {
            let alert = NSAlert()
            alert.messageText = tr("snapshot.error.none")
            alert.informativeText = tr("snapshot.error.none.detail")
            runClosableAlert(alert)
            return
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 0, height: 0), pullsDown: false)
        popup.addItems(withTitles: entries.map { formatter.string(from: $0.date) })
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 40))
        let label = NSTextField(labelWithString: tr("restore.field"))
        label.frame = NSRect(x: 0, y: 8, width: 150, height: 24)
        popup.frame = NSRect(x: 155, y: 8, width: 275, height: 26)
        accessory.addSubview(label)
        accessory.addSubview(popup)

        let alert = NSAlert()
        alert.messageText = tr("snapshot.title")
        alert.informativeText = tr("snapshot.info")
        alert.accessoryView = accessory
        alert.addButton(withTitle: tr("restore.start"))
        alert.addButton(withTitle: tr("settings.cancel"))
        guard runClosableAlert(alert) == .alertFirstButtonReturn else { return }
        let index = popup.indexOfSelectedItem
        guard index >= 0, index < entries.count else { return }
        runRestore(entries[index])
    }

    /// Restores the last known good anchor — the newest snapshot taken while
    /// both services were healthy.
    @objc func restoreKnownGood() {
        guard let entry = BackupManager.shared.lastKnownGoodEntry else {
            let alert = NSAlert()
            alert.messageText = tr("restore.error.none")
            alert.informativeText = tr("restore.error.none.anchor")
            runClosableAlert(alert)
            return
        }
        runRestore(entry)
    }

    /// "Ordner oder App zurücksetzen …" — restores a single folder or app
    /// from a snapshot (design 23.12., Marcel). Three steps: pick the
    /// snapshot, pick the folder/app on the LIVE system (the path maps 1:1
    /// into the mounted snapshot), confirm with size + free-space info.
    /// Services are only stopped when the path touches protected state.
    @objc func restorePathFlow() {
        let entries = BackupManager.shared.listSnapshots()
        guard !entries.isEmpty else {
            let alert = NSAlert()
            alert.messageText = tr("snapshot.error.none")
            alert.informativeText = tr("snapshot.error.none.detail")
            runClosableAlert(alert)
            return
        }
        // Step 1: snapshot choice (same popup pattern as snapshotList()).
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 0, height: 0), pullsDown: false)
        popup.addItems(withTitles: entries.map { formatter.string(from: $0.date) })
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 40))
        let label = NSTextField(labelWithString: tr("restore.field"))
        label.frame = NSRect(x: 0, y: 8, width: 150, height: 24)
        popup.frame = NSRect(x: 155, y: 8, width: 275, height: 26)
        accessory.addSubview(label)
        accessory.addSubview(popup)
        let pickAlert = NSAlert()
        pickAlert.messageText = tr("restore.path.title")
        pickAlert.informativeText = tr("restore.path.pick.snapshot")
        pickAlert.accessoryView = accessory
        pickAlert.addButton(withTitle: tr("restore.path.next"))
        pickAlert.addButton(withTitle: tr("settings.cancel"))
        guard runClosableAlert(pickAlert) == .alertFirstButtonReturn else { return }
        let index = popup.indexOfSelectedItem
        guard index >= 0, index < entries.count else { return }
        let entry = entries[index]

        // Step 2: BROWSE the snapshot (Time Machine style). The dialog
        // opens on the mounted snapshot, so even folders that were deleted
        // live are still visible and selectable. The selected snapshot path
        // maps 1:1 to its live path (the snapshot root IS the data volume).
        guard let mountPoint = BackupManager.shared.mountSnapshot(entry.name) else {
            let alert = NSAlert()
            alert.messageText = tr("restore.error.mount.title")
            alert.informativeText = tr("restore.error.mount")
            runClosableAlert(alert)
            return
        }
        let dialog = NSOpenPanel()
        dialog.title = tr("restore.path.title")
        dialog.message = tr("restore.path.pick")
        dialog.canChooseFiles = true
        dialog.canChooseDirectories = true
        dialog.allowsMultipleSelection = false
        // Show dotfiles (.ssh, .zshrc, .cache, …) by default — the snapshot
        // browser must expose hidden config folders, not just visible ones,
        // so a dummy user can restore e.g. a deleted .ssh without knowing
        // the Cmd+Shift+. toggle.
        dialog.showsHiddenFiles = true
        dialog.directoryURL = URL(fileURLWithPath: mountPoint)
        guard dialog.runModal() == .OK, let url = dialog.url else {
            BackupManager.shared.unmountSnapshot()
            return
        }
        let selectedPath = url.path
        guard selectedPath.hasPrefix(mountPoint + "/") else {
            BackupManager.shared.unmountSnapshot()
            let alert = NSAlert()
            alert.messageText = tr("restore.path.error.title")
            alert.informativeText = tr("restore.path.error.invalid")
            runClosableAlert(alert)
            return
        }
        let mappedPath = "/" + String(selectedPath.dropFirst(mountPoint.count + 1))
        guard let livePath = BackupManager.normalizedRestorePath(mappedPath) else {
            BackupManager.shared.unmountSnapshot()
            let alert = NSAlert()
            alert.messageText = tr("restore.path.error.title")
            alert.informativeText = tr("restore.path.error.invalid")
            runClosableAlert(alert)
            return
        }
        // The home folder (or any ancestor) contains the app's own
        // quarantine — resetting it would recurse into itself. Reject.
        if BackupManager.shared.containsQuarantineRoot(livePath) {
            BackupManager.shared.unmountSnapshot()
            let alert = NSAlert()
            alert.messageText = tr("restore.path.error.title")
            alert.informativeText = tr("restore.path.error.home")
            runClosableAlert(alert)
            return
        }

        // Step 3: honest size estimate — snapshot side AND live side. An
        // in-place reset copies the current state into the quarantine
        // (about the live folder's size) and rsyncs the snapshot content
        // over it, so it needs roughly live + snapshot of free space. Refuse
        // with clear numbers if there isn't room, instead of failing
        // messily mid-run.
        let sizeBytes = BackupManager.shared.snapshotPathSize(
            mountPoint: mountPoint, absolutePath: livePath)
        BackupManager.shared.unmountSnapshot()  // done browsing + estimating
        let liveBytes = FileManager.default.fileExists(atPath: livePath)
            ? (BackupManager.shared.livePathSize(livePath) ?? 0) : 0
        let byteFormatter = ByteCountFormatter()
        byteFormatter.allowedUnits = [.useGB, .useMB, .useKB]
        byteFormatter.countStyle = .file
        let freeBytes = BackupManager.shared.freeSpaceOnDataVolume()
        if let sizeBytes, let freeBytes, liveBytes + sizeBytes > freeBytes {
            let alert = NSAlert()
            alert.messageText = tr("restore.path.error.title")
            alert.informativeText = tr("restore.path.error.space",
                                       byteFormatter.string(fromByteCount: liveBytes + sizeBytes),
                                       byteFormatter.string(fromByteCount: freeBytes))
            runClosableAlert(alert)
            return
        }
        var info = tr("restore.path.confirm", livePath, formatter.string(from: entry.date))
        if let sizeBytes, let freeBytes {
            info += "\n\n" + tr("restore.path.size",
                                byteFormatter.string(fromByteCount: sizeBytes),
                                byteFormatter.string(fromByteCount: freeBytes))
        }
        let confirm = NSAlert()
        confirm.messageText = tr("restore.path.title")
        confirm.informativeText = info
        confirm.addButton(withTitle: tr("restore.path.reset"))
        confirm.addButton(withTitle: tr("settings.cancel"))
        guard runClosableAlert(confirm) == .alertFirstButtonReturn else { return }

        setBackupRunning(true)
        showBackupProgress(tr("restore.path.progress"), totalBytes: nil, destination: nil)
        BackupManager.shared.restorePath(from: entry, at: livePath) { [weak self] step in
            guard let self else { return }
            DispatchQueue.main.async {
                self.updateRestoreProgressText(step)
            }
        } completion: { [weak self] result in
            guard let self else { return }
            self.setBackupRunning(false)
            self.finishBackupProgressUI()
            if result.ok {
                self.backupProgressText?.stringValue = tr("restore.path.done", livePath)
            } else if result.detail.contains("mount") {
                // The full step-by-step guidance does not fit the progress
                // window's label — show it as a real dialog instead.
                self.backupProgressText?.stringValue = tr("restore.error.mount.detail")
                let alert = NSAlert()
                alert.messageText = tr("restore.error.mount.title")
                alert.informativeText = tr("restore.error.mount")
                self.runClosableAlert(alert)
            } else {
                self.backupProgressText?.stringValue = tr("restore.path.error", result.detail)
            }
            self.backupCancelButton?.isHidden = true
            self.backupCloseButton?.isHidden = false
        }
    }

    /// Creates a snapshot right now (manual trigger).
    @objc func backupNow() {
        setBackupRunning(true)
        showBackupProgress(tr("snapshot.now.progress"), totalBytes: nil, destination: nil)
        BackupManager.shared.manualSnapshot { [weak self] entry, healthy in
            guard let self else { return }
            self.setBackupRunning(false)
            self.finishBackupProgressUI()
            if let entry {
                self.backupProgressText?.stringValue = healthy
                    ? tr("snapshot.now.done", entry.name)
                    : tr("snapshot.now.unhealthy")
            } else {
                self.backupProgressText?.stringValue = tr("snapshot.now.failed")
            }
            self.backupCancelButton?.isHidden = true
            self.backupCloseButton?.isHidden = false
        }
    }

    /// The backup log window (~/.splashbar/backup.log).
    @objc func showBackupLog() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 440),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = tr("snapshot.log.title")
        window.isReleasedWhenClosed = false
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 32, width: 680, height: 408))
        scroll.hasVerticalScroller = true
        scroll.autoresizingMask = [.width, .height]
        let textView = NSTextView(frame: scroll.bounds)
        textView.isEditable = false
        textView.isRichText = false
        textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.string = BackupManager.shared.readLog()
        scroll.documentView = textView
        backupLogTextView = textView

        let button = NSButton(frame: NSRect(x: 556, y: 6, width: 116, height: 24))
        button.bezelStyle = .rounded
        button.title = tr("backup.log.clear")
        button.target = self
        button.action = #selector(clearBackupLog(_:))
        button.autoresizingMask = [.minXMargin, .minYMargin]

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 680, height: 440))
        content.addSubview(scroll)
        content.addSubview(button)
        window.contentView = content
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Clears the backup log after a confirmation so fresh errors are easy
    /// to follow in the log window.
    @objc private func clearBackupLog(_ sender: Any?) {
        let confirm = NSAlert()
        confirm.messageText = tr("backup.log.clear")
        confirm.informativeText = tr("backup.log.clear.confirm")
        confirm.addButton(withTitle: tr("backup.log.clear"))
        confirm.addButton(withTitle: tr("settings.cancel"))
        guard runClosableAlert(confirm) == .alertFirstButtonReturn else { return }
        BackupManager.shared.clearLog()
        backupLogTextView?.string = ""
    }

    /// Shared restore flow: confirmation dialog, progress window, result.
    private func runRestore(_ entry: SnapshotEntry) {
        let confirm = NSAlert()
        confirm.messageText = tr("restore.title")
        confirm.informativeText = tr("restore.confirm.snapshot", entry.name)
        confirm.addButton(withTitle: tr("restore.start"))
        confirm.addButton(withTitle: tr("settings.cancel"))
        guard runClosableAlert(confirm) == .alertFirstButtonReturn else { return }

        setBackupRunning(true)
        showBackupProgress(tr("restore.progress.snapshot"), totalBytes: nil, destination: nil)

        BackupManager.shared.restore(from: entry, dryRun: false) { [weak self] step in
            guard let self else { return }
            DispatchQueue.main.async {
                self.updateRestoreProgressText(step)
            }
        } completion: { [weak self] result in
            guard let self else { return }
            self.setBackupRunning(false)
            self.finishBackupProgressUI()
            if result.ok {
                self.backupProgressText?.stringValue = tr("restore.done", result.detail)
            } else if result.detail.contains("mount") {
                // The full step-by-step guidance does not fit the progress
                // window's label — show it as a real dialog instead.
                self.backupProgressText?.stringValue = tr("restore.error.mount.detail")
                let alert = NSAlert()
                alert.messageText = tr("restore.error.mount.title")
                alert.informativeText = tr("restore.error.mount")
                self.runClosableAlert(alert)
            } else {
                self.backupProgressText?.stringValue = tr("restore.error.snapshot", result.detail)
            }
            self.backupCancelButton?.isHidden = true
            self.backupCloseButton?.isHidden = false
        }
    }

    /// Maps a restore step (reported from the backup queue) onto text.
    private func updateRestoreProgressText(_ step: String) {
        switch step {
        case "stop":
            backupProgressText?.stringValue = tr("restore.step.stop")
        case "start":
            backupProgressText?.stringValue = tr("restore.step.start")
        case "quarantine":
            backupProgressText?.stringValue = tr("restore.step.quarantine")
        default:
            if step.hasPrefix("copy:") {
                let labelKey = String(step.dropFirst(5))
                backupProgressText?.stringValue = tr("restore.step.copy", tr(labelKey))
            } else if step.hasPrefix("swap:") {
                let labelKey = String(step.dropFirst(5))
                backupProgressText?.stringValue = tr("restore.step.swap", tr(labelKey))
            }
        }
    }

    /// Maps a finished command onto the progress window's result text: a
    /// user cancellation wins over the (expected) non-zero exit status.
    func backupResultText(result: CommandResult, cancelled: Bool, success: String, failure: String, unknown: String) -> String {
        if cancelled {
            return tr("backup.cancelled")
        }
        guard result.status == 0 else {
            return tr(failure, result.output.isEmpty ? unknown : result.output)
        }
        return success
    }

    /// Finalizes the shared progress window when a job finished: stops the
    /// spinner, kills the poller and clears the bar — a determinate bar is
    /// filled to 100 %, an indeterminate one is hidden (a frozen indeterminate
    /// sliver would otherwise look like a stuck job).
    private func finishBackupProgressUI() {
        backupProgressPoller?.invalidate()
        backupProgressPoller = nil
        backupProgressSpinner?.stopAnimation(nil)
        backupProgressSpinner?.isHidden = true
        if let bar = backupProgressBar {
            if bar.isIndeterminate {
                bar.stopAnimation(nil)
                bar.isHidden = true
            } else {
                bar.doubleValue = bar.maxValue
            }
        }
    }

    /// The shared progress window for backup and restore. `totalBytes` of
    /// `destination` is polled for the bar; `nil` shows an indeterminate bar
    /// instead (the restore has no reliable total).
    func showBackupProgress(_ text: String, totalBytes: Int64?, destination: URL?) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 210),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = tr("window.title")
        window.isReleasedWhenClosed = false

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 540, height: 210))
        let label = NSTextField(wrappingLabelWithString: text)
        label.frame = NSRect(x: 24, y: 88, width: 492, height: 100)
        label.font = .systemFont(ofSize: 14)
        content.addSubview(label)

        let bar = NSProgressIndicator(frame: NSRect(x: 24, y: 52, width: 400, height: 20))
        bar.style = .bar
        bar.isIndeterminate = totalBytes == nil || totalBytes == 0
        bar.minValue = 0
        bar.maxValue = Double(max(totalBytes ?? 1, 1))
        bar.doubleValue = 0
        content.addSubview(bar)

        let spinner = NSProgressIndicator(frame: NSRect(x: 436, y: 46, width: 20, height: 20))
        spinner.style = .spinning
        spinner.isIndeterminate = true
        spinner.startAnimation(nil)
        content.addSubview(spinner)

        let cancelButton = NSButton(title: tr("version.cancel"), target: self, action: #selector(cancelBackupProgress))
        cancelButton.frame = NSRect(x: 24, y: 18, width: 82, height: 28)
        cancelButton.bezelStyle = .rounded
        content.addSubview(cancelButton)

        let closeButton = NSButton(title: tr("settings.close"), target: self, action: #selector(closeBackupProgress))
        closeButton.frame = NSRect(x: 426, y: 18, width: 82, height: 28)
        closeButton.bezelStyle = .rounded
        closeButton.isHidden = true
        content.addSubview(closeButton)

        window.contentView = content
        backupProgressWindow = window
        backupProgressText = label
        backupProgressBar = bar
        backupProgressSpinner = spinner
        backupCancelButton = cancelButton
        backupCloseButton = closeButton
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)

        if let destination {
            backupProgressPoller = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
                guard let self, self.isBackupRunning() else {
                    timer.invalidate()
                    return
                }
                let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                self.backupProgressBar?.doubleValue = Double(min(Int64(size), totalBytes ?? Int64(size)))
            }
        }
    }

    @objc func cancelBackupProgress() {
        guard claimBackupCancellation() else { return }
        backupCancelButton?.isHidden = true
        backupProgressText?.stringValue = tr("backup.cancelling")
    }

    @objc func closeBackupProgress() {
        backupProgressPoller?.invalidate()
        backupProgressPoller = nil
        backupProgressWindow?.close()
        backupProgressWindow = nil
        backupProgressText = nil
        backupProgressBar = nil
        backupProgressSpinner = nil
        backupCancelButton = nil
        backupCloseButton = nil
    }

    /// Downloads, verifies and extracts a release into
    /// `~/.splashbar/splash-versions/<version>`, mirroring the way Homebrew
    /// keeps versioned installs side by side. Shows a progress bar while the
    /// archive is downloaded. Returns a localized error message on failure.
    func ensureLocalVersion(_ version: String, releases: [SplashRelease]) -> String? {
        // 0. A bundled version is the standard runtime — it runs from the
        // app bundle and never needs an install or a download. The switch
        // flow handles the bundle case; this guard keeps a stray call from
        // fetching a duplicate.
        if bundledSplashVersionDirectory(forVersion: version) != nil { return nil }
        guard let release = releases.first(where: { $0.version == version }) else {
            return tr("version.error.releasegone")
        }

        let fileManager = FileManager.default
        let versionsRoot = splashVersionsDirectory()
        let finalDirectory = versionsRoot.appendingPathComponent(version, isDirectory: true)
        do {
            try fileManager.createDirectory(at: versionsRoot, withIntermediateDirectories: true)
        } catch {
            return tr("version.error.download", version, error.localizedDescription)
        }

        let archiveURL = fileManager.temporaryDirectory
            .appendingPathComponent("splashbar-\(version)-\(UUID().uuidString).tar.gz")
        defer { try? fileManager.removeItem(at: archiveURL) }

        // 1. Download, with a progress bar driven by a polling thread.
        setVersionDownloadActive(true)
        setVersionDownloadVersion(version)
        let poller = Thread { [weak self] in
            while let self, self.isVersionDownloadActive() {
                let downloaded = (try? fileManager.attributesOfItem(atPath: archiveURL.path)[.size] as? Int) ?? 0
                let total = release.size
                let versionText = version
                DispatchQueue.main.async {
                    self.showVersionDownloadProgress(versionText, downloaded: downloaded, total: total)
                }
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
        poller.start()

        let download = runCommand(
            "/usr/bin/curl",
            ["--fail", "--silent", "--show-error", "--location",
             "--output", archiveURL.path,
             release.archiveURL],
            isCancelled: { [weak self] in self?.isVersionDownloadCancelled() ?? false }
        )
        setVersionDownloadActive(false)
        guard download.status == 0 else {
            if isVersionDownloadCancelled() {
                // Confirmed cancel: remove the version directory and any
                // staging leftovers, then report the cancellation.
                removeCancelledVersionArtifacts(forVersion: version)
                return tr("version.cancelled", version)
            }
            return tr("version.error.download", version, download.output)
        }

        // 2. Verify the downloaded archive against the published SHA-256.
        showVersionPhase(tr("version.verifying", version), spinner: true)
        guard let expected = publishedChecksum(for: release) else {
            return tr("version.error.checksum", version)
        }
        guard let actual = sha256OfFile(archiveURL), actual == expected else {
            return tr("version.error.checksum", version)
        }

        // 3. Extract into a staging directory, then swap it into place so the
        // version directory never holds a half-extracted install.
        showVersionPhase(tr("version.extracting", version), spinner: true)
        let staging = versionsRoot
            .appendingPathComponent(".\(version)-staging-\(UUID().uuidString.prefix(8))", isDirectory: true)
        do {
            try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        } catch {
            return tr("version.error.extract", version, error.localizedDescription)
        }

        let listing = runCommand("/usr/bin/tar", ["-tzf", archiveURL.path])
        guard listing.status == 0 else {
            try? fileManager.removeItem(at: staging)
            return tr("version.error.extract", version, listing.output)
        }
        let topLevel = Set(
            listing.output.split(separator: "\n")
                .compactMap { $0.split(separator: "/").first }
                .map(String.init)
        )
        guard topLevel.count == 1 else {
            try? fileManager.removeItem(at: staging)
            return tr("version.error.extract", version, tr("version.error.unexpectedlayout"))
        }

        let extract = runCommand("/usr/bin/tar", ["-xzf", archiveURL.path, "-C", staging.path, "--strip-components=1"])
        guard extract.status == 0, versionMarkersPresent(in: staging) else {
            try? fileManager.removeItem(at: staging)
            return tr("version.error.extract", version, extract.output)
        }
        guard writeSplashVersionWrapper(in: staging) else {
            try? fileManager.removeItem(at: staging)
            return tr("version.error.wrapper", version)
        }

        if fileManager.fileExists(atPath: finalDirectory.path) {
            do {
                try fileManager.removeItem(at: finalDirectory)
            } catch {
                try? fileManager.removeItem(at: staging)
                return tr("version.error.extract", version, error.localizedDescription)
            }
        }
        do {
            try fileManager.moveItem(at: staging, to: finalDirectory)
        } catch {
            try? fileManager.removeItem(at: staging)
            return tr("version.error.extract", version, error.localizedDescription)
        }
        return nil
    }

    /// Removes the artifacts of a cancelled version download: the version
    /// directory `~/.splashbar/splash-versions/<version>` and any staging
    /// directories left behind for that version. The in-flight archive file
    /// is removed by the `defer` in `ensureLocalVersion`.
    func removeCancelledVersionArtifacts(forVersion version: String) {
        let fileManager = FileManager.default
        let versionsRoot = splashVersionsDirectory()
        try? fileManager.removeItem(
            at: versionsRoot.appendingPathComponent(version, isDirectory: true)
        )
        if let entries = try? fileManager.contentsOfDirectory(atPath: versionsRoot.path) {
            for entry in entries where entry.hasPrefix(".\(version)-staging-") {
                try? fileManager.removeItem(at: versionsRoot.appendingPathComponent(entry))
            }
        }
    }

    /// Rewrites the first entry of the LaunchAgent's ProgramArguments to the
    /// given executable path, preserving all other plist keys. Returns nil
    /// when the agent points at the new executable or no agent is configured,
    /// or a localized error message.
    func pointAgentAt(_ executablePath: String) -> String? {
        let plistURL = URL(fileURLWithPath: expandedPath(settings.agentPlistPath))
        guard let data = try? Data(contentsOf: plistURL),
              let value = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              var plist = value as? [String: Any] else {
            return nil  // No LaunchAgent configured; the selection applies once one is.
        }
        var arguments = plist["ProgramArguments"] as? [String] ?? []
        guard !arguments.isEmpty,
              URL(fileURLWithPath: arguments[0]).lastPathComponent == "splash" else {
            return tr("validate.badplist")
        }
        arguments[0] = executablePath
        // The rest of the file is preserved on version switches, so sync the
        // RunAtLoad key with the launch-at-login preference explicitly; a
        // stale value (for example true from an older build) would otherwise
        // survive and launch the executable at login without the app.
        plist["ProgramArguments"] = arguments
        plist["RunAtLoad"] = settings.launchAtLogin
        do {
            try FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let out = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try out.write(to: plistURL, options: .atomic)
            return nil
        } catch {
            return tr("validate.savfailed", error.localizedDescription)
        }
    }

    /// Fetches the release's `.sha256` file and returns the published digest.
    func publishedChecksum(for release: SplashRelease) -> String? {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("splashbar-\(UUID().uuidString).sha256")
        let download = runCommand("/usr/bin/curl", [
            "--fail", "--silent", "--show-error", "--location",
            "--output", file.path,
            release.checksumURL
        ])
        guard download.status == 0,
              let contents = try? String(contentsOf: file, encoding: .utf8) else {
            try? FileManager.default.removeItem(at: file)
            return nil
        }
        try? FileManager.default.removeItem(at: file)
        guard let pattern = try? NSRegularExpression(pattern: #"\b([a-fA-F0-9]{64})\b"#),
              let match = pattern.firstMatch(in: contents, range: NSRange(contents.startIndex..., in: contents)),
              let range = Range(match.range(at: 1), in: contents) else { return nil }
        return String(contents[range]).lowercased()
    }

    func sha256OfFile(_ url: URL) -> String? {
        let result = runCommand("/usr/bin/shasum", ["-a", "256", url.path])
        guard result.status == 0 else { return nil }
        return result.output.split(separator: " ").first.map { $0.lowercased() }
    }

    // MARK: - Model Downloads
    
    private let modelCatalog = ModelCatalog()
    
    @objc func downloadModel() {
        guard let downloadManager = createDownloadManager() else { return }
        
        // Show model selection and download progress
        showDownloadProgressWindow(for: downloadManager)
    }
    
    private func createDownloadManager() -> DownloadManager? {
        if let existing = downloadManager {
            return existing
        }
        
        let manager = DownloadManager()
        manager.onStateChanged = { [weak self] modelID, state in
            DispatchQueue.main.async {
                self?.updateDownloadUI(modelID: modelID, state: state)
            }
        }
        manager.onProgressUpdated = { [weak self] modelID, state in
            DispatchQueue.main.async {
                self?.updateDownloadProgress(modelID: modelID, state: state)
            }
        }
        downloadManager = manager
        return manager
    }
    
    private func showDownloadProgressWindow(for manager: DownloadManager) {
        // Close existing window if any
        downloadProgressWindow?.close()
        downloadProgressWindow = nil
        downloadCancelButtons.removeAll()
        downloadProgressBars.removeAll()
        downloadSizeLabels.removeAll()
        
        let memoryGB = ProcessInfo.processInfo.physicalMemory / (1024 * 1024 * 1024)
        // The upstream rule: one row per model name, offering the GGUF
        // variant with the most MEMORY that fits this Mac.
        let suggestions = modelCatalog.suggestions(memoryGB: Int(memoryGB))
        let installed = suggestions.filter { modelCatalog.isInstalled($0) }
        let available = suggestions.filter { !modelCatalog.isInstalled($0) }
        
        // Layout: two sections (installed / available) of two-line rows.
        // Each row carries the name, the official positioning line, the
        // package size and either a download button or a checkmark.
        let headerHeight: CGFloat = 30
        let rowHeight: CGFloat = 52
        let sectionGap: CGFloat = 14
        let contentWidth: CGFloat = 520
        let topMargin: CGFloat = 10
        
        var docHeight = topMargin
        if !installed.isEmpty {
            docHeight += headerHeight + CGFloat(installed.count) * rowHeight + sectionGap
        }
        docHeight += headerHeight + CGFloat(max(available.count, 1)) * rowHeight + topMargin
        docHeight = max(docHeight, 140)
        
        let windowHeight = min(docHeight + 50, 640)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: windowHeight),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = tr("download.title")
        window.isReleasedWhenClosed = false
        
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: windowHeight))
        
        let scrollHeight = windowHeight - 50
        let scrollView = NSScrollView(frame: NSRect(x: 20, y: 25, width: 520, height: scrollHeight))
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true  // scrollbar only when it is actually needed
        scrollView.borderType = .noBorder
        scrollView.backgroundColor = .clear
        
        let documentView = NSView(frame: NSRect(x: 0, y: 0, width: contentWidth, height: docHeight))
        scrollView.documentView = documentView
        content.addSubview(scrollView)
        
        // Rows stack from the top of the document view.
        var top = docHeight
        
        func placeHeader(_ text: String) {
            top -= headerHeight
            let label = NSTextField(labelWithString: text)
            label.frame = NSRect(x: 4, y: top + 6, width: contentWidth - 8, height: 20)
            label.font = .systemFont(ofSize: 13, weight: .semibold)
            label.textColor = .secondaryLabelColor
            documentView.addSubview(label)
        }
        
        func placeRow(_ entry: ModelCatalog.Entry, showCheckmark: Bool) {
            top -= rowHeight
            let rowTop = top + rowHeight - 4
            
            let nameLabel = NSTextField(labelWithString: entry.name)
            nameLabel.frame = NSRect(x: 4, y: rowTop - 20, width: 250, height: 16)
            nameLabel.font = .systemFont(ofSize: 13)
            nameLabel.toolTip = entry.description
            nameLabel.textColor = .labelColor
            
            let subtitle = NSTextField(labelWithString: tr(entry.aboutKey))
            subtitle.frame = NSRect(x: 4, y: rowTop - 36, width: 250, height: 13)
            subtitle.font = .systemFont(ofSize: 11)
            subtitle.textColor = .secondaryLabelColor
            
            let sizeLabel = NSTextField(labelWithString: "\(entry.downloadGB) GB")
            sizeLabel.frame = NSRect(x: 258, y: rowTop - 20, width: 90, height: 16)
            sizeLabel.font = .systemFont(ofSize: 12)
            sizeLabel.alignment = .right
            sizeLabel.textColor = .secondaryLabelColor
            
            documentView.addSubview(nameLabel)
            documentView.addSubview(subtitle)
            documentView.addSubview(sizeLabel)
            
            if showCheckmark {
                // The "..." actions menu, like the original app: Delete…
                let actionsButton = NSButton(title: "⋯", target: self, action: #selector(showModelActionsMenu(_:)))
                actionsButton.frame = NSRect(x: 372, y: rowTop - 30, width: 32, height: 22)
                actionsButton.bezelStyle = .regularSquare
                actionsButton.isBordered = false
                actionsButton.font = .systemFont(ofSize: 14, weight: .medium)
                actionsButton.identifier = NSUserInterfaceItemIdentifier(entry.id)
                actionsButton.toolTip = tr("download.delete")
                documentView.addSubview(actionsButton)

                let check = NSTextField(labelWithString: "✓")
                check.frame = NSRect(x: 420, y: rowTop - 20, width: 40, height: 16)
                check.font = .systemFont(ofSize: 15, weight: .semibold)
                check.alignment = .center
                check.textColor = .controlAccentColor
                documentView.addSubview(check)
            } else {
                let downloadButton = NSButton(title: tr("download.start"), target: self, action: #selector(startModelDownload(_:)))
                downloadButton.tag = entry.id.hashValue
                downloadButton.frame = NSRect(x: 356, y: rowTop - 36, width: 160, height: 24)
                downloadButton.bezelStyle = .rounded
                downloadButton.font = .systemFont(ofSize: 12)
                downloadButton.target = self
                downloadButton.action = #selector(startModelDownload(_:))
                
                // Thin progress bar under the row, visible while downloading.
                let bar = NSProgressIndicator(frame: NSRect(x: 4, y: top + 2, width: 500, height: 6))
                bar.style = .bar
                bar.isIndeterminate = true
                bar.isHidden = true
                
                documentView.addSubview(downloadButton)
                documentView.addSubview(bar)
                
                downloadCancelButtons[entry.id] = downloadButton
                downloadProgressBars[entry.id] = bar
                downloadSizeLabels[entry.id] = sizeLabel
                
                // Reflect the manager's current state, so reopening the
                // window shows running, finished and failed downloads
                // correctly — with the real progress, not a spinning
                // placeholder.
                if let existing = manager.downloadState(for: entry.id) {
                    let gb = 1_073_741_824.0
                    switch existing.state {
                    case .downloading:
                        downloadButton.title = tr("download.cancel")
                        downloadButton.isEnabled = true
                        bar.isHidden = false
                        if existing.totalBytes > 0 {
                            bar.isIndeterminate = false
                            bar.doubleValue = existing.progress * 100
                            sizeLabel.stringValue = String(format: "%.1f / %.1f GB",
                                                           Double(existing.downloadedBytes) / gb,
                                                           Double(existing.totalBytes) / gb)
                        } else {
                            bar.isIndeterminate = true
                            bar.startAnimation(nil)
                        }
                    case .complete:
                        downloadButton.title = tr("download.start")
                        downloadButton.isEnabled = true
                    case .failed:
                        downloadButton.title = tr("download.retry")
                    case .idle:
                        break
                    }
                }
            }
        }
        
        if !installed.isEmpty {
            placeHeader(tr("download.onthismac"))
            for entry in installed {
                placeRow(entry, showCheckmark: true)
            }
            top -= sectionGap
        }
        if !available.isEmpty {
            placeHeader(tr("download.available"))
            for entry in available {
                placeRow(entry, showCheckmark: false)
            }
        }
        
        window.contentView = content
        downloadProgressWindow = window
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    
    @objc func startModelDownload(_ sender: NSButton) {
        guard let manager = downloadManager else { return }

        // Find the entry matching this button. While a download runs the
        // same button acts as its cancel control.
        for entry in modelCatalog.allEntries where sender.tag == entry.id.hashValue {
            if case .downloading = manager.downloadState(for: entry.id)?.state {
                appendDownloadLog("Download abgebrochen: \(entry.id)")
                manager.cancelDownload(for: entry.id)
                return
            }
            manager.startDownload(for: entry)
            return
        }
    }
    
    /// The "..." menu of an installed model: Delete… (like the original app).
    @objc func showModelActionsMenu(_ sender: NSButton) {
        // Existence check only — the menu below works off the modelID; the
        // catalog entry itself is resolved in deleteModelAction.
        guard let modelID = sender.identifier?.rawValue,
              modelCatalog.allEntries.contains(where: { $0.id == modelID }) else { return }
        
        let menu = NSMenu()
        menu.autoenablesItems = false
        let deleteItem = NSMenuItem(title: tr("download.delete"), action: #selector(deleteModelAction(_:)), keyEquivalent: "")
        deleteItem.target = self
        deleteItem.representedObject = modelID
        menu.addItem(deleteItem)
        
        menu.popUp(positioning: nil, at: NSPoint(x: sender.bounds.minX, y: sender.bounds.maxY + 4), in: sender)
    }
    
    /// Removes an installed model from the Hugging Face Hub cache after a
    /// destructive confirmation. The currently configured model is refused:
    /// deleting it would break the next server start.
    @objc func deleteModelAction(_ sender: NSMenuItem) {
        guard let modelID = sender.representedObject as? String,
              let entry = modelCatalog.allEntries.first(where: { $0.id == modelID }) else { return }
        
        // The model Splash is configured to run cannot go away.
        if baseRepo(of: settings.modelID) == baseRepo(of: entry.id) {
            let notice = NSAlert()
            notice.messageText = tr("download.delete.active.title")
            notice.informativeText = tr("download.delete.active", entry.name)
            notice.addButton(withTitle: "OK")
            runClosableAlert(notice)
            return
        }
        
        let confirm = NSAlert()
        confirm.messageText = tr("download.delete.confirm.title")
        confirm.informativeText = tr("download.delete.confirm.detail", entry.name, entry.downloadGB)
        confirm.addButton(withTitle: tr("download.delete"))
        confirm.addButton(withTitle: tr("settings.cancel"))
        confirm.buttons.first?.hasDestructiveAction = true
        guard runClosableAlert(confirm) == .alertFirstButtonReturn else { return }
        
        let repo = baseRepo(of: entry.id)
        let repoFolder = URL(fileURLWithPath: NSHomeDirectory() + "/.cache/huggingface/hub/models--"
                               + repo.replacingOccurrences(of: "/", with: "--"))
        do {
            try FileManager.default.removeItem(at: repoFolder)
            appendDownloadLog("Modell gelöscht: \(entry.id)")
            // The family's DFlash2 draft lives in its own repository; when
            // no other model of the family remains it is dead weight —
            // remove it too. Draft folder names end in -DFlash2, which
            // familyName never maps onto itself, so only real GGUF model
            // folders can keep the draft alive.
            let family = familyName(of: entry.id)
            let hubRoot = URL(fileURLWithPath: NSHomeDirectory() + "/.cache/huggingface/hub")
            let siblings = (try? FileManager.default.contentsOfDirectory(atPath: hubRoot.path)) ?? []
            let othersKeepFamily = siblings.contains { folder in
                guard folder.hasPrefix("models--") else { return false }
                // Leading prefix only — owners like "meta-models" contain
                // "models--" again and would otherwise never match.
                let id = String(folder.dropFirst("models--".count))
                    .replacingOccurrences(of: "--", with: "/")
                return familyName(of: id) == family
            }
            if !othersKeepFamily {
                let draftFolder = hubRoot.appendingPathComponent(draftCacheFolder(for: entry.id), isDirectory: true)
                try? FileManager.default.removeItem(at: draftFolder)
            }
            // Rebuild the window so the model moves to "Zum Herunterladen
            // verfügbar".
            if let manager = downloadManager {
                showDownloadProgressWindow(for: manager)
            }
        } catch {
            let failure = NSAlert()
            failure.messageText = tr("download.delete.failed.title")
            failure.informativeText = error.localizedDescription
            failure.addButton(withTitle: "OK")
            runClosableAlert(failure)
        }
    }
    
    private func showModelDownloadProgress(modelID: String, name: String, downloadGB: Int) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 150),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = tr("settings.download.progress.title")
        window.isReleasedWhenClosed = false
        
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 150))
        
        let label = NSTextField(labelWithString: tr("settings.download.progress.text", name, downloadGB))
        label.frame = NSRect(x: 20, y: 80, width: 380, height: 24)
        label.font = .systemFont(ofSize: 14)
        content.addSubview(label)
        
        let bar = NSProgressIndicator(frame: NSRect(x: 20, y: 40, width: 380, height: 20))
        bar.style = .bar
        bar.isIndeterminate = true
        content.addSubview(bar)
        
        let spinner = NSProgressIndicator(frame: NSRect(x: 366, y: 34, width: 20, height: 20))
        spinner.style = .spinning
        spinner.isIndeterminate = true
        spinner.startAnimation(nil)
        content.addSubview(spinner)
        
        window.contentView = content
        modelDownloadProgressWindow = window
        modelDownloadProgressText = label
        modelDownloadProgressBar = bar
        modelDownloadProgressSpinner = spinner
        modelDownloadProgressModelID = modelID
        
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    
    private func updateDownloadUI(modelID: String, state: DownloadManager.State) {
        switch state {
        case .complete:
            // updateDownloadUI runs per completed file; log the completion
            // once per model, not once per file.
            if downloadLoggedComplete.insert(modelID).inserted {
                appendDownloadLog("Download abgeschlossen: \(modelID)")
            }
            downloadLoggedPercent[modelID] = nil
            downloadProgressBars[modelID]?.isHidden = true
            // The button returns to "Laden": the package may have grown
            // (DFlash2 draft and vision projector are part of every run),
            // and pressing it fetches whatever is missing without
            // re-downloading files that already exist.
            downloadCancelButtons[modelID]?.title = tr("download.start")
            downloadCancelButtons[modelID]?.isEnabled = true
        case .failed(let message):
            appendDownloadLog("Download fehlgeschlagen: \(modelID) — \(message)")
            downloadLoggedPercent[modelID] = nil
            downloadCancelButtons[modelID]?.title = tr("download.retry")
            downloadCancelButtons[modelID]?.isEnabled = true
            downloadProgressBars[modelID]?.isHidden = true
        case .downloading:
            appendDownloadLog("Download gestartet: \(modelID)")
            downloadCancelButtons[modelID]?.title = tr("download.cancel")
            downloadCancelButtons[modelID]?.isEnabled = true
        case .idle:
            downloadCancelButtons[modelID]?.title = tr("download.start")
            downloadCancelButtons[modelID]?.isEnabled = true
            downloadProgressBars[modelID]?.isHidden = true
            // Reset the readout to the model's total size.
            if let entry = modelCatalog.allEntries.first(where: { $0.id == modelID }) {
                downloadSizeLabels[modelID]?.stringValue = "\(entry.downloadGB) GB"
            }
        }
    }
    
    private func updateDownloadProgress(modelID: String, state: DownloadManager.ModelDownloadState) {
        let bar = downloadProgressBars[modelID]
        let sizeLabel = downloadSizeLabels[modelID]
        guard state.state == .downloading else {
            bar?.isHidden = true
            return
        }

        if let bar {
            if state.totalBytes > 0 {
                bar.isIndeterminate = false
                bar.stopAnimation(nil)
                bar.doubleValue = state.progress * 100
            } else {
                bar.isIndeterminate = true
                bar.startAnimation(nil)
            }
            bar.isHidden = false
        }

        if let sizeLabel {
            let gb = 1_073_741_824.0
            let downloaded = Double(state.downloadedBytes) / gb
            let total = Double(state.totalBytes) / gb
            sizeLabel.stringValue = total > 0
                ? String(format: "%.1f / %.1f GB", downloaded, total)
                : String(format: "%.1f GB", downloaded)
        }

        // Log every 10% step, once.
        if state.totalBytes > 0 {
            let percent = Int((state.progress * 100) / 10) * 10
            if percent > 0, percent > (downloadLoggedPercent[modelID] ?? 0) {
                downloadLoggedPercent[modelID] = percent
                appendDownloadLog(String(format: "Download \(modelID): %d%% (%.1f / %.1f GB)", percent, Double(state.downloadedBytes) / 1_073_741_824.0, Double(state.totalBytes) / 1_073_741_824.0))
            }
        }
    }

    /// Kills the running splash instance before the app exits so its model
    /// memory is released. Without a running instance the app simply closes.
    /// The dot turns orange while the SIGTERM is delivered, and the app exits
    /// afterwards whether or not the process actually stopped in time — a
    /// failed kill (for example the process died in the meantime) must not
    /// keep the app alive.
    /// In external-agent (read-only) mode that SIGTERM reaches someone else's
    /// LaunchAgent: a KeepAlive agent respawns the server right away and
    /// reloads the model, cutting off in-flight requests — so SplashBar asks
    /// first (issue #31). Cancel is the default; in standard mode nothing
    /// changes: quitting stops the own agent's server as before.
    @objc func quit() {
        if settings.agentReadOnly, servicePID(target) != nil {
            let alert = NSAlert()
            alert.messageText = tr("quit.readonly.title")
            alert.informativeText = tr("quit.readonly.detail")
            alert.addButton(withTitle: tr("settings.cancel"))
            alert.addButton(withTitle: tr("quit.readonly.confirm"))
            // The window's close button cancels like the first button.
            let response = runClosableAlert(alert, closeAs: .alertFirstButtonReturn)
            guard response == .alertSecondButtonReturn else { return }
        }
        isQuitting = true
        startItem.isEnabled = false
        stopItem.isEnabled = false
        restartItem.isEnabled = false
        versionItem.isEnabled = false

        let serviceTarget = target
        DispatchQueue.global(qos: .userInitiated).async {
            // A loaded agent without a process (for example after Stop) has
            // nothing to kill; `launchctl kill` would just fail for it.
            if self.servicePID(serviceTarget) != nil {
                DispatchQueue.main.async {
                    self.setDot(.systemOrange)
                }
                let stopped = runCommand("/bin/launchctl", ["kill", "SIGTERM", serviceTarget])
                if stopped.status == 0 {
                    _ = self.waitForServiceToStop(serviceTarget)
                }
            }
            // Exit anyway, even when the SIGTERM failed or the instance is
            // still alive after the timeout.
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        }
    }
}

let app = NSApplication.shared

// Headless CLI mode (used by the macOS 27 self-test and by the user):
//   splashbar-cli --self-test      snapshot + mount + delete the test volume
//   splashbar-cli --snapshot       create one snapshot now
//   splashbar-cli --status         known-good anchor, last backup, service state
//   splashbar-cli --restore-dry    mount the anchor, rsync all paths to a
//                                  temp dir (no services stopped, nothing touched)
//   splashbar-cli --restore        REAL restore from the anchor: stops
//                                  gateway + Splash, restores all paths,
//                                  restarts, health-checks (run from a shell
//                                  OUTSIDE the gateway — the gateway stops
//                                  mid-restore and comes back after)
//   splashbar-cli --restore-path <path>
//                                  restore ONE folder/app from the anchor
//                                  (or newest snapshot); services only stop
//                                  when the path touches protected state
//   splashbar-cli --bundle-test    functional check of the bundled standard:
//                                  resolves the executable the way the app
//                                  does, verifies wrapper + markers and runs
//                                  the bundle's interpreter
if CommandLine.arguments.contains("--check-update") {
    // Headless one-shot of the auto-update check: prints what the daily
    // timer would decide. A legitimate "up to date" is not an error.
    let settings = SplashBarSettings(readAPIKey: false)
    let pending = UserDefaults.standard.string(forKey: kPendingUpdateVersion)
    print("selected=\(settings.selectedVersion) autoUpdate=\(settings.autoUpdateSplash) readOnly=\(settings.agentReadOnly) pending=\(pending ?? "-")")
    if settings.agentReadOnly {
        print("SKIP: external-agent read-only mode")
    } else if !settings.autoUpdateSplash {
        print("SKIP: auto-update disabled in settings")
    } else if settings.selectedVersion == SplashBarSettings.globalVersion,
              globalSplashExecutablePath() != nil {
        print("SKIP: global version (user-managed)")
    } else {
        let releases = availableSplashReleases()
        guard let latest = releases.first else {
            print("CHECK_UPDATE_ERROR: no releases fetched (offline or GitHub unreachable)")
            exit(1)
        }
        let current = settings.selectedVersion == SplashBarSettings.globalVersion
            ? "0.0" : settings.selectedVersion
        if versionIsNewer(latest.version, than: current) {
            print("UPDATE_AVAILABLE latest=\(latest.version) alreadyDownloaded=\(localVersionIsComplete(latest.version))")
        } else {
            print("UP_TO_DATE latest=\(latest.version)")
        }
    }
    exit(0)
}
if CommandLine.arguments.contains("--self-test") ||
   CommandLine.arguments.contains("--snapshot") ||
   CommandLine.arguments.contains("--status") ||
   CommandLine.arguments.contains("--restore") ||
   CommandLine.arguments.contains("--restore-dry") ||
   CommandLine.arguments.contains("--restore-path") ||
   CommandLine.arguments.contains("--export-state") ||
   CommandLine.arguments.contains("--bundle-test") {
    let manager = BackupManager.shared
    manager.configure(serverURL: SplashBarSettings.defaultServerURL)
    if CommandLine.arguments.contains("--self-test") {
        let passed = manager.enable()
        if passed {
            print("SELF_TEST_OK")
        } else {
            // The reason matters: mount_denied = Full Disk Access missing
            // (fix via System Settings, then re-run), not a volume problem.
            print("SELF_TEST_FAILED \(manager.lastSelfTestFailure?.rawValue ?? "unknown")")
        }
    } else if CommandLine.arguments.contains("--snapshot") {
        // manualSnapshot completes on the main queue — spin the run loop
        // until the entry arrives (the app loop never starts in CLI mode).
        var entry: SnapshotEntry?
        var healthy = false
        manager.manualSnapshot { e, h in entry = e; healthy = h }
        let deadline = Date().addingTimeInterval(180)
        while entry == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        if let entry {
            print("SNAPSHOT_OK \(entry.name)")
            print(healthy ? "HEALTH=ok" : "HEALTH=unhealthy (anchor not set)")
        } else {
            print("SNAPSHOT_FAILED")
        }
    } else if CommandLine.arguments.contains("--restore") {
        // Real restore from the anchor. The gateway (and with it any agent
        // hosted by it) is stopped mid-restore and started again afterwards.
        let entry = manager.lastKnownGoodEntry
        if let entry {
            var outcome: BackupOutcome?
            manager.restore(from: entry, dryRun: false, progress: { line in
                print("restore: \(line)")
            }) {
                outcome = $0
            }
            let deadline = Date().addingTimeInterval(1800)
            while outcome == nil && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            }
            if let outcome {
                print(outcome.ok
                      ? "RESTORE_OK [\(entry.name)] \(outcome.detail)"
                      : "RESTORE_FAILED \(outcome.detail)")
            }
        } else {
            print("RESTORE_NO_ANCHOR")
        }
    } else if CommandLine.arguments.contains("--restore-dry") {
        // Dry run of the whole restore chain against the anchor: mount,
        // rsync every protected path into a temp dir, unmount. No services
        // are stopped, no live files are touched.
        let entry = manager.lastKnownGoodEntry ?? manager.listSnapshots().first
        if let entry {
            var outcome: BackupOutcome?
            manager.restore(from: entry, dryRun: true, progress: { _ in }) {
                outcome = $0
            }
            let deadline = Date().addingTimeInterval(1800)
            while outcome == nil && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            }
            if let outcome {
                print(outcome.ok
                      ? "RESTORE_DRY_OK [\(entry.name)] \(outcome.detail)"
                      : "RESTORE_DRY_FAILED \(outcome.detail)")
            }
        } else {
            print("RESTORE_DRY_NO_SNAPSHOT")
        }
    } else if CommandLine.arguments.contains("--restore-path") {
        // Restore ONE folder/app from the anchor (or the newest snapshot):
        //   splashbar-cli --restore-path <path>
        // Safe to run from any shell: services are only stopped when the
        // path touches protected state (a plain app/Homebrew folder does
        // not).
        guard let idx = CommandLine.arguments.firstIndex(of: "--restore-path"),
              idx + 1 < CommandLine.arguments.count else {
            print("RESTORE_PATH_USAGE: --restore-path <path>")
            exit(1)
        }
        guard let livePath = BackupManager.normalizedRestorePath(CommandLine.arguments[idx + 1]) else {
            print("RESTORE_PATH_INVALID \(CommandLine.arguments[idx + 1])")
            exit(1)
        }
        guard let entry = manager.lastKnownGoodEntry ?? manager.listSnapshots().first else {
            print("RESTORE_PATH_NO_SNAPSHOT")
            exit(1)
        }
        var outcome: BackupOutcome?
        manager.restorePath(from: entry, at: livePath, progress: { line in
            print("restore-path: \(line)")
        }) {
            outcome = $0
        }
        let deadline = Date().addingTimeInterval(1800)
        while outcome == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        }
        if let outcome {
            print(outcome.ok
                  ? "RESTORE_PATH_OK [\(entry.name)] \(livePath)"
                  : "RESTORE_PATH_FAILED \(outcome.detail)")
        } else {
            print("RESTORE_PATH_TIMEOUT")
        }
    } else if CommandLine.arguments.contains("--export-state") {
        // Emergency export of the protected state (no model cache) — the
        // headless equivalent of the app's "Sichern (nur Zustand)".
        let dest = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("SplashBar-Backups")
            .appendingPathComponent("state-\(Int(Date().timeIntervalSince1970)).tar")
        try? FileManager.default.createDirectory(
            at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        var outcome: BackupOutcome?
        manager.export(includeModels: false, to: dest,
                       progress: { _ in }) { outcome = $0 }
        let deadline = Date().addingTimeInterval(1800)
        while outcome == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        }
        if let outcome {
            print(outcome.ok ? "EXPORT_OK \(dest.path)" : "EXPORT_FAILED \(outcome.detail)")
        }
    } else if CommandLine.arguments.contains("--bundle-test") {
        // Functional check of the bundled standard version: resolve the
        // executable exactly the way the app does, verify markers + wrapper,
        // run the bundle's interpreter. Touches nothing under ~/.splashbar.
        guard let version = bundledSplashVersions().first,
              let resolved = splashExecutablePath(forVersion: version) else {
            print("BUNDLE_TEST_NO_BUNDLE")
            exit(0)
        }
        let dir = URL(fileURLWithPath: resolved).deletingLastPathComponent()
        let markersOK = versionMarkersPresent(in: dir)
        let wrapperOK = FileManager.default.isExecutableFile(atPath: resolved)
        let python = runCommand(
            dir.appendingPathComponent("python/bin/python3").path, ["--version"])
        let detail = python.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if markersOK, wrapperOK, python.status == 0 {
            print("BUNDLE_TEST_OK \(version) resolved=\(resolved) (\(detail))")
        } else {
            print("BUNDLE_TEST_FAILED markers=\(markersOK) wrapper=\(wrapperOK) python=\(python.status):\(detail)")
        }
    } else {
        let health = manager.healthCheck()
        let anchor = manager.lastKnownGoodEntry?.name ?? "-"
        let last = manager.lastBackupDate.map {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH:mm"
            return formatter.string(from: $0)
        } ?? "-"
        print("known-good: \(anchor)")
        print("last backup: \(last)")
        print("gateway: \(health.gateway ? "running" : "stalled")")
        print("splash: \(health.splash ? "ok" : "stalled")")
    }
    exit(0)
}

let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
