import Combine
import SwiftUI
import AppKit

// Universal Session Black Box Replay (Tab 04 — Flight Recorder).
// ImageRenderer-safe (zero SwiftUI Buttons), 0% idle CPU when paused/hidden, cached static radar backdrop.

enum ReplayKeyboardCommand: Equatable { case togglePlay, stepPrev, stepNext }
struct ReplayKeyboardTrigger: Equatable { let id: UInt64, command: ReplayKeyboardCommand }

// The clock, playhead and deck have different invalidation rates. Only the
// small cursor canvases subscribe to every tick.
private final class ReplayValue<Value: Equatable>: ObservableObject {
    @Published private(set) var value: Value
    init(_ value: Value) { self.value = value }
    func update(_ next: Value) {
        if value != next { value = next }
    }
}

private struct ReplayReadout<Value: Equatable, Content: View>: View {
    @ObservedObject var channel: ReplayValue<Value>
    @ViewBuilder let content: (Value) -> Content
    var body: some View { content(channel.value) }
}

private final class ReplayTimelineBox: ObservableObject {
    let objectWillChange = ObservableObjectPublisher()
    var activeIndex: ReplayTimelineIndex? {
        didSet { syncEpoch() }
    }
    var isActive = false, reduceMotion = false, hapticsEnabled = false, usesPila = false
    var lastTickUptime: TimeInterval = 0
    private(set) var playback: ReplayPlaybackState
    let cursor: ReplayValue<Double>
    let clock: ReplayValue<Double>
    let epoch = ReplayValue<Int?>(nil)
    private var cachedIndex: ReplayTimelineIndex?

    func syncEpoch() {
        epoch.update(usesPila ? activeIndex?.semanticEpoch(at: playback.progress * playback.loadedDurationSec) : nil)
    }

    init(timeline: ReplayTimeline?, focus: Double?) {
        let initial = focus ?? timeline.map(ReplayPlaybackState.suggestedInitialProgress) ?? 0
        let duration = timeline?.totalDurationSec ?? 0
        playback = ReplayPlaybackState(progress: initial, loadedTimelineId: timeline?.id, loadedDurationSec: duration)
        cursor = ReplayValue(playback.progress)
        clock = ReplayValue(floor(playback.progress * duration))
    }

    // Compare full values, including same-ID live refreshes. Array storage
    // equality is cheap on unchanged snapshots. Also works before onAppear.
    func index(for tl: ReplayTimeline) -> ReplayTimelineIndex {
        if let cachedIndex, cachedIndex.timeline == tl { return cachedIndex }
        let fresh = ReplayTimelineIndex(tl)
        cachedIndex = fresh
        return fresh
    }

    func reduce(_ event: ReplayPlaybackEvent) -> [ReplayPlaybackEffect] {
        let previous = playback
        let effects = ReplayPlaybackMachine.reduce(&playback, event: event)
        guard playback != previous else { return effects }
        let seconds = playback.progress * playback.loadedDurationSec
        cursor.update(playback.progress)
        clock.update(floor(seconds))
        if usesPila { syncEpoch() }
        if !usesPila || previous.playPhase != playback.playPhase || previous.speed != playback.speed
            || previous.isSkippingIdle != playback.isSkippingIdle || previous.loadedTimelineId != playback.loadedTimelineId
            || previous.loadedDurationSec != playback.loadedDurationSec {
            objectWillChange.send()
        }
        return effects
    }
}

private struct ReplayPlaybackGate: Equatable {
    let isActive, reduceMotion, usesPila: Bool
}

private final class ReplayTimelineIndex {
    struct Connector {
        let timestampSec: Double
        let fromIndex, toIndex: Int
        let isCrossSource: Bool
    }

    struct TrackIndex {
        let sortedSegments: [(offset: Int, element: ReplaySegment)]
        let prefixEnds: [Double]
        let lastEndSec: Double?
        let hasWaitSegment, hasVerifySegment: Bool

        init(_ track: ReplayTrack) {
            sortedSegments = track.segments.enumerated().sorted { $0.element.startSec < $1.element.startSec }
            var end = -Double.infinity
            prefixEnds = sortedSegments.map {
                end = max(end, $0.element.endSec)
                return end
            }
            lastEndSec = prefixEnds.last
            hasWaitSegment = track.segments.contains { $0.kind == .humanWait }
            hasVerifySegment = track.segments.contains { $0.kind == .verify }
        }

        // ReplayLogic uses distinct precedence for live dots, inspection and
        // tooltip anatomy. Preserve input order on ties, even after sorting.
        func sample(at sec: Double) -> Sample {
            var result = Sample(state: lastEndSec.map { sec > $0 } == true ? .done : .idle)
            var stateRank = 0, inspectionRank = 0, inspectionOffset = Int.max
            var spanRank = 0, spanOffset = Int.max
            var i = replayUpperBound(sortedSegments, at: sec) { $0.element.startSec }
            while i > 0 && prefixEnds[i - 1] >= sec {
                i -= 1
                let (offset, segment) = sortedSegments[i]
                guard segment.endSec >= sec else { continue }
                let ranks: (state: Int, inspection: Int, live: ReplayTrackLiveState)
                switch segment.kind {
                case .retryLoop: ranks = (4, 4, .retrying)
                case .verify: ranks = (3, 2, .verify)
                case .work: ranks = (2, 1, .working)
                case .humanWait: ranks = (1, 3, .waiting)
                }
                if ranks.state > stateRank {
                    stateRank = ranks.state
                    result.state = ranks.live
                }
                let duration = result.inspected?.durationSec ?? .infinity
                if ranks.inspection > inspectionRank || (ranks.inspection == inspectionRank &&
                    (segment.durationSec < duration || (segment.durationSec == duration && offset < inspectionOffset))) {
                    inspectionRank = ranks.inspection
                    inspectionOffset = offset
                    result.inspected = segment
                }
                let rank = segment.kind == .humanWait ? 1 : 2
                if rank > spanRank || (rank == spanRank && offset < spanOffset) {
                    spanRank = rank
                    spanOffset = offset
                    result.span = segment
                }
            }
            result.inspectionRank = inspectionRank
            return result
        }
    }

    struct Sample {
        var state: ReplayTrackLiveState
        var inspected, span: ReplaySegment?
        var inspectionRank = 0
    }

    struct Frame {
        let epoch: Int
        let seconds: Double
        let samples: [String: Sample]
        let preferredTrack: String?
    }

    let timeline: ReplayTimeline
    let trackById: [String: ReplayTrack]
    let trackIndexById: [String: Int]
    let metadata: [String: TrackIndex]
    let hasCrossHarnessTracks: Bool
    let distinctExternalSources: [AgentSource]
    let compactDisplayNameByTrackId: [String: String]
    let canFoldEpisodes: Bool
    let episodesByTrack: [String: [ReplayEpisode]]
    let scrub: ReplayScrubIndex
    let eventBoundaries: [Double]
    let crossTrackConnectors: [Connector]
    private var lastFrame: Frame?

    // The index lives for one immutable timeline, including same-ID refreshes.
    // Neither cursor ticks nor transitions between spans rebuild the ruler.
    private(set) lazy var pilaRulers = trackById.compactMapValues { track -> PilaReplayPhaseRulerLayout? in
        guard let a = track.anatomy else { return nil }
        return PilaReplayPhaseRulerLayout.build(
            ttftSec: a.ttftSec, decodeSec: a.decodeSec, toolSec: a.toolSec, gateWaitSec: a.gateWaitSec,
            isSyntheticTrack: track.isSyntheticManifestOnly, tickBudget: 28)
    }

    init(_ tl: ReplayTimeline) {
        timeline = tl
        let positions = Dictionary(tl.tracks.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        trackIndexById = positions
        trackById = positions.mapValues { tl.tracks[$0] }
        metadata = trackById.mapValues(TrackIndex.init)
        let cross = replayHasCrossHarnessTracks(tl)
        hasCrossHarnessTracks = cross
        distinctExternalSources = replayDistinctExternalSources(in: tl)
        compactDisplayNameByTrackId = trackById.mapValues { replayCompactTrackDisplayName($0, stripSourcePrefix: cross) }
        canFoldEpisodes = tl.tracks.contains(where: \.shouldSuggestEpisodeFolding)
        episodesByTrack = canFoldEpisodes ? trackById.mapValues { ReplayLogic.foldEpisodes(segments: $0.segments) } : [:]
        scrub = ReplayScrubIndex(tl)

        // Beams still drive smart skip, but have no effect on track state.
        var boundaries = Set<Double>()
        for track in tl.tracks {
            for segment in track.segments {
                boundaries.insert(segment.startSec)
                boundaries.insert(segment.endSec)
            }
            for episode in episodesByTrack[track.id] ?? [] {
                boundaries.insert(episode.startSec)
                boundaries.insert(episode.endSec)
            }
        }
        eventBoundaries = boundaries.filter(\.isFinite).sorted()
        activity = Self.indexActivity(in: tl)
        crossTrackConnectors = tl.beams.compactMap { beam in
            guard let from = positions[beam.fromTrackId], let to = positions[beam.toTrackId],
                  beam.isDelegationConnector(from: tl.tracks[from], to: tl.tracks[to]) else { return nil }
            return Connector(timestampSec: beam.timestampSec, fromIndex: from, toIndex: to,
                             isCrossSource: tl.tracks[from].source != tl.tracks[to].source)
        }
    }

    func semanticEpoch(at seconds: Double) -> Int {
        let end = replayUpperBound(eventBoundaries, at: seconds) { $0 }
        // Segments include both endpoints. A point event, or a shared end/start,
        // can have a different winner from either adjacent open interval.
        return end * 2 - (end > 0 && eventBoundaries[end - 1] == seconds ? 1 : 0)
    }

    func frame(at seconds: Double) -> Frame {
        let epoch = semanticEpoch(at: seconds)
        if let lastFrame, lastFrame.epoch == epoch { return lastFrame }
        var samples = [String: Sample]()
        var preferred: String?
        var rank = 0
        for track in timeline.tracks {
            guard let sample = metadata[track.id]?.sample(at: seconds) else { continue }
            samples[track.id] = sample
            if sample.inspectionRank > rank {
                preferred = track.id
                rank = sample.inspectionRank
            }
        }
        let frame = Frame(epoch: epoch, seconds: seconds, samples: samples, preferredTrack: preferred)
        lastFrame = frame
        return frame
    }

    // A .tick needs only an active non-wait interval, or the earliest
    // upcoming one. Drop contained intervals to make both start and end
    // monotone. Leave all speed, boundary rounding and pause logic in Core.
    private struct Activity {
        let start, end: Double
        let segment: (track: Int, offset: Int)?
        let beams: [ReplayBeamEvent]
    }

    private let activity: [Activity]

    private static func indexActivity(in timeline: ReplayTimeline) -> [Activity] {
        let window = ReplayLogic.beamWindowSec(timelineDurationSec: timeline.totalDurationSec)
        var intervals = timeline.beams.map { beam in
            Activity(start: beam.timestampSec, end: beam.timestampSec + window, segment: nil, beams: [beam])
        }
        for (i, track) in timeline.tracks.enumerated() {
            for (j, segment) in track.segments.enumerated() where segment.kind != .humanWait {
                intervals.append(Activity(start: segment.startSec, end: segment.endSec, segment: (i, j), beams: []))
            }
        }
        intervals.sort { $0.start < $1.start }
        var result = [Activity]()
        for interval in intervals where interval.end > (result.last?.end ?? -.infinity) {
            result.append(interval)
        }
        return result
    }

    private var tickSlice: (offset: Int, timeline: ReplayTimeline)?

    func tickTimeline(at seconds: Double) -> ReplayTimeline {
        // nextDown keeps events active through their inclusive end.
        let i = replayUpperBound(activity, at: seconds.nextDown) { $0.end }
        if let tickSlice, tickSlice.offset == i { return tickSlice.timeline }
        let tl = timeline
        var tracks = [ReplayTrack]()
        var beams = [ReplayBeamEvent]()
        if i < activity.count {
            let event = activity[i]
            if let segment = event.segment {
                let t = tl.tracks[segment.track]
                tracks = [ReplayTrack(id: t.id, name: t.name, roleLabel: t.roleLabel, kind: t.kind,
                    parentTrackId: t.parentTrackId, depth: t.depth, modelClass: t.modelClass,
                    segments: [t.segments[segment.offset]], totalTokens: t.totalTokens, outputTokens: t.outputTokens,
                    estimatedCostUSD: t.estimatedCostUSD, retryCount: t.retryCount, retryWasteUSD: t.retryWasteUSD,
                    anatomy: t.anatomy, source: t.source, isSyntheticManifestOnly: t.isSyntheticManifestOnly)]
            } else {
                beams = event.beams
            }
        }
        let slice = ReplayTimeline(id: tl.id, title: tl.title, workspaceLabel: tl.workspaceLabel,
            topology: tl.topology, dateLabel: tl.dateLabel, totalDurationSec: tl.totalDurationSec,
            tracks: tracks, beams: beams, totalCostUSD: tl.totalCostUSD, totalTokens: tl.totalTokens,
            retryWasteUSD: tl.retryWasteUSD, retryWastePercent: tl.retryWastePercent, humanWaitSec: tl.humanWaitSec,
            humanWaitPercent: tl.humanWaitPercent, totalRetryLoops: tl.totalRetryLoops, anatomy: tl.anatomy, source: tl.source)
        tickSlice = (i, slice)
        return slice
    }
}

private enum ReplayRadarLayoutCache {
    struct Key: Hashable { let id: String, topology: SessionTopologyKind, ints: [Int] }
    private static let lru = ThreadSafeLRU<Key, [ReplayRadarNode]>(maxEntries: 8)
    static func nodes(for tl: ReplayTimeline) -> [ReplayRadarNode] {
        var acc: UInt64 = 14695981039346656037
        for t in tl.tracks {
            fnvMix(&acc, t.id)
            fnvMix(&acc, t.name)
            fnvMix(&acc, t.source.rawValue)
            fnvMix(&acc, t.depth)
            fnvMix(&acc, safeRoundedInt(t.estimatedCostUSD * 1_000_000.0))
        }
        return lru.getOrBuild(Key(id: tl.id, topology: tl.topology, ints: [
            tl.tracks.count, safeRoundedInt(tl.totalDurationSec * 100, min: 0),
            safeRoundedInt(tl.totalCostUSD * 1_000_000, min: 0), tl.totalTokens, Int(truncatingIfNeeded: acc),
        ])) { ReplayLogic.radarLayout(timeline: tl) }
    }
}

@MainActor
private final class ReplayRadarHoverModel: ObservableObject {
    static let cursorToken = "replay-radar"

    @Published private(set) var inspection = ChartInspectionState<String, String>(scope: "")
    private var activeCursorToken: String? = nil

    @inline(__always)
    func hoveredNodeId(for scope: String) -> String? {
        inspection.scope == scope ? inspection.target : nil
    }

    private func setCursor(_ active: Bool) {
        if active {
            guard activeCursorToken != Self.cursorToken else { return }
            activeCursorToken = Self.cursorToken
            PointingCursorCoordinator.shared.setPointing(true, token: Self.cursorToken)
        } else if let tok = activeCursorToken {
            activeCursorToken = nil
            PointingCursorCoordinator.shared.setPointing(false, token: tok)
        }
    }

    func syncScope(_ scope: String) {
        guard inspection.scope != scope else { return }
        var next = inspection
        if next.syncScope(scope) {
            inspection = next
            setCursor(false)
        }
    }

    /// Short-circuits on unchanged (scope, target) + cursor state. Returns true iff target changed.
    @discardableResult
    func updateHover(nodeId: String?, scope: String) -> Bool {
        let wantsCursor = (nodeId != nil)
        if inspection.scope == scope && inspection.target == nodeId && (activeCursorToken != nil) == wantsCursor {
            return false
        }
        let targetChanged = (inspection.scope != scope || inspection.target != nodeId)
        if targetChanged {
            var next = inspection
            next.syncScope(scope)
            next.setTarget(nodeId)
            inspection = next
        }
        setCursor(wantsCursor)
        return targetChanged
    }

    func endHover() {
        setCursor(false)
        guard inspection.target != nil else { return }
        var next = inspection
        next.reset()
        inspection = next
    }
}

private struct ReplayWaterfallHoverTarget: Equatable {
    let trackId: String
    let isOverBar: Bool
    let segmentId: String?
    let episodeId: String?
    let spanId: String?
}

@MainActor
private final class ReplayWaterfallHoverModel: ObservableObject {
    @Published private(set) var target: ReplayWaterfallHoverTarget? = nil

    private weak var sampledIndex: ReplayTimelineIndex?
    private var sampledEpoch: Int?
    private var sampledEpisodes = false

    func setBarHover(trackId: String, seconds: Double, index: ReplayTimelineIndex, episodeMode: Bool) {
        let epoch = index.semanticEpoch(at: seconds)
        guard sampledIndex !== index || sampledEpoch != epoch || sampledEpisodes != episodeMode ||
              target?.trackId != trackId || target?.isOverBar != true else { return }
        sampledIndex = index
        sampledEpoch = epoch
        sampledEpisodes = episodeMode
        let sample = index.metadata[trackId]?.sample(at: seconds)
        let episode = episodeMode ? index.episodesByTrack[trackId].flatMap {
            replayBestOverlappingEpisode(in: $0, at: seconds)
        } : nil
        let next = ReplayWaterfallHoverTarget(
            trackId: trackId,
            isOverBar: true,
            segmentId: episodeMode ? nil : sample?.inspected?.id,
            episodeId: episode?.id,
            spanId: sample?.span?.id
        )
        guard target != next else { return }
        target = next
    }

    func endBarHover(trackId: String) {
        guard let cur = target, cur.trackId == trackId, cur.isOverBar else { return }
        target = ReplayWaterfallHoverTarget(
            trackId: trackId,
            isOverBar: false,
            segmentId: nil,
            episodeId: nil,
            spanId: nil
        )
    }

    func setRowHover(trackId: String, inside: Bool) {
        if inside {
            if target?.trackId == trackId { return }
            target = ReplayWaterfallHoverTarget(
                trackId: trackId,
                isOverBar: false,
                segmentId: nil,
                episodeId: nil,
                spanId: nil
            )
        } else if target?.trackId == trackId {
            target = nil
        }
    }

    func clear() {
        guard target != nil else { return }
        target = nil
    }
}

/// Inert lifetime box owned via `@StateObject` on `SessionReplayDeckView`.
/// Never publishes on itself so radar/waterfall hover sweeps never invalidate
/// `SessionReplayDeckView.body`, `missionSelectorStrip`, `scrubberSection`, static radar artwork, or `forensicsKPIStrip`.
@MainActor
private final class ReplayHoverBox: ObservableObject {
    let radarHover = ReplayRadarHoverModel()
    let waterfallHover = ReplayWaterfallHoverModel()
}

private extension AGYTheme {
    var usesPilaReplay: Bool {
        switch visualMode {
        case .classic, .instrument: return false
        case .pila: return true
        }
    }
}

// MARK: - Top-Level Replay Deck

struct SessionReplayDeckView: View {
    let sessionStore: SessionStore
    @ObservedObject private var replayChannel: ReplayDeckChannel
    @Environment(\.layoutDirection) private var layoutDirection
    var isActiveMode: Bool = true
    var keyboardTrigger: ReplayKeyboardTrigger? = nil

    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @Environment(\.telemetryPanelVisible) private var isPanelVisible
    @Environment(\.telemetryReduceMotion) private var reduceMotion
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled

    private var playback: ReplayPlaybackState { timerBox.playback }
    @StateObject private var timerBox: ReplayTimelineBox
    @State private var tickTimer: Timer?
    @StateObject private var hoverBox = ReplayHoverBox()
    @State private var episodeFoldingEnabled = false

    private let labelColW: CGFloat = 76, costColW: CGFloat = 42

    init(sessionStore: SessionStore, isActiveMode: Bool = true, keyboardTrigger: ReplayKeyboardTrigger? = nil) {
        self.sessionStore = sessionStore
        self.replayChannel = sessionStore.replayDeckChannel
        self.isActiveMode = isActiveMode
        self.keyboardTrigger = keyboardTrigger
        let tl = sessionStore.replayState.timelinePhase.timeline
        let initialFocus = sessionStore.activeReplayDelegationFocus
        _timerBox = StateObject(wrappedValue: ReplayTimelineBox(timeline: tl, focus: initialFocus?.progress))
    }

    private var playbackGate: ReplayPlaybackGate {
        ReplayPlaybackGate(isActive: isPlaybackActive, reduceMotion: reduceMotion, usesPila: theme.usesPilaReplay)
    }

    private var missions: [ReplayMissionSummary] { replayChannel.missions }
    // A targeted jump may load before the index includes its root or delegated sources.
    private var selectionIsFilteredOut: Bool {
        let state = sessionStore.replayState
        guard let id = state.selectedMissionId ?? state.timelinePhase.missionId,
              !missions.contains(where: { $0.id == id }) else { return false }
        let active = sessionStore.activeSources
        if let target = state.activeDelegationTarget, active.contains(target.childSource) { return false }
        if let timeline = state.activeReplay, timeline.id == id {
            return active.isDisjoint(with: ReplayLogic.participatingSources(for: timeline))
        }
        return !active.contains(ReplayLogic.missionSource(for: id))
    }

    private var timelinePhase: ReplayTimelinePhase {
        selectionIsFilteredOut ? .idle : sessionStore.replayState.timelinePhase
    }

    private func reconcileSelection() {
        guard !isStaticRender, isActiveMode, !sessionStore.isReplayIndexLoading,
              selectionIsFilteredOut, let first = missions.first else { return }
        sessionStore.selectReplayMission(first.id)
    }

    private var isPlaybackActive: Bool { isActiveMode && isPanelVisible && !isStaticRender }
    private var verifyCol: Color { theme.isMultiColorSpectrum ? theme.accentQuaternary : theme.accentSecondary }
    private var currentMissionIndex: Int? {
        if let selId = sessionStore.selectedReplayMissionId ?? timelinePhase.missionId {
            return missions.firstIndex(where: { $0.id == selId })
        }
        return missions.isEmpty ? nil : 0
    }

    @ViewBuilder
    private var deckContent: some View {
        switch theme.visualMode {
        case .classic, .instrument: legacyDeck
        case .pila:
            VStack(spacing: 8) {
                if sessionStore.isReplayIndexLoading && missions.isEmpty && timelinePhase.timeline == nil {
                    PilaSkeletonCard(title: loc("replayLoadingIndex"))
                } else if let notice = sessionStore.activeReplayTargetNotice, timelinePhase == .idle || timelinePhase.isUnavailable {
                    if !missions.isEmpty { PilaCard(tone: .cool) { missionSelectorStrip } }
                    PilaStateCard(glyph: .flag, title: loc(notice.localizationKey))
                } else if missions.isEmpty && timelinePhase == .idle {
                    PilaStateCard(title: loc("replayEmpty"))
                } else {
                    PilaCard(tone: .cool) {
                        VStack(alignment: .leading, spacing: 0) {
                            missionSelectorStrip
                            if let notice = sessionStore.activeReplayTargetNotice {
                                replayTargetNoticeBanner(notice)
                            }
                            if case .loaded(let tl) = timelinePhase {
                                let index = timerBox.index(for: tl)
                                scrubberSection(tl: tl, progress: progress, currentSec: progress * max(0, tl.totalDurationSec),
                                                scrub: index.scrub)
                            }
                        }
                        .padding(.vertical, 5)
                    }
                    switch timelinePhase {
                    case .loaded(let tl): replayBody(for: tl)
                    case .loading: PilaSkeletonCard(title: loc("replayLoadingTimeline"))
                    case .unavailable: PilaStateCard(glyph: .flag, title: loc("replayTimelineUnavailable"))
                    case .idle: PilaStateCard(title: loc("replayEmpty"))
                    }
                }
                monoText(loc("replayColophonHint"), 8.5, color: theme.pila.readableMetaInk)
                    .padding(.bottom, 4)
            }
            .padding(.horizontal, 12)
        }
    }

    private var legacyDeck: some View {
        VStack(spacing: 0) {
            if sessionStore.isReplayIndexLoading && missions.isEmpty && timelinePhase.timeline == nil {
                loadingBanner(loc("replayLoadingIndex"))
            } else if let notice = sessionStore.activeReplayTargetNotice, timelinePhase == .idle || timelinePhase.isUnavailable {
                if !missions.isEmpty {
                    missionSelectorStrip
                    HairlineRule(showCrosshairs: true)
                }
                TelemetryStateBox(icon: "exclamationmark.triangle", tint: theme.signalAmber, text: loc(notice.localizationKey), height: 180)
            } else if missions.isEmpty && timelinePhase == .idle {
                TelemetryStateBox(icon: "clock.arrow.circlepath", tint: theme.inkMuted, text: loc("replayEmpty"), height: 180)
            } else {
                missionSelectorStrip
                HairlineRule(showCrosshairs: true)
                if let notice = sessionStore.activeReplayTargetNotice {
                    replayTargetNoticeBanner(notice)
                    HairlineRule(showCrosshairs: false)
                }
                switch timelinePhase {
                case .loaded(let tl): replayBody(for: tl)
                case .loading:        loadingBanner(loc("replayLoadingTimeline"))
                case .unavailable:    TelemetryStateBox(icon: "exclamationmark.triangle", tint: theme.signalAmber, text: loc("replayTimelineUnavailable"), height: 180)
                case .idle:           TelemetryStateBox(icon: "clock.arrow.circlepath", tint: theme.inkMuted, text: loc("replayEmpty"), height: 180)
                }
            }
            HairlineRule(showCrosshairs: false)
            SpecimenColophon(note: loc("replayColophonHint"), figure: "BLACK BOX", plate: "Plate IV", isNoteMonospaced: true)
        }
    }

    var body: some View {
        deckContent
            .onReceive(sessionStore.$activeSources.removeDuplicates().receive(on: DispatchQueue.main)) { _ in
                reconcileSelection()
            }
            .onChange(of: missions.map(\.id)) { _ in reconcileSelection() }
            .onChange(of: selectionIsFilteredOut) { if $0 { reconcileSelection() } }
            .onChange(of: sessionStore.isReplayIndexLoading) { if !$0 { reconcileSelection() } }
            .onChange(of: timelinePhase) { syncTimelinePhase($0) }
            .onChange(of: sessionStore.replayState.targetFocusGeneration) { _ in
                applyResolvedDelegationFocusIfPresent()
            }
            .onChange(of: playbackGate) { gate in
                timerBox.usesPila = gate.usesPila
                timerBox.syncEpoch()
                timerBox.isActive = gate.isActive
                timerBox.reduceMotion = gate.reduceMotion
                dispatchPlayback(.setActive(gate.isActive, reduceMotion: gate.reduceMotion))
            }
            .onChange(of: hapticsEnabled) { timerBox.hapticsEnabled = $0 }
            .onChange(of: keyboardTrigger) { trigger in
                guard let trigger, isPlaybackActive, case .loaded(let tl) = timelinePhase else { return }
                switch trigger.command {
                case .togglePlay: dispatchPlayback(.togglePlay(durationSec: tl.totalDurationSec, isActive: isPlaybackActive, reduceMotion: reduceMotion))
                case .stepPrev:   dispatchPlayback(.stepPrev(timeline: tl))
                case .stepNext:   dispatchPlayback(.stepNext(timeline: tl))
                }
            }
            .onAppear {
                timerBox.usesPila = theme.usesPilaReplay
                timerBox.isActive = isPlaybackActive
                timerBox.reduceMotion = reduceMotion
                timerBox.hapticsEnabled = hapticsEnabled
                syncTimelinePhase(timelinePhase)
            }
            .onChange(of: isPanelVisible) { visible in
                if !visible {
                    hoverBox.radarHover.endHover()
                    hoverBox.waterfallHover.clear()
                }
            }
            .onDisappear {
                timerBox.isActive = false
                dispatchPlayback(.setActive(false, reduceMotion: reduceMotion))
                stopPlaybackTimer()
                hoverBox.radarHover.endHover()
                hoverBox.waterfallHover.clear()
            }
    }

    private var progress: Double {
        playback.progress.isFinite ? min(1, max(0, playback.progress)) : 0
    }

    @ViewBuilder
    private func replayBody(for tl: ReplayTimeline) -> some View {
        let index = timerBox.index(for: tl)
        let clamped = progress
        let focusedTrackId = sessionStore.activeReplayDelegationFocus?.trackId
        switch theme.visualMode {
        case .classic, .instrument:
            let snapshot = ReplayLogic.evaluateFrame(timeline: tl, progress: clamped,
                                                      sweepPhaseDeg: isStaticRender ? nil : playback.sweepAngleDeg)
            let nodes = ReplayRadarLayoutCache.nodes(for: tl)
            radarSection(tl: tl, nodes: nodes, snapshot: snapshot, focusedTrackId: focusedTrackId)
            HairlineRule(showCrosshairs: true)
            scrubberSection(tl: tl, progress: clamped, currentSec: snapshot.currentSec, scrub: index.scrub)
            HairlineRule(showCrosshairs: true)
            waterfall(index: index, legacy: snapshot)
            HairlineRule(showCrosshairs: false)
            forensicsKPIStrip(tl: tl)
        case .pila:
            PilaCard(tone: .warm) {
                VStack(spacing: 4) {
                    ReplayReadout(channel: timerBox.epoch) { _ in
                        waterfall(index: index, legacy: nil)
                    }
                    forensicsKPIStrip(tl: tl)
                }
                .padding(.vertical, 5)
            }
        }
    }

    private func waterfall(index: ReplayTimelineIndex, legacy: ReplayPlayheadSnapshot?) -> some View {
        let tl = index.timeline
        let seconds = legacy?.currentSec ?? progress * max(0, tl.totalDurationSec)
        let isScrubbing: Bool
        if case .scrubbing = playback.playPhase { isScrubbing = true } else { isScrubbing = false }
        return ReplayWaterfallSection(
            index: index,
            indexID: ObjectIdentifier(index),
            cursor: timerBox.cursor,
            frame: legacy == nil ? index.frame(at: seconds) : nil,
            legacy: legacy,
            gate: playbackGate,
            isScrubbing: isScrubbing,
            focusedTrackId: sessionStore.activeReplayDelegationFocus?.trackId,
            focusedDelegationRound: sessionStore.activeReplayDelegationFocus?.delegationKey.round,
            episodeFoldingEnabled: episodeFoldingEnabled,
            onToggleEpisodes: { episodeFoldingEnabled.toggle() },
            labelColW: labelColW,
            costColW: costColW,
            waterfallHover: hoverBox.waterfallHover,
            onSeekToTrack: { seekToTrack($0, timeline: tl) },
            onSeekImmediate: { seekImmediate(to: $0, timeline: tl) }
        ).equatable()
    }

    private func syncTimelinePhase(_ phase: ReplayTimelinePhase) {
        if case .loaded(let tl) = phase {
            if playback.loadedTimelineId != tl.id {
                hoverBox.radarHover.syncScope(tl.id)
                hoverBox.waterfallHover.clear()
                episodeFoldingEnabled = false
            }
            timerBox.activeIndex = timerBox.index(for: tl)
            if let focus = sessionStore.activeReplayDelegationFocus {
                dispatchPlayback(.seekToProgress(focus.progress, timelineId: tl.id, durationSec: tl.totalDurationSec))
            } else {
                dispatchPlayback(.syncTimeline(id: tl.id, durationSec: tl.totalDurationSec,
                                               suggestedProgress: ReplayPlaybackState.suggestedInitialProgress(for: tl), pinnedMissionId: nil))
            }
            return
        }
        hoverBox.radarHover.endHover()
        hoverBox.waterfallHover.clear()
        episodeFoldingEnabled = false
        timerBox.activeIndex = nil
        if case .loading(let missionId, _) = phase, missionId == playback.loadedTimelineId {
            dispatchPlayback(.setActive(false, reduceMotion: reduceMotion))
        } else { dispatchPlayback(.syncTimeline(id: "", durationSec: 0, suggestedProgress: 0, pinnedMissionId: nil)) }
    }

    private func applyResolvedDelegationFocusIfPresent() {
        guard case .loaded(let tl) = timelinePhase,
              let focus = sessionStore.activeReplayDelegationFocus else { return }
        dispatchPlayback(.seekToProgress(focus.progress, timelineId: tl.id, durationSec: tl.totalDurationSec))
    }

    private func replayTargetNoticeBanner(_ notice: ReplayTargetNotice) -> some View {
        let roundLabel: String = {
            switch notice {
            case .targetUnavailable(let dk), .rootUnavailable(let dk):
                return "R\(dk.round)"
            }
        }()
        return HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 8.5))
                .foregroundColor(theme.signalAmber)
            monoText("\(roundLabel) · \(loc(notice.localizationKey))", 8.5, weight: .semibold, color: theme.signalAmber, tracking: 0.25)
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background {
            if !theme.usesPilaReplay {
                theme.signalAmber.opacity(theme.isDark ? 0.11 : 0.08)
                    .overlay(alignment: .leading) { Rectangle().fill(theme.signalAmber).frame(width: 1.5) }
            }
        }
    }

    private func dispatchPlayback(_ event: ReplayPlaybackEvent) {
        for effect in timerBox.reduce(event) {
            switch effect {
            case .startTimer: startPlaybackTimer()
            case .stopTimer:  stopPlaybackTimer()
            case .haptic(let cue):
                let inst: InstrumentHapticCue = (cue == .playToggle || cue == .anomalyEnter) ? .chronometerPin : (cue == .speedChange ? .tabDetent : .chronometerCrown)
                CraftEngine.shared.perform(inst, enabled: timerBox.hapticsEnabled)
            }
        }
    }

    private func startPlaybackTimer() {
        guard tickTimer == nil else { return }
        let box = timerBox
        box.lastTickUptime = ProcessInfo.processInfo.systemUptime
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { _ in
            let now = ProcessInfo.processInfo.systemUptime, dt = min(0.05, max(0.0, now - box.lastTickUptime))
            box.lastTickUptime = now
            guard let index = box.activeIndex else {
                dispatchPlayback(.setActive(false, reduceMotion: box.reduceMotion))
                return
            }
            let tickTimeline = box.usesPila
                ? index.tickTimeline(at: box.playback.progress * index.timeline.totalDurationSec)
                : index.timeline
            dispatchPlayback(.tick(dt: dt, timeline: tickTimeline, isActive: box.isActive,
                                   reduceMotion: box.reduceMotion || box.usesPila))
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func stopPlaybackTimer() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    private func seekImmediate(to progress: Double, timeline tl: ReplayTimeline) {
        dispatchPlayback(.beginScrub)
        dispatchPlayback(.scrub(progress: progress, index: timerBox.index(for: tl).scrub))
        dispatchPlayback(.endScrub(isActive: isPlaybackActive, reduceMotion: reduceMotion))
    }

    private func seekToTrack(_ trackId: String, timeline tl: ReplayTimeline) {
        guard tl.totalDurationSec > 0, let track = timerBox.index(for: tl).trackById[trackId] else { return }
        let sec: Double
        if let r = track.segments.first(where: { $0.kind == .retryLoop }) { sec = (r.startSec + r.endSec) * 0.5 }
        else if let w = track.segments.first(where: { $0.kind == .humanWait }) { sec = (w.startSec + w.endSec) * 0.5 }
        else if let f = track.segments.first { sec = f.startSec }
        else { return }
        seekImmediate(to: min(1, max(0, sec / tl.totalDurationSec)), timeline: tl)
    }

    private var missionSelectorStrip: some View {
        let tl = timelinePhase.timeline
        let summary = currentMissionIndex.flatMap { missions.indices.contains($0) ? missions[$0] : nil }
        let missionSource = tl?.source ?? summary?.source ?? .antigravity
        let topology = tl?.topology ?? summary?.topology ?? .solo, title = tl?.title ?? summary?.title ?? loc("sessionUntitled")
        let trackCount = tl?.tracks.count ?? summary?.trackCount ?? 1, durSec = tl?.totalDurationSec ?? summary?.durationSec ?? 0
        let dateLabel = tl?.dateLabel ?? {
            guard let ts = summary?.startedAt, ts > 0 else { return "" }
            let c = AppDate.gregorian.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: ts))
            return (c.year != nil && c.month != nil && c.day != nil) ? String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!) : ""
        }()
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    switch theme.visualMode {
                    case .pila:
                        PilaOvalBadge(text: topology.badgeCode, tone: .cool).fixedSize()
                    case .classic, .instrument:
                        let topoCol: Color = topology == .swarm ? theme.accent
                            : (topology == .dynamicWorkflow ? (theme.isDark ? Color(rgb: 0x75A8E6) : Color(rgb: 0x3D6BA8))
                               : (topology == .subagentTree ? verifyCol : (topology == .battle ? theme.signalAmber : theme.inkSecondary)))
                        HStack(spacing: 3.5) {
                            Rectangle().fill(topoCol).frame(width: 4, height: 4)
                            monoText(topology.badgeCode, 7, weight: .semibold, color: topoCol, tracking: 0.55)
                        }
                        .padding(.horizontal, 5).padding(.vertical, 2).background(topoCol.opacity(theme.isDark ? 0.14 : 0.09))
                        .overlay(Rectangle().stroke(topoCol.opacity(0.52), lineWidth: 0.7)).fixedSize()
                    }
                    if let tl, timerBox.index(for: tl).hasCrossHarnessTracks {
                        let extraSources = timerBox.index(for: tl).distinctExternalSources
                        let tip = ([missionSource] + Array(extraSources.prefix(2))).map(\.displayName).joined(separator: " → ")
                        let iconPair = HStack(spacing: 3) {
                            AgentSourceIcon(source: missionSource, size: 12, color: theme.inkPrimary)
                                .equatable()
                            monoText("→", 8, weight: .semibold, color: theme.inkMuted).fixedSize()
                            ForEach(extraSources.prefix(2), id: \.self) { ext in
                                AgentSourceIcon(source: ext, size: 12, color: theme.inkPrimary)
                                    .equatable()
                            }
                        }
                        .fixedSize()
                        if isStaticRender { iconPair } else { iconPair.help(tip) }
                    } else if missionSource != .antigravity {
                        let icon = AgentSourceIcon(source: missionSource, size: 12, color: theme.inkPrimary)
                            .equatable()
                        if isStaticRender { icon } else { icon.help(missionSource.displayName) }
                    }
                    switch theme.visualMode {
                    case .pila:
                        Text(title).font(.system(size: 16, weight: .medium)).tracking(-0.3)
                            .foregroundStyle(theme.pila.inkPrimary).lineLimit(1).truncationMode(.tail)
                        if summary?.isLive == true {
                            PilaOvalBadge(text: loc("replayLivePill"), tone: .cool).fixedSize()
                        }
                    case .classic, .instrument:
                        monoText(title, 10.5, weight: .semibold, color: theme.inkPrimary).lineLimit(1).truncationMode(.tail)
                        if summary?.isLive == true { DiamondTagBadge(text: loc("replayLivePill"), color: theme.signalGreen, fontSize: 6.5, showDiamond: false, tracking: 0.5).fixedSize() }
                    }
                }
                HStack(spacing: 5) {
                    monoText(replayTrackCountText(topology: topology, trackCount: trackCount, loc: loc), 8, color: theme.inkSecondary)
                    monoText("·", 8, color: theme.usesPilaReplay ? theme.inkMuted : theme.inkMuted.opacity(0.6))
                    monoText(formatReplayDuration(durSec), 8, weight: .medium, color: theme.inkSecondary, tabular: true)
                    if !dateLabel.isEmpty {
                        monoText("·", 8, color: theme.usesPilaReplay ? theme.inkMuted : theme.inkMuted.opacity(0.6))
                        monoText(dateLabel, theme.usesPilaReplay ? 8.5 : 8, color: theme.inkMuted, tabular: true)
                    }
                    if let ws = tl?.workspaceLabel ?? summary?.workspaceLabel, !ws.isEmpty {
                        monoText("·", 8, color: theme.usesPilaReplay ? theme.inkMuted : theme.inkMuted.opacity(0.6))
                        monoText(ws, 8, color: theme.inkMuted).lineLimit(1).truncationMode(.tail)
                    }
                }
            }
            Spacer(minLength: 4)
            if missions.count > 1 {
                HStack(spacing: 3) {
                    if let curIdx = currentMissionIndex {
                        missionStepButton("replay-mission-prev", glyph: "‹", enabled: curIdx > 0, help: loc("replayPrevMissionHelp"), targetIdx: curIdx - 1)
                        monoText(String(format: "%02d/%02d", curIdx + 1, missions.count), 7.5, weight: .medium, color: theme.inkMuted, tabular: true).frame(minWidth: 28)
                        missionStepButton("replay-mission-next", glyph: "›", enabled: curIdx + 1 < missions.count, help: loc("replayNextMissionHelp"), targetIdx: curIdx + 1)
                    } else {
                        missionStepButton("replay-mission-prev", glyph: "‹", enabled: !missions.isEmpty, help: loc("replayPrevMissionHelp"), targetIdx: 0)
                        monoText(String(format: "··/%02d", missions.count), 7.5, weight: .medium, color: theme.inkMuted, tabular: true).frame(minWidth: 28)
                        missionStepButton("replay-mission-next", glyph: "›", enabled: false, help: loc("replayNextMissionHelp"), targetIdx: 0)
                    }
                }
                .fixedSize()
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    private func missionStepButton(_ token: String, glyph: String, enabled: Bool, help: String, targetIdx: Int) -> some View {
        ReplayControlBox(token: token, width: 19, height: 18, enabled: enabled, isActive: false, helpText: help) {
            CraftEngine.shared.perform(.tabDetent, enabled: hapticsEnabled)
            sessionStore.selectReplayMission(missions[targetIdx].id)
        } content: { monoText(glyph, 11, weight: .medium, color: enabled ? ($0 ? theme.accent : theme.inkPrimary) : (theme.usesPilaReplay ? theme.inkMuted : theme.inkMuted.opacity(0.35))) }
    }

    private func loadingBanner(_ label: String) -> some View {
        HStack(spacing: 6) {
            Rectangle().fill(theme.accent).frame(width: 4, height: 4)
            monoText(label, 8.5, weight: .medium, color: theme.inkSecondary, tracking: 0.85)
        }
        .frame(maxWidth: .infinity).frame(height: 180)
    }

    // MARK: 04.1 Agent Telemetry Radar · Replay

    private func radarSection(tl: ReplayTimeline, nodes: [ReplayRadarNode], snapshot: ReplayPlayheadSnapshot, focusedTrackId: String?) -> some View {
        let nonRoot = max(0, tl.tracks.filter { $0.kind != .root }.count), faultCount = tl.totalRetryLoops
        let hasFault = faultCount > 0 || snapshot.activeFault != nil
        let summaryTag = tl.topology == .swarm ? String(format: "01 HUB · %02d WRK", nonRoot)
            : (tl.topology == .dynamicWorkflow ? String(format: "%02d STG", max(1, nonRoot))
               : (tl.topology == .subagentTree ? String(format: "%02d AGT", tl.tracks.count)
                  : (tl.topology == .battle ? String(format: "%02d BRN", max(1, nonRoot)) : "01 CORE")))

        return VStack(alignment: .leading, spacing: 6) {
            PlateHeaderRow(index: "04.1", title: loc("replayRadarTitle")) {
                ReplayRadarHeaderTrailing(
                    tl: tl,
                    currentSec: snapshot.currentSec,
                    summaryTag: summaryTag,
                    hasFault: hasFault,
                    faultCount: faultCount,
                    radarHover: hoverBox.radarHover
                )
            }
            .frame(height: 12)
            GeometryReader { geo in
                ZStack {
                    CachedTelemetryArtwork(key: TelemetryArtKey("replayRadarBg", theme: theme.cacheKey), width: geo.size.width, height: geo.size.height) {
                        Canvas { context, size in
                            guard size.width > 24, size.height > 24 else { return }
                            var ctx = context
                            let outerR = min(size.width * 0.36, size.height * 0.44)
                            drawRadarBackdrop(in: &ctx, size: size, ringRadii: [outerR * 0.36, outerR * 0.68, outerR], theme: theme, includeMistAndShimmer: false, compassFourColor: false)
                        }
                    }
                    .allowsHitTesting(false)
                    replayRadarCanvas(tl: tl, nodes: nodes, snapshot: snapshot, focusedTrackId: focusedTrackId).allowsHitTesting(false)
                    if !isStaticRender {
                        ReplayRadarInteractiveLayer(
                            tl: tl,
                            nodes: nodes,
                            snapshot: snapshot,
                            size: geo.size,
                            radarHover: hoverBox.radarHover,
                            onSelectTrack: { seekToTrack($0, timeline: tl) }
                        )
                    }
                }
            }
            .frame(height: 168).background(theme.surface.opacity(theme.isDark ? 0.88 : 0.65))
            .overlay(Rectangle().stroke(theme.hairline, lineWidth: 0.85).allowsHitTesting(false))
            .overlay(CornerReticleOverlay(color: theme.reticle.opacity(0.65), length: 6, lineWidth: 0.85))
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }

    private func replayRadarCanvas(tl: ReplayTimeline, nodes: [ReplayRadarNode], snapshot: ReplayPlayheadSnapshot, focusedTrackId: String?) -> some View {
        Canvas { context, size in
            var ctx = context
            drawReplayRadar(in: &ctx, size: size, tl: tl, nodes: nodes, snapshot: snapshot, focusedTrackId: focusedTrackId)
        }
    }

    private func drawReplayRadar(in ctx: inout GraphicsContext, size: CGSize, tl: ReplayTimeline, nodes: [ReplayRadarNode], snapshot: ReplayPlayheadSnapshot, focusedTrackId: String?) {
        guard size.width > 24, size.height > 24 else { return }
            let (cw, ch) = (size.width, size.height), center = CGPoint(x: cw * 0.5, y: ch * 0.5), outerR = min(cw * 0.36, ch * 0.44)
            let nodeById = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { _, l in l })
            let trackById = Dictionary(tl.tracks.map { ($0.id, $0) }, uniquingKeysWith: { _, l in l })
            func pt(_ n: ReplayRadarNode) -> CGPoint { CGPoint(x: CGFloat(n.normX) * cw, y: CGFloat(n.normY) * ch) }

            let sweepRad = (snapshot.sweepAngleDeg - 90.0) * .pi / 180.0, trailRad = 48.0 * .pi / 180.0, maxA: Double = theme.isDark ? 0.22 : 0.14
            for s in 0..<14 {
                var w = Path()
                w.move(to: center)
                w.addArc(center: center, radius: outerR, startAngle: .radians(sweepRad - trailRad * (1.0 - Double(s) / 14.0)),
                         endAngle: .radians(sweepRad - trailRad * (1.0 - Double(s + 1) / 14.0)), clockwise: false)
                w.closeSubpath()
                ctx.fill(w, with: .color(theme.accent.opacity(pow(Double(s + 1) / 14.0, 1.8) * maxA)))
            }
            ctx.strokeRadial(center: center, angle: sweepRad, r0: 0, r1: outerR, color: theme.accent.opacity(theme.isDark ? 0.55 : 0.38), lineWidth: 0.85)
            drawTopologyLinks(in: &ctx, tl: tl, nodes: nodes, snapshot: snapshot, size: size, outerR: outerR, nodeById: nodeById, trackById: trackById, pt: pt)

            for beam in snapshot.activeBeams {
                guard let from = nodeById[beam.fromTrackId], let to = nodeById[beam.toTrackId], from.id != to.id else { continue }
                let p0 = pt(from), p1 = pt(to), t = CGFloat(min(1, max(0, beam.progress))), head = CGPoint(x: p0.x + (p1.x - p0.x) * t, y: p0.y + (p1.y - p0.y) * t)
                let st = snapshot.trackStates[to.id] ?? .idle
                let col: Color = {
                    if st == .retrying { return theme.signalRed }
                    if from.source != to.source {
                        return to.source != .antigravity
                            ? replayHarnessAccent(for: to.source, theme: theme)
                            : theme.accent
                    }
                    if tl.topology == .battle { return theme.signalAmber }
                    return beam.kind == .subagentMessage ? verifyCol : theme.accent
                }()
                let ws = max(0, t - 0.26)
                if t > ws + 0.005 {
                    let tail = CGPoint(x: p0.x + (p1.x - p0.x) * ws, y: p0.y + (p1.y - p0.y) * ws)
                    var wake = Path()
                    wake.addSegment(tail, head)
                    ctx.stroke(wake, with: .linearGradient(Gradient(colors: [col.opacity(0), col.opacity(theme.isDark ? 0.34 : 0.24)]), startPoint: tail, endPoint: head), style: StrokeStyle(lineWidth: 3.4, lineCap: .round))
                    ctx.stroke(wake, with: .linearGradient(Gradient(colors: [col.opacity(0), col.opacity(theme.isDark ? 0.92 : 0.80)]), startPoint: tail, endPoint: head), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                }
                for (r, c) in [(CGFloat(6.5), col.opacity(theme.isDark ? 0.22 : 0.14)), (3.8, col.opacity(theme.isDark ? 0.44 : 0.30)), (2.3, col), (1.0, Color.white.opacity(theme.isDark ? 0.92 : 0.86))] { ctx.fillCircle(at: head, radius: r, color: c) }
            }

            var occupied: [CGRect] = [
                CGRect(x: center.x - 16, y: 3, width: 32, height: 12), CGRect(x: center.x - 16, y: ch - 15, width: 32, height: 12),
                CGRect(x: cw - 33, y: center.y - 12, width: 24, height: 12), CGRect(x: 9, y: center.y - 12, width: 24, height: 12),
            ]
            let rootNode = nodes.first(where: { $0.kind == .root }) ?? nodes.first
            for node in nodes {
                let np = pt(node), st = snapshot.trackStates[node.id] ?? .idle
                occupied.append(.centered(at: np, radius: st == .retrying ? 14 : (node.kind == .root ? 11 : 9.5)))
                drawNode(in: &ctx, node: node, at: np, state: st, isFaultTarget: snapshot.activeFault?.trackId == node.id)
                if focusedTrackId == node.id, snapshot.activeFault?.trackId != node.id {
                    ctx.strokeReticle(at: np, radius: 11.5, arm: 3.6, color: theme.accent, lineWidth: 1.0)
                }
            }

            var labeled = Set<String>()
            if let root = rootNode {
                labeled.insert(root.id)
                let rp = pt(root), lbl = shortDisplayLabel(root.name.uppercased(), maxLen: 12), bw = max(34, CGFloat(lbl.count) * 4.9 + 10)
                let rect = CGRect(x: min(max(8, rp.x - bw * 0.5), cw - 8 - bw), y: min(ch - 20, rp.y + 10.5), width: bw, height: 12)
                ctx.fillRect(rect, color: theme.isDark ? theme.canvas.opacity(0.94) : theme.surfaceRaised.opacity(0.96))
                ctx.strokeRect(rect, color: theme.hairlineStrong.opacity(0.85), lineWidth: 0.7)
                ctx.drawMono(lbl, size: 6.8, weight: .semibold, color: theme.inkPrimary, at: CGPoint(x: rect.midX, y: rect.midY), tracking: 0.5)
                occupied.append(rect.insetBy(dx: -2, dy: -1.5))
            }
            if let fault = snapshot.activeFault, let fNode = nodeById[fault.trackId] {
                let fp = pt(fNode), l1 = String(format: loc("replayLoopCalloutFmt"), max(1, fault.retryCount), formatCostTabular(fault.wasteUSD))
                let l2 = "\(shortDisplayLabel(fault.trackName, maxLen: 11)) · \(String(format: "X%.2f Y%.2f", fNode.normX, fNode.normY))"
                let bw = min(cw - 16, max(98, max(CGFloat(l1.count) * 4.9 + 14, CGFloat(l2.count) * 4.2 + 12)))
                let pl = placeRadarLabelBox(near: fp, awayFrom: center, boxSize: CGSize(width: bw, height: 25), reticleGap: 15, bounds: size, occupied: occupied, padY: 6)
                occupied.append(pl.rect.insetBy(dx: -3, dy: -2))
                labeled.insert(fNode.id)
                drawRadarLeaderLine(in: &ctx, from: fp, to: pl.rect, reticleRadius: 12, color: theme.signalRed.opacity(0.82), lineWidth: 0.85)
                let topR = CGRect(x: pl.rect.minX, y: pl.rect.minY, width: pl.rect.width, height: 13), botR = CGRect(x: pl.rect.minX, y: pl.rect.minY + 13, width: pl.rect.width, height: 12)
                ctx.fillRect(pl.rect, color: theme.isDark ? theme.canvas.opacity(0.94) : theme.surfaceRaised.opacity(0.96))
                ctx.fillRect(topR, color: theme.signalRed.opacity(theme.isDark ? 0.20 : 0.11))
                ctx.strokeRect(topR, color: theme.signalRed.opacity(0.88), lineWidth: 0.85)
                ctx.strokeRect(botR, color: theme.hairline.opacity(0.85), lineWidth: 0.55)
                ctx.drawMono(l1, size: 7, weight: .bold, color: theme.signalRed, at: CGPoint(x: topR.midX, y: topR.midY), tracking: 0.35)
                ctx.drawMono(l2, size: 6.3, color: theme.inkSecondary, at: CGPoint(x: botR.midX, y: botR.midY))
            }
            for node in nodes.filter({ !labeled.contains($0.id) }).sorted(by: { a, b in
                let pa = stateInfo(snapshot.trackStates[a.id] ?? .idle).prio, pb = stateInfo(snapshot.trackStates[b.id] ?? .idle).prio
                return pa != pb ? pa < pb : a.estimatedCostUSD > b.estimatedCostUSD
            }).prefix(5) {
                let np = pt(node), info = stateInfo(snapshot.trackStates[node.id] ?? .idle)
                let track = trackById[node.id]
                let isManifestOnly = track?.isSyntheticManifestOnly == true
                let name = shortDisplayLabel(node.name, maxLen: 12)
                let sub = isManifestOnly
                    ? "\(info.tag) · \(loc("replayManifestOnlyTag"))"
                    : "\(info.tag) · \(formatCostTabular(node.estimatedCostUSD))"
                let bw = max(58, min(98, max(CGFloat(name.count) * 4.8 + 10, CGFloat(sub.count) * 4.1 + 10)))
                let pl = placeRadarLabelBox(near: np, awayFrom: center, boxSize: CGSize(width: bw, height: 20.5), reticleGap: 11.5, bounds: size, occupied: occupied, padY: 6)
                if pl.overlapArea > 32 && nodes.count > 7 { continue }
                occupied.append(pl.rect.insetBy(dx: -2, dy: -1.5))
                let bg = pl.rect.insetBy(dx: -2, dy: -1)
                let borderCol = node.source != .antigravity
                    ? replayHarnessAccent(for: node.source, theme: theme).opacity(0.68)
                    : theme.hairline.opacity(0.75)
                ctx.fillRect(bg, color: theme.isDark ? theme.canvas.opacity(0.90) : theme.surfaceRaised.opacity(0.92))
                ctx.strokeRect(bg, color: borderCol, lineWidth: node.source != .antigravity ? 0.70 : 0.55)
                let tx = pl.alignRight ? pl.rect.maxX - 1 : pl.rect.minX + 1, anc: UnitPoint = pl.alignRight ? .trailing : .leading
                ctx.drawMono(name, size: 7, weight: .semibold, color: theme.inkPrimary, at: CGPoint(x: tx, y: pl.rect.minY + 5.5), anchor: anc)
                ctx.drawMono(sub, size: 6.2, color: info.color, at: CGPoint(x: tx, y: pl.rect.minY + 14.5), anchor: anc)
            }
    }

    private func drawTopologyLinks(in ctx: inout GraphicsContext, tl: ReplayTimeline, nodes: [ReplayRadarNode], snapshot: ReplayPlayheadSnapshot, size: CGSize, outerR: CGFloat, nodeById: [String: ReplayRadarNode], trackById: [String: ReplayTrack], pt: (ReplayRadarNode) -> CGPoint) {
        let rootNode = nodes.first(where: { $0.kind == .root }) ?? nodes.first
        switch tl.topology {
        case .swarm:
            for n in nodes where n.id != rootNode?.id {
                guard let p = n.parentId.flatMap({ nodeById[$0] }) ?? rootNode else { continue }
                let activeTint = n.source != p.source ? replayHarnessAccent(for: n.source, theme: theme) : theme.accent
                let (col, lw) = linkStyle(for: snapshot.trackStates[n.id] ?? .idle, active: activeTint)
                ctx.strokeLine(pt(p), pt(n), color: col, lineWidth: lw, dash: [3.2, 2.4])
            }
        case .dynamicWorkflow:
            let byCol = Dictionary(grouping: nodes.filter { $0.id != rootNode?.id }) { Int(($0.normX * 12).rounded()) }, cols = byCol.keys.sorted()
            func drawArc(_ p0: CGPoint, _ p1: CGPoint, _ st: ReplayTrackLiveState) {
                let midX = (p0.x + p1.x) * 0.5, lift = (p1.y - p0.y) * 0.14
                var arc = Path(), ch = Path()
                arc.move(to: p0)
                arc.addCurve(to: p1, control1: CGPoint(x: midX, y: p0.y - lift), control2: CGPoint(x: midX, y: p1.y + lift))
                let (col, lw) = linkStyle(for: st, active: theme.accent)
                ctx.stroke(arc, with: .color(col), lineWidth: lw)
                let ang = atan2(-lift, max(1, p1.x - midX)), tip = CGPoint(x: p1.x - cos(ang) * 8, y: p1.y - sin(ang) * 8)
                ch.addPolyline([CGPoint(x: tip.x - cos(ang - 0.55) * 3.8, y: tip.y - sin(ang - 0.55) * 3.8), tip, CGPoint(x: tip.x - cos(ang + 0.55) * 3.8, y: tip.y - sin(ang + 0.55) * 3.8)])
                ctx.stroke(ch, with: .color(col), lineWidth: 0.85)
            }
            if let root = rootNode, let first = cols.first { for t in byCol[first] ?? [] { drawArc(pt(root), pt(t), snapshot.trackStates[t.id] ?? .idle) } }
            for i in 0..<max(0, cols.count - 1) {
                let prev = byCol[cols[i]] ?? []
                for t in byCol[cols[i + 1]] ?? [] {
                    let tp = pt(t)
                    if let src = prev.min(by: { abs(pt($0).y - tp.y) < abs(pt($1).y - tp.y) }) { drawArc(pt(src), tp, snapshot.trackStates[t.id] ?? .idle) }
                }
            }
        case .subagentTree:
            for depth in Set(nodes.map(\.depth)).sorted() {
                guard let first = nodes.first(where: { $0.depth == depth }) else { continue }
                let y = CGFloat(first.normY) * size.height
                ctx.strokeLine(CGPoint(x: 16, y: y), CGPoint(x: size.width - 16, y: y), color: verifyCol.opacity(theme.isDark ? 0.16 : 0.13), lineWidth: 0.6, dash: [2, 3])
                ctx.drawMono("D\(depth)", size: 5.8, weight: .semibold, color: verifyCol.opacity(0.72), at: CGPoint(x: 11, y: abs(y - size.height * 0.5) < 16 ? y + 7.5 : y - 5.5), anchor: .leading)
            }
            for n in nodes where n.id != rootNode?.id {
                guard let p = n.parentId.flatMap({ nodeById[$0] }) ?? rootNode else { continue }
                let p0 = pt(p), p1 = pt(n), my = (p0.y + p1.y) * 0.5
                var c = Path()
                c.move(to: p0)
                c.addCurve(to: p1, control1: CGPoint(x: p0.x, y: my), control2: CGPoint(x: p1.x, y: my))
                let isCross = n.source != p.source
                let activeTint = isCross ? replayHarnessAccent(for: n.source, theme: theme) : verifyCol
                let (col, lw) = linkStyle(for: snapshot.trackStates[n.id] ?? .idle, active: activeTint)
                if isCross {
                    ctx.stroke(c, with: .color(col), style: StrokeStyle(lineWidth: lw, dash: [3.0, 2.2]))
                } else {
                    ctx.stroke(c, with: .color(col), lineWidth: lw)
                }
            }
        case .battle:
            let branches = nodes.filter { $0.id != rootNode?.id }
            if let root = rootNode {
                let rp = pt(root)
                for b in branches {
                    let bp = pt(b)
                    var arc = Path()
                    arc.move(to: rp)
                    arc.addQuadCurve(to: bp, control: CGPoint(x: bp.x, y: rp.y + (bp.y - rp.y) * 0.25))
                    let (col, lw) = linkStyle(for: snapshot.trackStates[b.id] ?? .idle, active: theme.signalAmber)
                    ctx.stroke(arc, with: .color(col), lineWidth: lw + 0.15)
                }
            }
            if branches.count >= 2 { ctx.strokeLine(pt(branches[0]), pt(branches[branches.count - 1]), color: theme.signalAmber.opacity(theme.isDark ? 0.28 : 0.24), lineWidth: 0.7, dash: [2, 2.5]) }
        case .solo:
            if let root = rootNode, let track = trackById[root.id], tl.totalDurationSec > 0 {
                let rp = pt(root), r = outerR * 0.58, total = max(1, tl.totalDurationSec)
                for seg in track.segments {
                    let a0 = (seg.startSec / total) * 2 * .pi - .pi * 0.5, a1 = (seg.endSec / total) * 2 * .pi - .pi * 0.5
                    guard a1 > a0 + 0.01 else { continue }
                    var arc = Path()
                    arc.addArc(center: rp, radius: r, startAngle: .radians(a0), endAngle: .radians(a1), clockwise: false)
                    let col: Color = seg.kind == .work ? theme.accent.opacity(0.75) : (seg.kind == .humanWait ? theme.signalAmber.opacity(0.82) : (seg.kind == .retryLoop ? theme.signalRed.opacity(0.92) : verifyCol.opacity(0.82)))
                    ctx.stroke(arc, with: .color(col), style: StrokeStyle(lineWidth: 3, lineCap: .butt))
                }
            }
        }
    }

    private func drawNode(in ctx: inout GraphicsContext, node: ReplayRadarNode, at p: CGPoint, state: ReplayTrackLiveState, isFaultTarget: Bool) {
        if node.kind == .root {
            let tint = state == .idle ? theme.accent : replayStateInfo(state, theme: theme, loc: loc).color
            ctx.fillCircle(at: p, radius: 13, color: tint.opacity(theme.isDark ? 0.16 : 0.08))
            if isFaultTarget {
                ctx.strokeReticle(at: p, radius: 12, arm: 4.0, color: theme.signalRed.opacity(0.38), lineWidth: 0.8)
                ctx.strokeReticle(at: p, radius: 8.5, arm: 3.2, color: theme.signalRed, lineWidth: 1.0)
            }
            var outer = Path()
            outer.addDiamond(at: p, radius: 6.2)
            ctx.fill(outer, with: .color(theme.isDark ? theme.canvas : theme.surfaceRaised))
            ctx.stroke(outer, with: .color(theme.inkPrimary), lineWidth: 1.1)
            ctx.fillDiamond(at: p, radius: 2.8, color: tint)
            return
        }
        func drawBeacon(_ col: Color, haloR: CGFloat, retR: CGFloat, arm: CGFloat, retA: Double, coreR: CGFloat, diamond: Bool) {
            ctx.fillCircle(at: p, radius: haloR, color: col.opacity(theme.isDark ? 0.21 : 0.12))
            ctx.strokeReticle(at: p, radius: retR, arm: arm, color: col.opacity(retA), lineWidth: 0.85)
            if diamond { ctx.fillDiamond(at: p, radius: coreR, color: col) } else { ctx.fillCircle(at: p, radius: coreR, color: col) }
        }
        switch state {
        case .retrying:
            let red = theme.signalRed
            ctx.fillCircle(at: p, radius: 16, color: red.opacity(theme.isDark ? 0.16 : 0.09))
            ctx.fillCircle(at: p, radius: 9.5, color: red.opacity(theme.isDark ? 0.26 : 0.16))
            var ch = Path()
            ch.addCrosshair(at: p, inner: 5.5, outer: 15, in: CGRect(x: -1000, y: -1000, width: 4000, height: 4000))
            ctx.stroke(ch, with: .color(red.opacity(0.45)), lineWidth: 0.65)
            ctx.strokeReticle(at: p, radius: 12, arm: 4.0, color: red.opacity(isFaultTarget ? 0.44 : 0.30), lineWidth: 0.8)
            ctx.strokeReticle(at: p, radius: 7.5, arm: 3.2, color: red, lineWidth: 1.05)
            ctx.fillDiamond(at: p, radius: 3.6, color: red)
        case .working:
            let workTint = node.source != .antigravity ? replayHarnessAccent(for: node.source, theme: theme) : theme.accent
            drawBeacon(workTint, haloR: 10, retR: 7, arm: 2.8, retA: 0.65, coreR: 3.0, diamond: false)
        case .waiting: drawBeacon(theme.signalAmber, haloR: 10, retR: 7, arm: 2.8, retA: 0.85, coreR: 3.2, diamond: true)
        case .verify:  drawBeacon(verifyCol, haloR: 8, retR: 6.5, arm: 2.6, retA: 0.75, coreR: 2.6, diamond: false)
        case .done:
            ctx.strokeCircle(at: p, radius: 4.8, color: theme.signalGreen.opacity(0.65), lineWidth: 0.8)
            ctx.fillCircle(at: p, radius: 2.2, color: theme.signalGreen)
        case .idle:
            let m = theme.inkMuted.opacity(theme.isDark ? 0.70 : 0.62)
            var cr = Path()
            cr.addCross(at: p, arm: 3.0)
            ctx.stroke(cr, with: .color(m), lineWidth: 0.85)
            ctx.strokeCircle(at: p, radius: 2.1, color: m, lineWidth: 0.65)
        }
    }

    private func linkStyle(for s: ReplayTrackLiveState, active: Color) -> (Color, CGFloat) {
        switch s {
        case .retrying: return (theme.signalRed.opacity(0.88), 1.2)
        case .working:  return (active.opacity(0.80), 1.05)
        case .waiting:  return (theme.signalAmber.opacity(0.68), 0.95)
        case .verify:   return (verifyCol.opacity(0.78), 1.0)
        case .done:     return (verifyCol.opacity(theme.isDark ? 0.36 : 0.32), 0.75)
        case .idle:     return (theme.hairlineStrong.opacity(theme.isDark ? 0.34 : 0.28), 0.7)
        }
    }

    private func stateInfo(_ s: ReplayTrackLiveState) -> (color: Color, prio: Int, tag: String) {
        replayStateInfo(s, theme: theme, loc: loc)
    }

    // MARK: Middle Precision Time Scrubber Rail

    private func scrubberSection(tl: ReplayTimeline, progress: Double, currentSec: Double, scrub: ReplayScrubIndex) -> some View {
        let speedHelp: String = tl.totalDurationSec > 0 ? String(
            format: loc("replaySpeedTooltipFmt"), playback.speed.label.replacingOccurrences(of: "x", with: "×"),
            formatSpeedMultiplier(ReplayLogic.effectiveRealTimeMultiplier(timelineDurationSec: tl.totalDurationSec, speed: playback.speed)),
            formatReplayDuration(max(1, ReplayLogic.effectivePlaybackDurationSec(timelineDurationSec: tl.totalDurationSec) / max(0.1, playback.speed.rawValue)))
        ) : loc("replaySpeedHelp")

        return HStack(spacing: 8) {
            HStack(spacing: 3) {
                ReplayControlBox(token: "replay-ctrl-prev", width: 22, height: 22, enabled: true, isActive: false, helpText: loc("replayPrevEventHelp"),
                                 onTap: { dispatchPlayback(.stepPrev(timeline: tl)) }) { _ in
                    HStack(spacing: 0.5) {
                        Rectangle().fill(theme.inkPrimary).frame(width: 1.2, height: 6.5)
                        monoText("◀", 6.8, weight: .semibold, color: theme.inkPrimary)
                    }
                }
                ReplayControlBox(token: "replay-ctrl-play", width: 24, height: 22, enabled: true, isActive: playback.isPlaying, helpText: loc("replayPlayPauseHelp"),
                                 onTap: { dispatchPlayback(.togglePlay(durationSec: tl.totalDurationSec, isActive: isPlaybackActive, reduceMotion: reduceMotion)) }) { _ in
                    monoText(playback.isPlaying ? "❚❚" : "▶", playback.isPlaying ? 7.5 : 8.5, weight: .bold, color: playback.isPlaying ? theme.accent : theme.inkPrimary)
                }
                ReplayControlBox(token: "replay-ctrl-next", width: 22, height: 22, enabled: true, isActive: false, helpText: loc("replayNextEventHelp"),
                                 onTap: { dispatchPlayback(.stepNext(timeline: tl)) }) { _ in
                    HStack(spacing: 0.5) {
                        monoText("▶", 6.8, weight: .semibold, color: theme.inkPrimary)
                        Rectangle().fill(theme.inkPrimary).frame(width: 1.2, height: 6.5)
                    }
                }
                ReplayControlBox(token: "replay-ctrl-speed", width: 32, height: 22, enabled: true, isActive: false, helpText: speedHelp,
                                 onTap: { dispatchPlayback(.cycleSpeed) }) { _ in
                    monoText(playback.speed.label.replacingOccurrences(of: "x", with: "×"), 7.5, weight: .semibold, color: theme.inkPrimary, tabular: true)
                }
            }
            .fixedSize()

            VStack(spacing: 2) {
                GeometryReader { geo in
                    ZStack {
                        scrubberCanvas(tl: tl, progress: theme.usesPilaReplay ? 0 : progress, waits: scrub.waits, retries: scrub.retries).allowsHitTesting(false)
                        if theme.usesPilaReplay {
                            ReplayReadout(channel: timerBox.cursor) { fraction in
                                let width = geo.size.width
                                let x = fraction * width
                                let y = geo.size.height - 9
                                ZStack {
                                    Rectangle().fill(theme.pila.inkPrimary)
                                        .frame(width: x, height: 2).position(x: x / 2, y: y)
                                    PilaGlowDot(color: theme.pila.glowIndigo, size: 14)
                                        .position(x: min(width - 3.5, max(3.5, x)), y: y)
                                }
                                .allowsHitTesting(false)
                            }
                        }
                        if !isStaticRender {
                            Color.clear.contentShape(Rectangle()).pointingCursor("replay-scrubber")
                                .onDisappear { dispatchPlayback(.endScrub(isActive: isPlaybackActive, reduceMotion: reduceMotion)) }
                                .gesture(DragGesture(minimumDistance: 0)
                                    .onChanged { v in
                                        guard geo.size.width > 1 else { return }
                                        dispatchPlayback(.beginScrub)
                                        dispatchPlayback(.scrub(progress: min(1, max(0, Double(v.location.x / geo.size.width))), index: scrub))
                                    }
                                    .onEnded { _ in dispatchPlayback(.endScrub(isActive: isPlaybackActive, reduceMotion: reduceMotion)) })
                        }
                    }
                }
                .frame(height: 30)
                HStack(spacing: 4) {
                    monoText("00:00", 7.5, color: theme.inkMuted, tabular: true)
                    Spacer(minLength: 4)
                    HStack(spacing: 4) {
                        if theme.usesPilaReplay {
                            ReplayReadout(channel: timerBox.clock) { seconds in
                                monoText("\(ReplayLogic.formatClock(seconds)) / \(ReplayLogic.formatClock(tl.totalDurationSec))",
                                         8, weight: .semibold, color: theme.pila.inkPrimary, tabular: true).lineLimit(1)
                            }
                        } else {
                            monoText("▲ \(ReplayLogic.formatClock(currentSec)) / \(ReplayLogic.formatClock(tl.totalDurationSec))",
                                     8, weight: .semibold, color: theme.accent, tabular: true).lineLimit(1)
                        }
                        if playback.isPlaying && !isStaticRender && playback.isSkippingIdle {
                            if theme.usesPilaReplay {
                                PilaOvalBadge(text: loc("replaySmartSkipPill"), tone: .cool).fixedSize()
                            } else {
                                DiamondTagBadge(text: loc("replaySmartSkipPill"), color: theme.signalAmber, fontSize: 6.4, showDiamond: false, tracking: 0.3).fixedSize()
                            }
                        }
                    }
                    Spacer(minLength: 4)
                    monoText(ReplayLogic.formatClock(tl.totalDurationSec), 7.5, color: theme.inkMuted, tabular: true)
                }
                .frame(height: 11)
            }
            // Time advances along the Canvas x axis even in mirrored chrome.
            .environment(\.layoutDirection, theme.usesPilaReplay ? .leftToRight : layoutDirection)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    private func scrubberCanvas(tl: ReplayTimeline, progress: Double, waits: [ReplaySegment], retries: [ReplaySegment]) -> some View {
        Canvas { ctx, sz in
            guard sz.width > 10, sz.height > 10 else { return }
            let cw = sz.width, total = max(1, tl.totalDurationSec), railY = sz.height - 9, railH: CGFloat = 4
            ctx.fillRect(CGRect(x: 0, y: railY - 2, width: cw, height: railH), color: theme.hairline.opacity(theme.isDark ? 0.90 : 0.78))
            var ticks = Path()
            for f in [0.0, 0.25, 0.5, 0.75, 1.0] as [CGFloat] {
                let tx = min(cw - 0.5, max(0.5, f * cw))
                ticks.addSegment(CGPoint(x: tx, y: railY + 3), CGPoint(x: tx, y: railY + 5))
            }
            ctx.stroke(ticks, with: .color(theme.hairlineStrong.opacity(0.65)), lineWidth: 0.7)
            func fillSpans(_ segs: [ReplaySegment], minW: CGFloat, color: Color) {
                for s in segs {
                    let x0 = CGFloat(s.startSec / total) * cw
                    ctx.fillRect(CGRect(x: x0, y: railY - 2, width: min(max(minW, CGFloat(s.endSec / total) * cw - x0), cw - x0), height: railH), color: color)
                }
            }
            let waitInk = theme.usesPilaReplay ? theme.pila.readableMetaInk : theme.signalAmber
            let retryInk = theme.usesPilaReplay ? theme.pila.inkPrimary : theme.signalRed
            fillSpans(waits, minW: 2.5, color: waitInk.opacity(theme.isDark ? 0.60 : 0.55))
            fillSpans(retries, minW: 3.0, color: retryInk.opacity(theme.isDark ? 0.72 : 0.62))
            func drawPin(_ seg: ReplaySegment?, tag: String, charW: CGFloat, color: Color, avoid: CGRect?) -> CGRect? {
                guard let seg else { return nil }
                let px = min(max(4, CGFloat(((seg.startSec + seg.endSec) * 0.5) / total) * cw), cw - 4)
                ctx.fillDiamond(at: CGPoint(x: px, y: railY - 8), radius: 2.2, color: color)
                let ew = CGFloat(tag.count) * charW + 4, tx = min(max(ew * 0.5 + 2, px), cw - ew * 0.5 - 2), rect = CGRect(x: tx - ew * 0.5, y: 0, width: ew, height: 9)
                if !(avoid?.intersects(rect.insetBy(dx: -3, dy: 0)) ?? false) { ctx.drawMono(tag, size: 6.5, weight: .semibold, color: color, at: CGPoint(x: tx, y: 4.2)) }
                return rect
            }
            let waitRect = drawPin(waits.max(by: { $0.durationSec < $1.durationSec }), tag: "\(loc("replayLegendWait")) \(formatWaitKPI(tl.humanWaitSec))", charW: 4.2, color: waitInk, avoid: nil)
            _ = drawPin(retries.max(by: { $0.estimatedCostUSD < $1.estimatedCostUSD }), tag: "\(loc("replayLegendRetry")) ×\(max(1, tl.totalRetryLoops))", charW: 4.4, color: retryInk, avoid: waitRect)
            let playX = min(max(0, CGFloat(progress) * cw), cw), cx = min(max(3.5, playX), cw - 3.5)
            if theme.usesPilaReplay { return }
            if playX > 0.5 { ctx.fillRect(CGRect(x: 0, y: railY - 1.25, width: playX, height: 2.5), color: theme.accent) }
            ctx.strokeLine(CGPoint(x: cx, y: railY - 4.2), CGPoint(x: cx, y: railY + 4), color: theme.accent, lineWidth: 1.5)
            ctx.fillTriangle(CGPoint(x: cx, y: railY + 3.2), CGPoint(x: cx - 3.3, y: railY + 7.6), CGPoint(x: cx + 3.3, y: railY + 7.6), color: theme.accent)
        }
    }

    // MARK: Forensics KPI Strip

    private func forensicsKPIStrip(tl: ReplayTimeline) -> some View {
        let hasWaste = tl.retryWasteUSD > 0.0001, hasWait = tl.humanWaitSec >= 0.5
        let thirdBox: (title: String, val: String, sub: String, alert: Color?, subCol: Color) = {
            if !hasWait, let a = tl.anatomy, a.hasTelemetry {
                if a.thinkingTokens > 0 {
                    let pct = min(100, max(0, Int((a.thinkingShare * 100.0).rounded())))
                    let tokLabel = formatTokensShort(a.thinkingTokens).uppercased()
                    let sub = a.ttftSec >= 0.1 ? "\(tokLabel) · TTFT \(formatPhaseSec(a.ttftSec))" : "\(tokLabel) THINK"
                    return ("THINK", "\(pct)%", sub, nil, theme.inkSecondary)
                }
                return ("TTFT", formatPhaseSec(a.ttftSec), "DEC \(formatPhaseSec(a.decodeSec)) · TOOL \(formatPhaseSec(a.toolSec))", nil, theme.inkSecondary)
            }
            return (loc("replayKpiHumanWait"), formatWaitKPI(tl.humanWaitSec),
                    hasWait ? String(format: loc("replayOfWallFmt"), tl.humanWaitPercent) : loc("replayNoWait"),
                    hasWait ? theme.signalAmber : nil, hasWait ? theme.signalAmber.opacity(0.88) : theme.inkMuted)
        }()
        let boxes: [(title: String, val: String, sub: String, alert: Color?, subCol: Color)] = [
            (loc("replayKpiTotalSpend"), formatCostTabular(tl.totalCostUSD), "\(formatTokensShort(tl.totalTokens).uppercased()) TOK", nil, theme.inkMuted),
            (loc("replayKpiRetryWaste"), formatCostTabular(tl.retryWasteUSD),
             hasWaste ? String(format: loc("replayOfTotalFmt"), tl.retryWastePercent) : loc("replayCleanRun"),
             hasWaste ? theme.signalRed : nil, hasWaste ? theme.signalRed.opacity(0.88) : theme.signalGreen),
            thirdBox,
        ]
        let row = DividedRow(items: boxes, dividerOpacity: theme.usesPilaReplay ? 0 : 1) { _, b in
            VStack(alignment: .leading, spacing: 3) {
                monoText(b.title, 7.2, weight: .medium, color: b.alert ?? theme.inkSecondary, tracking: 0.75).lineLimit(1)
                monoText(b.val, 16.5, weight: .medium, color: b.alert ?? theme.inkPrimary, tabular: true).lineLimit(1).minimumScaleFactor(0.82)
                monoText(b.sub, theme.usesPilaReplay ? 8 : 7.2, color: theme.usesPilaReplay ? b.alert ?? theme.inkMuted : b.subCol, tracking: 0.35, tabular: true).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 9)
            .background {
                if !theme.usesPilaReplay, let rule = b.alert {
                    rule.opacity(theme.isDark ? 0.08 : 0.055)
                        .overlay(alignment: .top) { Rectangle().fill(rule).frame(height: 1.5) }
                }
            }
        }
        return Group {
            if isStaticRender {
                row
            } else {
                row.help(tl.anatomy.flatMap { $0.hasTelemetry ? replayFormatAnatomyTooltip($0) : nil } ?? "")
            }
        }
    }
}

// MARK: - Isolated Replay Radar Hover Subviews

private struct ReplayRadarHeaderTrailing: View {
    let tl: ReplayTimeline
    let currentSec: Double
    let summaryTag: String
    let hasFault: Bool
    let faultCount: Int
    @ObservedObject var radarHover: ReplayRadarHoverModel

    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryPanelVisible) private var isPanelVisible
    @Environment(\.telemetryStaticRender) private var isStaticRender

    var body: some View {
        let hoveredNodeId = (isPanelVisible && !isStaticRender) ? radarHover.hoveredNodeId(for: tl.id) : nil
        let hoveredNodeTrack = hoveredNodeId.flatMap { hid in tl.tracks.first(where: { $0.id == hid }) }
        Group {
            if let ht = hoveredNodeTrack, let a = ht.anatomy, a.hasTelemetry {
                replayInlineAnatomyReadout(anatomy: a, span: replayActiveSegment(in: ht, at: currentSec), theme: theme)
            } else {
                HStack(spacing: 4) {
                    monoText(summaryTag, 7.5, color: theme.inkMuted, tabular: true)
                    monoText("·", 7.5, color: theme.inkMuted.opacity(0.55))
                    if hasFault {
                        let c = max(1, faultCount)
                        monoText(String(format: loc(c == 1 ? "replayFaultTagFmt" : "replayFaultsTagFmt"), c), 7.5, weight: .semibold, color: theme.signalRed, tabular: true)
                    } else { monoText(loc("replayNominalTag"), 7.5, weight: .medium, color: theme.inkSecondary) }
                }
                .fixedSize()
            }
        }
        .frame(height: 12)
    }
}

private struct ReplayRadarInteractiveLayer: View {
    let tl: ReplayTimeline
    let nodes: [ReplayRadarNode]
    let snapshot: ReplayPlayheadSnapshot
    let size: CGSize
    @ObservedObject var radarHover: ReplayRadarHoverModel
    let onSelectTrack: (String) -> Void

    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryPanelVisible) private var isPanelVisible
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled

    private var verifyCol: Color { theme.isMultiColorSpectrum ? theme.accentQuaternary : theme.accentSecondary }

    private func hitNode(at pt: CGPoint, in sz: CGSize) -> ReplayRadarNode? {
        guard sz.width > 10, sz.height > 10 else { return nil }
        var best: (node: ReplayRadarNode, dist: CGFloat)?
        for node in nodes {
            let d = hypot(pt.x - CGFloat(node.normX) * sz.width, pt.y - CGFloat(node.normY) * sz.height)
            if d < 18, best == nil || d < best!.dist { best = (node, d) }
        }
        return best?.node
    }

    var body: some View {
        let hoveredNodeId = (isPanelVisible && !isStaticRender) ? radarHover.hoveredNodeId(for: tl.id) : nil
        let hoveredNode = hoveredNodeId.flatMap { hid in nodes.first(where: { $0.id == hid }) }
        let hoveredNodeTrack = hoveredNodeId.flatMap { hid in tl.tracks.first(where: { $0.id == hid }) }

        ZStack {
            if let node = hoveredNode {
                let st = snapshot.trackStates[node.id] ?? .idle
                let isFaultTarget = (snapshot.activeFault?.trackId == node.id)
                Canvas { ctx, sz in
                    guard sz.width > 24, sz.height > 24 else { return }
                    let p = CGPoint(x: CGFloat(node.normX) * sz.width, y: CGFloat(node.normY) * sz.height)
                    if node.kind == .root {
                        if !isFaultTarget {
                            let tint = st == .idle ? theme.accent : replayStateInfo(st, theme: theme, loc: loc).color
                            ctx.strokeReticle(at: p, radius: 10, arm: 3.4, color: tint, lineWidth: 0.9)
                        }
                        return
                    }
                    switch st {
                    case .retrying: break
                    case .working:
                        let workTint = node.source != .antigravity ? replayHarnessAccent(for: node.source, theme: theme) : theme.accent
                        ctx.strokeReticle(at: p, radius: 9.5, arm: 2.9, color: workTint.opacity(0.95), lineWidth: 0.9)
                    case .waiting:  ctx.strokeReticle(at: p, radius: 9.5, arm: 2.9, color: theme.signalAmber.opacity(0.90), lineWidth: 0.9)
                    case .verify:   ctx.strokeReticle(at: p, radius: 9.0, arm: 2.7, color: verifyCol.opacity(0.85), lineWidth: 0.9)
                    case .done:     ctx.strokeReticle(at: p, radius: 8.0, arm: 2.6, color: theme.signalGreen, lineWidth: 0.85)
                    case .idle:     ctx.strokeReticle(at: p, radius: 7.5, arm: 2.5, color: theme.inkSecondary, lineWidth: 0.8)
                    }
                }
                .allowsHitTesting(false)
            }

            Color.clear.contentShape(Rectangle())
                .onContinuousHover(coordinateSpace: .local) { phase in
                    if case .active(let pt) = phase {
                        let hit = hitNode(at: pt, in: size)
                        if radarHover.updateHover(nodeId: hit?.id, scope: tl.id), hit != nil {
                            CraftEngine.shared.perform(.radarBeaconLock, enabled: hapticsEnabled && !isStaticRender)
                        }
                    } else {
                        radarHover.endHover()
                    }
                }
                .onTapGesture(coordinateSpace: .local) {
                    if let hit = hitNode(at: $0, in: size) { onSelectTrack(hit.id) }
                }
                .help(hoveredNodeTrack.map { replayFormatTrackTooltip(track: $0, span: replayActiveSegment(in: $0, at: snapshot.currentSec), loc: loc) }
                      ?? (tl.anatomy.flatMap { $0.hasTelemetry ? replayFormatAnatomyTooltip($0) : nil } ?? ""))
        }
        .onAppear { radarHover.syncScope(tl.id) }
        .onChange(of: tl.id) { radarHover.syncScope($0) }
        .onChange(of: nodes.map(\.id)) { ids in
            if let hid = radarHover.hoveredNodeId(for: tl.id), !ids.contains(hid) {
                radarHover.endHover()
            }
        }
        .onChange(of: isPanelVisible) { if !$0 { radarHover.endHover() } }
        .onDisappear { radarHover.endHover() }
    }
}

// MARK: - Isolated 04.2 Replay Waterfall Section

private struct ReplayWaterfallSection: View, Equatable {
    // Routes capture the same timer, timeline, activation gate and folding
    // binding for the lifetime of this deck. Hover publishes independently.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.indexID == rhs.indexID &&
        lhs.frame?.epoch == rhs.frame?.epoch && lhs.legacy == rhs.legacy &&
        lhs.gate == rhs.gate && lhs.isScrubbing == rhs.isScrubbing &&
        lhs.focusedTrackId == rhs.focusedTrackId && lhs.focusedDelegationRound == rhs.focusedDelegationRound &&
        lhs.episodeFoldingEnabled == rhs.episodeFoldingEnabled &&
        lhs.labelColW == rhs.labelColW && lhs.costColW == rhs.costColW
    }

    private let rowSpacing: CGFloat = 4
    @Namespace private var pilaViewport
    @Environment(\.layoutDirection) private var layoutDirection

    private struct PilaRowsSpanKey: PreferenceKey {
        struct Span: Equatable {
            let minX, width: CGFloat
            var maxX: CGFloat { minX + width }
        }

        static var defaultValue: Span? { nil }
        static func reduce(value: inout Span?, nextValue: () -> Span?) {
            value = nextValue() ?? value
        }
    }

    let index: ReplayTimelineIndex
    let indexID: ObjectIdentifier
    let cursor: ReplayValue<Double>
    let frame: ReplayTimelineIndex.Frame?
    let legacy: ReplayPlayheadSnapshot?
    let gate: ReplayPlaybackGate
    private var tl: ReplayTimeline { index.timeline }
    private var currentSec: Double { frame?.seconds ?? legacy?.currentSec ?? 0 }
    let isScrubbing: Bool
    var focusedTrackId: String? = nil
    var focusedDelegationRound: Int? = nil
    let episodeFoldingEnabled: Bool
    let onToggleEpisodes: () -> Void
    let labelColW: CGFloat
    let costColW: CGFloat
    @ObservedObject var waterfallHover: ReplayWaterfallHoverModel
    let onSeekToTrack: (String) -> Void
    let onSeekImmediate: (Double) -> Void

    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryPanelVisible) private var isPanelVisible
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled

    private var verifyCol: Color { theme.isMultiColorSpectrum ? theme.accentQuaternary : theme.accentSecondary }

    var body: some View {
        let total = max(0, tl.totalDurationSec)
        let activeHover = (isPanelVisible && !isStaticRender) ? waterfallHover.target : nil
        let effHoverTrack = activeHover?.trackId
        let canFoldEpisodes = index.canFoldEpisodes
        let isEpisodeMode = canFoldEpisodes && episodeFoldingEnabled
        let episodesByTrack: [String: [ReplayEpisode]] = isEpisodeMode ? index.episodesByTrack : [:]
        // A hovered row or an explicit focus (including static exports) owns
        // its gaps. Don't borrow another row's active segment in those gaps.
        let explicitID = theme.usesPilaReplay ? (effHoverTrack ?? focusedTrackId) : nil

        let inspected: (track: ReplayTrack, segment: ReplaySegment)? = {
            guard !isEpisodeMode else { return nil }
            if let hover = activeHover, hover.isOverBar, let track = index.trackById[hover.trackId] {
                return hover.segmentId.flatMap { sid in track.segments.first { $0.id == sid }.map { (track, $0) } }
            }
            if let frame {
                let preferred = effHoverTrack ?? focusedTrackId
                if let id = preferred, let track = index.trackById[id], let segment = frame.samples[id]?.inspected {
                    return (track, segment)
                }
                guard explicitID == nil, let id = frame.preferredTrack, let track = index.trackById[id],
                      let segment = frame.samples[id]?.inspected else { return nil }
                return (track, segment)
            }
            if let explicitID {
                guard index.trackById[explicitID] != nil else { return nil }
                return ReplayLogic.inspectedSegment(in: tl, currentSec: currentSec,
                                                     hoveredTrackId: explicitID, hoveredSec: currentSec)
            }
            let hover = effHoverTrack.flatMap { index.trackById[$0]?.id }
            return ReplayLogic.inspectedSegment(in: tl, currentSec: currentSec,
                                                 hoveredTrackId: hover ?? focusedTrackId, hoveredSec: nil)
        }()

        let inspectedEp: (track: ReplayTrack, episode: ReplayEpisode)? = {
            guard isEpisodeMode else { return nil }
            if let hover = activeHover, hover.isOverBar, let track = index.trackById[hover.trackId],
               let episodes = episodesByTrack[track.id] {
                return hover.episodeId.flatMap { eid in episodes.first { $0.id == eid }.map { (track, $0) } }
            }
            if let explicitID {
                guard let track = index.trackById[explicitID], let episodes = episodesByTrack[explicitID] else { return nil }
                return replayBestOverlappingEpisode(in: episodes, at: currentSec).map { (track, $0) }
            }
            let hover = effHoverTrack.flatMap { episodesByTrack[$0] == nil ? nil : $0 }
            return replayInspectedEpisode(in: tl, episodesByTrack: episodesByTrack, currentSec: currentSec,
                                          hoveredTrackId: hover ?? focusedTrackId, hoveredSec: nil)
        }()

        let hit = inspected?.track ?? inspectedEp?.track
        let inspectedTrack: ReplayTrack? = {
            guard theme.usesPilaReplay else { return hit ?? effHoverTrack.flatMap { index.trackById[$0] } }
            let id = PilaReplayInspection.trackID(hover: effHoverTrack, focus: focusedTrackId, fallback: hit?.id)
            return id.flatMap { index.trackById[$0] }
        }()
        let inspectedSpan: ReplaySegment? = {
            if let seg = inspected?.segment { return seg }
            guard let track = inspectedTrack else { return nil }
            if let hov = activeHover, hov.trackId == track.id, hov.isOverBar {
                return hov.spanId.flatMap { sid in track.segments.first(where: { $0.id == sid }) }
            }
            if let frame { return frame.samples[track.id]?.span }
            return replayActiveSegment(in: track, at: currentSec)
        }()
        let allowAggregate = isScrubbing && (!theme.usesPilaReplay || (explicitID == nil && inspectedTrack == nil))
        let inspectedAnatomy = inspectedTrack?.anatomy ?? (allowAggregate ? tl.anatomy : nil)
        let showInlineAnatomy = !isStaticRender && (effHoverTrack != nil || isScrubbing)
            && ((inspectedAnatomy?.hasTelemetry == true)
                || (inspectedSpan.map { $0.ttftSec > 0 || $0.decodeSec > 0 || $0.thinkingTokens > 0 || $0.toolName != nil || $0.isError } ?? false))

        let rows = VStack(spacing: rowSpacing) {
            ForEach(tl.tracks, id: \.id) { track in
                waterfallRow(
                    track: track,
                    liveState: frame?.samples[track.id]?.state ?? legacy?.trackStates[track.id] ?? .idle,
                    currentSec: currentSec,
                    activeHover: activeHover,
                    highlightedSegmentId: (inspected?.track.id == track.id) ? inspected?.segment.id : nil,
                    episodes: isEpisodeMode ? episodesByTrack[track.id] : nil,
                    highlightedEpisodeId: (inspectedEp?.track.id == track.id) ? inspectedEp?.episode.id : nil,
                    isEpisodeMode: isEpisodeMode
                )
            }
        }
        .background {
            if theme.usesPilaReplay {
                ZStack {
                    VStack(spacing: rowSpacing) {
                        ForEach(tl.tracks) { track in
                            let selected = focusedTrackId == track.id || effHoverTrack == track.id
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(selected ? theme.pila.cardElevated : .clear)
                                .padding(.horizontal, -6)
                        }
                    }
                    if !index.crossTrackConnectors.isEmpty { pilaConnectors }
                    if tl.tracks.count > 1 { pilaCursor(.gaps) } else { pilaCursor(.row) }
                }
                .allowsHitTesting(false)
            }
        }
        .overlay { if !theme.usesPilaReplay { waterfallCursor } }

        let viewport = Group {
            if tl.tracks.count > 5 && !isStaticRender {
                ScrollView(.vertical, showsIndicators: true) {
                    rows.background {
                        if theme.usesPilaReplay {
                            GeometryReader { geometry in
                                let frame = geometry.frame(in: .named(pilaViewport))
                                Color.clear.preference(key: PilaRowsSpanKey.self,
                                                       value: .init(minX: frame.minX, width: frame.width))
                            }
                        }
                    }
                }
                .frame(maxHeight: 116)
            } else {
                rows
            }
        }

        VStack(alignment: .leading, spacing: 6) {
            switch theme.visualMode {
            case .pila:
                let selecting = explicitID != nil || isScrubbing
                let ruler = selecting ? inspectedTrack.flatMap { index.pilaRulers[$0.id] } : nil
                HStack(spacing: 6) {
                    monoText(loc("replayWaterfallTitle"), 8.5, weight: .medium, color: theme.pila.readableMetaInk,
                             tracking: ruler != nil && canFoldEpisodes ? 0.25 : 0.8)
                        .lineLimit(1).minimumScaleFactor(0.94)
                    Spacer(minLength: 4)
                    if let ruler {
                        PilaReplayRecorded(total: ruler.recordedTotalSec, thinkingShare: inspectedTrack?.anatomy?.thinkingShare,
                                           theme: theme, loc: loc).equatable()
                    }
                    if canFoldEpisodes {
                        ReplayEpisodeFoldToggleChip(isEpisodeMode: isEpisodeMode, onToggle: toggleEpisodes)
                    }
                }
                Group {
                    if let ruler {
                        PilaReplayPhaseRuler(layout: ruler, theme: theme, loc: loc).equatable()
                    } else if showInlineAnatomy, inspectedTrack?.isSyntheticManifestOnly != true,
                              let text = pilaAnatomyText(inspectedAnatomy, span: inspectedSpan, loc: loc) {
                        monoText(text, 8, color: theme.pila.inkSecondary, tabular: true).lineLimit(1)
                    } else {
                        pilaLegend(episodes: isEpisodeMode)
                    }
                }
                // Keep row hit targets stationary as hover swaps the legend for a ruler.
                .frame(height: !isStaticRender && !index.pilaRulers.isEmpty ? PilaReplayPhaseRuler.height : nil)
            case .classic, .instrument:
                PlateHeaderRow(index: "04.2", title: loc("replayWaterfallTitle")) {
                    HStack(spacing: 6) {
                        if showInlineAnatomy {
                            replayInlineAnatomyReadout(anatomy: inspectedAnatomy, span: inspectedSpan, theme: theme)
                        } else if isEpisodeMode {
                            HStack(spacing: 5) {
                                ForEach([(loc("replayEpisodeExplore"), theme.accentSecondary, StrataPattern.solid),
                                         (loc("replayEpisodeImplement"), theme.accent, .solid),
                                         (loc("replayEpisodeVerifyFix"), verifyCol, .solid),
                                         (loc("replayEpisodeWait"), theme.signalAmber, .diagonalHatch)], id: \.0) { lbl, col, pat in
                                    HStack(spacing: 2.5) {
                                        StrataSwatch(color: col, pattern: pat, size: 6.0).overlay(Rectangle().stroke(col.opacity(pat == .diagonalHatch ? 0.8 : 0), lineWidth: 0.5))
                                        monoText(lbl, 6.5, color: theme.inkMuted, tracking: 0.3)
                                    }
                                }
                            }
                            .fixedSize()
                        } else {
                            HStack(spacing: canFoldEpisodes ? 5 : 6) {
                                ForEach([(loc("replayLegendWork"), theme.accent, StrataPattern.solid), (loc("replayLegendWait"), theme.signalAmber, .diagonalHatch),
                                         (loc("replayLegendRetry"), theme.signalRed, .diagonalHatch), (loc("replayLegendVerify"), verifyCol, .solid)], id: \.0) { lbl, col, pat in
                                    HStack(spacing: 2.5) {
                                        StrataSwatch(color: col, pattern: pat, size: 6.2).overlay(Rectangle().stroke(col.opacity(pat == .diagonalHatch ? 0.8 : 0), lineWidth: 0.5))
                                        monoText(lbl, 6.6, color: theme.inkMuted, tracking: 0.3)
                                    }
                                }
                            }
                            .fixedSize()
                        }
                        if canFoldEpisodes {
                            ReplayEpisodeFoldToggleChip(isEpisodeMode: isEpisodeMode, onToggle: toggleEpisodes)
                        }
                    }
                }
                .frame(height: canFoldEpisodes ? 14 : 12)
            }
            if theme.usesPilaReplay {
                // Legacy scrollers reserve horizontal space. Only the overlay consumes
                // the rows' span, so it cannot resize the viewport or feed back into layout.
                viewport
                    .padding(.top, 5)
                    .overlayPreferenceValue(PilaRowsSpanKey.self) { span in
                        GeometryReader { viewport in
                            // The span is measured from the left, but leading mirrors in RTL.
                            let leading = span.map {
                                layoutDirection == .rightToLeft ? max(0, viewport.size.width - $0.maxX) : $0.minX
                            } ?? 0
                            pilaCursor(.cap)
                                .frame(width: span?.width, height: 5)
                                .padding(.leading, leading)
                        }
                    }
                    .coordinateSpace(name: pilaViewport)
            } else {
                viewport
            }
            HStack(spacing: 6) {
                Spacer().frame(width: labelColW)
                HStack(spacing: 0) {
                    ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { frac in
                        if frac > 0 { Spacer(minLength: 2) }
                        monoText(frac == 0 ? "00:00" : ReplayLogic.formatClock(total * frac), 7, color: theme.inkMuted, tabular: true)
                    }
                }
                .environment(\.layoutDirection, theme.usesPilaReplay ? .leftToRight : layoutDirection)
                Spacer().frame(width: costColW)
            }
            if isEpisodeMode {
                episodeDigestSlot(inspected: inspectedEp)
            } else {
                stepDigestSlot(inspected: inspected)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }

    // Match the row HStack exactly. The same leading/trailing columns mirror
    // in RTL, and the plot inherits the actual scrolled content width.
    private var pilaConnectors: some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: labelColW)
            Canvas { context, size in
                guard tl.totalDurationSec > 0, size.width > 0, !tl.tracks.isEmpty else { return }
                let pitch = (size.height + rowSpacing) / CGFloat(tl.tracks.count)
                for marker in index.crossTrackConnectors {
                    let ink = marker.isCrossSource ? theme.pila.signalTextBlue : theme.pila.inkSecondary
                    let x = CoreKit.clamp01(marker.timestampSec / tl.totalDurationSec) * size.width
                    let direction: CGFloat = marker.toIndex > marker.fromIndex ? 1 : -1
                    let inset = max(0, (pitch - rowSpacing) / 2 - 1)
                    let start = CGFloat(marker.fromIndex) * pitch + inset + 1 + direction * inset
                    let end = CGFloat(marker.toIndex) * pitch + inset + 1 - direction * inset
                    context.strokeLine(CGPoint(x: x, y: start), CGPoint(x: x, y: end),
                                       color: ink.opacity(0.48), lineWidth: 0.8)
                    for y in [start, end] {
                        context.fill(Path(ellipseIn: CGRect(x: x - 1.6, y: y - 1.6, width: 3.2, height: 3.2)),
                                     with: .color(ink))
                    }
                }
            }
            Color.clear.frame(width: costColW)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private enum PilaCursorPart { case cap, row, gaps }

    // One observer for the stationary cap, one for the entire scrolling
    // stem. Draw the row and gap portions as a single continuous stroke.
    private func pilaCursor(_ part: PilaCursorPart) -> some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: labelColW)
            ReplayReadout(channel: cursor) { progress in
                Canvas { ctx, size in
                    guard size.width > 4, size.height > 0 else { return }
                    let x = min(max(1, CGFloat(progress) * size.width), size.width - 1)
                    let ink = theme.pila.inkPrimary
                    switch part {
                    case .cap:
                        ctx.fillTriangle(CGPoint(x: x - 3, y: 0), CGPoint(x: x + 3, y: 0),
                                         CGPoint(x: x, y: size.height), color: ink)
                    case .row, .gaps:
                        ctx.strokeLine(CGPoint(x: x, y: 0), CGPoint(x: x, y: size.height), color: ink, lineWidth: 1.25)
                    }
                }
            }
            Color.clear.frame(width: costColW)
        }
        .allowsHitTesting(false)
    }


    private var waterfallCursor: some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: labelColW)
            Canvas { ctx, sz in
                guard sz.width > 4, sz.height > 4 else { return }
                let px = min(max(1, CGFloat(legacy?.progress ?? 0) * sz.width), sz.width - 1)
                let ink = theme.accent
                ctx.strokeLine(CGPoint(x: px, y: 1), CGPoint(x: px, y: sz.height - 1), color: ink, lineWidth: 1.25)
                ctx.fillTriangle(CGPoint(x: px - 2.6, y: 1), CGPoint(x: px + 2.6, y: 1), CGPoint(x: px, y: 4), color: ink)
            }
            Color.clear.frame(width: costColW)
        }
        .allowsHitTesting(false)
    }

    private func toggleEpisodes() {
        CraftEngine.shared.perform(.tabDetent, enabled: hapticsEnabled)
        waterfallHover.clear()
        onToggleEpisodes()
    }

    private func pilaLegend(episodes: Bool) -> some View {
        let entries: [(String, PilaReplayBand)] = episodes
            ? [("replayEpisodeExplore", .explore), ("replayEpisodeImplement", .work),
               ("replayEpisodeVerifyFix", .verify), ("replayEpisodeWait", .wait)]
            : [("replayLegendWork", .work), ("replayLegendWait", .wait),
               ("replayLegendRetry", .retry), ("replayLegendVerify", .verify)]
        return HStack(spacing: 12) {
            ForEach(entries, id: \.0) { key, band in
                HStack(spacing: 4) {
                    Canvas { context, size in
                        band.draw(in: &context, rect: CGRect(origin: .zero, size: size), tokens: theme.pila)
                    }
                    .frame(width: 12, height: 6)
                    monoText(loc(key), 8, color: theme.pila.readableMetaInk)
                }
            }
        }
        .lineLimit(1)
    }

    private func episodeKindStyle(_ ep: ReplayEpisode) -> (code: String, color: Color) {
        switch ep.kind {
        case .explore:   return (ep.kind.badgeLabel, theme.accentSecondary)
        case .implement: return (ep.kind.badgeLabel, theme.accent)
        case .verifyFix: return (ep.kind.badgeLabel, ep.errorCount > 0 ? theme.signalRed : verifyCol)
        case .gateWait:  return (ep.kind.badgeLabel, theme.signalAmber)
        }
    }

    private func episodeDigestSlot(inspected: (track: ReplayTrack, episode: ReplayEpisode)?) -> some View {
        let barColor: Color = inspected.map { episodeKindStyle($0.episode).color } ?? theme.hairlineStrong.opacity(0.65)
        return ZStack(alignment: .leading) {
            if let (track, ep) = inspected {
                let isManifestOnly = track.isSyntheticManifestOnly
                let isFocusedTarget = (focusedTrackId == track.id)
                let style = episodeKindStyle(ep)
                let isFault = ep.errorCount > 0
                let cue: (text: String, color: Color) = {
                    if isManifestOnly {
                        let dur = ep.durationSec > 0 ? " · \(formatReplayDuration(ep.durationSec))" : ""
                        return ("\(loc("replayManifestOnlyTag"))\(dur)", theme.inkMuted)
                    }
                    if isFault {
                        return ("ERR ×\(ep.errorCount) · \(ep.stepCount) ST", theme.signalRed)
                    }
                    if ep.estimatedCostUSD > 0.0001 {
                        return ("\(ep.stepCount) ST · \(formatCostTabular(ep.estimatedCostUSD))", theme.inkSecondary)
                    }
                    return ("\(ep.stepCount) ST · \(formatReplayDuration(ep.durationSec))", theme.inkMuted)
                }()
                let detail: (text: String, isFallback: Bool) = isManifestOnly
                    ? (text: ep.summaryLabel.isEmpty ? loc("replayManifestOnlyTag") : ep.summaryLabel, isFallback: false)
                    : formatEpisodeDigestLine(episode: ep, loc: loc)
                let detailColor: Color = isFault ? theme.signalRed
                    : (ep.kind == .gateWait ? theme.signalAmber
                       : (detail.isFallback ? theme.inkMuted : theme.inkSecondary))

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 5) {
                        if index.hasCrossHarnessTracks {
                            AgentSourceIcon(source: track.source, size: 11, color: theme.inkPrimary)
                                .equatable()
                        }
                        monoText(shortDisplayLabel(index.compactDisplayNameByTrackId[track.id] ?? track.name, maxLen: 15), 7.2, weight: .semibold, color: theme.inkPrimary)
                            .lineLimit(1).truncationMode(.tail)
                        if isFocusedTarget, let round = focusedDelegationRound {
                            monoText("R\(round)", 6.4, weight: .bold, color: theme.accent, tabular: true)
                                .padding(.horizontal, 3).padding(.vertical, 0.5)
                                .modifier(ReplayDigestTag(fill: theme.accent, edge: theme.accent, opacity: 0.50))
                                .fixedSize()
                        }
                        monoText("[\(ReplayLogic.formatClock(ep.startSec))–\(ReplayLogic.formatClock(ep.endSec))]", 6.8, color: theme.inkMuted, tabular: true)
                            .fixedSize()
                        monoText(isManifestOnly ? loc("replayManifestOnlyTag") : style.code, 5.9, weight: .bold, color: isManifestOnly ? theme.inkSecondary : style.color, tracking: 0.35)
                            .padding(.horizontal, 3.5).padding(.vertical, 1)
                            .modifier(ReplayDigestTag(fill: isManifestOnly ? theme.inkMuted : style.color,
                                                      edge: isManifestOnly ? theme.hairlineStrong : style.color))
                            .fixedSize()
                        Spacer(minLength: 4)
                        monoText(cue.text, 6.7, weight: isFault ? .semibold : .medium, color: cue.color, tabular: true)
                            .lineLimit(1).truncationMode(.tail)
                    }
                    monoText(detail.text, 7.1, weight: isFault ? .medium : .regular, color: detailColor, tabular: true)
                        .lineLimit(1).truncationMode(.tail)
                }
            } else {
                monoText(loc("replayEpisodeIdleHint"), 6.9, color: theme.inkMuted, tracking: 0.35)
                    .lineLimit(1).truncationMode(.tail)
            }
        }
        .padding(.leading, 9).padding(.trailing, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(ReplayDigestSurface(barColor: barColor))
    }

    private func segmentKindStyle(_ kind: ReplaySegmentKind) -> (code: String, color: Color) {
        switch kind {
        case .retryLoop: return ("RETRY", theme.signalRed)
        case .humanWait: return ("WAIT", theme.signalAmber)
        case .verify:    return ("VERIFY", verifyCol)
        case .work:      return ("WORK", theme.accent)
        }
    }

    private func stepDigestSlot(inspected: (track: ReplayTrack, segment: ReplaySegment)?) -> some View {
        let barColor: Color = inspected.map { segmentKindStyle($0.segment.kind).color } ?? theme.hairlineStrong.opacity(0.65)
        return ZStack(alignment: .leading) {
            if let (track, seg) = inspected {
                let isManifestOnly = seg.isSyntheticManifestOnly || track.isSyntheticManifestOnly
                let isFocusedTarget = (focusedTrackId == track.id)
                let kindStyle = segmentKindStyle(seg.kind)
                let isFault = seg.kind == .retryLoop || seg.isError || seg.errorCount > 0
                let cue: (text: String, color: Color) = {
                    if isManifestOnly {
                        let dur = seg.durationSec > 0 ? formatReplayDuration(seg.durationSec) : "—"
                        return (isFault ? "ERR · \(dur)" : dur, isFault ? theme.signalRed : theme.inkMuted)
                    }
                    if isFault {
                        let cat = seg.digest?.errorCategory ?? "STEP_ERROR"
                        let txt = seg.errorCount > 1 ? "\(cat) ×\(seg.errorCount)" : cat
                        return (txt, theme.signalRed)
                    }
                    if let gate = seg.digest?.gateToolName {
                        return ("GATE · \(shortDisplayLabel(gate, maxLen: 14))", theme.signalAmber)
                    }
                    if let totalCalls = seg.digest?.totalToolCalls, totalCalls > 0 {
                        return ("\(totalCalls)× · \(formatReplayDuration(seg.durationSec))", theme.inkSecondary)
                    }
                    if seg.stepCount > 0 {
                        return ("\(seg.stepCount) ST · \(formatReplayDuration(seg.durationSec))", theme.inkMuted)
                    }
                    return (formatReplayDuration(seg.durationSec), theme.inkMuted)
                }()
                let detail: (text: String, isFallback: Bool) = isManifestOnly
                    ? (seg.label.flatMap({ $0.isEmpty ? nil : $0 }) ?? loc("replayManifestOnlyTag"), seg.label?.isEmpty != false)
                    : formatSegmentDigestLine(segment: seg, loc: loc)
                let detailColor: Color = seg.kind == .retryLoop ? theme.signalRed
                    : (seg.kind == .humanWait ? theme.signalAmber
                       : (detail.isFallback ? theme.inkMuted : theme.inkSecondary))

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 5) {
                        if index.hasCrossHarnessTracks {
                            AgentSourceIcon(source: track.source, size: 11, color: theme.inkPrimary)
                                .equatable()
                        }
                        monoText(shortDisplayLabel(index.compactDisplayNameByTrackId[track.id] ?? track.name, maxLen: 16), 7.2, weight: .semibold, color: theme.inkPrimary)
                            .lineLimit(1).truncationMode(.tail)
                        if isFocusedTarget, let round = focusedDelegationRound {
                            monoText("R\(round)", 6.4, weight: .bold, color: theme.accent, tabular: true)
                                .padding(.horizontal, 3).padding(.vertical, 0.5)
                                .modifier(ReplayDigestTag(fill: theme.accent, edge: theme.accent, opacity: 0.50))
                                .fixedSize()
                        }
                        monoText("[\(ReplayLogic.formatClock(seg.startSec))–\(ReplayLogic.formatClock(seg.endSec))]", 6.8, color: theme.inkMuted, tabular: true)
                            .fixedSize()
                        monoText(isManifestOnly ? loc("replayManifestOnlyTag") : kindStyle.code, 5.9, weight: .bold, color: isManifestOnly ? theme.inkSecondary : kindStyle.color, tracking: 0.35)
                            .padding(.horizontal, 3.5).padding(.vertical, 1)
                            .modifier(ReplayDigestTag(fill: isManifestOnly ? theme.inkMuted : kindStyle.color,
                                                      edge: isManifestOnly ? theme.hairlineStrong : kindStyle.color))
                            .fixedSize()
                        Spacer(minLength: 4)
                        monoText(cue.text, 6.7, weight: isFault ? .semibold : .medium, color: cue.color, tabular: true)
                            .lineLimit(1).truncationMode(.tail)
                    }
                    monoText(detail.text, 7.1, weight: isFault ? .medium : .regular, color: detailColor, tabular: true)
                        .lineLimit(1).truncationMode(.tail)
                }
            } else {
                monoText(loc("replayDigestIdleHint"), 6.9, color: theme.inkMuted, tracking: 0.35)
                    .lineLimit(1).truncationMode(.tail)
            }
        }
        .padding(.leading, 9).padding(.trailing, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(ReplayDigestSurface(barColor: barColor))
    }

    private func waterfallRow(
        track: ReplayTrack,
        liveState: ReplayTrackLiveState,
        currentSec: Double,
        activeHover: ReplayWaterfallHoverTarget?,
        highlightedSegmentId: String?,
        episodes: [ReplayEpisode]? = nil,
        highlightedEpisodeId: String? = nil,
        isEpisodeMode: Bool
    ) -> some View {
        let isCross = index.hasCrossHarnessTracks
        let isFocusedTarget = (focusedTrackId == track.id)
        let trackAccent = track.source != .antigravity ? replayHarnessAccent(for: track.source, theme: theme) : theme.accent
        let hasWaste = track.retryWasteUSD > 0.0001 || track.retryCount > 0, hov = (activeHover?.trackId == track.id)
        let dotCol: Color = (liveState == .retrying || hasWaste) ? theme.signalRed
            : (liveState == .done
               ? (index.metadata[track.id]?.hasWaitSegment == true ? theme.signalAmber : (index.metadata[track.id]?.hasVerifySegment == true ? verifyCol : trackAccent))
               : (liveState == .idle ? theme.inkMuted.opacity(0.65) : (liveState == .working ? trackAccent : replayStateInfo(liveState, theme: theme, loc: loc).color)))
        let tooltipSpan: ReplaySegment? = {
            if hov, activeHover?.isOverBar == true {
                return activeHover?.spanId.flatMap { sid in track.segments.first(where: { $0.id == sid }) }
            }
            if let frame { return frame.samples[track.id]?.span }
            return replayActiveSegment(in: track, at: currentSec)
        }()

        // Exact 76pt track label column: 4.5pt dot + 3.5pt gap + 12pt icon + 3.5pt gap + 52.5pt text (never invades 42pt cost column).
        let pilaDot: Color = {
            switch liveState {
            case .idle: return theme.pila.decorativeInk
            case .working, .verify: return theme.pila.signalTextBlue
            case .retrying: return theme.pila.signalTextRed
            case .waiting: return theme.pila.signalTextAmber
            case .done: return theme.pila.inkSecondary
            }
        }()
        let labelView = HStack(spacing: isCross ? 3.5 : 5) {
            Circle().fill(theme.usesPilaReplay ? pilaDot : dotCol).frame(width: 4.5, height: 4.5)
            if isCross {
                AgentSourceIcon(source: track.source, size: 12, color: (isFocusedTarget || hov) ? theme.inkPrimary : theme.inkSecondary)
                    .equatable()
                    .frame(width: 12, height: 12)
            }
            monoText(index.compactDisplayNameByTrackId[track.id] ?? track.name, 8.5, weight: (liveState == .retrying || hov || isFocusedTarget) ? .semibold : .regular,
                     color: isFocusedTarget ? theme.accent : (liveState == .retrying ? theme.inkPrimary : theme.inkPrimary.opacity(0.90))).lineLimit(1).truncationMode(.tail)
        }
        .frame(width: labelColW, alignment: .leading)

        // P1-4: Synthetic manifest-only tracks have unknown cost — display "—" instead of fake "$0.00".
        let costLabel = track.hasMeasuredTelemetry ? formatCostTabular(track.estimatedCostUSD) : "—"
        let costColor: Color = track.hasMeasuredTelemetry
            ? (hasWaste ? theme.signalRed : theme.inkPrimary.opacity(0.88))
            : theme.inkMuted
        let costView = monoText(costLabel, 8.5, weight: hasWaste ? .semibold : .regular, color: costColor, tabular: true)
            .padding(.trailing, theme.usesPilaReplay ? 3 : 0)
            .frame(width: costColW, alignment: .trailing)

        let rowVisual = HStack(spacing: 6) {
            if isStaticRender {
                labelView
            } else {
                labelView.contentShape(Rectangle()).onTapGesture { onSeekToTrack(track.id) }
            }
            GeometryReader { geo in
                let bar = ReplayWaterfallTrackBarCanvas(
                    track: track,
                    totalDurationSec: theme.usesPilaReplay && tl.totalDurationSec > 0 ? tl.totalDurationSec : max(1, tl.totalDurationSec),
                    highlightedSegmentId: highlightedSegmentId,
                    episodes: episodes,
                    highlightedEpisodeId: highlightedEpisodeId,
                    theme: theme,
                    loc: loc
                ).equatable()
                if isStaticRender {
                    bar
                } else {
                    bar.contentShape(Rectangle())
                        .onContinuousHover(coordinateSpace: .local) { phase in
                            switch phase {
                            case .active(let pt):
                                let sec: Double = (geo.size.width > 1 && tl.totalDurationSec > 0)
                                    ? min(1.0, max(0.0, Double(pt.x / geo.size.width))) * tl.totalDurationSec
                                    : 0
                                waterfallHover.setBarHover(trackId: track.id, seconds: sec, index: index,
                                                           episodeMode: isEpisodeMode)
                            case .ended:
                                waterfallHover.endBarHover(trackId: track.id)
                            }
                        }
                        .onTapGesture(coordinateSpace: .local) { pt in
                            guard geo.size.width > 1 else { return }
                            let frac = min(1, max(0, Double(pt.x / geo.size.width)))
                            if let eps = episodes, tl.totalDurationSec > 0,
                               let hitEp = replayBestOverlappingEpisode(in: eps, at: frac * tl.totalDurationSec) {
                                onSeekImmediate(min(1, max(0, hitEp.startSec / tl.totalDurationSec)))
                            } else {
                                onSeekImmediate(frac)
                            }
                        }
                }
            }
            .frame(height: 17)
            if isStaticRender {
                costView
            } else {
                costView.contentShape(Rectangle()).onTapGesture { onSeekToTrack(track.id) }
            }
        }
        .padding(.vertical, 1)
        .background {
            switch theme.visualMode {
            case .pila:
                EmptyView()
            case .classic, .instrument:
                if isFocusedTarget {
                    theme.accent.opacity(theme.isDark ? 0.14 : 0.09)
                        .overlay(alignment: .leading) { Rectangle().fill(theme.accent).frame(width: 1.5).allowsHitTesting(false) }
                } else if hov {
                    theme.surfaceRaised.opacity(theme.isDark ? 0.25 : 0.45)
                }
            }
        }

        return Group {
            if isStaticRender {
                rowVisual
            } else {
                rowVisual
                    .help(replayFormatTrackTooltip(track: track, span: tooltipSpan, loc: loc))
                    .pointingCursor("replay-track-\(track.id)") { isOver in
                        waterfallHover.setRowHover(trackId: track.id, inside: isOver)
                    }
            }
        }
    }
}

// MARK: - Pila selected-track phase ruler

private extension PilaReplayPhaseRulerLayout.Kind {
    var labelKey: String {
        switch self {
        case .ttft: "pilaPhaseTTFT"
        case .decode: "pilaPhaseDecode"
        case .tool: "pilaPhaseTool"
        case .gateWait: "pilaPhaseGate"
        }
    }

    func ink(_ tokens: PilaSurfaceTokens) -> Color {
        switch self {
        case .ttft: Color(rgb: tokens.isDark ? 0x8E939E : 0x6A6C70)
        case .decode: tokens.ceramicCobalt
        case .tool: tokens.ceramicIndigo
        case .gateWait: tokens.signalTextRed
        }
    }
}

private func pilaPhaseDuration(_ seconds: Double) -> String {
    if seconds < 0.001 { return "<1ms" }
    if seconds < 0.1 { return String(format: "%.0fms", seconds * 1000) }
    if seconds >= 10_000 { return String(format: "%.3gh", seconds / 3600) }
    return String(format: "%.1fs", seconds)
}

private func pilaThinkingLabel(_ share: Double?) -> String? {
    guard let share, share > 0 else { return nil }
    return share < 0.01 ? "THK <1%" : String(format: "THK %.0f%%", 100 * share)
}

private struct PilaReplayRecorded: View, Equatable {
    let total: Double
    let thinkingShare: Double?
    let theme: AGYTheme
    let loc: Localizer

    var body: some View {
        HStack(spacing: 10) {
            if let label = pilaThinkingLabel(thinkingShare) {
                monoText(label, 8, color: theme.pila.readableMetaInk, tabular: true)
            }
            monoText(String(format: loc("pilaReplayRecordedFmt"), pilaPhaseDuration(total)),
                     8, weight: .medium, color: theme.pila.readableMetaInk, tabular: true)
        }
        .fixedSize()
    }
}

private struct PilaReplayPhaseRuler: View, Equatable {
    static let height: CGFloat = 35
    let layout: PilaReplayPhaseRulerLayout
    let theme: AGYTheme
    let loc: Localizer

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.layout.digest == rhs.layout.digest && lhs.theme.cacheKey == rhs.theme.cacheKey && lhs.loc == rhs.loc
    }

    private var explanation: String {
        let exclusion = switch loc.language {
        case .en: "Shares of recorded time exclude unrecorded and idle gaps."
        case .zhHans: "占比按记录累计时长计算，未记录时段和空闲间隔不计入。"
        case .zhHant: "佔比按記錄累計時間計算，未記錄時段和閒置間隔不計入。"
        case .ja: "割合は記録時間に対するものです。未記録の時間とアイドル時間は含みません。"
        }
        func precise(_ seconds: Double) -> String { String(format: "%.15gs", seconds) }
        let total = String(format: loc("pilaReplayRecordedFmt"), precise(layout.recordedTotalSec))
        let phases = layout.segments.map { segment in
            let percent = segment.share < 0.0001 ? "<0.01%" : String(format: "%.2f%%", segment.share * 100)
            return "\(loc(segment.kind.labelKey)) \(precise(segment.seconds)) (\(percent))"
        }
        return ([total] + phases + [exclusion]).joined(separator: "\n")
    }

    var body: some View {
        let tokens = theme.pila
        let description = explanation
        HStack(spacing: 10) {
            Canvas { context, size in
                let pitch = size.width / CGFloat(layout.tickBudget)
                for segment in layout.segments {
                    let ink = segment.kind.ink(tokens)
                    for offset in 0..<segment.tickCount {
                        let x = CGFloat(segment.firstTickIndex + offset) * pitch + 0.5
                        let tick = CGRect(x: x, y: 0, width: 1.5, height: 8)
                        context.fill(Path(roundedRect: tick, cornerRadius: 0.75), with: .color(ink))
                    }
                }
            }
            .frame(width: 84, height: 8)
            HStack(spacing: 4) {
                ForEach(layout.segments, id: \.kind) { segment in
                    VStack(alignment: .leading, spacing: 0) {
                        monoText(loc(segment.kind.labelKey), 8, color: tokens.inkSecondary)
                        monoText(pilaPhaseDuration(segment.seconds), 9.5, weight: .semibold,
                                 color: tokens.inkPrimary, tabular: true)
                    }
                    .padding(.leading, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(segment.kind.ink(tokens)).frame(width: 1.5, height: 21)
                    }
                }
            }
            .lineLimit(1)
        }
        .environment(\.layoutDirection, .leftToRight)
        .padding(.horizontal, 9)
        .frame(height: Self.height)
        .background(tokens.cardElevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(description)
        .help(description)
    }
}

// The legacy anatomy formatter always prints three durations, including
// absent ones. Keep the Pila fallback sparse even for token-only tracks.
private func pilaAnatomyText(_ anatomy: ReplayPhaseAnatomy?, span: ReplaySegment?, loc: Localizer) -> String? {
    var parts: [String] = []
    if span?.isError == true || (span?.errorCount ?? 0) > 0 || (anatomy?.errorStepCount ?? 0) > 0 {
        parts.append("ERR")
    }
    let measurements: [(PilaReplayPhaseRulerLayout.Kind, Double?)] = [
        (.ttft, anatomy?.ttftSec ?? span?.ttftSec), (.decode, anatomy?.decodeSec ?? span?.decodeSec),
        (.tool, anatomy?.toolSec), (.gateWait, anatomy?.gateWaitSec)
    ]
    for (kind, seconds) in measurements {
        if let seconds, seconds.isFinite, seconds > 0 {
            parts.append("\(loc(kind.labelKey)) \(pilaPhaseDuration(seconds))")
        }
    }
    if let label = pilaThinkingLabel(anatomy?.thinkingShare) {
        parts.append(label)
    } else if let span, span.thinkingTokens > 0 {
        parts.append("THK \(formatTokensShort(span.thinkingTokens).uppercased())")
    }
    if let tool = span?.toolName ?? anatomy?.dominantToolName { parts.append(shortDisplayLabel(tool, maxLen: 14)) }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
}

private struct ReplayDigestSurface: ViewModifier {
    let barColor: Color
    @Environment(\.agyTheme) private var theme

    func body(content: Content) -> some View {
        switch theme.visualMode {
        case .pila:
            content.frame(height: 44)
                .background(theme.pila.cardElevated, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        case .classic, .instrument:
            content.frame(height: 34)
                .background(theme.surface.opacity(theme.isDark ? 0.72 : 0.65))
                .overlay(Rectangle().stroke(theme.hairline.opacity(0.85), lineWidth: 0.65).allowsHitTesting(false))
                .overlay(alignment: .leading) {
                    Rectangle().fill(barColor).frame(width: 1.5).allowsHitTesting(false)
                }
        }
    }
}

private struct ReplayDigestTag: ViewModifier {
    let fill, edge: Color
    var opacity = 0.55
    @Environment(\.agyTheme) private var theme

    func body(content: Content) -> some View {
        switch theme.visualMode {
        case .pila: content.background(theme.pila.cardWarm, in: Capsule())
        case .classic, .instrument:
            content.background(fill.opacity(theme.isDark ? 0.16 : 0.10))
                .overlay(Rectangle().stroke(edge.opacity(opacity), lineWidth: 0.55))
        }
    }
}

private struct ReplayEpisodeFoldToggleChip: View {
    let isEpisodeMode: Bool
    let onToggle: () -> Void
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @State private var hovering = false

    var body: some View {
        let hov = !isStaticRender && hovering
        let visual = Group {
            switch theme.visualMode {
            case .pila:
                monoText(loc(isEpisodeMode ? "replayModeEpisodes" : "replayModeSteps"), 8.5, weight: .medium,
                         color: isEpisodeMode || hov ? theme.pila.inkPrimary : theme.pila.inkSecondary)
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(hov ? theme.pila.cardCool : theme.pila.cardElevated, in: Capsule())
                    .fixedSize()
            case .classic, .instrument:
                HStack(spacing: 3) {
                    Rectangle().fill(isEpisodeMode ? theme.accent : theme.inkMuted.opacity(0.55)).frame(width: 3.5, height: 3.5)
                    monoText(loc(isEpisodeMode ? "replayModeEpisodes" : "replayModeSteps"), 6.6, weight: .semibold,
                             color: isEpisodeMode ? theme.accent : (hov ? theme.inkPrimary : theme.inkSecondary), tracking: 0.45)
                }
                .padding(.horizontal, 5).frame(height: 14)
                .background(isEpisodeMode ? theme.accent.opacity(theme.isDark ? 0.18 : 0.11) : (hov ? theme.surfaceRaised.opacity(0.58) : theme.surface.opacity(0.55)))
                .overlay(Rectangle().stroke(isEpisodeMode ? theme.accent.opacity(0.65) : theme.hairlineStrong.opacity(0.78), lineWidth: 0.65))
                .fixedSize()
            }
        }

        if isStaticRender {
            visual
        } else {
            visual
                .contentShape(Rectangle())
                .help(loc("replayEpisodeToggleHelp"))
                .pointingCursor("replay-episode-toggle") { hovering = $0 }
                .onTapGesture(perform: onToggle)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(loc("replayEpisodeToggleHelp"))
                .accessibilityAddTraits(isEpisodeMode ? [.isButton, .isSelected] : .isButton)
        }
    }
}

private func replayStateInfo(_ s: ReplayTrackLiveState, theme: AGYTheme, loc: Localizer) -> (color: Color, prio: Int, tag: String) {
    let verifyCol = theme.isMultiColorSpectrum ? theme.accentQuaternary : theme.accentSecondary
    switch s {
    case .retrying: return (theme.signalRed, 0, loc("replayLegendRetry"))
    case .waiting:  return (theme.signalAmber, 1, loc("replayStatusWait"))
    case .working:  return (theme.accent, 2, loc("replayStatusActive"))
    case .verify:   return (verifyCol, 3, loc("replayStatusVerify"))
    case .done:     return (theme.signalGreen, 4, loc("replayStatusDone"))
    case .idle:     return (theme.inkMuted, 5, loc("replayStatusIdle"))
    }
}

private func replayEpisodePriority(_ ep: ReplayEpisode) -> Int {
    switch ep.kind {
    case .verifyFix: return ep.errorCount > 0 ? 5 : 3
    case .gateWait:  return 4
    case .implement: return 2
    case .explore:   return 1
    }
}

private func replayBestOverlappingEpisode(in episodes: [ReplayEpisode], at sec: Double) -> ReplayEpisode? {
    guard sec.isFinite else { return nil }
    var best: ReplayEpisode?
    var bestPrio = -1
    for ep in episodes where sec >= ep.startSec && sec <= ep.endSec {
        let p = replayEpisodePriority(ep)
        if p > bestPrio || (p == bestPrio && best.map({ ep.durationSec < $0.durationSec }) == true) {
            bestPrio = p
            best = ep
        }
    }
    return best
}

private func replayInspectedEpisode(
    in timeline: ReplayTimeline,
    episodesByTrack: [String: [ReplayEpisode]],
    currentSec: Double,
    hoveredTrackId: String?,
    hoveredSec: Double?
) -> (track: ReplayTrack, episode: ReplayEpisode)? {
    if let hid = hoveredTrackId, let track = timeline.tracks.first(where: { $0.id == hid }),
       let eps = episodesByTrack[track.id] {
        if let hSec = hoveredSec, hSec.isFinite {
            return replayBestOverlappingEpisode(in: eps, at: hSec).map { (track, $0) }
        }
        if currentSec.isFinite, let ep = replayBestOverlappingEpisode(in: eps, at: currentSec) {
            return (track, ep)
        }
    }
    guard currentSec.isFinite else { return nil }
    var chosen: (track: ReplayTrack, episode: ReplayEpisode)?
    var chosenPrio = -1
    for track in timeline.tracks {
        guard let eps = episodesByTrack[track.id], let ep = replayBestOverlappingEpisode(in: eps, at: currentSec) else { continue }
        let p = replayEpisodePriority(ep)
        if p > chosenPrio {
            chosenPrio = p
            chosen = (track, ep)
        }
    }
    return chosen
}

private func replayActiveSegment(in track: ReplayTrack, at sec: Double) -> ReplaySegment? {
    track.segments.first(where: { $0.kind != .humanWait && sec >= $0.startSec && sec <= $0.endSec })
        ?? track.segments.first(where: { sec >= $0.startSec && sec <= $0.endSec })
}

@ViewBuilder
private func replayInlineAnatomyReadout(anatomy: ReplayPhaseAnatomy?, span: ReplaySegment?, theme: AGYTheme) -> some View {
    let spanFault = (span?.isError == true) || ((span?.errorCount ?? 0) > 0)
    let hasErr = spanFault || ((anatomy?.errorStepCount ?? 0) > 0)
    let toolLabel = span?.toolName ?? anatomy?.dominantToolName
    let parts: [String] = {
        var out: [String] = []
        if let a = anatomy, a.hasTelemetry {
            out.append("TTFT \(formatPhaseSec(a.ttftSec)) · DEC \(formatPhaseSec(a.decodeSec)) · TOOL \(formatPhaseSec(a.toolSec))")
            if a.thinkingTokens > 0 {
                let pct = min(100, max(0, Int((a.thinkingShare * 100.0).rounded())))
                out.append("THINK \(pct)%")
            }
        } else if let s = span {
            if s.ttftSec > 0 || s.decodeSec > 0 {
                out.append("TTFT \(formatPhaseSec(s.ttftSec)) · DEC \(formatPhaseSec(s.decodeSec))")
            }
            if s.thinkingTokens > 0 {
                out.append("THINK \(formatTokensShort(s.thinkingTokens).uppercased())")
            }
        }
        if let t = toolLabel, out.count <= 1 { out.append(shortDisplayLabel(t, maxLen: 14)) }
        return out
    }()
    HStack(spacing: 4) {
        if hasErr {
            monoText("ERR", 6.8, weight: .bold, color: theme.signalRed, tracking: 0.35)
            if !parts.isEmpty { monoText("·", 6.8, color: theme.inkMuted.opacity(0.6)) }
        }
        if !parts.isEmpty {
            monoText(parts.joined(separator: " · "), 6.8, weight: .medium, color: spanFault ? theme.signalRed : theme.inkSecondary, tabular: true)
                .lineLimit(1).truncationMode(.tail)
        }
    }
    .fixedSize(horizontal: false, vertical: true)
}

private func replayHasCrossHarnessTracks(_ tl: ReplayTimeline) -> Bool {
    guard let first = tl.tracks.first?.source else { return false }
    return tl.tracks.contains { $0.source != first }
}

private func replayDistinctExternalSources(in tl: ReplayTimeline) -> [AgentSource] {
    var seen = Set<AgentSource>()
    var out: [AgentSource] = []
    for t in tl.tracks where t.source != tl.source {
        if seen.insert(t.source).inserted { out.append(t.source) }
    }
    return out
}

private func replayHarnessAccent(for source: AgentSource, theme: AGYTheme) -> Color {
    theme.replayHarnessAccent(for: source)
}

private func replayCompactTrackDisplayName(_ track: ReplayTrack, stripSourcePrefix: Bool) -> String {
    guard stripSourcePrefix else { return track.name }
    let pref = "\(track.source.badgeCode) · "
    if track.name.hasPrefix(pref) {
        let rest = String(track.name.dropFirst(pref.count)).trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { return rest }
    }
    return track.name
}

private func replayFormatTrackTooltip(track: ReplayTrack, span: ReplaySegment?, loc: Localizer) -> String {
    let cleanName = replayCompactTrackDisplayName(track, stripSourcePrefix: track.source != .antigravity)
    let srcPrefix = track.source != .antigravity ? "[\(track.source.badgeCode)] " : ""
    let header: String
    if track.isSyntheticManifestOnly || !track.hasMeasuredTelemetry {
        header = "\(srcPrefix)\(cleanName) (\(track.roleLabel)) · \(loc("replayManifestOnlyTag"))"
    } else {
        header = "\(srcPrefix)\(cleanName) (\(track.roleLabel)) · \(formatCostTabular(track.estimatedCostUSD)) · \(formatTokensShort(track.totalTokens).uppercased()) TOK"
    }
    var lines: [String] = [header]
    if let a = track.anatomy, a.hasTelemetry { lines.append(replayFormatAnatomyTooltip(a)) }
    if let span {
        if span.isSyntheticManifestOnly {
            let tag = loc("replayManifestOnlyTag")
            lines.append(span.label.flatMap({ $0.isEmpty ? nil : "\($0) · \(tag)" }) ?? tag)
        } else {
            var segParts: [String] = []
            if span.isError || span.errorCount > 0 { segParts.append("ERR") }
            if let tool = span.toolName { segParts.append(tool) }
            if span.ttftSec > 0 || span.decodeSec > 0 { segParts.append("TTFT \(formatPhaseSec(span.ttftSec)) · DEC \(formatPhaseSec(span.decodeSec))") }
            if span.thinkingTokens > 0 { segParts.append("THINK \(formatTokensShort(span.thinkingTokens).uppercased())") }
            if !segParts.isEmpty { lines.append("Span: " + segParts.joined(separator: " · ")) }
        }
    }
    return lines.joined(separator: "\n")
}

private func replayFormatAnatomyTooltip(_ a: ReplayPhaseAnatomy) -> String {
    var parts = ["TTFT \(formatPhaseSec(a.ttftSec))", "DEC \(formatPhaseSec(a.decodeSec))", "TOOL \(formatPhaseSec(a.toolSec))"]
    if a.gateWaitSec >= 0.1 { parts.append("GATE \(formatPhaseSec(a.gateWaitSec))") }
    if a.thinkingTokens > 0 {
        let pct = min(100, max(0, Int((a.thinkingShare * 100.0).rounded())))
        parts.append("THINK \(pct)% (\(formatTokensShort(a.thinkingTokens).uppercased()))")
    }
    if let tool = a.dominantToolName { parts.append("TOP \(tool)") }
    if a.errorStepCount > 0 { parts.append("ERR ×\(a.errorStepCount)") }
    if a.checkpointCount > 0 { parts.append("CP ×\(a.checkpointCount)") }
    return parts.joined(separator: " · ")
}

// MARK: - Equatable Static Waterfall Track Bar, Control Box & Formatters

private enum PilaReplayBand {
    case work, verify, explore, wait, retry

    func draw(in context: inout GraphicsContext, rect: CGRect, tokens: PilaSurfaceTokens, synthetic: Bool = false) {
        let path = Path(roundedRect: rect, cornerRadius: min(rect.width / 2, rect.height / 2, 4))
        let ink = fill(tokens)
        // Keep the lighter synthetic treatment opaque to the playhead.
        if synthetic { context.fill(path, with: .color(tokens.cardWarm)) }
        context.fill(path, with: .color(synthetic ? ink.opacity(0.35) : ink))
        guard self == .retry || self == .wait else { return }
        var hatch = Path()
        for x in stride(from: rect.minX - 4, to: rect.maxX, by: 4) {
            hatch.addSegment(CGPoint(x: x, y: rect.maxY), CGPoint(x: x + 5, y: rect.minY))
        }
        var clipped = context
        clipped.clip(to: path)
        clipped.stroke(hatch, with: .color(self == .retry ? tokens.cardWarm : tokens.inkSecondary), lineWidth: 0.8)
    }

    private func fill(_ tokens: PilaSurfaceTokens) -> Color {
        switch self {
        case .work: return tokens.inkPrimary
        case .verify: return tokens.readableMetaInk
        case .explore: return tokens.inkSecondary
        case .wait: return tokens.decorativeInk
        case .retry: return tokens.inkPrimary
        }
    }
}

private struct ReplayWaterfallTrackBarCanvas: View, Equatable {
    let track: ReplayTrack, totalDurationSec: Double, highlightedSegmentId: String?
    var episodes: [ReplayEpisode]? = nil
    var highlightedEpisodeId: String? = nil
    let theme: AGYTheme, loc: Localizer
    static func == (l: Self, r: Self) -> Bool {
        l.track == r.track && l.totalDurationSec == r.totalDurationSec
            && l.highlightedSegmentId == r.highlightedSegmentId
            && l.episodes == r.episodes
            && l.highlightedEpisodeId == r.highlightedEpisodeId
            && l.theme.cacheKey == r.theme.cacheKey && l.loc == r.loc
    }

    var body: some View {
        switch theme.visualMode {
        case .classic, .instrument: legacyBars
        case .pila:
            Canvas { context, size in
                guard size.width > 4, size.height > 4 else { return }
                func draw(_ band: PilaReplayBand, start: Double, end: Double, label: String?,
                          highlighted: Bool, synthetic: Bool = false) {
                    let x = CGFloat(CoreKit.clamp01(start / totalDurationSec)) * size.width
                    let width = min(size.width - x, max(2, CGFloat(end / totalDurationSec) * size.width - x))
                    guard width > 0 else { return }
                    let height = size.height - (highlighted ? 0 : 5)
                    let rect = CGRect(x: x, y: (size.height - height) / 2, width: width, height: height)
                    band.draw(in: &context, rect: rect, tokens: theme.pila, synthetic: synthetic)
                    if let label {
                        let labelWidth = CGFloat(label.count) * 5 + 8
                        guard labelWidth + 4 <= width else { return }
                        let chip = CGRect(x: rect.midX - labelWidth / 2, y: rect.midY - 5, width: labelWidth, height: 10)
                        context.fill(Path(roundedRect: chip, cornerRadius: 5), with: .color(theme.pila.cardElevated))
                        context.drawMono(label, size: 7.5, weight: .medium, color: theme.pila.inkPrimary,
                                         at: CGPoint(x: chip.midX, y: chip.midY))
                    }
                }
                if let episodes {
                    for ep in episodes {
                        let band: PilaReplayBand
                        switch ep.kind {
                        case .explore: band = .explore
                        case .implement: band = .work
                        case .verifyFix: band = ep.errorCount > 0 ? .retry : .verify
                        case .gateWait: band = .wait
                        }
                        draw(band, start: ep.startSec, end: ep.endSec, label: ep.kind.badgeLabel,
                             highlighted: ep.id == highlightedEpisodeId, synthetic: track.isSyntheticManifestOnly)
                    }
                } else {
                    for seg in track.segments {
                        let band: PilaReplayBand
                        let label: String?
                        switch seg.kind {
                        case .humanWait:
                            band = .wait
                            label = loc("replayHumanWaitBar")
                        case .retryLoop:
                            band = .retry
                            label = loc("replayLegendRetry") + (seg.errorCount > 0 ? " ×\(seg.errorCount)" : "")
                        case .work, .verify:
                            let failed = seg.isError || seg.errorCount > 0
                            band = failed ? .retry : (seg.kind == .verify ? .verify : .work)
                            label = failed ? "ERR" : (seg.kind == .verify ? loc("replayVerifyBar") : nil)
                        }
                        draw(band, start: seg.startSec, end: seg.endSec, label: label,
                             highlighted: seg.id == highlightedSegmentId, synthetic: track.isSyntheticManifestOnly || seg.isSyntheticManifestOnly)
                    }
                }
            }
        }
    }

    private var legacyBars: some View {
        let vCol = theme.isMultiColorSpectrum ? theme.accentQuaternary : theme.accentSecondary
        let workCol = track.source != .antigravity ? replayHarnessAccent(for: track.source, theme: theme) : theme.accent
        return Canvas { context, sz in
            guard sz.width > 4, sz.height > 4 else { return }
            let insetY: CGFloat = 1.5, barH = max(4, sz.height - 3)
            context.fillRect(CGRect(x: 0, y: insetY, width: sz.width, height: barH), color: theme.surface.opacity(theme.isDark ? 0.60 : 0.80))
            if let episodes {
                var highlightedRect: CGRect?
                var highlightedKind: ReplayEpisodeKind?
                for ep in episodes {
                    let x0 = CGFloat(ep.startSec / totalDurationSec) * sz.width
                    let segW = max(3.0, min(sz.width - x0, CGFloat(ep.endSec / totalDurationSec) * sz.width - x0))
                    let rect = CGRect(x: x0, y: insetY, width: segW, height: barH)
                    if ep.id == highlightedEpisodeId {
                        highlightedRect = rect
                        highlightedKind = ep.kind
                    }
                    var ctx = context
                    let isHatched: Bool
                    let col: Color
                    switch ep.kind {
                    case .explore:
                        isHatched = false
                        col = theme.accentSecondary
                        ctx.fillRect(rect, color: col.opacity(theme.isDark ? 0.68 : 0.74))
                        ctx.strokeRect(rect.insetBy(dx: 0.35, dy: 0.35), color: theme.canvas.opacity(0.65), lineWidth: 0.65)
                    case .implement:
                        isHatched = false
                        col = workCol
                        ctx.fillRect(rect, color: col.opacity(theme.isDark ? 0.88 : 0.90))
                        ctx.strokeRect(rect.insetBy(dx: 0.35, dy: 0.35), color: theme.canvas.opacity(0.65), lineWidth: 0.65)
                    case .verifyFix:
                        let faulted = ep.errorCount > 0
                        isHatched = faulted
                        col = faulted ? theme.signalRed : vCol
                        if faulted {
                            drawStrataRect(in: &ctx, rect: rect, color: col, pattern: .diagonalHatch)
                            ctx.strokeRect(rect.insetBy(dx: 0.4, dy: 0.4), color: col.opacity(0.90), lineWidth: 0.85)
                        } else {
                            ctx.fillRect(rect, color: col.opacity(theme.isDark ? 0.78 : 0.84))
                            ctx.strokeRect(rect.insetBy(dx: 0.35, dy: 0.35), color: theme.canvas.opacity(0.65), lineWidth: 0.65)
                        }
                    case .gateWait:
                        isHatched = true
                        col = theme.signalAmber
                        drawStrataRect(in: &ctx, rect: rect, color: col, pattern: .diagonalHatch)
                        ctx.strokeRect(rect.insetBy(dx: 0.4, dy: 0.4), color: col.opacity(0.85), lineWidth: 0.8)
                    }
                    if segW >= 34 {
                        let txt: String = {
                            let full = ep.kind.badgeLabel
                            if segW >= CGFloat(full.count) * 4.5 + 12 { return full }
                            switch ep.kind {
                            case .explore:   return "EXP"
                            case .implement: return "IMPL"
                            case .verifyFix: return ep.errorCount > 0 ? "FIX" : "VRFY"
                            case .gateWait:  return "WAIT"
                            }
                        }()
                        if isHatched {
                            let pw = min(rect.width - 6, CGFloat(txt.count) * 4.2 + 8), ph = min(rect.height - 3, 9.5)
                            if pw >= 18, ph >= 7 {
                                let pr = CGRect(x: rect.midX - pw * 0.5, y: rect.midY - ph * 0.5, width: pw, height: ph)
                                ctx.fillRect(pr, color: theme.isDark ? theme.canvas.opacity(0.92) : theme.surfaceRaised.opacity(0.95))
                                ctx.drawMono(txt, size: 5.9, weight: .bold, color: col, at: CGPoint(x: pr.midX, y: pr.midY), tracking: 0.3)
                            }
                        } else {
                            ctx.drawMono(txt, size: 6.0, weight: .semibold, color: theme.isDark ? theme.canvas : .white, at: CGPoint(x: rect.midX, y: rect.midY), tracking: 0.35)
                        }
                    }
                }
                if let hr = highlightedRect {
                    let outlineCol: Color = (highlightedKind == .explore || highlightedKind == .implement) ? theme.inkPrimary : theme.accent
                    context.strokeRect(hr.insetBy(dx: 0.6, dy: 0.6), color: outlineCol.opacity(0.95), lineWidth: 1.2)
                }
                return
            }
            var highlightedRect: CGRect?
            var highlightedKind: ReplaySegmentKind?
            for seg in track.segments {
                let x0 = CGFloat(seg.startSec / totalDurationSec) * sz.width, segW = max(2.2, min(sz.width - x0, CGFloat(seg.endSec / totalDurationSec) * sz.width - x0))
                let rect = CGRect(x: x0, y: insetY, width: segW, height: barH)
                if seg.id == highlightedSegmentId {
                    highlightedRect = rect
                    highlightedKind = seg.kind
                }
                var ctx = context
                switch seg.kind {
                case .work:
                    let faulted = seg.isError || seg.errorCount > 0
                    if seg.isSyntheticManifestOnly {
                        ctx.fillRect(rect, color: workCol.opacity(theme.isDark ? 0.36 : 0.28))
                        var border = Path()
                        border.addRect(rect.insetBy(dx: 0.4, dy: 0.4))
                        ctx.strokeIfNonEmpty(border, color: (faulted ? theme.signalRed : workCol).opacity(0.82), lineWidth: 0.8, dash: [2.5, 2.0])
                    } else {
                        ctx.fillRect(rect, color: workCol.opacity(theme.isDark ? 0.88 : 0.90))
                    }
                    if faulted {
                        ctx.fillRect(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: min(2.0, rect.height)), color: theme.signalRed)
                        ctx.strokeRect(rect.insetBy(dx: 0.4, dy: 0.4), color: theme.signalRed.opacity(0.82), lineWidth: 0.75)
                        if segW >= 34 {
                            let txt = (segW >= 68 && seg.toolName != nil) ? "ERR · \(shortDisplayLabel(seg.toolName!, maxLen: 9))" : "ERR"
                            let pw = min(rect.width - 6, CGFloat(txt.count) * 4.3 + 8), ph = min(rect.height - 3, 9.5)
                            if pw >= 18, ph >= 7 {
                                let pr = CGRect(x: rect.midX - pw * 0.5, y: rect.midY - ph * 0.5, width: pw, height: ph)
                                ctx.fillRect(pr, color: theme.isDark ? theme.canvas.opacity(0.92) : theme.surfaceRaised.opacity(0.95))
                                ctx.drawMono(txt, size: 6, weight: .bold, color: theme.signalRed, at: CGPoint(x: pr.midX, y: pr.midY), tracking: 0.3)
                            }
                        }
                    }
                case .humanWait, .retryLoop:
                    let isRetry = (seg.kind == .retryLoop), col = isRetry ? theme.signalRed : theme.signalAmber
                    drawStrataRect(in: &ctx, rect: rect, color: col, pattern: .diagonalHatch)
                    ctx.strokeRect(rect.insetBy(dx: 0.4, dy: 0.4), color: col.opacity(isRetry ? 0.92 : 0.85), lineWidth: isRetry ? 0.85 : 0.8)
                    if segW >= (isRetry ? 44 : 54) {
                        let baseTxt = isRetry ? (seg.errorCount > 0 ? "\(loc("replayLegendRetry")) ×\(seg.errorCount)" : loc("replayLegendRetry")) : loc("replayHumanWaitBar")
                        let txt = (isRetry && segW >= 84 && seg.toolName != nil) ? "\(baseTxt) · \(shortDisplayLabel(seg.toolName!, maxLen: 9))" : baseTxt
                        let pw = min(rect.width - 6, CGFloat(txt.count) * 4.3 + 8), ph = min(rect.height - 3, 9.5)
                        if pw >= 24, ph >= 7 {
                            let pr = CGRect(x: rect.midX - pw * 0.5, y: rect.midY - ph * 0.5, width: pw, height: ph)
                            ctx.fillRect(pr, color: theme.isDark ? theme.canvas.opacity(0.92) : theme.surfaceRaised.opacity(0.95))
                            ctx.drawMono(txt, size: 6, weight: .bold, color: col, at: CGPoint(x: pr.midX, y: pr.midY), tracking: 0.3)
                        }
                    }
                case .verify:
                    let faulted = seg.isError || seg.errorCount > 0
                    ctx.fillRect(rect, color: vCol.opacity(theme.isDark ? 0.78 : 0.84))
                    if faulted {
                        ctx.fillRect(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: min(2.0, rect.height)), color: theme.signalRed)
                        ctx.strokeRect(rect.insetBy(dx: 0.4, dy: 0.4), color: theme.signalRed.opacity(0.82), lineWidth: 0.75)
                    }
                    if segW >= 42 { ctx.drawMono(faulted ? "ERR" : loc("replayVerifyBar"), size: 6.2, weight: .semibold, color: faulted ? theme.signalRed : (theme.isDark ? theme.canvas : .white), at: CGPoint(x: rect.midX, y: rect.midY), tracking: 0.4) }
                }
            }
            if let hr = highlightedRect {
                let outlineCol: Color = (highlightedKind == .work || highlightedKind == .verify) ? theme.inkPrimary : theme.accent
                context.strokeRect(hr.insetBy(dx: 0.6, dy: 0.6), color: outlineCol.opacity(0.95), lineWidth: 1.2)
            }
        }
    }
}

private struct ReplayControlBox<Content: View>: View {
    let token: String, width: CGFloat, height: CGFloat, enabled: Bool, isActive: Bool, helpText: String
    let onTap: () -> Void
    @ViewBuilder let content: (Bool) -> Content
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @State private var hovering = false

    var body: some View {
        let hov = !isStaticRender && hovering && enabled
        let bg = isActive ? theme.accent.opacity(theme.isDark ? 0.22 : 0.13) : theme.surfaceRaised.opacity(hov ? (theme.isDark ? 0.85 : 1.0) : (theme.isDark ? 0.55 : 0.88))
        let stroke = isActive ? theme.accent : (hov ? theme.accent.opacity(0.68) : theme.hairlineStrong.opacity(enabled ? 0.85 : 0.35))
        let box = Group {
            switch theme.visualMode {
            case .classic, .instrument:
                content(hov)
                    .frame(width: width, height: height).background(bg).overlay(Rectangle().stroke(stroke, lineWidth: isActive ? 1.0 : 0.8))
            case .pila:
                content(hov)
                    .frame(width: max(24, width), height: max(24, height))
                    .background(hov || isActive ? theme.pila.canvas : theme.pila.cardElevated, in: Capsule())
            }
        }
        if isStaticRender {
            box
        } else {
            box
                .contentShape(Rectangle()).help(helpText)
                .accessibilityElement(children: .ignore).accessibilityLabel(helpText).accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
                .pointingCursor(token, enabled: enabled) { hovering = $0 }
                .onTapGesture { if enabled { onTap() } }
        }
    }
}

private func replayTrackCountText(topology: SessionTopologyKind, trackCount: Int, loc: Localizer) -> String {
    let c = max(1, trackCount)
    switch topology {
    case .swarm:           return String(format: loc("replayAgentsUnitFmt"), c)
    case .dynamicWorkflow: return String(format: loc("replayStagesUnitFmt"), c)
    case .subagentTree:    return String(format: loc("replayWorkersUnitFmt"), max(1, c - 1))
    case .battle:          return String(format: loc("replayBranchesUnitFmt"), max(1, c - 1))
    case .solo:            return String(format: loc("replayTracksUnitFmt"), 1)
    }
}

private func formatReplayDuration(_ sec: Double) -> String {
    let t = max(0, Int(sec.rounded())), h = t / 3600, m = (t % 3600) / 60, s = t % 60
    return h > 0 ? "\(h)h \(m)m" : (m > 0 ? (s > 0 ? "\(m)m \(s)s" : "\(m)m") : "\(s)s")
}

private func formatWaitKPI(_ sec: Double) -> String {
    let t = max(0, Int(sec.rounded()))
    if t == 0 { return "0s" }
    let m = t / 60, s = t % 60
    return m >= 60 ? "\(m / 60)h \(m % 60)m" : (m > 0 ? "\(m)m \(String(format: "%02d", s))s" : "\(s)s")
}

private func formatPhaseSec(_ sec: Double) -> String {
    guard sec.isFinite, sec > 0 else { return "0s" }
    if sec < 10.0 { return String(format: "%.1fs", sec) }
    let t = Int(sec.rounded())
    if t < 60 { return "\(t)s" }
    let m = t / 60, s = t % 60
    return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m \(String(format: "%02d", s))s"
}

private func formatSpeedMultiplier(_ mult: Double) -> String {
    guard mult.isFinite, mult > 0 else { return "1×" }
    if mult >= 100 { return "\(Int(mult.rounded()))×" }
    if mult >= 10 { return String(format: "%.0f×", mult) }
    return abs(mult - mult.rounded()) < 0.05 ? "\(Int(mult.rounded()))×" : String(format: "%.1f×", mult)
}

private func shortDisplayLabel(_ raw: String, maxLen: Int) -> String {
    let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return (t.count > maxLen && maxLen >= 4) ? String(t.prefix(maxLen - 1)) + "…" : t
}

private func digestManyCount(_ total: Int, language: AppLanguage) -> Int {
    switch language {
    case .zhHans, .zhHant: return total
    case .en, .ja:         return max(1, total - 1)
    }
}

private func formatSegmentDigestLine(segment seg: ReplaySegment, loc: Localizer) -> (text: String, isFallback: Bool) {
    let d = seg.digest
    if seg.kind == .retryLoop {
        let errCat = d?.errorCategory ?? "STEP_ERROR"
        let retryStr = String(format: loc("replayDigestRetryFmt"), errCat, max(1, seg.errorCount), formatReplayDuration(seg.durationSec))
        if let cmd = d?.commands.first {
            return ("\(retryStr) · \(String(format: loc("replayDigestCmdPrefixFmt"), shortDisplayLabel(cmd, maxLen: 22)))", false)
        }
        return (retryStr, false)
    }
    if seg.kind == .humanWait {
        if let gate = d?.gateToolName {
            return (String(format: loc("replayDigestGateWaitFmt"), shortDisplayLabel(gate, maxLen: 22)), false)
        }
        return ("\(loc("replayHumanWaitBar")) · \(formatWaitKPI(seg.durationSec))", false)
    }
    var parts: [String] = []
    if let d {
        if let gate = d.gateToolName {
            parts.append(String(format: loc("replayDigestGateWaitFmt"), shortDisplayLabel(gate, maxLen: 20)))
        }
        if !d.editedFiles.isEmpty {
            let first = shortDisplayLabel(d.editedFiles[0], maxLen: 24)
            if d.editedFiles.count == 1 {
                parts.append(String(format: loc("replayDigestEditedOneFmt"), first))
            } else {
                var formatted = String(format: loc("replayDigestEditedManyFmt"), first, digestManyCount(d.editedFiles.count, language: loc.language))
                if loc.language == .en && d.editedFiles.count == 2 {
                    formatted = formatted.replacingOccurrences(of: "+1 files", with: "+1 file")
                }
                parts.append(formatted)
            }
        }
        if !d.commands.isEmpty && parts.count < 2 {
            parts.append(String(format: loc("replayDigestCmdPrefixFmt"), shortDisplayLabel(d.commands[0], maxLen: 24)))
        }
        if !d.readFiles.isEmpty && parts.count < 2 {
            let first = shortDisplayLabel(d.readFiles[0], maxLen: 24)
            if d.readFiles.count == 1 {
                parts.append(String(format: loc("replayDigestReadOneFmt"), first))
            } else {
                var formatted = String(format: loc("replayDigestReadManyFmt"), first, digestManyCount(d.readFiles.count, language: loc.language))
                if loc.language == .en && d.readFiles.count == 2 {
                    formatted = formatted.replacingOccurrences(of: "+1 files", with: "+1 file")
                }
                parts.append(formatted)
            }
        }
        if parts.isEmpty && !d.toolCounts.isEmpty {
            let summary = d.toolCounts.prefix(3).map { "\($0.name) ×\($0.count)" }.joined(separator: ", ")
            parts.append(String(format: loc("replayDigestToolsFallbackFmt"), summary))
        }
        if parts.isEmpty, let errCat = d.errorCategory {
            parts.append(String(format: loc("replayDigestRetryFmt"), errCat, max(1, seg.errorCount), formatReplayDuration(seg.durationSec)))
        }
    }
    if parts.isEmpty, let tool = seg.toolName {
        parts.append(String(format: loc("replayDigestToolsFallbackFmt"), "\(tool) ×1"))
    }
    if !parts.isEmpty {
        return (parts.joined(separator: " · "), false)
    }
    return (loc("replayDigestNoToolMeta"), true)
}

private func formatEpisodeDigestLine(episode ep: ReplayEpisode, loc: Localizer) -> (text: String, isFallback: Bool) {
    let d = ep.digest
    if ep.kind == .gateWait {
        if let gate = d?.gateToolName {
            return (String(format: loc("replayDigestGateWaitFmt"), shortDisplayLabel(gate, maxLen: 22)), false)
        }
        return ("\(loc("replayHumanWaitBar")) · \(formatWaitKPI(ep.durationSec))", false)
    }
    var parts: [String] = []
    if let d {
        if !d.editedFiles.isEmpty {
            let first = shortDisplayLabel(d.editedFiles[0], maxLen: 24)
            if d.editedFiles.count == 1 {
                parts.append(String(format: loc("replayDigestEditedOneFmt"), first))
            } else {
                var formatted = String(format: loc("replayDigestEditedManyFmt"), first, digestManyCount(d.editedFiles.count, language: loc.language))
                if loc.language == .en && d.editedFiles.count == 2 {
                    formatted = formatted.replacingOccurrences(of: "+1 files", with: "+1 file")
                }
                parts.append(formatted)
            }
        }
        if !d.commands.isEmpty && parts.count < 2 {
            parts.append(String(format: loc("replayDigestCmdPrefixFmt"), shortDisplayLabel(d.commands[0], maxLen: 24)))
        }
        if !d.readFiles.isEmpty && parts.count < 2 {
            let first = shortDisplayLabel(d.readFiles[0], maxLen: 24)
            if d.readFiles.count == 1 {
                parts.append(String(format: loc("replayDigestReadOneFmt"), first))
            } else {
                var formatted = String(format: loc("replayDigestReadManyFmt"), first, digestManyCount(d.readFiles.count, language: loc.language))
                if loc.language == .en && d.readFiles.count == 2 {
                    formatted = formatted.replacingOccurrences(of: "+1 files", with: "+1 file")
                }
                parts.append(formatted)
            }
        }
        if parts.isEmpty && !d.toolCounts.isEmpty {
            let summary = d.toolCounts.prefix(3).map { "\($0.name) ×\($0.count)" }.joined(separator: ", ")
            parts.append(String(format: loc("replayDigestToolsFallbackFmt"), summary))
        }
        if parts.isEmpty, let errCat = d.errorCategory {
            parts.append(String(format: loc("replayDigestRetryFmt"), errCat, max(1, ep.errorCount), formatReplayDuration(ep.durationSec)))
        }
    }
    if !parts.isEmpty {
        return (parts.joined(separator: " · "), false)
    }
    let cleanSummary = ep.summaryLabel.trimmingCharacters(in: .whitespacesAndNewlines)
    if !cleanSummary.isEmpty {
        return ("\(cleanSummary) · \(formatReplayDuration(ep.durationSec))", false)
    }
    return (loc("replayDigestNoToolMeta"), true)
}
