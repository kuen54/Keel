import SwiftUI
import Combine

// Align all pill centers at 52%. The single focused track is empty at 40%,
// while the three-track version keeps the same bars highlighted at both positions.
private func focusedReplay(progress: Double, single: Bool, live: Bool = false) -> ReplayStoreState {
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
        stepCount: tracks.count, isLive: live)
    let focus = ReplayDelegationFocusResolution(delegationKey: .init(childSource: .codex, jobId: "verify", round: 1),
        trackId: tracks[0].id, beamId: "focus", timestampSec: progress * timeline.totalDurationSec, progress: progress)
    return ReplayStoreState(indexPhase: .loaded([summary], loadedAt: demoDate), timelinePhase: .loaded(timeline),
                            selectedMissionId: timeline.id, resolvedDelegationFocus: focus)
}

extension PilaRenderHarness {
    enum LiveFixture { case sessions, detailAndScrub, replay }

    mutating func renderPilaLive(_ scene: LiveFixture) {
        switch scene {
        case .sessions:
            validateSelectors()
            let live = fixture(.session)
            captureLocalized("session", live)
            capture("session-hover", live, hover: .livePreview)
            live.sessionStore.liveTPS = .init(currentTPS: 0, peakTPS: 0, perSessionTPS: [:], sparkline: [],
                isWorking: true, shouldShowInNotch: false, thinkingSessionCount: 1)
            capture("session-thinking", live)
            live.sessionStore.liveTPS = .init(currentTPS: 0, peakTPS: 0, perSessionTPS: [:], sparkline: [0, 0],
                                               isWorking: false)
            capture("session-idle", live)
            let pinned = relayFixture(count: 1, pinned: true)
            validateLive(name: "session-done-pinned", suffix: "session-done-pinned", store: pinned, detail: nil)
            let compact = fixture(.session)
            compact.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: [.claudeCode]))
            capture("session-compact", compact)
            captureLocalized("session-alerts", relayFixture(count: 12))
            capture("session-passthrough", relayFixture(count: 1))
            capture("session-empty", relayFixture(count: 0))

        case .detailAndScrub:
            let detail = fixture(.session)
            let relay = detail.sessionStore.liveSnapshot.resolution.delegationsByParent.values.flatMap { $0 }
                .first { $0.key.jobId == "ui-radar-fix" }!
            captureLocalized("session-detail-expanded", detail, detail: relay.key)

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
            for progress in [0.0, 0.5, 1.0] {
                scrub.sessionStore.replayState = focusedReplay(progress: progress, single: true, live: true)
                capture("replay-scrub-live-\(Int(progress * 100))", scrub)
            }
            precondition(replayUpdates > 0)
            subscription.cancel()

        case .replay:
            let replay = fixture(.session)
            replay.sessionStore.deckMode = .blackBox
            precondition(replay.sessionStore.replayState.activeReplay != nil)
            captureLocalized("replay", replay)
            replay.sessionStore.replayState = historicalReplay()
            validatePlaybackChannels(replay.sessionStore.replayState.timelinePhase.timeline!)
            capture("replay-history", replay)
            var loading = historicalReplay()
            loading.timelinePhase = .loading(missionId: "review", generation: 2)
            replay.sessionStore.replayState = loading
            capture("replay-timeline-loading", replay)
            replay.sessionStore.replayState = .init(indexPhase: .loading(cached: [], generation: 1))
            capture("replay-loading", replay)
            replay.sessionStore.replayState = .init(indexPhase: .loaded([], loadedAt: demoDate))
            capture("replay-empty", replay)
            replay.sessionStore.replayState = .init(timelinePhase: .unavailable(missionId: "missing"))
            capture("replay-error", replay)
        }
    }

    /// Advance within a single work interval without a run loop or timer.
    /// Neither a cursor tick nor crossing an event via scrub rebuilds the deck.
    private func validatePlaybackChannels(_ timeline: ReplayTimeline) {
        let box = ReplayTimelineBox(timeline: timeline, focus: 0.10)
        box.usesPila = true
        let index = box.index(for: timeline)
        box.activeIndex = index
        _ = box.reduce(.togglePlay(durationSec: timeline.totalDurationSec, isActive: true, reduceMotion: true))
        var bodies = 0, cursors = 0, epochs = 0
        let subscriptions = [
            box.objectWillChange.sink { bodies += 1 },
            box.cursor.objectWillChange.sink { cursors += 1 },
            box.epoch.objectWillChange.sink { epochs += 1 }
        ]
        defer { subscriptions.forEach { $0.cancel() } }
        for _ in 0..<8 {
            _ = box.reduce(.tick(dt: 0.001, timeline: timeline, isActive: true, reduceMotion: true))
        }
        precondition(cursors == 8 && bodies == 0 && epochs == 0)
        _ = box.reduce(.beginScrub)
        let before = bodies
        _ = box.reduce(.scrub(progress: 0.50, index: index.scrub))
        precondition(bodies == before && epochs == 1 && box.cursor.value == 0.50 && box.clock.value == 50)
        print("Replay channels: 8 ticks, 0 deck updates, 1 crossed event interval")
    }

    func validateLive(name: String, suffix: String, store: UsageStore, detail: DelegationKey?) {
        let loc = Localizer(language: store.language)
        let snapshot = store.sessionStore.liveSnapshot
        let filter: SessionStatusFilter = suffix == "session-done-pinned" ? .done : detail == nil ? .all : .running
        let projection = LiveProjection.build(
            resolution: snapshot.resolution, labels: snapshot.labels, doneUnseenKeys: snapshot.doneUnseenKeys,
            filter: filter, expandedDetailKey: detail, activeSources: store.dataSources.activeSources,
            visualMode: .pila, pilaContentBudget: contentBudget)
        precondition(Set(projection.orderedRowKeys).count == projection.orderedRowKeys.count)
        precondition(projection.layoutSignature.hasExpandedDetail == (detail != nil))
        let signature = projection.layoutSignature
        let topology = PilaTopologyStripLayout.build(projection: projection, titlesByKey: snapshot.titlesByKey)
        precondition(!signature.isOverflow && signature.hasPilaTopology == topology.shouldShowTopology)
        precondition(signature.hasPilaTopology == (suffix != "session-compact" && suffix != "session-empty"))
        let estimate = PilaLiveGeometry.chromeHeight(hasTopology: signature.hasPilaTopology) + Double(signature.pilaListHeightPt)
        func measure(_ preview: LiveSessionSnapshot, status: SessionStatusFilter = filter, expected: Double = estimate) -> CGFloat {
            let deck = SessionTabView(sessionStore: store.sessionStore, visualMode: .pila,
                                      showSourceBadges: store.dataSources.hasMultipleSources,
                                      availableListHeightPt: PilaLiveGeometry.listHeight(
                                          budget: contentBudget, hasTopology: signature.hasPilaTopology),
                                      previewSnapshot: preview, initialFilter: status, initialExpandedDetailKey: detail)
                .environment(\.localizer, loc)
                .environment(\.agyTheme, AGYTheme(visualMode: .pila, colorScheme: dark ? .dark : .light, isNotch: notch))
                .environment(\.telemetryStaticRender, true)
                .environment(\.displayScale, 2)
            if (status == .done || status == .waiting) && preview.titlesByKey == snapshot.titlesByKey {
                captureFilteredLive(status == .done ? name : "session-filtered-empty", deck: deck)
            }
            let renderer = ImageRenderer(content: deck)
            renderer.scale = 2
            let measured = renderer.nsImage!.size
            precondition(measured.width == AGYTheme.panelWidth, "Live width mismatch for \(name)")
            let height = measured.height
            precondition(abs(height - expected) <= 0.5, "Live height mismatch \(height) vs \(expected)")
            return height
        }
        let baseline = measure(snapshot)
        if suffix == "session-compact" {
            let filtered = LiveProjection.build(
                resolution: snapshot.resolution, labels: snapshot.labels, doneUnseenKeys: snapshot.doneUnseenKeys,
                filter: .waiting, activeSources: store.dataSources.activeSources,
                visualMode: .pila, pilaContentBudget: contentBudget)
            precondition(filtered.filteredLiveCount > 0 && filtered.orderedRowKeys.isEmpty)
            let resetHeight = PilaLiveGeometry.chromeHeight(hasTopology: false) + Double(filtered.layoutSignature.pilaListHeightPt)
            let height = measure(snapshot, status: .waiting, expected: resetHeight)
            print("Live filtered measured \(height)pt, estimated \(resetHeight)pt")
        }
        print("Live measured \(baseline)pt, estimated \(estimate)pt")
        let roots = projection.orderedRowKeys.compactMap { row -> SessionKey? in
            if case .root(let key) = row { return key }
            return nil
        }
        let children = projection.delegationByKey.values.compactMap(\.childSessionKey)
        switch suffix {
        case "session-alerts", "session-passthrough":
            let count = suffix == "session-alerts" ? 12 : 1
            precondition(roots.isEmpty && children.count == count && projection.filterCounts.waiting == count)
            precondition(projection.attentionPassthroughRows.count == count)
        case "session-done-pinned":
            let pinned = projection.attentionPassthroughRows.first!
            precondition(projection.orderedRowKeys == [pinned.rowKey, .root(roots[0])])
            precondition(!projection.visibleRootKeys.contains(pinned.parentSessionKey))
            precondition(projection.parentKeyByRowKey[pinned.rowKey] == pinned.parentSessionKey)
            precondition(pinned.item.childSource.badgeCode == "CDX" && projection.filterCounts.done == 1)
        case "session-empty": precondition(roots.isEmpty && children.isEmpty && projection.filteredLiveCount == 0)
        default:
            precondition(roots.count == (signature.hasPilaTopology ? (detail == nil ? 3 : 2) : 1))
            precondition(children.count == (signature.hasPilaTopology ? 1 : 0))
        }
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
}

private func historicalReplay() -> ReplayStoreState {
    let anatomy = ReplayPhaseAnatomy(ttftSec: 1.4, decodeSec: 14.2, toolSec: 5.8, gateWaitSec: 0.6)
    let tracks = [
        ReplayTrack(id: "review", name: "review", roleLabel: "ROOT", kind: .root, parentTrackId: nil,
                    depth: 0, modelClass: .carbon, segments: [
                        .init(id: "work", kind: .work, startSec: 0, endSec: 20, stepCount: 30, estimatedCostUSD: 1),
                        .init(id: "gate", kind: .work, startSec: 20, endSec: 20.6, stepCount: 1,
                              digest: .init(gateToolName: "edit_file")),
                        .init(id: "human", kind: .humanWait, startSec: 21, endSec: 99, stepCount: 0)
                    ], totalTokens: 1000, outputTokens: 500, estimatedCostUSD: 1, retryCount: 0,
                    retryWasteUSD: 0, anatomy: anatomy),
        ReplayTrack(id: "manifest", name: "relay", roleLabel: "WORKER", kind: .swarmWorker, parentTrackId: "review",
                    depth: 1, modelClass: .other, segments: [
                        .init(id: "relay", kind: .work, startSec: 5, endSec: 15, stepCount: 0, isSyntheticManifestOnly: true)
                    ], totalTokens: 0, outputTokens: 0, estimatedCostUSD: 0, retryCount: 0, retryWasteUSD: 0,
                    source: .codex, isSyntheticManifestOnly: true)
    ]
    let timeline = ReplayTimeline(id: "review", title: "Release review", workspaceLabel: "Keel", topology: .swarm,
                                  dateLabel: "2026-12-02", totalDurationSec: 100, tracks: tracks, beams: [],
                                  totalCostUSD: 1, totalTokens: 1000, retryWasteUSD: 0, retryWastePercent: 0,
                                  humanWaitSec: 78, humanWaitPercent: 78, totalRetryLoops: 0, anatomy: anatomy)
    let summary = ReplayMissionSummary(id: timeline.id, title: timeline.title, workspaceLabel: timeline.workspaceLabel,
        topology: timeline.topology, startedAt: demoDate.timeIntervalSince1970 - 100,
        lastActiveAt: demoDate.timeIntervalSince1970, durationSec: 100, trackCount: 2, stepCount: 31, isLive: false)
    let focus = ReplayDelegationFocusResolution(delegationKey: .init(childSource: .codex, jobId: "verify", round: 1),
        trackId: "review", beamId: "focus", timestampSec: 50, progress: 0.50)
    return ReplayStoreState(indexPhase: .loaded([summary], loadedAt: demoDate), timelinePhase: .loaded(timeline),
                            selectedMissionId: timeline.id, resolvedDelegationFocus: focus)
}

extension PilaRenderHarness {
    /// Publish through the same scan callback as populateSessions, with no monitor or timer started.
    private func relayFixture(count: Int, pinned: Bool = false) -> UsageStore {
        let store = fixture(.session)
        store.setPreviewMultiSource(state: .init(enabledSources: demoSources,
                                                  activeSources: pinned ? [.antigravity, .codex] : [.codex]))
        let sessions = store.sessionStore
        let parent = SessionInfo(pid: 1, sessionId: "owner", cwd: "/Keel", status: .busy)
        let items: [DelegationItem] = (0..<count).map { i in
            let key = DelegationKey(childSource: .codex, jobId: "job-\(i)", round: i + 1)
            var item = DelegationItem(key: key, parentSessionKey: parent.sessionKey,
                childSessionKey: .init(source: .codex, rawId: key.jobId), childSource: .codex, round: key.round,
                state: i == 1 ? .failed : .running, kind: i == 1 ? .faultRecord : .matchedLive,
                urgency: i == 1 ? .error : .waiting,
                waitReason: i == 0 ? .needsConfirmation : i == 2 ? .needsInput : nil,
                title: count == 1 ? "Review export" : "Job \(i + 1)")
            if i == 0 {
                item.wait = .init(origin: EvidencedWaitOrigin(startedAt: 100, evidence: .observed).measured(at: 280)!,
                                  visibility: nil)
            }
            return item
        }
        let done = SessionInfo(pid: 2, sessionId: "finished", cwd: "/Keel", status: .idle, title: "Export complete")
        let resolution = DelegationResolution(sessions: count == 0 ? [] : pinned ? [parent, done] : [parent],
            delegationsByParent: count == 0 ? [:] : [parent.sessionKey: items],
            itemByKey: Dictionary(uniqueKeysWithValues: items.map { ($0.key, $0) }))
        guard let monitor = Mirror(reflecting: sessions).children.compactMap({ $0.value as? SessionMonitor }).first,
              let publish = Mirror(reflecting: monitor).descendant("onChange") as? (SessionScan) -> Void else {
            fatalError("SessionMonitor preview callback unavailable")
        }
        publish(SessionScan(scannedAt: demoDate.timeIntervalSince1970, sessions: resolution.sessions,
                            resolution: resolution, labels: [:], doneUnseenKeys: pinned ? [done.sessionKey] : [],
                            enabledSources: demoSources,
                            sourceAuthEpoch: sessions.liveSnapshot.sourceAuthEpoch))
        precondition(sessions.liveSnapshot.resolution == resolution)
        return store
    }

    private struct FilteredLiveMetadata: Encodable {
        let palette: String
        let scale = 2
        var faces = [PilaFaceRegistry.Record]()
        var orbs = [PilaOrbRegistry.Record]()
        var accents = [PilaAccentRegistry.Record]()
    }

    // The shared panel fixture accepts only ALL and RUN. Capture the same
    // SessionTabView directly for DONE and the filtered-empty reset card.
    private func captureFilteredLive(_ suffix: String, deck: some View) {
        let name = (notch ? "notch-pila-" : "pila-") + suffix
        let theme = AGYTheme(visualMode: .pila, colorScheme: dark ? .dark : .light, isNotch: notch)
        let page = deck.background(theme.pila.canvas)
        var candidates = [PilaOrbCandidate]()
        let probe = ImageRenderer(content: page.overlayPreferenceValue(PilaOrbCandidatesKey.self) { values in
            let _ = candidates = values
            Color.clear
        })
        probe.scale = 2
        precondition(probe.cgImage != nil)
        let grants = PilaOrbBudget.grants(for: candidates)
        var meta = FilteredLiveMetadata(palette: notch ? "notch" : dark ? "dark" : "light")
        let capture = page.environment(\.pilaOrbGrants, grants)
            .overlayPreferenceValue(PilaFaceRegistry.self) { values in
                let _ = meta.faces = values
                Color.clear
            }
            .overlayPreferenceValue(PilaOrbRegistry.self) { values in
                let _ = meta.orbs = values
                Color.clear
            }
            .overlayPreferenceValue(PilaAccentRegistry.self) { values in
                let _ = meta.accents = values
                Color.clear
            }
        let size = render(name, capture, to: dir, maxHeightBudget: budget)
        precondition(size.height <= budget && Set(meta.orbs.map(\.id)) == grants)
        let path = URL(fileURLWithPath: dir).appendingPathComponent(name + ".png.pila-meta.json")
        try! JSONEncoder().encode(meta).write(to: path, options: .atomic)
    }

    private func validateSelectors() {
        for language in AppLanguage.allCases {
            let local = Localizer(language: language)
            let title = PilaType.title.text(local("pilaLiveFlow"), language: language).fixedSize()
            let width = ImageRenderer(content: title).nsImage!.size.width
            print("Flow \(language.rawValue) \(width)pt")
            precondition(width <= 52 && width + 8 + 22 <= 146)
            for count in [0, 9, 10, 99, 100, 999] {
                let selector = PilaTypeSelector(options: SessionStatusFilter.allCases, selection: .waiting,
                    counts: [.all: count, .running: count, .waiting: count, .done: count],
                    fixedCountWidth: true, onSelect: { _ in }) {
                    switch $0 {
                    case .all: local("filterAll")
                    case .running: local("filterRunning")
                    case .waiting: local("filterWaiting")
                    case .done: local("filterDone")
                    }
                }.frame(width: 352).environment(\.telemetryStaticRender, true).environment(\.localizer, local)
                precondition(ImageRenderer(content: selector).nsImage!.size.height == 28)
            }
        }
    }
}
