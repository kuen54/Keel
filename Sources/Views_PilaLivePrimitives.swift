import SwiftUI

// MARK: - Black Box

struct PilaReplayDeck: View {
    let missions: [ReplayMissionSummary]
    let current: Int?
    let phase: ReplayTimelinePhase
    let loading: Bool
    let notice: ReplayTargetNotice?
    let focus: ReplayDelegationFocusResolution?
    let timer: ReplayTimelineBox
    let hover: ReplayWaterfallHoverModel
    @Binding var folded: Bool
    @FocusState private var scrubFocused: Bool
    @FocusState private var trackFocused: String?
    @State private var hoveredCard: Card?
    private enum Card { case mission, waterfall }
    let active, reduceMotion: Bool
    let select: (String) -> Void
    let retry: () -> Void
    let dispatch: (ReplayPlaybackEvent) -> Void
    let seek: (Double, ReplayTimeline) -> Void
    let seekTrack: (String, ReplayTimeline) -> Void
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStatic
    @Environment(\.craftHapticsEnabled) private var haptics

    private var summary: ReplayMissionSummary? {
        current.flatMap { missions.indices.contains($0) ? missions[$0] : nil }
    }

    private var lamp: PilaOrbCandidate? { phase.pilaMissionLamp(isLive: summary?.isLive == true) }

    private func hoverCard(_ card: Card, inside: Bool) {
        if inside { hoveredCard = card }
        else if hoveredCard == card { hoveredCard = nil }
    }

    private var noticeText: String? {
        guard let notice else { return nil }
        switch notice {
        case .targetUnavailable(let key), .rootUnavailable(let key):
            return "R\(key.round) · \(loc(notice.localizationKey))"
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            if loading && missions.isEmpty && phase.timeline == nil {
                PilaSkeletonCard(title: loc("replayLoadingIndex"), faceId: "replay-index-loading")
            } else {
                if phase.timeline != nil || !missions.isEmpty {
                    PilaCard(tone: .cool, faceId: phase.timeline == nil ? "replay-mission-loading" : "replay.mission", kind: .register) {
                        VStack(alignment: .leading, spacing: 0) {
                            missionHeader
                            if let tl = phase.timeline {
                                if let noticeText {
                                    PilaType.value.text(noticeText, language: loc.language).fixedSize(horizontal: false, vertical: true)
                                }
                                missionFields(tl).padding(.vertical, 8)
                                transport(timer.index(for: tl))
                            }
                        }
                    }
                    .modifier(PilaReplayCardHover(isStatic: isStatic) { hoverCard(.mission, inside: $0) })
                }
                switch phase {
                case .loaded(let timeline):
                    let index = timer.index(for: timeline)
                    PilaReplayWaterfall(index: index, timer: timer, hover: hover, focus: focus,
                                        trackFocus: $trackFocused, folded: folded && index.canFoldEpisodes, toggle: {
                        CraftEngine.shared.perform(.tabDetent, enabled: haptics && !isStatic)
                        hover.clear()
                        folded.toggle()
                    }, seek: { seek($0, timeline) }, seekTrack: { seekTrack($0, timeline) })
                    .modifier(PilaReplayCardHover(isStatic: isStatic) { hoverCard(.waterfall, inside: $0) })
                    .id(timeline.id)
                case .loading:
                    PilaSkeletonCard(title: loc("replayLoadingTimeline"), faceId: "replay-loading")
                case .unavailable, .idle:
                    if phase.isUnavailable || notice != nil {
                        PilaStateCard(state: .legacy(.flag), title: noticeText ?? loc("replayTimelineUnavailable"),
                                      description: loc("pilaLiveNoTimeline"), faceId: "replay-unavailable", action: retry)
                    } else {
                        PilaStateCard(state: .empty, title: loc("replayEmpty"), description: loc("pilaLiveNoReplay"),
                                      actionTitle: loc("pilaRefresh"), faceId: "replay-empty", action: retry)
                    }
                }
            }
            if !isStatic, phase.timeline != nil, scrubFocused || trackFocused != nil || hoveredCard != nil {
                PilaType.micro.text(loc("replayColophonHint"), language: loc.language)
                    .foregroundStyle(theme.pila.inkMuted).frame(height: 14)
            }
        }
        .foregroundStyle(theme.pila.ink)
        .focusedValue(\.telemetryAction, true)
        .environment(\.layoutDirection, .leftToRight)
        .padding(.horizontal, 12)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var missionHeader: some View {
        let tl = phase.timeline
        let title = tl?.title ?? summary?.title ?? loc("sessionUntitled")
        let count = tl?.tracks.count ?? summary?.trackCount
        let live = summary?.isLive == true
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top, spacing: 8) {
                PilaType.title.text(title, language: loc.language)
                    .lineLimit(2).truncationMode(.middle).help(title)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let topology = tl?.topology ?? summary?.topology {
                    PilaBadgeKey(text: topology.badgeCode).padding(.top, 5)
                }
                if live { PilaBadgeKey(text: loc("replayLivePill")).padding(.top, 5) }
                if let lamp, lamp.role == .lamp { PilaOrb(candidate: lamp, role: .lamp).padding(.top, 1) }
            }
            .pilaFirstLine()
            HStack(spacing: 6) {
                let countText = count.map { $0 == 1 ? loc("pilaLiveAgent") : String(format: loc("replayAgentsUnitFmt"), $0) }
                let label = [loc("delegationReplayShort"), countText].compactMap { $0 }.joined(separator: " // ")
                PilaType.label.text(PilaType.uppercase(label, language: loc.language), language: loc.language)
                    .foregroundStyle(theme.pila.inkMuted)
                Spacer(minLength: 0)
                missionSwitch
            }
        }
    }

    private var missionSwitch: some View {
        let previous = current.map { $0 - 1 } ?? 0
        let next = current.map { $0 + 1 } ?? -1
        let position = current.map { String(format: "%02d", $0 + 1) } ?? "—"
        let reason: String? = current == nil ? "pilaLiveUnlisted" : missions.count == 1 ? "pilaLiveOnly" :
            previous < 0 ? "pilaLiveFirst" : next >= missions.count ? "pilaLiveLast" : nil
        return HStack(spacing: 2) {
            if let reason {
                PilaType.label.text(loc(reason), language: loc.language).foregroundStyle(theme.pila.inkMuted).fixedSize()
            }
            PilaReplayButton(kind: .missionPrev, label: loc("replayPrevMissionHelp"),
                             enabled: missions.indices.contains(previous)) { select(missions[previous].id) }
            PilaType.value.text("\(position) / \(String(format: "%02d", missions.count))").fixedSize()
            PilaReplayButton(kind: .missionNext, label: loc("replayNextMissionHelp"),
                             enabled: missions.indices.contains(next)) { select(missions[next].id) }
        }
    }

    private func missionFields(_ tl: ReplayTimeline) -> some View {
        PilaRegister(style: .kv, rows: [
            .init(key: loc("pilaLiveDuration"), value: PilaType.uppercase(formatReplayDuration(tl.totalDurationSec))),
            .init(key: loc("pilaLiveDate"), value: CoreKit.nonEmpty(tl.dateLabel) ?? "—"),
            .init(key: loc("pilaLiveWorkspace"), value: CoreKit.nonEmpty(tl.workspaceLabel) ?? "—", entityValue: true),
            .init(key: loc("tokens"), value: String(tl.totalTokens))
        ])
    }

    private func transport(_ index: ReplayTimelineIndex) -> some View {
        let tl = index.timeline
        let duration = index.scrub.duration
        let playback = timer.playback
        let speed = playback.speed.label.replacingOccurrences(of: "x", with: "×")
        let speedHelp = duration > 0 ? String(format: loc("replaySpeedTooltipFmt"), speed,
            formatSpeedMultiplier(ReplayLogic.effectiveRealTimeMultiplier(timelineDurationSec: duration, speed: playback.speed)),
            formatReplayDuration(max(1, ReplayLogic.effectivePlaybackDurationSec(timelineDurationSec: duration) / playback.speed.rawValue))
        ) : loc("replaySpeedHelp")
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                ReplayReadout(channel: timer.edges) { edge in
                    HStack(spacing: 4) {
                        PilaReplayButton(kind: .stepBack, label: loc("replayPrevEventHelp"), enabled: duration > 0 && edge != .start) {
                            dispatch(.stepPrev(timeline: tl))
                        }
                        PilaReplayButton(kind: playback.isPlaying ? .pause : .play, label: loc("replayPlayPauseHelp"),
                                         enabled: duration > 0) {
                            dispatch(.togglePlay(durationSec: duration, isActive: active, reduceMotion: reduceMotion))
                        }
                        PilaReplayButton(kind: .stepForward, label: loc("replayNextEventHelp"), enabled: duration > 0 && edge != .end) {
                            dispatch(.stepNext(timeline: tl))
                        }
                        if duration == 0 || edge != .inside {
                            PilaType.label.text(loc(duration == 0 ? "pilaLiveNoSpan" : edge == .start ? "pilaLiveStart" : "pilaLiveEnd"),
                                                language: loc.language).foregroundStyle(theme.pila.inkMuted)
                        }
                    }
                }
                PilaLink(title: speed) { dispatch(.cycleSpeed) }.help(speedHelp).disabled(duration == 0)
                Spacer(minLength: 0)
                if playback.isPlaying && playback.isSkippingIdle { PilaBadgeKey(text: loc("replaySmartSkipPill")) }
                if tl.totalRetryLoops > 0 {
                    PilaType.label.text("\(loc("replayLegendRetry")) ×\(tl.totalRetryLoops)", language: loc.language)
                        .foregroundStyle(theme.pila.inkMuted)
                }
            }
            GeometryReader { geo in
                ZStack {
                    Canvas { context, size in
                        guard duration > 0 else { return }
                        let y = size.height / 2
                        context.strokeLine(CGPoint(x: 0, y: y), CGPoint(x: size.width, y: y), color: theme.pila.hairline, lineWidth: 1)
                        for seconds in index.eventBoundaries {
                            let x = size.width * seconds / duration
                            context.strokeLine(CGPoint(x: x, y: y - 3), CGPoint(x: x, y: y + 3),
                                               color: theme.pila.inkFaint, lineWidth: 0.75)
                        }
                    }
                    if duration > 0 {
                        PilaPlayhead(cursor: timer.cursor, scrubber: true,
                                     lamp: lamp?.role == .focalLamp ? lamp : nil)
                        if !isStatic {
                            ReplayReadout(channel: timer.clock) { seconds in
                                Color.clear.contentShape(Rectangle()).pointingCursor("pila-replay-scrub")
                                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                                        guard geo.size.width > 0 else { return }
                                        scrubFocused = true
                                        dispatch(.beginScrub)
                                        dispatch(.scrub(progress: CoreKit.clamp01(value.location.x / geo.size.width), index: index.scrub))
                                    }.onEnded { _ in endScrub() })
                                    .focusable()
                                    .focused($scrubFocused)
                                    .focusedValue(\.pilaScrubber, true)
                                    .overlay {
                                        if scrubFocused {
                                            RoundedRectangle(cornerRadius: 4).strokeBorder(theme.pila.ink, lineWidth: 1)
                                                .allowsHitTesting(false)
                                        }
                                    }
                                    .onExitCommand { scrubFocused = false }
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel(Text(verbatim: loc("sessionModeBlackBox") + " · " + loc("pilaLiveDuration")))
                                    .accessibilityValue(Text(verbatim: ReplayLogic.formatClock(seconds)
                                        + " / " + ReplayLogic.formatClock(duration)))
                                    .accessibilityAdjustableAction { direction in
                                        let step = ReplayScrubCommand.step(forward: direction == .increment, coarse: false)
                                        seek(step.progress(from: timer.cursor.value), tl)
                                    }
                                    .onDisappear { endScrub() }
                            }
                        }
                    }
                }
            }
            .frame(height: 24)
            HStack {
                let total = ReplayLogic.formatClock(duration)
                PilaType.label.text("00:00")
                Spacer()
                ReplayReadout(channel: timer.clock) { seconds in
                    PilaType.emphasis.text("\(ReplayLogic.formatClock(seconds)) / \(total)").foregroundStyle(theme.pila.ink)
                }
                Spacer()
                PilaType.label.text(total)
            }
            .foregroundStyle(theme.pila.inkQuiet)
            .frame(height: 17)
        }
    }

    private func endScrub() {
        dispatch(.endScrub(isActive: active, reduceMotion: reduceMotion))
    }
}

private struct PilaReplayCardHover: ViewModifier {
    let isStatic: Bool
    let update: (Bool) -> Void

    func body(content: Content) -> some View {
        if isStatic { content }
        else { content.onHover(perform: update).onDisappear { update(false) } }
    }
}

private struct PilaReplayButton: View {
    let kind: PilaDotGlyphKind
    let label: String
    let enabled: Bool
    let action: () -> Void
    @Environment(\.telemetryStaticRender) private var isStatic
    @Environment(\.agyTheme) private var theme

    var body: some View {
        PilaDotGlyph(kind: kind, size: 14, tint: enabled ? theme.pila.ink : theme.pila.inkMuted)
            .frame(width: 24, height: 24)
            .modifier(TelemetryStaticSafeActionModifier(isStaticRender: isStatic, cursorToken: nil, enabled: enabled,
                      helpText: label, a11yLabel: label, isSelected: false, onHoverChanged: nil, onActivate: action))
            .disabled(!enabled)
    }
}

private struct PilaPlayhead: View {
    let cursor: ReplayValue<Double>
    var scrubber = false
    var lamp: PilaOrbCandidate?
    @Environment(\.agyTheme) private var theme

    var body: some View {
        GeometryReader { proxy in
            ReplayReadout(channel: cursor) { progress in
                let x = min(proxy.size.width - 2, max(2, proxy.size.width * progress))
                let top: CGFloat = scrubber ? 5 : 2
                Canvas { ctx, size in
                    let ink = theme.pila.ink
                    if scrubber {
                        let y = size.height / 2
                        ctx.strokeLine(CGPoint(x: 0, y: y), CGPoint(x: size.width * progress, y: y), color: ink, lineWidth: 1.5)
                    }
                    ctx.strokeLine(CGPoint(x: x, y: top), CGPoint(x: x, y: size.height - 2), color: ink, lineWidth: 0.75)
                    if lamp == nil { ctx.fill(Path(ellipseIn: pilaCircle(x, top, 4)), with: .color(ink)) }
                }
                .overlay {
                    if let lamp {
                        PilaOrb(candidate: lamp, role: .focalLamp).position(x: x, y: top)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Waterfall and event inspection

private extension PilaReplayBand {
    var labelKey: String {
        switch self {
        case .work: "replayLegendWork"
        case .wait: "replayLegendWait"
        case .retry: "replayLegendRetry"
        case .verify: "replayLegendVerify"
        case .humanWait: "replayKpiHumanWait"
        }
    }

    func draw(_ context: inout GraphicsContext, rect: CGRect, ink: PilaSurfaceTokens) {
        let path = Path(roundedRect: rect, cornerRadius: min(rect.width, rect.height) / 2)
        switch self {
        case .work:
            context.fill(path, with: .color(ink.inkSolid))
        case .verify:
            context.stroke(path, with: .color(ink.ink), lineWidth: 0.75)
        case .humanWait:
            context.stroke(path, with: .color(ink.inkFaint), style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [0.5, 2]))
        case .wait, .retry:
            var clipped = context
            clipped.clip(to: path)
            var hatch = Path()
            for x in stride(from: rect.minX - 6, through: rect.maxX, by: self == .wait ? 5 : 2.5) {
                hatch.move(to: CGPoint(x: x, y: rect.maxY))
                hatch.addLine(to: CGPoint(x: x + rect.height / sqrt(3), y: rect.minY))
            }
            clipped.stroke(hatch, with: .color(ink.inkSolid), lineWidth: 0.9)
            if self == .retry { context.stroke(path, with: .color(ink.inkSolid), lineWidth: 0.75) }
        }
    }
}

private struct PilaReplayWaterfall: View {
    let index: ReplayTimelineIndex
    let timer: ReplayTimelineBox
    @ObservedObject var hover: ReplayWaterfallHoverModel
    let focus: ReplayDelegationFocusResolution?
    let trackFocus: FocusState<String?>.Binding
    let folded: Bool
    let toggle: () -> Void
    let seek: (Double) -> Void
    let seekTrack: (String) -> Void
    @State private var pinned: String?
    @FocusState private var headerFocused: Bool
    @AccessibilityFocusState private var headerAX: Bool
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var isStatic
    @Environment(\.telemetryPanelVisible) private var visible

    private var tl: ReplayTimeline { index.timeline }
    private var target: ReplayWaterfallHoverTarget? { visible && !isStatic ? hover.target : nil }
    private var selected: String? {
        PilaReplayInspection.trackID(hover: target?.trackId, focus: pinned, fallback: focus?.trackId)
    }

    var body: some View {
        PilaCard(tone: .warm, faceId: "replay-waterfall", kind: .register) {
            VStack(alignment: .leading, spacing: 6) {
                header
                legend
                if tl.tracks.count > 5 && !isStatic {
                    ScrollView { rows }.frame(height: 120)
                } else { rows }
                ReplayReadout(channel: timer.epoch) { _ in
                    let frame = index.frame(at: timer.cursor.value * index.scrub.duration)
                    eventDetail(frame)
                }
                footer
            }
        }
        .onChange(of: focus) { _ in pinned = nil }
        .onChange(of: index.timeline.tracks.map(\.id)) { ids in
            if let pinned, !ids.contains(pinned) { self.pinned = nil }
            hover.clear()
        }
        .pilaEscapeEntry(id: "replay-track", active: pinned != nil, ownerTrack: "C") { pinned = nil }
    }

    private var header: some View {
        let count = tl.tracks.count
        let text = count == 1 ? loc("pilaLiveSingleTrack") : String(format: loc("replayTracksUnitFmt"), count)
        let link = PilaLink(title: loc(folded ? "replayModeEpisodes" : "replayModeSteps")) {
            guard index.canFoldEpisodes else { return }
            toggle()
            headerFocused = true
            headerAX = true
        }
        return HStack(spacing: 8) {
            PilaType.label.text("\(loc("pilaLiveWaterfall")) // \(PilaType.uppercase(text))", language: loc.language)
                .foregroundStyle(theme.pila.inkMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !index.canFoldEpisodes {
                PilaType.label.text(loc("pilaLiveNoSteps"), language: loc.language)
                    .foregroundStyle(theme.pila.inkMuted).fixedSize()
            }
            if isStatic {
                link.disabled(!index.canFoldEpisodes)
            } else {
                link.disabled(!index.canFoldEpisodes)
                    .focused($headerFocused)
                    .accessibilityFocused($headerAX)
                    .help(loc("replayEpisodeToggleHelp"))
            }
        }
        .frame(width: 352)
    }

    private var legend: some View {
        let bands: [PilaReplayBand] = [.work, .wait, .retry, .verify] + (index.scrub.waits.isEmpty ? [] : [.humanWait])
        return PilaFlowLayout(spacing: 9) {
            ForEach(bands, id: \.rawValue) { band in
                HStack(spacing: 4) {
                    Canvas { ctx, size in
                        band.draw(&ctx, rect: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5), ink: theme.pila)
                    }
                    .frame(width: 14, height: 8)
                    PilaType.label.text(loc(band.labelKey), language: loc.language).foregroundStyle(theme.pila.inkMuted)
                }
                .frame(height: 17)
            }
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(tl.tracks) { track in
                trackRow(track)
            }
        }
        .background {
            if index.scrub.duration > 0 {
                Canvas { ctx, size in
                    for link in index.crossTrackConnectors {
                        let x = size.width * CoreKit.clamp01(link.timestampSec / index.scrub.duration)
                        let from = CGFloat(link.fromIndex) * 24 + 12
                        let to = CGFloat(link.toIndex) * 24 + 12
                        ctx.strokeLine(CGPoint(x: x, y: from), CGPoint(x: x, y: to), color: theme.pila.inkFaint, lineWidth: 0.75)
                    }
                }
                .padding(.leading, 94).padding(.trailing, 64)
            }
        }
        .overlay {
            if index.scrub.duration > 0 {
                PilaPlayhead(cursor: timer.cursor).padding(.leading, 94).padding(.trailing, 64)
            }
        }
    }

    private func trackRow(_ track: ReplayTrack) -> some View {
        let current = selected == track.id
        let hovering = target?.trackId == track.id
        let cost = track.isSyntheticManifestOnly ? "—" : formatCostTabular(track.estimatedCostUSD)
        let type: PilaType = current ? .emphasis : .value
        let name = index.hasCrossHarnessTracks ? "\(track.source.badgeCode) · \(track.name)" : track.name
        let episodes = folded ? index.episodesByTrack[track.id] : nil
        let visual = HStack(spacing: 6) {
            type.text(name, language: loc.language)
                .lineLimit(1).truncationMode(.middle).frame(width: 88, alignment: .leading)
            GeometryReader { proxy in
                let bar = PilaReplayBars(track: track, episodes: episodes, duration: index.scrub.duration,
                                         dimmed: selected != nil && !current).equatable()
                if isStatic { bar }
                else {
                    bar.contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .ended: hover.endBarHover(trackId: track.id)
                            case .active(let point):
                                let x = CoreKit.clamp01(point.x / max(1, proxy.size.width))
                                hover.setBarHover(trackId: track.id, seconds: x * index.scrub.duration,
                                                  index: index, episodeMode: folded)
                            }
                        }
                        .onTapGesture(coordinateSpace: .local) { point in
                            pinned = track.id
                            guard index.scrub.duration > 0 else { return }
                            let x = CoreKit.clamp01(point.x / max(1, proxy.size.width))
                            if let episodes, let episode = replayBestOverlappingEpisode(in: episodes, at: x * index.scrub.duration) {
                                seek(episode.startSec / index.scrub.duration)
                            } else { seek(x) }
                        }
                }
            }
            type.text(cost).fixedSize().frame(width: 58, alignment: .trailing)
        }
        .frame(height: 24)
        .foregroundStyle(hovering || current || selected == nil || trackFocus.wrappedValue == track.id ? theme.pila.ink : theme.pila.inkQuiet)
        .background {
            if hovering { RoundedRectangle(cornerRadius: 6).fill(theme.pila.hoverWash) }
        }
        return Group {
            if isStatic { visual }
            else {
                visual.modifier(TelemetryStaticSafeActionModifier(isStaticRender: false,
                    cursorToken: "pila-track-\(track.id)", enabled: true, helpText: name,
                    a11yLabel: "\(name) · \(cost)", isSelected: current,
                    onHoverChanged: { hover.setRowHover(trackId: track.id, inside: $0) }) {
                        pinned = track.id
                        seekTrack(track.id)
                    })
                    .focused(trackFocus, equals: track.id)
            }
        }
    }

    /// Explicit track focus owns its gaps. Never borrow a neighbouring event.
    private func inspection(_ frame: ReplayTimelineIndex.Frame) -> (ReplayTrack?, ReplaySegment?, ReplayEpisode?) {
        if let selected {
            guard let track = index.trackById[selected] else { return (nil, nil, nil) }
            let episodes = index.episodesByTrack[selected] ?? []
            if let target, target.isOverBar {
                let segment = track.segments.first { $0.id == (folded ? target.spanId : target.segmentId) }
                let episode = episodes.first { $0.id == target.episodeId }
                return (track, segment, folded ? episode : nil)
            }
            let episode = folded ? replayBestOverlappingEpisode(in: episodes, at: frame.seconds) : nil
            return (track, frame.samples[selected]?.inspected, episode)
        }
        if folded {
            let hit = replayInspectedEpisode(in: tl, episodesByTrack: index.episodesByTrack, currentSec: frame.seconds,
                                             hoveredTrackId: nil, hoveredSec: nil)
            return (hit?.track, nil, hit?.episode)
        }
        guard let id = frame.preferredTrack else { return (nil, nil, nil) }
        return (index.trackById[id], frame.samples[id]?.inspected, nil)
    }

    private func eventDetail(_ frame: ReplayTimelineIndex.Frame) -> some View {
        let (track, span, episode) = inspection(frame)
        let event = PilaReplayEvent(span: folded ? nil : span, episode: episode, loc: loc)
        return VStack(alignment: .leading, spacing: 5) {
            PilaLiveDash()
            VStack(alignment: .leading, spacing: 0) {
                PilaRegister(style: .kv, rows: [
                    .init(key: loc("pilaLiveTrack"), value: track?.name ?? "—", entityValue: true),
                    .init(key: loc("pilaLiveSpan"), value: event.interval)
                ])
                HStack(spacing: 0) {
                    PilaType.label.text(loc("pilaLiveEvent"), language: loc.language)
                        .foregroundStyle(theme.pila.inkMuted).frame(width: 104, alignment: .leading)
                    if event.alert { PilaAlertKey(text: event.label) }
                    else { PilaType.value.text(event.label, language: loc.language) }
                }.frame(height: 17)
                PilaRegister(style: .kv, rows: [
                    .init(key: loc("pilaLiveDetail"), value: event.detail, entityValue: true)
                ])
            }
            if let track, !track.isSyntheticManifestOnly, selected != nil || timer.playback.isScrubbingPila {
                PilaReplayRuler(track: track, layout: index.pilaRulers[track.id], span: span)
            }
            PilaLiveDash()
        }
    }

    private var footer: some View {
        let waste = formatCostTabular(tl.retryWasteUSD) + (tl.retryWasteUSD > 0.0001 ? " · \(tl.retryWastePercent)%" : "")
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                metric(loc("pilaLiveSpend"), formatCostTabular(tl.totalCostUSD)).frame(width: 152, alignment: .leading)
                metric(loc("replayKpiRetryWaste"), waste)
            }
            if let anatomy = tl.anatomy, anatomy.hasTelemetry {
                HStack(spacing: 12) {
                    if anatomy.thinkingTokens > 0 {
                        metric(loc("pilaLiveThink"), String(format: "%.0f%%", anatomy.thinkingShare * 100))
                            .frame(width: 152, alignment: .leading)
                    }
                    if anatomy.ttftSec > 0 {
                        metric(loc("pilaPhaseTTFT"), PilaType.uppercase(formatPhaseSec(anatomy.ttftSec)))
                    }
                }
            }
            if tl.humanWaitSec >= 0.5 {
                let value = PilaType.uppercase(formatWaitKPI(tl.humanWaitSec))
                metric(loc("replayKpiHumanWait"), "\(value) · \(String(format: loc("replayOfWallFmt"), tl.humanWaitPercent))")
            }
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            PilaType.label.text(label, language: loc.language).foregroundStyle(theme.pila.inkMuted)
            PilaType.value.text(value, language: loc.language)
        }.fixedSize().frame(height: 17)
    }
}

private extension ReplayPlaybackState {
    var isScrubbingPila: Bool {
        if case .scrubbing = playPhase { return true }
        return false
    }
}

private struct PilaReplayBars: View, Equatable {
    let track: ReplayTrack
    let episodes: [ReplayEpisode]?
    let duration: Double
    let dimmed: Bool
    @Environment(\.agyTheme) private var theme

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.duration == rhs.duration && lhs.dimmed == rhs.dimmed &&
            lhs.track == rhs.track && lhs.episodes == rhs.episodes
    }

    var body: some View {
        Canvas { ctx, size in
            guard duration > 0 else { return }
            func render(_ kind: PilaReplayBand, _ start: Double, _ end: Double, synthetic: Bool) {
                let x = size.width * CoreKit.clamp01(start / duration)
                let width = min(size.width - x, max(2, size.width * end / duration - x))
                guard width > 0 else { return }
                var layer = ctx
                if dimmed || synthetic { layer.opacity = 0.35 }
                kind.draw(&layer, rect: CGRect(x: x, y: size.height / 2 - 4.5, width: width, height: 9), ink: theme.pila)
            }
            if let episodes {
                for group in episodes {
                    render(.episode(group), group.startSec, group.endSec, synthetic: track.isSyntheticManifestOnly)
                }
            } else {
                for span in track.segments {
                    render(.segment(span), span.startSec, span.endSec,
                           synthetic: track.isSyntheticManifestOnly || span.isSyntheticManifestOnly)
                }
            }
        }
    }
}

private struct PilaReplayEvent {
    let label, interval, detail: String
    let alert: Bool

    init(span: ReplaySegment?, episode: ReplayEpisode?, loc: Localizer) {
        func clocks(_ start: Double, _ end: Double) -> String {
            "\(ReplayLogic.formatClock(start)) / \(ReplayLogic.formatClock(end))"
        }
        let kind: PilaReplayBand
        let error: Bool
        if let episode {
            kind = .episode(episode)
            error = false
            interval = clocks(episode.startSec, episode.endSec)
            let digest = formatEpisodeDigestLine(episode: episode, loc: loc)
            detail = kind == .humanWait ? PilaType.uppercase(formatWaitKPI(episode.durationSec)) :
                (digest.isFallback ? "—" : digest.text)
        } else if let span {
            kind = .segment(span)
            error = kind == .retry && span.kind != .retryLoop
            interval = clocks(span.startSec, span.endSec)
            let digest = formatSegmentDigestLine(segment: span, loc: loc)
            detail = kind == .humanWait ? PilaType.uppercase(formatWaitKPI(span.durationSec)) :
                (digest.isFallback ? span.label ?? "—" : digest.text)
        } else {
            (label, interval, detail, alert) = ("—", "—", "—", false)
            return
        }
        alert = kind == .retry || kind == .wait
        label = loc(error ? "pilaLiveError" : kind == .wait ? "pilaPhaseGate" : kind.labelKey)
    }
}

private struct PilaReplayRuler: View {
    typealias Kind = PilaReplayPhaseRulerLayout.Kind
    let track: ReplayTrack
    let layout: PilaReplayPhaseRulerLayout?
    let span: ReplaySegment?
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    private func duration(_ seconds: Double) -> String {
        if seconds < 0.001 { return "<1MS" }
        if seconds < 0.1 { return String(format: "%.0fMS", seconds * 1000) }
        return String(format: "%.1fS", seconds)
    }

    private func label(_ kind: Kind) -> String {
        switch kind {
        case .ttft: loc("pilaPhaseTTFT")
        case .decode: loc("pilaPhaseDecode")
        case .tool: loc("pilaPhaseTool")
        case .gateWait: loc("pilaPhaseGate")
        }
    }

    private func mark(_ kind: Kind, _ point: CGPoint, _ ctx: inout GraphicsContext) {
        let dot = Path(ellipseIn: pilaCircle(point.x, point.y, 4))
        let ink = theme.pila.ink
        func stroke(_ dx: CGFloat, _ dy: CGFloat) {
            ctx.strokeLine(CGPoint(x: point.x - dx, y: point.y - dy),
                           CGPoint(x: point.x + dx, y: point.y + dy), color: ink, lineWidth: 0.85)
        }
        switch kind {
        case .ttft: ctx.stroke(dot, with: .color(ink), lineWidth: 0.75)
        case .decode: ctx.fill(dot, with: .color(ink))
        case .tool:
            stroke(3, 0)
            stroke(0, 3)
        case .gateWait: stroke(1.6, -3)
        }
    }

    private var phases: [(Kind, Double)] {
        let a = track.anatomy
        let ttft: Double = a?.ttftSec ?? span?.ttftSec ?? 0
        let decode: Double = a?.decodeSec ?? span?.decodeSec ?? 0
        let tool: Double = a?.toolSec ?? 0
        let gateWait: Double = a?.gateWaitSec ?? 0
        let all: [(Kind, Double)] = [
            (.ttft, ttft),
            (.decode, decode),
            (.tool, tool),
            (.gateWait, gateWait),
        ]
        return all.filter { $0.1.isFinite && $0.1 > 0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let layout {
                HStack(spacing: 12) {
                    Canvas { ctx, size in
                        let pitch = size.width / Double(layout.tickBudget)
                        for phase in layout.segments {
                            for i in 0..<phase.tickCount {
                                let x = (Double(phase.firstTickIndex + i) + 0.5) * pitch
                                mark(phase.kind, CGPoint(x: x, y: size.height / 2), &ctx)
                            }
                        }
                    }
                    .frame(height: 9)
                    .accessibilityHidden(true)
                    PilaType.label.text(loc("pilaLiveRecorded"), language: loc.language).foregroundStyle(theme.pila.inkMuted)
                    PilaType.value.text(duration(layout.recordedTotalSec)).fixedSize()
                }.frame(height: 17)
            }
            PilaFlowLayout(spacing: 9) {
                ForEach(phases, id: \.0) { kind, seconds in
                    HStack(spacing: 3) {
                        if layout != nil {
                            Canvas { ctx, _ in mark(kind, CGPoint(x: 4, y: 4), &ctx) }
                                .frame(width: 8, height: 8).accessibilityHidden(true)
                        }
                        PilaType.label.text(label(kind), language: loc.language).foregroundStyle(theme.pila.inkMuted)
                        PilaType.value.text(duration(seconds))
                    }.frame(height: 17)
                }
                if let a = track.anatomy, a.thinkingTokens > 0 {
                    PilaType.value.text("\(loc("pilaLiveThink")) \(String(format: "%.0f%%", a.thinkingShare * 100))",
                                        language: loc.language).frame(height: 17)
                }
            }
        }
    }
}
