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
    func pilaPanelRoot(store: UsageStore, limit: Int = 2) -> some View {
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
        case .antigravity: .chevronA
        case .codex: .prompt
        case .claudeCode: .sparkle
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

struct PilaMarkedGlyph: View {
    let kind: PilaDotGlyphKind
    var enabled = true
    var selected = false
    var busy = false
    @Environment(\.agyTheme) private var theme

    var body: some View {
        Group {
            if enabled {
                PilaDotGlyph(kind: kind, size: 16)
            } else {
                theme.pila.inkFaint.frame(width: 16, height: 16)
                    .mask(PilaDotGlyph(kind: kind, size: 16))
            }
        }
        .frame(width: 24, height: 24)
        .overlay(alignment: .bottom) {
            if selected { Circle().fill(theme.pila.ink).frame(width: 3, height: 3) }
            if busy {
                Rectangle().fill(theme.pila.ink).frame(width: 3, height: 1)
                    .offset(x: selected ? 5 : 0, y: -1)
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
                }) { _ in
                    PilaMarkedGlyph(kind: source.pilaShellGlyph, enabled: enabled, selected: selected, busy: state.isBusy)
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

    @SessionChrome private var sessions: SessionStore

    init(store: UsageStore, tab: DisplayTab, ears: PilaNotchEars? = nil, notchHeight: CGFloat = 32) {
        self.store = store
        self.tab = tab
        self.ears = ears
        self.notchHeight = notchHeight
        _sessions = SessionChrome(wrappedValue: store.sessionStore)
    }

    private var sources: some View { PilaSourceStrip(store: store, sessions: sessions) }
    private var dateLabel: String {
        tab == .time ? store.pilaTimeRangeLabel(range: store.timeRange) : store.viewingMonthCompactLabel
    }
    private var countLabel: String { String(format: loc("liveTagFmt"), sessions.filteredLiveCount) }
    private var planTier: (source: AgentSource, full: String, badge: String)? {
        guard let source = store.dataSources.singleActiveSource,
              let full = store.planPresentationSummary(for: source).planTier,
              let badge = PlanSummaryBuilder.compactTierLabel(full) else { return nil }
        return (source, full, badge)
    }

    static func tierWidth(_ badge: String, language: AppLanguage) -> CGFloat {
        let text = PilaType.uppercase(badge, language: language)
        return 12 + 4 + 8 + PilaType.micro.chromeWidth(text, language: language)
    }

    private var contextWidth: CGFloat {
        switch tab {
        case .cost, .tokens, .time: return 48 + PilaType.value.chromeWidth(dateLabel, language: .en)
        case .session: return PilaType.value.chromeWidth(countLabel, language: loc.language)
        case .subscription: return planTier.map { Self.tierWidth($0.badge, language: loc.language) } ?? 0
        }
    }

    var body: some View {
        if let ears {
            let lowerSources = ears.width < (ears.showsWordmark ? 132 : 92)
            let lowerContext = ears.requiresLowerRow(measuredWidth: contextWidth)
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
                    }.frame(width: 396, height: 24)
                }
            }.padding(.bottom, lowerSources || lowerContext ? 0 : 4)
        } else {
            HStack(spacing: 0) {
                sources
                Spacer(minLength: 0)
                context
            }
            .frame(width: 396, height: 36)
            .overlay { PilaWordmark().allowsHitTesting(false) }
        }
    }

    @ViewBuilder private var context: some View {
        switch tab {
        case .cost, .tokens, .time:
            HStack(spacing: 0) {
                step(-1)
                PilaType.value.text(dateLabel).foregroundStyle(theme.pila.ink).fixedSize()
                step(1)
            }
        case .session:
            PilaType.value.text(countLabel, language: loc.language)
                .foregroundStyle(theme.pila.ink).fixedSize()
        case .subscription:
            if let tier = planTier {
                let description = "\(tier.source.displayName) \(tier.full)"
                HStack(spacing: 4) {
                    PilaDotGlyph(kind: tier.source.pilaShellGlyph, size: 12)
                    // Keep unknown provider names clear of the centered wordmark too.
                    PilaBadgeKey(text: tier.badge, textLimit: ears == nil ? 144 : 264)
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

// MARK: - Intrinsic tab layout

private extension DisplayTab {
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

private extension PilaType {
    func chromeWidth(_ string: String, language: AppLanguage) -> Double {
        let text = NSMutableAttributedString(string: string, attributes: [
            .font: nsFont(language: language), .kern: tracking
        ])
        for range in Self.cjkRanges(in: string) { text.removeAttribute(.kern, range: range) }
        return ceil(text.size().width)
    }
}

struct PilaChromeTabBar: View {
    let items: [DisplayTab]
    @Binding var selection: DisplayTab
    @SessionChrome var sessionStore: SessionStore
    let loc: Localizer
    @Environment(\.agyTheme) private var theme
    @Namespace private var dot
    var motion = PilaMotionGate()

    private struct Item: Identifiable {
        let id: DisplayTab
        let index, label, short, help: String
        let selected: Bool
        let alert: PilaOrbCandidate?
        var type: PilaType { selected ? .emphasis : .quiet }
        var indexType: PilaType { selected ? .emphasis : .label }

        func width(_ language: AppLanguage) -> PilaTabLayout.Width {
            .init(index: indexType.chromeWidth(index, language: language) + 4,
                  label: type.chromeWidth(label, language: language),
                  short: type.chromeWidth(short, language: language),
                  adornments: (selected ? 10 : 0) + (alert == nil ? 0 : 12))
        }
    }

    private var entries: [Item] {
        let statuses = sessionStore.activeSources.compactMap { sessionStore.sourceLiveStatuses[$0] }
        let error = statuses.contains(where: \.hasError)
        let waiting = statuses.contains(where: \.isWaiting)
        let state = error ? "sourceError" : waiting ? "sourceWaiting" :
            statuses.contains(where: \.hasDoneUnseen) ? "badgeDone" :
            statuses.contains(where: \.isBusy) ? "sourceBusy" : "sourceIdle"
        let count = sessionStore.filteredLiveCount
        return items.enumerated().map { offset, tab in
            let selected = tab == selection
            let live = tab == .session
            let title = tab.accessibilityTitle(loc)
            let suffix = live && count > 0 ? " · \(count)" : ""
            let alert = live && !selected && (error || waiting) ? PilaOrbCandidate(
                id: "shell.live", priority: .p1, semantic: error ? .coral : .rose,
                faceId: "shell.tabbar", dedupKey: "live.alert", specificity: 1
            ) : nil
            return Item(id: tab, index: String(format: "%02d", offset + 1),
                        label: tab.shortLabel(loc) + suffix, short: tab.pilaAbbreviation(loc) + suffix,
                        help: live ? "\(title), \(count), \(loc(state))" : title, selected: selected, alert: alert)
        }
    }

    var body: some View {
        let tabs = entries
        let layout = PilaTabLayout(tabs.map { $0.width(loc.language) })
        // Flexible gaps absorb differences between AppKit measures and the
        // display's actual pixel rounding. Pin the two outer edges exactly.
        HStack(spacing: 0) {
            ForEach(tabs) { item in
                if item.id != tabs.first?.id { Spacer(minLength: layout.spacing) }
                PilaChromeButton(help: item.help, selected: item.selected, wash: false, action: {
                    if !item.selected { selection = item.id }
                }) { hovered in
                    cell(item, style: layout.style, hovered: hovered)
                }
            }
        }
        .frame(width: 352, height: 32)
        .animation(PilaMotion.gated(PilaMotion.surfaceMove, gate: motion), value: selection)
    }

    private func cell(_ item: Item, style: PilaTabLayout.Style, hovered: Bool) -> some View {
        let emphasized = item.selected || hovered
        let p = theme.pila
        return HStack(spacing: 4) {
            if item.selected {
                Circle().fill(p.ink).frame(width: 4, height: 4)
                    .matchedGeometryEffect(id: "pilaTab", in: dot).padding(.trailing, 2)
            }
            if style == .indexed {
                item.indexType.text(item.index).foregroundStyle(emphasized ? p.ink : p.inkMuted)
            }
            item.type.text(style == .short ? item.short : item.label, language: loc.language)
                .foregroundStyle(emphasized ? p.ink : p.inkQuiet)
            if let alert = item.alert { PilaOrb(candidate: alert, size: .micro) }
        }
        .fixedSize()
        .frame(height: 24)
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
        if [.cost, .tokens, .time].contains(store.selectedTab) && !store.isCurrentMonth { return loc("cachedData") }
        let timestamp = store.selectedTab == .subscription ? store.activePlanUpdatedAt : store.lastUpdate
        return timestamp.map { String(format: loc("updated"), timeAgo($0, loc)) }
    }

    var body: some View {
        let status = self.status
        HStack(spacing: 0) {
            if showsWordmark { PilaWordmark().padding(.trailing, 5) }
            if store.isLoading { Circle().fill(theme.pila.ink).frame(width: 4, height: 4).padding(.trailing, 4) }
            if let status {
                PilaType.micro.text(PilaType.uppercase(status, language: loc.language), language: loc.language)
                    .foregroundStyle(theme.pila.inkQuiet).fixedSize()
            }
            PilaType.micro.text((status == nil ? "" : " · ") + "⌘R · ⌘I · ⌘E", language: loc.language)
                .foregroundStyle(theme.pila.inkMuted).fixedSize()
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                if isStatic {
                    PilaType.value.text(loc.language.pilaCode, language: loc.language)
                        .foregroundStyle(theme.pila.ink).frame(width: 24, height: 24)
                    PilaDotGlyph(kind: .menu, size: 16).frame(width: 24, height: 24)
                } else {
                    LanguageSwitcher(store: store)
                    OptionsMenu(store: store, loc: loc, onClose: onClose)
                        .overlay { PilaDotGlyph(kind: .menu, size: 16).allowsHitTesting(false) }
                }
                icon(.refresh, help: loc(store.dataSources.hasMultipleSources ? "refreshAllSources" : "refresh")) {
                    store.refresh(force: true)
                }
                icon(.close, help: loc("quit"), action: onQuit)
            }
        }
        .frame(height: 30)
    }

    private func icon(_ kind: PilaDotGlyphKind, help: String, action: @escaping () -> Void) -> some View {
        PilaChromeButton(help: help, action: action) { _ in
            PilaDotGlyph(kind: kind, size: 16).frame(width: 24, height: 24)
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
                    PilaDotGlyph(kind: .close, size: 16).frame(width: 24, height: 24)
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
