import Foundation

public enum SlideDirection: Int, Equatable, Sendable { case forward = 1, backward = -1 }

public struct TabTransitionState<ID: Hashable & Sendable>: Equatable, Sendable {
    public private(set) var activeId: ID
    public private(set) var direction: SlideDirection
    public init(initial: ID, direction: SlideDirection = .forward) { (self.activeId, self.direction) = (initial, direction) }

    @discardableResult
    public mutating func transition(to next: ID, in orderedIds: [ID]) -> SlideDirection? {
        guard next != activeId else { return nil }
        if let oldIdx = orderedIds.firstIndex(of: activeId), let newIdx = orderedIds.firstIndex(of: next) {
            direction = newIdx >= oldIdx ? .forward : .backward
        } else {
            direction = .forward
        }
        activeId = next
        return direction
    }
}

public enum PanelHeightPhase: Equatable, Sendable { case unmeasured, measured }

public struct PanelHeightUpdate: Equatable, Sendable {
    public let height: Double
    public let animate: Bool
    public init(height: Double, animate: Bool) { (self.height, self.animate) = (height, animate) }
}

public struct PanelHeightState<Key: Hashable & Sendable>: Equatable, Sendable {
    public static var defaultMaxMemoryEntries: Int { 64 }

    public private(set) var activeKey: Key
    public private(set) var currentHeight: Double
    public private(set) var phase: PanelHeightPhase = .unmeasured
    public private(set) var memory: [Key: Double]
    public let maxMemoryEntries: Int
    private var memoryOrder: [Key]

    public init(
        initialKey: Key,
        defaultHeight: Double = 460.0,
        memory: [Key: Double] = [:],
        maxMemoryEntries: Int = 64
    ) {
        let cap = max(1, maxMemoryEntries)
        self.maxMemoryEntries = cap
        let safeDefault = (defaultHeight.isFinite && defaultHeight > 1.0) ? defaultHeight : 460.0
        var cleanMem = memory.filter { $0.value.isFinite && $0.value > 1.0 }
        var order = Array(cleanMem.keys)
        if order.count > cap {
            var keep: [Key] = []
            keep.reserveCapacity(cap)
            if cleanMem[initialKey] != nil { keep.append(initialKey) }
            for k in order where k != initialKey && keep.count < cap {
                keep.append(k)
            }
            let keepSet = Set(keep)
            cleanMem = cleanMem.filter { keepSet.contains($0.key) }
            order = keep
        }
        self.activeKey = initialKey
        self.memory = cleanMem
        self.memoryOrder = order
        self.currentHeight = cleanMem[initialKey] ?? safeDefault
    }
    public mutating func recordMeasurement(for key: Key, height: Double, allowsAnimation: Bool = true,
                                           remember: Bool = true) -> PanelHeightUpdate? {
        guard height.isFinite, height > 1.0 else { return nil }
        let norm = allowsAnimation ? height : ceil(height)
        if remember {
            memory[key] = norm
            touchMemoryKey(key)
        }
        guard key == activeKey else { return nil }
        let wasMeasured = phase == .measured
        phase = .measured
        guard abs(norm - currentHeight) > 0.5 else { return nil }
        currentHeight = norm
        return PanelHeightUpdate(height: norm, animate: allowsAnimation && wasMeasured)
    }
    public mutating func switchKey(to nextKey: Key, allowsAnimation: Bool = true) -> PanelHeightUpdate? {
        activeKey = nextKey
        guard let remembered = memory[nextKey], remembered.isFinite, remembered > 1.0 else { return nil }
        touchMemoryKey(nextKey)
        let target = allowsAnimation ? remembered : ceil(remembered)
        guard abs(target - currentHeight) > 0.5 else { return nil }
        currentHeight = target
        return PanelHeightUpdate(height: target, animate: allowsAnimation && phase == .measured)
    }
    private mutating func touchMemoryKey(_ key: Key) {
        if let idx = memoryOrder.firstIndex(of: key) {
            memoryOrder.remove(at: idx)
        }
        memoryOrder.append(key)
        while memory.count > maxMemoryEntries, let evictIdx = memoryOrder.firstIndex(where: { $0 != activeKey && $0 != key }) ?? memoryOrder.indices.first {
            let victim = memoryOrder.remove(at: evictIdx)
            memory.removeValue(forKey: victim)
        }
    }
}

public enum PanelHeightBudget {
    public static let notchMaxWindowHeight = 860.0
    public static let menuBarMaxPanelHeight = 820.0
    public static let minContentHeight = 220.0

    public static func maxContentHeight(hostAvailableHeight: Double, isNotch: Bool, notchClosedHeight: Double = 0, hasUpdateBanner: Bool = false) -> Double {
        let safeHost = (hostAvailableHeight.isFinite && hostAvailableHeight > 0) ? hostAvailableHeight : 900.0
        let nonHeaderChrome = 94.0 + (hasUpdateBanner ? 36.0 : 0.0)
        if isNotch {
            let rowHeight = max(28.0, notchClosedHeight.isFinite ? notchClosedHeight : 0)
            let chrome = rowHeight + 4.0 + 14.0 + nonHeaderChrome
            return max(minContentHeight, floor(min(safeHost, notchMaxWindowHeight) - chrome))
        }
        return max(minContentHeight, floor(min(safeHost - 24.0, menuBarMaxPanelHeight) - (38.0 + nonHeaderChrome)))
    }
}

public enum TelemetryAnimationGate {
    public static func shouldAnimate(active: Bool = true, panelVisible: Bool, reduceMotion: Bool, staticRender: Bool) -> Bool {
        active && panelVisible && !reduceMotion && !staticRender
    }
}

/// II-1. Track D supplies E-level measurements of the bare labels once per
/// language and tab count. Only the gaps stretch. Slot origins are local to
/// the 352pt content strip, whose leading edge is x = 34 in the panel.
struct PilaTabLayout: Equatable, Sendable {
    enum Style: CaseIterable, Sendable { case indexed, labels, short }

    static let indexWidth = 14.0
    static let indexGap = 4.0
    static let minSpacing = 12.0
    static let liveReservation = " · 99+"

    struct Width: Equatable, Sendable {
        let label, short, liveSuffix: Double

        init(label: Double, short: Double, liveSuffix: Double = 0) {
            self.label = ceil(label)
            self.short = ceil(short)
            self.liveSuffix = ceil(liveSuffix)
        }

        func total(_ style: Style) -> Double {
            liveSuffix + (style == .indexed ? indexWidth + indexGap : 0) + (style == .short ? short : label)
        }
    }

    struct Slot: Equatable, Sendable {
        let x, nameX, width, nameWidth, suffixWidth: Double
        var maxX: Double { x + width }
    }

    struct Item: Equatable, Sendable {
        let slot: Slot
        let selected: Bool
        let suffix: String
        let alertCenterX: Double?
    }

    /// Adornments are projected after layout and never enter the width inputs.
    func items(selected: Int, liveCount: Int, hasAlert: Bool) -> [Item] {
        let right = min(352, slots.last?.maxX ?? 0)
        return slots.enumerated().map { index, slot in
            let live = slot.suffixWidth > 0
            let showAlert = live && hasAlert && index != selected
            let count = liveCount > 99 ? "99+" : String(liveCount)
            return Item(slot: slot, selected: index == selected,
                        suffix: live && liveCount > 0 ? " · " + count : "",
                        alertCenterX: showAlert ? min(slot.maxX + 2, right) : nil)
        }
    }

    let style: Style
    let spacing: Double
    let intrinsic: Double
    let slots: [Slot]

    init(_ items: [Width], available: Double = 352) {
        let width = max(0, available)
        let gaps = Double(max(0, items.count - 1))
        let style = Style.allCases.first { candidate in
            items.reduce(0) { $0 + $1.total(candidate) } + gaps * Self.minSpacing <= width
        } ?? .short
        self.style = style
        intrinsic = items.reduce(0) { $0 + $1.total(style) }
        let gap = gaps > 0 ? max(0, width - intrinsic) / gaps : 0
        spacing = gap
        var origin = 0.0
        slots = items.map { item in
            let span = item.total(style)
            defer { origin += span + gap }
            return Slot(x: origin, nameX: origin + (style == .indexed ? Self.indexWidth + Self.indexGap : 0),
                        width: span, nameWidth: style == .short ? item.short : item.label,
                        suffixWidth: item.liveSuffix)
        }
    }
}

struct PilaNotchEars: Equatable, Sendable {
    static let lowerRowWidth = 352.0
    static let lowerRowInnerOriginX = (420 - lowerRowWidth) / 2
    static let lowerRowOuterOriginX = (456 - lowerRowWidth) / 2

    // Leave room for the leading focus ring next to the camera. The
    // selector's own width already includes its 10pt hanging dot.
    static func deckWidth(live: Double, blackBox: Double) -> Double {
        10 + live + 18 + blackBox
    }

    static let deckFocusClearance = 6.0

    let width: Double
    var showsWordmark: Bool { width >= 96 }
    var compactDate: Bool { !showsWordmark }

    func requiresLowerRow(measuredWidth: Double) -> Bool {
        !measuredWidth.isFinite || measuredWidth.rounded(.up) > width
    }

    init(cameraWidth: Double) {
        width = cameraWidth > 0 ? max(0, (456 - (cameraWidth + 12)) * 0.5 - 18) : 160
    }
}

enum PilaBrandStyle {
    static func usesVector(_ source: AgentSource) -> Bool { source == .claudeCode }

    // S1 uses 16pt in the top bar and PLAN detail, 14pt in compact rows.
    static func vectorSize(for matrixSize: Double) -> Double {
        matrixSize == 18 || matrixSize == 20 ? 16 : 14
    }
}

/// The two S1 rendering paths share the same selection and activity marks.
struct PilaBrandButtonState: Equatable, Sendable {
    enum Ink: Sendable { case ink, inkQuiet, inkFaint }
    static let target = 24.0
    static let busyX = 21.0, busyY = 3.0, busyDiameter = 4.0
    static let underlineY = 22.5, underlineWidth = 10.0, underlineHeight = 1.0

    let ink: Ink
    let underlined: Bool
    let busy: Bool

    init(enabled: Bool, selected: Bool, highlighted: Bool, busy: Bool) {
        underlined = enabled && selected
        ink = !enabled ? .inkFaint : (selected || highlighted ? .ink : .inkQuiet)
        self.busy = busy
    }
}

enum PilaPlanDetail {
    static func expandedSource(_ source: AgentSource?, mode: TelemetryVisualMode, onPlan: Bool) -> AgentSource? {
        mode == .pila && onPlan ? source : nil
    }

    @discardableResult
    static func dismiss(_ source: inout AgentSource?) -> Bool {
        guard source != nil else { return false }
        source = nil
        return true
    }
}
