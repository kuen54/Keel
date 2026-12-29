import SwiftUI
import CoreText

/// Measure and render the same line fragments, including unbroken provider identifiers.
struct PilaLedgerValue {
    static let width: CGFloat = 352 - 104
    let original: String
    let lines: [String]
    var height: CGFloat { CGFloat(lines.count) * PilaType.value.lineHeight }

    init(_ value: String, language: AppLanguage) {
        original = value
        let type = PilaType.value
        let text = PilaType.uppercase(value, language: language)
        let attributed = NSMutableAttributedString(string: text, attributes: [
            .font: type.nsFont(language: language), .kern: type.tracking
        ])
        for range in PilaType.cjkRanges(in: text) { attributed.removeAttribute(.kern, range: range) }
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        let source = text as NSString
        var fragments = [String]()
        var start = 0
        while start < source.length {
            let count = CTTypesetterSuggestLineBreak(typesetter, start, Self.width - 1)
            let length = count > 0 ? count : source.rangeOfComposedCharacterSequence(at: start).length
            let line = source.substring(with: NSRange(location: start, length: length))
            fragments.append(line.trimmingCharacters(in: .whitespacesAndNewlines))
            start += length
        }
        lines = fragments.isEmpty ? [""] : fragments
    }
}

@MainActor private final class PilaPlanDeckRoutes: ObservableObject {
    private var routers = [AgentSource: PilaPlanSourceRouter]()

    func bind(_ source: AgentSource, store: UsageStore) -> PilaPlanSourceRouter {
        let actions = PilaPlanSourceActions(
            onRetry: { store.refreshQuota(for: source, force: true) },
            onToggleOverflow: { store.togglePlanOverflow(for: source) },
            onToggleAuthDisclosure: { store.isPlanAuthDisclosureExpanded.toggle() })
        if let router = routers[source] {
            router.actions = actions
            return router
        }
        let router = PilaPlanSourceRouter(actions: actions)
        routers[source] = router
        return router
    }
}

// One epoch aligns all leaf timelines, including the static export.
private enum PilaPlanEpoch: EnvironmentKey {
    static let defaultValue: Date? = nil
}

extension EnvironmentValues {
    var pilaPlanEpoch: Date? {
        get { self[PilaPlanEpoch.self] }
        set { self[PilaPlanEpoch.self] = newValue }
    }
}

private struct PilaPlanClock<Label: View>: View {
    @Environment(\.pilaPlanEpoch) private var epoch
    var interval: TimeInterval? = 60
    @ViewBuilder let label: (Date) -> Label
    @Environment(\.telemetryPanelVisible) private var visible
    @Environment(\.telemetryStaticRender) private var exporting

    var body: some View {
        if visible && !exporting, let interval {
            TimelineView(.periodic(from: epoch ?? .now, by: interval)) { clock in label(clock.date) }
        } else {
            label(epoch ?? Date())
        }
    }
}

private extension AgentSource {
    var planShortName: String {
        switch self {
        case .antigravity: "AGY"
        case .codex: "CODEX"
        case .claudeCode: "CLAUDE"
        }
    }
}

private extension PilaType {
    func planText(_ string: String, _ loc: Localizer, literal: Bool = false) -> Text {
        text(literal ? string : Self.uppercase(string, language: loc.language), language: loc.language)
    }
}

private extension PlanWindowSummary {
    var pilaTitle: String {
        let name: String
        switch poolKind {
        case .codexMain: name = "CODEX"
        case .codexScoped, .agyCustomScoped, .claudeCustomScoped: name = rawDisplayName ?? label
        default: name = label
        }
        return durationTag.map { "\(name) · \($0)" } ?? name
    }

    var pilaCoverage: String {
        switch poolKind {
        case .agyGemini5h, .agyGemini7d: return "CRB · ARG · NEO · HYD · FLS"
        case .agyPartner5h, .agyPartner7d: return "CLD · OTH"
        case .agySonnet, .claudeSonnet7d: return "SNT"
        case .agyCustomScoped: return ModelClass.classify(rawDisplayName ?? label).shortCode
        case .claudeAccount5h, .claudeAccount7d: return "FBL · OPS · SNT · HKU"
        case .claudeCustomScoped: return "SCOPED"
        case .codexMain: return "CODEX · MAIN"
        case .codexScoped: return poolId
        }
    }

    func resetText(_ loc: Localizer, at now: Date) -> String? {
        resetAt.map { String(format: loc("planResetShortFmt"), formatQuotaResetDuration($0, now: now)) }
    }

    func riskText(_ loc: Localizer, at now: Date) -> String? {
        if pilaExhausted { return loc("pilaPlanExhausted") }
        if isLowRisk || pilaRemaining <= 5 { return loc("pilaPlanLow") }
        if pilaDepletion(updatedAt: nil, now: now) != nil { return loc("pilaPlanRisk") }
        return nil
    }
}

private extension QuotaPaceSnapshot {
    func pilaText(_ loc: Localizer) -> String {
        String(format: loc("planPaceFmt"), formatSignedPaceDelta(paceDeltaPercent))
    }
}

private extension PilaPlanFailure {
    var glyph: PilaDotGlyphKind {
        switch error {
        case .unauthorized: return .flag
        case .rateLimited: return .hourglass
        case .networkFailure, .decodeFailure: return .signal
        }
    }

    func label(_ loc: Localizer, at now: Date) -> String {
        switch error {
        case .unauthorized: return loc("pilaPlanAuthExpired")
        case .networkFailure: return loc("pilaNetworkAlert")
        case .decodeFailure: return loc("quotaDecodeFail")
        case .rateLimited:
            let label = loc("pilaPlanRateLimited")
            guard let retryAt, coolingDown(at: now) else { return label }
            return label + " · " + formatQuotaResetDuration(retryAt, now: now)
        }
    }
}

private struct PlanTierKey: View {
    let tier: String?
    @Environment(\.telemetryStaticRender) private var isStatic

    var body: some View {
        if let label = PlanSummaryBuilder.compactTierLabel(tier) {
            // Unknown tiers can contain user-defined names. Keep their full
            // value available without displacing the refresh action or numbers.
            let short = label.count <= 12 ? label : "\(label.prefix(5))…\(label.suffix(5))"
            PilaBadgeKey(text: short, textLimit: 102)
                .accessibilityLabel(tier ?? label)
                .modifier(PlanStaticSafeHoverModifier(isStaticRender: isStatic, helpText: tier ?? label))
        }
    }
}

struct PilaPlanDeckView: View {
    @ObservedObject var store: UsageStore
    @StateObject private var routes = PilaPlanDeckRoutes()
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryPanelVisible) private var visible
    @Environment(\.telemetryStaticRender) private var exporting
    @Environment(\.pilaPlanEpoch) private var staticEpoch

    var body: some View {
        let now = exporting ? staticEpoch ?? Date() : Date()
        let boundary = visible && !exporting ? store.nextPlanBoundary(at: now) : nil
        let sources = store.dataSources.orderedActiveSources
        let snapshots = sources.map { renderSnapshot(store.planPresentationSummary(for: $0, now: now),
                                                      single: sources.count == 1) }
        let deck = PilaPlanDeck(snapshots.map(\.summary), now: now)
        let expandedSource = deck.expanded(store.pilaPlanPrimarySource, visible: visible || exporting)
        let routers = sources.map { routes.bind($0, store: store) }
        let activeOverflows = deck.columns.filter { $0.hidden > 0 && store.expandedPlanSources.contains($0.summary.source) }
        PilaPlanCards(deck: deck, snapshots: snapshots, routers: routers, expanded: expandedSource) { source in
            if store.isPlanAuthDisclosureExpanded { store.isPlanAuthDisclosureExpanded = false }
            store.pilaPlanPrimarySource = source
        }
        .equatable()
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .pilaEscapeEntry(id: "plan-detail", active: expandedSource != nil, ownerTrack: "track-b") {
            store.pilaPlanPrimarySource = nil
            if store.isPlanAuthDisclosureExpanded { store.isPlanAuthDisclosureExpanded = false }
        }
        .pilaEscapeEntry(id: "plan-overflow", active: !activeOverflows.isEmpty, ownerTrack: "track-b") {
            for column in activeOverflows { store.togglePlanOverflow(for: column.summary.source) }
        }
        .onAppear { reconcile(expandedSource) }
        .onChange(of: expandedSource) { reconcile($0) }
        .onChange(of: sources) { _ in reconcile(expandedSource) }
        .onChange(of: visible) { if !$0 { reconcile(nil) } }
        .onDisappear { reconcile(nil) }
        .task(id: boundary) {
            guard let boundary else { return }
            while boundary > Date() {
                do { try await Task.sleep(for: .seconds(min(604800, max(0, boundary.timeIntervalSinceNow)))) }
                catch { return }
            }
            guard !Task.isCancelled else { return }
            store.reconcilePlanBoundary(at: Date())
        }
    }

    private func reconcile(_ expanded: AgentSource?) {
        guard !exporting, store.pilaPlanPrimarySource != expanded else { return }
        store.pilaPlanPrimarySource = expanded
        if store.isPlanAuthDisclosureExpanded { store.isPlanAuthDisclosureExpanded = false }
    }

    private func renderSnapshot(_ summary: PlanSourceSummary, single: Bool) -> PilaPlanSourceRenderSnapshot {
        let source = summary.source
        let context = PilaRenderContext(
            revision: store.quotaClockRevision, effectiveUsageSources: store.dataSources.effectiveUsageSources,
            usageFilter: store.dataSources.usageFilter, deviceScopeRevision: store.deviceScopeRevision,
            theme: theme.cacheKey, language: loc.language)
        return .init(context: context, source: source, phase: store.effectiveQuotaPhase(for: source),
                     summary: summary, isOverflowExpanded: store.expandedPlanSources.contains(source),
                     isSingleSource: single,
                     isAuthDisclosureExpanded: source == .codex && store.isPlanAuthDisclosureExpanded,
                     topologyDriver: store.activeTopologyDriver(for: source))
    }
}

private struct PilaPlanCards: View, Equatable {
    let deck: PilaPlanDeck
    let snapshots: [PilaPlanSourceRenderSnapshot]
    let routers: [PilaPlanSourceRouter]
    let expanded: AgentSource?
    let select: (AgentSource?) -> Void
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var exporting

    // The boundary task publishes a revision for ETA, expiry and retry
    // transitions. Ordinary countdown ticks belong to the leaf clocks.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.expanded == rhs.expanded && lhs.snapshots == rhs.snapshots
            && lhs.routers.elementsEqual(rhs.routers, by: { $0 === $1 })
    }

    var body: some View {
        let sections = snapshots.indices.map { index in
            PilaPlanSection(snapshot: snapshots[index], router: routers[index], column: deck.columns[index],
                            deck: deck, loc: loc, theme: theme, exporting: exporting)
        }
        let ledger = sections.filter { $0.ledgerHeight > 0 }
        let grid = PilaPlanGrid(deck)
        let upper = sections.count == 1 ? sections[0].detailHeight : 24 + 16 + grid.height
        let lower = ledger.reduce(CGFloat.zero) { $0 + $1.ledgerHeight + (ledger.count > 1 ? 17 : 0) }
        let height = upper + 40 + (lower > 0 ? 40 + PilaBridgeTicketMetrics().seamGap + lower : 0)
        let detail = sections.first { $0.source == expanded }
        let cards = VStack(spacing: 10) {
            if let single = sections.first {
                let face = deck.lamp == .none ? "plan-state" : "plan.quota"
                if ledger.isEmpty {
                    PilaCard(tone: .warm, faceId: face, kind: .chart) {
                        primary(sections, first: single, grid: grid)
                    }
                } else {
                    PilaTimePlanDuplex(primaryId: face, secondaryId: "plan.ledger",
                                       primaryKind: .chart, secondaryKind: .register,
                                       primaryHeight: upper + 40, secondaryHeight: lower + 40) {
                        primary(sections, first: single, grid: grid)
                    } secondary: {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(ledger, id: \.source) { section in
                                section.register(grouped: ledger.count > 1)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            if let detail {
                PilaCard(tone: .warm, faceId: "plan-detail", kind: .chart) {
                    detail.detail { select(nil) }
                }.id("plan-detail")
            }
        }.environment(\.pilaPlanEpoch, deck.now)
        // The shell caches the measured height, not just the layout key.
        // A temporary detail must scroll inside the collapsed footprint.
        if let expanded, !exporting {
            ScrollViewReader { reader in
                ScrollView(.vertical, showsIndicators: false) { cards }
                    .frame(height: height)
                    .onAppear { reader.scrollTo("plan-detail", anchor: .bottom) }
                    .onChange(of: expanded) { _ in reader.scrollTo("plan-detail", anchor: .bottom) }
            }
        } else {
            cards
        }
    }

    @ViewBuilder
    private func primary(_ sections: [PilaPlanSection], first: PilaPlanSection, grid: PilaPlanGrid) -> some View {
        if sections.count == 1 {
            first.detail(close: nil)
        } else {
            VStack(spacing: 16) {
                HStack(spacing: 8) {
                    PilaType.title.planText(loc("pilaPlanQuota"), loc, literal: true).foregroundStyle(theme.pila.ink)
                    Spacer(minLength: 0)
                    let meta = String(format: "%@ // %02d %@", "PLAN", sections.count, loc("pilaPlanSources"))
                    PilaType.label.planText(meta, loc).foregroundStyle(theme.pila.inkMuted)
                    first.headerLamp
                }.frame(height: 24).pilaFirstLine()
                HStack(alignment: .top, spacing: 8) {
                    ForEach(sections, id: \.source) { section in
                        PilaPlanGauge(section: section, grid: grid, selected: expanded == section.source) {
                            select(deck.toggling(section.source, current: expanded))
                        }
                    }
                }
            }
        }
    }
}

private struct PilaPlanGauge: View {
    let section: PilaPlanSection
    let grid: PilaPlanGrid
    let selected: Bool
    let select: () -> Void
    @State private var hovered = false
    @Environment(\.pilaHoverPreview) private var preview

    var body: some View {
        let highlighted = section.exporting ? preview == .plan(section.source) : hovered
        let main = section.gauge(diameter: grid.diameter, highlighted: highlighted, selected: selected)
            .frame(width: grid.width, height: grid.mainHeight, alignment: .top)
            .background(highlighted ? section.theme.pila.hoverWash : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        VStack(spacing: 0) {
            if section.exporting || !section.column.canExpand {
                main
            } else {
                Button(action: select) { main }
                    .buttonStyle(.plain)
                    .modifier(PilaActionFocus())
                    .onHover { hovered = $0 }
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityHint(String(format: section.loc("planSelectSourceA11yFmt"), section.source.displayName))
            }
            section.action
        }
        .frame(width: grid.width, height: grid.height, alignment: .top)
    }
}

@MainActor
private struct PilaPlanSection {
    let snapshot: PilaPlanSourceRenderSnapshot
    let router: PilaPlanSourceRouter
    let column: PilaPlanColumn
    let deck: PilaPlanDeck
    let loc: Localizer
    let theme: AGYTheme
    let exporting: Bool
    private let ledgerRows: [LedgerRow]

    init(snapshot: PilaPlanSourceRenderSnapshot, router: PilaPlanSourceRouter, column: PilaPlanColumn,
         deck: PilaPlanDeck, loc: Localizer, theme: AGYTheme, exporting: Bool) {
        self.snapshot = snapshot
        self.router = router
        self.column = column
        self.deck = deck
        self.loc = loc
        self.theme = theme
        self.exporting = exporting
        // Typeset long limit reasons once, sharing the fragments between measurement and drawing.
        ledgerRows = Self.makeLedgerRows(quota: snapshot.phase.snapshot, column: column, loc: loc)
    }

    private var summary: PlanSourceSummary { snapshot.summary }
    var source: AgentSource { snapshot.source }
    private var quota: OAuthUsage? { snapshot.phase.snapshot }
    private var failure: PilaPlanFailure? { PilaPlanFailure(summary) }
    private var authIdentity: String {
        guard source == .codex, let codex = quota?.codex else { return "" }
        return [codex.authPlanTier, codex.accountEmail].compactMap { CoreKit.nonEmpty($0) }.joined(separator: " · ")
    }
    private var showsLogin: Bool {
        PilaPlanAccordion.showsLoginInfo(hasIdentity: !authIdentity.isEmpty, isStaticRender: exporting)
    }
    private var expandedLogin: Bool { showsLogin && snapshot.isAuthDisclosureExpanded }

    private var windows: PilaPlanWindows { column.windows }
    private var expanded: Bool { column.hidden > 0 && snapshot.isOverflowExpanded }
    private var viewport: Int { column.viewport(expanded: expanded) }
    private var risk: PilaPlanPresentationRisk? { windows.presentationRisk(isOverflowExpanded: expanded) }

    // Separate the last two-line window from the source's key/value rows.
    private var extrasGap: Int { viewport > 0 && !ledgerRows.isEmpty ? 8 : 0 }

    var ledgerHeight: CGFloat {
        let details = viewport * 34 + (column.hidden > 0 ? 24 : 0) + (risk == nil ? 0 : 17) + extrasGap
        return ledgerRows.reduce(CGFloat(details)) { $0 + $1.height }
    }

    var detailHeight: CGFloat {
        let account: CGFloat = source == .codex
            ? (showsLogin ? 24 : summary.updatedAt == nil ? 0 : 17) + (expandedLogin ? 17 : 0)
            : (summary.isOfflineCached || CoreKit.nonEmpty(quota?.accountEmail) != nil ? 17 : 0)
        let body: CGFloat = windows.primary.isEmpty
            ? 16 + 128 + (column.action(at: deck.now) == nil ? 0 : 24)
            : (windows.primary.count > 2 ? 2 : 1) * (16 + 17 + 128 + 34)
        return 24 + account + body
    }

    func register(grouped: Bool) -> some View {
        let bands = column.lower.prefix(expanded ? column.lower.count : viewport)
        return VStack(alignment: .leading, spacing: 0) {
            if grouped {
                HStack(spacing: 8) {
                    Rectangle().fill(theme.pila.ink).frame(width: 8, height: 1)
                    PilaType.label.planText(source.displayName, loc).foregroundStyle(theme.pila.inkMuted)
                }.frame(height: 17).pilaFirstLine()
            }
            if let risk { riskRow(risk).pilaFirstLine() }
            if !bands.isEmpty {
                if bands.count > viewport && !exporting {
                    ScrollView(.vertical) { bandList(bands) }.frame(height: CGFloat(viewport * 34))
                } else {
                    bandList(bands.prefix(viewport))
                }
            }
            if column.hidden > 0 {
                let title = expanded ? loc("pilaPlanShowLess") : String(format: loc("pilaPlanMoreFmt"), column.hidden)
                let label = PilaType.value.planText(title, loc).foregroundStyle(theme.pila.ink)
                    .frame(minHeight: 24).contentShape(Rectangle())
                if exporting { label }
                else {
                    Button(action: router.actions.onToggleOverflow) { label }
                        .buttonStyle(.plain)
                        .modifier(PilaActionFocus())
                        .accessibilityLabel(expanded ? title : String(format: loc("planOverflowA11yFmt"), column.hidden))
                }
            }
            ledger(ledgerRows).padding(.top, CGFloat(extrasGap))
        }
    }

    func detail(close: (() -> Void)?) -> some View {
        let primary = windows.primary
        return VStack(spacing: 16) {
            header()
            if primary.isEmpty {
                VStack(spacing: 0) {
                    exception(diameter: 128).frame(height: 128)
                    action
                }
            } else {
                dialRow(primary.prefix(2))
                if primary.count > 2 { dialRow(primary.dropFirst(2)) }
            }
            if let close {
                let label = PilaType.value.planText("× " + loc("pilaTimeClose"), loc)
                    .foregroundStyle(theme.pila.ink).frame(minHeight: 24).contentShape(Rectangle())
                if exporting { label }
                else { Button(action: close) { label }.buttonStyle(.plain).modifier(PilaActionFocus()) }
            }
        }
        .frame(maxWidth: .infinity)
        .pilaEscapeEntry(id: "plan-login", active: expandedLogin, ownerTrack: "track-b") {
            router.actions.onToggleAuthDisclosure()
        }
    }

    @ViewBuilder
    var headerLamp: some View {
        if let candidate = deck.lamp.candidate, candidate.role == .lamp { PilaOrb(candidate: candidate) }
    }

    // MARK: - Header and account disclosure

    private func header() -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                PilaBrandGlyphView(source: source, size: 20)
                PilaType.title.planText(source.displayName, loc, literal: true)
                    .foregroundStyle(theme.pila.ink).fixedSize()
                PlanTierKey(tier: summary.planTier)
                Spacer(minLength: 0)
                if failure?.coolingDown(at: deck.now) != true {
                    if summary.isRefreshing {
                        PilaHatchTrack().frame(width: 24)
                            .accessibilityElement(children: .ignore).accessibilityLabel(loc("planRowSyncing"))
                    } else { refresh }
                }
                if snapshot.isSingleSource { headerLamp }
            }.frame(height: 24).pilaFirstLine()
            if source == .codex && (summary.updatedAt != nil || showsLogin) {
                HStack(spacing: 6) {
                    if let sample = summary.updatedAt {
                        PilaPlanClock { now in
                            let prefix = summary.isSampleTimestampFallback ? "FILE" : "LOG"
                            let age = PlanSummaryBuilder.formatCompactAge(since: sample, now: now)
                            PilaType.label.planText("\(prefix) · \(age)", loc).foregroundStyle(theme.pila.inkQuiet)
                        }
                    }
                    Spacer(minLength: 0)
                    if showsLogin {
                        PilaLink(title: loc("pilaLoginInfo")) { router.actions.onToggleAuthDisclosure() }
                            .accessibilityAddTraits(expandedLogin ? .isSelected : [])
                            .help(loc("codexAuthDisclosureHint"))
                    }
                }.frame(height: showsLogin ? 24 : 17)
                if expandedLogin {
                    entity(authIdentity, level: .quiet).frame(height: 17)
                        .accessibilityHint(loc("codexAuthHint"))
                }
            } else if source != .codex && summary.isOfflineCached {
                PilaBadgeKey(text: loc("pilaPlanOffline")).frame(height: 17)
            } else if source != .codex, let email = CoreKit.nonEmpty(quota?.accountEmail) {
                entity(email, level: .quiet)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 17)
            }
        }
    }

    @ViewBuilder
    private var refresh: some View {
        let icon = PilaDotGlyph(kind: .refresh, size: 18).frame(width: 24, height: 24).contentShape(Rectangle())
        if exporting { icon }
        else {
            Button { router.actions.onRetry() } label: { icon }
                .buttonStyle(.plain)
                .modifier(PilaActionFocus())
                .accessibilityLabel("\(loc("pilaPlanRefresh")) \(source.displayName)")
        }
    }

    private func entity(_ name: String, level: PilaType) -> some View {
        level.planText(name, loc, literal: true)
            .foregroundStyle(level == .label ? theme.pila.inkMuted : level == .quiet ? theme.pila.inkQuiet : theme.pila.ink)
            .lineLimit(1).truncationMode(.middle)
            .accessibilityLabel(name)
            .modifier(PlanStaticSafeHoverModifier(isStaticRender: exporting, helpText: name))
    }

    // MARK: - Compact source columns

    func gauge(diameter: CGFloat, highlighted: Bool, selected: Bool) -> some View {
        let name = HStack(spacing: 4) {
            PilaBrandGlyphView(source: source, size: 14)
            (selected ? PilaType.emphasis : .value).planText(source.planShortName, loc)
                .foregroundStyle(highlighted || selected ? theme.pila.ink : theme.pila.inkQuiet)
                .accessibilityLabel(source.displayName)
        }.fixedSize()
        let tier = PlanTierKey(tier: summary.planTier)
        return VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    name
                    tier
                }.fixedSize()
                VStack(spacing: 0) {
                    name.frame(height: 17)
                    tier.frame(height: 17)
                }
            }.frame(height: 34)
            if let window = column.upper.first {
                dial(window, title: window.pilaTitle, diameter: diameter, compact: true)
                if column.showsCacheBadge {
                    PilaBadgeKey(text: loc(summary.isOfflineCached ? "pilaPlanOfflineShort" : "pilaPlanStale"))
                        .frame(height: 17)
                }
                if let failure { compactNotice(failure) }
            } else {
                exception(diameter: diameter).frame(height: diameter)
            }
        }
    }

    @ViewBuilder
    var action: some View {
        if let action = column.action(at: deck.now) {
            let title = loc(action == .refresh ? "pilaPlanRefresh" : "retry")
            PilaLink(title: title) { router.actions.onRetry() }
                .accessibilityLabel("\(title) \(source.displayName)")
        }
    }

    @ViewBuilder
    private func exception(diameter: CGFloat) -> some View {
        if summary.status == .loading {
            PilaDotRing(layout: .build(remainingFraction: 0), diameter: diameter, showsNumeral: false)
                .accessibilityElement(children: .ignore).accessibilityLabel(loc("planRowSyncing"))
        } else {
            VStack(spacing: 0) {
                if summary.status == .staleExpired || summary.status == .noAccount {
                    let expired = summary.status == .staleExpired
                    PilaDotGlyph(kind: .flag, size: 24).padding(.bottom, 8)
                    PilaAlertKey(text: loc(expired ? "pilaPlanExpired" : "pilaPlanSignIn"))
                    reason(expired ? "pilaPlanStale" : "pilaPlanNoAccount")
                } else if let failure {
                    PilaDotGlyph(kind: failure.glyph, size: 24).padding(.bottom, 8)
                    compactNotice(failure, includeReason: true)
                } else {
                    PilaDotGlyph(kind: .signal, size: 24).padding(.bottom, 8)
                    PilaType.value.planText(loc("pilaPlanUnobserved"), loc)
                        .foregroundStyle(theme.pila.ink).frame(height: 17)
                    PilaType.label.planText(loc("pilaPlanAwaiting"), loc)
                        .foregroundStyle(theme.pila.inkMuted).frame(height: 17)
                        .accessibilityHint(loc("pilaStateUnobservedHint"))
                }
            }.multilineTextAlignment(.center)
        }
    }

    private func reason(_ key: String) -> some View {
        PilaType.value.planText(loc(key), loc).foregroundStyle(theme.pila.ink)
            .lineLimit(2).frame(minHeight: 17)
    }

    @ViewBuilder
    private func compactNotice(_ failure: PilaPlanFailure, includeReason: Bool = false) -> some View {
        switch failure.error {
        case .unauthorized:
            PilaAlertKey(text: loc("pilaPlanSignIn"))
            if includeReason { reason("pilaPlanAuthExpired") }
        case .rateLimited:
            let cooling = failure.coolingDown(at: deck.now)
            PilaAlertKey(text: cooling ? loc("pilaPlanWait") : "429")
            if cooling, let retryAt = failure.retryAt {
                PilaPlanClock(interval: 15) { now in
                    PilaType.value.planText(formatQuotaResetDuration(retryAt, now: now), loc)
                        .foregroundStyle(theme.pila.ink).frame(height: 17)
                }
            }
        case .networkFailure, .decodeFailure:
            PilaAlertKey(text: loc("pilaPlanError"))
            if includeReason { reason(failure.error == .networkFailure ? "pilaPlanOfflineShort" : "pilaPlanSchema") }
        }
    }

    private func failureRow(_ failure: PilaPlanFailure) -> some View {
        PilaPlanClock(interval: failure.retryAt == nil ? nil : 15) { now in
            HStack(spacing: 8) {
                PilaDotGlyph(kind: failure.glyph, size: 16)
                PilaAlertKey(text: failure.label(loc, at: now))
                Spacer(minLength: 0)
                if snapshot.isSingleSource { action }
            }.frame(height: 24).pilaFirstLine()
        }
    }

    // MARK: - Dials and secondary scales

    private func dialRow(_ row: ArraySlice<PlanWindowSummary>) -> some View {
        HStack(spacing: 10) {
            ForEach(row) { window in
                let title = windows.sharesColumnHeadings ? (row.startIndex == 0 ? window.label : nil) : window.pilaTitle
                dial(window, title: title, diameter: 128, compact: false).frame(width: 171)
            }
        }
        .overlay(alignment: .top) {
            if windows.sharesColumnHeadings, let duration = row.first?.durationTag {
                PilaType.label.planText(duration, loc).foregroundStyle(theme.pila.inkMuted)
                    .frame(height: 17).accessibilityHidden(true)
            }
        }
    }

    private func earlyText(_ window: PlanWindowSummary, at now: Date) -> String? {
        guard let winner = deck.winner, PlanWindowKey(winner) == PlanWindowKey(window),
              let depletion = window.pilaDepletion(updatedAt: summary.updatedAt, now: now) else { return nil }
        let duration = formatQuotaResetDuration(now.addingTimeInterval(depletion.secondsEarly), now: now)
        return loc("pilaPlanEarly") + " −" + duration
    }

    private func dial(_ window: PlanWindowSummary, title: String?, diameter: CGFloat, compact: Bool) -> some View {
        let ownsFocus = (compact || snapshot.isSingleSource) && deck.lamp == .focal(PlanWindowKey(window))
        return PilaPlanClock(interval: window.resetAt == nil ? nil : 60) { now in
            let pace = window.pilaPace(at: now)
            let reset = window.resetText(loc, at: now)
            let early = earlyText(window, at: now)
            let warning = early == nil ? window.riskText(loc, at: now) : nil
            let heading = Group {
                if let title { entity(title, level: .label) } else { Color.clear }
            }.frame(height: 17)
            VStack(spacing: 0) {
                if !compact { heading }
                PilaPlanRingFace(remaining: window.pilaRemaining, expected: pace?.expectedRemainingFraction,
                                 diameter: diameter, candidate: ownsFocus ? deck.lamp.candidate : nil)
                    .equatable()
                if compact { heading }
                PilaType.value.planText(reset ?? "—", loc).foregroundStyle(theme.pila.ink).frame(height: 17)
                Group {
                    if let alert = early ?? warning {
                        ViewThatFits(in: .horizontal) {
                            PilaAlertKey(text: alert)
                            PilaAlertKey(text: alert.replacingOccurrences(of: " ", with: ""))
                        }
                    } else if let pace {
                        PilaType.value.planText(pace.pilaText(loc), loc).foregroundStyle(theme.pila.ink)
                    } else { Color.clear }
                }.frame(height: 17)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(dialDescription(window, detail: early ?? pace?.pilaText(loc), warning: warning, reset: reset))
        }
        .modifier(burnHelp(window))
    }

    private func dialDescription(_ window: PlanWindowSummary, detail: String?, warning: String?, reset: String?) -> String {
        var parts = [window.pilaTitle, String(format: loc("planRemainingA11yFmt"), window.pilaRemaining)]
        if let warning { parts.append(warning) }
        if let detail { parts.append(detail) }
        if let eta = window.secondsToExhaustion, window.willExhaustBeforeReset {
            parts.append(String(format: loc("planETAA11yFmt"), formatQuotaBurnETADuration(eta)))
        }
        parts.append(window.pilaCoverage)
        if let reset { parts.append(reset) }
        return parts.joined(separator: ", ")
    }

    private func burnHelp(_ window: PlanWindowSummary) -> PlanStaticSafeHoverModifier {
        let tip = formatQuotaBurnTooltip(
            projection: window.burnProjection, driver: snapshot.topologyDriver,
            includeDays: QuotaPaceLogic.isWeeklyWindowDuration(window.durationSeconds ?? 0))
        let help = [window.pilaTitle, window.pilaCoverage, tip].filter { !$0.isEmpty }.joined(separator: "\n")
        return PlanStaticSafeHoverModifier(isStaticRender: exporting, helpText: help)
    }

    private func riskRow(_ risk: PilaPlanPresentationRisk) -> some View {
        HStack(spacing: 8) {
            PilaAlertKey(text: loc(risk.localizationKey))
            Spacer(minLength: 0)
            entity(risk.window.pilaTitle, level: .value)
            PilaType.value.planText("\(risk.window.pilaRemaining)%", loc).fixedSize()
        }
        .foregroundStyle(theme.pila.ink)
        .frame(height: 17)
        .accessibilityElement(children: .combine)
        .modifier(burnHelp(risk.window))
    }

    private func bandList(_ windows: ArraySlice<PlanWindowSummary>) -> some View {
        VStack(spacing: 0) {
            ForEach(windows) { window in
                PilaPlanClock(interval: window.resetAt == nil ? nil : 60) { now in
                    let pace = window.pilaPace(at: now)
                    let detail = [pace?.pilaText(loc), window.resetText(loc, at: now)]
                        .compactMap { $0 }.joined(separator: " · ")
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 0) {
                            entity(window.pilaTitle, level: .label).frame(width: 104, alignment: .leading)
                            PilaDotScale(fraction: Double(window.pilaRemaining) / 100, dotCount: 40,
                                         tick: pace?.expectedRemainingFraction)
                                .frame(maxWidth: .infinity)
                            PilaType.value.planText("\(window.pilaRemaining)%", loc)
                                .foregroundStyle(theme.pila.ink)
                                .frame(width: 44, alignment: .trailing)
                        }.frame(height: 17).pilaFirstLine()
                        HStack(spacing: 0) {
                            if let warning = earlyText(window, at: now) ?? window.riskText(loc, at: now) {
                                PilaAlertKey(text: warning).padding(.trailing, 8)
                            } else {
                                Color.clear.frame(width: 104)
                            }
                            PilaType.quiet.planText(detail, loc).foregroundStyle(theme.pila.inkQuiet).fixedSize()
                        }.frame(height: 17)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityHint(window.pilaCoverage)
                .modifier(burnHelp(window))
            }
        }
    }

    // MARK: - Source-specific ledger

    private enum LedgerRow {
        case amount(label: String, value: PilaLedgerValue, fraction: Double? = nil)
        case expired(PlanWindowSummary)
        case failure(PilaPlanFailure)
        case offline

        var height: CGFloat {
            switch self {
            case .amount(_, let value, let fraction): return value.height + (fraction == nil ? 0 : 17)
            case .failure: return 24
            default: return 17
            }
        }
    }

    private static func makeLedgerRows(quota: OAuthUsage?, column: PilaPlanColumn, loc: Localizer) -> [LedgerRow] {
        let summary = column.summary
        guard let quota, summary.status != .staleExpired || !column.upper.isEmpty else { return [] }
        var rows: [LedgerRow] = []
        func amountRow(label: String, value: String, fraction: Double? = nil) -> LedgerRow {
            .amount(label: label, value: PilaLedgerValue(value, language: loc.language), fraction: fraction)
        }
        switch summary.source {
        case .antigravity:
            let pools = [(loc("subPromptCredits"), quota.promptCredits), (loc("subFlowCredits"), quota.flowCredits),
                         (loc("subFlexCredits"), quota.flexCredits)]
                .compactMap { name, amount in amount.map { "\(name) \(formatNumber($0))" } }
            if !pools.isEmpty {
                let details = pools.joined(separator: " · ")
                let width = (details as NSString).size(withAttributes: [
                    .font: PilaType.value.nsFont(language: loc.language), .kern: PilaType.value.tracking
                ]).width
                if width <= 244 {
                    rows.append(amountRow(label: loc("subCreditsTitle"), value: details))
                } else {
                    for (index, pool) in pools.enumerated() {
                        rows.append(amountRow(label: index == 0 ? loc("subCreditsTitle") : "", value: pool))
                    }
                }
            }
            if quota.extra_usage?.is_enabled == true {
                rows.append(amountRow(label: loc("claudeExtraUsageTitle"), value: loc("pilaPlanEnabled")))
            }
        case .codex:
            if let credits = quota.codex?.credits {
                let balance: String = switch credits {
                case .unlimited: loc("codexUnlimited")
                case .metered(let amount): amount.map { NSDecimalNumber(decimal: $0).stringValue } ?? "—"
                }
                rows.append(amountRow(label: loc("codexCreditsTitle"), value: balance))
            }
            rows.append(contentsOf: summary.expiredWindows.map(LedgerRow.expired))
            for reason in quota.codex?.limitReasons ?? [] {
                rows.append(amountRow(label: loc("pilaPlanLimit"), value: reasonLabel(reason, loc: loc)))
            }
        case .claudeCode:
            if let extra = quota.extra_usage, extra.is_enabled {
                let title = loc("claudeExtraUsageTitle")
                if let used = extra.used_credits, used.isFinite && used >= 0 {
                    let amount = formatCostTabular(used / 100)
                    if let cap = extra.monthly_limit, cap.isFinite && cap > 0 {
                        rows.append(amountRow(label: title, value: "\(amount) / \(formatCostTabular(cap / 100))",
                                            fraction: used / cap))
                    } else {
                        rows.append(amountRow(label: title, value: amount))
                    }
                } else {
                    rows.append(amountRow(label: title, value: loc("pilaPlanEnabled")))
                }
            }
        }
        if !column.upper.isEmpty {
            if let failure = PilaPlanFailure(summary) { rows.append(.failure(failure)) }
            else if summary.isOfflineCached { rows.append(.offline) }
        }
        return rows
    }

    private static func reasonLabel(_ reason: CodexLimitReason, loc: Localizer) -> String {
        switch reason {
        case .rateLimit(let kind):
            return kind == "true" ? loc("codexLimitReached") : "\(loc("codexLimitReached")) · \(kind)"
        case .spendControl: return loc("codexSpendLimit")
        case .individual: return loc("codexIndividualLimit")
        }
    }

    private func ledger(_ rows: [LedgerRow]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                switch row {
                case .amount(let label, let value, let fraction):
                    entry(label, value)
                    if let fraction {
                        PilaHatchTrack(fraction: fraction)
                            .padding(.leading, 104).frame(height: 17)
                    }
                case .expired(let window):
                    HStack(spacing: 0) {
                        key(loc("pilaPlanExpired"))
                        entity(window.pilaTitle, level: .value)
                    }.frame(height: 17).pilaFirstLine()
                case .failure(let failure):
                    failureRow(failure)
                case .offline:
                    PilaBadgeKey(text: loc("pilaPlanOffline")).frame(height: 17).pilaFirstLine()
                }
            }
        }
    }

    private func key(_ label: String) -> some View {
        PilaType.label.planText(label, loc).foregroundStyle(theme.pila.inkMuted)
            .frame(width: 104, alignment: .leading)
    }

    private func entry(_ label: String, _ value: PilaLedgerValue) -> some View {
        HStack(alignment: .top, spacing: 0) {
            key(label).frame(height: 17).pilaFirstLine()
            VStack(alignment: .leading, spacing: 0) {
                ForEach(value.lines.indices, id: \.self) { index in
                    PilaType.value.text(value.lines[index], language: loc.language)
                        .foregroundStyle(theme.pila.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: PilaType.value.lineHeight)
                }
            }.frame(width: PilaLedgerValue.width, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: label + " " + value.original))
        .modifier(PlanStaticSafeHoverModifier(isStaticRender: exporting, helpText: value.original))
    }
}

// Keep the ring and numeral geometry behind an equality boundary. Only the
// pace marker, warning and readouts depend on the current minute.
private struct PilaPlanRingFace: View, Equatable {
    let remaining: Int
    let expected: Double?
    let diameter: CGFloat
    let candidate: PilaOrbCandidate?

    var body: some View {
        PilaDotRing(layout: .build(remainingFraction: Double(remaining) / 100,
                                   expectedRemainingFraction: expected),
                    diameter: diameter, candidate: candidate)
    }
}
