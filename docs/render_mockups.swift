// Render Keel SwiftUI views with synthetic data via ImageRenderer.
// From the repository root (zsh):
//   sources=(Sources/*.swift)
//   swiftc -target "$(uname -m)-apple-macosx13.0" -warnings-as-errors ${sources:#Sources/main.swift} docs/render_*.swift \
//     -framework Cocoa -framework Carbon -framework Security -framework UserNotifications -lsqlite3 -o /tmp/keel-render-mockups
//   /tmp/keel-render-mockups --pila "$outputDir"  # or --dark-pila / --notch-pila
//   rm -f /tmp/keel-render-mockups
import SwiftUI
import AppKit
import Combine

// The static PLAN and polar TIME views read Date() internally. Scope their
// clock to the P0-A captures (2026-12-28 21:00:40–41 CST), including the
// 24 ms between quota sampling and display. Subsecond precision matters:
// one provider records whole-second ISO timestamps, the others retain ms.
// This file is built only into the gallery, never the app or KeelCore.
private enum GalleryClock {
    @TaskLocal static var instant: Date?
    static let classic = Date(timeIntervalSince1970: 1_798_462_840.927)
    static let instrument = Date(timeIntervalSince1970: 1_798_462_841.329)
    static var sample: Date { instant?.addingTimeInterval(-0.024) ?? .now }

    // timeAgo uses Foundation.timeIntervalSinceNow, which always reads the
    // system clock. Preserve sample age when formatting the gallery footer.
    static func wallRelative(_ date: Date) -> Date {
        guard let instant else { return date }
        return .now.addingTimeInterval(date.timeIntervalSince(instant))
    }
}

public extension Date {
    init() { self = GalleryClock.instant ?? .now }
}

// ── synthetic data builders ──
func m(_ id: String, _ name: String, _ cost: Double, _ msgs: Int,
       _ i: Int, _ o: Int, _ cr: Int, _ cw: Int = 0) -> ModelUsage {
    ModelUsage(id: id, name: name, cost: cost, messages: msgs,
               inputTokens: i, outputTokens: o, cacheRead: cr, cacheWrite: cw)
}

// Keep the gallery on a single reporting date, with a complete week available for Time.
let demoDate = AppDate.gregorian.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 22))!
let demoSources: Set<AgentSource> = [.antigravity, .codex, .claudeCode]

private func dailyMock(_ source: AgentSource, codexWorkspace: String, fiveWorkspaces: Bool) -> [DailyUsage] {
    let models: [ModelUsage]
    let workspaces: [(String, Double)]
    switch source {
    case .antigravity:
        models = [
            m("carbon", "Carbon", 108.6, 390, 9_200_000, 510_000, 64_200_000),
            m("hydrogen", "Hydrogen", 56.8, 135, 3_200_000, 310_000, 24_600_000),
            m("neon", "Neon", 31.4, 148, 2_850_000, 210_000, 16_400_000),
            m("argon", "Argon", 24.2, 112, 2_250_000, 145_000, 12_800_000),
            m("flash", "Flash", 4.2, 164, 2_400_000, 140_000, 9_800_000),
        ]
        workspaces = [("Keel", 0.55), ("hyperframes", 0.32), ("mia", 0.13)]
    case .codex:
        models = [
            m("gpt_sol", "GPT Sol", 68.4, 186, 3_204_061, 344_513, 42_542_848),
            m("gpt_astra", "GPT Astra", 18.2, 51, 863_834, 95_342, 11_531_264),
        ]
        workspaces = [("Keel", 0.68), (codexWorkspace, 0.32)]
    case .claudeCode:
        models = [m("claude_opus", "Claude Opus", 48.6, 94, 1_410_000, 238_000, 23_200_000, 420_000)]
        workspaces = fiveWorkspaces
            ? [("mia", 0.52), ("hyperframes", 0.28), ("CCCostMonitor", 0.20)]
            : [("mia", 0.72), ("hyperframes", 0.28)]
    }
    let weights = [42, 88, 124, 76, 35, 16, 118, 84, 143, 94, 168, 46, 23, 132, 85, 108]
    return weights.enumerated().map { index, weight in
        let scale = Double(weight) / 200
        let rows = models.enumerated().map { offset, model in
            let factor = scale * (0.7 + Double((index * 5 + offset * 3 + source.maskBit) % 7) / 10)
            func scaled(_ n: Int) -> Int { Int((Double(n) * factor).rounded()) }
            return m(model.id, model.name, model.cost * factor, scaled(model.messages), scaled(model.inputTokens),
                     scaled(model.outputTokens), scaled(model.cacheRead), scaled(model.cacheWrite))
        }
        let cost = rows.reduce(0) { $0 + $1.cost }
        let tokens = rows.reduce(0) { $0 + $1.totalTokens }
        var remaining = tokens
        let usage = workspaces.enumerated().map { offset, item in
            let count = offset == workspaces.count - 1 ? remaining : Int(Double(tokens) * item.1)
            remaining -= count
            return WorkspaceUsage(name: item.0, cost: cost * item.1, tokens: count, sessions: max(1, Int(item.1 * scale * 10)))
        }
        let cliffEvents = [2: 1, 6: 2, 10: 3, 13: 1, 15: 2]
        let cliffs = source == .antigravity ? cliffEvents[index, default: 0] : 0
        return DailyUsage(dateString: String(format: "2026-12-%02d", index + 1), day: index + 1, cost: cost,
                          totalTokens: tokens, models: rows, cacheCliffs: cliffs,
                          cacheCliffCost: Double(cliffs) * 0.85, workspaces: usage)
    }
}

func iv(_ sh: Double, _ eh: Double, _ model: String?) -> ActiveInterval {
    ActiveInterval(startSec: Int(sh * 3600), endSec: Int(eh * 3600), model: model)
}

private func timeMock() -> (time: TimeData, year: [String: Int], overlaps: Bool) {
    let cal = AppDate.gregorian
    var bySource: [AgentSource: [String: DayTimeUsage]] = [:]
    let yearStart = cal.date(from: DateComponents(year: 2026, month: 1, day: 1))!
    for offset in 0..<cal.ordinality(of: .day, in: .year, for: demoDate)! {
        let date = cal.date(byAdding: .day, value: offset, to: yearStart)!
        let key = AppDate.dayKey(date)
        let weekday = cal.component(.weekday, from: date)
        let weekend = weekday == 1 || weekday == 7
        let noise = Double((offset * 53 + offset / 7 * 17) % 100) / 100
        if key < "2026-12-01" && ((weekend && noise < 0.45) || offset % 31 == 0) { continue }
        let load = (0.25 + 0.75 * Double(offset) / 350) * (0.36 + noise * 0.69) * (weekend ? 0.42 : 1)
        let start = (weekend ? 10.5 : 8.5) + noise * 1.6
        let afternoon = 13.1 + noise
        let morning = iv(start, start + 2.7 * load, offset % 3 == 0 ? "neon" : "carbon")
        let coding = iv(afternoon, afternoon + 2.3 * load, "hydrogen")
        let relay = iv(afternoon + 1.8 * load, afternoon + 4.9 * load, offset % 2 == 0 ? "gpt_sol" : "gpt_astra")
        let review = iv(19.7 + noise, 19.7 + noise + 1.5 * load, "claude_opus")
        bySource[.antigravity, default: [:]][key] = ExternalParsersLogic.unionDayIntervals([morning, coding])
        bySource[.codex, default: [:]][key] = ExternalParsersLogic.unionDayIntervals([relay])
        bySource[.claudeCode, default: [:]][key] = ExternalParsersLogic.unionDayIntervals([review])
    }
    let merged = ExternalParsersLogic.combineAttributedTimeDays(AgentSource.allCases.compactMap { bySource[$0] })
    let month = merged.days.filter { $0.key.hasPrefix("2026-12-") }
    return (TimeData(gapMinutes: 10, days: month), merged.days.mapValues(\.totalSeconds), merged.hasMergedOverlaps)
}

@MainActor
private func makeDemoScan(epoch: UInt64, singleRelay: Bool) -> SessionScan {
    let nowDate = Date()
    let nowMs = nowDate.timeIntervalSince1970 * 1000
    let keelWorkspace = "/Users/demo/Developer/Keel"
    let mia  = "/Users/demo/Developer/mia"
    let hf   = "/Users/demo/Developer/hyperframes"

    let parentKey = SessionKey(source: .antigravity, rawId: "a1aa0001-0000-0000-0000-000000000001")
    let childKey = SessionKey(source: .codex, rawId: "019cf5a1-cdx-run-0001")
    let drainingKey = SessionKey(source: .codex, rawId: "019cf5a1-cdx-drain-0002")
    let hfWaitKey = SessionKey(source: .antigravity, rawId: "b2bb0001-0000-0000-0000-000000000001")
    let hfErrKey = SessionKey(source: .antigravity, rawId: "b2bb0002-0000-0000-0000-000000000002")
    let miaClaudeKey = SessionKey(source: .claudeCode, rawId: "c3cc0001-0000-0000-0000-000000000001")

    var rawSessions: [SessionInfo] = [
        SessionInfo(
            pid: 6101, sessionId: parentKey.rawId, cwd: keelWorkspace, status: .busy,
            waitingFor: nil, startedAt: nowMs - 7_200_000, updatedAt: nowMs - 12_000, statusUpdatedAt: nowMs - 12_000,
            version: "1.6.0", kind: "cli", entrypoint: "cli", isInternal: false, parentSessionId: nil,
            swarmWorkerCount: 2, source: .antigravity,
            liveActivity: "Checking session replay and live telemetry"
        ),
        SessionInfo(
            pid: 6108, sessionId: childKey.rawId, cwd: keelWorkspace, status: .busy,
            waitingFor: nil, startedAt: nowMs - 240_000, updatedAt: nowMs - 4_000, statusUpdatedAt: nowMs - 4_000,
            version: "0.42.0", kind: "codex-exec", entrypoint: "codex", isInternal: false, parentSessionId: nil,
            source: .codex, liveActivity: "Edit the radar layout"
        ),
        SessionInfo(
            pid: 6109, sessionId: drainingKey.rawId, cwd: keelWorkspace, status: .idle,
            waitingFor: nil, startedAt: nowMs - 300_000, updatedAt: nowMs - 8_000, statusUpdatedAt: nowMs - 8_000,
            version: "0.42.0", kind: "codex-exec", entrypoint: "codex", isInternal: false, parentSessionId: nil,
            source: .codex, liveActivity: "Completed lint check"
        ),
        SessionInfo(
            pid: 6201, sessionId: hfWaitKey.rawId, cwd: hf, status: .waiting,
            waitingFor: "tool confirmation", startedAt: nowMs - 3_600_000, updatedAt: nowMs - 90_000, statusUpdatedAt: nowMs - 90_000,
            version: "1.6.0", kind: "cli", entrypoint: "cli", isInternal: false, parentSessionId: nil,
            waitingToolName: "run_command", source: .antigravity
        ),
        SessionInfo(
            pid: 6202, sessionId: hfErrKey.rawId, cwd: hf, status: .idle,
            waitingFor: nil, startedAt: nowMs - 4_200_000, updatedAt: nowMs - 600_000, statusUpdatedAt: nowMs - 600_000,
            version: "1.6.0", kind: "desktop", entrypoint: "antigravity", isInternal: false, parentSessionId: nil,
            hasError: true, faultReason: "429 RATE LIMIT", source: .antigravity
        ),
        SessionInfo(
            pid: 6301, sessionId: miaClaudeKey.rawId, cwd: mia, status: .idle,
            waitingFor: nil, startedAt: nowMs - 1_800_000, updatedAt: nowMs - 300_000, statusUpdatedAt: nowMs - 300_000,
            version: "1.0.24", kind: "cli", entrypoint: "claude", isInternal: false, parentSessionId: nil,
            source: .claudeCode
        ),
    ]

    var manifests: [DelegationManifestRecord] = [
        DelegationManifestRecord(
            jobId: "ui-radar-fix",
            parentConversationId: parentKey.rawId,
            rootConversationId: parentKey.rawId,
            parentSource: .antigravity,
            childSource: .codex,
            childThreadId: childKey.rawId,
            childPid: 6108,
            workDir: keelWorkspace,
            isWorktree: false,
            title: singleRelay ? "Radar review" : "Radar beacon hover isolation",
            model: "gpt-5.4",
            effort: "high",
            round: 1,
            state: .running,
            lastEventAt: nowDate.addingTimeInterval(-4),
            startedAt: nowDate.addingTimeInterval(-240),
            takeoverCommand: "agy2codex takeover ui-radar-fix",
            harness: "agy2codex"
        ),
        DelegationManifestRecord(
            jobId: "replay-verify",
            parentConversationId: parentKey.rawId,
            rootConversationId: parentKey.rawId,
            parentSource: .antigravity,
            childSource: .codex,
            childThreadId: "019cf5a1-cdx-wait-0003",
            workDir: keelWorkspace,
            isWorktree: true,
            title: "Review replay badge wording",
            model: "gpt-5.4",
            effort: "medium",
            round: 2,
            state: .needParentInput,
            lastEventAt: nowDate.addingTimeInterval(-18),
            startedAt: nowDate.addingTimeInterval(-180),
            harness: "agy2codex"
        ),
        // Draining completed record within 30s teardown window (folded & quiet by contract)
        DelegationManifestRecord(
            jobId: "lint-pass",
            parentConversationId: parentKey.rawId,
            rootConversationId: parentKey.rawId,
            parentSource: .antigravity,
            childSource: .codex,
            childThreadId: drainingKey.rawId,
            childPid: 6109,
            workDir: keelWorkspace,
            title: "Run Swift parity checks",
            round: 1,
            state: .done,
            lastEventAt: nowDate.addingTimeInterval(-8),
            startedAt: nowDate.addingTimeInterval(-300),
            endedAt: nowDate.addingTimeInterval(-8),
            harness: "agy2codex"
        ),
    ]

    // The single-screen Live fixture keeps one RUN relay, one WAIT and one DONE.
    // Reconcile the scan normally so header counts and the Path use the same rows.
    if singleRelay {
        rawSessions.removeAll { $0.sessionKey == hfErrKey }
        manifests.removeAll { $0.state == .needParentInput }
    }
    let pids = Set(rawSessions.map(\.pid))
    let resolution = SessionLogic.reconcileDelegationsDetailed(
        sessions: rawSessions,
        manifests: manifests,
        alivePids: pids,
        authorizedOrphanSources: [.codex, .claudeCode],
        now: nowDate.timeIntervalSince1970
    )
    let ctxByKey: [SessionKey: SessionContextSnapshot] = [
        parentKey: SessionContextSnapshot.make(
            model: "gemini-4-carbon", usedTokens: 455_000, cacheHitRatio: 0.84,
            runtimeContextLimit: 512_000, lastPlannerTurnAt: nowDate.addingTimeInterval(-55), now: nowDate, compactionCount: 1),
        hfWaitKey: SessionContextSnapshot.make(
            model: "claude-opus-5-5-high", usedTokens: 690_000, cacheHitRatio: 0.72,
            runtimeContextLimit: 840_000, lastPlannerTurnAt: nowDate.addingTimeInterval(-225), now: nowDate),
        hfErrKey: SessionContextSnapshot.make(
            model: "gemini-4-hydrogen", usedTokens: 472_000, cacheHitRatio: 0.81,
            runtimeContextLimit: 512_000, lastPlannerTurnAt: nowDate.addingTimeInterval(-420), now: nowDate),
        miaClaudeKey: SessionContextSnapshot.make(
            model: "claude-sonnet-4-6", usedTokens: 165_000, cacheHitRatio: 0.88,
            runtimeContextLimit: 200_000, lastPlannerTurnAt: nowDate.addingTimeInterval(-40), now: nowDate),
    ]
    return SessionScan(
        scannedAt: nowDate.timeIntervalSince1970,
        sessions: resolution.sessions,
        resolution: resolution,
        labels: [keelWorkspace: "Keel", mia: "mia", hf: "hyperframes"],
        anyDoneUnseen: true, doneUnseenIds: [miaClaudeKey.rawId], doneUnseenKeys: [miaClaudeKey],
        titlesByKey: [
            parentKey: "Verify session replay",
            hfWaitKey: "Review motion keyframes",
            hfErrKey: "Deterministic GSAP seek adapter",
            miaClaudeKey: "Compare recipe nutrition estimates",
        ],
        instructionsByKey: [
            parentKey: "Checking session replay and live telemetry",
            hfWaitKey: "Approve export",
            hfErrKey: "Check frame zero",
            miaClaudeKey: "Benchmark structured output latency",
        ],
        contextSnapshotsByKey: ctxByKey,
        enabledSources: demoSources, sourceAuthEpoch: epoch,
        rawObservedSessions: rawSessions, delegationManifests: manifests, alivePids: pids
    )
}

@MainActor
private func publishPreview(_ scan: SessionScan, to sessions: SessionStore) {
    // SessionStore has no public preview setter for its atomic snapshot. Feed the
    // synthetic scan through the existing monitor callback without starting it.
    guard let monitor = Mirror(reflecting: sessions).children.compactMap({ $0.value as? SessionMonitor }).first,
          let publish = Mirror(reflecting: monitor).descendant("onChange") as? (SessionScan) -> Void else {
        fatalError("SessionMonitor preview callback unavailable")
    }
    publish(scan)
}

@MainActor
func populateSessions(_ s: UsageStore) {
    let sessions = s.sessionStore
    publishPreview(makeDemoScan(epoch: sessions.liveSnapshot.sourceAuthEpoch,
                                singleRelay: s.visualMode == .pila && s.selectedTab == .session), to: sessions)
    precondition(sessions.activeRelayEdges.contains { $0.from == .antigravity && $0.to == .codex })
    precondition(sessions.filteredLiveCount > 0 && sessions.sourceLiveStatuses.count == demoSources.count)
    let now = Date()
    s.sessionStore.liveTPS = LiveTPSSnapshot(
        currentTPS: 142.6,
        peakTPS: 168.4,
        perSessionTPS: [
            "a1aa0001-0000-0000-0000-000000000001": 94.2,
            "019cf5a1-cdx-run-0001": 48.4,
        ],
        sparkline: [32, 53, 47, 67, 81, 71, 44, 52, 68, 84, 79, 96, 118, 134, 152, 168.4, 156, 138, 146, 142.6],
        isWorking: true,
        shouldShowInNotch: true,
        shouldShowInMenuBar: true,
        activeSubagentCount: 2,
        activeGeneratingCount: 2,
        thinkingSessionCount: 0
    )

    // Populate Black Box Replay mission with SQLite Phase Anatomy (THINK 36%, TTFT/DEC/TOOL, ERR span)
    let coordAnatomy = ReplayPhaseAnatomy(
        ttftSec: 64, decodeSec: 112, toolSec: 42, gateWaitSec: 7.3,
        thinkingTokens: 18_400, responseTokens: 32_600, dominantToolName: "run_command", errorStepCount: 0, checkpointCount: 1
    )
    let workerAnatomy = ReplayPhaseAnatomy(
        ttftSec: 98, decodeSec: 158, toolSec: 96, gateWaitSec: 0,
        thinkingTokens: 21_200, responseTokens: 37_800, dominantToolName: "edit_file", errorStepCount: 2, checkpointCount: 0
    )
    let verifyAnatomy = ReplayPhaseAnatomy(
        ttftSec: 52, decodeSec: 72, toolSec: 47, gateWaitSec: 0,
        thinkingTokens: 8_600, responseTokens: 16_400, dominantToolName: "run_command", errorStepCount: 0, checkpointCount: 0
    )
    let missionAnatomy = ReplayPhaseAnatomy(
        ttftSec: 214, decodeSec: 342, toolSec: 185, gateWaitSec: 7.3,
        thinkingTokens: 48_200, responseTokens: 86_800, dominantToolName: "run_command", errorStepCount: 2, checkpointCount: 1
    )
    let tracks: [ReplayTrack] = [
        ReplayTrack(
            id: "a1aa0001-0000-0000-0000-000000000001", name: "coordinator", roleLabel: "COORD", kind: .root,
            parentTrackId: nil, depth: 0, modelClass: .carbon,
            segments: [
                ReplaySegment(id: "c::0", kind: .work, startSec: 0, endSec: 95, stepCount: 12, estimatedCostUSD: 3.20, thinkingTokens: 9_200, ttftSec: 32, decodeSec: 54, toolName: "swarm"),
                ReplaySegment(id: "c::1", kind: .work, startSec: 190, endSec: 310, stepCount: 14, estimatedCostUSD: 4.10, thinkingTokens: 9_200, ttftSec: 32, decodeSec: 58, toolName: "run_command"),
            ],
            totalTokens: 1_850_000, outputTokens: 51_000, estimatedCostUSD: 7.30, retryCount: 0, retryWasteUSD: 0, anatomy: coordAnatomy
        ),
        ReplayTrack(
            id: "w-live-sensor", name: "live-sensor", roleLabel: "WORKER", kind: .swarmWorker,
            parentTrackId: "a1aa0001-0000-0000-0000-000000000001", depth: 1, modelClass: .neon,
            segments: [
                ReplaySegment(
                    id: "w1::0", kind: .work, startSec: 20, endSec: 145, stepCount: 18, estimatedCostUSD: 5.40,
                    thinkingTokens: 14_000, ttftSec: 60, decodeSec: 95, toolName: "edit_file",
                    digest: ReplayStepDigest(
                        editedFiles: ["Sources/SessionMonitor.swift", "Sources/Core_LiveTelemetry.swift", "Sources/NotchView.swift"],
                        readFiles: ["Sources/Core_Replay.swift"],
                        commands: ["swift test"],
                        toolCounts: [ReplayToolCallCount(name: "edit_file", count: 6), ReplayToolCallCount(name: "read_file", count: 4)]
                    )
                ),
                ReplaySegment(
                    id: "w1::1", kind: .retryLoop, startSec: 148, endSec: 195, stepCount: 3, errorCount: 2, estimatedCostUSD: 1.15,
                    thinkingTokens: 2_800, ttftSec: 18, decodeSec: 22, toolName: "run_command", isError: true,
                    digest: ReplayStepDigest(
                        editedFiles: ["Sources/QuotaService.swift", "Sources/Core_UIState.swift"],
                        commands: ["bash scripts/check.sh"],
                        toolCounts: [ReplayToolCallCount(name: "run_command", count: 3), ReplayToolCallCount(name: "edit_file", count: 2)],
                        errorCategory: "EXIT_ERROR"
                    )
                ),
                ReplaySegment(
                    id: "w1::2", kind: .work, startSec: 198, endSec: 280, stepCount: 11, estimatedCostUSD: 3.15,
                    thinkingTokens: 4_400, ttftSec: 20, decodeSec: 41, toolName: "edit_file",
                    digest: ReplayStepDigest(
                        editedFiles: ["Sources/SessionMonitor.swift"],
                        toolCounts: [ReplayToolCallCount(name: "edit_file", count: 3)]
                    )
                ),
            ],
            totalTokens: 2_420_000, outputTokens: 59_000, estimatedCostUSD: 9.70, retryCount: 2, retryWasteUSD: 1.15, anatomy: workerAnatomy
        ),
        ReplayTrack(
            id: "w-verifier", name: "e2e-verifier", roleLabel: "VERIFY", kind: .swarmWorker,
            parentTrackId: "a1aa0001-0000-0000-0000-000000000001", depth: 1, modelClass: .claude,
            segments: [
                ReplaySegment(id: "w2::0", kind: .verify, startSec: 165, endSec: 325, stepCount: 15, estimatedCostUSD: 4.80, thinkingTokens: 8_600, ttftSec: 52, decodeSec: 72, toolName: "run_command"),
            ],
            totalTokens: 1_120_000, outputTokens: 25_000, estimatedCostUSD: 4.80, retryCount: 0, retryWasteUSD: 0, anatomy: verifyAnatomy
        ),
    ]
    let beams: [ReplayBeamEvent] = [
        ReplayBeamEvent(id: "b1", timestampSec: 18, fromTrackId: "a1aa0001-0000-0000-0000-000000000001", toTrackId: "w-live-sensor", kind: .spawn, summary: "spawn live-sensor"),
        ReplayBeamEvent(id: "b2", timestampSec: 162, fromTrackId: "a1aa0001-0000-0000-0000-000000000001", toTrackId: "w-verifier", kind: .spawn, summary: "spawn e2e-verifier"),
        ReplayBeamEvent(id: "b3", timestampSec: 282, fromTrackId: "w-live-sensor", toTrackId: "a1aa0001-0000-0000-0000-000000000001", kind: .boardPost, summary: "done"),
    ]
    let replayTL = ReplayTimeline(
        id: "a1aa0001-0000-0000-0000-000000000001",
        title: "Swarm coordinator for Keel telemetry",
        workspaceLabel: "Keel",
        topology: .swarm,
        dateLabel: "2026-12-02",
        totalDurationSec: 330,
        tracks: tracks,
        beams: beams,
        totalCostUSD: 21.80,
        totalTokens: 5_390_000,
        retryWasteUSD: 1.15,
        retryWastePercent: 5,
        humanWaitSec: 0,
        humanWaitPercent: 0,
        totalRetryLoops: 1,
        anatomy: missionAnatomy
    )
    let missionSum = ReplayMissionSummary(
        id: replayTL.id, title: replayTL.title, workspaceLabel: replayTL.workspaceLabel,
        topology: .swarm, startedAt: now.timeIntervalSince1970 - 330, lastActiveAt: now.timeIntervalSince1970,
        durationSec: 330, trackCount: tracks.count, stepCount: 73, isLive: true
    )
    s.sessionStore.replayState = ReplayStoreState(
        indexPhase: .loaded([missionSum], loadedAt: now),
        timelinePhase: .loaded(replayTL),
        selectedMissionId: replayTL.id
    )
}

func resetIn(_ hours: Double) -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f.string(from: Date().addingTimeInterval(hours * 3600))
}

func scopedCap(_ id: String?, _ model: String, used: Double, resetHours: Double) -> OAuthUsageLimit {
    OAuthUsageLimit(kind: "weekly_scoped", group: "weekly", percent: used,
                    resets_at: resetIn(resetHours),
                    scope: OAuthLimitScope(model: OAuthLimitModel(id: id, display_name: model)),
                    is_active: true)
}

func unobservedCodexQuota(_ nowTs: Date) -> OAuthUsage {
    let codexAuthOnlyUsage = CodexQuotaParser.buildCodexQuotaUsage(
        rateLimits: [:],
        authPlanTier: "ChatGPT Pro",
        authEmail: "demo@openai.demo",
        hasAuth: true,
        now: nowTs
    )!
    return OAuthUsage(
        codex: codexAuthOnlyUsage,
        five_hour: OAuthUsageWindow(utilization: 0),
        planTier: codexAuthOnlyUsage.planTier,
        planSnapshot: PlanQuotaSnapshot(codex: codexAuthOnlyUsage, planTier: codexAuthOnlyUsage.planTier)
    )
}

func externalQuotas(_ nowTs: Date, includeAccountWeek: Bool = true) -> (codex: OAuthUsage, claude: OAuthUsage) {
    let codexObservedUsage = CodexQuotaParser.buildCodexQuotaUsage(
        rateLimits: [
            "codex": CodexRateLimitEntry(
                limitId: "codex", planType: "plus",
                primary: .init(usedPercent: 34, windowMinutes: 300, resetsAtEpoch: nowTs.timeIntervalSince1970 + 3.1 * 3600),
                secondary: .init(usedPercent: 19, windowMinutes: 10080, resetsAtEpoch: nowTs.timeIntervalSince1970 + 112 * 3600),
                eventTimestamp: nowTs.timeIntervalSince1970 - 120
            ),
        ],
        authPlanTier: "ChatGPT Plus",
        authEmail: "demo@openai.demo",
        hasAuth: true,
        now: nowTs
    )!
    let codexQuota = OAuthUsage(
        codex: codexObservedUsage,
        five_hour: OAuthUsageWindow(utilization: 0),
        planTier: codexObservedUsage.planTier,
        planSnapshot: PlanQuotaSnapshot(codex: codexObservedUsage, planTier: codexObservedUsage.planTier)
    )
    let claudePlanSnap = PlanQuotaSnapshot(
        fiveHour: PlanQuotaWindowInput(label: "Claude · 5h", utilization: 58, resetsAt: nowTs.addingTimeInterval(1.7 * 3600), durationSeconds: QuotaPaceLogic.fiveHourWindowSeconds, durationTag: "5H"),
        sevenDay: includeAccountWeek ? PlanQuotaWindowInput(label: "Claude · 7d", utilization: 41, resetsAt: nowTs.addingTimeInterval(96 * 3600), durationSeconds: QuotaPaceLogic.sevenDayWindowSeconds, durationTag: "7D") : nil,
        sevenDaySonnet: PlanQuotaWindowInput(label: "Sonnet · 7d", utilization: 29, resetsAt: nowTs.addingTimeInterval(96 * 3600), durationSeconds: QuotaPaceLogic.sevenDayWindowSeconds, durationTag: "7D"),
        planTier: "Claude Max",
        accountEmail: "demo@anthropic.demo",
        hasExtraUsageEnabled: true
    )
    let claudeQuota = OAuthUsage(
        five_hour: OAuthUsageWindow(utilization: 58, resets_at: resetIn(1.7), label: "Claude · 5h"),
        seven_day: includeAccountWeek ? OAuthUsageWindow(utilization: 41, resets_at: resetIn(96), label: "Claude · Weekly") : OAuthUsageWindow(utilization: 0),
        extra_usage: OAuthExtraUsage(is_enabled: true, used_credits: 4850, monthly_limit: 20000),
        seven_day_sonnet: OAuthUsageWindow(utilization: 29, resets_at: resetIn(96), label: "Sonnet · Weekly"),
        limits: nil,
        accountEmail: "demo@anthropic.demo",
        planTier: "Claude Max",
        planSnapshot: claudePlanSnap
    )
    return (codexQuota, claudeQuota)
}

@MainActor
func makeStore(
    tab: DisplayTab,
    range: TimeRange = .week,
    notch: Bool = false,
    preset: TelemetryThemePreset = .monolith,
    visualMode: TelemetryVisualMode = .instrument,
    geminiUsed: Double = 22,
    claudeUsed: Double = 64,
    codexWorkspace: String = "Yab",
    fiveWorkspaces: Bool = false,
    usageSources: Set<AgentSource> = demoSources
) -> UsageStore {
    let s = UsageStore(nowProvider: { demoDate }, enabledExternalSourcesOverride: [],
                       syncEnabledOverride: false, skipInitialSystemProbes: true)
    s.menuBarMetric = .followTab
    s.selectedPeriodScope = .month
    s.updateService.setPreviewState(UpdateCheckerState(currentVersion: SemanticVersion(major: 1, minor: 0, patch: 0)))
    s.language = .en
    s.themePreset = preset
    s.visualMode = visualMode
    s.pilaIncreasedContrast = false
    s.displayMode = notch ? .notch : .menubar
    s.hasOAuthToken = true
    s.selectedTab = tab
    let dailyBySource = AgentSource.allCases.filter(usageSources.contains).map {
        (source: $0, daily: dailyMock($0, codexWorkspace: codexWorkspace, fiveWorkspaces: fiveWorkspaces))
    }
    let merged = ExternalParsersLogic.combineAttributedDailyBreakdowns(dailyBySource)
    func period(from firstKey: String) -> (PeriodUsage, UsageSourceBreakdown) {
        let inputs = dailyBySource.map { item in
            let days = item.daily.filter { $0.dateString >= firstKey }
            let usage = ExternalParsersLogic.periodUsageFromDailyPreservingWorkspaces(days)
            return ExternalParsersLogic.SourcePeriodInput(source: item.source, period: usage, isAvailable: true)
        }
        let result = ExternalParsersLogic.combineAttributedPeriodUsages(inputs)
        precondition(result.breakdown.isConserved(against: result.period))
        return (result.period, result.breakdown)
    }
    let calendar = s.currentCalendarIdentity()
    let (today, todaySplit) = period(from: calendar.localDayKey)
    let (week, weekSplit) = period(from: calendar.weekStartDayKey)
    let (month, monthSplit) = period(from: calendar.yearMonthKey)
    let activity = timeMock()
    let workspaceCount = (codexWorkspace == "Yab" ? 4 : 3) + (fiveWorkspaces ? 1 : 0)
    if usageSources == demoSources {
        precondition(activity.overlaps && month.models.count == 8 && month.workspaces.count == workspaceCount)
    }
    s.today = today
    s.week = week
    s.month = month
    s.currentMonthData = month
    s.dailyBreakdown = merged.daily
    s.lastUpdate = Date()
    s.currentTimeData = activity.time
    s.viewingTimeData = activity.time
    s.yearTimeDays = activity.year
    s.timeRange = range
    s.selectedWeekMonday = TimeLogic.date(fromDayKey: "2026-12-07")
    s.currentMonthLoadPhase = .loaded(CurrentMonthBundle(
        today: today, week: week, month: month, dailyBreakdown: merged.daily, time: activity.time
    ))
    s.yearLoadPhase = .loaded(activity.year)
    let nowTs = GalleryClock.sample
    let quotas = externalQuotas(nowTs)
    s.setPreviewMultiSource(
        state: DataSourceSelectionState(enabledSources: demoSources, activeSources: usageSources),
        hasLocalData: [.antigravity: true, .codex: true, .claudeCode: true],
        quotas: [
            .codex: .ready(snapshot: quotas.codex, source: .live, updatedAt: nowTs, notice: .none),
            .claudeCode: .ready(snapshot: quotas.claude, source: .live, updatedAt: nowTs, notice: .none),
        ],
        currentAttributions: [.today: todaySplit, .week: weekSplit, .month: monthSplit.withDailyModelSources(merged.dailyModelSources)],
        currentTimeHasMergedOverlaps: activity.overlaps,
        currentDailyModelSources: merged.dailyModelSources
    )
    s.isLoading = false
    s.workspaceGitOutcomes = [
        "Keel": WorkspaceGitOutcome(workspaceName: "Keel", status: .gitRepo, commitCount: 18, insertions: 2420, deletions: 680),
        "hyperframes": WorkspaceGitOutcome(workspaceName: "hyperframes", status: .gitRepo, commitCount: 0, insertions: 0, deletions: 0, hasUncommittedChanges: true),
        "mia": WorkspaceGitOutcome(workspaceName: "mia", status: .nonGitDirectory),
        "Yab": WorkspaceGitOutcome(workspaceName: "Yab", status: .gitRepo, commitCount: 4, insertions: 214, deletions: 82),
    ]
    if fiveWorkspaces {
        s.workspaceGitOutcomes["CCCostMonitor"] = WorkspaceGitOutcome(
            workspaceName: "CCCostMonitor", status: .gitRepo, commitCount: 5, insertions: 310, deletions: 94
        )
    }
    let quotaPrev = OAuthUsage(
        five_hour: OAuthUsageWindow(utilization: max(0, geminiUsed - (visualMode == .pila ? 3 : 18)), resets_at: resetIn(2.4), label: "Gemini Models"),
        seven_day: OAuthUsageWindow(utilization: max(0, claudeUsed - 4), resets_at: resetIn(3.8), label: "Claude & GPT · 5h"),
        extra_usage: nil,
        seven_day_sonnet: nil,
        limits: OAuthLimitList(items: [
            scopedCap("gemini_weekly", "Gemini · Weekly", used: visualMode == .pila ? 41 : 38, resetHours: 120),
            scopedCap("claude_partner_weekly", "Claude & GPT · Weekly", used: visualMode == .pila ? 12 : 11, resetHours: 144),
        ]),
        accountEmail: "demo@google-one.demo",
        planTier: "Google AI Ultra",
        promptCredits: 1850,
        flowCredits: 4200,
        flexCredits: 950
    )
    let quota = OAuthUsage(
        five_hour: OAuthUsageWindow(utilization: geminiUsed, resets_at: resetIn(2.4), label: "Gemini Models"),
        seven_day: OAuthUsageWindow(utilization: claudeUsed, resets_at: resetIn(3.8), label: "Claude & GPT · 5h"),
        extra_usage: nil,
        seven_day_sonnet: nil,
        limits: OAuthLimitList(items: [
            scopedCap("gemini_weekly", "Gemini · Weekly", used: 41, resetHours: 120),
            scopedCap("claude_partner_weekly", "Claude & GPT · Weekly", used: 12, resetHours: 144),
        ]),
        accountEmail: "demo@google-one.demo",
        planTier: "Google AI Ultra",
        promptCredits: 1850,
        flowCredits: 4200,
        flexCredits: 950
    )
    s.subscriptionQuota = quota
    s.quotaState = .ready(snapshot: quota, source: .live, updatedAt: nowTs, notice: .none)
    s.recordLiveQuotaBurnSamples(quotaPrev, at: nowTs.addingTimeInterval(-15 * 60))
    s.recordLiveQuotaBurnSamples(quota, at: nowTs)
    precondition(demoSources.allSatisfy { s.effectiveQuotaPhase(for: $0).snapshot != nil })
    populateSessions(s)
    return s
}

// MARK: - Pixel-faithful SwiftUI Popover Chrome (for ImageRenderer)

struct DemoPopover: View {
    @ObservedObject var store: UsageStore
    let loc: Localizer
    var dark: Bool = false
    var notch: Bool = false
    var earWidth: CGFloat = 112
    var expandedDetail: DelegationKey?
    var staticFocus: ModelFocusObservable?
    var selectedDay: PilaTimeSelection?

    private var theme: AGYTheme {
        AGYTheme(preset: store.themePreset, visualMode: store.visualMode,
                 colorScheme: dark || notch ? .dark : .light, isNotch: notch,
                 isIncreasedContrast: store.pilaIncreasedContrast)
    }
    private var presentation: EffectiveVisualPresentation { theme.presentation }
    private var visibleTabs: [DisplayTab] {
        store.hasPlanTabSurface ? [.cost, .tokens, .time, .session, .subscription] : [.cost, .tokens, .time, .session]
    }
    private var movesWordmarkToFooter: Bool {
        notch && store.dataSources.hasMultipleSources && earWidth < 96
    }

    // Mirror MenuBarPanelRootView around the intrinsic content height, without
    // PopoverView's live ScrollView and its initially estimated viewport.
    var body: some View {
        if notch {
            content
        } else {
            let shape = RoundedRectangle(cornerRadius: presentation.popoverCornerRadius, style: .continuous)
            let border: Color = switch presentation.visualMode {
            case .pila: presentation.isDark ? .white.opacity(0.10) : .black.opacity(0.08)
            case .classic, .instrument: presentation.isDark ? .white.opacity(0.14) : .black.opacity(0.12)
            }
            content.clipShape(shape).overlay(shape.strokeBorder(border, lineWidth: 1))
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            header
            panelBody
                .frame(width: AGYTheme.panelWidth)
                .padding(.horizontal, notch ? 18 : 0)
        }
        .frame(width: notch ? AGYTheme.panelWidth + 36 : AGYTheme.panelWidth)
        .background(ZStack {
            notch ? Color.clear : theme.canvas
            if presentation.usesArchivalGrain { ArchivalGrainOverlay() }
        })
        .pilaPanelRoot(store: store)
        .environment(\.localizer, loc)
        .environment(\.agyTheme, theme)
        .environment(\.telemetryStaticRender, true)
        .environment(\.colorScheme, (dark || notch) ? .dark : .light)
    }

    @Environment(\.displayScale) private var displayScale

    @ViewBuilder
    private var header: some View {
        let multiple = store.dataSources.enabledSources.count >= 2
        if store.visualMode == .pila {
            let ears = PilaNotchEars(cameraWidth: DemoNotch.cameraWidth(for: earWidth))
            PilaShellHeader(store: store, tab: store.selectedTab, ears: notch ? ears : nil)
        } else if notch {
            let minimum: CGFloat = 96
            HStack(spacing: 0) {
                HStack(spacing: 5) {
                    if multiple {
                        if !movesWordmarkToFooter {
                            monoText("KEEL", 9.5, weight: .semibold, color: theme.inkSecondary, tracking: 1.2)
                                .lineLimit(1).fixedSize()
                            Rectangle().fill(theme.hairlineStrong).frame(width: 1 / max(displayScale, 1), height: 10)
                        }
                        AgentCommandStrip(store: store, sessionStore: store.sessionStore, iconSize: 13, bridgeWidth: 7)
                    } else if let source = store.dataSources.singleActiveSource {
                        SingleSourceHeader(source: source, sessionStore: store.sessionStore)
                    }
                }
                .fixedSize()
                .scaleEffect(min(1, earWidth / 60), anchor: .leading)
                .frame(width: earWidth, alignment: .leading)
                Color.clear.frame(width: DemoNotch.cameraWidth(for: earWidth) + 12)
                // A multi-source Plan has no accessory. Keep its ear in the layout
                // so the source strip never shifts underneath the camera.
                ZStack(alignment: .trailing) { headerAccessory }
                    .frame(height: 20, alignment: .trailing).clipped()
                    .frame(width: max(minimum, earWidth), alignment: .trailing)
                    .scaleEffect(min(1, earWidth / minimum), anchor: .trailing)
                    .frame(width: earWidth, alignment: .trailing)
            }
            .frame(height: 32)
            .padding(.horizontal, 18).padding(.bottom, 4)
        } else {
            ZStack {
                HStack(spacing: 8) {
                    if multiple {
                        AgentCommandStrip(store: store, sessionStore: store.sessionStore)
                    } else if let source = store.dataSources.singleActiveSource {
                        SingleSourceHeader(source: source, sessionStore: store.sessionStore)
                    }
                    Spacer(minLength: 4)
                    headerAccessory.frame(height: 20, alignment: .trailing)
                }
                if multiple {
                    monoText("KEEL", 10, weight: .semibold, color: theme.inkSecondary, tracking: 2.2)
                }
            }
            .frame(height: 20).padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 8)
        }
    }

    private var panelBody: some View {
        VStack(spacing: 0) {
            TelemetryTabBar(items: visibleTabs, selection: $store.selectedTab, sessionStore: store.sessionStore, loc: loc)

            // Live production SwiftUI content
            Group {
                switch store.selectedTab {
                case .cost, .tokens:
                    UsageOverviewSection(
                        store: store,
                        gitOutcomes: store.workspaceGitOutcomes,
                        drillDownPhase: store.costDrillDown.phase,
                        onToggleDay: { _, _ in },
                        onToggleWorkspace: { _ in },
                        onCollapseDrillDown: {},
                        onOpenReplay: { _ in },
                        staticFocus: staticFocus
                    )
                case .time:
                    TimeTabView(store: store, initialSelection: selectedDay)
                case .session:
                    SessionTabView(
                        sessionStore: store.sessionStore,
                        visualMode: store.visualMode,
                        showSourceBadges: store.dataSources.hasMultipleSources,
                        previewSnapshot: store.sessionStore.liveSnapshot,
                        initialFilter: expandedDetail == nil ? .all : .running,
                        initialExpandedDetailKey: expandedDetail
                    )
                case .subscription:
                    if store.visualMode == .pila {
                        PilaPlanDeckView(store: store)
                    } else {
                        SubscriptionView(store: store)
                    }
                }
            }

            UpdateBannerStrip(updateService: store.updateService)

            if store.visualMode == .pila {
                PilaShellFooter(store: store, showsWordmark: notch && earWidth < 96, onQuit: {})
                    .frame(width: 352)
            } else {
                HairlineRule(showCrosshairs: true)
                // Bare Statusline Footer
                HStack(spacing: 6) {
                    if movesWordmarkToFooter {
                        monoText("KEEL ·", 9, weight: .semibold, color: theme.inkMuted, tracking: 1).fixedSize()
                    }
                    let statusLabel: String? = {
                        if store.selectedTab == .subscription {
                            return store.activePlanUpdatedAt.map { String(format: loc("updated"), timeAgo(GalleryClock.wallRelative($0), loc)).uppercased() }
                        }
                        return String(format: loc("updated"), loc("justNow")).uppercased()
                    }()
                    HStack(spacing: 6) {
                        if let statusLabel {
                            Text(statusLabel)
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundColor(theme.inkSecondary)
                        }
                        let shortcuts = presentation.showsThemeShortcutHint ? "⌘R · ⌘T · ⌘I · ⌘E" : "⌘R · ⌘I · ⌘E"
                        Text(statusLabel != nil ? "· " + shortcuts : shortcuts)
                            .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                            .foregroundColor(theme.inkMuted)
                    }.lineLimit(1)
                    Spacer()
                    HStack(spacing: 4) {
                        Text(loc.language.displayName)
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundColor(theme.inkSecondary)
                            .frame(width: 26, height: 22)
                        Rectangle().fill(theme.hairline).frame(width: 1, height: 11)
                        demoBareIcon("ellipsis")
                        Rectangle().fill(theme.hairline).frame(width: 1, height: 11)
                        demoBareIcon("arrow.clockwise")
                        Rectangle().fill(theme.hairline).frame(width: 1, height: 11)
                        demoBareIcon("power")
                    }
                }
                .frame(height: 22)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
            }
        }
    }

    @ViewBuilder
    private var headerAccessory: some View {
        switch store.selectedTab {
        case .cost, .tokens:
            TelemetryStepper(
                label: store.viewingMonthCompactLabel,
                canDecrement: true,
                canIncrement: false,
                onDecrement: {},
                onIncrement: {}
            )
        case .time:
            TelemetryStepper(
                label: store.timeRange == .year ? String(store.viewingTimeYear) : store.viewingMonthCompactLabel,
                canDecrement: true,
                canIncrement: false,
                onDecrement: {},
                onIncrement: {}
            )
        case .session:
            let sessions = store.sessionStore
            let count = sessions.hasCompletedInitialScan ? sessions.filteredLiveCount : sessions.liveCount
            monoText(String(format: loc("liveTagFmt"), count), 9.5, weight: .semibold, color: theme.inkSecondary)
        case .subscription:
            if let source = store.dataSources.singleActiveSource {
                let tier = store.planPresentationSummary(for: source).planTier
                if let badge = formatPlanTierBadge(tier) {
                    let badgeColor = theme.isMultiColorSpectrum ? theme.accent : theme.accentSecondary
                    HStack(spacing: 4) {
                        AgentSourceIcon(source: source, size: 8, color: badgeColor)
                        Text(badge)
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundColor(badgeColor)
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    private func demoBareIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundColor(theme.inkSecondary)
            .frame(width: 24, height: 22)
    }
}

struct DemoNotch: View {
    @ObservedObject var store: UsageStore
    let loc: Localizer
    var earWidth: CGFloat = 112
    var expandedDetail: DelegationKey?
    var staticFocus: ModelFocusObservable?
    var selectedDay: PilaTimeSelection?

    // Inverse of PopoverView.earWidth, including the 6pt clearance on each side.
    static func cameraWidth(for earWidth: CGFloat) -> CGFloat {
        AGYTheme.panelWidth - 2 * earWidth - 12
    }
    private var cameraWidth: CGFloat { Self.cameraWidth(for: earWidth) }
    private let menuBarHeight: CGFloat = 32

    private var wallpaper: some View {
        LinearGradient(
            colors: [
                Color(red: 0.02, green: 0.04, blue: 0.12),
                Color(red: 0.08, green: 0.14, blue: 0.36),
                Color(red: 0.19, green: 0.34, blue: 0.78),
            ],
            startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var menuBar: some View {
        HStack(spacing: 16) {
            Image(systemName: "apple.logo")
            HStack(spacing: 6) {
                KeelLogoShape().fill(.white).frame(width: 13, height: 13)
                Text("Keel").fontWeight(.semibold)
            }
            Spacer()
            Image(systemName: "battery.100")
            Image(systemName: "wifi")
            Text("Wed 22:00")
        }
        .font(.system(size: 12))
        .foregroundColor(.white.opacity(0.9))
        .padding(.horizontal, 16)
        .frame(height: menuBarHeight)
        .background(Color.black.opacity(0.28))
    }

    private var camera: some View {
        NotchShape().fill(Color.black)
            .overlay(NotchShape().stroke(.white.opacity(0.10), lineWidth: 0.5))
            .frame(width: cameraWidth, height: menuBarHeight)
            .overlay(Circle().fill(Color(white: 0.08)).frame(width: 8, height: 8)
                .overlay(Circle().fill(Color.indigo.opacity(0.36)).frame(width: 4, height: 4)))
    }

    private func pill(_ label: String, sessions: SessionStore, vm: NotchViewModel) -> some View {
        VStack(spacing: 8) {
            Text(label)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .tracking(0.8)
                .foregroundColor(.white.opacity(0.88))
            CompactNotchView(store: store, sessionStore: sessions, vm: vm,
                             notchWidth: cameraWidth, notchHeight: menuBarHeight)
                .background(NotchShape().fill(.black))
                .overlay { if store.visualMode != .pila { NotchShape().stroke(.white.opacity(0.18), lineWidth: 1) } }
        }.fixedSize()
    }

    private var liveWingPreview: some View {
        let vm = NotchViewModel()
        vm.closedNotchSize = CGSize(width: cameraWidth, height: menuBarHeight)
        vm.activeWing = .waiting(
            sessionId: "b2bb0001-0000-0000-0000-000000000001",
            workspace: "hyperframes",
            surface: "CLI",
            needsConfirm: true
        )
        vm.activePresentation = NotchWingPresentation(
            ownerSessionKey: SessionKey(source: .antigravity, rawId: "b2bb0001-0000-0000-0000-000000000001"),
            triggerSource: .antigravity,
            delegationKey: nil,
            workspace: "hyperframes",
            surface: "CLI",
            reason: .parentConfirm,
            needsConfirm: true,
            toolTag: "run_command",
            isDone: false
        )
        vm.waitingToolName = "run_command"

        // An idle session store lets the real fallback reading surface instead of live TPS.
        let idle = SessionStore()
        idle.setEnabledSources(store.dataSources.enabledSources)
        idle.setActiveSources(store.dataSources.activeSources)
        return HStack(spacing: 18) {
            pill("COLLAPSED // KEEL 2A + BARE READING", sessions: idle, vm: NotchViewModel())
            pill("LIVE WING // WAITING TOOL GATE", sessions: store.sessionStore, vm: vm)
        }
    }

    // Height checks measure the app window without the gallery's two captioned pills.
    var expandedPanel: some View {
        let shape = NotchShape(topCornerRadius: NotchShape.open.top, bottomCornerRadius: NotchShape.open.bottom)
        return DemoPopover(store: store, loc: loc, dark: true, notch: true, earWidth: earWidth,
                           expandedDetail: expandedDetail, staticFocus: staticFocus, selectedDay: selectedDay)
            .fixedSize()
            .padding(.bottom, 14)
            .background(shape.fill(.black))
            .overlay {
                if store.visualMode == .pila {
                    let tokens = PilaSurfaceTokens(isDark: true, isNotch: true, isIncreasedContrast: store.pilaIncreasedContrast)
                    shape.stroke(tokens.hairline, lineWidth: 0.55)
                } else {
                    shape.stroke(.white.opacity(0.14), lineWidth: 1)
                }
            }
            .clipShape(shape)
            .overlay(alignment: .top) { if store.visualMode != .pila { camera } }
    }

    var body: some View {
        VStack(spacing: 22) {
            expandedPanel
            liveWingPreview.padding(.bottom, 24)
        }
        .frame(width: 760)
        .background(alignment: .top) { menuBar }
        .background(wallpaper)
        .environment(\.telemetryStaticRender, true)
        .environment(\.colorScheme, .dark)
    }
}

@MainActor
@discardableResult
func render(_ name: String, _ view: some View, to dir: String, scale: CGFloat = 2, maxHeightBudget: Double? = nil) -> CGSize {
    let r = ImageRenderer(content: view.environment(\.displayScale, scale))
    r.scale = scale
    guard let img = r.nsImage,
          let tiff = img.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to render \(name)")
    }
    let out = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
    precondition(!png.isEmpty && rep.pixelsWide > 0 && rep.pixelsHigh > 0
                 && rep.pixelsWide == Int((img.size.width * scale).rounded())
                 && rep.pixelsHigh == Int((img.size.height * scale).rounded()), "Invalid bitmap dimensions for \(name)")
    do { try png.write(to: out, options: .atomic) }
    catch { fatalError("Cannot write \(out.path): \(error)") }
    let budgetNote: String
    if let budget = maxHeightBudget {
        let ok = Double(img.size.height) <= budget
        budgetNote = ok ? " [OK <= \(Int(budget))pt]" : " [OVERFLOW > \(Int(budget))pt]"
    } else {
        budgetNote = ""
    }
    print("wrote \(name).png \(rep.pixelsWide)x\(rep.pixelsHigh)px @\(Int(scale))x\(budgetNote)")
    return img.size
}

@MainActor
struct PilaRenderHarness {
    let dir: String
    let dark: Bool
    let notch: Bool
    let loc: Localizer
    let contentBudget: Double
    // Pila exports must fit the menu bar cap even in the taller notch window.
    let budget = min(PanelHeightBudget.menuBarMaxPanelHeight, PanelHeightBudget.notchMaxWindowHeight)
    private(set) var overflow = false
    private var palette: String { notch ? "notch" : dark ? "dark" : "light" }

    func captureCostScrollContent(_ store: UsageStore) {
        for increased in [false, true] {
            store.pilaIncreasedContrast = increased
            let theme = AGYTheme(visualMode: .pila, colorScheme: dark ? .dark : .light, isNotch: notch,
                                 isIncreasedContrast: increased)
            let page = UsageOverviewSection(store: store, gitOutcomes: store.workspaceGitOutcomes,
                onToggleDay: store.toggleDayDrillDown, onToggleWorkspace: store.toggleWorkspaceDrillDown,
                onCollapseDrillDown: store.collapseDrillDown, onOpenReplay: store.openDrillDownReplay)
                .frame(width: 420).background(theme.canvas).pilaPanelRoot(store: store)
                .environment(\.localizer, loc).environment(\.agyTheme, theme)
                .environment(\.colorScheme, dark ? .dark : .light)
            let name = (notch ? "notch-pila-" : "pila-") + "cost-scroll-content" + (increased ? "-contrast" : "")
            let size = renderPilaPanel(name, page, to: dir, palette: palette, budget: budget, increased: increased)
            let meta = try! PilaMetadata.read(URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
            precondition(size.height <= budget)
            for (face, rows) in [("cost.models", 6), ("cost.workspaces", CostDrillDownMachine.maxSessions)] {
                let height = meta.faces.first { $0.id == face }?.frame.height
                precondition(height == CGFloat(40 + 17 + rows * 24), "Incomplete \(face)")
            }
        }
    }

    // The full panel accepts only ALL and RUN. Render DONE and filtered-empty
    // directly, using the same contrast variants and metadata as all other pages.
    func captureFilteredLive(_ suffix: String, deck: some View, expectedHeight: CGFloat) {
        for increased in [false, true] {
            let theme = AGYTheme(visualMode: .pila, colorScheme: dark ? .dark : .light, isNotch: notch,
                                 isIncreasedContrast: increased)
            let page = deck.environment(\.agyTheme, theme).background(theme.pila.canvas)
            let name = (notch ? "notch-pila-" : "pila-") + suffix + (increased ? "-contrast" : "")
            let size = renderPilaPanel(name, page, to: dir, palette: palette, budget: budget, increased: increased)
            precondition(size.width == AGYTheme.panelWidth && size.height <= budget &&
                         abs(size.height - expectedHeight) <= 0.5, "Filtered LIVE geometry mismatch for \(name)")
        }
    }

    func captureGlyphs() {
        for increased in [false, true] {
            let theme = AGYTheme(visualMode: .pila, colorScheme: dark ? .dark : .light, isNotch: notch,
                                 isIncreasedContrast: increased)
            let name = (notch ? "notch-pila-" : "pila-") + "glyphs-and-state" + (increased ? "-contrast" : "")
            let size = renderPilaPanel(name, PilaAuditCLI.shellSpecimen(theme), to: dir, palette: palette, budget: budget, increased: increased)
            precondition(size.height <= budget)
        }
    }

    func fixture(_ tab: DisplayTab, _ range: TimeRange = .week, fiveWorkspaces: Bool = false) -> UsageStore {
        makeStore(tab: tab, range: range, notch: notch, preset: .google, visualMode: .pila,
                  fiveWorkspaces: fiveWorkspaces)
    }

    mutating func capture(_ suffix: String, _ store: UsageStore, earWidth: CGFloat = 112, detail: DelegationKey? = nil,
                          focus: ModelFocusObservable? = nil, day: PilaTimeSelection? = nil,
                          hover: PilaHoverPreview? = nil, localized: Bool = false) {
        let variant = localized && store.language != .en ? suffix + "-" + store.language.rawValue : suffix
        let original = store.pilaIncreasedContrast
        defer { store.pilaIncreasedContrast = original }
        for increased in [false, true] {
            store.pilaIncreasedContrast = increased
            let name = (notch ? "notch-pila-" : "pila-") + variant + (increased ? "-contrast" : "")
            capturePanel(name, store, earWidth: earWidth, detail: detail, focus: focus, day: day, hover: hover)
        }
        if store.selectedTab == .session && store.sessionStore.deckMode == .live {
            validateLive(name: variant, suffix: suffix, store: store, detail: detail)
        }
    }

    mutating func captureLocalized(_ suffix: String, _ store: UsageStore, day: PilaTimeSelection? = nil,
                                   detail: DelegationKey? = nil) {
        let original = store.language
        defer { store.language = original }
        for language in AppLanguage.allCases {
            store.language = language
            capture(suffix, store, detail: detail, day: day, localized: true)
        }
    }

    private mutating func capturePanel(_ name: String, _ store: UsageStore, earWidth: CGFloat, detail: DelegationKey?,
                                       focus: ModelFocusObservable?, day: PilaTimeSelection?, hover: PilaHoverPreview?) {
        let size: CGSize
        let loc = Localizer(language: store.language)
        if notch {
            let panel = DemoNotch(store: store, loc: loc, earWidth: earWidth, expandedDetail: detail, staticFocus: focus, selectedDay: day).expandedPanel
            size = renderPilaPanel(name, panel.environment(\.pilaHoverPreview, hover), to: dir,
                                   palette: palette, budget: budget, increased: store.pilaIncreasedContrast)
        } else {
            let panel = DemoPopover(store: store, loc: loc, dark: dark, expandedDetail: detail, staticFocus: focus, selectedDay: day)
            size = renderPilaPanel(name, panel.environment(\.pilaHoverPreview, hover), to: dir,
                                   palette: palette, budget: budget, increased: store.pilaIncreasedContrast)
        }
        precondition(size.width == AGYTheme.panelWidth + (notch ? 36 : 0), "Invalid width for \(name)")
        if size.height > budget { overflow = true }
    }
}

@MainActor
private func renderPila(to dir: String, dark: Bool, notch: Bool, loc: Localizer) throws {
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let contentBudget = PanelHeightBudget.maxContentHeight(hostAvailableHeight: 900, isNotch: notch, notchClosedHeight: 32)
    var harness = PilaRenderHarness(dir: dir, dark: dark, notch: notch, loc: loc, contentBudget: contentBudget)

    // Keep the gallery in the same capture order across all three modes.
    try harness.renderPilaShell()
    harness.captureGlyphs()
    harness.renderPilaUsage(.cost)
    harness.renderPilaLive(.sessions)
    harness.renderPilaTimePlan(.plan)
    harness.renderPilaUsage(.loading)
    harness.renderPilaTimePlan(.overflow)
    harness.renderPilaLive(.detailAndScrub)
    if notch {
        let tokens = harness.fixture(.tokens)
        for width in [60, 95, 96, 112] {
            harness.capture("ear-\(width)", tokens, earWidth: CGFloat(width))
        }
    }
    harness.renderPilaUsage(.tokens)
    harness.renderPilaTimePlan(.time)
    harness.renderPilaUsage(.emptyAndDrillDown)
    harness.renderPilaLive(.replay)
    harness.renderPilaTimePlan(.retry)
    if harness.overflow { exit(2) }
}

@main
struct RenderApp {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let loc = Localizer(language: .en)
        let args = Array(CommandLine.arguments.dropFirst())
        let fonts = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/Fonts", isDirectory: true)
        guard PilaType.register(fontsDirectory: fonts), PilaType.isGeistAvailable else {
            fputs("Geist PostScript names unresolved in Resources/Fonts. Run from the Keel repository root.\n", stderr)
            exit(1)
        }
        PilaType.assertFontsResolved()
        do {
            if try PilaAuditCLI.run(args) { return }
        } catch {
            fputs("Pila: \(error)\n", stderr)
            exit(1)
        }

        if let mode = args.first, ["--pila", "--dark-pila", "--notch-pila"].contains(mode) {
            guard args.count == 2, !args[1].isEmpty, !args[1].hasPrefix("--") else {
                fputs("Usage: \(mode) <output-directory>\n", stderr)
                exit(64)
            }
            try renderPila(to: args[1], dark: mode != "--pila", notch: mode == "--notch-pila", loc: loc)
            return
        }

        if let updIdx = args.firstIndex(of: "--update-banner"), updIdx + 1 < args.count {
            let dir = args[updIdx + 1]
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let previewState = UpdateCheckerState(
                currentVersion: SemanticVersion(major: 1, minor: 5, patch: 2),
                cachedLatestTag: "v1.6.0"
            )
            let enStore = makeStore(tab: .cost)
            enStore.updateService.setPreviewState(previewState)
            render("update-banner-light-en", DemoPopover(store: enStore, loc: Localizer(language: .en), dark: false), to: dir)

            let zhStore = makeStore(tab: .cost)
            zhStore.language = .zhHans
            zhStore.updateService.setPreviewState(previewState)
            render("update-banner-dark-zh", DemoPopover(store: zhStore, loc: Localizer(language: .zhHans), dark: true), to: dir)

            let notchStore = makeStore(tab: .cost, notch: true)
            notchStore.language = .zhHans
            notchStore.updateService.setPreviewState(previewState)
            render("update-banner-notch", DemoNotch(store: notchStore, loc: Localizer(language: .zhHans)), to: dir)
            return
        }

        if let themeIdx = args.firstIndex(of: "--themes"), themeIdx + 1 < args.count {
            let dir = args[themeIdx + 1]
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            GalleryClock.$instant.withValue(GalleryClock.instrument) {
                for preset in TelemetryThemePreset.allCases {
                    render("theme-\(preset.rawValue)-light",
                           DemoPopover(store: makeStore(tab: .cost, preset: preset), loc: loc, dark: false),
                           to: dir)
                    render("theme-\(preset.rawValue)-dark",
                           DemoPopover(store: makeStore(tab: .cost, preset: preset), loc: loc, dark: true),
                           to: dir)
                }
            }
            return
        }

        if let classicIdx = args.firstIndex(of: "--classic"), classicIdx + 1 < args.count {
            let dir = args[classicIdx + 1]
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            GalleryClock.$instant.withValue(GalleryClock.classic) {
                render("classic-cost", DemoPopover(store: makeStore(tab: .cost, visualMode: .classic), loc: loc), to: dir)
                render("classic-tokens", DemoPopover(store: makeStore(tab: .tokens, visualMode: .classic), loc: loc), to: dir)
                render("classic-plan", DemoPopover(store: makeStore(tab: .subscription, visualMode: .classic), loc: loc), to: dir)
            }
            render("classic-time-week", DemoPopover(store: makeStore(tab: .time, range: .week, visualMode: .classic), loc: loc), to: dir)
            render("classic-time-year", DemoPopover(store: makeStore(tab: .time, range: .year, visualMode: .classic), loc: loc), to: dir)
            render("classic-session", DemoPopover(store: makeStore(tab: .session, visualMode: .classic), loc: loc), to: dir)
            return
        }

        if let darkIdx = args.firstIndex(of: "--dark-instruments"), darkIdx + 1 < args.count {
            let dir = args[darkIdx + 1]
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            GalleryClock.$instant.withValue(GalleryClock.instrument) {
                render("dark-cost-blueprint", DemoPopover(store: makeStore(tab: .cost, preset: .blueprint), loc: loc, dark: true), to: dir)
                render("dark-tokens-risograph", DemoPopover(store: makeStore(tab: .tokens, preset: .risograph), loc: loc, dark: true), to: dir)
                render("dark-plan-amber", DemoPopover(store: makeStore(tab: .subscription, preset: .amber), loc: loc, dark: true), to: dir)
                render("dark-time-week-racing", DemoPopover(store: makeStore(tab: .time, range: .week, preset: .racing), loc: loc, dark: true), to: dir)
            }
            render("dark-time-year-volt", DemoPopover(store: makeStore(tab: .time, range: .year, preset: .volt), loc: loc, dark: true), to: dir)
            render("dark-session-monolith", DemoPopover(store: makeStore(tab: .session, preset: .monolith), loc: loc, dark: true), to: dir)
            return
        }

        if let googleIdx = args.firstIndex(of: "--google-audit"), googleIdx + 1 < args.count {
            let dir = args[googleIdx + 1]
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            for dark in [false, true] {
                let tag = dark ? "dark" : "light"
                render("google-\(tag)-time-week", DemoPopover(store: makeStore(tab: .time, range: .week, preset: .google), loc: loc, dark: dark), to: dir)
                render("google-\(tag)-time-month", DemoPopover(store: makeStore(tab: .time, range: .month, preset: .google), loc: loc, dark: dark), to: dir)
                render("google-\(tag)-time-year", DemoPopover(store: makeStore(tab: .time, range: .year, preset: .google), loc: loc, dark: dark), to: dir)
                render("google-\(tag)-session", DemoPopover(store: makeStore(tab: .session, preset: .google), loc: loc, dark: dark), to: dir)
                render("google-\(tag)-plan", DemoPopover(store: makeStore(tab: .subscription, preset: .google, geminiUsed: 11, claudeUsed: 0), loc: loc, dark: dark), to: dir)
            }
            return
        }

        if let verifyIdx = args.firstIndex(of: "--duotone-verify"), verifyIdx + 1 < args.count {
            let dir = args[verifyIdx + 1]
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            for preset in TelemetryThemePreset.allCases {
                let p = preset.rawValue
                // Dark mode for ALL 7 presets across Cost, Tokens, Plan (89% / 100%), and Time Year
                render("\(p)-dark-cost", DemoPopover(store: makeStore(tab: .cost, preset: preset), loc: loc, dark: true), to: dir)
                render("\(p)-dark-tokens", DemoPopover(store: makeStore(tab: .tokens, preset: preset), loc: loc, dark: true), to: dir)
                render("\(p)-dark-plan", DemoPopover(store: makeStore(tab: .subscription, preset: preset, geminiUsed: 11, claudeUsed: 0), loc: loc, dark: true), to: dir)
                render("\(p)-dark-time-year", DemoPopover(store: makeStore(tab: .time, range: .year, preset: preset), loc: loc, dark: true), to: dir)
            }
            // Light mode for google, blueprint, risograph, racing, amber, volt across Cost, Tokens, Plan (89% / 100%), and Time Year
            let lightPresets: [TelemetryThemePreset] = [.google, .blueprint, .risograph, .amber, .racing, .volt]
            for preset in lightPresets {
                let p = preset.rawValue
                render("\(p)-light-cost", DemoPopover(store: makeStore(tab: .cost, preset: preset), loc: loc, dark: false), to: dir)
                render("\(p)-light-tokens", DemoPopover(store: makeStore(tab: .tokens, preset: preset), loc: loc, dark: false), to: dir)
                render("\(p)-light-plan", DemoPopover(store: makeStore(tab: .subscription, preset: preset, geminiUsed: 11, claudeUsed: 0), loc: loc, dark: false), to: dir)
                render("\(p)-light-time-year", DemoPopover(store: makeStore(tab: .time, range: .year, preset: preset), loc: loc, dark: false), to: dir)
            }
            return
        }

        if let v22Idx = args.firstIndex(of: "--v22-verify"), v22Idx + 1 < args.count {
            let dir = args[v22Idx + 1]
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let mbMax = PanelHeightBudget.menuBarMaxPanelHeight
            let notchMax = PanelHeightBudget.notchMaxWindowHeight
            var overflow = false
            func check(_ name: String, _ view: some View, budget: Double) {
                let sz = render(name, view, to: dir, maxHeightBudget: budget)
                if Double(sz.height) > budget || sz.height <= 0 { overflow = true }
            }
            check("v22-cost", DemoPopover(store: makeStore(tab: .cost), loc: loc), budget: mbMax)
            check("v22-tokens", DemoPopover(store: makeStore(tab: .tokens), loc: loc), budget: mbMax)
            check("v22-plan", DemoPopover(store: makeStore(tab: .subscription, geminiUsed: 42, claudeUsed: 64), loc: loc), budget: mbMax)
            check("v22-session", DemoPopover(store: makeStore(tab: .session), loc: loc), budget: mbMax)
            let replayStore = makeStore(tab: .session)
            replayStore.sessionStore.deckMode = .blackBox
            check("v22-session-replay", DemoPopover(store: replayStore, loc: loc), budget: mbMax)
            check("v22-notch", DemoNotch(store: makeStore(tab: .subscription, notch: true, geminiUsed: 42, claudeUsed: 64), loc: loc).expandedPanel, budget: notchMax)
            if overflow { exit(2) }
            return
        }

        if let v23Idx = args.firstIndex(of: "--v23-verify"), v23Idx + 1 < args.count {
            let dir = args[v23Idx + 1]
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let mbMax = PanelHeightBudget.menuBarMaxPanelHeight
            let notchMax = PanelHeightBudget.notchMaxWindowHeight
            var overflow = false
            func check(_ name: String, _ view: some View, budget: Double) {
                let sz = render(name, view, to: dir, maxHeightBudget: budget)
                if Double(sz.height) > budget || sz.height <= 0 { overflow = true }
            }
            let sampleSessions: [SessionSummaryDigest] = [
                SessionSummaryDigest(id: "s1", title: "Keel v1.0 cost audit", workspaceLabel: "Keel", topology: .swarm, dominantModel: .neon, durationSec: 940, costUSD: 64.20, totalTokens: 4_200_000, isPlayable: true),
                SessionSummaryDigest(id: "s2", title: "Refactor SQLite step decoder & tests", workspaceLabel: "Keel", topology: .subagentTree, dominantModel: .carbon, durationSec: 510, costUSD: 38.45, totalTokens: 2_850_000, isPlayable: true),
                SessionSummaryDigest(id: "s3", title: "Fix Topographic ridge edge alignment", workspaceLabel: "hyperframes", topology: .solo, dominantModel: .claude, durationSec: 265, costUSD: 14.80, totalTokens: 1_120_000, isPlayable: true),
            ]
            // 1. Collapsed Cost with 5 workspaces (stress worst-case height <= 820pt)
            let fiveWsStore = makeStore(tab: .cost)
            fiveWsStore.selectedPeriodScope = .month
            if let base = fiveWsStore.month {
                let fiveWs = [
                    WorkspaceUsage(name: "Keel", cost: 142.80, tokens: 82_000_000, sessions: 14),
                    WorkspaceUsage(name: "hyperframes", cost: 48.20, tokens: 26_000_000, sessions: 8),
                    WorkspaceUsage(name: "CCCostMonitor", cost: 32.10, tokens: 18_000_000, sessions: 5),
                    WorkspaceUsage(name: "~", cost: 19.50, tokens: 11_000_000, sessions: 4),
                    WorkspaceUsage(name: "archived-repo", cost: 17.40, tokens: 9_000_000, sessions: 2),
                ]
                let updatedMonth = PeriodUsage(cost: base.cost, models: base.models, totalMessages: base.totalMessages, totalTokens: base.totalTokens, cacheCliffs: base.cacheCliffs, cacheCliffCost: base.cacheCliffCost, workspaces: fiveWs)
                fiveWsStore.month = updatedMonth
                fiveWsStore.currentMonthData = updatedMonth
                fiveWsStore.currentMonthLoadPhase = .loaded(CurrentMonthBundle(today: fiveWsStore.today!, week: fiveWsStore.week!, month: updatedMonth, dailyBreakdown: fiveWsStore.dailyBreakdown, time: fiveWsStore.currentTimeData))
                fiveWsStore.workspaceGitOutcomes = [
                    "Keel": WorkspaceGitOutcome(workspaceName: "Keel", status: .gitRepo, commitCount: 18, insertions: 2420, deletions: 680),
                    "hyperframes": WorkspaceGitOutcome(workspaceName: "hyperframes", status: .gitRepo, commitCount: 0, insertions: 0, deletions: 0, hasUncommittedChanges: true),
                    "CCCostMonitor": WorkspaceGitOutcome(workspaceName: "CCCostMonitor", status: .gitRepo, commitCount: 5, insertions: 310, deletions: 94),
                    "~": WorkspaceGitOutcome(workspaceName: "~", status: .nonGitDirectory),
                    "archived-repo": WorkspaceGitOutcome(workspaceName: "archived-repo", status: .missingDirectory),
                ]
            }
            check("v23-cost-5ws-dark", DemoPopover(store: fiveWsStore, loc: loc, dark: true), budget: mbMax)
            check("v23-cost-5ws-light", DemoPopover(store: fiveWsStore, loc: loc, dark: false), budget: mbMax)

            // 2. Expanded Day Drill-Down (zh-Hans + en) — note live PopoverView wraps in ScrollView capped to maxContentHeight (<= 820pt)
            let dayStore = makeStore(tab: .cost, codexWorkspace: "mia")
            dayStore.selectedPeriodScope = .month
            let dayTarget = CostDrillDownTarget.day(dateString: String(format: "%04d-%02d-14", dayStore.viewingYear, dayStore.viewingMonth), day: 14, expectedCostUSD: 248.0)
            dayStore.costDrillDown = CostDrillDownState(phase: .loaded(target: dayTarget, sessions: sampleSessions), generation: 1)
            check("v23-cost-day-drawer-en", DemoPopover(store: dayStore, loc: loc, dark: true), budget: mbMax)
            dayStore.language = .zhHans
            check("v23-cost-day-drawer-zh", DemoPopover(store: dayStore, loc: Localizer(language: .zhHans), dark: false), budget: mbMax)

            // 3. Expanded Workspace Drill-Down + Pruned Archive Notice
            let wsStore = makeStore(tab: .cost, codexWorkspace: "mia")
            wsStore.selectedPeriodScope = .month
            let wsTarget = CostDrillDownTarget.workspace(name: "Keel", expectedCostUSD: 142.80)
            wsStore.costDrillDown = CostDrillDownState(phase: .loaded(target: wsTarget, sessions: sampleSessions), generation: 1)
            check("v23-cost-ws-drawer", DemoPopover(store: wsStore, loc: loc, dark: true), budget: mbMax)

            let prunedStore = makeStore(tab: .cost, codexWorkspace: "mia")
            prunedStore.selectedPeriodScope = .month
            let prunedTarget = CostDrillDownTarget.day(dateString: "2026-08-12", day: 12, expectedCostUSD: 84.50)
            prunedStore.costDrillDown = CostDrillDownState(phase: .prunedArchiveOnly(target: prunedTarget), generation: 1)
            check("v23-cost-pruned-drawer", DemoPopover(store: prunedStore, loc: Localizer(language: .zhHans), dark: true), budget: mbMax)

            // 4. Tokens tab with Day Drill-Down
            let tokStore = makeStore(tab: .tokens)
            tokStore.selectedPeriodScope = .month
            tokStore.costDrillDown = CostDrillDownState(phase: .loaded(target: dayTarget, sessions: sampleSessions), generation: 1)
            check("v23-tokens-day-drawer", DemoPopover(store: tokStore, loc: loc, dark: true), budget: mbMax)

            // 5. Black Box Replay with 2-line Step Digest slot (lands on retryLoop segment via suggestedInitialProgress)
            let replayStore = makeStore(tab: .session)
            replayStore.sessionStore.deckMode = .blackBox
            check("v23-replay-digest-en", DemoPopover(store: replayStore, loc: loc, dark: true), budget: mbMax)
            replayStore.language = .zhHans
            check("v23-replay-digest-zh", DemoPopover(store: replayStore, loc: Localizer(language: .zhHans), dark: false), budget: mbMax)

            // 6. Notch dark Cost + 4 workspaces w/ Git outcomes
            let notchStore = makeStore(tab: .cost, notch: true)
            check("v23-notch-cost", DemoNotch(store: notchStore, loc: loc).expandedPanel, budget: notchMax)
            if overflow { exit(2) }
            return
        }

        if let v31Idx = args.firstIndex(of: "--v31-verify"), v31Idx + 1 < args.count {
            let dir = args[v31Idx + 1]
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let mbMax = PanelHeightBudget.menuBarMaxPanelHeight
            let notchMax = PanelHeightBudget.notchMaxWindowHeight
            var overflow = false
            func check(_ name: String, _ view: some View, budget: Double) {
                let sz = render(name, view, to: dir, maxHeightBudget: budget)
                if Double(sz.height) > budget || sz.height <= 0 { overflow = true }
            }

            let allThree: Set<AgentSource> = [.antigravity, .codex, .claudeCode]
            let nowTs = Date()
            let (codexQuota, claudeQuota) = externalQuotas(nowTs)
            let codexScopedOnlyUsage = CodexQuotaParser.buildCodexQuotaUsage(
                rateLimits: [
                    "codex_premium": CodexRateLimitEntry(
                        limitId: "codex_premium", limitName: "Premium", planType: "plus",
                        primary: .init(usedPercent: 28, windowMinutes: 300, resetsAtEpoch: nowTs.timeIntervalSince1970 + 2.5 * 3600),
                        eventTimestamp: nowTs.timeIntervalSince1970 - 180
                    ),
                ],
                authPlanTier: "ChatGPT Plus",
                authEmail: "demo@openai.demo",
                hasAuth: true,
                now: nowTs
            )!
            let codexScopedQuota = OAuthUsage(
                codex: codexScopedOnlyUsage,
                five_hour: OAuthUsageWindow(utilization: 0),
                planTier: codexScopedOnlyUsage.planTier,
                planSnapshot: PlanQuotaSnapshot(codex: codexScopedOnlyUsage, planTier: codexScopedOnlyUsage.planTier)
            )
            let codexExpiredUsage = CodexQuotaParser.buildCodexQuotaUsage(
                rateLimits: [
                    "codex": CodexRateLimitEntry(
                        limitId: "codex", planType: "plus",
                        primary: .init(usedPercent: 84, windowMinutes: 300, resetsAtEpoch: nowTs.timeIntervalSince1970 - 600),
                        eventTimestamp: nowTs.timeIntervalSince1970 - 1800
                    ),
                ],
                authPlanTier: "ChatGPT Plus",
                authEmail: "demo@openai.demo",
                hasAuth: true,
                now: nowTs
            )!
            let codexExpiredQuota = OAuthUsage(
                codex: codexExpiredUsage,
                five_hour: OAuthUsageWindow(utilization: 0),
                planTier: codexExpiredUsage.planTier,
                planSnapshot: PlanQuotaSnapshot(codex: codexExpiredUsage, planTier: codexExpiredUsage.planTier)
            )
            let codexAuthOnlyQuota = unobservedCodexQuota(nowTs)
            let multiQuotas: [AgentSource: QuotaPhase<OAuthUsage>] = [
                .codex: .ready(snapshot: codexQuota, source: .live, updatedAt: nowTs, notice: .none),
                .claudeCode: .ready(snapshot: claudeQuota, source: .live, updatedAt: nowTs, notice: .none),
            ]
            let localMap: [AgentSource: Bool] = [.antigravity: true, .codex: true, .claudeCode: false]

            // 1. Multi-source Cost (ALL filter + external strata GPT Sol/Astra/Opus + 5 workspaces + command bar)
            let multiCost = makeStore(tab: .cost)
            multiCost.selectedPeriodScope = .month
            if let base = multiCost.month {
                let multiModels = base.models
                let fiveWs = [
                    WorkspaceUsage(name: "Keel", cost: 182.80, tokens: 94_000_000, sessions: 19),
                    WorkspaceUsage(name: "mia", cost: 64.20, tokens: 38_000_000, sessions: 9),
                    WorkspaceUsage(name: "hyperframes", cost: 48.20, tokens: 26_000_000, sessions: 8),
                    WorkspaceUsage(name: "Yab", cost: 28.40, tokens: 15_000_000, sessions: 4),
                    WorkspaceUsage(name: "CCCostMonitor", cost: 19.50, tokens: 11_000_000, sessions: 3),
                ]
                let updated = PeriodUsage(
                    cost: multiModels.reduce(0) { $0 + $1.cost },
                    models: multiModels,
                    totalMessages: multiModels.reduce(0) { $0 + $1.messages },
                    totalTokens: multiModels.reduce(0) { $0 + $1.totalTokens },
                    cacheCliffs: 18,
                    cacheCliffCost: 14.80,
                    workspaces: fiveWs
                )
                multiCost.month = updated
                multiCost.currentMonthData = updated
                multiCost.currentMonthLoadPhase = .loaded(CurrentMonthBundle(today: multiCost.today!, week: multiCost.week!, month: updated, dailyBreakdown: multiCost.dailyBreakdown, time: multiCost.currentTimeData))
            }
            multiCost.setPreviewMultiSource(
                state: DataSourceSelectionState(enabledSources: allThree, selectedPlanSource: .antigravity),
                hasLocalData: localMap,
                quotas: multiQuotas
            )
            check("v31-multi-cost-all-dark", DemoPopover(store: multiCost, loc: loc, dark: true), budget: mbMax)
            check("v31-multi-cost-all-light-zh", DemoPopover(store: multiCost, loc: Localizer(language: .zhHans), dark: false), budget: mbMax)

            // 2. Three workspaces and mixed [AGY]/[CDX]/[CC] badges in the open drawer
            let multiDrill = makeStore(tab: .cost, codexWorkspace: "mia")
            multiDrill.selectedPeriodScope = .month
            multiDrill.setPreviewMultiSource(
                state: DataSourceSelectionState(enabledSources: allThree, selectedPlanSource: .antigravity),
                hasLocalData: localMap,
                quotas: multiQuotas
            )
            let mixedSessions: [SessionSummaryDigest] = [
                SessionSummaryDigest(id: "s1", title: "Keel multi-agent usage", workspaceLabel: "Keel", topology: .swarm, dominantModel: .neon, durationSec: 940, costUSD: 64.20, totalTokens: 4_200_000, isPlayable: true, source: .antigravity),
                SessionSummaryDigest(id: "cdx:01a23bb8", title: "Optimize rollout parser & rate_limits", workspaceLabel: "mia", topology: .solo, dominantModel: .other, durationSec: 610, costUSD: 18.40, totalTokens: 22_791_422, isPlayable: true, source: .codex),
                SessionSummaryDigest(id: "cc:sess-09", title: "Fix Keychain mdat read-only probe", workspaceLabel: "CCCostMonitor", topology: .subagentTree, dominantModel: .claude, durationSec: 320, costUSD: 9.85, totalTokens: 1_450_000, isPlayable: true, source: .claudeCode),
            ]
            let target = CostDrillDownTarget.workspace(name: "Keel", expectedCostUSD: 142.80)
            multiDrill.costDrillDown = CostDrillDownState(phase: .loaded(target: target, sessions: mixedSessions), generation: 1)
            check("v31-multi-cost-drilldown", DemoPopover(store: multiDrill, loc: loc, dark: true), budget: mbMax)

            // 3. Multi-source Empty External Source state (Claude Code enabled with 0 local transcripts)
            let emptyExt = makeStore(tab: .cost)
            let zero = PeriodUsage(cost: 0, models: [], totalMessages: 0, totalTokens: 0)
            emptyExt.today = zero
            emptyExt.week = zero
            emptyExt.month = zero
            emptyExt.dailyBreakdown = []
            emptyExt.currentMonthLoadPhase = .loaded(CurrentMonthBundle(today: zero, week: zero, month: zero, dailyBreakdown: [], time: nil))
            emptyExt.setPreviewMultiSource(
                state: DataSourceSelectionState(enabledSources: allThree, activeSources: [.claudeCode], selectedPlanSource: .claudeCode),
                hasLocalData: localMap,
                quotas: multiQuotas
            )
            check("v31-multi-cost-empty-claude", DemoPopover(store: emptyExt, loc: Localizer(language: .zhHans), dark: true), budget: mbMax)

            // 4. Multi-source Tokens tab
            let multiTokens = makeStore(tab: .tokens)
            multiTokens.setPreviewMultiSource(
                state: DataSourceSelectionState(enabledSources: allThree, selectedPlanSource: .antigravity),
                hasLocalData: localMap,
                quotas: multiQuotas
            )
            check("v31-multi-tokens", DemoPopover(store: multiTokens, loc: loc, dark: true), budget: mbMax)

            // 5. Flat stacked Plan and unavailable-account states
            for planSrc in [AgentSource.antigravity, .codex, .claudeCode] {
                let ps = makeStore(tab: .subscription, geminiUsed: 42, claudeUsed: 64)
                ps.setPreviewMultiSource(
                    state: DataSourceSelectionState(enabledSources: allThree, selectedPlanSource: planSrc),
                    hasLocalData: localMap,
                    quotas: multiQuotas
                )
                check("v31-multi-plan-\(planSrc.rawValue)", DemoPopover(store: ps, loc: loc, dark: true), budget: mbMax)
            }
            let planNoTok = makeStore(tab: .subscription)
            planNoTok.setPreviewMultiSource(
                state: DataSourceSelectionState(enabledSources: allThree, selectedPlanSource: .claudeCode),
                hasLocalData: localMap,
                quotas: [.codex: .ready(snapshot: codexQuota, source: .live, updatedAt: nowTs, notice: .none), .claudeCode: .noAccount]
            )
            check("v31-multi-plan-claude-notoken", DemoPopover(store: planNoTok, loc: Localizer(language: .zhHans), dark: true), budget: mbMax)

            // 5b. Typed Codex state matrix: scoped-only, stale/expired, and OAuth-only unobserved
            for (tag, snap) in [("scoped", codexScopedQuota), ("expired", codexExpiredQuota), ("auth-only", codexAuthOnlyQuota)] {
                let cs = makeStore(tab: .subscription, geminiUsed: 42, claudeUsed: 64)
                cs.setPreviewMultiSource(
                    state: DataSourceSelectionState(enabledSources: allThree, selectedPlanSource: .codex),
                    hasLocalData: localMap,
                    quotas: [
                        .codex: .ready(snapshot: snap, source: .live, updatedAt: nowTs, notice: .none),
                        .claudeCode: .ready(snapshot: claudeQuota, source: .live, updatedAt: nowTs, notice: .none),
                    ]
                )
                check("v31-multi-plan-codex-\(tag)", DemoPopover(store: cs, loc: loc, dark: true), budget: mbMax)
            }

            // 6. Multi-source Notch (Plan + Cost)
            let notchMultiPlan = makeStore(tab: .subscription, notch: true, geminiUsed: 42, claudeUsed: 64)
            notchMultiPlan.setPreviewMultiSource(
                state: DataSourceSelectionState(enabledSources: allThree, selectedPlanSource: .codex),
                hasLocalData: localMap,
                quotas: multiQuotas
            )
            check("v31-notch-multi-plan", DemoNotch(store: notchMultiPlan, loc: loc).expandedPanel, budget: notchMax)

            let notchMultiCost = makeStore(tab: .cost, notch: true)
            notchMultiCost.setPreviewMultiSource(
                state: DataSourceSelectionState(enabledSources: allThree, selectedPlanSource: .antigravity),
                hasLocalData: localMap,
                quotas: multiQuotas
            )
            check("v31-notch-multi-cost", DemoNotch(store: notchMultiCost, loc: loc).expandedPanel, budget: notchMax)

            if overflow { exit(2) }
            return
        }

        let dir = args.first ?? "."
        render("cost", DemoPopover(store: makeStore(tab: .cost), loc: loc), to: dir)
        render("tokens", DemoPopover(store: makeStore(tab: .tokens), loc: loc), to: dir)
        render("plan", DemoPopover(store: makeStore(tab: .subscription), loc: loc), to: dir)
        render("time-week", DemoPopover(store: makeStore(tab: .time, range: .week), loc: loc), to: dir)
        render("time-month", DemoPopover(store: makeStore(tab: .time, range: .month), loc: loc), to: dir)
        render("time-year", DemoPopover(store: makeStore(tab: .time, range: .year), loc: loc), to: dir)
        render("session", DemoPopover(store: makeStore(tab: .session), loc: loc), to: dir)
        render("notch", DemoNotch(store: makeStore(tab: .cost, notch: true), loc: loc), to: dir)
    }
}

// MARK: - Pila IV-1. Metadata uses top-left points; only the rasterizer converts to pixels.

private struct PilaMetadata: Codable {
    let palette: String
    let scale: Double
    var isIncreasedContrast = false
    var faces: [PilaFaceRegistry.Record]
    var orbs: [PilaOrbRegistry.Record]
    var accents: [PilaAccentRegistry.Record] = []

    static func read(_ png: URL) throws -> Self {
        let data = try Data(contentsOf: png.appendingPathExtension("pila-meta.json"))
        return try JSONDecoder().decode(Self.self, from: data)
    }
}

// Phase 0 can still audit and compare captures emitted before accent registration.
private extension PilaMetadata {
    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        palette = try data.decode(String.self, forKey: .palette)
        scale = try data.decode(Double.self, forKey: .scale)
        isIncreasedContrast = try data.decodeIfPresent(Bool.self, forKey: .isIncreasedContrast) ?? false
        faces = try data.decode([PilaFaceRegistry.Record].self, forKey: .faces)
        orbs = try data.decode([PilaOrbRegistry.Record].self, forKey: .orbs)
        accents = try data.decodeIfPresent([PilaAccentRegistry.Record].self, forKey: .accents) ?? []
    }
}

private func writePilaJSON(_ value: some Encodable, to url: URL) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    try encoder.encode(value).write(to: url, options: .atomic)
}

/// ImageRenderer doesn't run a window event loop. Read preferences synchronously
/// during layout, then freeze the candidate allocation for the actual capture.
@MainActor
@discardableResult
private func renderPilaPanel(_ name: String, _ view: some View, to dir: String, palette: String,
                             budget: Double? = nil, scale: CGFloat = 2, limit: Int = 4, increased: Bool = false) -> CGSize {
    var candidates = [PilaOrbCandidate]()
    var meta = PilaMetadata(palette: palette, scale: scale, isIncreasedContrast: increased, faces: [], orbs: [])
    let panel = view.environment(\.telemetryStaticRender, true).environment(\.displayScale, scale)
    let probe = ImageRenderer(content: panel.overlayPreferenceValue(PilaOrbCandidatesKey.self) { values in
        let _ = candidates = values
        Color.clear
    })
    probe.scale = scale
    precondition(probe.cgImage != nil)
    let grants = PilaOrbBudget.grants(for: candidates, limit: limit)
    let capture = panel.environment(\.pilaOrbGrants, grants)
        .overlayPreferenceValue(PilaFaceRegistry.self) { faces in
            let _ = meta.faces = faces
            Color.clear
        }
        .overlayPreferenceValue(PilaOrbRegistry.self) { orbs in
            let _ = meta.orbs = orbs
            Color.clear
        }
        .overlayPreferenceValue(PilaAccentRegistry.self) { accents in
            let _ = meta.accents = accents
            Color.clear
        }
    let size = render(name, capture, to: dir, scale: scale, maxHeightBudget: budget)
    precondition(Set(meta.orbs.map(\.id)) == grants && meta.orbs.count == grants.count, "Orb capture mismatch for \(name)")
    precondition(meta.orbs.count <= min(limit, 4) && Set(meta.orbs.map(\.faceId)).count == meta.orbs.count,
                 "Orb budget exceeded for \(name)")
    if name.contains("-with-live-alert") {
        precondition(grants.contains("shell.live") && grants.count >= 2, "Off-tab alert displaced page highlight in \(name)")
    }
    let out = URL(fileURLWithPath: dir).appendingPathComponent(name + ".png.pila-meta.json")
    do { try writePilaJSON(meta, to: out) }
    catch { fatalError("Cannot save \(out.path): \(error)") }
    return size
}

private struct PilaAuditError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

private func pilaImage(_ url: URL) throws -> CGImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        throw PilaAuditError("Unreadable image \(url.path)")
    }
    return image
}

private struct PilaPixels {
    let width, height: Int
    let rgba: [UInt8]

    init(_ image: CGImage) throws {
        let w = image.width, h = image.height
        guard w > 0, h > 0, w <= 16384, h <= 16384, w * h <= 40_000_000 else {
            throw PilaAuditError("Unsupported image dimensions \(w) × \(h)")
        }
        width = w
        height = h
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        try bytes.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h,
                                      bitsPerComponent: 8, bytesPerRow: w * 4, space: agySRGBColorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                        CGBitmapInfo.byteOrder32Big.rawValue) else {
                throw PilaAuditError("Cannot allocate sRGB context")
            }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        rgba = bytes
    }

    /// Horizontal center-to-center span of the four-connected component.
    /// S > 0.12 is exact in integer arithmetic, including near-neutral halftone.
    func visibleDiameter(center: CGPoint, mintOnly: Bool = false) -> Double {
        let cx = Int(center.x), cy = Int(center.y)
        guard (0..<width).contains(cx), (0..<height).contains(cy) else { return 0 }
        var stack = [cy * width + cx]
        var visited = Set<Int>()
        var left = cx, right = cx
        while let index = stack.popLast() {
            guard visited.insert(index).inserted else { continue }
            let i = index * 4
            let r = Int(rgba[i]), g = Int(rgba[i + 1]), b = Int(rgba[i + 2])
            let high = max(r, g, b)
            guard (high - min(r, g, b)) * 100 > high * 12 else { continue }
            // The active LIVE lamp touches blue beads. Follow only its green-dominant
            // component, retaining the same saturation cutoff and full diameter range.
            if mintOnly && (g <= r || g <= b) { continue }
            let x = index % width, y = index / width
            left = min(left, x)
            right = max(right, x)
            if x > 0 { stack.append(index - 1) }
            if x + 1 < width { stack.append(index + 1) }
            if y > 0 { stack.append(index - width) }
            if y + 1 < height { stack.append(index + width) }
        }
        return Double(right - left)
    }

    func coloredPixels(outside glows: [CGRect], allowedInk: [CGRect]) -> Int {
        var count = 0
        for index in 0..<(width * height) {
            let i = index * 4
            let r = Int(rgba[i]), g = Int(rgba[i + 1]), b = Int(rgba[i + 2])
            let high = max(r, g, b)
            // HSV V > .40 and S > .25, without division or rounding.
            guard high > 102, (high - min(r, g, b)) * 4 > high else { continue }
            let x = Double(index % width) + 0.5, y = Double(index / width) + 0.5
            if !glows.contains(where: { hypot(x - $0.midX, y - $0.midY) <= $0.width / 2 }),
               !allowedInk.contains(where: { $0.contains(CGPoint(x: x, y: y)) }) {
                count += 1
            }
        }
        return count
    }

    /// Squared Euclidean distance transform. The binary horizontal pass
    /// takes the nearer seed on either side. Vertically, each row contributes
    /// a parabola. Retain the lower envelope and its intersection positions.
    func whitespace(in rect: CGRect, paper: Int, threshold: Int, distance: Double,
                    glows: [CGRect], accents: [CGRect]) -> Double {
        let w = Int(rect.width), h = Int(rect.height)
        let r = paper >> 16, g = (paper >> 8) & 255, b = paper & 255
        let far = w + h + Int(distance) + 1
        var squared = [Int](repeating: far * far, count: w * h)
        for y in 0..<h {
            let offset = (Int(rect.minY) + y) * width + Int(rect.minX)
            let row = y * w
            var d = far
            for x in 0..<w {
                let i = (offset + x) * 4
                let diff = max(abs(Int(rgba[i]) - r), abs(Int(rgba[i + 1]) - g), abs(Int(rgba[i + 2]) - b))
                // Accent rectangles never stand in for the actual ink mask.
                let point = CGPoint(x: rect.minX + Double(x) + 0.5, y: rect.minY + Double(y) + 0.5)
                let foreground = diff > threshold && (accents.contains { $0.contains(point) } ||
                    !glows.contains { hypot(point.x - $0.midX, point.y - $0.midY) <= $0.width / 2 })
                d = foreground ? 0 : min(far, d + 1)
                squared[row + x] = d * d
            }
            d = far
            for x in (0..<w).reversed() {
                d = squared[row + x] == 0 ? 0 : min(far, d + 1)
                squared[row + x] = min(squared[row + x], d * d)
            }
        }
        var seeds = [Int](repeating: 0, count: h)
        var starts = [Double](repeating: -.infinity, count: h)
        var empty = 0
        let cutoff = distance * distance
        for x in 0..<w {
            var k = 0
            for y in 1..<h {
                let a = squared[y * w + x] + y * y
                var intersection: Double
                while true {
                    let p = seeds[k]
                    intersection = Double(a - squared[p * w + x] - p * p) / Double(2 * (y - p))
                    if intersection > starts[k] { break }
                    k -= 1
                }
                k += 1
                seeds[k] = y
                starts[k] = intersection
            }
            var index = 0
            for y in 0..<h {
                while index < k && starts[index + 1] < Double(y) { index += 1 }
                let p = seeds[index]
                if Double(squared[p * w + x] + (y - p) * (y - p)) > cutoff { empty += 1 }
            }
        }
        return Double(empty) / Double(w * h)
    }
}

private struct PilaMeasurement: Codable {
    let file: String
    var orbCount = 0
    var accentCount = 0
    var orbDiameters: [String: Double] = [:]
    var coloredPixels = 0
    var coloredRatio = 0.0
    var whitespace: [String: Double] = [:]
    var failures: [String] = []

    mutating func audit(_ image: CGImage, _ meta: PilaMetadata, strict: Bool = true) throws {
        let pixels = try PilaPixels(image)
        let scale = meta.scale
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let toPixels = CGAffineTransform(scaleX: scale, y: scale)
        orbCount = meta.orbs.count
        accentCount = meta.accents.count
        if orbCount > 4 { failures.append("More than four orbs") }
        if accentCount > 2 { failures.append("More than two data accents") }
        if Set(meta.orbs.map(\.semantic)).count > 3 { failures.append("More than three orb hues") }
        if Set(meta.orbs.map(\.faceId)).count < orbCount { failures.append("Multiple orbs on one face") }
        if Set(meta.orbs.map(\.id)).count < orbCount { failures.append("Duplicate orb ID") }
        if Set(meta.accents.map(\.faceId)).count < accentCount { failures.append("Multiple accents on one face") }
        if strict {
            let heroes: Set<String> = ["cost.hero", "tokens.hero", "time.hero", "live.deck", "replay.mission", "plan.quota"]
            if meta.faces.contains(where: { heroes.contains($0.id) }) {
                if meta.orbs.filter({ $0.role.isLamp }).count != 1 { failures.append("Expected one main-card lamp") }
                if accentCount > 1 { failures.append("Multiple main-chart accents") }
            }
        }
        let circles = meta.orbs.map { $0.outerFrame.applying(toPixels) }
        let accents = meta.accents.map { $0.rect.applying(toPixels) }
        var allowedInk = accents.map { $0.insetBy(dx: -scale, dy: -scale) }
        for rect in accents where !bounds.contains(rect) || rect.isEmpty {
            failures.append("Invalid accent rect \(rect)")
        }
        for (orb, circle) in zip(meta.orbs, circles) {
            guard bounds.contains(circle), circle.width > 0, abs(circle.width - circle.height) <= 1 else {
                failures.append("Invalid orb frame \(circle)")
                continue
            }
            let center = CGPoint(x: circle.midX, y: circle.midY)
            let stream = orb.id == "live-stream-frontier"
            if stream {
                guard orb.faceId == "live.deck.field", orb.role == .focalLamp, orb.semantic == "mint",
                      let field = meta.faces.first(where: { $0.id == orb.faceId && $0.kind == .field }),
                      field.frame.height == 136, field.frame.width == 190,
                      field.frame.applying(toPixels).contains(center),
                      abs(field.frame.maxX - orb.outerFrame.midX - 12) <= 0.5 else {
                    failures.append("Invalid LIVE terminal lamp or field geometry")
                    continue
                }
                // Only the active field admits colored mist. Its actual pixels still
                // participate in the normal field whitespace measurement below.
                allowedInk.append(field.frame.applying(toPixels))
            }
            let diameter = pixels.visibleDiameter(center: center, mintOnly: stream) / scale
            orbDiameters[orb.id] = diameter
            if strict {
                if !orb.role.visibleDiameterRange.contains(diameter) {
                    failures.append("\(orb.id) \(orb.role.rawValue) visible diameter \(diameter)pt")
                }
                if abs(circle.width / scale - orb.role.outerDiameter) > 0.5 ||
                    orb.coreDiameter != orb.role.coreDiameter || orb.cardWidth <= 0 {
                    failures.append("Invalid role geometry \(orb.id)")
                }
            }
        }
        let glows = circles.map { $0.insetBy(dx: -2 * scale, dy: -2 * scale) }
        coloredPixels = pixels.coloredPixels(outside: glows, allowedInk: allowedInk)
        coloredRatio = Double(coloredPixels) / Double(image.width * image.height)
        if coloredRatio > 0.0002 { failures.append("Colored pixels outside permitted regions exceed 0.02%") }
        if meta.faces.isEmpty { failures.append("Missing face registrations") }
        for (i, face) in meta.faces.enumerated() {
            let id = "\(i + 1)-\(face.id)-\(face.kind.rawValue)"
            // Snap sub-ULP errors from equal-width SwiftUI columns before
            // rounding outwards (e.g. -5e-14pt at the left edge).
            let raw = face.frame.applying(toPixels)
            let rect = raw.insetBy(dx: 1e-7, dy: 1e-7).integral
            guard !rect.isEmpty, bounds.contains(rect), (0...0xFFFFFF).contains(face.paperRGB) else {
                failures.append("Invalid face frame or color \(id)")
                continue
            }
            if circles.filter({ rect.contains(CGPoint(x: $0.midX, y: $0.midY)) }).count > 1 {
                failures.append("Multiple orb centers in \(id)")
            }
            if let y = face.firstLineTopY, abs(y - face.frame.minY - 20) > 1 {
                failures.append("First line inset \(y - face.frame.minY)pt in \(id)")
            }
            // Keep background texture below the mask in both palettes. On cool paper
            // dense halftone reaches a channel delta of 78 normally and 108 increased.
            let threshold: Int
            let minimum: Double
            switch face.kind {
            case .register: (threshold, minimum) = (meta.isIncreasedContrast ? 76 : 40, 0.60)
            case .chart: (threshold, minimum) = (meta.isIncreasedContrast ? 76 : 40, 0.67)
            case .field: (threshold, minimum) = (meta.isIncreasedContrast ? 112 : 80, 0.85)
            }
            let ratio = pixels.whitespace(in: rect, paper: face.paperRGB, threshold: threshold, distance: 6 * scale,
                                          glows: glows, accents: accents)
            whitespace[id] = ratio
            if ratio < minimum { failures.append("Insufficient whitespace \(id)") }
        }
    }
}

private struct PilaAuditReport: Codable {
    var s1MonochromeFallbacks = AgentSource.allCases.filter(PilaBrandStyle.usesVector).map(\.rawValue)
    var images: [PilaMeasurement] = []
    var contrast: [String: Double] = [:]
    var failures: [String] = []
    private(set) var passed = false

    mutating func finish() {
        passed = failures.isEmpty && !images.isEmpty && images.allSatisfy { $0.failures.isEmpty }
    }

    mutating func palettes() {
        func luminance(_ color: Color) -> Double {
            let c = NSColor(color).usingColorSpace(.sRGB)!
            func linear(_ v: Double) -> Double {
                v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
        }
        for surface in ["light", "dark", "notch"] {
            for increased in [false, true] {
                let p = PilaSurfaceTokens(isDark: surface != "light", isNotch: surface == "notch", isIncreasedContrast: increased)
                let levels = [p.ink, p.inkMuted, p.inkFaint].map { abs(luminance($0) - luminance(p.canvas)) }
                if !(levels[0] > levels[1] && levels[1] > levels[2]) {
                    failures.append("Source mark brightness order: \(surface), increased=\(increased)")
                }
                for (paper, bg) in [("warm", p.paperWarm), ("cool", p.paperCool), ("canvas", p.canvas)] {
                    let wash = NSColor(p.hoverWash).usingColorSpace(.sRGB)!
                    let base = NSColor(bg).usingColorSpace(.sRGB)!
                    func blend(_ front: CGFloat, _ back: CGFloat) -> Double {
                        back + (front - back) * wash.alphaComponent
                    }
                    let hovered = Color(red: blend(wash.redComponent, base.redComponent),
                                        green: blend(wash.greenComponent, base.greenComponent),
                                        blue: blend(wash.blueComponent, base.blueComponent))
                    for (name, ink) in [("hoverInk", p.ink), ("ink", p.ink), ("inkQuiet", p.inkQuiet), ("inkMuted", p.inkMuted)] {
                        let key = [surface, increased ? "increased" : "normal", paper, name].joined(separator: ".")
                        let a = luminance(ink), b = luminance(name == "hoverInk" ? hovered : bg)
                        let ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
                        contrast[key] = ratio
                        let structural = name == "inkMuted" && !increased
                        if ratio < (structural ? 2.9 : 4.5) ||
                            (structural && surface == "light" && paper != "canvas" && ratio > 3.2) {
                            failures.append("Contrast \(key)")
                        }
                    }
                }
            }
        }
    }

    mutating func check(_ url: URL, reference: PilaMetadata? = nil) {
        var measurement = PilaMeasurement(file: url.lastPathComponent)
        do {
            let meta = try reference ?? PilaMetadata.read(url)
            if reference == nil {
                guard ["light", "dark", "notch"].contains(meta.palette), meta.scale > 0 else {
                    throw PilaAuditError("Unknown palette or scale")
                }
                guard meta.palette == "light", meta.scale == 2 else { return }
            }
            let image = try pilaImage(url)
            if reference != nil && (image.width != 1080 || image.height != 1080) {
                throw PilaAuditError("Calibration expects a 1080 × 1080 reference")
            }
            try measurement.audit(image, meta, strict: reference == nil)
            if reference != nil {
                // Part 0 reports pixel spans, not Keel point sizes. R3 also
                // contains a smaller light on the map, separate from its header.
                let spans = ["sending": 23, "field": 15, "path": 21, "files": 20, "tide": 37, "ledger": 29]
                for orb in meta.orbs {
                    guard let expected = spans[orb.id], let actual = measurement.orbDiameters[orb.id],
                          abs(actual * meta.scale - Double(expected)) <= 1 else {
                        measurement.failures.append("Reference diameter mismatch \(orb.id)")
                        continue
                    }
                }
            }
        } catch {
            measurement.failures.append(String(describing: error))
        }
        images.append(measurement)
        let values = measurement.whitespace.sorted { $0.key < $1.key }.map { String(format: "%.2f%%", $0.value * 100) }
        let diameters = measurement.orbDiameters.sorted { $0.key < $1.key }.map {
            String(format: "%@=%.1f", $0.key, $0.value * (reference?.scale ?? 1))
        }
        print("\(measurement.failures.isEmpty ? "PASS" : "FAIL") \(measurement.file) orbs=\(measurement.orbCount) \(diameters) \(reference == nil ? "pt" : "px") outside=\(measurement.coloredPixels) whitespace=\(values.joined(separator: ","))")
        for failure in measurement.failures { print("  \(failure)") }
    }
}

// Coordinates are annotations of the supplied reference frames, not measured
// results. R2's 481px card represents 396pt in Part 0. Keep that common scale
// across the original video, including its wider horizontal tickets.
private struct PilaReference {
    let file: String
    let metadata: PilaMetadata
    var crop: CGRect {
        metadata.faces.reduce(CGRect.null) { $0.union($1.frame) }
            .applying(CGAffineTransform(scaleX: metadata.scale, y: metadata.scale)).integral
    }

    static let all: [Self] = {
        let scale = 481.0 / 396
        func points(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> CGRect {
            CGRect(x: x / scale, y: y / scale, width: width / scale, height: height / scale)
        }
        func face(_ id: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
                  _ tone: PilaCardTone = .warm, _ kind: PilaFaceKind = .register) -> PilaFaceRegistry.Record {
            .init(id: id, frame: points(x, y, w, h), kind: kind, tone: tone, paperRGB: tone == .warm ? 0xEEECE8 : 0xE9ECEF)
        }
        func orb(_ id: String, _ color: String, _ x: Double, _ y: Double, _ diameter: Double) -> PilaOrbRegistry.Record {
            .init(id: id, faceId: id, semantic: color, role: .lamp, outerFrame: points(x - diameter / 2, y - diameter / 2, diameter, diameter))
        }
        func ref(_ file: String, _ faces: [PilaFaceRegistry.Record], _ orbs: [PilaOrbRegistry.Record]) -> Self {
            .init(file: file, metadata: .init(palette: "light", scale: scale, faces: faces, orbs: orbs))
        }
        return [
            ref("f_01.png", [face("icons", 156, 350, 768, 380, .cool)], []),
            ref("k_0.6.png", [face("sending", 300, 287, 481, 294), face("contact", 300, 603, 481, 190)],
                [orb("sending", "blue", 400, 440, 22)]),
            ref("k_0.9.png", [face("field", 159, 366, 456, 348, .cool, .field), face("path", 637, 366, 284, 348, .cool)],
                [orb("field", "rose", 307, 647, 15), orb("path", "rose", 881, 405, 22)]),
            ref("k_1.3.png", [face("files", 158, 442, 764, 196)], [orb("files", "mint", 871, 499, 22)]),
            ref("k_1.7.png", [face("tide", 332, 275, 416, 531, .cool)], [orb("tide", "coral", 669, 399, 36)]),
            ref("k_2.2.png", [face("ledger", 186, 397, 343, 286), face("endpoint", 551, 397, 343, 286, .warm, .chart)],
                [orb("ledger", "indigo", 225, 432, 28)]),
        ]
    }()
}

// MARK: - Semantic lint

private enum PilaLint {
    static let legacy = """
        cardWarm cardCool cardElevated inkPrimary inkSecondary readableMetaInk decorativeInk
        hairlineWarm hairlineCool perforationWarm perforationCool pathStroke barcodeFill
        glowBlue glowIndigo glowMint glowCoral glowRose signalTextBlue signalTextMint signalTextAmber signalTextRed
        errorPillBg errorPillFg waitingPillBg waitingPillFg donePillBg donePillFg ceramicIndigo ceramicCobalt
        ringTrackFog ringBandTrack opticalCoral opticalCoralGlow opticalMint opticalMintSpill mintPaperTapeBg
        mintPaperTapeInk apertureChannelFill apertureChannelBorder aperturePeak apertureShutterNormal apertureAxisLine
        apertureMeanDash apertureBracketCobalt apertureFocusBlade dotScaleActive dotScaleEmpty mistGraySparse
        mistGrayDense waitChipBg waitChipBorder waitChipFg branchRail risoCacheRead risoInput risoOutput
        risoCacheWrite risoCliffNotch timeNightIndigo timeDayCobalt yearActiveInk yearMonthHighlight
        ceramicInk urgentNeighborInk mistGray timeHourInk signalRed signalGreen signalAmber
        """.split(whereSeparator: \.isWhitespace).joined(separator: "|")

    static let patterns: [(String, String)] = [
        ("system", #"\.\s*system\s*\("#), ("semibold", #"\.\s*semibold\b"#),
        ("bold", #"\.\s*bold\b"#), ("heavy", #"\.\s*heavy\b"#),
        ("systemImage", #"\bImage\s*\(\s*systemName\s*:"#),
        ("sourceIcon", #"\bAgentSourceIcon\s*(?:\.\s*init\s*)?\("#), ("monoText", #"\bmonoText\s*\("#),
        ("kpiNumerals", #"\bPilaDotNumerals\s*(?:\.\s*init\s*)?\((?!\s*(?:layout|stamp)\s*:)"#),
        ("kpiLayout", #"\bPilaDotStampFont\s*\.\s*kpiLayout\b"#),
        ("kpiUnit", #"\bPilaType\s*\.\s*kpiUnit\b"#),
        ("shadow", #"\.\s*shadow\s*\("#), ("capsuleBackground", #"\bin\s*:\s*Capsule\s*\(\s*\)"#),
        ("capsuleFill", #"\bCapsule\s*\(\s*\)\s*\.\s*fill\b"#),
        ("legacy", #"\b(?:"# + legacy + #")\b"#)
    ]

    // Work on masked UTF-16 so braces in comments and strings cannot change
    // the scope, and offsets stay in the same units as NSRegularExpression.
    private static func brandBody(in code: NSString) -> NSRange? {
        let header = code.range(of: #"\bstruct\s+PilaBrandGlyphView\b\s*(?::[^{]+)?\{"#,
                                options: .regularExpression)
        guard header.location != NSNotFound else { return nil }
        let start = NSMaxRange(header)
        var depth = 1
        for offset in start..<code.length {
            switch code.character(at: offset) {
            case 123: depth += 1 // {
            case 125: // }
                depth -= 1
                if depth == 0 { return NSRange(location: start, length: offset - start) }
            default: break
            }
        }
        return nil
    }

    static func scan(_ arguments: [String]) throws {
        let manager = FileManager.default
        let allow = arguments.contains("--allow-violations")
        var files = arguments.filter { $0 != "--allow-violations" }
        if files.isEmpty {
            files = try manager.contentsOfDirectory(atPath: "Sources")
                .filter { $0.hasPrefix("Views_Pila") && $0.hasSuffix(".swift") }
                .map { "Sources/" + $0 }
        }
        guard !files.isEmpty else { throw PilaAuditError("No Pila sources") }
        let whitelist = URL(fileURLWithPath: "Sources/Views_PilaPrimitives.swift").resolvingSymlinksInPath()
        let rules = try patterns.map { ($0.0, try NSRegularExpression(pattern: $0.1)) }
        let ignored = try NSRegularExpression(pattern: #"(?s:/\*.*?\*/)|//[^\n]*|"(?:\\.|[^"\\\n])*""#)
        var count = 0
        for file in Set(files).sorted() {
            let text = try String(contentsOfFile: file, encoding: .utf8)
            let source = text as NSString
            let clean = NSMutableString(string: text)
            let range = NSRange(location: 0, length: source.length)
            let shared = URL(fileURLWithPath: file).resolvingSymlinksInPath() == whitelist
            var brandFallbackLines = Set<Int>()
            let lines = text.components(separatedBy: "\n")
            var origins = [0]
            for line in lines { origins.append(origins.last! + line.utf16.count + 1) }
            func lineIndex(_ offset: Int) -> Int { (origins.firstIndex { $0 > offset } ?? origins.count) - 1 }
            for match in ignored.matches(in: text, range: range) {
                let part = source.substring(with: match.range)
                if shared, part.trimmingCharacters(in: .whitespaces) == "// pila-lint: allow brandFallback" {
                    let line = lineIndex(match.range.location)
                    let code = source.substring(with: NSRange(location: origins[line], length: match.range.location - origins[line]))
                    let target = code.trimmingCharacters(in: .whitespaces).isEmpty ? line + 1 : line
                    brandFallbackLines.insert(target)
                }
                clean.replaceCharacters(in: match.range, with: String(repeating: " ", count: match.range.length))
            }
            let brand = shared ? brandBody(in: clean) : nil
            var hits: [(start: Int, message: String)] = []
            for (rule, regex) in rules {
                for match in regex.matches(in: clean as String, range: range) {
                    let line = lineIndex(match.range.location)
                    if rule == "sourceIcon", brandFallbackLines.contains(line), let brand,
                       NSLocationInRange(match.range.location, brand) { continue }
                    let column = match.range.location - origins[line] + 1
                    hits.append((match.range.location, "\(file):\(line + 1):\(column) [\(rule)] \(lines[line].trimmingCharacters(in: .whitespaces))"))
                }
            }
            for hit in hits.sorted(by: { $0.start < $1.start }) { print(hit.message) }
            count += hits.count
        }
        print("Pila lint: \(Set(files).count) files, \(count) violations")
        if count > 0 && !allow { exit(1) }
    }
}

@MainActor
private enum PilaAuditCLI {
    static func run(_ arguments: [String]) throws -> Bool {
        // v4.1 checks are unconditional for Keel captures. Accept the old CLI alias.
        let args = arguments.filter { $0 != "--v41-strict" }
        guard let mode = args.first else { return false }
        if mode == "--pila-lint" {
            try PilaLint.scan(Array(args.dropFirst()))
            return true
        }
        guard ["--pila-calibrate", "--pila-audit", "--pila-compare", "--pila-foundation", "--pila-brand-blind", "--pila-tabs"].contains(mode) else { return false }
        let compareOld = mode == "--pila-compare" && args.count == 4 && args[2] == "--v40-dir"
            && !args[3].isEmpty && !args[3].hasPrefix("--")
        guard args.count == 2 || compareOld, !args[1].isEmpty, !args[1].hasPrefix("--") else {
            let options = mode == "--pila-compare" ? " [--v40-dir <directory>]" : ""
            throw PilaAuditError("Usage: \(mode) <directory>\(options)")
        }
        let dir = URL(fileURLWithPath: args[1], isDirectory: true)
        let manager = FileManager.default
        if ["--pila-compare", "--pila-foundation", "--pila-brand-blind", "--pila-tabs"].contains(mode) {
            try manager.createDirectory(at: dir, withIntermediateDirectories: true)
            if mode == "--pila-compare" {
                try compare(in: dir, v40: compareOld ? URL(fileURLWithPath: args[3], isDirectory: true) : nil)
            } else if mode == "--pila-tabs" { try verifyTabReservations(output: dir) }
            else if mode == "--pila-brand-blind" { try brandBlind(in: dir) }
            else { try foundation(in: dir) }
            return true
        }
        var report = PilaAuditReport()
        report.palettes()
        if mode == "--pila-calibrate" {
            for item in PilaReference.all {
                report.check(dir.appendingPathComponent(item.file), reference: item.metadata)
            }
        } else {
            let names = try manager.contentsOfDirectory(atPath: dir.path).sorted()
            for name in names where name.lowercased().hasSuffix(".png") { report.check(dir.appendingPathComponent(name)) }
            if report.images.isEmpty { report.failures.append("No Light 2× captures") }
            for name in names where name.hasSuffix(".png.pila-meta.json") {
                if !names.contains(String(name.dropLast(".pila-meta.json".count))) {
                    report.failures.append("Missing PNG for \(name)")
                }
            }
        }
        report.finish()
        if mode == "--pila-audit" {
            print("S1 monochrome fallback: \(report.s1MonochromeFallbacks.joined(separator: ", "))")
            try writePilaJSON(report, to: dir.appendingPathComponent("audit.json"))
        }
        for failure in report.failures { print("FAIL \(failure)") }
        print("Pila: \(report.images.count) images, \(report.contrast.count) contrast samples, \(report.passed ? "PASS" : "FAIL")")
        if !report.passed { exit(1) }
        return true
    }
}

// Foundation fixtures exercise the shared components before the four page
// migrations. They use synthetic data, as do the other galleries above.
private struct PilaFoundationSheet: View {
    let loc: Localizer
    @Environment(\.agyTheme) private var theme

    private var path: some View {
        let sample = LiveTPSSnapshot(currentTPS: 42.6, peakTPS: 85, perSessionTPS: [:],
                                     sparkline: [12, 21, 52, 40, 47, 85, 68, 42.6], isWorking: true)
        return PilaDuplexCard(axis: .sideBySide, splitFraction: 0.52, tone: .cool, bleed: .leading,
                              primaryId: "path", secondaryId: "rate", primaryKind: .field) {
            PilaHalftonePath(snapshot: sample, candidate: .init(id: "now", priority: .p2, semantic: .blue, faceId: "path"))
        } secondary: {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    PilaType.title.text("Flow").frame(height: 24).pilaFirstLine()
                    PilaType.heroValue.text("42.6 t/s").frame(height: 24)
                }
                PilaRegister(style: .list, rows: [.init(key: "Codex", value: "01", selected: true)])
            }
        }
        .frame(height: 160)
    }

    private var barcode: some View {
        let slots = (1...31).map { day in
            PilaCalendarBarInput(dayKey: String(format: "2026-12-%02d", day), dayOfMonth: day,
                                 value: Double(day * 7 % 11), isMissing: day == 6, isFuture: day > 16, isToday: day == 16)
        }
        let plot = PilaBarcodeLayout.build(slots: slots, availableWidth: 352, mode: .bilateral,
                                            cliffDayKeys: ["2026-12-16"],
                                            labelWidths: PilaBarcode.labelWidths(for: slots, language: loc.language))
        return PilaCard(faceId: "daily", kind: .chart) {
            VStack(spacing: 22) {
                HStack {
                    PilaType.label.text("DAILY")
                    Spacer()
                    if let peak = plot.peakSlot {
                        PilaType.label.text(String(format: "AVG $%.2f/D · PK %02d $%.2f",
                                                   plot.activeAverageValue, peak.dayOfMonth, peak.value))
                            .foregroundStyle(theme.pila.inkQuiet)
                    }
                }
                .foregroundStyle(theme.pila.inkMuted)
                PilaBarcode(layout: plot, accentIndex: plot.peakSlot?.index, accentColor: theme.pila.accentIndigo,
                            accentFaceId: "daily", accentSemantic: "indigo", showsAverage: true)
            }
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            PilaTypeSelector(options: ["Today", "Week", "Month"], selection: "Month",
                             onSelect: { _ in }, label: { $0 })
                .frame(width: 352, alignment: .leading)
            path
            PilaCard(faceId: "contact") {
                HStack(spacing: 30) {
                    PilaContactBlob()
                    PilaRegister(style: .colon, rows: [
                        .init(key: "Agent", value: "Codex"),
                        .init(key: "Time", value: "00:12"),
                    ])
                }
            }
            PilaCard(tone: .cool, faceId: "quota", kind: .chart) {
                HStack {
                    PilaDotRing(layout: .build(remainingFraction: 0.427, expectedRemainingFraction: 0.6))
                    VStack(spacing: 12) {
                        PilaRegister(style: .pillKey, rows: [.init(key: "Plan", value: "Plus")])
                        PilaDotScale(fraction: 0.427, dotCount: 40, tick: 0.6)
                        PilaHatchTrack(fraction: 0.427)
                        PilaDotNumerals(stamp: "SYNC")
                    }
                }
            }
            barcode
            PilaStateCard(state: .cooldown(retryAt: demoDate.addingTimeInterval(840), now: demoDate),
                          title: "Codex", candidate: .init(id: "limited", priority: .p1, semantic: .coral, faceId: "error"),
                          action: {})
            PilaSkeletonCard(labels: ["Agent", "Plan", "Time"])
            PilaStateCard(state: .stale, title: "Keel", description: loc("cachedData"), faceId: "stale", action: {})
        }
        .foregroundStyle(theme.pila.ink)
        .frame(width: 396).padding(12)
        .background(theme.pila.canvas)
        .environment(\.localizer, loc)
    }
}

private extension PilaAuditCLI {
    static func brandBlind(in dir: URL) throws {
        let theme = AGYTheme(visualMode: .pila, colorScheme: .light, isIncreasedContrast: false)
        var key = [String: [AgentSource]]()
        for scale in [1.0, 2.0] {
            let name = "sheet-\(Int(scale))x"
            // Independent, reproducible permutations. The PNGs contain no labels.
            let order: [AgentSource] = scale == 1 ? [.codex, .claudeCode, .antigravity]
                                                   : [.claudeCode, .antigravity, .codex]
            let sheet = VStack(spacing: 12) {
                ForEach([12, 15, 16, 14, 18, 20], id: \.self) { size in
                    HStack(spacing: 40) {
                        ForEach(order, id: \.self) { source in
                            PilaBrandGlyphView(source: source, size: CGFloat(size)).frame(width: 24, height: 24)
                        }
                    }
                }
            }
            .padding(32)
            .background(theme.pila.paperCool)
            .environment(\.agyTheme, theme)
            .environment(\.telemetryStaticRender, true)
            render(name, sheet, to: dir.path, scale: scale)
            key[name + ".png"] = order
        }
        try writePilaJSON(key, to: dir.appendingPathComponent("key.json"))
    }

    @MainActor struct ChromeCapture {
        let frames: PilaTabOriginRegistry.Value
        let orbs: PilaOrbRegistry.Value
        let image: CGImage

        init(_ view: some View, loc: Localizer, notch: Bool = false, dark: Bool = false, increased: Bool = false) throws {
            var frames = PilaTabOriginRegistry.defaultValue
            var orbs = PilaOrbRegistry.defaultValue
            let theme = AGYTheme(visualMode: .pila, colorScheme: dark || notch ? .dark : .light,
                                 isNotch: notch, isIncreasedContrast: increased)
            let capture = view.background(theme.pila.canvas)
                .environment(\.localizer, loc)
                .environment(\.agyTheme, theme)
                .environment(\.telemetryStaticRender, true)
                .environment(\.pilaOrbGrants, ["shell.live"])
                .environment(\.displayScale, 2)
                .overlayPreferenceValue(PilaTabOriginRegistry.self) { values in
                    let _ = frames = values
                    Color.clear
                }
                .overlayPreferenceValue(PilaOrbRegistry.self) { values in
                    let _ = orbs = values
                    Color.clear
                }
            let renderer = ImageRenderer(content: capture)
            renderer.scale = 2
            guard let image = renderer.cgImage else { throw PilaAuditError("Chrome capture failed") }
            self.frames = frames
            self.orbs = orbs
            self.image = image
        }

        func frame(_ key: PilaTabOriginRegistry.Element) throws -> CGRect {
            guard let value = frames[key] else { throw PilaAuditError("Missing rendered frame for \(key)") }
            return value
        }
    }

    static func verifyTabReservations(output: URL? = nil) throws {
        var variants = 0
        var measurements = [String: [[Double]]]()
        for language in AppLanguage.allCases {
            let loc = Localizer(language: language)
            try verifyFilterOrigins(loc)
            for count in [4, 5] {
                let tabs = Array([DisplayTab.cost, .tokens, .time, .session, .subscription].prefix(count))
                let layout = PilaTabLayout.fixed(tabs: tabs, loc: loc) { $0.pilaAbbreviation(loc) }
                let suffix = PilaType.emphasis.measuredWidth(" · 99+", language: language)
                guard layout.spacing >= 12, layout.slots[3].suffixWidth == suffix,
                      abs(layout.slots[count - 1].maxX - 352) < 0.5 else {
                    throw PilaAuditError("Tab reservations failed for \(language) \(count)")
                }
                var reference: [[Double]]?
                for selected in tabs.indices {
                    for live in [0, 9, 99, 100, 999] {
                        for alert in [false, true] {
                            let key = "\(language.rawValue)-\(count)-\(selected)-\(live)-\(alert)"
                            let bar = PilaChromeTabBar(items: tabs, selection: .constant(tabs[selected]), liveCount: live,
                                                       statuses: [.init(source: .codex, isWaiting: alert)], loc: loc)
                            let shot = try ChromeCapture(bar.frame(width: 420), loc: loc)
                            let origins = try verifyTabOrigins(shot, layout, selected, live, alert, key)
                            if let reference {
                                for (a, b) in zip(reference.joined(), origins.joined()) where abs(a - b) > 0.5 {
                                    throw PilaAuditError("Tab drift in \(key): \(a) → \(b)")
                                }
                            } else { reference = origins }
                            if output != nil { measurements[key] = origins }
                            variants += 1
                        }
                    }
                }
            }
        }
        if let output { try writePilaJSON(measurements, to: output.appendingPathComponent("tab-origins.json")) }
        print("Pila tabs: \(variants) rendered variants, 4 localized fixed-count selectors PASS")
    }

    static func verifyTabOrigins(_ shot: ChromeCapture, _ layout: PilaTabLayout, _ selected: Int,
                                 _ live: Int, _ alert: Bool, _ key: String) throws -> [[Double]] {
        let dot = try shot.frame(.dot)
        guard shot.image.width == 840, shot.image.height == 64,
              abs(dot.minX - (24 + layout.slots[selected].x)) <= 0.5, dot.width == 4 else {
            throw PilaAuditError("Tab frame or hanging dot in \(key): \(dot)")
        }
        var origins = [[Double]]()
        for (i, slot) in layout.slots.enumerated() {
            let name = try shot.frame(.name(i))
            let index = layout.style == .indexed ? try shot.frame(.index(i)) : name
            let cell = try shot.frame(.slot(i))
            guard abs(index.minX - (34 + slot.x)) <= 0.5, abs(name.minX - (34 + slot.nameX)) <= 0.5,
                  abs(cell.maxX - (34 + slot.maxX)) <= 0.5, cell.height >= 24, name.maxX <= cell.maxX + 0.5 else {
                throw PilaAuditError("Tab drift in \(key) #\(i): \(index), \(name), \(cell), expected \(slot)")
            }
            origins.append([index.minX, name.minX, cell.maxX])
        }
        let slot = layout.slots[3]
        let text = live == 0 ? "" : live > 99 ? " · 99+" : " · \(live)"
        let suffix = try shot.frame(.suffix(3, text))
        guard abs(suffix.minX - (34 + slot.nameX + slot.nameWidth)) <= 0.5,
              suffix.maxX <= 386, suffix.width <= slot.suffixWidth + 0.5 else {
            throw PilaAuditError("LIVE overflow in \(key): \(suffix)")
        }
        if alert && selected != 3 {
            guard shot.orbs.count == 1, let orb = shot.orbs.first, orb.role == .micro,
                  abs(orb.frame.midX - min(386, 34 + slot.maxX + 2)) <= 0.5,
                  orb.frame.midX <= 386, orb.frame.maxX <= 420, abs(orb.frame.midY - 5.5) <= 0.5 else {
                throw PilaAuditError("Incorrect LIVE badge in \(key): \(shot.orbs)")
            }
        } else if !shot.orbs.isEmpty { throw PilaAuditError("Unexpected LIVE badge in \(key)") }
        return origins
    }

    /// The frozen selector has no per-item preferences. Compare the first
    /// actual ink column in each name with an isolated run of the same font.
    static func verifyFilterOrigins(_ loc: Localizer) throws {
        let labels = ["filterAll", "filterRunning", "filterWaiting", "filterDone"].map { loc($0) }
        let numberWidth = PilaType.emphasis.measuredWidth("99+", language: loc.language)
        func firstInk(_ pixels: PilaPixels, near x: CGFloat) throws -> Double {
            for column in (Int(x * 2) - 6)..<(Int(x * 2) + 12) {
                guard column >= 0 && column < pixels.width else { continue }
                for y in 0..<pixels.height where pixels.rgba[(y * pixels.width + column) * 4] < 170 {
                    return Double(column) / 2
                }
            }
            throw PilaAuditError("Missing selector ink near \(x)pt (\(loc.language))")
        }
        for selected in labels {
            var baseline: [Double]?
            for count in [9, 10, 100] {
                let counts = Dictionary(uniqueKeysWithValues: labels.map { ($0, count) })
                let selector = PilaTypeSelector(options: labels, selection: selected, counts: counts,
                                                fixedCountWidth: true, onSelect: { _ in }, label: { $0 })
                    .frame(width: 352, alignment: .leading).frame(width: 420)
                let pixels = try PilaPixels(ChromeCapture(selector, loc: loc).image)
                var x = 34.0
                var origins = [Double]()
                for label in labels {
                    let type: PilaType = label == selected ? .emphasis : .quiet
                    let word = type.text(label, language: loc.language).foregroundStyle(Color.black).padding(4)
                    let reference = try PilaPixels(ChromeCapture(word, loc: loc).image)
                    let origin = try firstInk(pixels, near: x) - firstInk(reference, near: 4) + 4
                    guard abs(origin - x) <= 0.5 else {
                        throw PilaAuditError("Selector drift \(label) \(count): \(origin), expected \(x)")
                    }
                    origins.append(origin)
                    x += PilaType.emphasis.measuredWidth(label, language: loc.language) + 6 + numberWidth + 18
                }
                if let baseline, zip(baseline, origins).contains(where: { abs($0 - $1) > 0.5 }) {
                    throw PilaAuditError("Selector count shifted labels: \(baseline) → \(origins)")
                }
                baseline = origins
            }
        }
    }

    static func verifyAccentAndLineBoxes() throws {
        let theme = AGYTheme(visualMode: .pila, colorScheme: .light, isIncreasedContrast: false)
        let days = (1...4).map { day in
            PilaCalendarBarInput(dayKey: "2026-12-0\(day)", dayOfMonth: day,
                                 value: day == 2 ? 0 : 10, isMissing: day == 3, isFuture: day == 4)
        }
        let plot = PilaBarcodeLayout.build(slots: days, availableWidth: 352, mode: .bilateral)
        let focused = plot.focusing([days[0].dayKey: 5])
        for (layout, index, height) in [(plot, 0, 56.0), (focused, 0, 26.5), (plot.focusing([:]), 0, 0),
                                       (plot, 1, 0), (plot, 2, 0), (plot, 3, 0)] {
            let card = PilaDuplexCard(axis: .stacked, primaryId: "a", secondaryId: "b", secondaryKind: .chart) {
                PilaType.title.text("Cost").frame(height: 24).pilaFirstLine()
            } secondary: {
                VStack(alignment: .leading, spacing: 12) {
                    PilaType.label.text("DAILY").frame(height: 17).pilaFirstLine()
                    PilaBarcode(layout: layout, accentIndex: index, accentColor: theme.pila.accentIndigo,
                                accentFaceId: "b", accentSemantic: "indigo")
                }
            }
            .frame(width: 396, height: 336)
            .environment(\.agyTheme, theme)
            .environment(\.telemetryStaticRender, true)
            var meta = PilaMetadata(palette: "light", scale: 2, faces: [], orbs: [])
            let capture = card.overlayPreferenceValue(PilaFaceRegistry.self) { values in
                let _ = meta.faces = values
                Color.clear
            }.overlayPreferenceValue(PilaAccentRegistry.self) { values in
                let _ = meta.accents = values
                Color.clear
            }
            let renderer = ImageRenderer(content: capture)
            renderer.scale = 2
            guard let image = renderer.cgImage, meta.faces.count == 2,
                  meta.faces.allSatisfy({ abs(($0.firstLineTopY ?? -1) - $0.frame.minY - 20) <= 1 }),
                  meta.accents.count == (height > 0 ? 1 : 0),
                  (meta.accents.first?.rect.height ?? 0) == height else {
                throw PilaAuditError("Invalid duplex or accent registration at slot \(index)")
            }
            let pixels = try PilaPixels(image)
            let rects = meta.accents.map { $0.rect.applying(.init(scaleX: 2, y: 2)).insetBy(dx: -2, dy: -2) }
            guard pixels.coloredPixels(outside: [], allowedInk: rects) == 0,
                  (pixels.coloredPixels(outside: [], allowedInk: []) > 0) == (height > 0) else {
                throw PilaAuditError("Invalid barcode accent ink at slot \(index)")
            }
        }
    }

    static func foundation(in dir: URL) throws {
        try verifyTabReservations()
        try verifyAccentAndLineBoxes()
        guard PilaType.heroValue.nsFont.fontName == "Geist-Medium",
              PilaType.heroValue.size == 22, PilaType.heroValue.lineHeight == 24 else {
            throw PilaAuditError("Incorrect T2 font")
        }
        try verifyDuplexPaper()
        let stack = PilaEscapeStackBox()
        var events: [String] = []
        stack.push(id: "focus") { events.append("focus") }
        stack.push(id: "detail") {
            events.append("detail")
            stack.push(id: "reentrant") { events.append("reentrant") }
        }
        precondition(stack.dismissTop() && stack.dismissTop() && stack.dismissTop() && !stack.dismissTop())
        precondition(events == ["detail", "reentrant", "focus"])
        let time = makeStore(tab: .time, visualMode: .pila)
        time.enqueueScanWork = { DispatchWorkItem(block: $0) }
        precondition(time.pilaTimeRangeLabel(range: .month) == "2026.12")
        precondition(!time.pilaCanStepTime(range: .month, offset: 1))
        precondition(time.pilaTimeRangeLabel(range: .week) == "12.07–12.13")
        time.pilaStepTimeContext(range: .week, offset: -1)
        precondition(time.pilaTimeRangeLabel(range: .week) == "11.30–12.06")
        precondition(time.viewingYear == 2026 && time.viewingMonth == 11)
        precondition(time.pilaCanStepTime(range: .week, offset: -1))
        time.pilaStepTimeContext(range: .week, offset: -1)
        precondition(time.pilaTimeRangeLabel(range: .week) == "11.23–11.29")
        precondition(time.viewingYear == 2026 && time.viewingMonth == 11)
        precondition(time.pilaCanStepTime(range: .week, offset: 3))
        time.pilaStepTimeContext(range: .week, offset: 3)
        precondition(time.viewingYear == 2026 && time.viewingMonth == 12)
        precondition(time.pilaTimeRangeLabel(range: .week) == "12.14–12.20")
        precondition(!time.pilaCanStepTime(range: .week, offset: 1))
        time.pilaStepTimeContext(range: .week, offset: 1)
        precondition(time.pilaTimeRangeLabel(range: .week) == "12.14–12.20")
        for language in AppLanguage.allCases {
            let loc = Localizer(language: language)
            let theme = AGYTheme(visualMode: .pila, colorScheme: .light, isIncreasedContrast: false)
            let sheet = PilaFoundationSheet(loc: loc).pilaPanelRoot(store: time).environment(\.agyTheme, theme)
            let name = "pila-foundation-" + language.rawValue
            renderPilaPanel(name, sheet, to: dir.path, palette: "light")
            let meta = try PilaMetadata.read(dir.appendingPathComponent(name + ".png"))
            let rate = meta.faces.first { $0.id == "rate" }
            guard Set(meta.orbs.map(\.id)) == ["now", "limited"], meta.faces.count == 8,
                  meta.accents.map(\.faceId) == ["daily"], let rate, let first = rate.firstLineTopY,
                  abs(first - rate.frame.minY - 20) <= 1 else {
                throw PilaAuditError("Preference capture failed for \(name), \(meta.orbs.count) orbs, \(meta.faces.count) faces")
            }
        }
        let theme = AGYTheme(visualMode: .pila, colorScheme: .light, isIncreasedContrast: false)
        for scale in [1.0, 2.0] {
            renderPilaPanel("pila-glyphs-\(Int(scale))x", glyphs(theme), to: dir.path, palette: "light", scale: scale)
        }
        renderPilaPanel("pila-session-empty", empty, to: dir.path, palette: "light")
        for increased in [false, true] {
            let colors = AGYTheme(visualMode: .pila, colorScheme: .light, isIncreasedContrast: increased)
            let roles: [PilaOrbRole] = [.lamp, .focalLamp, .inline, .micro]
            let lights = VStack(spacing: 10) {
                ForEach(roles, id: \.self) { role in
                    PilaCard(faceId: role.rawValue) {
                        HStack {
                            PilaType.label.text(role.rawValue.uppercased()).foregroundStyle(colors.pila.inkMuted)
                            Spacer()
                            PilaOrb(candidate: .init(id: role.rawValue, role: role, priority: .p3,
                                                     semantic: .blue, faceId: role.rawValue))
                        }.frame(height: 24)
                    }
                }
            }.frame(width: 396).background(colors.pila.canvas).environment(\.agyTheme, colors)
            let name = "pila-roles" + (increased ? "-contrast" : "")
            renderPilaPanel(name, lights, to: dir.path, palette: "light", increased: increased)
            let url = dir.appendingPathComponent(name + ".png")
            let meta = try PilaMetadata.read(url)
            var report = PilaMeasurement(file: url.lastPathComponent)
            try report.audit(pilaImage(url), meta, strict: true)
            guard meta.orbs.map(\.role) == roles, report.failures.isEmpty else {
                throw PilaAuditError("Orb fixtures failed: \(report.failures) \(report.orbDiameters)")
            }
        }
        print("Pila foundation: PASS")
    }

    // A centered primary fill can leave both face registrations intact. Sample
    // the actual pixels at both ends of each unequal face and across the bridge.
    static func verifyDuplexPaper() throws {
        let theme = AGYTheme(visualMode: .pila, colorScheme: .light, isIncreasedContrast: false)
        for stacked in [true, false] {
            let ticket = PilaDuplexCard(axis: stacked ? .stacked : .sideBySide, splitFraction: 0.4,
                                        tone: .warm, secondaryTone: .cool, primaryId: "a", secondaryId: "b") {
                Color.clear
            } secondary: {
                Color.clear
            }
            .frame(width: 300, height: 300)
            .environment(\.agyTheme, theme)
            let renderer = ImageRenderer(content: ticket)
            renderer.scale = 2
            guard let image = renderer.cgImage else { throw PilaAuditError("Cannot render duplex probe") }
            let pixels = try PilaPixels(image)
            for d in [4, 108, 119, 121, 132, 296] {
                let x = stacked ? 150 : d, y = stacked ? d : 150
                let i = (2 * y * pixels.width + 2 * x) * 4
                let rgb = Int(pixels.rgba[i]) << 16 | Int(pixels.rgba[i + 1]) << 8 | Int(pixels.rgba[i + 2])
                guard rgb == (d < 120 ? 0xEEECE8 : 0xE9ECEF) else {
                    throw PilaAuditError("Duplex paper mismatch at (\(x), \(y)): \(String(rgb, radix: 16))")
                }
            }
        }
    }

    static func glyphs(_ theme: AGYTheme) -> some View {
        let ui = PilaDotGlyphKind.allCases.filter { PilaDotGlyphCatalog.gridSize(for: $0) == 9 }
        let columns = 6
        let rows = (ui.count + columns - 1) / columns
        return PilaCard(tone: .cool, faceId: "glyphs") {
            VStack(spacing: 18) {
                ForEach(0..<rows, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(ui.dropFirst(row * columns).prefix(columns), id: \.self) { kind in
                            PilaDotGlyph(kind: kind, size: 13)
                                .frame(width: 352 / CGFloat(columns), height: 24)
                        }
                    }
                }
                ForEach([12, 15, 16], id: \.self) { size in
                    HStack(spacing: 24) {
                        PilaDotGlyph(kind: .menu, size: CGFloat(size))
                        PilaDotGlyph(kind: .refresh, size: CGFloat(size))
                        PilaDotGlyph(kind: .keel, size: 14)
                        ForEach(AgentSource.allCases, id: \.self) { source in
                            PilaBrandGlyphView(source: source, size: CGFloat(size))
                        }
                    }.frame(height: 24)
                }
            }
        }
        .frame(width: 396)
        .environment(\.agyTheme, theme)
    }

    static var empty: some View {
        let theme = AGYTheme(visualMode: .pila, colorScheme: .light, isIncreasedContrast: false)
        let loc = Localizer(language: .en)
        return PilaCard(tone: .cool, faceId: "empty") {
            HStack(spacing: 40) {
                PilaCrosshairField()
                PilaType.title.text(loc("pilaNoSessions")).foregroundStyle(theme.pila.ink)
            }
        }
        .frame(width: 396)
        .environment(\.agyTheme, theme)
    }

    static func shellSpecimen(_ theme: AGYTheme) -> some View {
        let loc = Localizer(language: .en)
        return VStack(spacing: 10) {
            glyphs(theme)
            PilaStateCard(state: .stale, title: "Keel", description: loc("cachedData"), action: {})
        }
        .frame(width: 396)
        .background(theme.pila.canvas)
        .environment(\.agyTheme, theme)
        .environment(\.localizer, loc)
    }
}

private extension PilaAuditCLI {
    /// Composite at a common card width in an sRGB context. Center each
    /// crop in its cell without stretching, clipping or exposing its name.
    static func sheet(_ images: [CGImage], columns: Int, width: Int, to url: URL) throws {
        let gap = 32
        let heights = images.map { Int((Double($0.height) * Double(width) / Double($0.width)).rounded()) }
        let cell = heights.max() ?? 0
        let rows = (images.count + columns - 1) / columns
        let w = columns * (width + gap) + gap, h = rows * (cell + gap) + gap
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: agySRGBColorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw PilaAuditError("Cannot allocate comparison sheet") }
        ctx.setFillColor(NSColor(srgbRed: 253 / 255, green: 253 / 255, blue: 253 / 255, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        for (i, image) in images.enumerated() {
            let x = gap + i % columns * (width + gap)
            let y = gap + i / columns * (cell + gap) + (cell - heights[i]) / 2
            ctx.draw(image, in: CGRect(x: x, y: h - y - heights[i], width: width, height: heights[i]))
        }
        guard let image = ctx.makeImage(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw PilaAuditError("Cannot encode \(url.path)") }
        try data.write(to: url, options: .atomic)
    }

    static func compare(in dir: URL, v40: URL?) throws {
        let manager = FileManager.default
        let light = dir.deletingLastPathComponent().appendingPathComponent("light")
        let scratch = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: scratch) }
        let source = [dir, light].first { manager.fileExists(atPath: $0.appendingPathComponent("pila-cost.png").path) } ?? scratch
        if source == scratch {
            let contentBudget = PanelHeightBudget.maxContentHeight(hostAvailableHeight: 900, isNotch: false, notchClosedHeight: 32)
            var harness = PilaRenderHarness(dir: scratch.path, dark: false, notch: false, loc: .init(language: .en),
                                            contentBudget: contentBudget)
            harness.captureGlyphs()
            harness.renderPilaUsage(.cost)
            harness.renderPilaLive(.sessions)
            harness.renderPilaLive(.detailAndScrub)
            harness.renderPilaUsage(.tokens)
            harness.renderPilaTimePlan(.time)
            harness.renderPilaTimePlan(.plan)
        }

        func crop(_ image: CGImage, _ rect: CGRect) throws -> CGImage {
            guard CGRect(x: 0, y: 0, width: image.width, height: image.height).contains(rect.integral),
                  let cropped = image.cropping(to: rect.integral) else {
                throw PilaAuditError("Invalid comparison crop \(rect)")
            }
            return cropped
        }
        func panel(_ name: String) -> URL { source.appendingPathComponent("pila-\(name).png") }
        func card(_ name: String, _ ids: String..., requiring hero: String? = nil) throws -> CGImage {
            let url = panel(name)
            let meta = try PilaMetadata.read(url)
            let required = ids + (hero.map { [$0] } ?? [])
            guard meta.palette == "light", meta.scale == 2,
                  required.allSatisfy({ id in meta.faces.filter { $0.id == id }.count == 1 }) else {
                throw PilaAuditError("Missing or duplicate Light 2× faces for \(name) \(required)")
            }
            let frame = meta.faces.filter { ids.contains($0.id) }.reduce(CGRect.null) { $0.union($1.frame) }
            guard abs(frame.width - 396) < 0.01 else { throw PilaAuditError("Incomplete card for \(name)") }
            return try crop(pilaImage(url), frame.applying(CGAffineTransform(scaleX: meta.scale, y: meta.scale)))
        }
        // P5 is a specimen of the production glyph catalog and state card.
        // Both faces belong in the crop, even when reading cached captures.
        let shell = try card("glyphs-and-state", "glyphs", "state")
        let refs = PilaReference.all
        let originals = try refs.map { try pilaImage(URL(fileURLWithPath: "docs/pila-reference/" + $0.file)) }
        let referenceCards = try refs.indices.map { try crop(originals[$0], refs[$0].crop) }
        func half(_ index: Int, _ face: Int) throws -> CGImage {
            let meta = refs[index].metadata
            let rect = meta.faces[face].frame.applying(CGAffineTransform(scaleX: meta.scale, y: meta.scale))
            return try crop(originals[index], rect)
        }
        let keel = try [
            card("cost", "cost.hero", "cost.daily"),
            card("session", "live.deck.field", "live.deck"),
            card("session-detail-expanded", "live-sessions"),
            card("tokens", "tokens.cache", requiring: "tokens.hero"),
            shell,
            card("session-empty", "live-empty"),
            card("time-week", "time.hero", "time-week-field"),
            card("tokens", "tokens.matrix"),
            card("plan", "plan.quota", "plan.ledger")
        ]
        // R2's nine-state register, excluding the crosshair field used in P6.
        let sendingList = try crop(originals[1], CGRect(x: 500, y: 350, width: 257, height: 182))
        let r = referenceCards
        let pairs: [[CGImage]] = try [[r[5], r[4]], [r[2]], [half(1, 1), r[4]], [r[3]], [r[0]],
                                      [half(1, 0)], [half(2, 0), r[4]], [r[0], sendingList], [r[3], r[4]]]
        for (i, references) in pairs.enumerated() {
            try sheet([keel[i]] + references, columns: references.count + 1, width: 792,
                      to: dir.appendingPathComponent("P\(i + 1).png"))
        }
        let pages = ["cost", "tokens", "time-week", "session", "plan"]
        let full = try pages.map { try pilaImage(panel($0)) }
        if let v40 {
            let old = manager.fileExists(atPath: v40.appendingPathComponent("pila-cost.png").path)
                ? v40 : v40.appendingPathComponent("light")
            for (name, current) in zip(pages, full) {
                let previous = try pilaImage(old.appendingPathComponent("pila-\(name).png"))
                try sheet([previous, current], columns: 2, width: 840,
                          to: dir.appendingPathComponent("v40-v41-\(name).png"))
            }
            print("Wrote 5 side-by-side sheets (v4.0 left, v4.1 right)")
        }
        try sheet(full, columns: 5, width: 840, to: dir.appendingPathComponent("five-pages.png"))
        let blind = (keel.enumerated().map { ("P\($0.offset + 1)", $0.element) } +
                     r.enumerated().map { ("R\($0.offset + 1)", $0.element) }).shuffled()
        try sheet(blind.map(\.1), columns: 5, width: 600, to: dir.appendingPathComponent("blind-test.png"))
        try writePilaJSON(["rowMajor": blind.map(\.0)], to: dir.appendingPathComponent("blind-test-key.json"))
        print("Wrote P1–P9, five pages, blind-test.png and blind-test-key.json to \(dir.path)")
    }
}

// MARK: - Track D. Exercise the production shell with isolated, registered state cards.

/// Use real SwiftUI focus without depending on the Mac's Tab navigation preference.
private struct PilaEscapeFixture: View {
    let monitor: PopoverKeyboardShortcutMonitor
    var requested: PopoverEscapeRoute.Focus = .canvas
    @FocusState private var focused: PopoverEscapeRoute.Focus?

    var body: some View {
        HStack {
            Button("TODAY") {}
                .buttonStyle(.plain).focusable()
                .focused($focused, equals: .action)
                .modifier(PilaActionFocus())
            HStack {
                Text("Barcode").focusable().focused($focused, equals: .barcode)
                    .focusedValue(\.pilaChartFocus, .barcode)
                Text("Matrix").focusable().focused($focused, equals: .matrix)
                    .focusedValue(\.pilaChartFocus, .matrix)
            }
            .modifier(PilaActionFocus())
        }
        .background { PopoverShortcutHost(monitor: monitor).frame(width: 0, height: 0) }
        .onChange(of: requested) { focused = $0 == .canvas ? nil : $0 }
    }
}

private extension PilaRenderHarness {
    mutating func renderPilaShell() throws {
        try PilaAuditCLI.verifyTabReservations()
        try verifyHeaders()
        try verifySourceMarks()
        verifyPlanDetail()
        let store = fixture(.cost)
        verifyEscape()
        for tab in DisplayTab.allCases { verifyResponderOrder(fixture(tab)) }
        store.currentMonthLoadPhase = .empty
        for language in AppLanguage.allCases {
            store.language = language
            let loc = Localizer(language: language)
            var widest: CGFloat = 0
            for age: TimeInterval in [0.0, 120, 59 * 60, 23 * 3600, 999 * 86400, -1] {
                store.isLoading = age < 0
                store.lastUpdate = Date.now.addingTimeInterval(-age)
                let footer = PilaShellFooter(store: store, showsWordmark: true, onQuit: {})
                    .fixedSize()
                    .environment(\.localizer, loc)
                    .environment(\.agyTheme, AGYTheme(visualMode: .pila, colorScheme: dark ? .dark : .light, isNotch: notch))
                    .environment(\.telemetryStaticRender, true)
                let shot = try PilaAuditCLI.ChromeCapture(footer, loc: loc)
                let size = CGSize(width: CGFloat(shot.image.width) / 2, height: CGFloat(shot.image.height) / 2)
                let elapsed = timeAgo(store.lastUpdate!, loc)
                let updated: String
                switch language {
                case .en: updated = "UPDATED " + elapsed.uppercased()
                case .zhHans, .zhHant: updated = elapsed + "更新"
                case .ja: updated = elapsed + "に更新"
                }
                let expected = store.isLoading ? loc("pilaShellSyncing") : updated
                let status = try shot.frame(.footerStatus(expected))
                // With .fixedSize() the trailing controls take exactly 4×24 + 3×8.
                // Extra shortcut labels would add intrinsic width after the timestamp.
                guard size.height == 30, size.width <= 352, abs(size.width - status.maxX - 120) <= 0.5,
                      !expected.contains("⌘"), language == .en || !expected.contains(" ") else {
                    throw PilaAuditError("Footer \(language): \(size) \(expected) \(status)")
                }
                widest = max(widest, size.width)
            }
            print("Pila footer \(language.rawValue) including narrow-ear wordmark: \(widest)pt")
            store.isLoading = false
            store.lastUpdate = Date.now.addingTimeInterval(-999 * 86400)
            capture("shell-\(language.rawValue)", store, earWidth: 95)
        }
        store.language = .en
        store.lastUpdate = Date.now.addingTimeInterval(-120)
        capture("shell", store)
        store.setPreviewMultiSource(state: .init(enabledSources: [.antigravity]))
        store.hasOAuthToken = false
        precondition(!store.hasPlanTabSurface)
        capture("shell-four-tabs", store)

        let sessions = store.sessionStore
        let waiting = (0..<12).map { index in
            SessionInfo(pid: 7100 + index, sessionId: "waiting-\(index)", cwd: "/demo/Keel",
                        status: .waiting, waitingFor: "input", kind: "cli")
        }
        let pids = Set(waiting.map(\.pid))
        let resolution = SessionLogic.reconcileDelegationsDetailed(sessions: waiting, manifests: [],
            alivePids: pids, authorizedOrphanSources: [], now: demoDate.timeIntervalSince1970)
        publishPreview(SessionScan(scannedAt: demoDate.timeIntervalSince1970, sessions: resolution.sessions,
            resolution: resolution, labels: [:], sourceAuthEpoch: sessions.liveSnapshot.sourceAuthEpoch,
            rawObservedSessions: waiting, alivePids: pids), to: sessions)
        precondition(sessions.filteredLiveCount == 12 && sessions.keelLiveStatus.anyWaiting && !sessions.keelLiveStatus.anyError)
        store.hasOAuthToken = true
        capture("shell-wait-12", store)
        let prefix = notch ? "notch-pila-" : "pila-"
        let png = URL(fileURLWithPath: dir).appendingPathComponent(prefix + "shell-wait-12.png")
        let meta = try PilaMetadata.read(png)
        precondition(meta.faces.count == 1 && meta.orbs.map(\.semantic) == ["rose"] && meta.orbs.first?.faceId == "shell.tabbar")
        if notch { try renderCompactWings() }
    }

    func verifyHeaders() throws {
        typealias Shot = PilaAuditCLI.ChromeCapture
        // An in-flight index scan consumes the open event without scheduling
        // any file access. Only openBlackBox(nil) clears the stale preference.
        let sessions = SessionStore()
        sessions.replayState = .init(indexPhase: .loading(cached: [], generation: 1),
                                     indexGeneration: 1, pendingPreferredMissionId: "previous")
        PilaShellHeader.selectDeck(.blackBox, sessions: sessions)
        precondition(sessions.deckMode == .blackBox && sessions.replayState.pendingPreferredMissionId == nil)
        PilaShellHeader.selectDeck(.live, sessions: sessions)
        precondition(sessions.deckMode == .live && sessions.replayState.indexGeneration == 1)

        let store = fixture(.session)
        for language in AppLanguage.allCases {
            let loc = Localizer(language: language)
            for mode in SessionDeckMode.allCases {
                store.sessionStore.deckMode = mode
                let header = PilaShellHeader(store: store, tab: .session).frame(width: 420)
                let capture = try Shot(header, loc: loc)
                let mark = try capture.frame(.wordmark)
                let context = try capture.frame(.context)
                let width = PilaNotchEars.deckWidth(
                    live: PilaType.emphasis.measuredWidth(loc("sessionModeLive"), language: language),
                    blackBox: PilaType.emphasis.measuredWidth(loc("sessionModeBlackBox"), language: language))
                guard abs(mark.midX - 210) <= 0.5, context.minX - mark.maxX >= 12, context.height >= 24,
                      abs(context.width - width) <= 0.5, abs(context.maxX - 408) <= 0.5 else {
                    throw PilaAuditError("Deck context \(language), \(mode): \(mark) \(context) expected \(width)")
                }
            }
        }
        store.sessionStore.deckMode = .live
        let week = fixture(.time, .week)
        for width in [60, 95, 96, 112] {
            let ears = PilaNotchEars(cameraWidth: DemoNotch.cameraWidth(for: CGFloat(width)))
            for page in [store, week] {
                let header = PilaShellHeader(store: page, tab: page.selectedTab, ears: ears)
                let shot = try Shot(header.frame(width: 456), loc: loc, notch: true)
                let row = try shot.frame(.lowerRow)
                let sources = try shot.frame(.sources)
                let context = try shot.frame(.context)
                guard row.minX == 52, row.width == 352, row.minY >= 32,
                      sources.minX == row.minX, sources.minY >= 32, context.maxX == row.maxX,
                      context.minY >= 32, context.minX - sources.maxX >= 12 else {
                    throw PilaAuditError("Ear \(width), \(page.selectedTab): \(row) \(sources) \(context)")
                }
            }
        }
        print("Pila header: 4 languages, both decks, Week and LIVE lower rows at 60/95/96/112pt PASS")
    }

    func verifySourceMarks() throws {
        for increased in [false, true] {
            try verifySourceMarks(increased: increased)
        }
    }

    private func verifySourceMarks(increased: Bool) throws {
        let loc = Localizer(language: .en)
        let p = PilaSurfaceTokens(isDark: dark, isNotch: notch, isIncreasedContrast: increased)
        func capture(_ view: some View) throws -> PilaPixels {
            try PilaPixels(PilaAuditCLI.ChromeCapture(view, loc: loc, notch: notch, dark: dark, increased: increased).image)
        }
        let canvas = try capture(Color.clear.frame(width: 24, height: 24))
        for source in AgentSource.allCases {
            precondition(PilaDotGlyphCatalog.gridSize(for: source.pilaShellGlyph) == 11)
            for override: Bool? in [false, true, nil] {
                for (enabled, selected, highlighted) in [(true, true, false), (true, false, false),
                                                         (true, false, true), (false, false, false)] {
                    let tint = !enabled ? p.inkFaint : (selected || highlighted ? p.ink : p.inkMuted)
                    for busy in [true, false] {
                        let state = PilaBrandButtonState(enabled: enabled, selected: selected, highlighted: highlighted, busy: busy)
                        let pixels = try capture(PilaSourceMark(source: source, state: state, useMonochromeFallback: override))
                        guard pixels.width == 48, pixels.height == 48 else { throw PilaAuditError("Brand hit target") }
                        let bottom = (43 * 48 * 4)..<(48 * 48 * 4)
                        guard pixels.rgba[bottom] == canvas.rgba[bottom] else {
                            throw PilaAuditError("Unexpected brand underline \(source) in rows 43...47")
                        }
                        // Compare every pixel against an independently sized and tinted glyph,
                        // including the entire busy disc and its antialiased perimeter.
                        let reference = PilaBrandGlyphView(source: source, size: 15, tint: tint,
                                                           useMonochromeFallback: override ?? false)
                            .frame(width: 24, height: 24)
                            .overlay {
                                if busy { Circle().fill(p.ink).frame(width: 4, height: 4).position(x: 21, y: 3) }
                            }
                        guard pixels.rgba == (try capture(reference)).rgba else {
                            throw PilaAuditError("Brand tint or busy dot mismatch: \(source), \(state)")
                        }
                    }
                }
            }
        }
    }

    func verifyPlanDetail() {
        let store = fixture(.subscription)
        let collapsed = PanelHeightKey.make(store: store)
        precondition(collapsed.pilaPlanDetail == nil && collapsed.shouldPersistToMemory)
        store.pilaPlanPrimarySource = .codex
        let expanded = PanelHeightKey.make(store: store)
        precondition(expanded != collapsed && expanded.pilaPlanDetail == .codex && !expanded.shouldPersistToMemory)
        precondition(!collapsed.hasTransientHeight && expanded.hasTransientHeight)
        var heights = PanelHeightState(initialKey: collapsed, defaultHeight: 277)
        _ = heights.recordMeasurement(for: collapsed, height: 277, remember: !collapsed.hasTransientHeight)
        _ = heights.switchKey(to: expanded)
        _ = heights.recordMeasurement(for: expanded, height: 610, remember: !expanded.hasTransientHeight)
        precondition(heights.currentHeight == 610 && heights.memory == [collapsed: 277])
        precondition(heights.switchKey(to: collapsed)?.height == 277)
        precondition(PanelHeightKey.make(store: store, tabOverride: .cost).pilaPlanDetail == nil)
        store.pilaEscape.push(id: "plan-child") {}
        precondition(store.handlePilaEscape() && store.pilaPlanPrimarySource == .codex)
        precondition(store.handlePilaEscape() && store.pilaPlanPrimarySource == nil && !store.handlePilaEscape())
        // Exercise the store and shared stack without a SwiftUI mount between events.
        store.togglePlanOverflow(for: .antigravity)
        store.pilaPlanPrimarySource = .codex
        store.isPlanAuthDisclosureExpanded = true
        store.togglePlanOverflow(for: .claudeCode)
        precondition(store.handlePilaEscape() && store.expandedPlanSources == [.antigravity])
        precondition(PanelHeightKey.make(store: store).planDisclosureExpanded)
        precondition(store.handlePilaEscape() && !store.isPlanAuthDisclosureExpanded)
        precondition(store.handlePilaEscape() && store.pilaPlanPrimarySource == nil)
        precondition(store.handlePilaEscape() && store.expandedPlanSources.isEmpty && !store.handlePilaEscape())

        store.setPreviewMultiSource(state: .init(enabledSources: [.codex]))
        store.isPlanAuthDisclosureExpanded = true
        precondition(PanelHeightKey.make(store: store).planDisclosureExpanded)
        store.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: demoSources))
        precondition(!store.isPlanAuthDisclosureExpanded && !PanelHeightKey.make(store: store).planDisclosureExpanded)
        precondition(!store.handlePilaEscape())
        for replacement in [AgentSource.antigravity, nil] {
            store.pilaPlanPrimarySource = .codex
            store.isPlanAuthDisclosureExpanded = true
            precondition(PanelHeightKey.make(store: store).planDisclosureExpanded)
            store.pilaPlanPrimarySource = replacement
            precondition(!store.isPlanAuthDisclosureExpanded && !PanelHeightKey.make(store: store).planDisclosureExpanded)
        }
        for source in AgentSource.allCases {
            store.pilaPlanPrimarySource = source
            store.handlePilaPanelClosed()
            store.handlePilaPanelClosed()
            precondition(store.pilaPlanPrimarySource == nil && PanelHeightKey.make(store: store) == collapsed)
        }
        for mode in [TelemetryVisualMode.classic, .instrument] {
            store.visualMode = mode
            let key = PanelHeightKey.make(store: store)
            store.pilaPlanPrimarySource = .codex
            precondition(key == PanelHeightKey.make(store: store) && !store.handlePilaEscape())
            store.handlePilaPanelClosed()
        }
    }

    func verifyEscape() {
        for tab in [DisplayTab.cost, .tokens] {
            let store = fixture(tab)
            let model = ModelFocusObservable()
            model.syncScope(.init(tab: tab, period: .month, monthKey: "2026-12", visualMode: .pila,
                                  usageFilter: store.dataSources.usageFilter,
                                  effectiveSourcesMask: store.dataSources.effectiveUsageSourcesMask,
                                  deviceScopeRevision: store.deviceScopeRevision, isPanelVisible: true))
            let actions = PilaUsageActions(onToggleDay: store.toggleDayDrillDown,
                onToggleWorkspace: store.toggleWorkspaceDrillDown, onCollapseDrillDown: store.collapseDrillDown,
                onOpenReplay: store.openDrillDownReplay)
            let router = PilaUsageRouter(actions: actions, onSelectScope: { store.selectedPeriodScope = $0 },
                                          onFocus: model.setFocusedTarget)
            router.bindEscape(store.pilaEscape)
            let target = ModelFocusTarget.single(store.month!.models[0].id)
            let day = store.dailyBreakdown!.first { $0.day == 11 }!
            let panel = NotchPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 120))
            panel.isInteractive = true
            let monitor = PopoverKeyboardShortcutMonitor()
            var closes = 0
            panel.onCancelOperation = { if !store.handlePilaEscape() { closes += 1 } }
            store.isPanelVisible = true
            monitor.configure(store: store, onClose: { closes += 1 }, active: true)
            defer {
                monitor.uninstall()
                store.isPanelVisible = false
                panel.onCancelOperation = nil
                panel.close()
            }
            let host = NSHostingView(rootView: PilaEscapeFixture(monitor: monitor))
            panel.contentView = host
            host.layoutSubtreeIfNeeded()
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
            func focus(_ role: PopoverEscapeRoute.Focus) {
                host.rootView.requested = role
                host.layoutSubtreeIfNeeded()
                precondition(monitor.focus == role, "Expected \(role), got \(monitor.focus) on \(tab)")
                precondition(panel.firstResponder === host)
            }
            let roles: [PopoverEscapeRoute.Focus] = tab == .cost ? [.canvas, .barcode] : [.canvas, .barcode, .matrix]
            precondition(panel.makeFirstResponder(host))
            for role in roles {
                closes = 0
                router.focusModel(target)
                router.actions.onToggleDay!(day.day, day)
                if role != .canvas {
                    focus(.action)
                    precondition(!monitor.handleKeyDown(event))
                    host.keyDown(with: event)
                    host.layoutSubtreeIfNeeded()
                    precondition(monitor.focus == .canvas && closes == 0)
                }
                focus(role)
                precondition(store.pilaEscape.stack.entries.map(\.id) == PilaUsageEscape.allCases.map(\.rawValue))
                precondition(store.costDrillDown.isExpanded)
                precondition(monitor.handleKeyDown(event))
                precondition(!store.costDrillDown.isExpanded && model.focusedTarget == target && store.pilaPinnedDay == day.dateString)
                precondition(monitor.handleKeyDown(event))
                precondition(model.focusedTarget == nil && store.pilaPinnedDay == day.dateString)
                precondition(monitor.handleKeyDown(event))
                precondition(store.pilaPinnedDay == nil && closes == 0)
                precondition(monitor.handleKeyDown(event) && closes == 1)
            }
            router.actions.onToggleDay!(day.day, day)
            router.actions.onToggleDay!(day.day, day)
            precondition(!store.costDrillDown.isExpanded && store.pilaPinnedDay == nil && !store.handlePilaEscape())
            router.actions.onToggleDay!(day.day, day)
            router.onSelectScope(.week)
            precondition(!store.costDrillDown.isExpanded && store.pilaPinnedDay == nil && !store.handlePilaEscape())
            router.actions.onToggleDay!(day.day, day)
            router.actions.onCollapseDrillDown!()
            store.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: [.codex]))
            precondition(store.pilaPinnedDay == nil && !store.handlePilaEscape())
            router.actions.onToggleDay!(day.day, day)
            store.viewingMonth = 11
            precondition(!store.costDrillDown.isExpanded && store.pilaPinnedDay == nil && !store.handlePilaEscape())
        }
    }

    func renderCompactWings() throws {
        let store = fixture(.cost)
        let vm = NotchViewModel()
        vm.closedNotchSize = CGSize(width: DemoNotch.cameraWidth(for: 112), height: 32)
        let owner = SessionKey(source: .antigravity, rawId: "a1aa0001-0000-0000-0000-000000000001")
        let sessions = store.sessionStore
        let stream = sessions.liveTPS
        let isolated = SessionStore()
        isolated.setEnabledSources(store.dataSources.enabledSources)
        isolated.setActiveSources(store.dataSources.activeSources)
        func captureWing(_ name: String, _ source: SessionStore, _ semantic: PilaOrbSemantic?) throws {
            for increased in [false, true] {
                store.pilaIncreasedContrast = increased
                let compact = CompactNotchView(store: store, sessionStore: source, vm: vm,
                                               notchWidth: vm.closedNotchSize.width, notchHeight: vm.closedNotchSize.height)
                    .background(NotchShape().fill(.black))
                    .environment(\.colorScheme, .dark)
                let file = "notch-pila-compact-" + name + (increased ? "-contrast" : "")
                let size = renderPilaPanel(file, compact, to: dir, palette: "notch", limit: 1, increased: increased)
                let meta = try PilaMetadata.read(URL(fileURLWithPath: dir).appendingPathComponent(file + ".png"))
                precondition(size.height == 32 && meta.orbs.map(\.semantic) == (semantic.map { [$0.rawValue] } ?? []))
                precondition(meta.orbs.allSatisfy { $0.faceId == "notch.compact.right" && $0.role == .micro })
            }
        }
        for reason in [NotchWingAlertReason.childInput, .childStalled] {
            vm.activePresentation = NotchWingPresentation(ownerSessionKey: owner, triggerSource: .codex,
                delegationKey: .init(childSource: .codex, jobId: "replay-verify", round: 2),
                workspace: "Keel", reason: reason, needsConfirm: false)
            try captureWing(reason == .childInput ? "alert" : "stalled", sessions, reason == .childInput ? .rose : .coral)
        }
        vm.activePresentation = nil
        let running = SessionInfo(pid: 6101, sessionId: owner.rawId, cwd: "/demo/Keel", status: .busy)
        let resolution = SessionLogic.reconcileDelegationsDetailed(sessions: [running], manifests: [],
            alivePids: [6101], authorizedOrphanSources: [], now: demoDate.timeIntervalSince1970)
        publishPreview(SessionScan(sessions: resolution.sessions, resolution: resolution, labels: [:], liveTPS: stream,
            enabledSources: demoSources, sourceAuthEpoch: isolated.liveSnapshot.sourceAuthEpoch,
            rawObservedSessions: [running], alivePids: [6101]), to: isolated)
        isolated.liveTPS = stream
        precondition(!isolated.keelLiveStatus.anyWaiting && sessions.keelLiveStatus.anyWaiting)
        try captureWing("streaming", isolated, .blue)
        try captureWing("streaming-with-wait", sessions, .blue)
        isolated.liveTPS = .init(currentTPS: 0, peakTPS: 0, perSessionTPS: [:], sparkline: [],
                                  isWorking: true, activeGeneratingCount: 2, thinkingSessionCount: 2)
        try captureWing("thinking", isolated, nil)
        let idle = SessionStore()
        vm.activePresentation = NotchWingPresentation(ownerSessionKey: owner, triggerSource: .antigravity,
            workspace: "Keel", surface: "CLI", reason: .done, needsConfirm: false, isDone: true)
        try captureWing("done", idle, .mint)
        vm.activePresentation = nil
        try captureWing("fallback", idle, nil)
    }
}

private extension PilaRenderHarness {
    /// Exercise the monitor with window-scoped events. Keep the test panel
    /// offscreen and dispatch locally only. Never synthesize system input.
    func verifyResponderOrder(_ store: UsageStore) {
        let panel = NotchPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 120))
        panel.isInteractive = true
        let monitor = PopoverKeyboardShortcutMonitor()
        var closes = 0
        panel.onCancelOperation = { if !store.handlePilaEscape() { closes += 1 } }
        store.isPanelVisible = true
        monitor.configure(store: store, onClose: { closes += 1 }, active: true)
        defer {
            store.isPanelVisible = false
            monitor.uninstall()
            panel.onCancelOperation = nil
            panel.close()
        }

        func key(_ code: UInt16, modifiers: NSEvent.ModifierFlags = []) -> Bool {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "",
                charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
            precondition(event.window === panel)
            return monitor.handleKeyDown(event)
        }

        var dismissed = 0
        store.pilaEscape.push(id: "focus") { dismissed += 1 }
        let host = NSHostingView(rootView: PilaEscapeFixture(monitor: monitor))
        panel.contentView = host
        host.layoutSubtreeIfNeeded()
        let field = NSTextView(frame: panel.contentView!.bounds)
        panel.contentView?.addSubview(field)
        precondition(panel.makeFirstResponder(field))
        precondition(!key(53))
        let control = NSButton(frame: NSRect(x: 10, y: 0, width: 24, height: 24))
        panel.contentView?.addSubview(control)
        precondition(panel.makeFirstResponder(control))
        precondition(key(53) && panel.firstResponder !== control)
        host.rootView.requested = .action
        host.layoutSubtreeIfNeeded()
        precondition(panel.firstResponder === host && monitor.focus == .action && !key(53))
        precondition(!key(48) && !key(48, modifiers: .shift))
        for arrow: UInt16 in 123...126 { precondition(!key(arrow, modifiers: [.numericPad, .function])) }
        precondition(dismissed == 0 && closes == 0)
        // A declined exit propagates to the panel's cancelOperation.
        panel.cancelOperation(nil)
        precondition(dismissed == 1 && closes == 0)
        if store.selectedTab == .time {
            host.rootView.requested = .barcode
            host.layoutSubtreeIfNeeded()
            precondition(monitor.focus == .barcode && !key(53) && closes == 0)
        }
        precondition(panel.makeFirstResponder(nil))
        precondition(key(53) && closes == 1)
    }
}
