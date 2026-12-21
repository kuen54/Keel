// Render Keel SwiftUI views with synthetic data via ImageRenderer.
// From the repository root (zsh):
//   sources=(Sources/*.swift)
//   swiftc -target "$(uname -m)-apple-macosx13.0" -warnings-as-errors ${sources:#Sources/main.swift} docs/render_mockups.swift \
//     -framework Cocoa -framework Carbon -framework Security -framework UserNotifications -lsqlite3 -o /tmp/keel-render-mockups
//   /tmp/keel-render-mockups --pila "$outputDir"  # or --dark-pila / --notch-pila
//   rm -f /tmp/keel-render-mockups
import SwiftUI
import AppKit
import Combine

// ── synthetic data builders ──
func m(_ id: String, _ name: String, _ cost: Double, _ msgs: Int,
       _ i: Int, _ o: Int, _ cr: Int, _ cw: Int = 0) -> ModelUsage {
    ModelUsage(id: id, name: name, cost: cost, messages: msgs,
               inputTokens: i, outputTokens: o, cacheRead: cr, cacheWrite: cw)
}

// Keep the gallery on a single reporting date, with a complete week available for Time.
private let demoDate = AppDate.gregorian.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 22))!
private let demoSources: Set<AgentSource> = [.antigravity, .codex, .claudeCode]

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
func populateSessions(_ s: UsageStore) {
    let sessions = s.sessionStore
    // SessionStore has no public preview setter for its atomic snapshot. Feed the
    // synthetic scan through the existing monitor callback without starting it.
    guard let monitor = Mirror(reflecting: sessions).children.compactMap({ $0.value as? SessionMonitor }).first,
          let publish = Mirror(reflecting: monitor).descendant("onChange") as? (SessionScan) -> Void else {
        fatalError("SessionMonitor preview callback unavailable")
    }
    publish(makeDemoScan(epoch: sessions.liveSnapshot.sourceAuthEpoch,
                         singleRelay: s.visualMode == .pila && s.selectedTab == .session))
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

private func unobservedCodexQuota(_ nowTs: Date) -> OAuthUsage {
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

private func externalQuotas(_ nowTs: Date, includeAccountWeek: Bool = true) -> (codex: OAuthUsage, claude: OAuthUsage) {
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
    let nowTs = Date()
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
                 colorScheme: dark || notch ? .dark : .light, isNotch: notch)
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
        .environment(\.localizer, loc)
        .environment(\.agyTheme, theme)
        .environment(\.telemetryStaticRender, true)
        .environment(\.colorScheme, (dark || notch) ? .dark : .light)
    }

    @Environment(\.displayScale) private var displayScale

    @ViewBuilder
    private var header: some View {
        let multiple = store.dataSources.enabledSources.count >= 2
        if notch {
            let minimum = compactDate ? TelemetryStepper.compactWidth : 96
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
            .padding(.top, store.visualMode == .pila ? 7 : 10)
            .padding(.bottom, store.visualMode == .pila ? 7 : 8)
        }
    }

    private var panelBody: some View {
        VStack(spacing: 0) {
            if store.visualMode == .pila {
                PilaChromeTabBar(items: visibleTabs, selection: $store.selectedTab, sessionStore: store.sessionStore, loc: loc)
            } else {
                TelemetryTabBar(items: visibleTabs, selection: $store.selectedTab, sessionStore: store.sessionStore, loc: loc)
            }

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

            switch presentation.visualMode {
            case .pila: Color.clear.frame(height: store.selectedTab == .subscription ? 0 : 6)
            case .classic, .instrument: HairlineRule(showCrosshairs: true)
            }

            // Bare Statusline Footer
            HStack(spacing: 6) {
                if movesWordmarkToFooter {
                    monoText("KEEL ·", 9, weight: .semibold, color: theme.inkMuted, tracking: 1).fixedSize()
                }
                let statusLabel: String? = {
                    if store.selectedTab == .subscription {
                        return store.activePlanUpdatedAt.map { String(format: loc("updated"), timeAgo($0, loc)).uppercased() }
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
            .padding(.vertical, store.visualMode == .pila ? 4 : 7)
        }
    }

    private var compactDate: Bool {
        notch && TelemetryStepper.compactDate(tab: store.selectedTab, mode: store.visualMode, earWidth: earWidth)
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
                onIncrement: {}, compact: compactDate
            )
        case .time:
            TelemetryStepper(
                label: store.timeRange == .year ? String(store.viewingTimeYear) : store.viewingMonthCompactLabel,
                canDecrement: true,
                canIncrement: false,
                onDecrement: {},
                onIncrement: {}, compact: compactDate
            )
        case .session:
            let sessions = store.sessionStore
            let count = sessions.hasCompletedInitialScan ? sessions.filteredLiveCount : sessions.liveCount
            monoText(String(format: loc("liveTagFmt"), count), 9.5, weight: .semibold, color: theme.inkSecondary)
        case .subscription:
            if let source = store.dataSources.singleActiveSource {
                let tier = store.planPresentationSummary(for: source).planTier
                if store.visualMode == .pila {
                    if let badge = PlanSummaryBuilder.compactTierLabel(tier) {
                        HStack(spacing: 4) {
                            AgentSourceIcon(source: source, size: 9, color: theme.pila.inkSecondary)
                            PilaOvalBadge(text: badge)
                        }
                        .frame(maxWidth: 96, alignment: .trailing)
                    }
                } else if let badge = formatPlanTierBadge(tier) {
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
                .overlay(NotchShape().stroke(.white.opacity(0.18), lineWidth: 1))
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
                    shape.stroke(PilaSurfaceTokens.notch.hairlineCool, lineWidth: 0.55)
                } else {
                    shape.stroke(.white.opacity(0.14), lineWidth: 1)
                }
            }
            .clipShape(shape)
            .overlay(alignment: .top) { camera }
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

// Align all pill centers at 52%. The single focused track is empty at 40%,
// while the three-track version keeps the same bars highlighted at both positions.
private func focusedReplay(progress: Double, single: Bool) -> ReplayStoreState {
    let kinds: [ReplaySegmentKind] = single ? [.verify] : [.verify, .humanWait, .retryLoop]
    let tracks = kinds.enumerated().map { index, kind in
        let id = ["verifier", "approval", "worker"][index]
        let segment = ReplaySegment(id: id + "-step", kind: kind, startSec: single ? 41 : 20,
                                    endSec: single ? 63 : 84, stepCount: 1, estimatedCostUSD: 1)
        return ReplayTrack(id: id, name: id, roleLabel: id.uppercased(), kind: index == 0 ? .root : .swarmWorker,
                           parentTrackId: index == 0 ? nil : "verifier", depth: min(index, 1), modelClass: .carbon,
                           segments: [segment], totalTokens: 1000, outputTokens: 500, estimatedCostUSD: 1,
                           retryCount: kind == .retryLoop ? 1 : 0, retryWasteUSD: kind == .retryLoop ? 1 : 0)
    }
    let timeline = ReplayTimeline(id: "verifier", title: "Focused verification", workspaceLabel: "Keel",
        topology: single ? .solo : .swarm, dateLabel: "2026-12-02", totalDurationSec: 100, tracks: tracks,
        beams: [], totalCostUSD: Double(tracks.count), totalTokens: 1000 * tracks.count,
        retryWasteUSD: single ? 0 : 1, retryWastePercent: single ? 0 : 33, humanWaitSec: single ? 0 : 64,
        humanWaitPercent: single ? 0 : 64, totalRetryLoops: single ? 0 : 1)
    let summary = ReplayMissionSummary(id: timeline.id, title: timeline.title, workspaceLabel: timeline.workspaceLabel,
        topology: timeline.topology, startedAt: demoDate.timeIntervalSince1970 - 100,
        lastActiveAt: demoDate.timeIntervalSince1970, durationSec: 100, trackCount: tracks.count,
        stepCount: tracks.count, isLive: false)
    let focus = ReplayDelegationFocusResolution(delegationKey: .init(childSource: .codex, jobId: "verify", round: 1),
        trackId: tracks[0].id, beamId: "focus", timestampSec: progress * timeline.totalDurationSec, progress: progress)
    return ReplayStoreState(indexPhase: .loaded([summary], loadedAt: demoDate), timelinePhase: .loaded(timeline),
                            selectedMissionId: timeline.id, resolvedDelegationFocus: focus)
}

@MainActor
private func renderPila(to dir: String, dark: Bool, notch: Bool, loc: Localizer) throws {
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    // Pila exports must fit the menu bar cap even in the taller notch window.
    let budget = min(PanelHeightBudget.menuBarMaxPanelHeight, PanelHeightBudget.notchMaxWindowHeight)
    let contentBudget = PanelHeightBudget.maxContentHeight(hostAvailableHeight: 900, isNotch: notch, notchClosedHeight: 32)
    var overflow = false
    func fixture(_ tab: DisplayTab, _ range: TimeRange = .week, fiveWorkspaces: Bool = false) -> UsageStore {
        makeStore(tab: tab, range: range, notch: notch, preset: .google, visualMode: .pila,
                  fiveWorkspaces: fiveWorkspaces)
    }
    func capture(_ suffix: String, _ store: UsageStore, earWidth: CGFloat = 112, detail: DelegationKey? = nil,
                 focus: ModelFocusObservable? = nil, day: PilaTimeSelection? = nil) {
        let name = (notch ? "notch-pila-" : "pila-") + suffix
        let size: CGSize
        if notch {
            let panel = DemoNotch(store: store, loc: loc, earWidth: earWidth, expandedDetail: detail, staticFocus: focus, selectedDay: day).expandedPanel
            size = render(name, panel, to: dir, maxHeightBudget: budget)
        } else {
            let panel = DemoPopover(store: store, loc: loc, dark: dark, expandedDetail: detail, staticFocus: focus, selectedDay: day)
            size = render(name, panel, to: dir, maxHeightBudget: budget)
        }
        if store.selectedTab == .session && store.sessionStore.deckMode == .live {
            let snapshot = store.sessionStore.liveSnapshot
            let filter: SessionStatusFilter = detail == nil ? .all : .running
            let projection = LiveProjection.build(
                resolution: snapshot.resolution, labels: snapshot.labels, doneUnseenKeys: snapshot.doneUnseenKeys,
                filter: filter, expandedDetailKey: detail, activeSources: store.dataSources.activeSources,
                visualMode: .pila, pilaContentBudget: contentBudget)
            precondition(projection.layoutSignature.hasExpandedDetail == (detail != nil))
            let signature = projection.layoutSignature
            let topology = PilaTopologyStripLayout.build(projection: projection, titlesByKey: snapshot.titlesByKey)
            precondition(!signature.isOverflow && signature.hasPilaTopology == topology.shouldShowTopology)
            precondition(signature.hasPilaTopology == (suffix != "session-compact"))
            let estimate = PilaLiveGeometry.chromeHeight(hasTopology: signature.hasPilaTopology) + Double(signature.pilaListHeightPt)
            func measure(_ preview: LiveSessionSnapshot) -> CGFloat {
                let deck = SessionTabView(sessionStore: store.sessionStore, visualMode: .pila,
                                          showSourceBadges: store.dataSources.hasMultipleSources,
                                          availableListHeightPt: PilaLiveGeometry.listHeight(
                                              budget: contentBudget, hasTopology: signature.hasPilaTopology),
                                          previewSnapshot: preview, initialFilter: filter, initialExpandedDetailKey: detail)
                    .environment(\.localizer, loc)
                    .environment(\.agyTheme, AGYTheme(visualMode: .pila, colorScheme: dark ? .dark : .light, isNotch: notch))
                    .environment(\.telemetryStaticRender, true)
                    .environment(\.displayScale, 2)
                let renderer = ImageRenderer(content: deck)
                renderer.scale = 2
                let measured = renderer.nsImage!.size
                precondition(measured.width == AGYTheme.panelWidth, "Live width mismatch for \(name)")
                let height = measured.height
                precondition(abs(height - estimate) <= 0.5, "Live height mismatch \(height) vs \(estimate)")
                return height
            }
            let baseline = measure(snapshot)
            print("Live measured \(baseline)pt, estimated \(estimate)pt")
            let roots = projection.orderedRowKeys.compactMap { row -> SessionKey? in
                if case .root(let key) = row { return key }
                return nil
            }
            let children = projection.delegationByKey.values.compactMap(\.childSessionKey)
            precondition(roots.count == (signature.hasPilaTopology && detail == nil ? 3 : 1))
            precondition(children.count == (signature.hasPilaTopology ? 1 : 0))
            var titleCases = [roots]
            if roots.count > 1 { titleCases.append([roots[0]]) }
            if !children.isEmpty { titleCases += [children, roots + children] }
            for keys in titleCases {
                var titles = snapshot.titlesByKey
                for key in keys { titles[key] = String(repeating: "Long session title with multiple words ", count: 8) }
                let preview = LiveSessionSnapshot(
                    revision: snapshot.revision, scannedAt: snapshot.scannedAt, resolution: snapshot.resolution,
                    labels: snapshot.labels, targetsByKey: snapshot.targetsByKey, titlesByKey: titles,
                    instructionsByKey: snapshot.instructionsByKey, contextSnapshotsByKey: snapshot.contextSnapshotsByKey,
                    doneUnseenKeys: snapshot.doneUnseenKeys, enabledSources: snapshot.enabledSources,
                    sourceAuthEpoch: snapshot.sourceAuthEpoch)
                let height = measure(preview)
                precondition(height == baseline, "Long titles changed height from \(baseline) to \(height)")
            }
            print("Live long titles (\(roots.count) parents, \(children.count) relays): 0px drift @2x")
        }
        precondition(size.width == AGYTheme.panelWidth + (notch ? 36 : 0), "Invalid width for \(name)")
        if size.height > budget { overflow = true }
    }

    let cost = fixture(.cost, fiveWorkspaces: true)
    capture("cost", cost)
    let top = cost.month!.models.max { $0.cost < $1.cost }!
    capture("cost-focused", cost, focus: ModelFocusObservable(staticTarget: .single(top.id)))
    capture("session", fixture(.session))
    let compact = fixture(.session)
    compact.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: [.claudeCode]))
    capture("session-compact", compact)
    let multi = fixture(.subscription)
    multi.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: [.antigravity, .codex]))
    let sections = PanelHeightKey.make(store: multi).planBucket!.sections
    precondition(sections.count == 2 && sections.allSatisfy { $0.layout.dialRows == 1 })
    precondition(sections.first?.layout.vernierRows == 2)
    let evaluation = Date()
    let summaries = multi.dataSources.orderedActiveSources.map { multi.planPresentationSummary(for: $0, now: evaluation) }
    let early = summaries.flatMap(\.activeWindows).filter { $0.pilaDepletion(updatedAt: nil, now: evaluation) != nil }
    precondition(early.map(\.poolKind) == [.agyPartner5h] && early.first?.remainingPercent == 36)
    precondition(PilaPlanFocus(summaries, single: false).winner(at: evaluation) == early.first)
    capture("plan", multi)
    let single = fixture(.subscription)
    single.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: [.antigravity]))
    let bucket = PanelHeightKey.make(store: single).planBucket!.sections.first!.layout
    precondition(bucket.dialRows == 2 && bucket.vernierRows == 0)
    capture("plan-single-source", single)

    let claude = fixture(.subscription)
    let stamp = Date()
    let account = externalQuotas(stamp, includeAccountWeek: false).claude
    claude.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: [.claudeCode]),
                                 quotas: [.claudeCode: .ready(snapshot: account, source: .live, updatedAt: stamp, notice: .none)])
    let ready = claude.planPresentationSummary(for: .claudeCode, now: stamp)
    precondition(ready.status == .ready && ready.activeWindows.map(\.poolKind) == [.claudeAccount5h, .claudeSonnet7d])
    precondition(account.extra_usage?.is_enabled == true)
    capture("plan-claude", claude)

    let loading = fixture(.cost)
    loading.currentMonthLoadPhase = .loading(cached: nil)
    loading.isLoading = true
    capture("loading", loading)

    let overflowPlan = fixture(.subscription)
    let sample = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
    var windows: [CodexQuotaUsage.Window] = []
    for index in 0..<8 {
        let main = index == 0
        let name = main ? "Codex" : "Scoped \(index)"
        let id = main ? "codex" : "pool-\(index)"
        let reset = sample.addingTimeInterval(Double(index + 1) * 3600)
        let used = Double(8 + index * 12)
        windows.append(.init(limitId: id, slot: 0, displayName: name, isMain: main, usedPercent: used,
                             windowMinutes: main ? 300 : 10080, resetAt: reset, sampledAt: sample, observation: .observed))
    }
    let usage = CodexQuotaUsage(windows: windows, sampledAt: sample, planTier: "plus", authPlanTier: nil,
                                accountEmail: nil, credits: .unlimited, limitReasons: [])
    let quota = OAuthUsage(codex: usage, five_hour: OAuthUsageWindow(utilization: 8),
                           planTier: usage.planTier, planSnapshot: PlanQuotaSnapshot(codex: usage))
    overflowPlan.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: [.codex]),
        quotas: [.codex: .ready(snapshot: quota, source: .live, updatedAt: sample, notice: .none)])
    precondition(overflowPlan.planSourceSummary(for: .codex).activeWindows.count == 8)
    precondition(overflowPlan.nextPlanBoundary(at: sample) == sample.addingTimeInterval(3600))
    let afterReset = overflowPlan.planPresentationSummary(for: .codex, now: sample.addingTimeInterval(3600))
    precondition(afterReset.activeWindows.count == 7)
    let collapsedKey = PanelHeightKey.make(store: overflowPlan)
    overflowPlan.togglePlanOverflow(for: .codex)
    precondition(PanelHeightKey.make(store: overflowPlan) != collapsedKey)
    capture("plan-overflow-expanded", overflowPlan)
    overflowPlan.togglePlanOverflow(for: .codex)
    precondition(PanelHeightKey.make(store: overflowPlan) == collapsedKey)
    overflowPlan.togglePlanOverflow(for: .codex)
    overflowPlan.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: [.antigravity]))
    precondition(overflowPlan.expandedPlanSources.isEmpty)
    overflowPlan.togglePlanOverflow(for: .antigravity)
    overflowPlan.visualMode = .classic
    precondition(overflowPlan.expandedPlanSources.isEmpty)

    let detail = fixture(.session)
    let relay = detail.sessionStore.liveSnapshot.resolution.delegationsByParent.values.flatMap { $0 }
        .first { $0.key.jobId == "ui-radar-fix" }!
    capture("session-detail-expanded", detail, detail: relay.key)

    let scrub = fixture(.session)
    scrub.sessionStore.deckMode = .blackBox
    var replayUpdates = 0
    let subscription = scrub.sessionStore.replayDeckChannel.objectWillChange.sink { replayUpdates += 1 }
    scrub.sessionStore.liveTPS = .idle
    precondition(replayUpdates == 0)
    for (suffix, progress, single) in [("focused-empty", 0.40, true), ("over-label", 0.52, true),
                                       ("focused-bar", 0.60, true), ("multi-bar", 0.40, false),
                                       ("multi-label", 0.52, false)] {
        scrub.sessionStore.replayState = focusedReplay(progress: progress, single: single)
        precondition(scrub.sessionStore.activeReplayDelegationFocus?.progress == progress)
        capture("replay-scrub-" + suffix, scrub)
    }
    precondition(replayUpdates > 0)
    subscription.cancel()
    if notch {
        let tokens = fixture(.tokens)
        for width in [60, 95, 96, 112] {
            capture("ear-\(width)", tokens, earWidth: CGFloat(width))
        }
    }
    let tokens = fixture(.tokens)
    precondition(tokens.month!.cacheCliffs == 9 && tokens.dailyBreakdown!.filter { $0.cacheCliffs > 0 }.count == 5)
    let matrix = PilaTokenMatrixLayout.build(models: tokens.month!.models)
    precondition(matrix.rows.count == 6 && PanelHeightKey.make(store: tokens).tokenModelRows == 6)
    capture("tokens", tokens)
    capture("tokens-focused", tokens, focus: ModelFocusObservable(staticTarget: matrix.rows[0].focusTarget))
    let narrow = makeStore(tab: .tokens, notch: notch, preset: .google, visualMode: .pila,
                           usageSources: [.codex, .claudeCode])
    precondition(PanelHeightKey.make(store: narrow).tokenModelRows == 3)
    let week = fixture(.time, .week)
    precondition(!PanelHeightKey.make(store: week).shouldPersistToMemory)
    let day = PilaTimeSelection(dayKey: "2026-12-11", hour: 14)
    precondition(week.activeTimeData(for: .week)?.days[day.dayKey]?.intervals.isEmpty == false)
    capture("time-week", week, day: day)
    capture("time-month", fixture(.time, .month))
    capture("time-year", fixture(.time, .year))

    let empty = fixture(.cost)
    empty.currentMonthLoadPhase = .empty
    capture("empty", empty)

    // Use a two-source month with three models and three workspaces for the open drawer.
    let drill = makeStore(tab: .cost, notch: notch, preset: .google, visualMode: .pila, codexWorkspace: "mia",
                          usageSources: [.codex, .claudeCode])
    let workspace = drill.month!.workspaces.first { $0.name == "Keel" }!
    let target = CostDrillDownTarget.workspace(name: workspace.name, expectedCostUSD: workspace.cost)
    let sessions = [
        SessionSummaryDigest(id: "s1", title: "Keel usage audit", workspaceLabel: workspace.name,
                             topology: .solo, dominantModel: .other, durationSec: 940, costUSD: 64.20,
                             totalTokens: 4_200_000, isPlayable: true, source: .codex),
    ]
    drill.costDrillDown = CostDrillDownState(phase: .loaded(target: target, sessions: sessions), generation: 1)
    capture("drilldown", drill)

    let replay = fixture(.session)
    replay.sessionStore.deckMode = .blackBox
    precondition(replay.sessionStore.replayState.activeReplay != nil)
    capture("replay", replay)

    let plan = fixture(.subscription)
    let now = Date()
    let retryAt = now.addingTimeInterval(15 * 60)
    plan.setPreviewMultiSource(state: plan.dataSources, quotas: [
        .codex: .ready(snapshot: unobservedCodexQuota(now), source: .live, updatedAt: now, notice: .none, isRefreshing: true),
        .claudeCode: .failed(error: .rateLimited, retryAt: retryAt)
    ])
    precondition(plan.planSourceSummary(for: .antigravity).status == .ready)
    precondition(plan.planSourceSummary(for: .codex).status == .unobserved)
    precondition(plan.planSourceSummary(for: .claudeCode).status == .failed(error: .rateLimited, retryAt: retryAt))
    capture("plan-unobserved-429", plan)
    precondition(plan.nextPlanBoundary(at: now) == retryAt)
    plan.reconcilePlanBoundary(at: retryAt)
    precondition(plan.activePlanRetryAt == nil)
    if overflow { exit(2) }
}

@main
struct RenderApp {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let loc = Localizer(language: .en)
        let args = Array(CommandLine.arguments.dropFirst())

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
            for preset in TelemetryThemePreset.allCases {
                render("theme-\(preset.rawValue)-light",
                       DemoPopover(store: makeStore(tab: .cost, preset: preset), loc: loc, dark: false),
                       to: dir)
                render("theme-\(preset.rawValue)-dark",
                       DemoPopover(store: makeStore(tab: .cost, preset: preset), loc: loc, dark: true),
                       to: dir)
            }
            return
        }

        if let classicIdx = args.firstIndex(of: "--classic"), classicIdx + 1 < args.count {
            let dir = args[classicIdx + 1]
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            render("classic-cost", DemoPopover(store: makeStore(tab: .cost, visualMode: .classic), loc: loc), to: dir)
            render("classic-tokens", DemoPopover(store: makeStore(tab: .tokens, visualMode: .classic), loc: loc), to: dir)
            render("classic-plan", DemoPopover(store: makeStore(tab: .subscription, visualMode: .classic), loc: loc), to: dir)
            render("classic-time-week", DemoPopover(store: makeStore(tab: .time, range: .week, visualMode: .classic), loc: loc), to: dir)
            render("classic-time-year", DemoPopover(store: makeStore(tab: .time, range: .year, visualMode: .classic), loc: loc), to: dir)
            render("classic-session", DemoPopover(store: makeStore(tab: .session, visualMode: .classic), loc: loc), to: dir)
            return
        }

        if let darkIdx = args.firstIndex(of: "--dark-instruments"), darkIdx + 1 < args.count {
            let dir = args[darkIdx + 1]
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            render("dark-cost-blueprint", DemoPopover(store: makeStore(tab: .cost, preset: .blueprint), loc: loc, dark: true), to: dir)
            render("dark-tokens-risograph", DemoPopover(store: makeStore(tab: .tokens, preset: .risograph), loc: loc, dark: true), to: dir)
            render("dark-plan-amber", DemoPopover(store: makeStore(tab: .subscription, preset: .amber), loc: loc, dark: true), to: dir)
            render("dark-time-week-racing", DemoPopover(store: makeStore(tab: .time, range: .week, preset: .racing), loc: loc, dark: true), to: dir)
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
