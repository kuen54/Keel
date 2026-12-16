import Testing
@testable import KeelCore

struct KeelLocatorTests {
    let home = "/Users/demo"

    @Test func separateStorage() {
        let support = home + "/Library/Application Support/"
        let cache = home + "/Library/Caches/Keel"
        #expect(KeelLocator.appName == "Keel")
        #expect(KeelLocator.bundleIdentifier == "com.kuen54.Keel")
        #expect(KeelLocator.appSupportDir(home: home) == support + "Keel")
        #expect(KeelLocator.archiveDir(home: home) == support + "Keel/archive")
        #expect(KeelLocator.cacheDir(home: home) == cache)
        #expect(KeelLocator.externalScanCachePath(home: home) == cache + "/external-scan-cache-v1.bin")
        #expect(KeelLocator.legacyAGYMonitorDefaultsDomain == "com.kuen54.AGYMonitor")
        #expect(KeelLocator.legacyAGYMonitorAppSupportDir(home: home) == support + "AGYMonitor")
        #expect(KeelLocator.legacyAGYMonitorArchiveDir(home: home) == support + "AGYMonitor/archive")
        #expect(AGYLocator.bundleIdentifier == KeelLocator.bundleIdentifier)
        #expect(AGYLocator.archiveDir(home: home) == KeelLocator.archiveDir(home: home))
    }

    @Test func syncPaths() {
        let root = home + "/Library/Mobile Documents/com~apple~CloudDocs/Keel"
        #expect(KeelLocator.syncRoot(for: .iCloudDrive, home: home) == root)
        #expect(KeelLocator.syncRoot(for: .customFolder(path: "~/Shared"), home: home) == home + "/Shared")
        #expect(KeelLocator.syncIdentityPath(home: home) == home + "/Library/Application Support/Keel/sync-identity.json")
        #expect(KeelLocator.syncDevicesDir(root: root) == root + "/devices")
        #expect(KeelLocator.syncDeviceDir(root: root, deviceId: "a") == root + "/devices/a")
        #expect(KeelLocator.syncDeviceMetaPath(root: root, deviceId: "a") == root + "/devices/a/device.json")
        #expect(KeelLocator.syncDeviceShardPath(root: root, deviceId: "a", yearMonth: "2026-12") == root + "/devices/a/2026-12.json")
        #expect(KeelLocator.syncDeviceShardPath(root: root, deviceId: "a", yearMonth: "2026-13") == nil)
        #expect(KeelLocator.icloudPlaceholderUnderlyingName(".2026-12.json.icloud") == "2026-12.json")
        #expect(KeelLocator.syncShardMonthKey(fromFilename: "2026-12.json") == "2026-12")
        #expect(KeelLocator.syncShardMonthKey(fromFilename: "device.json") == nil)
        for bad in ["", ".", "a..b", "a/b", "a\\b", "a ", "a\u{80}"] {
            #expect(!KeelLocator.isSafeDeviceId(bad))
            #expect(KeelLocator.syncDeviceDir(root: root, deviceId: bad) == nil)
            #expect(KeelLocator.icloudPlaceholderUnderlyingName("." + bad + ".icloud") == nil)
        }
    }

    @Test func discovery() {
        let roots = KeelLocator.localDiscoveryRootPaths(home: home)
        #expect(roots.map(\.source) == [.antigravity, .codex, .claudeCode])
        #expect(roots.map(\.path) == [home + "/.gemini", home + "/.codex", home + "/.claude"])
        let custom = KeelLocator.localDiscoveryRootPaths(home: home, envCodexHome: "/cdx", envClaudeConfigDir: "/cc")
        #expect(custom.map(\.path) == [home + "/.gemini", "/cdx", "/cc"])
    }
}
