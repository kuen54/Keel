import Foundation

public extension KeelLocator {
    static let bundleIdentifier = "com.kuen54.Keel"
    static let legacyAGYMonitorAppName = "AGYMonitor"
    static let legacyAGYMonitorDefaultsDomain = "com.kuen54.AGYMonitor"
    static let syncIdentityFileName = "sync-identity.json"
    static let syncDevicesDirName = "devices"
    static let syncDeviceMetaFileName = "device.json"

    static func appSupportDir(home: String) -> String { join(home, "Library", "Application Support", appName) }
    static func archiveDir(home: String) -> String { join(appSupportDir(home: home), "archive") }
    static func externalScanCachePath(home: String) -> String { join(cacheDir(home: home), "external-scan-cache-v1.bin") }

    // MARK: - Multi-Device Cloud Sync Paths & Placeholder Helpers

    static func isSafeDeviceId(_ id: String) -> Bool {
        guard !id.isEmpty,
              CoreKit.trim(id) == id,
              !id.hasPrefix("."),
              !id.contains(".."),
              !id.contains("/"),
              !id.contains("\\"),
              !id.contains("\0") else { return false }
        return id.unicodeScalars.allSatisfy { s in
            s.value >= 0x20 && s.value != 0x7F && !(s.value >= 0x80 && s.value <= 0x9F)
        }
    }

    static func syncIdentityPath(home: String) -> String {
        join(appSupportDir(home: home), syncIdentityFileName)
    }

    static func defaultICloudDriveSyncDir(home: String) -> String {
        join(home, "Library", "Mobile Documents", "com~apple~CloudDocs", appName)
    }

    static func syncDevicesDir(root: String) -> String {
        join(root, syncDevicesDirName)
    }

    static func syncDeviceDir(root: String, deviceId: String) -> String? {
        guard let cleanRoot = CoreKit.nonEmpty(root), isSafeDeviceId(deviceId) else { return nil }
        return join(syncDevicesDir(root: cleanRoot), deviceId)
    }

    static func syncDeviceMetaPath(root: String, deviceId: String) -> String? {
        syncDeviceDir(root: root, deviceId: deviceId).map { join($0, syncDeviceMetaFileName) }
    }

    static func syncDeviceShardPath(root: String, deviceId: String, yearMonth: String) -> String? {
        guard AppDate.isValidMonthKey(yearMonth),
              let dir = syncDeviceDir(root: root, deviceId: deviceId) else { return nil }
        return join(dir, "\(yearMonth).json")
    }

    /// Maps a macOS iCloud Drive evicted placeholder filename (e.g. `.2026-12.json.icloud`, `.device.json.icloud`)
    /// to its underlying synced filename (`2026-12.json`, `device.json`). Returns `nil` for non-placeholders or unsafe names.
    static func icloudPlaceholderUnderlyingName(_ filename: String) -> String? {
        guard filename.hasPrefix("."),
              filename.hasSuffix(".icloud"),
              !filename.contains("/"),
              !filename.contains("\\") else { return nil }
        let suffixLen = 7 // ".icloud".count
        guard filename.count > 1 + suffixLen else { return nil }
        let start = filename.index(after: filename.startIndex)
        let end = filename.index(filename.endIndex, offsetBy: -suffixLen)
        let underlying = String(filename[start..<end])
        guard isSafeDeviceId(underlying) else { return nil }
        return underlying
    }

    /// Extracts a valid `YYYY-MM` month key from a shard filename (`"2026-12.json"` -> `"2026-12"`).
    static func syncShardMonthKey(fromFilename filename: String) -> String? {
        guard filename.hasSuffix(".json"), !filename.contains("/"), !filename.contains("\\") else { return nil }
        let monthKey = String(filename.dropLast(5))
        return AppDate.isValidMonthKey(monthKey) ? monthKey : nil
    }

    static func agentRootDir(
        home: String, source: AgentSource, envCodexHome: String? = nil, envClaudeConfigDir: String? = nil
    ) -> String {
        switch source {
        case .antigravity: AGYLocator.geminiRoot(home: home)
        case .codex: AGYLocator.codexRoot(home: home, envCodexHome: envCodexHome)
        case .claudeCode: AGYLocator.claudeRoot(home: home, envConfigDir: envClaudeConfigDir)
        }
    }

    static func localDiscoveryRootPaths(
        home: String, envCodexHome: String? = nil, envClaudeConfigDir: String? = nil
    ) -> [(source: AgentSource, path: String)] {
        AgentSource.allCases.map { source in
            (source, agentRootDir(home: home, source: source, envCodexHome: envCodexHome,
                                  envClaudeConfigDir: envClaudeConfigDir))
        }
    }

    // Read-only inputs for the optional one-time import.
    static func legacyAGYMonitorAppSupportDir(home: String) -> String {
        join(home, "Library", "Application Support", legacyAGYMonitorAppName)
    }

    static func legacyAGYMonitorArchiveDir(home: String) -> String {
        join(legacyAGYMonitorAppSupportDir(home: home), "archive")
    }
}

// Compatibility for app callers pending Phase 3.
public extension AGYLocator {
    static let bundleIdentifier = KeelLocator.bundleIdentifier
    static let syncIdentityFileName = KeelLocator.syncIdentityFileName
    static let syncDevicesDirName = KeelLocator.syncDevicesDirName
    static let syncDeviceMetaFileName = KeelLocator.syncDeviceMetaFileName

    static func appSupportDir(home: String) -> String {
        KeelLocator.appSupportDir(home: home)
    }

    static func archiveDir(home: String) -> String {
        KeelLocator.archiveDir(home: home)
    }

    static func externalScanCachePath(home: String) -> String {
        KeelLocator.externalScanCachePath(home: home)
    }

    static func isSafeDeviceId(_ id: String) -> Bool {
        KeelLocator.isSafeDeviceId(id)
    }

    static func syncIdentityPath(home: String) -> String {
        KeelLocator.syncIdentityPath(home: home)
    }

    static func defaultICloudDriveSyncDir(home: String) -> String {
        KeelLocator.defaultICloudDriveSyncDir(home: home)
    }

    static func syncDevicesDir(root: String) -> String {
        KeelLocator.syncDevicesDir(root: root)
    }

    static func syncDeviceDir(root: String, deviceId: String) -> String? {
        KeelLocator.syncDeviceDir(root: root, deviceId: deviceId)
    }

    static func syncDeviceMetaPath(root: String, deviceId: String) -> String? {
        KeelLocator.syncDeviceMetaPath(root: root, deviceId: deviceId)
    }

    static func syncDeviceShardPath(root: String, deviceId: String, yearMonth: String) -> String? {
        KeelLocator.syncDeviceShardPath(root: root, deviceId: deviceId, yearMonth: yearMonth)
    }

    static func icloudPlaceholderUnderlyingName(_ filename: String) -> String? {
        KeelLocator.icloudPlaceholderUnderlyingName(filename)
    }

    static func syncShardMonthKey(fromFilename filename: String) -> String? {
        KeelLocator.syncShardMonthKey(fromFilename: filename)
    }
}
