import Foundation

// MARK: - Live path

public enum PilaLiveStatusTone: String, Hashable, Sendable {
    case error, waiting, running, done, idle

    fileprivate var priority: Int {
        switch self {
        case .error: return 0
        case .waiting: return 1
        case .running: return 2
        case .done: return 3
        case .idle: return 4
        }
    }

    var breathes: Bool { self == .running || self == .waiting }

    fileprivate var isActive: Bool { self == .error || self == .waiting || self == .running }

    fileprivate static func tone(_ item: DelegationItem) -> Self {
        if item.urgency == .error || item.state.isFault { return .error }
        if item.urgency != .none || item.liveStatus == .waiting || item.state.needsParentInput { return .waiting }
        if item.isRunningOrStalled { return .running }
        return item.state == .done ? .done : .idle
    }

    fileprivate static func tone(_ group: LiveRootGroupProjection) -> Self {
        let session = group.session
        let urgency = max(session.effectiveBubbledUrgency, group.orphanDelegation?.urgency ?? .none)
        if session.hasError || urgency == .error { return .error }
        if session.needsAttention || urgency != .none { return .waiting }
        if session.status == .busy { return .running }
        return group.isDoneUnseen ? .done : .idle
    }
}

public struct PilaLivePathInput: Equatable, Sendable {
    public let projection: LiveProjection
    public let selectedRowKey: LiveRowKey?
    public let expandedParentKeys: Set<SessionKey>
    public let liveTPS: LiveTPSSnapshot
    public let titlesByKey: [SessionKey: String]

    func title(for group: LiveRootGroupProjection) -> String {
        CoreKit.nonEmpty(titlesByKey[group.id]) ?? CoreKit.nonEmpty(group.session.title) ?? group.workspaceLabel
    }

    func delegationTitle(for item: DelegationItem) -> String {
        let snapshotTitle = item.childSessionKey.flatMap { CoreKit.nonEmpty(titlesByKey[$0]) }
        return snapshotTitle ?? item.title ?? item.liveActivity ?? CoreKit.nonEmpty(item.key.jobId) ?? item.childSource.displayName
    }

    func delegationDisplay(for item: DelegationItem) -> (title: String, detail: String?) {
        let title = delegationTitle(for: item)
        var parts = [String]()
        for case let part? in [item.errorSummary, item.phaseCue, item.waitingToolName, item.liveActivity]
            where part != title && !parts.contains(part) {
            parts.append(part)
        }
        return (title, parts.isEmpty ? nil : parts.joined(separator: " · "))
    }

    public init(projection: LiveProjection, selectedRowKey: LiveRowKey? = nil,
                expandedParentKeys: Set<SessionKey> = [], liveTPS: LiveTPSSnapshot = .idle,
                titlesByKey: [SessionKey: String] = [:]) {
        self.projection = projection
        self.selectedRowKey = selectedRowKey
        self.expandedParentKeys = expandedParentKeys
        self.liveTPS = liveTPS
        self.titlesByKey = titlesByKey
    }
}

public enum PilaLiveNodeIdentity: Hashable, Sendable {
    case root(sessionKey: SessionKey)
    case delegation(delegationKey: DelegationKey, parentSessionKey: SessionKey, childSessionKey: SessionKey?)

    fileprivate var order: (Int, String, String, Int) {
        switch self {
        case .root(let key): return (0, key.source.rawValue, key.rawId, 0)
        case .delegation(let key, _, _): return (1, key.childSource.rawValue, key.jobId, key.round)
        }
    }
}

public struct PilaLivePathNode: Hashable, Sendable {
    public let rowKey: LiveRowKey
    public let identity: PilaLiveNodeIdentity
    public let indexLabel, title: String
    public let statusTone: PilaLiveStatusTone
    public let xNorm, yNorm: Double
    public let isPrimaryAccent, isSelected: Bool
}

public struct PilaLiveHalftoneDot: Hashable, Sendable {
    public let xNorm, yNorm, radiusNorm, density: Double
}

public struct PilaLivePathLayout: Hashable, Sendable {
    public let visibleNodes: [PilaLivePathNode]
    public let overflowCount, totalCandidateCount: Int
    public let primaryAccentTone: PilaLiveStatusTone?

    private struct Candidate: Equatable, Sendable {
        let key: LiveRowKey
        let identity: PilaLiveNodeIdentity
        let title: String
        let tone: PilaLiveStatusTone
    }

    public static func build(input: PilaLivePathInput) -> Self {
        let p = input.projection
        // The projection already applies source, filter, expansion and child pinning rules.
        var candidates = p.orderedRowKeys.compactMap { row -> Candidate? in
            switch row {
            case .root(let key):
                guard let group = p.rootGroupByKey[key] else { return nil }
                return Candidate(key: row, identity: .root(sessionKey: key),
                                 title: input.title(for: group),
                                 tone: .tone(group))
            case .delegation(let key):
                guard let item = p.delegationByKey[key], let parent = p.parentKeyByRowKey[row] else { return nil }
                let id = PilaLiveNodeIdentity.delegation(delegationKey: key, parentSessionKey: parent,
                                                         childSessionKey: item.childSessionKey)
                return Candidate(key: row, identity: id, title: input.delegationTitle(for: item),
                                 tone: .tone(item))
            case .more: return nil
            }
        }
        candidates.sort { a, b in
            if a.tone != b.tone { return a.tone.priority < b.tone.priority }
            return a.identity.order < b.identity.order
        }
        var visible = Array(candidates.prefix(5))
        if let selected = input.selectedRowKey, let pin = candidates.dropFirst(5).first(where: { $0.key == selected }) {
            visible[4] = pin
        }
        let primary = visible.first { $0.key == input.selectedRowKey && $0.tone.isActive }
            ?? visible.first { $0.tone.isActive }
        // Route follows the angled turns of the Path reference. Short routes stay centered.
        let anchors: [(Double, Double)]
        switch visible.count {
        case 0: anchors = []
        case 1: anchors = [(0.50, 0.50)]
        case 2: anchors = [(0.28, 0.67), (0.72, 0.33)]
        case 3: anchors = [(0.18, 0.58), (0.72, 0.35), (0.46, 0.82)]
        case 4: anchors = [(0.16, 0.55), (0.45, 0.47), (0.31, 0.14), (0.79, 0.21)]
        default: anchors = [(0.16, 0.50), (0.45, 0.46), (0.31, 0.14), (0.79, 0.17), (0.46, 0.84)]
        }
        let nodes = visible.enumerated().map { index, candidate in
            PilaLivePathNode(rowKey: candidate.key, identity: candidate.identity, indexLabel: "0\(index + 1)",
                             title: candidate.title, statusTone: candidate.tone,
                             xNorm: anchors[index].0, yNorm: anchors[index].1,
                             isPrimaryAccent: candidate.key == primary?.key, isSelected: candidate.key == input.selectedRowKey)
        }
        return Self(visibleNodes: nodes, overflowCount: candidates.count - nodes.count,
                    totalCandidateCount: candidates.count, primaryAccentTone: primary?.tone)
    }

    /// The field spans the entire pane. Radius is expressed as a fraction of a grid pitch.
    public func halftoneGrid(cols: Int, rows: Int) -> [PilaLiveHalftoneDot] {
        guard cols > 1, rows > 1, cols <= 1_000_000 / rows else { return [] }
        var dots = [PilaLiveHalftoneDot]()
        dots.reserveCapacity(cols * rows)
        for row in 0..<rows {
            let y = Double(row) / Double(rows - 1)
            for col in 0..<cols {
                let x = Double(col) / Double(cols - 1)
                var density = 0.0
                for node in visibleNodes {
                    let dx = (x - node.xNorm) / 0.10
                    let dy = (y - node.yNorm) / 0.135
                    density += exp(-0.5 * (dx * dx + dy * dy))
                }
                density = min(1, density)
                dots.append(.init(xNorm: x, yNorm: y, radiusNorm: (0.85 + 1.75 * density) / 5.5, density: density))
            }
        }
        return dots
    }
}

// MARK: - Contact physics

public struct PilaMetaballSpec: Hashable, Sendable {
    public let r1, r2, distanceRatio, halfNeckRatio, holeRatio, tiltDegrees: Double

    public init(r1: Double = 6.5, r2: Double = 6.2, distanceRatio: Double = 3.65,
                halfNeckRatio: Double = 0.36, holeRatio: Double = 0.13, tiltDegrees: Double = -22) {
        self.r1 = r1
        self.r2 = r2
        self.distanceRatio = distanceRatio
        self.halfNeckRatio = halfNeckRatio
        self.holeRatio = holeRatio
        self.tiltDegrees = tiltDegrees
    }
}

public struct PilaMetaballGeometry: Hashable, Sendable {
    public struct Cubic: Hashable, Sendable {
        public let start, control1, control2, end: PilaPoint2D
    }

    public let center1, center2: PilaPoint2D
    public let r1, r2, distance, halfNeck, holeRadius1, holeRadius2: Double
    public let upper, lower: Cubic?
    public var hasBridge: Bool { upper != nil && lower != nil }

    /// Origin at the midpoint of the two centers, positive y down.
    public static func solve(_ spec: PilaMetaballSpec = .init()) -> Self {
        func bounded(_ value: Double, _ limit: Double) -> Double {
            value.isFinite ? min(limit, max(0, value)) : 0
        }
        let r1 = bounded(spec.r1, 1e6)
        let r2 = bounded(spec.r2, 1e6)
        let mean = (r1 + r2) / 2
        let d = mean * bounded(spec.distanceRatio, 1e6)
        let neck = mean * bounded(spec.halfNeckRatio, 1)
        let hole = bounded(spec.holeRatio, 1)
        let angle = spec.tiltDegrees.isFinite ? spec.tiltDegrees.truncatingRemainder(dividingBy: 360) * .pi / 180 : 0
        let c = cos(angle), s = sin(angle)
        func point(_ x: Double, _ y: Double) -> PilaPoint2D {
            .init(x: x * c - y * s, y: x * s + y * c)
        }
        // Equal contact heights give a horizontal tangent at t=1/2. Solving the
        // cubic midpoint for the two handles fixes the waist exactly at neck.
        func bridge(sign: Double) -> Cubic? {
            let y = min(r1, r2) * 0.68
            guard d > r1 + r2, d <= mean * 6, neck > 0, neck < y, y > 1e-9 else { return nil }
            let cy = (4 * neck - y) / 3
            let x1 = sqrt(r1 * r1 - y * y), x2 = sqrt(r2 * r2 - y * y)
            let a = x1 - d / 2, b = d / 2 - x2
            // The radius vector is perpendicular to each Bezier handle.
            let u = a + (y - cy) * y / x1
            let v = b - (y - cy) * y / x2
            guard u < v else { return nil }
            return Cubic(start: point(a, sign * y), control1: point(u, sign * cy),
                         control2: point(v, sign * cy), end: point(b, sign * y))
        }
        return Self(center1: point(-d / 2, 0), center2: point(d / 2, 0), r1: r1, r2: r2, distance: d,
                    halfNeck: neck, holeRadius1: r1 * hole, holeRadius2: r2 * hole,
                    upper: bridge(sign: -1), lower: bridge(sign: 1))
    }
}

// MARK: - Chromatic halftone mist

public struct PilaLiveMistBead: Hashable, Sendable {
    public let sampleIndex: Int
    public let xNorm, valueNorm, rampMix: Double
    public let isLatest: Bool
}

public struct PilaLiveMistDot: Hashable, Sendable {
    public let x, y, diameter, density: Double
    public let chromaticOpacity, rampMix, mintSpillOpacity: Double
}

public struct PilaLiveHalftoneMistLayout: Hashable, Sendable {
    public let samples, slopes: [Double]
    public let currentTPS, peakSampleTPS, mintSpillRadiusPt: Double
    public let isActive: Bool
    public var isFlat: Bool { !isActive }
    public let frontierSampleCount, frontierStartIndex: Int
    public let frontierBeads: [PilaLiveMistBead]
    public let geometryDigest: UInt64

    public static func build(snapshot: LiveTPSSnapshot, isStale: Bool = false, capacity: Int = 20,
                             frontierSampleCount: Int = 4, mintSpillRadiusPt: Double = 16) -> Self {
        func rate(_ value: Double) -> Double { value.isFinite ? max(0, value) : 0 }
        let snapshot = isStale ? .idle : snapshot.pilaPresentation
        let samples = snapshot.sparkline.suffix(min(20, max(1, capacity))).map(rate)
        let peak = samples.max() ?? 0
        let current = rate(snapshot.currentTPS)
        // A single positive observation is a bead at the right edge with a constant crest.
        let active = snapshot.isWorking && !snapshot.isPrefillThinking && current > 0 && peak > 0
        let count = min(20, max(1, frontierSampleCount))
        let start = max(0, samples.count - count)
        let spill = min(16, max(12, mintSpillRadiusPt))
        var slopes = Array(repeating: 0.0, count: samples.count)
        for j in samples.indices.dropFirst().dropLast() {
            let a = samples[j] - samples[j - 1]
            let b = samples[j + 1] - samples[j]
            guard a != 0, b != 0, a.sign == b.sign else { continue }
            // Harmonic mean 2ab/(a+b), factored to avoid overflow at extreme finite rates.
            let small = abs(a) < abs(b) ? a : b
            let large = abs(a) < abs(b) ? b : a
            slopes[j] = small / (0.5 + 0.5 * (small / large))
        }
        let last = samples.count - 1
        var beads: [PilaLiveMistBead] = []
        var digest = PilaGeometryDigest()
        digest.combine(active)
        // Flat artwork has no dependency on the stale history or readout.
        if active {
            beads.reserveCapacity(samples.count - start)
            for i in start..<samples.count {
                let x = last > 0 ? Double(i) / Double(last) : 1
                let mix = ramp(Double(i), start: start, count: count)
                beads.append(PilaLiveMistBead(sampleIndex: i, xNorm: x, valueNorm: samples[i] / peak,
                                             rampMix: mix, isLatest: i == last))
            }
            digest.combine(count)
            digest.combine(spill)
            for sample in samples { digest.combine(sample) }
        }
        return Self(samples: samples, slopes: slopes, currentTPS: current, peakSampleTPS: peak,
                    mintSpillRadiusPt: spill, isActive: active, frontierSampleCount: count, frontierStartIndex: start,
                    frontierBeads: beads, geometryDigest: digest.value)
    }

    public func interpolatedRate(atSamplePosition t: Double) -> Double {
        guard isActive else { return 0 }
        let last = samples.count - 1
        let position = min(Double(last), max(0, t))
        let i = Int(position)
        let u = position - Double(i)
        guard i < last, u > 0 else { return samples[i] }
        let y0 = samples[i], y1 = samples[i + 1]
        let blend = u * u * (3 - 2 * u)
        let tangent = (1 - u) * slopes[i] - u * slopes[i + 1]
        let value = (1 - blend) * y0 + blend * y1 + u * (1 - u) * tangent
        // Enforce the closed interval even at floating-point rounding boundaries.
        return min(max(y0, y1), max(min(y0, y1), value))
    }

    public func normalizedCrest(atNormalizedX xNorm: Double) -> Double {
        guard isActive else { return 0 }
        let t = min(1, max(0, xNorm)) * Double(samples.count - 1)
        return min(1, max(0, interpolatedRate(atSamplePosition: t) / peakSampleTPS))
    }

    private static func ramp(_ t: Double, start: Int, count: Int) -> Double {
        min(1, max(0, (t - Double(start)) / Double(max(1, count - 1))))
    }

    public func frontierChromaticWeight(atSamplePosition t: Double) -> (fade: Double, rampMix: Double) {
        guard isActive else { return (0, 0) }
        let fade = min(1, max(0, (t - Double(frontierStartIndex - 1)) / 0.95))
        return (fade, Self.ramp(t, start: frontierStartIndex, count: frontierSampleCount))
    }

    public func mintSpillWeight(distancePt: Double) -> Double {
        guard isActive else { return 0 }
        return min(1, max(0, (mintSpillRadiusPt - distancePt) / 7))
    }

    /// Includes the last partial row and column for clipping at the die-cut edges.
    public func sampleGrid(width: Double, height: Double, pitch: Double = 5.2) -> [PilaLiveMistDot] {
        guard width > 0, height > 0, pitch > 0, pitch.isFinite else { return [] }
        let columns = ceil(width / pitch) + 1
        let rows = ceil(height / pitch) + 1
        // Reject unrenderable grids before converting to Int or allocating the field.
        guard columns * rows <= 1_000_000 else { return [] }
        let xEnd = width - 12
        let yEnd = height * (0.91 - 0.77 * normalizedCrest(atNormalizedX: 1))
        var dots = [PilaLiveMistDot]()
        dots.reserveCapacity(Int(columns) * Int(rows))
        for col in 0..<Int(columns) {
            let x = 0.8 + Double(col) * pitch
            let xNorm = xEnd > 4 ? min(1, max(0, (x - 4) / (xEnd - 4))) : 1
            let t = xNorm * Double(max(0, samples.count - 1))
            let v = normalizedCrest(atNormalizedX: xNorm)
            let crest = height * (0.91 - 0.77 * v)
            let weight = frontierChromaticWeight(atSamplePosition: t)
            for row in 0..<Int(rows) {
                let y = Double(row) * pitch
                let dy = y - crest
                let dist = dy / (dy < 0 ? 13 + 5 * v : 19 + 14 * v)
                let density = (0.73 + 0.27 * v) * exp(-0.5 * dist * dist)
                let halo = weight.fade > 0 && x <= xEnd + 1 ? weight.fade * exp(-pow(dy / 9, 2)) : 0
                let spill = isActive && abs(x - xEnd) < mintSpillRadiusPt
                    ? mintSpillWeight(distancePt: hypot(x - xEnd, y - yEnd)) : 0
                dots.append(.init(x: x, y: y, diameter: 0.96 + 3.85 * density, density: density,
                                  chromaticOpacity: halo, rampMix: weight.rampMix, mintSpillOpacity: 0.96 * spill))
            }
        }
        return dots
    }
}

// MARK: - Independent throughput and session topology

public struct PilaThroughputBar: Hashable, Sendable {
    public let index: Int
    public let tps, heightFraction: Double
    public let isFrontier: Bool
}

public struct PilaThroughputBarsLayout: Hashable, Sendable {
    public let bars: [PilaThroughputBar]
    public let capacity: Int
    public let currentTPS, peakTPS, maxBarTPS: Double
    public let frontierIndex: Int?
    public let isWorking, isPrefillThinking, isObserved, isFilteredScope: Bool
    public let geometryDigest: UInt64

    public static func build(snapshot: LiveTPSSnapshot, isFilteredScope: Bool = false, capacity: Int = 20) -> Self {
        let snapshot = snapshot.pilaPresentation
        func rate(_ value: Double) -> Double { value.isFinite ? max(0, value) : 0 }
        let limit = min(20, max(1, capacity))
        let current = rate(snapshot.currentTPS)
        let generating = snapshot.isWorking && !snapshot.isPrefillThinking && current > 0
        let samples = snapshot.sparkline.suffix(limit).map(rate)
        let peak = samples.max() ?? 0
        let frontier = generating && (samples.last ?? 0) > 0 ? samples.count - 1 : nil
        var digest = PilaGeometryDigest()
        digest.combine(limit)
        let bars = samples.enumerated().map { index, tps in
            digest.combine(tps)
            return PilaThroughputBar(index: index, tps: tps, heightFraction: peak > 0 ? tps / peak : 0,
                                     isFrontier: index == frontier)
        }
        return Self(bars: bars, capacity: limit, currentTPS: current, peakTPS: rate(snapshot.peakTPS),
                    maxBarTPS: peak, frontierIndex: frontier, isWorking: snapshot.isWorking,
                    isPrefillThinking: snapshot.isPrefillThinking, isObserved: peak > 0,
                    isFilteredScope: isFilteredScope, geometryDigest: digest.value)
    }
}

public struct PilaTopologyNode: Hashable, Sendable {
    public let rowKey: LiveRowKey?
    public let label: String
    public let source: AgentSource
    public let statusTone: PilaLiveStatusTone
    public let isCrossSource: Bool
    public let childSessionKey: SessionKey?
    public let round: Int?
}

public struct PilaTopologyTrack: Hashable, Sendable {
    public let id: SessionKey
    public let rootRowKey: LiveRowKey?
    public let rootLabel: String
    public let rootSource: AgentSource
    public let rootTone: PilaLiveStatusTone
    public let branches: [PilaTopologyNode]
    public let swarmWorkerCount: Int
    public let isPassthroughCluster: Bool
}

public struct PilaTopologyStripLayout: Hashable, Sendable {
    public let tracks: [PilaTopologyTrack]
    public var shouldShowTopology: Bool { !tracks.isEmpty }
    public let attentionCount, totalActiveRoots: Int
    public let geometryDigest: UInt64

    public static func build(projection: LiveProjection, titlesByKey: [SessionKey: String] = [:]) -> Self {
        let titles = PilaLivePathInput(projection: projection, titlesByKey: titlesByKey)
        var tracks = [PilaTopologyTrack]()
        var digest = PilaGeometryDigest()

        func appendTrack(_ session: SessionInfo, title: String, tone: PilaLiveStatusTone,
                         items: [DelegationItem], relay: Bool) {
            let workers = relay ? 0 : session.swarmWorkerCount
            guard workers > 0 || !items.isEmpty else { return }
            digest.combine(relay)
            digest.combine(session.source.rawValue)
            digest.combine(tone.rawValue)
            digest.combine(workers)
            digest.combine(items.count)
            let branches = items.map { item in
                let status = PilaLiveStatusTone.tone(item)
                digest.combine(item.childSource.rawValue)
                digest.combine(status.rawValue)
                digest.combine(item.round)
                return PilaTopologyNode(rowKey: .delegation(item.key), label: titles.delegationTitle(for: item),
                                        source: item.childSource, statusTone: status,
                                        isCrossSource: session.source != item.childSource,
                                        childSessionKey: item.childSessionKey, round: item.round)
            }
            tracks.append(.init(id: session.sessionKey, rootRowKey: relay ? nil : .root(session.sessionKey),
                                rootLabel: title, rootSource: session.source, rootTone: tone, branches: branches,
                                swarmWorkerCount: workers, isPassthroughCluster: relay))
        }

        let groups = projection.attentionGroups + projection.workspaceSections.flatMap(\.groups)
        let relays = projection.attentionPassthroughRows + projection.workspaceSections.flatMap(\.passthroughRows)
        let clusters = Dictionary(grouping: relays, by: \.parentSessionKey)
        for group in groups {
            // A promoted standalone alert still belongs to its visible parent's track.
            var items = (clusters[group.id]?.map(\.item) ?? []) + group.allChildren
            if let orphan = group.orphanDelegation, !items.contains(where: { $0.key == orphan.key }) {
                items.append(orphan)
            }
            let state = group.originalParentState
            let tone: PilaLiveStatusTone = state.hasError ? .error :
                state.status == .waiting || state.isStalled ? .waiting :
                state.status == .busy ? .running : group.isDoneUnseen ? .done : .idle
            appendTrack(group.session, title: titles.title(for: group), tone: tone, items: items, relay: false)
        }

        // A filtered parent may have children in both attention and workspace sections.
        // Preserve first appearance and never expose a clickable filtered root.
        var visited = projection.visibleRootKeys
        for row in relays where visited.insert(row.parentSessionKey).inserted {
            let items = clusters[row.parentSessionKey]?.map(\.item) ?? []
            appendTrack(row.parentSession, title: row.viaSource.displayName, tone: .idle, items: items, relay: true)
        }
        return Self(tracks: tracks, attentionCount: projection.filterCounts.waiting,
                    totalActiveRoots: projection.filteredLiveCount, geometryDigest: digest.value)
    }
}

public struct PilaLiveOverviewLayout: Hashable, Sendable {
    public let throughput: PilaThroughputBarsLayout
    public let topology: PilaTopologyStripLayout
    public var geometryDigest: UInt64 {
        var digest = PilaGeometryDigest()
        digest.combine(throughput.geometryDigest)
        digest.combine(topology.geometryDigest)
        return digest.value
    }

    public init(throughput: PilaThroughputBarsLayout, topology: PilaTopologyStripLayout) {
        self.throughput = throughput
        self.topology = topology
    }
}

// MARK: - Recorded replay phases

public struct PilaReplayPhaseRulerLayout: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case ttft, decode, tool, gateWait
    }

    public struct Segment: Hashable, Sendable {
        public let kind: Kind
        public let seconds, share: Double
        public let firstTickIndex, tickCount: Int
    }

    public let recordedTotalSec: Double
    public let tickBudget: Int
    public let segments: [Segment]
    public let digest: UInt64

    public static func build(
        ttftSec: Double, decodeSec: Double, toolSec: Double, gateWaitSec: Double,
        isSyntheticTrack: Bool, tickBudget: Int = 28
    ) -> Self? {
        guard !isSyntheticTrack else { return nil }
        let inputs: [(Kind, Double)] = [
            (.ttft, ttftSec), (.decode, decodeSec), (.tool, toolSec), (.gateWait, gateWaitSec)
        ]
        var phases: [(kind: Kind, seconds: Double)] = []
        var total = 0.0
        for (kind, seconds) in inputs where seconds.isFinite && seconds > 0 {
            phases.append((kind, seconds))
            total += seconds
        }
        guard phases.count >= 2, total.isFinite else { return nil }

        let budget = min(32, max(24, tickBudget))
        let drawable = budget - (phases.count - 1)
        // Guarantee each phase one tick. Allocate the rest to the largest
        // shortfall from its full quota, breaking ties in recorded phase order.
        var counts = [Int](repeating: 1, count: phases.count)
        var quotas: [Double] = []
        for phase in phases {
            quotas.append(phase.seconds / total * Double(drawable))
        }
        for _ in phases.count..<drawable {
            var best = 0
            for i in 1..<phases.count {
                if quotas[i] - Double(counts[i]) > quotas[best] - Double(counts[best]) {
                    best = i
                }
            }
            counts[best] += 1
        }

        var digest = PilaGeometryDigest()
        digest.combine(budget)
        var segments: [Segment] = []
        var start = 0
        for i in phases.indices {
            let phase = phases[i]
            let segment = Segment(kind: phase.kind, seconds: phase.seconds, share: phase.seconds / total,
                                  firstTickIndex: start, tickCount: counts[i])
            segments.append(segment)
            start += counts[i] + 1
            digest.combine(phase.kind.rawValue)
            digest.combine(phase.seconds)
            digest.combine(counts[i])
        }
        return Self(recordedTotalSec: total, tickBudget: budget, segments: segments, digest: digest.value)
    }
}

// MARK: - Track C presentation policy

extension LiveTPSSnapshot {
    var pilaStreamCandidate: PilaOrbCandidate? {
        let live = pilaPresentation
        guard live.isWorking, !live.isPrefillThinking, live.currentTPS.isFinite, live.currentTPS > 0,
              live.sparkline.suffix(20).contains(where: { $0.isFinite && $0 > 0 }) else { return nil }
        return .init(id: "live-stream-frontier", role: .focalLamp, priority: .p2, semantic: .mint,
                     faceId: "live.deck.field", cardId: "live.deck")
    }

    var pilaDeckLamp: PilaOrbCandidate {
        if let stream = pilaStreamCandidate { return stream }
        return .init(id: "live-deck-lamp", role: .lamp, priority: .p4,
                     semantic: pilaPresentation.isPrefillThinking ? .blue : .mint,
                     faceId: "live.deck", cardId: "live.deck")
    }

    var pilaFlowValue: String {
        let live = pilaPresentation
        if live.sparkline.isEmpty || live.isPrefillThinking { return "—" }
        guard live.pilaStreamCandidate != nil else { return "0 T/S" }
        let rate = live.currentTPS
        if rate < 0.1 { return "<0.1 T/S" }
        return String(format: rate < 1000 ? "%.1f T/S" : "%.0f T/S", rate)
    }
}

extension LiveRowKey {
    /// Stable across status, hover, expansion, filtering and pass-through.
    var pilaAlertKey: String {
        switch self {
        case .root(let key): "live-root-\(key.source.rawValue)-\(key.rawId)"
        case .delegation(let key): "live-child-\(key.childSource.rawValue)-\(key.round)-\(key.jobId)"
        case .more(let key): "live-more-\(key.source.rawValue)-\(key.rawId)"
        }
    }
}

extension PilaLiveAlert {
    var severity: Int {
        switch self {
        case .error: 4
        case .stalled: 3
        case .confirm, .input: 2
        case .waiting: 1
        }
    }

    func candidate(for row: LiveRowKey, faceId: String, specificity: Int, order: Int) -> PilaOrbCandidate {
        let key = row.pilaAlertKey
        return .init(id: "\(key)-\(specificity)", role: .inline, priority: .p1, semantic: severity >= 3 ? .coral : .rose,
                     faceId: faceId, dedupKey: key, specificity: specificity,
                     rank: severity * 1_000_000 - min(999_999, max(0, order)))
    }
}

enum PilaLiveDetail: String, CaseIterable, Sendable {
    case delegation = "live-delegation-detail"
    case orphan = "live-orphan-detail"

    /// A retained expansion key must not intercept Escape after its row
    /// leaves the active projection (filter, source or round changed).
    func isVisible(in signature: LiveLayoutSignature) -> Bool {
        switch self {
        case .delegation: signature.hasExpandedDetail
        case .orphan: signature.hasExpandedOrphanDetail
        }
    }
}

/// ReplayLogic's legacy .gateWait episode groups *human* gaps. Only a
/// measured gate tool or the anatomy's gateWaitSec evidences a tool gate.
enum PilaReplayBand: String, Equatable, Sendable {
    case work, wait, retry, verify, humanWait

    static func segment(_ segment: ReplaySegment) -> Self {
        if segment.kind == .humanWait { return .humanWait }
        if segment.kind == .retryLoop || segment.isError || segment.errorCount > 0 { return .retry }
        if segment.digest?.gateToolName != nil { return .wait }
        return segment.kind == .verify ? .verify : .work
    }

    static func episode(_ episode: ReplayEpisode) -> Self {
        if episode.kind == .gateWait { return .humanWait }
        if episode.errorCount > 0 { return .retry }
        if episode.digest?.gateToolName != nil { return .wait }
        return episode.kind == .verifyFix ? .verify : .work
    }
}

extension ReplayTimelinePhase {
    func pilaMissionLamp(isLive: Bool) -> PilaOrbCandidate? {
        guard let timeline else { return nil }
        let cursor = isLive && CoreKit.nonNeg(timeline.totalDurationSec) > 0
        return .init(id: cursor ? "replay-live-cursor" : "replay-header-lamp",
                     role: cursor ? .focalLamp : .lamp, priority: cursor ? .p2 : .p4,
                     semantic: isLive ? .blue : .indigo, faceId: "replay.mission", cardId: "replay.mission")
    }
}
