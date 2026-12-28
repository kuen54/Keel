import SwiftUI

// The shared shells own state machines, source attribution, routing and clocks.
// These values are the complete inputs at the page boundary.

/// Revisions identify the data and action epoch rendered on screen. Hover and
/// countdown ticks are deliberately local to the components that display them.
struct PilaRenderContext: Equatable {
    let revision: UInt64
    let effectiveUsageSources: Set<AgentSource>
    let usageFilter: UsageSourceFilter
    let deviceScopeRevision: UInt64
    let theme: AGYTheme.CacheKey
    let language: AppLanguage
}

// MARK: - Shared panel contracts

/// The reducer owns ordering. Invoke callbacks only after popping so that a
/// dismissal may synchronously present another entry, even with the same ID.
final class PilaEscapeStackBox: ObservableObject {
    @Published private(set) var stack = PilaEscapeStack()
    private var actions: [String: () -> Void] = [:]

    func push(id: String, ownerTrack: String = "", dismiss: @escaping () -> Void) {
        actions[id] = dismiss
        stack.push(id: id, ownerTrack: ownerTrack)
    }

    func setUsage(_ layer: PilaUsageEscape, active: Bool, dismiss: @escaping () -> Void) {
        if active { push(id: layer.rawValue, ownerTrack: "track-a", dismiss: dismiss) }
        else { remove(id: layer.rawValue) }
    }

    func remove(id: String) {
        guard actions.removeValue(forKey: id) != nil else { return }
        stack.remove(id: id)
    }

    @discardableResult
    func dismissTop() -> Bool {
        guard let id = stack.top?.id, stack.dismissTop() else { return false }
        let action = actions.removeValue(forKey: id)
        action?()
        return true
    }
}

private enum PilaEscapeEnvironment: EnvironmentKey {
    static let defaultValue: PilaEscapeStackBox? = nil
}

private enum PilaPinnedDayEnvironment: EnvironmentKey {
    static let defaultValue: String? = nil
}

private enum PilaGrantEnvironment: EnvironmentKey {
    static let defaultValue: Set<String> = []
}

// ImageRenderer has no pointer. Only the gallery supplies this explicit
// inspection target. Ordinary static exports never read live hover state.
enum PilaHoverPreview: Equatable {
    case day(String)
    case week(PilaGridCoord)
    case livePreview
    case plan(AgentSource)
}

private enum PilaHoverEnvironment: EnvironmentKey {
    static let defaultValue: PilaHoverPreview? = nil
}

extension EnvironmentValues {
    var pilaHoverPreview: PilaHoverPreview? {
        get { self[PilaHoverEnvironment.self] }
        set { self[PilaHoverEnvironment.self] = newValue }
    }

    var pilaPinnedDay: String? {
        get { self[PilaPinnedDayEnvironment.self] }
        set { self[PilaPinnedDayEnvironment.self] = newValue }
    }

    var pilaEscape: PilaEscapeStackBox? {
        get { self[PilaEscapeEnvironment.self] }
        set { self[PilaEscapeEnvironment.self] = newValue }
    }

    var pilaOrbGrants: Set<String> {
        get { self[PilaGrantEnvironment.self] }
        set { self[PilaGrantEnvironment.self] = newValue }
    }
}

// Frames are measured in points, relative to the rendered root's top left.
// Candidates are deliberately independent of geometry and current TPS.
struct PilaOrbCandidatesKey: PreferenceKey {
    static let defaultValue: [PilaOrbCandidate] = []
    static func reduce(value: inout [PilaOrbCandidate], nextValue: () -> [PilaOrbCandidate]) {
        value.append(contentsOf: nextValue())
    }
}

struct PilaOrbRegistry: PreferenceKey {
    struct Record: Equatable, Codable {
        let id, faceId, semantic: String
        let frame: CGRect
    }

    static let defaultValue: [Record] = []
    static func reduce(value: inout [Record], nextValue: () -> [Record]) {
        value.append(contentsOf: nextValue())
    }
}

enum PilaFaceKind: String, Codable { case register, chart, field }

struct PilaFaceRegistry: PreferenceKey {
    struct Record: Equatable, Codable {
        let id: String
        let frame: CGRect
        let kind: PilaFaceKind
        let tone: PilaCardTone
        let paperRGB: Int
    }

    static let defaultValue: [Record] = []
    static func reduce(value: inout [Record], nextValue: () -> [Record]) {
        value.append(contentsOf: nextValue())
    }
}
