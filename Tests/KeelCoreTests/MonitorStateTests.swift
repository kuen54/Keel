import Darwin
import Foundation
import Testing
@testable import KeelCore

@Suite("Core_MonitorState")
struct MonitorStateTests {

    @Test("User executables always get a new path, including node execve into a Claude installation")
    func procExecSameBasename() {
        func node(_ path: String, at uptime: Double) -> (command: String, entry: ProcExecCacheEntry?) {
            ProcExecCacheEntry.resolve(startSec: 42, startUsec: 9, name: "node", comm: "node",
                                       verifiedPath: path, uptime: uptime)
        }
        let initial = node("/usr/local/bin/node", at: 100)
        #expect(initial.entry == nil)
        #expect(!SessionLogic.isClaudeProcess(comm: initial.command))
        let hit = initial.entry?.matches(startSec: 42, startUsec: 9, name: "node".utf8,
                                         comm: "node".utf8, uptime: 101) == true
        let next = hit ? initial : node("/opt/claude-code/bin/node", at: 101)
        #expect(next.entry == nil)
        #expect(SessionLogic.isClaudeProcess(comm: next.command))
    }

    @Test("Executable cache admits only verified system paths and never slides its monotonic TTL")
    func procExecCacheIdentity() throws {
        func entry(_ path: String?, start: UInt64 = 42) -> ProcExecCacheEntry? {
            ProcExecCacheEntry.resolve(startSec: start, startUsec: 9, name: "worker", comm: "work",
                                       verifiedPath: path, uptime: 100).entry
        }
        #expect(entry(nil) == nil)
        #expect(entry("") == nil)
        for path in ["/bin/worker", "/usr/bin/env", "/usr/local/bin/node", "/opt/bin/worker",
                     "/Applications/App.app/Contents/MacOS/worker", "/Users/dev/worker", "/usr/libexec/xpcproxy",
                     "/System/LibraryExtra/worker", "/System/Applications2/worker", "/usr/libexec-old/worker",
                     "/System/Library/../../usr/local/bin/worker", "/usr/libexec//xpcproxy", "/usr/libexec/./xpcproxy"] {
            #expect(entry(path) == nil)
        }
        #expect(entry("/usr/libexec/trustd", start: 0) == nil)
        #expect(entry("/System/Library/CoreServices/worker") != nil)
        #expect(entry("/System/Applications/Utilities/Example.app/Contents/MacOS/worker") != nil)
        let cached = try #require(entry("/usr/libexec/trustd"))
        func hit(_ now: Double, sec: UInt64 = 42, usec: UInt64 = 9,
                 name: String = "worker", comm: String = "work") -> Bool {
            cached.matches(startSec: sec, startUsec: usec, name: name.utf8, comm: comm.utf8, uptime: now)
        }
        #expect(hit(100))
        #expect(hit(124.999, name: "worker\0padding", comm: "work\0x"))
        #expect(!hit(125))
        #expect(!hit(99))
        #expect(!hit(101, sec: 43))
        #expect(!hit(101, usec: 10))
        #expect(!hit(101, name: "Codex"))
        #expect(!hit(101, comm: "agy"))
        #expect(!hit(101, name: "Worker"))
        #expect(!hit(101, comm: "worker"))
    }

    @Test("Transient Claude path failure recovers and same-name execve crosses the Codex app boundary immediately")
    func procExecPathSensitive() {
        func resolve(_ name: String, _ comm: String, _ path: String?) -> (command: String, entry: ProcExecCacheEntry?) {
            ProcExecCacheEntry.resolve(startSec: 42, startUsec: 7, name: name, comm: comm, verifiedPath: path, uptime: 10)
        }
        let version = "2.1.83"
        let native = "/local/claude/versions/2.1.83"
        let failed = resolve(version, "short", nil)
        #expect(failed.command == version && failed.entry == nil)
        #expect(!SessionLogic.isClaudeProcess(comm: failed.command))
        #expect(SessionLogic.isClaudeProcess(comm: resolve(version, "short", native).command))
        #expect(resolve("", "short", nil).command == "short")
        let launcher = "/bin/Codex"
        let desktop = "/Applications/Codex.app/Contents/MacOS/Codex"
        let before = resolve("Codex", "Codex", launcher)
        let after = resolve("Codex", "Codex", desktop)
        #expect(SessionLogic.isCodexProcess(comm: before.command))
        #expect(!SessionLogic.isCodexProcess(comm: after.command))
        #expect(before.entry == nil && after.entry == nil)
        for name in ["agy", "CODEX", "codex-aarch64-ap", "claude-code", "Antigravity IDE", "ChatGPT", version, "v2.1.83"] {
            #expect(resolve(name, "worker", "/usr/libexec/worker").entry == nil)
            #expect(resolve("worker", name, "/usr/libexec/worker").entry == nil)
        }
        for path in [native, launcher, desktop, "/bin/agy", "/Antigravity IDE.app/Contents/MacOS/helper",
                     "/ChatGPT.app/Contents/MacOS/helper", "/claude-code/bin/helper", "/Claude.app/helper",
                     "/System/Applications/Codex.app/Contents/MacOS/helper", "/System/Library/claude-code/bin/node",
                     "/usr/libexec/2.1.83", "/usr/libexec/agy"] {
            #expect(resolve("worker", "worker", path).entry == nil)
        }
    }

    private typealias Cache = DelegationDirectoryCache
    private let directory = Cache.Stamp(inode: 5, size: 100, mtime: 1)
    private let file = "job.json"
    private let running = Data(#"{"jobId":"job","state":"running"}"#.utf8)
    private let done = Data(#"{"jobId":"job","state":"done"   }"#.utf8)

    @Test("Listed manifests survive stat, empty file, truncated read and data failures on cold and warm scans")
    func transientManifestEvidence() {
        let stamp = Cache.Stamp(inode: 20, size: Int64(running.count), mtime: 50)
        let empty = Cache.Stamp(inode: 20, size: 0, mtime: 50)
        let failures: [(Cache.Stamp?, Data?)] = [
            (nil, nil), (empty, Data()), (stamp, nil), (stamp, Data(running.dropLast())), (stamp, running + Data([32]))
        ]
        let good = Cache.File.observed(name: file, dirPath: "/jobs", stamp: stamp, data: running)
        #expect(good.record?.state == .running)
        #expect(good.record?.manifestDir == "/jobs")
        for (badStamp, data) in failures {
            var cache: Cache?
            let failed = Cache.File.observed(name: file, dirPath: "/jobs", stamp: badStamp, data: data)
            #expect(failed == .unreadableTransient)
            let cold = Cache.begin(&cache, dirPath: "/jobs", directory: directory, now: 100, listing: [file: stamp.inode])
            #expect(cold == [file])
            cache?.finish([file: failed], now: 100)
            for now in [101.0, 103.0] {
                #expect(cache?.files[file] == .unreadableTransient)
                #expect(cache?.latestRecords.isEmpty == true)
                #expect(cache?.recheckFilenames == [file])
                let targets = Cache.begin(&cache, dirPath: "/jobs", directory: directory, now: now, listing: nil)
                #expect(targets == [file])
                #expect(cache?.needsObservation(name: file, stamp: stamp) == true)
                cache?.finish([file: good], now: now)
                #expect(cache?.latestRecords.first?.state == .running)
                #expect(cache?.needsObservation(name: file, stamp: stamp) == false)
                if now == 101 {
                    let warm = Cache.begin(&cache, dirPath: "/jobs", directory: directory, now: 102, listing: nil)
                    #expect(warm == [file])
                    let changed = badStamp == stamp ? Cache.Stamp(inode: 21, size: stamp.size, mtime: 50) : badStamp
                    #expect(cache?.needsObservation(name: file, stamp: changed) == true)
                    cache?.finish([file: .observed(name: file, dirPath: "/jobs", stamp: changed, data: data)], now: 102)
                }
            }
        }
    }

    @Test("512 KiB is inclusive. Oversized observations evict commands, skip unchanged reads and recover")
    func manifestLimitAndRecovery() throws {
        let limit: Int64 = 512 * 1024
        #expect(Cache.maxManifestBytes == limit)
        let exact = Cache.Stamp(device: 1, inode: 20, size: limit, mtime: 50)
        let over = Cache.Stamp(device: 1, inode: 20, size: limit + 1, mtime: 50)
        #expect(exact.readableSize && !exact.isOversized)
        #expect(over.isOversized && !over.readableSize)
        let data = running + Data(repeating: 32, count: Int(limit) - running.count)
        let good = Cache.File.observed(name: file, dirPath: "/jobs", stamp: exact, data: data)
        let record = try #require(good.record)
        #expect(good == .verified(exact, record))
        #expect(record.jobId == "job" && record.state == .running)
        let oversized = Cache.File.observed(name: file, dirPath: "/jobs", stamp: over, data: nil)
        #expect(oversized == .oversized(over))
        #expect(oversized != .parseFailed(over) && oversized != .unreadableTransient)
        #expect(oversized.stamp == over && oversized.record == nil)
        #expect(Cache.File.observed(name: file, dirPath: "/jobs", stamp: over, data: data + Data([32])) == oversized)

        var cache: Cache?
        _ = Cache.begin(&cache, dirPath: "/jobs", directory: directory, now: 100, listing: [file: exact.inode])
        #expect(cache?.needsObservation(name: file, stamp: over) == true)
        cache?.finish([file: good], now: 100)
        #expect(cache?.latestRecords == [record])
        #expect(cache?.needsObservation(name: file, stamp: over) == true)
        cache?.finish([file: oversized], now: 101)
        #expect(cache?.latestRecords.isEmpty == true)
        #expect(cache?.recheckFilenames == [file])
        let next = Cache.begin(&cache, dirPath: "/jobs", directory: directory, now: 102, listing: nil)
        #expect(next == [file])
        #expect(cache?.needsObservation(name: file, stamp: over) == false)
        for replacement in [
            Cache.Stamp(device: 2, inode: 20, size: limit + 1, mtime: 50),
            Cache.Stamp(device: 1, inode: 21, size: limit + 1, mtime: 50),
            Cache.Stamp(device: 1, inode: 20, size: limit + 2, mtime: 50),
            Cache.Stamp(device: 1, inode: 20, size: limit + 1, mtime: 50.000000001)
        ] {
            #expect(cache?.needsObservation(name: file, stamp: replacement) == true)
        }
        #expect(cache?.needsObservation(name: file, stamp: exact) == true)
        cache?.finish([file: good], now: 103)
        #expect(cache?.latestRecords == [record])

        let malformed = Cache.Stamp(device: 1, inode: 21, size: 1, mtime: 51)
        let failed = Cache.File.observed(name: file, dirPath: "/jobs", stamp: malformed, data: Data([123]))
        #expect(failed == .parseFailed(malformed))
        cache?.finish([file: failed], now: 104)
        #expect(cache?.latestRecords.isEmpty == true)
        #expect(cache?.needsObservation(name: file, stamp: over) == true)
        cache?.finish([file: oversized], now: 105)
        let replaced = Cache.Stamp(device: 2, inode: 22, size: Int64(done.count), mtime: 52)
        #expect(cache?.needsObservation(name: file, stamp: replaced) == true)
        cache?.finish([file: .observed(name: file, dirPath: "/jobs", stamp: replaced, data: done)], now: 106)
        #expect(cache?.latestRecords.map(\.state) == [.done])
        #expect(cache?.files[file]?.stamp == replaced)
    }

    @Test("Missing files, symlinks and FIFOs have no regular stamp. Empty files also invalidate previous observations")
    func manifestRejectedReplacement() {
        let valid = Cache.Stamp(inode: 20, size: Int64(running.count), mtime: 50)
        let good = Cache.File.observed(name: file, dirPath: "/jobs", stamp: valid, data: running)
        let over = Cache.Stamp(inode: 21, size: Cache.maxManifestBytes + 1, mtime: 51)
        let empty = Cache.Stamp(inode: 22, size: 0, mtime: 52)
        for prior in [good, .oversized(over)] {
            for rejected in [nil, empty] {
                var cache: Cache?
                _ = Cache.begin(&cache, dirPath: "/jobs", directory: directory, now: 100, listing: [file: 20])
                cache?.finish([file: prior], now: 100)
                #expect(cache?.needsObservation(name: file, stamp: rejected) == true)
                let failed = Cache.File.observed(name: file, dirPath: "/jobs", stamp: rejected, data: nil)
                cache?.finish([file: failed], now: 101)
                #expect(cache?.files[file] == .unreadableTransient)
                #expect(cache?.latestRecords.isEmpty == true)
                #expect(cache?.recheckFilenames == [file])
                #expect(cache?.needsObservation(name: file, stamp: rejected) == false)
                #expect(cache?.needsObservation(name: file, stamp: valid) == true)
                cache?.finish([file: good], now: 102)
                #expect(cache?.latestRecords.map(\.state) == [.running])
            }
        }
    }

    @Test("Device changes invalidate matching file inodes and reset the entire directory snapshot")
    func manifestDeviceIdentity() {
        let first = Cache.Stamp(inode: 20, size: Int64(running.count), mtime: 50)
        let second = Cache.Stamp(device: 2, inode: first.inode, size: first.size, mtime: first.mtime)
        for moved in [Cache.Stamp(device: 2, inode: directory.inode, size: directory.size, mtime: directory.mtime),
                      Cache.Stamp(inode: 6, size: directory.size, mtime: directory.mtime)] {
            var cache: Cache?
            _ = Cache.begin(&cache, dirPath: "/jobs", directory: directory, now: 100, listing: [file: first.inode])
            cache?.finish([file: .observed(name: file, dirPath: "/jobs", stamp: first, data: running)], now: 100)
            #expect(cache?.needsObservation(name: file, stamp: second) == true)
            cache?.finish([file: .observed(name: file, dirPath: "/jobs", stamp: second, data: done)], now: 101)
            #expect(cache?.latestRecords.map(\.state) == [.done])
            #expect(cache?.audit(dirPath: "/jobs", directory: moved, now: 102) == .full)
            let targets = Cache.begin(&cache, dirPath: "/jobs", directory: moved, now: 102, listing: [file: second.inode])
            #expect(targets == [file])
            #expect(cache?.latestRecords.isEmpty == true)
            #expect(cache?.needsObservation(name: file, stamp: second) == true)
        }
    }

    @Test("Darwin allows system parent symlinks for manifests but never a linked directory target")
    func pinnedDirectorySymlinks() throws {
        let root = "/tmp/keel-pin-\(UUID().uuidString)"
        let directory = root + "/delegations"
        let link = root + "/linked"
        let files = FileManager.default
        try files.createDirectory(atPath: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(atPath: root) }
        try files.createDirectory(atPath: directory, withIntermediateDirectories: false)
        try files.createSymbolicLink(atPath: link, withDestinationPath: directory)
        let canonical = try #require(realpath(directory, nil))
        defer { Darwin.free(canonical) }
        let real = String(cString: canonical)
        #expect(real.hasPrefix("/private/tmp/"))
        #expect(PinnedDirectoryPath.normalized("///") == "/")
        #expect(PinnedDirectoryPath.normalized(directory + "///") == directory)

        func openError(_ path: String, noFollowAny: Bool = false) -> Int32 {
            let flags = O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_DIRECTORY | (noFollowAny ? O_NOFOLLOW_ANY : O_NOFOLLOW)
            let directory = PinnedDirectoryPath.normalized(path)
            let fd = Darwin.open(directory, flags)
            guard fd >= 0 else {
                let error = errno
                guard !noFollowAny, error == ENOTDIR else { return error }
                var leaf = Darwin.stat()
                let linked = Darwin.lstat(directory, &leaf) == 0 && leaf.st_mode & S_IFMT == S_IFLNK
                return PinnedDirectoryPath.openError(error, isSymlink: linked)
            }
            Darwin.close(fd)
            return 0
        }
        let file = root + "/regular"
        try Data([1]).write(to: URL(fileURLWithPath: file))
        #expect(openError(file) == ENOTDIR)
        #expect(openError(directory) == 0)
        #expect(openError(link) == ELOOP)
        #expect(openError(link + "/") == ELOOP)
        #expect(openError(directory, noFollowAny: true) == ELOOP)
        #expect(openError(real, noFollowAny: true) == 0)
    }

    @Test("Only app-server probes stream first. Both cumulative logs need a round tag after R1")
    func delegationTailCandidates() {
        let stream = DelegationTailCandidate(filename: "stream.jsonl", kind: .stream)
        let cumulative = DelegationTailCandidate(filename: "events.jsonl", kind: .cumulativeEvents)
        for round in [1, 2, 12] {
            let current = DelegationTailCandidate(filename: "round-\(round)-events.jsonl", kind: .roundEvents)
            for backend in ["app-server", " \nAPP-Server\t"] {
                #expect(DelegationTailPolicy.candidates(backend: backend, round: round) == [stream, current, cumulative])
            }
            for backend in ["exec", "legacy", nil, ""] {
                #expect(DelegationTailPolicy.candidates(backend: backend, round: round) == [current, cumulative])
            }
            #expect(DelegationTailPolicy.requiresExplicitRoundMatch(fileKind: .cumulativeEvents, round: round) == (round > 1))
            #expect(DelegationTailPolicy.requiresExplicitRoundMatch(fileKind: .stream, round: round) == (round > 1))
            #expect(!DelegationTailPolicy.requiresExplicitRoundMatch(fileKind: .roundEvents, round: round))
        }
        #expect(DelegationTailPolicy.candidates(backend: "app-server", round: 0).isEmpty)
        #expect(DelegationTailPolicy.candidates(backend: nil, round: -1).isEmpty)
    }

    @Test("Cumulative logs keep only the requested integer round, even with malformed UTF-8 and truncated lines")
    func delegationTailExplicitRound() {
        let invalid = ["1", "3", "null", "false", "true", #""2""#, "2.5", "2.0", "2e0"]
        let lines = [
            #"fragment"}"#, #"{"type":"turn.failed"}"#,
            #"{"round":2,"type":"turn.completed"}"#
        ] + invalid.map { #"{"round":\#($0),"type":"turn.failed"}"# }
        var bytes = Data((lines.joined(separator: "\n") + "\n").utf8)
        bytes.append(contentsOf: [0xFF, 0xC3, 0x0A])
        bytes.append(Data(#"{"round":2,"type":"turn"#.utf8))
        for candidate in DelegationTailPolicy.candidates(backend: "app-server", round: 2) {
            let entries = SessionLogic.parseDelegationStreamTail(
                data: bytes, maxEntries: 20, round: 2,
                requireExplicitRoundMatch: DelegationTailPolicy.requiresExplicitRoundMatch(fileKind: candidate.kind, round: 2)
            )
            let expected = candidate.filename == "round-2-events.jsonl" ? ["turn.failed", "turn.completed"] : ["turn.completed"]
            #expect(entries.map(\.summary) == expected)
        }
        let bool = Data(#"{"round":true,"type":"turn.failed"}"#.utf8)
        #expect(SessionLogic.parseDelegationStreamTail(data: bool, maxEntries: 5, round: 1).isEmpty)
    }

    @Test("Malformed JSON is stamped only after a complete read and same-size inode replacement is observed")
    func manifestParseAndRename() {
        var cache: Cache?
        let first = Cache.Stamp(inode: 20, size: Int64(running.count), mtime: 50)
        let second = Cache.Stamp(inode: 21, size: first.size, mtime: 50)
        let third = Cache.Stamp(inode: 22, size: first.size, mtime: 50)
        #expect(done.count == running.count)
        _ = Cache.begin(&cache, dirPath: "/jobs", directory: directory, now: 100, listing: [file: first.inode])
        let bad = Cache.File.observed(name: file, dirPath: "/jobs", stamp: first,
                                      data: Data(repeating: 32, count: running.count))
        #expect(bad == .parseFailed(first))
        cache?.finish([file: bad], now: 100)
        #expect(cache?.latestRecords.isEmpty == true)
        #expect(cache?.recheckFilenames == [file])
        let retry = Cache.begin(&cache, dirPath: "/jobs", directory: directory, now: 101, listing: nil)
        #expect(retry == [file])
        #expect(cache?.needsObservation(name: file, stamp: second) == true)
        cache?.finish([file: .observed(name: file, dirPath: "/jobs", stamp: second, data: running)], now: 101)
        #expect(cache?.latestRecords.first?.state == .running)
        #expect(cache?.needsObservation(name: file, stamp: third) == true)
        #expect(cache?.needsObservation(name: file, stamp: .init(inode: 21, size: first.size + 1, mtime: 50)) == true)
        #expect(cache?.needsObservation(name: file, stamp: .init(inode: 21, size: first.size, mtime: 51)) == true)
        cache?.finish([file: .observed(name: file, dirPath: "/jobs", stamp: third, data: done)], now: 102)
        #expect(cache?.latestRecords.map(\.state) == [.done])
        #expect(Cache.File.observed(name: "other.json", dirPath: "/jobs", stamp: third, data: done) == .parseFailed(third))
    }

    @Test("Failed incremental and full listings invalidate stale running jobs and force a clean read")
    func manifestListingFailure() {
        let changed = Cache.Stamp(inode: directory.inode, size: directory.size, mtime: 2)
        let stamp = Cache.Stamp(inode: 20, size: Int64(running.count), mtime: 50)
        for (dir, now) in [(changed, 101.0), (directory, 160.0)] {
            var cache: Cache?
            _ = Cache.begin(&cache, dirPath: "/jobs", directory: directory, now: 100, listing: [file: stamp.inode])
            cache?.finish([file: .observed(name: file, dirPath: "/jobs", stamp: stamp, data: running)], now: 100)
            #expect(cache?.latestRecords.first?.state == .running)
            #expect(cache?.audit(dirPath: "/jobs", directory: dir, now: now) != .recheck)
            let failed = Cache.begin(&cache, dirPath: "/jobs", directory: dir, now: now, listing: nil)
            #expect(failed.isEmpty)
            #expect(cache == nil)
            let retry = Cache.begin(&cache, dirPath: "/jobs", directory: dir, now: now + 1, listing: [file: stamp.inode])
            #expect(retry == [file])
            #expect(cache?.needsObservation(name: file, stamp: stamp) == true)
            cache?.finish([file: .observed(name: file, dirPath: "/jobs", stamp: stamp, data: done)], now: now + 1)
            #expect(cache?.latestRecords.map(\.state) == [.done])
        }
    }

    @Test("Latest thread claims are rebuilt after a transient read, recovery with identical metadata and confirmed removal")
    func manifestLatestClaims() {
        var cache: Cache?
        let stamp = Cache.Stamp(inode: 11, size: 64, mtime: 100)
        let previous = DelegationManifestRecord(jobId: "prior", childThreadId: "shared", state: .done,
                                                endedAt: Date(timeIntervalSince1970: 1))
        let active = DelegationManifestRecord(jobId: "job", childThreadId: "shared", state: .running,
                                              startedAt: Date(timeIntervalSince1970: 990))
        _ = Cache.begin(&cache, dirPath: "/jobs", directory: directory, now: 1000, listing: [file: stamp.inode, "prior.json": stamp.inode])
        cache?.finish(["prior.json": .verified(stamp, previous), file: .verified(stamp, active)], now: 1000)
        #expect(cache?.latestRecords == [active])
        let changed = Cache.Stamp(inode: 12, size: 64, mtime: 100)
        #expect(cache?.needsObservation(name: file, stamp: changed) == true)
        cache?.finish([file: .observed(name: file, dirPath: "/jobs", stamp: changed, data: nil)], now: 1001)
        #expect(cache?.latestRecords == [previous])
        let retry = Cache.begin(&cache, dirPath: "/jobs", directory: directory, now: 1002, listing: nil)
        #expect(retry == [file])
        #expect(cache?.needsObservation(name: file, stamp: changed) == true)
        cache?.finish([file: .verified(changed, active)], now: 1002)
        #expect(cache?.latestRecords == [active])
        let moved = Cache.Stamp(inode: 5, size: 99, mtime: 2)
        let targets = Cache.begin(&cache, dirPath: "/jobs", directory: moved, now: 1003, listing: ["prior.json": stamp.inode])
        #expect(targets.isEmpty)
        #expect(cache?.latestRecords == [previous])
        #expect(cache?.files[file] == nil)
        let full = Cache.begin(&cache, dirPath: "/jobs", directory: moved, now: 1060, listing: ["prior.json": stamp.inode])
        #expect(full == ["prior.json"])
        let resumed = DelegationManifestRecord(jobId: "prior", childThreadId: "shared", round: 2, state: .running)
        cache?.finish(["prior.json": .verified(changed, resumed)], now: 1060)
        #expect(cache?.latestRecords == [resumed])
        #expect(cache?.recheckFilenames == ["prior.json"])
    }

    @Test("Same-filename resume replaces an expired terminal job immediately without probing unchanged history")
    func manifestResumeAfterExpiry() throws {
        let moved = Cache.Stamp(inode: directory.inode, size: directory.size, mtime: 2)
        let data = Data(#"{"jobId":"job","round":2,"state":"running"}"#.utf8)
        let old = Cache.Stamp(inode: 10, size: Int64(data.count), mtime: 100)
        let replacement = Cache.Stamp(inode: 11, size: old.size, mtime: old.mtime)
        let other = Cache.Stamp(inode: 12, size: 20, mtime: 50)
        for state in [DelegationState.done, .needParentInput] {
            var cache: Cache?
            let ended = Date(timeIntervalSince1970: 600)
            let job = DelegationManifestRecord(jobId: "job", round: 1, state: state, endedAt: ended)
            let history = DelegationManifestRecord(jobId: "old", state: .done, endedAt: ended)
            _ = Cache.begin(&cache, dirPath: "/jobs", directory: directory, now: 1000, listing: [file: old.inode, "old.json": other.inode])
            cache?.finish([file: .verified(old, job), "old.json": .verified(other, history)], now: 1000)
            #expect(cache?.recheckFilenames.isEmpty == true)
            #expect(cache?.audit(dirPath: "/jobs", directory: moved, now: 1001) == .incremental)
            let targets = Cache.begin(&cache, dirPath: "/jobs", directory: moved, now: 1001,
                                      listing: [file: replacement.inode, "old.json": other.inode])
            try #require(targets == [file])
            #expect(cache?.needsObservation(name: file, stamp: replacement) == true)
            cache?.finish([file: .observed(name: file, dirPath: "/jobs", stamp: replacement, data: data)], now: 1001)
            let resumed = try #require(cache?.latestRecords.first { $0.jobId == "job" })
            #expect(resumed.round == 2 && resumed.state == .running)
            #expect(cache?.files["old.json"] == .verified(other, history))
            #expect(cache?.lastFullCheckAt == 1000)
            let next = Cache.begin(&cache, dirPath: "/jobs", directory: moved, now: 1010, listing: nil)
            #expect(next == [file])
        }
    }

    @Test("Expiration on the replacement scan cannot suppress a new inode or its retry after a failed stat")
    func manifestReplacementAtExpiry() {
        var cache: Cache?
        let stamp = Cache.Stamp(inode: 10, size: 42, mtime: 700)
        let job = DelegationManifestRecord(jobId: "job", state: .done, endedAt: Date(timeIntervalSince1970: 700))
        _ = Cache.begin(&cache, dirPath: "/jobs", directory: directory, now: 1000, listing: [file: stamp.inode])
        cache?.finish([file: .verified(stamp, job)], now: 1000)
        #expect(cache?.recheckFilenames == [file])

        let moved = Cache.Stamp(inode: directory.inode, size: directory.size, mtime: 2)
        let targets = Cache.begin(&cache, dirPath: "/jobs", directory: moved, now: 1001, listing: [file: 11])
        #expect(targets == [file])
        #expect(cache?.needsObservation(name: file, stamp: nil) == true)
        cache?.finish([file: .observed(name: file, dirPath: "/jobs", stamp: nil, data: nil)], now: 1001)
        #expect(cache?.latestRecords.isEmpty == true)
        let retry = Cache.begin(&cache, dirPath: "/jobs", directory: moved, now: 1002, listing: nil)
        #expect(retry == [file])
        #expect(cache?.lastFullCheckAt == 1000)
    }

    @Test("Atomic heartbeats skip 453 historical files, detect membership changes and never postpone the 60s audit")
    func manifestIncrementalDirectoryChanges() {
        var cache: Cache?
        let stamp = Cache.Stamp(inode: 20, size: 16, mtime: 10)
        func verified(_ job: String, _ state: DelegationState, ended: Double? = nil) -> Cache.File {
            .verified(stamp, DelegationManifestRecord(jobId: job, state: state,
                                                      endedAt: ended.map(Date.init(timeIntervalSince1970:))))
        }
        let history = (0..<453).map { "old-\($0)" }
        var files = Dictionary(uniqueKeysWithValues: history.map { ("\($0).json", verified($0, .done, ended: 10)) })
        files[file] = verified("job", .running)
        files["recent.json"] = verified("recent", .done, ended: 701)
        files["bad.json"] = .parseFailed(stamp)
        files["retry.json"] = .unreadableTransient
        files["unknown.json"] = verified("unknown", .unknown)
        var listing = files.mapValues { $0.stamp?.inode ?? 21 }
        listing["ignore.txt"] = 22
        listing[".temp.json"] = 23
        let cold = Cache.begin(&cache, dirPath: "/jobs", directory: directory, now: 1000, listing: listing)
        #expect(cold == Set(files.keys))
        cache?.finish(files, now: 1000)
        let active: Set<String> = [file, "bad.json", "retry.json", "unknown.json"]
        let moved = Cache.Stamp(inode: 5, size: 100, mtime: 2)
        #expect(cache?.audit(dirPath: "/jobs", directory: moved, now: 1001) == .incremental)
        let boundary = Cache.begin(&cache, dirPath: "/jobs", directory: moved, now: 1001, listing: listing)
        #expect(boundary == active.union(["recent.json"]))
        listing["old-1.json"] = nil
        listing["retry.json"] = nil
        listing["added.json"] = stamp.inode
        let names = Set(files.keys).subtracting(["old-1.json", "retry.json"]).union(["added.json"])
        let resized = Cache.Stamp(inode: 5, size: 101, mtime: 2)
        let targets = Cache.begin(&cache, dirPath: "/jobs", directory: resized, now: 1002, listing: listing)
        #expect(targets == [file, "bad.json", "unknown.json", "added.json"])
        #expect(cache?.files["old-1.json"] == nil)
        #expect(cache?.files["retry.json"] == nil)
        #expect(cache?.latestRecords.contains { $0.jobId == "old-1" } == false)
        #expect(cache?.files["old-2.json"] == files["old-2.json"])
        cache?.finish(["added.json": verified("added", .done, ended: 1)], now: 1002)
        let heartbeat = Cache.begin(&cache, dirPath: "/jobs", directory: moved, now: 1059.999, listing: listing)
        #expect(heartbeat == [file, "bad.json", "unknown.json"])
        #expect(cache?.lastFullCheckAt == 1000)
        let full = Cache.begin(&cache, dirPath: "/jobs", directory: resized, now: 1060, listing: listing)
        #expect(full == names)
        #expect(cache?.lastFullCheckAt == 1060)
        #expect(cache?.audit(dirPath: "/jobs", directory: resized, now: 1061) == .recheck)
        #expect(cache?.audit(dirPath: "/jobs", directory: resized, now: 1050) == .full)
        let relocated = Cache.begin(&cache, dirPath: "/other", directory: resized, now: 1061, listing: listing)
        #expect(relocated == names)
        #expect(cache?.lastFullCheckAt == 1061)
        #expect(cache?.latestRecords.isEmpty == true)
        #expect(cache?.needsObservation(name: file, stamp: stamp) == true)
    }

    @Test("SessionPollCadence computes backoff intervals and FSEvents retry gating")
    func pollCadenceAndRetry() {
        #expect(SessionPollCadence.interval(started: false, fsHealthy: true, isActive: true, liveCount: 2) == nil)
        #expect(SessionPollCadence.interval(started: true, fsHealthy: true, isActive: true, liveCount: 1) == 2.0)
        #expect(SessionPollCadence.interval(started: true, fsHealthy: true, isActive: false, liveCount: 1) == 6.0)
        #expect(SessionPollCadence.interval(started: true, fsHealthy: true, isActive: false, liveCount: 1, anyBusy: true) == 2.0)
        #expect(SessionPollCadence.interval(started: true, fsHealthy: true, isActive: false, liveCount: 0, anyBusy: true) == 2.0)
        #expect(SessionPollCadence.interval(started: true, fsHealthy: true, isActive: false, liveCount: 0) == 15.0)
        #expect(SessionPollCadence.interval(started: true, fsHealthy: false, isActive: false, liveCount: 0) == 6.0)

        let now = Date(timeIntervalSince1970: 1_000)
        #expect(SessionPollCadence.shouldRetryFSWatcher(started: true, fsHealthy: false, now: now, lastAttemptAt: nil))
        #expect(!SessionPollCadence.shouldRetryFSWatcher(started: true, fsHealthy: false, now: now, lastAttemptAt: now.addingTimeInterval(-10)))
        #expect(SessionPollCadence.shouldRetryFSWatcher(started: true, fsHealthy: false, now: now, lastAttemptAt: now.addingTimeInterval(-35)))
        #expect(!SessionPollCadence.shouldRetryFSWatcher(started: true, fsHealthy: true, now: now, lastAttemptAt: nil))
    }

    @Test("FSEventsThrottleState respects manual/wake refreshes in its 120s cooldown floor")
    func fsEventsThrottle() {
        var throttle = FSEventsThrottleState(debounceSeconds: 3.0, minGapSeconds: 120.0)
        let t0 = Date(timeIntervalSince1970: 5_000)
        #expect(throttle.delayForFSEvent(at: t0) == 3.0)

        throttle.noteRefreshTriggered(at: t0)
        #expect(throttle.delayForFSEvent(at: t0.addingTimeInterval(10)) == 110.0)
        #expect(throttle.delayForFSEvent(at: t0.addingTimeInterval(119)) == 3.0)
        #expect(throttle.delayForFSEvent(at: t0.addingTimeInterval(150)) == 3.0)
    }

    @Test("MenuBarAnchorState freezes width/text during popover open, flushes on close, and allows Sessions/Plan without month data")
    func menuBarAnchorAndPublishRules() {
        var anchor = MenuBarAnchorState(initialText: "$1.20", initialWidth: 48, isMenuBarVisible: true)

        anchor.popoverOpened()
        anchor.updateValue("$9.99")
        anchor.updateMeasuredWidth(84)
        #expect(anchor.displayedText == "$1.20")
        #expect(anchor.appliedWidth == 48)

        anchor.popoverClosed()
        #expect(anchor.displayedText == "$9.99")
        #expect(anchor.appliedWidth == 84)

        // Sessions tab (rawValue 4) and Plan tab (rawValue 2 with quota) do not stall on "..."
        #expect(MenuBarAnchorState.shouldPublishMenuBarValue(tabRawValue: 4, hasCurrentMonthData: false, hasSubscriptionQuota: false) == true)
        #expect(MenuBarAnchorState.shouldPublishMenuBarValue(tabRawValue: 2, hasCurrentMonthData: false, hasSubscriptionQuota: true) == true)
        #expect(MenuBarAnchorState.shouldPublishMenuBarValue(tabRawValue: 0, hasCurrentMonthData: false, hasSubscriptionQuota: true) == false)
    }

    @Test("LogoVisualState resolves animation mode and priority dot")
    func logoVisualMatrix() {
        #expect(LogoVisualState.resolve(anyBusy: false, anyWaiting: false, anyDoneUnseen: false, reduceMotion: false)
            == LogoVisualState(animation: .idle, dot: .none))
        #expect(LogoVisualState.resolve(anyBusy: true, anyWaiting: false, anyDoneUnseen: true, reduceMotion: false)
            == LogoVisualState(animation: .levitate, dot: .doneUnseenGreen))
        #expect(LogoVisualState.resolve(anyBusy: true, anyWaiting: true, anyDoneUnseen: true, reduceMotion: true)
            == LogoVisualState(animation: .breatheOpacity, dot: .waitingAmber))
    }

    @Test("SessionSurfaceBadge maps AGY entrypoints cleanly")
    func surfaceBadges() {
        #expect(SessionSurfaceBadge.from(entrypoint: "cli") == .cli)
        #expect(SessionSurfaceBadge.from(entrypoint: "antigravity-cli") == .cli)
        #expect(SessionSurfaceBadge.from(entrypoint: "antigravity") == .desktop)
        #expect(SessionSurfaceBadge.from(entrypoint: "antigravity-ide") == .ide)
        #expect(SessionSurfaceBadge.from(entrypoint: "sdk-cli") == nil)
    }

    @Test("SessionLogic.resolveLiveSessionStatus unifies swarm rollup, swarm_wait idle, ask_question, and recency")
    func canonicalLiveStatus() {
        let now: TimeInterval = 1_700_000_000

        // Coordinator stays busy when swarm worker is busy even if parent transcript is idle
        #expect(SessionLogic.resolveLiveSessionStatus(
            swarmWorkerBusy: true,
            rawStatus: "CASCADE_RUN_STATUS_IDLE",
            notFullyIdle: false,
            transcriptSummary: nil,
            transcriptFileMtime: now - 500,
            now: now
        ) == (.busy, nil))

        // Worker parked on `swarm_wait` only is idle
        let swarmWaitSummary = TranscriptSummary(
            title: "Worker",
            instruction: "Wait",
            lastStepType: .plannerResponse,
            lastStepStatus: .done,
            lastStepAt: Date(timeIntervalSince1970: now - 5),
            pendingToolNames: ["swarm_wait"],
            isWaitingForQuestion: false
        )
        #expect(SessionLogic.resolveLiveSessionStatus(
            swarmWorkerBusy: false,
            rawStatus: nil,
            notFullyIdle: false,
            transcriptSummary: swarmWaitSummary,
            transcriptFileMtime: now - 5,
            now: now
        ) == (.idle, nil))

        // Active ask_question yields .waiting
        let questionSummary = TranscriptSummary(
            title: "Plan",
            instruction: "Choose",
            lastStepType: .plannerResponse,
            lastStepStatus: .done,
            lastStepAt: Date(timeIntervalSince1970: now - 20),
            pendingToolNames: ["ask_question"],
            isWaitingForQuestion: true
        )
        #expect(SessionLogic.resolveLiveSessionStatus(
            swarmWorkerBusy: false,
            rawStatus: nil,
            notFullyIdle: false,
            transcriptSummary: questionSummary,
            transcriptFileMtime: now - 20,
            now: now
        ) == (.waiting, "input needed"))

        // Stale pending tool (>180s) decays cleanly to .idle
        let staleToolSummary = TranscriptSummary(
            title: "Old",
            instruction: "Run",
            lastStepType: .plannerResponse,
            lastStepStatus: .done,
            lastStepAt: Date(timeIntervalSince1970: now - 500),
            pendingToolNames: ["run_command"],
            isWaitingForQuestion: false
        )
        #expect(SessionLogic.resolveLiveSessionStatus(
            swarmWorkerBusy: false,
            rawStatus: nil,
            notFullyIdle: false,
            transcriptSummary: staleToolSummary,
            transcriptFileMtime: now - 500,
            now: now
        ) == (.idle, nil))
    }

    @Test("SessionMonitorLifecycleMachine enforces start/stop idempotency, post-stop scan safety, and poll cadence")
    func sessionMonitorLifecycleReducer() {
        var state = SessionMonitorLifecycleState()
        let t0 = Date(timeIntervalSince1970: 10_000)

        // Events while stopped are strictly no-ops (cannot spawn ps/lsof after stop)
        #expect(SessionMonitorLifecycleMachine.reduce(&state, event: .fsEventReceived).isEmpty)
        #expect(SessionMonitorLifecycleMachine.reduce(&state, event: .fsCoalesceFired(now: t0)).isEmpty)
        #expect(SessionMonitorLifecycleMachine.reduce(&state, event: .pollTimerFired(now: t0)).isEmpty)

        // Start once emits watcher start + initial scan; duplicate start is a no-op
        let startEffects = SessionMonitorLifecycleMachine.reduce(&state, event: .start(now: t0))
        #expect(state.isStarted)
        #expect(startEffects == [.startFSWatcher, .runScan])
        #expect(SessionMonitorLifecycleMachine.reduce(&state, event: .start(now: t0)).isEmpty)

        // Healthy watcher + 0 live sessions + inactive -> 15s poll
        let fsEffects = SessionMonitorLifecycleMachine.reduce(
            &state,
            event: .fsWatcherAttempted(healthy: true, watchedDirs: ["/cli"], at: t0)
        )
        #expect(fsEffects == [.setPollTimer(15.0)])
        #expect(state.watchedDirs == ["/cli"])

        // Scan detects 2 live sessions while inactive -> tightens to 6s
        let scan1 = SessionMonitorLifecycleMachine.reduce(&state, event: .scanCompleted(liveCount: 2))
        #expect(scan1 == [.setPollTimer(6.0)])

        // Panel opens -> active scan -> tightens to 2s
        let activeEffects = SessionMonitorLifecycleMachine.reduce(&state, event: .setActive(true, now: t0.addingTimeInterval(5)))
        #expect(activeEffects == [.runScan])
        let scan2 = SessionMonitorLifecycleMachine.reduce(&state, event: .scanCompleted(liveCount: 2))
        #expect(scan2 == [.setPollTimer(2.0)])

        // Panel closes -> relaxes poll timer (2s -> 6s) WITHOUT emitting a redundant .runScan!
        let inactiveEffects = SessionMonitorLifecycleMachine.reduce(&state, event: .setActive(false, now: t0.addingTimeInterval(6)))
        #expect(inactiveEffects == [.setPollTimer(6.0)])
        #expect(!inactiveEffects.contains(.runScan))

        // Newly added directory triggers .restartFSEvents EVEN when fsHealthy == true (e.g. CLI -> CLI+Desktop)
        let sameDirs = SessionMonitorLifecycleMachine.reduce(&state, event: .reconcileWatchedDirs(["/cli", "/cli"]))
        #expect(sameDirs.isEmpty)
        let addedDir = SessionMonitorLifecycleMachine.reduce(
            &state,
            event: .reconcileWatchedDirs(["/desktop/brain", "/cli"])
        )
        #expect(addedDir == [.restartFSEvents(dirs: ["/cli", "/desktop/brain"])])
        _ = SessionMonitorLifecycleMachine.reduce(
            &state,
            event: .fsWatcherAttempted(healthy: true, watchedDirs: ["/cli", "/desktop/brain"], at: t0.addingTimeInterval(8))
        )
        #expect(state.watchedDirs == ["/cli", "/desktop/brain"])

        // Degraded watcher does not thrash on the exact same failed dir set, and retries after 30s on next timer tick
        _ = SessionMonitorLifecycleMachine.reduce(
            &state,
            event: .fsWatcherAttempted(healthy: false, watchedDirs: ["/cli", "/desktop/brain"], at: t0.addingTimeInterval(10))
        )
        #expect(!state.fsHealthy)
        #expect(state.watchedDirs.isEmpty)
        #expect(SessionMonitorLifecycleMachine.reduce(&state, event: .reconcileWatchedDirs(["/cli", "/desktop/brain"])).isEmpty)
        // Brand-new IDE dir appearing while unhealthy attaches immediately
        #expect(
            SessionMonitorLifecycleMachine.reduce(&state, event: .reconcileWatchedDirs(["/cli", "/desktop/brain", "/ide/brain"]))
                == [.restartFSEvents(dirs: ["/cli", "/desktop/brain", "/ide/brain"])]
        )
        let retryTick = SessionMonitorLifecycleMachine.reduce(&state, event: .pollTimerFired(now: t0.addingTimeInterval(45)))
        #expect(retryTick == [.startFSWatcher, .runScan])

        // All directories disappearing stops watcher cleanly
        _ = SessionMonitorLifecycleMachine.reduce(
            &state,
            event: .fsWatcherAttempted(healthy: true, watchedDirs: ["/cli"], at: t0.addingTimeInterval(46))
        )
        _ = SessionMonitorLifecycleMachine.reduce(&state, event: .scanCompleted(liveCount: 0))
        let emptyDirs = SessionMonitorLifecycleMachine.reduce(&state, event: .reconcileWatchedDirs([]))
        #expect(emptyDirs == [.stopFSWatcher, .setPollTimer(6.0)])
        #expect(state.watchedDirs.isEmpty)

        // Stop tears down coalesce, timer, and FS watcher; late callbacks become no-ops
        let stopEffects = SessionMonitorLifecycleMachine.reduce(&state, event: .stop)
        #expect(!state.isStarted)
        #expect(state.runGeneration == 1)
        #expect(state.watchedDirs.isEmpty)
        #expect(stopEffects == [.cancelFSCoalesce, .setPollTimer(nil), .stopFSWatcher])
        #expect(SessionMonitorLifecycleMachine.reduce(&state, event: .fsCoalesceFired(now: t0.addingTimeInterval(50))).isEmpty)
        #expect(SessionMonitorLifecycleMachine.reduce(&state, event: .reconcileWatchedDirs(["/cli"])).isEmpty)

        // setActive(true) before start() is preserved instead of dropped
        var cold = SessionMonitorLifecycleState()
        #expect(SessionMonitorLifecycleMachine.reduce(&cold, event: .setActive(true, now: t0)).isEmpty)
        #expect(cold.isActive)
        _ = SessionMonitorLifecycleMachine.reduce(&cold, event: .start(now: t0))
        _ = SessionMonitorLifecycleMachine.reduce(&cold, event: .scanCompleted(liveCount: 1))
        #expect(cold.pollInterval == 2.0)

        // Busy session keeps 2.0s poll cadence even when panel is closed, and relaxes to 6.0s when idle
        var busyState = SessionMonitorLifecycleState()
        _ = SessionMonitorLifecycleMachine.reduce(&busyState, event: .start(now: t0))
        _ = SessionMonitorLifecycleMachine.reduce(&busyState, event: .fsWatcherAttempted(healthy: true, watchedDirs: ["/cli"], at: t0))
        let busyEffects = SessionMonitorLifecycleMachine.reduce(&busyState, event: .scanCompleted(liveCount: 2, anyBusy: true))
        #expect(busyState.lastAnyBusy == true)
        #expect(busyEffects == [.setPollTimer(2.0)])
        #expect(busyState.pollInterval == 2.0)

        let idleEffects = SessionMonitorLifecycleMachine.reduce(&busyState, event: .scanCompleted(liveCount: 2, anyBusy: false))
        #expect(busyState.lastAnyBusy == false)
        #expect(idleEffects == [.setPollTimer(6.0)])
        #expect(busyState.pollInterval == 6.0)

        _ = SessionMonitorLifecycleMachine.reduce(&busyState, event: .scanCompleted(liveCount: 1, anyBusy: true))
        #expect(busyState.lastAnyBusy == true)
        _ = SessionMonitorLifecycleMachine.reduce(&busyState, event: .stop)
        #expect(busyState.lastAnyBusy == false)
    }

    @Test("BrainWatcherLifecycleMachine cancels pending debounce on manual refresh, reconciles new surfaces, and cleans up on terminate")
    func brainWatcherLifecycleInvariants() {
        var state = BrainWatcherLifecycleState()
        let t0 = Date(timeIntervalSince1970: 20_000)

        let startEff = BrainWatcherLifecycleMachine.reduce(&state, event: .start(candidatePaths: ["/cli/brain"], now: t0))
        #expect(startEff == [.startPeriodicTimer, .startFSWatcher(paths: ["/cli/brain"])])
        _ = BrainWatcherLifecycleMachine.reduce(&state, event: .fsWatcherResult(watchedPaths: ["/cli/brain"], at: t0))
        #expect(state.isWatcherHealthy)

        // FSEvent schedules debounce with generation 1
        let fsEff = BrainWatcherLifecycleMachine.reduce(&state, event: .fsEventReceived(now: t0.addingTimeInterval(10)))
        #expect(fsEff == [.scheduleDebounce(generation: 1, delay: 3.0)])

        // Manual refresh at t0+11 cancels pending debounce AND invalidates generation 1!
        let refEff = BrainWatcherLifecycleMachine.reduce(&state, event: .refreshTriggered(at: t0.addingTimeInterval(11)))
        #expect(refEff == [.cancelDebounce])
        // Stale debounce generation 1 firing MUST be a strict no-op (120s floor protected!)
        #expect(BrainWatcherLifecycleMachine.reduce(&state, event: .debounceFired(generation: 1)).isEmpty)

        // Newly created Desktop/IDE surface reconciles and restarts FSEventStream
        let recEff = BrainWatcherLifecycleMachine.reduce(
            &state,
            event: .reconcileWatchPaths(candidatePaths: ["/cli/brain", "/ide/brain"], now: t0.addingTimeInterval(20))
        )
        #expect(recEff == [.startFSWatcher(paths: ["/cli/brain", "/ide/brain"])])

        // Rapid wake coalesces by generation
        let w1 = BrainWatcherLifecycleMachine.reduce(&state, event: .wakeReceived)
        let w2 = BrainWatcherLifecycleMachine.reduce(&state, event: .wakeReceived)
        #expect(w1 == [.scheduleWakeRefresh(generation: 1, delay: 5.0)])
        #expect(w2 == [.scheduleWakeRefresh(generation: 2, delay: 5.0)])
        #expect(BrainWatcherLifecycleMachine.reduce(&state, event: .wakeTimerFired(generation: 1, candidatePaths: [], now: t0)).isEmpty)

        // Terminate stops periodic timer, wake, debounce, and FS watcher
        let termEff = BrainWatcherLifecycleMachine.reduce(&state, event: .terminate)
        #expect(termEff == [.cancelDebounce, .cancelWakeRefresh, .stopPeriodicTimer, .stopFSWatcher])
        #expect(BrainWatcherLifecycleMachine.reduce(&state, event: .wakeTimerFired(generation: 2, candidatePaths: [], now: t0)).isEmpty)
    }

    @Test("DoneUnseenState tracks finish transitions, clears on markSeen, and resets on stop")
    func doneUnseenStateLifecycle() {
        var du = DoneUnseenState()
        let busy = SessionInfo(pid: 1, sessionId: "s1", cwd: "/tmp", status: .busy, startedAt: nil, entrypoint: "cli")
        let idle = SessionInfo(pid: 1, sessionId: "s1", cwd: "/tmp", status: .idle, startedAt: nil, entrypoint: "cli")

        du.step(sessions: [busy], now: 100)
        #expect(!du.anyUnseen)
        du.step(sessions: [idle], now: 120)
        #expect(du.ids == ["s1"])
        let cleared = du.markSeen("s1")
        #expect(cleared)
        #expect(!du.anyUnseen)

        du.step(sessions: [busy], now: 130)
        du.step(sessions: [idle], now: 140)
        #expect(du.anyUnseen)
        du.reset()
        #expect(!du.anyUnseen)
        #expect(du.prevStatuses.isEmpty)
    }

    // MARK: - MenuBarAnchorResolver & PopoverAnchorSessionState (Issue #2)

    private static let builtinNotchedDisplay = MenuBarDisplayDescriptor(
        displayId: 1,
        frame: ScreenRect(x: 0, y: 0, width: 1728, height: 1117),
        visibleFrame: ScreenRect(x: 0, y: 0, width: 1728, height: 1080),
        auxiliaryTopLeftArea: ScreenRect(x: 0, y: 1080, width: 764, height: 37),
        auxiliaryTopRightArea: ScreenRect(x: 964, y: 1080, width: 764, height: 37),
        safeAreaTop: 37,
        isBuiltin: true,
        isMain: false
    )

    private static let externalRightDisplay = MenuBarDisplayDescriptor(
        displayId: 2,
        frame: ScreenRect(x: 1728, y: 0, width: 2560, height: 1440),
        visibleFrame: ScreenRect(x: 1728, y: 0, width: 2560, height: 1415),
        auxiliaryTopLeftArea: nil,
        auxiliaryTopRightArea: nil,
        safeAreaTop: 0,
        isBuiltin: false,
        isMain: true
    )

    @Test("MenuBarAnchorResolver accepts valid status items on notched display (LTR and RTL)")
    func anchorValidNotchedLTRAndRTL() {
        let ltrRect = ScreenRect(x: 1420, y: 1086, width: 64, height: 24)
        let ltrSnap = StatusItemAnchorSnapshot(
            statusItemVisible: true,
            hasWindow: true,
            windowVisible: true,
            windowAlpha: 1.0,
            buttonScreenRect: ltrRect,
            windowScreenDisplayId: 1
        )
        #expect(
            MenuBarAnchorResolver.resolve(snapshot: ltrSnap, displays: [Self.builtinNotchedDisplay])
                == .statusItem(displayId: 1, buttonRect: ltrRect)
        )

        // RTL menu bar places status items in auxiliaryTopLeftArea
        let rtlRect = ScreenRect(x: 120, y: 1086, width: 64, height: 24)
        let rtlSnap = StatusItemAnchorSnapshot(
            statusItemVisible: true,
            hasWindow: true,
            windowVisible: true,
            windowAlpha: 1.0,
            buttonScreenRect: rtlRect,
            windowScreenDisplayId: 1
        )
        #expect(
            MenuBarAnchorResolver.resolve(snapshot: rtlSnap, displays: [Self.builtinNotchedDisplay])
                == .statusItem(displayId: 1, buttonRect: rtlRect)
        )
    }

    @Test("MenuBarAnchorResolver accepts valid status items on negative-X (left) and negative-Y (bottom) displays")
    func anchorValidNegativeCoordinateDisplays() {
        let leftDisplay = MenuBarDisplayDescriptor(
            displayId: 10,
            frame: ScreenRect(x: -2560, y: 0, width: 2560, height: 1440),
            visibleFrame: ScreenRect(x: -2560, y: 0, width: 2560, height: 1415),
            isBuiltin: false,
            isMain: false
        )
        let leftButton = ScreenRect(x: -180, y: 1416, width: 64, height: 24)
        let leftSnap = StatusItemAnchorSnapshot(
            statusItemVisible: true,
            hasWindow: true,
            windowVisible: true,
            windowAlpha: 1.0,
            buttonScreenRect: leftButton,
            windowScreenDisplayId: 10
        )
        #expect(
            MenuBarAnchorResolver.resolve(
                snapshot: leftSnap,
                displays: [Self.builtinNotchedDisplay, leftDisplay]
            ) == .statusItem(displayId: 10, buttonRect: leftButton)
        )

        let bottomDisplay = MenuBarDisplayDescriptor(
            displayId: 11,
            frame: ScreenRect(x: 0, y: -1080, width: 1920, height: 1080),
            visibleFrame: ScreenRect(x: 0, y: -1080, width: 1920, height: 1055),
            isBuiltin: false,
            isMain: false
        )
        let bottomButton = ScreenRect(x: 1680, y: -24, width: 64, height: 24)
        let bottomSnap = StatusItemAnchorSnapshot(
            statusItemVisible: true,
            hasWindow: true,
            windowVisible: true,
            windowAlpha: 1.0,
            buttonScreenRect: bottomButton,
            windowScreenDisplayId: 11
        )
        #expect(
            MenuBarAnchorResolver.resolve(
                snapshot: bottomSnap,
                displays: [Self.builtinNotchedDisplay, bottomDisplay]
            ) == .statusItem(displayId: 11, buttonRect: bottomButton)
        )
    }

    @Test("MenuBarAnchorResolver catches Issue #2 off-screen parked button (x = -1724) and anchors cleanly to top-right")
    func anchorIssue2OffScreenParkedFallback() {
        let parkedSnap = StatusItemAnchorSnapshot(
            statusItemVisible: true,
            hasWindow: true,
            windowVisible: true,
            windowAlpha: 1.0,
            buttonScreenRect: ScreenRect(x: -1724, y: 1086, width: 64, height: 24),
            windowScreenDisplayId: 1
        )
        let decision = MenuBarAnchorResolver.resolve(
            snapshot: parkedSnap,
            displays: [Self.builtinNotchedDisplay, Self.externalRightDisplay],
            mouseDisplayId: 2,
            panelWidth: 420
        )
        guard case .fallbackMenuBar(let displayId, let anchorRect, let reason) = decision else {
            Issue.record("Expected .fallbackMenuBar, got \(decision)")
            return
        }
        #expect(displayId == 2)
        #expect(reason == .offScreen)
        // Must sit in the external display's top-right menu-bar band, NEVER clamped to left edge x = 1728!
        #expect(anchorRect.minY == 1415.0)
        #expect(anchorRect.midX > 3800.0 && anchorRect.midX < 4288.0)
    }

    @Test("MenuBarAnchorResolver rejects buttons fully or >50% inside the MacBook notch cutout")
    func anchorNotchOcclusion() {
        // Completely inside notch cutout [764, 964]
        let insideNotch = StatusItemAnchorSnapshot(
            statusItemVisible: true,
            hasWindow: true,
            windowVisible: true,
            windowAlpha: 1.0,
            buttonScreenRect: ScreenRect(x: 830, y: 1086, width: 60, height: 24),
            windowScreenDisplayId: 1
        )
        if case .fallbackMenuBar(let id, let anchorRect, let reason) = MenuBarAnchorResolver.resolve(
            snapshot: insideNotch,
            displays: [Self.builtinNotchedDisplay]
        ) {
            #expect(id == 1)
            #expect(reason == .notchOccluded)
            // Fallback rect must sit inside auxiliaryTopRightArea, not inside the notch
            #expect(anchorRect.midX >= 980.0 && anchorRect.midX <= 1712.0)
        } else {
            Issue.record("Expected .notchOccluded fallback for button inside notch")
        }

        // Partially clipped (>50% inside notch: [924, 964] = 40pt occluded, [964, 984] = 20pt visible)
        let clippedNotch = StatusItemAnchorSnapshot(
            statusItemVisible: true,
            hasWindow: true,
            windowVisible: true,
            windowAlpha: 1.0,
            buttonScreenRect: ScreenRect(x: 924, y: 1086, width: 60, height: 24),
            windowScreenDisplayId: 1
        )
        if case .fallbackMenuBar(_, _, let reason) = MenuBarAnchorResolver.resolve(
            snapshot: clippedNotch,
            displays: [Self.builtinNotchedDisplay]
        ) {
            #expect(reason == .notchOccluded)
        } else {
            Issue.record("Expected .notchOccluded fallback for >50% notch-clipped button")
        }
    }

    @Test("MenuBarAnchorResolver pins stationary anchor under revealed auto-hide/fullscreen menu bar and rejects hidden button above frame.maxY")
    func anchorAutoHideAndFullscreenMenuBar() {
        let autoHideDisplay = MenuBarDisplayDescriptor(
            displayId: 3,
            frame: ScreenRect(x: 0, y: 0, width: 2560, height: 1440),
            visibleFrame: ScreenRect(x: 0, y: 0, width: 2560, height: 1440),
            isBuiltin: false,
            isMain: true
        )
        #expect(autoHideDisplay.hasEphemeralMenuBar)

        let revealedRect = ScreenRect(x: 2300, y: 1416, width: 64, height: 24)
        let revealedSnap = StatusItemAnchorSnapshot(
            statusItemVisible: true,
            hasWindow: true,
            windowVisible: true,
            windowAlpha: 1.0,
            buttonScreenRect: revealedRect,
            windowScreenDisplayId: 3
        )
        // Revealed auto-hide menu bar pins stationary anchor directly under the clicked icon
        // so the popover never rides NSStatusBarWindow upward when the menu bar retracts.
        #expect(
            MenuBarAnchorResolver.resolve(snapshot: revealedSnap, displays: [autoHideDisplay])
                == .fallbackMenuBar(
                    displayId: 3,
                    anchorRect: MenuBarAnchorResolver.pinnedAnchorRect(for: revealedRect),
                    reason: .ephemeralMenuBar
                )
        )

        // Native Fullscreen Space on a notched MacBook (even when visibleFrame.maxY < frame.maxY)
        let notchedFullscreen = MenuBarDisplayDescriptor(
            displayId: 1,
            frame: ScreenRect(x: 0, y: 0, width: 1728, height: 1117),
            visibleFrame: ScreenRect(x: 0, y: 0, width: 1728, height: 1080),
            auxiliaryTopLeftArea: ScreenRect(x: 0, y: 1080, width: 760, height: 37),
            auxiliaryTopRightArea: ScreenRect(x: 968, y: 1080, width: 760, height: 37),
            safeAreaTop: 37,
            isBuiltin: true,
            isMain: true,
            isFullscreen: true
        )
        #expect(notchedFullscreen.hasEphemeralMenuBar)

        let fsIconRect = ScreenRect(x: 1380, y: 1086, width: 64, height: 24)
        let fsSnap = StatusItemAnchorSnapshot(
            statusItemVisible: true,
            hasWindow: true,
            windowVisible: true,
            windowAlpha: 1.0,
            buttonScreenRect: fsIconRect,
            windowScreenDisplayId: 1
        )
        #expect(
            MenuBarAnchorResolver.resolve(snapshot: fsSnap, displays: [notchedFullscreen])
                == .fallbackMenuBar(
                    displayId: 1,
                    anchorRect: MenuBarAnchorResolver.pinnedAnchorRect(for: fsIconRect),
                    reason: .ephemeralMenuBar
                )
        )

        // Fullscreen overlay menu bar revealed slightly below auxiliaryTopRightArea on notched MacBook
        let fsOverlayRect = ScreenRect(x: 1380, y: 1056, width: 64, height: 24)
        let fsOverlaySnap = StatusItemAnchorSnapshot(
            statusItemVisible: true,
            hasWindow: true,
            windowVisible: true,
            windowAlpha: 1.0,
            buttonScreenRect: fsOverlayRect,
            windowScreenDisplayId: 1
        )
        #expect(
            MenuBarAnchorResolver.resolve(snapshot: fsOverlaySnap, displays: [notchedFullscreen])
                == .fallbackMenuBar(
                    displayId: 1,
                    anchorRect: MenuBarAnchorResolver.pinnedAnchorRect(for: fsOverlayRect),
                    reason: .ephemeralMenuBar
                )
        )

        let hiddenAboveTop = StatusItemAnchorSnapshot(
            statusItemVisible: true,
            hasWindow: true,
            windowVisible: true,
            windowAlpha: 1.0,
            buttonScreenRect: ScreenRect(x: 2300, y: 1441, width: 64, height: 24),
            windowScreenDisplayId: 3
        )
        if case .fallbackMenuBar(let id, let anchorRect, let reason) = MenuBarAnchorResolver.resolve(
            snapshot: hiddenAboveTop,
            displays: [autoHideDisplay]
        ) {
            #expect(id == 3)
            #expect(reason == .offScreen)
            #expect(anchorRect.minY == 1416.0)
        } else {
            Issue.record("Expected .offScreen fallback when auto-hide status window is slid above frame.maxY")
        }
    }

    @Test("MenuBarAnchorResolver rejects hidden, missing-window, alpha-0, degenerate, mid-screen, and empty-display states")
    func anchorHiddenAndDegenerateStates() {
        let displays = [Self.externalRightDisplay]
        let validRect = ScreenRect(x: 4000, y: 1416, width: 64, height: 24)

        func reasonFor(_ snap: StatusItemAnchorSnapshot) -> AnchorFallbackReason? {
            if case .fallbackMenuBar(_, _, let reason) = MenuBarAnchorResolver.resolve(snapshot: snap, displays: displays) {
                return reason
            }
            return nil
        }

        #expect(reasonFor(StatusItemAnchorSnapshot(
            statusItemVisible: false, hasWindow: true, windowVisible: true, windowAlpha: 1, buttonScreenRect: validRect, windowScreenDisplayId: 2
        )) == .statusItemHidden)

        #expect(reasonFor(StatusItemAnchorSnapshot(
            statusItemVisible: true, hasWindow: false, windowVisible: false, windowAlpha: 0, buttonScreenRect: nil, windowScreenDisplayId: nil
        )) == .missingWindow)

        #expect(reasonFor(StatusItemAnchorSnapshot(
            statusItemVisible: true, hasWindow: true, windowVisible: false, windowAlpha: 1, buttonScreenRect: validRect, windowScreenDisplayId: 2
        )) == .windowNotVisible)

        #expect(reasonFor(StatusItemAnchorSnapshot(
            statusItemVisible: true, hasWindow: true, windowVisible: true, windowAlpha: 0.0, buttonScreenRect: validRect, windowScreenDisplayId: 2
        )) == .windowNotVisible)

        #expect(reasonFor(StatusItemAnchorSnapshot(
            statusItemVisible: true, hasWindow: true, windowVisible: true, windowAlpha: 1.0, buttonScreenRect: ScreenRect(x: 4000, y: 1416, width: 0, height: 24), windowScreenDisplayId: 2
        )) == .degenerateRect)

        #expect(reasonFor(StatusItemAnchorSnapshot(
            statusItemVisible: true, hasWindow: true, windowVisible: true, windowAlpha: 1.0, buttonScreenRect: ScreenRect(x: 2400, y: 600, width: 64, height: 24), windowScreenDisplayId: 2
        )) == .outsideMenuBarBand)

        // Zero connected displays -> .unavailable (never fabricates coordinates)
        #expect(MenuBarAnchorResolver.resolve(
            snapshot: StatusItemAnchorSnapshot(
                statusItemVisible: true, hasWindow: true, windowVisible: true, windowAlpha: 1.0, buttonScreenRect: validRect, windowScreenDisplayId: 2
            ),
            displays: []
        ) == .unavailable)
    }

    @Test("MenuBarAnchorResolver enforces fallback display priority and narrow-screen X clamping")
    func anchorFallbackDisplayPriorityAndClamping() {
        let dLowest = MenuBarDisplayDescriptor(
            displayId: 1,
            frame: ScreenRect(x: 0, y: 0, width: 1280, height: 800),
            visibleFrame: ScreenRect(x: 0, y: 0, width: 1280, height: 776),
            isBuiltin: false,
            isMain: false
        )
        let dBuiltin = MenuBarDisplayDescriptor(
            displayId: 2,
            frame: ScreenRect(x: 1280, y: 0, width: 1512, height: 982),
            visibleFrame: ScreenRect(x: 1280, y: 0, width: 1512, height: 945),
            isBuiltin: true,
            isMain: false
        )
        let dMain = MenuBarDisplayDescriptor(
            displayId: 3,
            frame: ScreenRect(x: 2792, y: 0, width: 2560, height: 1440),
            visibleFrame: ScreenRect(x: 2792, y: 0, width: 2560, height: 1415),
            isBuiltin: false,
            isMain: true
        )

        #expect(MenuBarAnchorResolver.selectFallbackDisplay(displays: [], mouseDisplayId: nil) == nil)
        #expect(MenuBarAnchorResolver.selectFallbackDisplay(displays: [dLowest, dBuiltin, dMain], mouseDisplayId: 1)?.displayId == 1)
        #expect(MenuBarAnchorResolver.selectFallbackDisplay(displays: [dLowest, dBuiltin, dMain], mouseDisplayId: nil)?.displayId == 3)
        #expect(MenuBarAnchorResolver.selectFallbackDisplay(displays: [dLowest, dBuiltin], mouseDisplayId: nil)?.displayId == 2)
        #expect(MenuBarAnchorResolver.selectFallbackDisplay(displays: [dLowest], mouseDisplayId: nil)?.displayId == 1)

        // Synthetic descriptor with zero-sized auxiliary areas must not be treated as notched
        let degenerateAux = MenuBarDisplayDescriptor(
            displayId: 8,
            frame: ScreenRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: ScreenRect(x: 0, y: 0, width: 1440, height: 876),
            auxiliaryTopLeftArea: ScreenRect(x: 0, y: 876, width: 0, height: 24),
            auxiliaryTopRightArea: ScreenRect(x: 1440, y: 876, width: 0, height: 24),
            safeAreaTop: 24
        )
        #expect(degenerateAux.hasNotch == false)

        // Narrow notched auxiliaryTopRightArea (width 200 < panelWidth 420) clamps X inside usable area
        let narrowNotched = MenuBarDisplayDescriptor(
            displayId: 9,
            frame: ScreenRect(x: 0, y: 0, width: 600, height: 800),
            visibleFrame: ScreenRect(x: 0, y: 0, width: 600, height: 763),
            auxiliaryTopLeftArea: ScreenRect(x: 0, y: 763, width: 200, height: 37),
            auxiliaryTopRightArea: ScreenRect(x: 400, y: 763, width: 200, height: 37),
            safeAreaTop: 37,
            isBuiltin: true,
            isMain: true
        )
        let clampedRect = MenuBarAnchorResolver.fallbackAnchorRect(on: narrowNotched, panelWidth: 420)
        #expect(clampedRect.midX >= 416.0 && clampedRect.midX <= 584.0)
        #expect(clampedRect.minY == 763.0)
    }

    @Test("MenuBarPanelMachine manages animated open/close tokens, prevents stale close orderOut on rapid reopen, and handles terminate")
    func menuBarPanelAnimatedLifecycleAndTokenSafety() {
        var state = MenuBarPanelState()
        let btnRect = ScreenRect(x: 1420, y: 1086, width: 64, height: 24)
        let anchorMode = PopoverAnchorSessionMode(decision: .statusItem(displayId: 1, buttonRect: btnRect))

        // Invalid .none anchor is a safe no-op
        #expect(MenuBarPanelMachine.reduce(
            &state,
            event: .openRequested(anchorMode: .none, height: 500, animated: true)
        ).isEmpty)
        #expect(state.phase == .closed)

        // Animated open -> .opening(token: 1)
        let openEff = MenuBarPanelMachine.reduce(
            &state,
            event: .openRequested(anchorMode: anchorMode, height: 520.4, animated: true)
        )
        #expect(state.phase == .opening(token: 1))
        #expect(state.measuredHeight == 521.0)
        #expect(state.anchorMode == anchorMode)
        #expect(openEff == [
            .presentPanel(animated: true, token: 1),
            .syncAppPresentationShown,
            .attachDismissMonitors,
        ])

        // Stale openAnimationFinished token is ignored; matching token transitions to .open
        #expect(MenuBarPanelMachine.reduce(&state, event: .openAnimationFinished(token: 99)).isEmpty)
        #expect(state.phase == .opening(token: 1))
        #expect(MenuBarPanelMachine.reduce(&state, event: .openAnimationFinished(token: 1)).isEmpty)
        #expect(state.phase == .open)

        // Animated close -> .closing(token: 2)
        let closeEff = MenuBarPanelMachine.reduce(
            &state,
            event: .closeRequested(animated: true, suppressStatusItemClickUntil: nil)
        )
        #expect(state.phase == .closing(token: 2))
        #expect(state.anchorMode == .none)
        #expect(closeEff == [
            .detachDismissMonitors,
            .syncAppPresentationClosed,
            .dismissPanel(animated: true, token: 2),
        ])

        // Rapid re-open while close animation (token 2) is still running -> .opening(token: 3)
        let reopenEff = MenuBarPanelMachine.reduce(
            &state,
            event: .openRequested(anchorMode: anchorMode, height: 520, animated: true)
        )
        #expect(state.phase == .opening(token: 3))
        #expect(reopenEff == [
            .presentPanel(animated: true, token: 3),
            .syncAppPresentationShown,
            .attachDismissMonitors,
        ])

        // Late close completion for stale token 2 MUST NOT emit .orderOutPanel or close the reopened panel!
        #expect(MenuBarPanelMachine.reduce(&state, event: .closeAnimationFinished(token: 2)).isEmpty)
        #expect(state.phase == .opening(token: 3))

        // Normal close + matching completion emits .orderOutPanel and settles in .closed
        _ = MenuBarPanelMachine.reduce(&state, event: .closeRequested(animated: true, suppressStatusItemClickUntil: nil))
        #expect(state.phase == .closing(token: 4))
        let finishEff = MenuBarPanelMachine.reduce(&state, event: .closeAnimationFinished(token: 4))
        #expect(finishEff == [.orderOutPanel])
        #expect(state.phase == .closed)

        // Non-animated open jumps straight to .open; non-animated close interrupting .closing snaps immediately
        let instantOpen = MenuBarPanelMachine.reduce(
            &state,
            event: .openRequested(anchorMode: anchorMode, height: 480, animated: false)
        )
        #expect(state.phase == .open)
        #expect(instantOpen == [
            .presentPanel(animated: false, token: 5),
            .syncAppPresentationShown,
            .attachDismissMonitors,
        ])
        _ = MenuBarPanelMachine.reduce(&state, event: .closeRequested(animated: true, suppressStatusItemClickUntil: nil))
        #expect(state.phase == .closing(token: 6))
        // Duplicate animated close while closing is a no-op
        #expect(MenuBarPanelMachine.reduce(&state, event: .closeRequested(animated: true, suppressStatusItemClickUntil: nil)).isEmpty)
        // Immediate close (e.g. Space switch) snaps to .closed
        let snapClose = MenuBarPanelMachine.reduce(&state, event: .closeRequested(animated: false, suppressStatusItemClickUntil: nil))
        #expect(state.phase == .closed)
        #expect(snapClose == [.dismissPanel(animated: false, token: 7)])
    }

    @Test("MenuBarPanelMachine guards dismiss events during nested menu tracking, syncs height, and suppresses status-item click bounce")
    func menuBarPanelMenuTrackingHeightAndClickSuppression() {
        var state = MenuBarPanelState()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let pinnedRect = ScreenRect(x: 1411, y: 1086, width: 2, height: 2)
        let fallbackMode = PopoverAnchorSessionMode(
            decision: .fallbackMenuBar(displayId: 1, anchorRect: pinnedRect, reason: .ephemeralMenuBar)
        )

        // Height measured while closed updates stored height without emitting .updatePanelHeight
        #expect(MenuBarPanelMachine.reduce(&state, event: .heightMeasured(440.2)).isEmpty)
        #expect(state.measuredHeight == 441.0)
        // Invalid/NaN/tiny height is ignored
        #expect(MenuBarPanelMachine.reduce(&state, event: .heightMeasured(.nan)).isEmpty)
        #expect(state.measuredHeight == 441.0)

        _ = MenuBarPanelMachine.reduce(
            &state,
            event: .openRequested(anchorMode: fallbackMode, height: 441, animated: false)
        )
        // Height change while open emits .updatePanelHeight (clamped to >= 180)
        #expect(MenuBarPanelMachine.reduce(&state, event: .heightMeasured(120)) == [.updatePanelHeight(180.0)])
        #expect(MenuBarPanelMachine.reduce(&state, event: .heightMeasured(179.7)).isEmpty) // ceil(179.7) == 180.0
        #expect(MenuBarPanelMachine.reduce(&state, event: .heightMeasured(512.2)) == [.updatePanelHeight(513.0)])

        // Nested NSMenu tracking (depth 2) blocks outsideClick, appDeactivated, and escapePressed
        _ = MenuBarPanelMachine.reduce(&state, event: .menuTrackingBegan)
        _ = MenuBarPanelMachine.reduce(&state, event: .menuTrackingBegan)
        #expect(state.activeMenuTrackingDepth == 2)
        #expect(state.isMenuTrackingActive)
        #expect(MenuBarPanelMachine.reduce(&state, event: .outsideClick).isEmpty)
        #expect(MenuBarPanelMachine.reduce(&state, event: .appDeactivated).isEmpty)
        #expect(MenuBarPanelMachine.reduce(&state, event: .escapePressed).isEmpty)

        // Ending one menu still keeps depth == 1 -> still guarded
        _ = MenuBarPanelMachine.reduce(&state, event: .menuTrackingEnded)
        #expect(state.activeMenuTrackingDepth == 1)
        #expect(MenuBarPanelMachine.reduce(&state, event: .outsideClick).isEmpty)

        // Ending second menu unlocks dismiss; extra end clamps safely at 0
        _ = MenuBarPanelMachine.reduce(&state, event: .menuTrackingEnded)
        _ = MenuBarPanelMachine.reduce(&state, event: .menuTrackingEnded)
        #expect(state.activeMenuTrackingDepth == 0)

        let escEff = MenuBarPanelMachine.reduce(&state, event: .escapePressed)
        #expect(escEff.contains(.detachDismissMonitors))
        #expect(escEff.contains(.syncAppPresentationClosed))
        #expect(state.phase == .closing(token: 2))

        // Re-open and close with status-item click suppression window (e.g. resign-key on leftMouseDown)
        _ = MenuBarPanelMachine.reduce(
            &state,
            event: .openRequested(anchorMode: fallbackMode, height: 500, animated: false)
        )
        _ = MenuBarPanelMachine.reduce(
            &state,
            event: .closeRequested(animated: true, suppressStatusItemClickUntil: t0.addingTimeInterval(0.5))
        )
        // Matching closeAnimationFinished preserves suppression window until leftMouseUp arrives
        _ = MenuBarPanelMachine.reduce(&state, event: .closeAnimationFinished(token: 4))
        #expect(state.consumeSuppressedStatusItemClick(at: t0.addingTimeInterval(0.08)) == true)
        // One-shot: second click opens normally
        #expect(state.consumeSuppressedStatusItemClick(at: t0.addingTimeInterval(0.12)) == false)

        // Terminate forces immediate cleanup even if a menu is tracking
        _ = MenuBarPanelMachine.reduce(
            &state,
            event: .openRequested(anchorMode: fallbackMode, height: 500, animated: false)
        )
        _ = MenuBarPanelMachine.reduce(&state, event: .menuTrackingBegan)
        let termEff = MenuBarPanelMachine.reduce(&state, event: .terminate)
        #expect(state.phase == .closed)
        #expect(state.activeMenuTrackingDepth == 0)
        #expect(state.anchorMode == .none)
        #expect(termEff == [
            .detachDismissMonitors,
            .syncAppPresentationClosed,
            .dismissPanel(animated: false, token: 6),
        ])
    }

    @Test("MenuBarAnchorResolver.panelFrame centers under icon, clamps edges/Dock/negative-X, and resizedPanelFrame locks topY & minX")
    func menuBarPanelPlacementAndTopPinnedResize() {
        // 1. Centered under status item vertically centered inside notched 37pt menu bar
        //    (button.minY = 1089.5 is 9.5pt ABOVE visibleFrame.maxY = 1080; panel must clear notch!)
        let anchor = ScreenRect(x: 1180, y: 1089.5, width: 64, height: 22) // midX = 1212
        let frame = MenuBarAnchorResolver.panelFrame(
            anchorRect: anchor,
            hostDisplay: Self.builtinNotchedDisplay,
            panelWidth: 420,
            panelHeight: 540,
            topGap: 6,
            edgeMargin: 8
        )
        #expect(abs(frame.minX - (1212.0 - 210.0)) < 0.01)
        #expect(abs(frame.maxY - (1080.0 - 6.0)) < 0.01) // strictly 6pt below notch/menu bar bottom, not 1089.5 - 6
        #expect(abs(frame.width - 420.0) < 0.01)
        #expect(abs(frame.height - 540.0) < 0.01)

        // 2. Far-right status item clamps cleanly to right edge margin (1728 - 8 - 420 = 1300)
        let farRight = ScreenRect(x: 1680, y: 1080, width: 44, height: 37)
        let clampedRight = MenuBarAnchorResolver.panelFrame(
            anchorRect: farRight,
            hostDisplay: Self.builtinNotchedDisplay,
            panelWidth: 420,
            panelHeight: 500
        )
        #expect(abs(clampedRight.maxX - (1728.0 - 8.0)) < 0.01)
        #expect(abs(clampedRight.maxY - 1074.0) < 0.01)

        // 3. Secondary display on the left (negative X) with left-side Dock (visibleFrame.minX = -1850)
        let leftWithDock = MenuBarDisplayDescriptor(
            displayId: 7,
            frame: ScreenRect(x: -1920, y: 0, width: 1920, height: 1080),
            visibleFrame: ScreenRect(x: -1850, y: 0, width: 1850, height: 1055),
            isBuiltin: false,
            isMain: false
        )
        let leftEdgeAnchor = ScreenRect(x: -1880, y: 1055, width: 40, height: 25)
        let clampedLeft = MenuBarAnchorResolver.panelFrame(
            anchorRect: leftEdgeAnchor,
            hostDisplay: leftWithDock,
            panelWidth: 420,
            panelHeight: 460
        )
        #expect(abs(clampedLeft.minX - (-1850.0 + 8.0)) < 0.01)
        #expect(abs(clampedLeft.maxY - 1049.0) < 0.01)

        // 4. Top-pinned tab resize: minX, width, and maxY stay mathematically invariant across shrink & grow
        let shrunk = MenuBarAnchorResolver.resizedPanelFrame(
            currentFrame: frame,
            newHeight: 380,
            hostDisplay: Self.builtinNotchedDisplay
        )
        #expect(abs(shrunk.minX - frame.minX) < 0.001)
        #expect(abs(shrunk.width - frame.width) < 0.001)
        #expect(abs(shrunk.maxY - frame.maxY) < 0.001)
        #expect(abs(shrunk.height - 380.0) < 0.001)

        let grown = MenuBarAnchorResolver.resizedPanelFrame(
            currentFrame: shrunk,
            newHeight: 620,
            hostDisplay: Self.builtinNotchedDisplay
        )
        #expect(abs(grown.minX - frame.minX) < 0.001)
        #expect(abs(grown.maxY - frame.maxY) < 0.001)
        #expect(abs(grown.height - 620.0) < 0.001)
    }

    @Test("resolveLiveSessionDetail prioritizes SQLite status=9 waiting tool gate and suppresses false doneUnseen on ERROR_MESSAGE faults")
    func waitingGateAndFaultResolutionInvariants() {
        let now: TimeInterval = 1_795_200_000
        let cmdGate = LiveWaitingToolGate(stepIndex: 42, toolName: "run_command", waitingSince: Date(timeIntervalSince1970: now - 30))
        let askGate = LiveWaitingToolGate(stepIndex: 43, toolName: "ask_question", waitingSince: Date(timeIntervalSince1970: now - 5))

        // 1. status=9 tool gate overrides CASCADE_RUN_STATUS_RUNNING + notFullyIdle=true + swarmWorkerBusy=true
        let dbWait = ConversationDBTelemetry(completedSamples: [], activeWaitingToolGate: cmdGate, latestStepIndex: 42)
        let resCmd = SessionLogic.resolveLiveSessionDetail(
            swarmWorkerBusy: true,
            rawStatus: "CASCADE_RUN_STATUS_RUNNING",
            notFullyIdle: true,
            transcriptSummary: nil,
            transcriptFileMtime: now - 10,
            dbTelemetry: dbWait,
            now: now
        )
        #expect(resCmd.status == .waiting)
        #expect(resCmd.waitingFor == "tool confirmation")
        #expect(resCmd.waitingToolName == "run_command")
        #expect(resCmd.hasError == false)

        let dbAsk = ConversationDBTelemetry(completedSamples: [], activeWaitingToolGate: askGate, latestStepIndex: 43)
        let resAsk = SessionLogic.resolveLiveSessionDetail(
            swarmWorkerBusy: false,
            rawStatus: "CASCADE_RUN_STATUS_RUNNING",
            notFullyIdle: true,
            transcriptSummary: nil,
            transcriptFileMtime: now - 5,
            dbTelemetry: dbAsk,
            now: now
        )
        #expect(resAsk.status == .waiting)
        #expect(resAsk.waitingFor == "input needed")
        #expect(resAsk.waitingToolName == "ask_question")

        // 2. Trailing ERROR_MESSAGE (step_type=17, status=3) produces hasError=true and NEVER triggers DoneUnseenState
        let fault = LiveStepFault(stepIndex: 50, stepType: 17, status: 3, shortReason: "STREAM ERROR")
        let dbFault = ConversationDBTelemetry(completedSamples: [], trailingFault: fault, latestStepIndex: 50)
        let resFault = SessionLogic.resolveLiveSessionDetail(
            swarmWorkerBusy: false,
            rawStatus: "CASCADE_RUN_STATUS_IDLE",
            notFullyIdle: false,
            transcriptSummary: nil,
            transcriptFileMtime: now - 2,
            dbTelemetry: dbFault,
            now: now
        )
        #expect(resFault.status == .idle)
        #expect(resFault.hasError == true)
        #expect(resFault.faultReason == "STREAM ERROR")

        var doneState = DoneUnseenState()
        doneState.step(sessions: [SessionInfo(pid: 10, sessionId: "cid-1", cwd: "/tmp", status: .busy)], now: now - 10)
        doneState.step(sessions: [
            SessionInfo(pid: 10, sessionId: "cid-1", cwd: "/tmp", status: resFault.status,
                        hasError: resFault.hasError, faultReason: resFault.faultReason)
        ], now: now)
        #expect(doneState.anyUnseen == false)
        #expect(doneState.ids.isEmpty)

        // 3. DB strictly newer & clean overrides stale transcript error fallback
        let staleTxErr = TranscriptSummary(
            title: nil, instruction: nil, lastStepType: .errorMessage, lastStepStatus: .done,
            lastStepAt: Date(timeIntervalSince1970: now - 60), lastStepIndex: 50
        )
        let dbNewClean = ConversationDBTelemetry(completedSamples: [], trailingFault: nil, latestStepIndex: 52)
        let resClean = SessionLogic.resolveLiveSessionDetail(
            swarmWorkerBusy: false,
            rawStatus: "CASCADE_RUN_STATUS_IDLE",
            notFullyIdle: false,
            transcriptSummary: staleTxErr,
            transcriptFileMtime: now - 60,
            dbTelemetry: dbNewClean,
            now: now
        )
        #expect(resClean.status == .idle)
        #expect(resClean.hasError == false)

        // 4. Transcript fallback triggers hasError when DB is nil
        let resTxFallback = SessionLogic.resolveLiveSessionDetail(
            swarmWorkerBusy: false,
            rawStatus: "CASCADE_RUN_STATUS_IDLE",
            notFullyIdle: false,
            transcriptSummary: staleTxErr,
            transcriptFileMtime: now - 5,
            dbTelemetry: nil,
            now: now
        )
        #expect(resTxFallback.status == .idle)
        #expect(resTxFallback.hasError == true)
        #expect(resTxFallback.faultReason == "STEP ERROR")
    }
}
