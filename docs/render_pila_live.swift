import SwiftUI
import Combine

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

extension PilaRenderHarness {
    enum LiveFixture { case sessions, detailAndScrub, replay }

    mutating func renderPilaLive(_ scene: LiveFixture) {
        switch scene {
        case .sessions:
            capture("session", fixture(.session))
            let compact = fixture(.session)
            compact.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: [.claudeCode]))
            capture("session-compact", compact)

        case .detailAndScrub:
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

        case .replay:
            let replay = fixture(.session)
            replay.sessionStore.deckMode = .blackBox
            precondition(replay.sessionStore.replayState.activeReplay != nil)
            capture("replay", replay)
        }
    }

    func validateLive(name: String, suffix: String, store: UsageStore, detail: DelegationKey?) {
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
}
