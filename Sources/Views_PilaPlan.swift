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

private extension EnvironmentValues {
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
    var planGlyph: PilaDotGlyphKind {
        switch self {
        case .antigravity: return .chevronA
        case .codex: return .prompt
        case .claudeCode: return .sparkle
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

    var compactBalance: String {
        [durationTag, "\(pilaRemaining)%"].compactMap { $0 }.joined(separator: " ")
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

    func orb(_ source: AgentSource, face: String) -> PilaOrbCandidate {
        let event = "plan-\(source.rawValue)-\(error.rawValue)"
        return .init(id: "\(face)-\(event)", priority: .p1, semantic: .coral, faceId: face,
                     dedupKey: event, specificity: face == "plan-sources" ? 1 : 2)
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
            PilaBadgeKey(text: short)
                .accessibilityLabel(tier ?? label)
                .modifier(PlanStaticSafeHoverModifier(isStaticRender: isStatic, helpText: tier ?? label))
        }
    }
}

struct PilaPlanDeckView: View {
    @ObservedObject var store: UsageStore
    @StateObject private var routes = PilaPlanDeckRoutes()
    @State private var latched: AgentSource?
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryPanelVisible) private var visible
    @Environment(\.telemetryStaticRender) private var exporting

    var body: some View {
        let now = Date()
        let boundary = visible && !exporting ? store.nextPlanBoundary(at: now) : nil
        let sources = store.dataSources.orderedActiveSources
        let summaries = sources.map { store.planPresentationSummary(for: $0, now: now) }
        let primary = PilaPlanAccordion.resolve(summaries, preferred: store.pilaPlanPrimarySource,
                                                latched: latched, now: now)
        VStack(spacing: 10) {
            if let summary = summaries.first(where: { $0.source == primary }) {
                let source = summary.source
                let snapshot = renderSnapshot(summary, single: sources.count == 1)
                PilaPlanSourceRenderedView(snapshot: snapshot, router: routes.bind(source, store: store))
                    .equatable()
                if sources.count > 1 {
                    PilaCard(tone: .cool, faceId: "plan-sources", kind: .register) {
                        VStack(alignment: .leading, spacing: 4) {
                            PilaType.label.planText(loc("pilaPlanSources") + String(format: " // %02d", sources.count), loc)
                                .foregroundStyle(theme.pila.inkMuted).frame(height: 17)
                            ForEach(summaries.filter { $0.source != source }) { other in
                                PilaPlanCollapsedSource(summary: other) {
                                    if store.isPlanAuthDisclosureExpanded { store.isPlanAuthDisclosureExpanded = false }
                                    store.pilaPlanPrimarySource = other.source
                                    latched = other.source
                                }
                            }
                        }
                    }
                }
            }
        }
        .environment(\.pilaPlanEpoch, now)
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .onAppear { if visible && !exporting { latched = primary } }
        .onChange(of: visible) { latched = $0 && !exporting ? primary : nil }
        .onChange(of: sources) { _ in
            if visible && !exporting { latched = primary }
        }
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

private struct PilaPlanCollapsedSource: View {
    let summary: PlanSourceSummary
    let select: () -> Void
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var exporting
    @State private var hovered = false
    @Environment(\.pilaHoverPreview) private var preview

    var body: some View {
        let highlighted = exporting ? preview == .plan(summary.source) : hovered
        let windows = PilaPlanWindows(summary, isSingleSource: false)
        let failure = PilaPlanFailure(summary)
        let row = VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                PilaDotGlyph(kind: summary.source.planGlyph, size: 12)
                (highlighted ? PilaType.emphasis : .value).planText(summary.source.displayName, loc, literal: true)
                    .foregroundStyle(theme.pila.ink).fixedSize()
                PlanTierKey(tier: summary.planTier)
                Spacer(minLength: 0)
                let balances = windows.primary.map(\.compactBalance).joined(separator: " · ")
                PilaType.quiet.planText(balances, loc).foregroundStyle(theme.pila.inkQuiet).fixedSize()
            }.frame(height: 17)
            PilaPlanClock(interval: failure?.retryAt != nil ? 15 : windows.primary.first?.resetAt != nil ? 60 : nil) { now in
                status(windows, failure: failure, now: now)
            }.frame(height: 17)
        }
        .frame(height: 34)
        .background(highlighted ? theme.pila.hoverWash : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        if exporting { row }
        else {
            Button(action: select) { row }
                .buttonStyle(.plain)
                .onHover { hovered = $0 }
                .accessibilityHint(String(format: loc("planSelectSourceA11yFmt"), summary.source.displayName))
        }
    }

    @ViewBuilder
    private func status(_ windows: PilaPlanWindows, failure: PilaPlanFailure?, now: Date) -> some View {
        if let failure {
            HStack(spacing: 6) {
                PilaOrb(candidate: failure.orb(summary.source, face: "plan-sources"), size: .inline)
                PilaAlertKey(text: failure.label(loc, at: now))
            }
        } else if summary.status == .ready {
            if let window = summary.activeWindows.first(where: { $0.pilaExhausted })
                ?? summary.activeWindows.first(where: { $0.riskText(loc, at: now) != nil }) {
                PilaAlertKey(text: "\(window.riskText(loc, at: now) ?? loc("pilaPlanRisk")) · \(window.compactBalance)")
            } else if summary.isOfflineCached {
                PilaBadgeKey(text: loc("pilaPlanOffline"))
            } else if let reset = windows.primary.first?.resetText(loc, at: now) {
                PilaType.label.planText(reset, loc).foregroundStyle(theme.pila.inkQuiet)
            } else {
                PilaType.label.planText(loc("pilaPlanRemaining"), loc).foregroundStyle(theme.pila.inkMuted)
            }
        } else {
            let message = switch summary.status {
            case .loading: loc("planRowSyncing")
            case .staleExpired: loc("codexStale")
            case .noAccount: loc("planRowNotSignedIn")
            default: loc("pilaAwaitingTurn")
            }
            PilaType.value.planText(message, loc).foregroundStyle(theme.pila.ink)
        }
    }
}

private struct PilaPlanSourceRenderedView: View, Equatable {
    let snapshot: PilaPlanSourceRenderSnapshot
    let router: PilaPlanSourceRouter
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var exporting

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.router === rhs.router && lhs.snapshot == rhs.snapshot
    }

    private var summary: PlanSourceSummary { snapshot.summary }
    private var source: AgentSource { snapshot.source }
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

    var body: some View {
        let windows = PilaPlanWindows(summary, isSingleSource: snapshot.isSingleSource)
        let rows = ledgerRows
        let hidden = max(0, summary.activeWindows.count - PilaPlanConstants.maxCollapsedWindows)
        let expanded = hidden > 0 && snapshot.isOverflowExpanded
        Group {
            if summary.status == .ready && !windows.primary.isEmpty {
                ticket(windows, rows: rows, hidden: hidden, expanded: expanded)
            } else {
                PilaCard(tone: .warm, faceId: "plan-primary-state", kind: .register) {
                    VStack(alignment: .leading, spacing: 20) {
                        header()
                        stateMessage
                        if !rows.isEmpty { ledger(rows) }
                    }
                }
            }
        }
        .pilaEscapeEntry(id: "plan-login", active: expandedLogin, ownerTrack: "track-b") {
            router.actions.onToggleAuthDisclosure()
        }
        .pilaEscapeEntry(id: "plan-overflow", active: expanded, ownerTrack: "track-b") {
            router.actions.onToggleOverflow()
        }
    }

    private func ticket(_ windows: PilaPlanWindows, rows: [LedgerRow], hidden: Int, expanded: Bool) -> some View {
        let bands = windows.secondary.dropLast(expanded ? 0 : hidden)
        let viewport = min(bands.count, PilaPlanConstants.maxExpandedWindowsBeforeScrolling - windows.primary.count)
        let risk = windows.presentationRisk(isOverflowExpanded: expanded)
        let focus = PilaPlanFocus([summary], single: snapshot.isSingleSource)
        let fallback = bands.isEmpty && rows.isEmpty
            ? PilaLedgerValue(windows.primary.map(\.compactBalance).joined(separator: " · "), language: loc.language) : nil
        let ledgerHeight = rows.reduce(fallback?.height ?? CGFloat.zero) { $0 + $1.height }
        let detailHeight = CGFloat(viewport * 34 + (hidden > 0 ? 24 : 0) + (risk == nil ? 0 : 17))
        let lower = 40 + max(17, ledgerHeight + detailHeight)
        let accountHeight: CGFloat = source == .codex
            ? (showsLogin ? 24 : 17) + (expandedLogin ? 17 : 0)
            : (summary.isOfflineCached || CoreKit.nonEmpty(quota?.accountEmail) != nil ? 17 : 0)
        let dialRows: CGFloat = windows.primary.count > 2 ? 2 : 1
        let dialHeight = 40 + 24 + accountHeight + dialRows * (16 + 17 + 128 + 34)
        return PilaTimePlanDuplex(primaryId: "plan-primary-dials", secondaryId: "plan-primary-ledger",
                                  primaryKind: .chart, secondaryKind: .register,
                                  primaryHeight: dialHeight, secondaryHeight: lower) {
            VStack(spacing: 16) {
                header()
                dialRow(windows.primary.prefix(2), focus: focus, grid: windows.primary.count == 4,
                        sharingColumns: windows.sharesColumnHeadings)
                if windows.primary.count > 2 {
                    dialRow(windows.primary.dropFirst(2), focus: focus, grid: windows.primary.count == 4,
                            sharingColumns: windows.sharesColumnHeadings)
                }
            }
        } secondary: {
            VStack(alignment: .leading, spacing: 0) {
                if let risk { riskRow(risk) }
                if bands.count > viewport {
                    if exporting {
                        bandList(bands.prefix(viewport))
                    } else {
                        ScrollView(.vertical) { bandList(bands) }.frame(height: CGFloat(viewport * 34))
                    }
                } else {
                    bandList(bands)
                }
                if hidden > 0 {
                    let title = expanded ? loc("pilaShowLess") : String(format: loc("pilaMoreItemsFormat"), hidden)
                    PilaLink(title: title) { router.actions.onToggleOverflow() }
                        .accessibilityLabel(expanded ? title : String(format: loc("planOverflowA11yFmt"), hidden))
                }
                ledger(rows)
                if let fallback { entry(loc("pilaPlanRemaining"), fallback) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Header and account disclosure

    private func header() -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                PilaDotGlyph(kind: source.planGlyph)
                PilaType.title.planText(source.displayName, loc, literal: true)
                    .foregroundStyle(theme.pila.ink).fixedSize()
                PlanTierKey(tier: summary.planTier)
                Spacer(minLength: 0)
                if summary.isRefreshing {
                    PilaHatchTrack().frame(width: 24)
                        .accessibilityElement(children: .ignore).accessibilityLabel(loc("planRowSyncing"))
                } else {
                    PilaPlanClock(interval: nil) { now in
                        if failure?.coolingDown(at: now) != true {
                            refresh
                        }
                    }
                }
            }.frame(height: 24)
            if source == .codex {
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
                        PilaLink(title: loc("codexAuthDisclosureTag")) { router.actions.onToggleAuthDisclosure() }
                            .accessibilityAddTraits(expandedLogin ? .isSelected : [])
                            .help(loc("codexAuthDisclosureHint"))
                    }
                }.frame(height: showsLogin ? 24 : 17)
                if expandedLogin {
                    entity(authIdentity, level: .quiet).frame(height: 17)
                        .accessibilityHint(loc("codexAuthHint"))
                }
            } else if summary.isOfflineCached {
                PilaBadgeKey(text: loc("pilaPlanOffline")).frame(height: 17)
            } else if let email = CoreKit.nonEmpty(quota?.accountEmail) {
                entity(email, level: .quiet)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 17)
            }
        }
    }

    @ViewBuilder
    private var refresh: some View {
        let icon = PilaDotGlyph(kind: .refresh).frame(width: 24, height: 24).contentShape(Rectangle())
        if exporting { icon }
        else {
            Button { router.actions.onRetry() } label: { icon }
                .buttonStyle(.plain)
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

    // MARK: - Embedded states and non-blocking notices

    @ViewBuilder
    private var stateMessage: some View {
        if let failure {
            failureRow(failure, face: "plan-primary-state")
        } else if summary.status == .loading {
            HStack(spacing: 16) {
                PilaType.label.planText("(\(loc("pilaLoading")))", loc).foregroundStyle(theme.pila.inkMuted)
                PilaHatchTrack()
            }
        } else if summary.status == .noAccount {
            HStack(spacing: 10) {
                PilaDotGlyph(kind: .flag, size: 24)
                VStack(alignment: .leading, spacing: 0) {
                    PilaType.value.planText(loc("planRowNotSignedIn"), loc).foregroundStyle(theme.pila.ink)
                    PilaType.label.planText(loc("pilaStateNoAccountHint"), loc).foregroundStyle(theme.pila.inkMuted)
                }
            }
        } else if summary.status == .staleExpired || summary.isOfflineCached {
            HStack(spacing: 10) {
                PilaDotGlyph(kind: .flag, size: 24)
                let reason = summary.status == .staleExpired ? loc("codexStale") : loc("pilaPlanOffline")
                PilaType.value.planText(reason, loc).foregroundStyle(theme.pila.ink)
                Spacer(minLength: 0)
                if !summary.isRefreshing { PilaLink(title: loc("pilaPlanRefresh")) { router.actions.onRetry() } }
            }
        } else {
            HStack(spacing: 10) {
                PilaDotGlyph(kind: .signal, size: 24)
                VStack(alignment: .leading, spacing: 0) {
                    PilaType.value.planText(loc("pilaAwaitingTurn"), loc).foregroundStyle(theme.pila.ink)
                    PilaType.label.planText(loc("pilaStateUnobservedHint"), loc).foregroundStyle(theme.pila.inkMuted)
                }
            }
        }
    }

    private func failureRow(_ failure: PilaPlanFailure, face: String) -> some View {
        let blocking = face == "plan-primary-state"
        return VStack(alignment: .leading, spacing: 4) {
            PilaPlanClock(interval: failure.retryAt == nil ? nil : 15) { now in
                HStack(spacing: 8) {
                    PilaDotGlyph(kind: failure.glyph, size: blocking ? 24 : 16)
                    PilaOrb(candidate: failure.orb(source, face: face), size: .inline)
                    PilaAlertKey(text: failure.label(loc, at: now))
                    Spacer(minLength: 0)
                    if !failure.coolingDown(at: now) && !summary.isRefreshing {
                        PilaLink(title: loc("retry")) { router.actions.onRetry() }
                    }
                }.frame(height: 24)
            }
            if blocking && failure.error != .rateLimited {
                let reason = switch failure.error {
                case .unauthorized: loc("pilaStateNoAccountHint")
                case .networkFailure: loc("pilaStateNetworkErrorHint")
                default: loc("quotaFetchFail")
                }
                PilaType.value.planText(reason, loc).foregroundStyle(theme.pila.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Dials and secondary scales

    private func dialRow(_ windows: ArraySlice<PlanWindowSummary>, focus: PilaPlanFocus, grid: Bool,
                         sharingColumns: Bool) -> some View {
        HStack(spacing: 10) {
            ForEach(windows) { window in
                let title = sharingColumns ? (windows.startIndex == 0 ? window.label : nil) : window.pilaTitle
                PilaPlanClock(interval: window.resetAt == nil ? nil : 60) { now in
                    dial(window, title: title, selected: focus.winner(at: now)?.id == window.id, now: now, grid: grid)
                }
                .frame(width: 171)
                .modifier(burnHelp(window))
            }
        }
        .overlay(alignment: .top) {
            if sharingColumns, let duration = windows.first?.durationTag {
                PilaType.label.planText(duration, loc).foregroundStyle(theme.pila.inkMuted)
                    .frame(height: 17).accessibilityHidden(true)
            }
        }
        .overlay(alignment: .bottom) {
            // At four windows, read each pair as a register. Shared labels
            // keep both numbers aligned under their own 128pt dial.
            if grid {
                VStack(spacing: 0) {
                    sharedLabel("planResetShortFmt")
                    sharedLabel("planPaceFmt")
                }.accessibilityHidden(true)
            }
        }
    }

    private func sharedLabel(_ key: String) -> some View {
        let name = String(format: loc(key), "").trimmingCharacters(in: .whitespaces)
        return PilaType.label.planText(name, loc).foregroundStyle(theme.pila.inkMuted).frame(height: 17)
    }

    private func dial(_ window: PlanWindowSummary, title: String?, selected: Bool, now: Date, grid: Bool) -> some View {
        let pace = window.pilaPace(at: now)
        let reset = window.resetText(loc, at: now)
        let resetValue = grid ? window.resetAt.map {
            formatQuotaResetDuration($0, now: now).replacingOccurrences(of: " ", with: "")
        } : reset
        let depletion = selected ? window.pilaDepletion(updatedAt: summary.updatedAt, now: now) : nil
        let early = depletion.map {
            let duration = formatQuotaResetDuration(now.addingTimeInterval($0.secondsEarly), now: now)
            return loc("pilaPlanEarly") + " −" + (grid ? duration.replacingOccurrences(of: " ", with: "") : duration)
        }
        let candidate = early == nil ? nil : PilaOrbCandidate(
            id: "plan-early-\(window.id)", priority: .p1, semantic: .coral, faceId: "plan-primary-dials",
            dedupKey: "plan-early-\(window.id)", specificity: 2)
        let warning = selected ? nil : window.riskText(loc, at: now)
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                if let title { entity(title, level: .label) }
                if let warning { PilaAlertKey(text: warning) }
            }.frame(height: 17)
            PilaPlanRingFace(remaining: window.pilaRemaining, candidate: candidate)
                .equatable()
                .overlay {
                    if let point = pace?.pilaRingPoint {
                        Circle().stroke(theme.pila.inkMuted, lineWidth: 1)
                            .frame(width: 5.5, height: 5.5)
                            .position(x: point.x * 128, y: point.y * 128)
                    }
                }
            PilaType.value.planText(resetValue ?? "—", loc).foregroundStyle(theme.pila.ink).frame(height: 17)
            Group {
                if let early { PilaAlertKey(text: early) }
                else if let pace {
                    PilaType.value.planText(grid ? formatSignedPaceDelta(pace.paceDeltaPercent) : pace.pilaText(loc), loc)
                        .foregroundStyle(theme.pila.ink)
                } else { Color.clear }
            }.frame(height: 17)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(dialDescription(window, detail: early ?? pace?.pilaText(loc), warning: warning, reset: reset))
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
            PilaType.value.planText(loc(risk.localizationKey), loc).fixedSize()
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
                        }.frame(height: 17)
                        HStack(spacing: 0) {
                            Group {
                                if let warning = window.riskText(loc, at: now) { PilaAlertKey(text: warning) }
                                else { Color.clear }
                            }.frame(width: 104, alignment: .leading)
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

    private var ledgerRows: [LedgerRow] {
        guard let quota else { return [] }
        var rows: [LedgerRow] = []
        func amountRow(label: String, value: String, fraction: Double? = nil) -> LedgerRow {
            .amount(label: label, value: PilaLedgerValue(value, language: loc.language), fraction: fraction)
        }
        switch source {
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
                rows.append(amountRow(label: loc("pilaPlanLimit"), value: reasonLabel(reason)))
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
        if summary.status == .ready && !summary.activeWindows.isEmpty {
            if let failure { rows.append(.failure(failure)) }
            else if summary.isOfflineCached { rows.append(.offline) }
        }
        return rows
    }

    private func reasonLabel(_ reason: CodexLimitReason) -> String {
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
                    }.frame(height: 17)
                case .failure(let failure):
                    failureRow(failure, face: "plan-primary-ledger")
                case .offline:
                    HStack(spacing: 8) {
                        PilaDotGlyph(kind: .flag)
                        PilaType.value.planText(loc("pilaPlanOffline"), loc).foregroundStyle(theme.pila.ink)
                    }.frame(height: 17)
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
            key(label).frame(minHeight: 17)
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
    let candidate: PilaOrbCandidate?

    var body: some View {
        PilaDotRing(layout: .build(remainingFraction: Double(remaining) / 100), candidate: candidate)
    }
}
