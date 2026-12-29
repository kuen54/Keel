import SwiftUI
import AppKit

// Keep router ownership one level below the shell whose methods the actions
// capture. Otherwise the router retains a copy of its own @StateObject.
struct PilaRouteHost<Lifetime: ObservableObject, Content: View>: View {
    @StateObject private var lifetime: Lifetime
    private let content: (Lifetime) -> Content

    init(_ lifetime: @autoclosure @escaping () -> Lifetime, @ViewBuilder content: @escaping (Lifetime) -> Content) {
        _lifetime = StateObject(wrappedValue: lifetime())
        self.content = content
    }

    var body: some View { content(lifetime) }
}

// MARK: - Panel scope

enum PilaShellMotion {
    static let transition = AnyTransition.asymmetric(
        insertion: .opacity.combined(with: .offset(y: 6)), removal: .opacity
    )
    static let page = Animation.easeOut(duration: 0.18)
}

private struct PilaPanelRoot: ViewModifier {
    let escape: PilaEscapeStackBox
    let limit: Int
    @Environment(\.telemetryStaticRender) private var isStatic
    @State private var lastCandidates: [PilaOrbCandidate] = []
    @State private var orbGrants: Set<String> = []

    func body(content: Content) -> some View {
        Group {
            if isStatic {
                // ImageRenderer supplies grants after its synchronous probe.
                content
            } else {
                content.environment(\.pilaOrbGrants, orbGrants)
                    .onPreferenceChange(PilaOrbCandidatesKey.self) { candidates in
                        guard candidates != lastCandidates else { return }
                        lastCandidates = candidates
                        let nextGrants = PilaOrbBudget.grants(for: candidates, limit: limit)
                        if orbGrants != nextGrants { orbGrants = nextGrants }
                    }
            }
        }
        .environment(\.pilaEscape, escape)
    }
}

extension View {
    @ViewBuilder
    func pilaPanelRoot(store: UsageStore, limit: Int = 4) -> some View {
        if store.visualMode == .pila {
            modifier(PilaPanelRoot(escape: store.pilaEscape, limit: limit))
                .environment(\.pilaPinnedDay, store.pilaPinnedDay)
        } else {
            self
        }
    }
}

extension AppLanguage {
    var pilaCode: String { self == .ja ? "日" : displayName }
}

extension AgentSource {
    var pilaShellGlyph: PilaDotGlyphKind {
        switch self {
        case .antigravity: .brandAntigravity
        case .codex: .brandCodex
        case .claudeCode: .brandClaude
        }
    }
}

private struct PilaChromeButton<Label: View>: View {
    let help: String
    var selected = false
    var enabled = true
    var wash = true
    let action: () -> Void
    @ViewBuilder let label: (Bool) -> Label
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStatic
    @FocusState private var focused: Bool
    @State private var hovered = false

    var body: some View {
        if isStatic {
            label(false)
        } else {
            Button(action: action) {
                label(enabled && (hovered || focused))
                    .contentShape(Rectangle())
                    .background {
                        if enabled && wash && (hovered || focused) {
                            RoundedRectangle(cornerRadius: 6).fill(theme.pila.hoverWash)
                        }
                    }
            }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .focused($focused)
            .focusedValue(\.telemetryAction, true)
            .onExitCommand { focused = false }
            .onHover { hovered = $0 }
            .help(help)
            .accessibilityLabel(Text(verbatim: help))
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}

/// Read the actual line boxes, including their global transforms, only
/// when an ImageRenderer fixture asks for static telemetry.
struct PilaTabOriginRegistry: PreferenceKey {
    enum Element: Hashable {
        case index(Int), name(Int), suffix(Int, String), slot(Int), dot
        case wordmark, sources, context, lowerRow, footerStatus(String)
    }
    static let defaultValue: [Element: CGRect] = [:]
    static func reduce(value: inout [Element: CGRect], nextValue: () -> [Element: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

private extension View {
    @ViewBuilder
    func shellFrame(_ element: PilaTabOriginRegistry.Element, isStatic: Bool) -> some View {
        if isStatic {
            background {
                GeometryReader { proxy in
                    Color.clear.preference(key: PilaTabOriginRegistry.self, value: [element: proxy.frame(in: .global)])
                }
            }
        } else {
            self
        }
    }
}

struct PilaMarkedGlyph: View {
    let kind: PilaDotGlyphKind
    let busy: Bool
    @Environment(\.agyTheme) private var theme

    var body: some View {
        PilaDotGlyph(kind: kind, size: 16)
            .frame(width: 24, height: 24)
            .overlay {
                if busy {
                    Circle().fill(theme.pila.ink).frame(width: 3, height: 3)
                        .position(x: 21, y: 3)
                }
            }
            .accessibilityHidden(true)
    }
}

struct PilaSourceMark: View {
    typealias Metrics = PilaBrandButtonState
    let source: AgentSource
    let state: PilaBrandButtonState
    var useMonochromeFallback = false
    @Environment(\.agyTheme) private var theme

    private var tint: Color {
        switch state.ink {
        case .ink: theme.pila.ink
        case .inkQuiet: theme.pila.inkQuiet
        case .inkFaint: theme.pila.inkFaint
        }
    }

    var body: some View {
        PilaBrandGlyphView(source: source, size: useMonochromeFallback ? 16 : 18,
                           tint: tint, useMonochromeFallback: useMonochromeFallback)
            .frame(width: Metrics.target, height: Metrics.target)
            .overlay {
                if state.underlined {
                    Rectangle().fill(theme.pila.ink)
                        .frame(width: Metrics.underlineWidth, height: Metrics.underlineHeight)
                        .position(x: Metrics.target / 2, y: Metrics.underlineY)
                }
                if state.busy {
                    Circle().fill(theme.pila.ink)
                        .frame(width: Metrics.busyDiameter, height: Metrics.busyDiameter)
                        .position(x: Metrics.busyX, y: Metrics.busyY)
                }
            }
            .accessibilityHidden(true)
    }
}

struct PilaMenuBarReading: View {
    let status: AgentLiveStatusSnapshot
    let scope: CollapsedScopeBadge
    let value: String
    @Environment(\.agyTheme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            PilaMarkedGlyph(kind: .keel, busy: status.anyBusy)
            PilaCompactReading(scope: scope, value: value)
            if status.anyError || status.anyWaiting || status.anyDoneUnseen {
                PilaType.emphasis.text(status.anyError ? "ERR" : (status.anyWaiting ? "WAIT" : "DONE"))
                    .foregroundStyle(theme.pila.ink)
            }
        }
    }
}

private struct PilaSourceStrip: View {
    @ObservedObject var store: UsageStore
    @SessionChrome var sessions: SessionStore
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let summary = store.chromeUsageSplit
        let sources = AgentSource.allCases
        HStack(spacing: 0) {
            ForEach(Array(sources.enumerated()), id: \.element) { index, source in
                if index > 0, let edge = sessions.activeRelayEdges.first(where: {
                    ($0.from == sources[index - 1] && $0.to == source) ||
                    ($0.to == sources[index - 1] && $0.from == source)
                }) {
                    relay(edge, forward: edge.to == source)
                }
                let state = sessions.sourceLiveStatuses[source] ?? AgentLiveIndicatorState(source: source)
                let enabled = store.dataSources.isEnabled(source)
                let selected = store.dataSources.isActive(source)
                let status = store.chromeStatusLabel(state, summary: summary, loc: loc)
                let help = enabled ? String(format: loc("sourceToggleHelpFmt"), source.displayName, status) : source.displayName
                PilaChromeButton(help: help, selected: selected, enabled: enabled, action: {
                    if NSEvent.modifierFlags.contains(.option) { store.soloActiveSource(source) }
                    else { store.toggleActiveSource(source) }
                }) { highlighted in
                    PilaSourceMark(source: source, state: .init(enabled: enabled, selected: selected,
                                                               highlighted: highlighted, busy: state.isBusy))
                }
            }
        }
    }

    private func relay(_ edge: RelayEdge, forward: Bool) -> some View {
        let count = sessions.activeRelayCount(for: edge)
        let help = String(format: loc(count == 1 ? "relayHelpOneFmt" : "relayHelpFmt"),
                          edge.from.shortLabel, edge.to.displayName, count)
        return PilaChromeButton(help: help, action: {
            if !store.dataSources.isActive(edge.from) && !store.dataSources.isActive(edge.to) {
                store.toggleActiveSource(edge.to)
            }
            sessions.deckMode = .live
            store.selectedTab = .session
            sessions.requestRevealRelayEdge(edge)
        }) { _ in
            PilaArrowGlyph(forward ? "›" : "‹").foregroundStyle(theme.pila.inkMuted).frame(height: 24)
        }
    }
}

private struct PilaWordmark: View {
    @Environment(\.agyTheme) private var theme
    var body: some View {
        Text(verbatim: "KEEL").font(PilaType.value.font).tracking(3.0)
            .foregroundStyle(theme.pila.ink).fixedSize()
    }
}

struct PilaShellHeader: View {
    @ObservedObject var store: UsageStore
    let tab: DisplayTab
    var ears: PilaNotchEars?
    var notchHeight: CGFloat = 32
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    @Environment(\.telemetryStaticRender) private var isStatic
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled
    @SessionChrome private var sessions: SessionStore

    init(store: UsageStore, tab: DisplayTab, ears: PilaNotchEars? = nil, notchHeight: CGFloat = 32) {
        self.store = store
        self.tab = tab
        self.ears = ears
        self.notchHeight = notchHeight
        _sessions = SessionChrome(wrappedValue: store.sessionStore)
    }

    private var sources: some View {
        PilaSourceStrip(store: store, sessions: sessions).shellFrame(.sources, isStatic: isStatic)
    }
    private var dateLabel: String {
        tab == .time ? store.pilaTimeRangeLabel(range: store.timeRange) : store.viewingMonthCompactLabel
    }
    private func deckLabel(_ mode: SessionDeckMode) -> String {
        loc(mode == .live ? "sessionModeLive" : "sessionModeBlackBox")
    }

    static func selectDeck(_ mode: SessionDeckMode, sessions: SessionStore) {
        sessions.deckMode = mode
        if mode == .blackBox { sessions.openBlackBox(preferredMissionId: nil) }
    }

    private var planTier: (source: AgentSource, full: String, badge: String)? {
        guard let source = store.dataSources.singleActiveSource,
              let full = store.planPresentationSummary(for: source).planTier,
              let badge = PlanSummaryBuilder.compactTierLabel(full) else { return nil }
        return (source, full, badge)
    }

    static func tierWidth(_ badge: String, language: AppLanguage) -> CGFloat {
        let text = PilaType.uppercase(badge, language: language)
        return 14 + 4 + 8 + PilaType.micro.measuredWidth(text, language: language)
    }

    private var contextWidth: CGFloat {
        switch tab {
        case .cost, .tokens, .time: return 48 + PilaType.value.measuredWidth(dateLabel, language: .en)
        case .session:
            let width = PilaNotchEars.deckWidth(
                live: PilaType.emphasis.measuredWidth(deckLabel(.live), language: loc.language),
                blackBox: PilaType.emphasis.measuredWidth(deckLabel(.blackBox), language: loc.language))
            return width + (ears == nil ? 0 : PilaNotchEars.deckFocusClearance)
        case .subscription: return planTier.map { Self.tierWidth($0.badge, language: loc.language) } ?? 0
        }
    }

    var body: some View {
        if let ears {
            let lowerContext = ears.requiresLowerRow(measuredWidth: contextWidth)
            let lowerSources = lowerContext || ears.width < (ears.showsWordmark ? 132 : 92)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    HStack(spacing: 4) {
                        if ears.showsWordmark { PilaWordmark() }
                        if !lowerSources { sources }
                    }.frame(width: ears.width, alignment: .leading)
                    Spacer(minLength: 0)
                    ZStack { if !lowerContext { context } }
                        .frame(width: ears.width, alignment: .trailing)
                }
                .frame(width: 420, height: max(28, notchHeight))
                if lowerSources || lowerContext {
                    HStack(spacing: 0) {
                        if lowerSources { sources }
                        Spacer(minLength: 0)
                        if lowerContext { context }
                    }
                    .frame(width: PilaNotchEars.lowerRowWidth, height: tab == .session ? 28 : 24)
                    .shellFrame(.lowerRow, isStatic: isStatic)
                }
            }.padding(.bottom, lowerSources || lowerContext ? 0 : 4)
        } else {
            HStack(spacing: 0) {
                sources
                Spacer(minLength: 0)
                context
            }
            .frame(width: 396, height: 36)
            .overlay { PilaWordmark().shellFrame(.wordmark, isStatic: isStatic).allowsHitTesting(false) }
        }
    }

    private var context: some View {
        contextContent.shellFrame(.context, isStatic: isStatic)
    }

    @ViewBuilder private var contextContent: some View {
        switch tab {
        case .cost, .tokens, .time:
            HStack(spacing: 0) {
                step(-1)
                PilaType.value.text(dateLabel).foregroundStyle(theme.pila.ink).fixedSize()
                step(1)
            }
        case .session:
            PilaTypeSelector(options: SessionDeckMode.allCases, selection: sessions.deckMode,
                             onSelect: { mode in
                                 CraftEngine.shared.perform(.tabDetent, enabled: hapticsEnabled && !isStatic)
                                 Self.selectDeck(mode, sessions: sessions)
                             }, label: deckLabel)
                .fixedSize()
                .padding(.leading, 10)
                .focusedValue(\.pilaLiveSelector, true)
        case .subscription:
            if let tier = planTier {
                let description = "\(tier.source.displayName) \(tier.full)"
                HStack(spacing: 4) {
                    PilaBrandGlyphView(source: tier.source, size: 14)
                    // Keep unknown provider names clear of the centered wordmark too.
                    PilaBadgeKey(text: tier.badge, textLimit: ears == nil ? 142 : 222)
                }
                .help(description)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: description))
            }
        }
    }

    private func step(_ offset: Int) -> some View {
        let range: TimeRange = tab == .time ? store.timeRange : .month
        let enabled = store.pilaCanStepTime(range: range, offset: offset)
        return PilaChromeButton(help: loc(offset < 0 ? "stepperPrevious" : "stepperNext"), enabled: enabled, action: {
            if tab == .time { store.pilaStepTimeContext(range: range, offset: offset) }
            else { store.navigateMonth(offset: offset) }
        }) { _ in
            PilaArrowGlyph(offset < 0 ? "‹" : "›")
                .foregroundStyle(enabled ? theme.pila.ink : theme.pila.inkMuted)
                .frame(width: 24, height: 24)
        }
    }
}

// MARK: - Fixed tab slots

extension DisplayTab {
    func pilaAbbreviation(_ loc: Localizer) -> String {
        switch self {
        case .cost: loc("pilaShellCost")
        case .tokens: loc("pilaShellTokens")
        case .time: loc("pilaShellTime")
        case .session: loc("pilaShellLive")
        case .subscription: loc("pilaShellPlan")
        }
    }
}

struct PilaChromeTabBar: View {
    let items: [DisplayTab]
    @Binding var selection: DisplayTab
    let liveCount: Int
    let statuses: [AgentLiveIndicatorState]
    let loc: Localizer
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStatic
    @Namespace private var dot
    var motion = PilaMotionGate()

    var body: some View {
        let layout = PilaTabLayout.fixed(tabs: items, loc: loc) { $0.pilaAbbreviation(loc) }
        let error = statuses.contains(where: \.hasError)
        let waiting = statuses.contains(where: \.isWaiting)
        let state = error ? "sourceError" : waiting ? "sourceWaiting" :
            statuses.contains(where: \.hasDoneUnseen) ? "badgeDone" :
            statuses.contains(where: \.isBusy) ? "sourceBusy" : "sourceIdle"
        let entries = layout.items(selected: items.firstIndex(of: selection) ?? -1,
                                   liveCount: liveCount, hasAlert: error || waiting)
        ZStack(alignment: .leading) {
            ForEach(items.indices, id: \.self) { i in
                let tab = items[i]
                let item = entries[i]
                let title = tab.accessibilityTitle(loc)
                let help = tab == .session ? "\(title), \(liveCount), \(loc(state))" : title
                PilaChromeButton(help: help, selected: item.selected, wash: false, action: {
                    if !item.selected { selection = tab }
                }) { highlighted in
                    cell(item, index: i, style: layout.style, highlighted: highlighted, error: error)
                }
                .offset(x: item.slot.x)
            }
        }
        .frame(width: 352, height: 32, alignment: .leading)
        .animation(PilaMotion.gated(PilaMotion.surfaceMove, gate: motion), value: selection)
    }

    private func cell(_ item: PilaTabLayout.Item, index: Int, style: PilaTabLayout.Style,
                      highlighted: Bool, error: Bool) -> some View {
        let slot = item.slot
        let p = theme.pila
        let type: PilaType = item.selected ? .emphasis : .quiet
        let emphasized = item.selected || highlighted
        let name = style == .short ? items[index].pilaAbbreviation(loc) : items[index].shortLabel(loc)
        return HStack(spacing: 0) {
            if style == .indexed {
                (item.selected ? PilaType.emphasis : .label).text(String(format: "%02d", index + 1))
                    .foregroundStyle(emphasized ? p.ink : p.inkMuted)
                    .fixedSize()
                    .shellFrame(.index(index), isStatic: isStatic)
                    .frame(width: PilaTabLayout.indexWidth, alignment: .leading)
                    .padding(.trailing, PilaTabLayout.indexGap)
            }
            type.text(name, language: loc.language)
                .fixedSize()
                .shellFrame(.name(index), isStatic: isStatic)
                .frame(width: slot.nameWidth, alignment: .leading)
            if slot.suffixWidth > 0 {
                type.text(item.suffix, language: loc.language)
                    .fixedSize()
                    .shellFrame(.suffix(index, item.suffix), isStatic: isStatic)
                    .frame(width: slot.suffixWidth, alignment: .leading)
            }
        }
        .foregroundStyle(emphasized ? p.ink : p.inkQuiet)
        .frame(width: slot.width, height: type.lineHeight, alignment: .leading)
        .overlay(alignment: .leading) {
            if item.selected {
                Circle().fill(p.ink).frame(width: 4, height: 4)
                    .matchedGeometryEffect(id: "pilaTab", in: dot)
                    .shellFrame(.dot, isStatic: isStatic)
                    .offset(x: -10)
            }
        }
        .overlay(alignment: .topLeading) {
            if let x = item.alertCenterX {
                let alert = PilaOrbCandidate(id: "shell.live", role: .micro, priority: .p1,
                                             semantic: error ? .coral : .rose, faceId: "shell.tabbar",
                                             dedupKey: "live.alert", specificity: 1)
                let radius = PilaOrbRole.micro.layoutSize / 2
                PilaOrb(candidate: alert, role: .micro)
                    .offset(x: x - slot.x - radius, y: -2 - radius)
            }
        }
        .frame(height: 24)
        .shellFrame(.slot(index), isStatic: isStatic)
    }
}

// MARK: - Footer and notices

struct PilaShellFooter: View {
    @ObservedObject var store: UsageStore
    var showsWordmark = false
    var onClose: (() -> Void)?
    let onQuit: () -> Void
    @Environment(\.telemetryStaticRender) private var isStatic
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    private var status: String? {
        if store.isLoading { return loc("pilaShellSyncing") }
        let timestamp = store.selectedTab == .subscription ? store.activePlanUpdatedAt : store.lastUpdate
        return timestamp.map { String(format: loc("pilaUpdatedFmt"), timeAgo($0, loc)) }
    }

    var body: some View {
        let status = self.status
        HStack(spacing: 0) {
            if showsWordmark { PilaWordmark().padding(.trailing, 5) }
            if store.isLoading { Circle().fill(theme.pila.ink).frame(width: 4, height: 4).padding(.trailing, 4) }
            if let status {
                let text = PilaType.uppercase(status, language: loc.language)
                PilaType.micro.text(text, language: loc.language)
                    .foregroundStyle(theme.pila.inkQuiet).fixedSize()
                    .shellFrame(.footerStatus(text), isStatic: isStatic)
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                if isStatic {
                    PilaType.value.text(loc.language.pilaCode, language: loc.language)
                        .foregroundStyle(theme.pila.ink).frame(width: 24, height: 24)
                    PilaDotGlyph(kind: .menu, size: 18).frame(width: 24, height: 24)
                } else {
                    LanguageSwitcher(store: store)
                    OptionsMenu(store: store, loc: loc, onClose: onClose)
                        .overlay { PilaDotGlyph(kind: .menu, size: 18).allowsHitTesting(false) }
                }
                icon(.refresh, help: loc(store.dataSources.hasMultipleSources ? "refreshAllSources" : "refresh") + " (⌘R)") {
                    store.refresh(force: true)
                }
                icon(.close, help: loc("quit"), action: onQuit)
            }
        }
        .frame(height: 30)
    }

    private func icon(_ kind: PilaDotGlyphKind, help: String, action: @escaping () -> Void) -> some View {
        PilaChromeButton(help: help, action: action) { _ in
            PilaDotGlyph(kind: kind, size: 18).frame(width: 24, height: 24)
        }
    }
}

struct PilaUpdateBanner: View {
    @ObservedObject var service: UpdateService
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    var body: some View {
        HStack(spacing: 8) {
            switch service.state.bannerDisplay {
            case .none: EmptyView()
            case .available(let release):
                note(String(format: loc("updateBannerAvailableFmt"), release.version.displayTag))
                Spacer(minLength: 0)
                PilaLink(title: loc("updateBannerView")) { service.openReleasePage() }
                PilaChromeButton(help: loc("updateBannerSkip"), action: service.dismissAvailableUpdate) { _ in
                    PilaDotGlyph(kind: .close, size: 18).frame(width: 24, height: 24)
                }
            case .checking: note(loc("updateChecking"))
            case .upToDate(let v): note(String(format: loc("updateUpToDateFmt"), v.displayTag))
            case .failed: PilaAlertKey(text: loc("updateCheckFailed"))
            }
        }.frame(width: 352, height: service.state.bannerDisplay == .none ? 0 : 32, alignment: .leading)
    }

    private func note(_ text: String) -> some View {
        PilaType.value.text(PilaType.uppercase(text, language: loc.language), language: loc.language)
            .foregroundStyle(theme.pila.ink)
    }
}

struct PilaImportBanner: View {
    @ObservedObject var store: UsageStore
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    var body: some View {
        HStack(spacing: 8) {
            switch store.legacyImportState.phase {
            case .importing: PilaType.value.text(loc("legacyImporting"), language: loc.language)
            case .failed(let message):
                PilaType.value.text(loc("legacyImportFailed"), language: loc.language).help(message)
                Spacer(minLength: 0)
                PilaLink(title: loc("retry"), action: store.startLegacyAGYMonitorImport)
            default:
                let label = String(format: loc("legacyHistoryFmt"), store.legacyImportState.detectedLegacyMonthCount)
                PilaType.value.text(label, language: loc.language)
                Spacer(minLength: 0)
                PilaLink(title: loc("legacyImport"), action: store.startLegacyAGYMonitorImport)
            }
            if store.legacyImportState.phase != .importing {
                PilaLink(title: loc("legacyDismiss"), action: store.dismissLegacyAGYMonitorImport)
            }
        }
        .foregroundStyle(theme.pila.ink).frame(width: 352, height: 32, alignment: .leading)
    }
}

struct PilaShellSkeleton: View {
    var body: some View {
        PilaSkeletonCard().padding(.horizontal, 12).padding(.vertical, 8)
    }
}

struct PilaShellState: View {
    let warning: Bool
    let title: String?
    let text: String
    let retry: (() -> Void)?
    @Environment(\.agyTheme) private var theme

    var body: some View {
        Group {
            if theme.isNotch && !warning {
                PilaNotchEmpty(title: title ?? text, reason: title == nil ? nil : text, action: retry)
            } else {
                let kind: PilaStateCard.State = warning ? (title == nil ? .network : .legacy(.flag)) : .empty
                PilaStateCard(state: kind, title: title ?? text,
                              description: title == nil ? nil : text, action: retry)
            }
        }.padding(.horizontal, 12).padding(.vertical, 8)
    }
}
