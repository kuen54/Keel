import SwiftUI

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

struct PilaPlanDeckView: View {
    @ObservedObject var store: UsageStore
    @StateObject private var pilaRoutes = PilaPlanDeckRoutes()
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryPanelVisible) private var isPanelVisible
    @Environment(\.telemetryStaticRender) private var isStaticRender

    var body: some View {
        let now = Date()
        let boundary = isPanelVisible && !isStaticRender ? store.nextPlanBoundary(at: now) : nil
        let summaries = store.dataSources.orderedActiveSources.map { store.planPresentationSummary(for: $0, now: now) }
        let single = summaries.count == 1
        let ready = summaries.filter {
            if case .ready = store.effectiveQuotaPhase(for: $0.source) { return true }
            return false
        }
        let focus = PilaPlanFocus(ready, single: single)
        let context = PilaRenderContext(
            revision: store.quotaClockRevision, effectiveUsageSources: store.dataSources.effectiveUsageSources,
            usageFilter: store.dataSources.usageFilter, deviceScopeRevision: store.deviceScopeRevision,
            theme: theme.cacheKey, language: loc.language)
        VStack(spacing: 8) {
            ForEach(Array(summaries.enumerated()), id: \.element.id) { index, summary in
                let source = summary.source
                let snapshot = PilaPlanSourceRenderSnapshot(
                    context: context, source: source, phase: store.effectiveQuotaPhase(for: source), summary: summary,
                    isOverflowExpanded: store.expandedPlanSources.contains(source), isSingleSource: single,
                    isAlternateCoolCard: !index.isMultiple(of: 2),
                    isAuthDisclosureExpanded: source == .codex && store.isPlanAuthDisclosureExpanded,
                    compact: !single, topologyDriver: store.activeTopologyDriver(for: source))
                PilaPlanSourceRenderedView(snapshot: snapshot, router: pilaRoutes.bind(source, store: store), focus: focus)
                    .equatable()
            }
        }
        .environment(\.pilaPlanEpoch, now)
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 2)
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
}

struct PilaPlanSourceRenderedView: View, Equatable {
    let snapshot: PilaPlanSourceRenderSnapshot
    let router: PilaPlanSourceRouter
    var focus = PilaPlanFocus([], single: false)

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.router === rhs.router && lhs.snapshot == rhs.snapshot && lhs.focus == rhs.focus
    }

    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStaticRender

    private var summary: PlanSourceSummary { snapshot.summary }
    private var cardTone: PilaCardTone { snapshot.isAlternateCoolCard ? .cool : .warm }
    private var hairline: Color { cardTone == .cool ? theme.pila.hairlineCool : theme.pila.hairlineWarm }

    // A phase without a snapshot takes precedence over any previous summary.
    private var status: PlanSourceRowStatus {
        switch snapshot.phase {
        case .loading: return .loading
        case .noAccount: return .noAccount
        case .failed(let error, let retryAt): return .failed(error: error, retryAt: retryAt)
        case .ready:
            if summary.status == .ready && summary.activeWindows.isEmpty {
                return summary.expiredWindows.isEmpty ? .unobserved : .staleExpired
            }
            return summary.status
        }
    }

    private var authIdentity: String {
        guard snapshot.source == .codex, let codex = snapshot.phase.snapshot?.codex else { return "" }
        return [codex.authPlanTier, codex.accountEmail].compactMap { CoreKit.nonEmpty($0) }.joined(separator: " · ")
    }

    private var showsAuth: Bool {
        snapshot.isAuthDisclosureExpanded && !isStaticRender && !authIdentity.isEmpty
    }

    var body: some View {
        let ledger = ledgerRows
        if status == .ready {
            let windows = PilaPlanWindows(summary, isSingleSource: snapshot.isSingleSource)
            let risk = windows.presentationRisk(isOverflowExpanded: snapshot.isOverflowExpanded)
            if !windows.secondary.isEmpty || !ledger.isEmpty {
                let rows = SecondaryRows(windows, expanded: snapshot.isOverflowExpanded)
                let primaryHeight = Metrics.header + (showsAuth ? Metrics.auth : 0)
                    + (risk == nil ? 0 : Metrics.risk)
                    + CGFloat((windows.primary.count + 1) / 2) * Metrics.dial
                let divider = !rows.visible.isEmpty
                let secondaryHeight = rows.height + ledger.reduce(0) { $0 + $1.height(divider: divider) } + 8
                let gap = PilaBridgeTicketMetrics().seamGap
                let height = primaryHeight + gap + secondaryHeight
                PilaSplitTicketCard(splitFraction: (primaryHeight + gap / 2) / height, tone: cardTone) {
                    upperPane(windows, risk: risk)
                } secondary: {
                    VStack(spacing: 0) {
                        secondaryRows(rows)
                        ledgerView(ledger, divider: divider)
                    }
                    .padding(.horizontal, 14)
                }
                .frame(height: height)
            } else {
                PilaCard(tone: cardTone, cornerRadius: 13) {
                    upperPane(windows, risk: risk).padding(.bottom, 4)
                }
            }
        } else {
            PilaCard(tone: cardTone, cornerRadius: 13) {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    stateMessage.padding(.vertical, 6)
                    ledgerView(ledger)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            }
        }
    }

    private enum Metrics {
        static let header: CGFloat = 34
        static let auth: CGFloat = 18
        static let risk: CGFloat = 28
        static let dial: CGFloat = 146
        static let band: CGFloat = 34
        static let bandWidth: CGFloat = 186
        static let overflow: CGFloat = 26
    }

    private func upperPane(_ windows: PilaPlanWindows, risk: PilaPlanPresentationRisk?) -> some View {
        VStack(spacing: 0) {
            header
            if let risk {
                riskBanner(risk).frame(height: Metrics.risk)
            }
            dialRow(windows.primary.prefix(2))
            if windows.primary.count > 2 { dialRow(windows.primary.dropFirst(2)) }
        }
        .padding(.horizontal, 14)
    }

    @ViewBuilder
    private var stateMessage: some View {
        switch status {
        case .loading: loading
        case .noAccount:
            stateRow(.at, text: noAccountText, color: theme.pila.inkSecondary, hint: loc("pilaStateNoAccountHint"))
        case .failed(let error, let retryAt): failure(error, retryAt: retryAt)
        case .staleExpired:
            stateRow(.hourglass, text: loc("codexStale"), color: theme.pila.signalTextAmber,
                     retryEnabled: canRefresh, showExpired: true)
        case .unobserved:
            stateRow(.signal, text: loc(snapshot.source == .codex ? "codexUnobserved" : "planRowUnobserved"),
                     color: theme.pila.inkSecondary, hint: loc("pilaStateUnobservedHint"), retryEnabled: canRefresh)
        case .ready: EmptyView()
        }
    }

    // MARK: - Source identity

    private var header: some View {
        let quota = snapshot.phase.snapshot
        let identity = authIdentity
        let expanded = showsAuth
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                AgentSourceIcon(source: snapshot.source, size: 13, color: theme.pila.inkPrimary)
                    .accessibilityHidden(true)
                Text(snapshot.source.displayName)
                    .font(.system(size: 14.5, weight: .semibold))
                    .tracking(-0.25)
                    .foregroundStyle(theme.pila.inkPrimary)
                    .lineLimit(1)
                    .fixedSize()
                if let tier = PlanSummaryBuilder.compactTierLabel(summary.planTier) {
                    PilaOvalBadge(text: tier, tone: cardTone)
                        .layoutPriority(1)
                }
                Spacer(minLength: 0)
                if snapshot.source == .codex {
                    if let stamp = summary.updatedAt {
                        let prefix = summary.isSampleTimestampFallback ? "FILE" : "LOG"
                        PilaPlanClock(interval: 60) { now in
                            let age = PlanSummaryBuilder.formatCompactAge(since: stamp, now: now)
                            monoText("\(prefix) · \(age)", 8.5, color: theme.pila.readableMetaInk, tabular: true)
                                .fixedSize()
                        }
                    }
                    if !identity.isEmpty {
                        capsule(loc("codexAuthDisclosureTag"), token: "auth", disclosure: expanded,
                                help: loc("codexAuthDisclosureHint"), action: { router.actions.onToggleAuthDisclosure() })
                    }
                } else if summary.isOfflineCached {
                    PilaOvalBadge(text: loc("subOfflineCached"), tone: cardTone, accent: theme.pila.signalTextAmber)
                        .fixedSize()
                } else if let email = CoreKit.nonEmpty(quota?.accountEmail) {
                    monoText(email, 9, weight: .medium, color: theme.pila.inkSecondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                if summary.isRefreshing {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 9)).foregroundStyle(theme.pila.inkSecondary)
                        .frame(width: 10, height: 10)
                        .accessibilityLabel(loc("planRowSyncing"))
                }
            }
            .frame(height: Metrics.header)
            if expanded {
                HStack(spacing: 5) {
                    monoText(loc("codexAuthHint"), 8.5, color: theme.pila.readableMetaInk).fixedSize()
                    monoText("· \(identity)", 8.5, color: theme.pila.inkSecondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                .frame(height: Metrics.auth)
            }
        }
    }

    // MARK: - Shared controls and state rows

    @ViewBuilder
    private func capsule(_ title: String, token: String, enabled: Bool = true, disclosure: Bool? = nil,
                         help: String = "", label: String? = nil, action: @escaping () -> Void) -> some View {
        let ink = enabled ? theme.pila.inkSecondary : theme.pila.readableMetaInk
        let content = HStack(spacing: 4) {
            monoText(title, 8.5, weight: .medium, color: ink, tracking: 0.3)
            if let disclosure {
                Image(systemName: disclosure ? "chevron.up" : "chevron.down")
                    .font(.system(size: 7, weight: .medium))
                    .foregroundStyle(ink)
            }
        }
        .fixedSize()
        .padding(.horizontal, 8)
        .frame(height: 18)
        .background(enabled ? theme.pila.cardElevated : cardTone.fill(theme.pila), in: Capsule())

        if #available(macOS 14, *) {
            content.modifier(PlanStaticSafeTapModifier(
                isStaticRender: isStaticRender, cursorToken: "pila-plan-\(snapshot.source.rawValue)-\(token)",
                enabled: enabled, helpText: help, a11yLabel: label ?? title, a11yActionName: title,
                isSelected: disclosure == true, onHoverChanged: nil, onTap: action
            ))
        } else if isStaticRender {
            content
        } else {
            // The shared modifier's Return/Space handler is only available on macOS 14+.
            Button(action: action) { content }
                .buttonStyle(.plain)
                .disabled(!enabled)
                .accessibilityLabel(label ?? title)
                .accessibilityAddTraits(disclosure == true ? .isSelected : [])
                .modifier(PlanStaticSafeHoverModifier(isStaticRender: isStaticRender, helpText: help))
        }
    }

    private var loading: some View {
        HStack(spacing: 10) {
            PilaDotMatrixGlyph(kind: .hourglass)
            monoText(loc("planRowSyncing"), 9, color: theme.pila.readableMetaInk).fixedSize()
            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(hairline).frame(height: 5)
                Capsule().fill(hairline).frame(maxWidth: 118).frame(height: 5)
            }
            .accessibilityHidden(true)
        }
    }

    private var noAccountText: String {
        switch snapshot.source {
        case .antigravity: return loc("subNoToken")
        case .codex: return loc("codexNoToken")
        case .claudeCode: return loc("claudeNoToken")
        }
    }

    private func errorText(_ error: CoreQuotaError) -> String {
        switch error {
        case .unauthorized:
            switch snapshot.source {
            case .antigravity: return loc("quotaTokenExpired")
            case .codex: return loc("codexTokenExpired")
            case .claudeCode: return loc("claudeTokenExpired")
            }
        case .rateLimited: return loc("quotaRateLimited")
        case .decodeFailure: return loc("quotaDecodeFail")
        case .networkFailure: return loc("quotaFetchFail")
        }
    }

    private func errorColor(_ error: CoreQuotaError) -> Color {
        error == .rateLimited ? theme.pila.signalTextAmber : theme.pila.signalTextRed
    }

    private var canRefresh: Bool {
        guard !summary.isRefreshing else { return false }
        switch summary.notice {
        case .rateLimited(let retryAt): return retryAt == nil
        case .staleError(.rateLimited): return false
        default: return true
        }
    }

    private func retry(enabled: Bool) -> some View {
        capsule(loc("retry"), token: "retry", enabled: enabled,
                label: "\(loc("retry")) \(snapshot.source.displayName)", action: { router.actions.onRetry() })
    }

    @ViewBuilder
    private func failure(_ error: CoreQuotaError, retryAt: Date?) -> some View {
        let text = errorText(error)
        let ink = errorColor(error)
        switch error {
        case .rateLimited:
            stateRow(.hourglass, text: text, color: ink, hint: loc("pilaStateRateLimitedHint"),
                     retryEnabled: retryAt == nil, retryAt: retryAt)
        case .unauthorized:
            stateRow(.at, text: text, color: ink)
        case .networkFailure:
            stateRow(.flag, text: text, color: ink, hint: loc("pilaStateNetworkErrorHint"))
        case .decodeFailure:
            stateRow(.flag, text: text, color: ink)
        }
    }

    private func stateRow(_ glyph: PilaDotGlyphKind, text: String, color: Color,
                          hint: String? = nil, retryEnabled: Bool = true, showExpired: Bool = false, retryAt: Date? = nil) -> some View {
        HStack(spacing: 10) {
            PilaDotMatrixGlyph(kind: glyph)
            VStack(alignment: .leading, spacing: 5) {
                if let retryAt {
                    retryCountdown(retryAt)
                } else {
                    monoText(text, 9, color: color).fixedSize(horizontal: false, vertical: true)
                }
                if let hint {
                    monoText(hint, 8.5, color: theme.pila.readableMetaInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if showExpired && !summary.expiredWindows.isEmpty { expiredTitles }
            }
            Spacer(minLength: 0)
            retry(enabled: retryEnabled)
        }
    }

    // MARK: - Quota windows

    private func riskBanner(_ risk: PilaPlanPresentationRisk) -> some View {
        let window = risk.window
        let ink = theme.pila.signalTextRed
        return HStack(spacing: 8) {
            monoText(loc(risk.localizationKey), 8.5, color: ink)
                .fixedSize()
            Spacer(minLength: 0)
            monoText(window.pilaTitle, 9, weight: .medium, color: ink)
                .lineLimit(1).truncationMode(.middle)
            PilaPlanClock(interval: risk.kind == .hiddenLow || window.pilaExhausted ? nil : 60) { now in
                let depletion = risk.kind == .hiddenLow ? nil : window.pilaDepletion(updatedAt: summary.updatedAt, now: now)
                let detail = depletion?.text(loc)
                    ?? String(format: loc("planRemainingA11yFmt"), window.pilaRemaining)
                monoText(detail, 8.5, color: ink, tabular: true).fixedSize()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(theme.pila.cardElevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityElement(children: .combine)
        .modifier(PlanStaticSafeHoverModifier(isStaticRender: isStaticRender, helpText: loc("planOtherPoolRiskHelp")))
    }

    private func dialRow(_ windows: ArraySlice<PlanWindowSummary>) -> some View {
        HStack(spacing: 10) {
            ForEach(windows) { window in
                dial(window)
            }
            if windows.count == 1 && summary.activeWindows.count > 1 {
                Color.clear.frame(maxWidth: .infinity)
            }
        }
        .frame(height: Metrics.dial)
    }

    private func dial(_ window: PlanWindowSummary) -> some View {
        PilaPlanStaticDial(
            title: window.pilaTitle, remaining: window.pilaRemaining,
            themeKey: snapshot.context.theme, language: snapshot.context.language
        )
        .equatable()
        .accessibilityHidden(true)
        .overlay {
            PilaPlanClock(interval: window.resetAt == nil ? nil : 60) { now in
                let winner = focus.winner(at: now)
                dialReadout(window, now: now, urgent: winner?.id == window.id && winner?.source == snapshot.source)
            }
        }
        .modifier(burnHelp(window))
    }

    private func dialReadout(_ window: PlanWindowSummary, now: Date, urgent: Bool) -> some View {
        let pace = window.pilaPace(at: now)
        let depletion = window.pilaDepletion(updatedAt: summary.updatedAt, now: now)
        let reset = window.resetAt.map { formatQuotaResetDuration($0, now: now).uppercased() }
        let ink = depletion != nil || window.pilaCritical ? theme.pila.signalTextRed : theme.pila.inkSecondary
        return ZStack {
            Color.clear
            if urgent {
                PilaPlanStaticDialFace(remaining: window.pilaRemaining, focusOverlayOnly: true,
                                       themeKey: snapshot.context.theme, language: snapshot.context.language)
                    .equatable()
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            } else if let pace {
                let point = pace.pilaRingPoint
                Circle().stroke(theme.isDark ? theme.pila.opticalMint : theme.pila.signalTextMint, lineWidth: 1.6)
                    .frame(width: 5.5, height: 5.5)
                    .offset(x: 128 * (point.x - 0.5), y: 128 * (point.y - 0.5))
                    .allowsHitTesting(false)
            }
            if let reset {
                monoText(String(format: loc("planResetShortFmt"), reset), 8.5, weight: .medium,
                         color: theme.pila.inkSecondary, tabular: true)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: 64)
                    .offset(y: 47)
            }
            if let detail = depletion?.text(loc) ?? pace?.pilaText(loc) {
                monoText(detail, 9.5, weight: .semibold, color: ink, tabular: true)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .offset(y: 62)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(dialAccessibility(window, pace: pace, depletion: depletion, reset: reset))
    }

    private func dialAccessibility(_ window: PlanWindowSummary, pace: QuotaPaceSnapshot?,
                                   depletion: PilaPlanDepletion?, reset: String?) -> String {
        var parts = [window.pilaTitle, String(format: loc("planRemainingA11yFmt"), window.pilaRemaining)]
        if let detail = depletion?.text(loc) ?? pace?.pilaText(loc) { parts.append(detail) }
        if depletion != nil, let eta = window.secondsToExhaustion {
            parts.append(String(format: loc("planETAA11yFmt"), formatQuotaBurnETADuration(eta)))
        }
        parts.append(window.pilaCoverage)
        if let reset { parts.append(String(format: loc("planResetA11yFmt"), reset)) }
        return parts.joined(separator: ", ")
    }

    private func burnHelp(_ window: PlanWindowSummary) -> PlanStaticSafeHoverModifier {
        let tip = formatQuotaBurnTooltip(
            projection: window.burnProjection, driver: snapshot.topologyDriver,
            includeDays: QuotaPaceLogic.isWeeklyWindowDuration(window.durationSeconds ?? 0)
        )
        let help = [window.pilaTitle, window.pilaCoverage, tip].filter { !$0.isEmpty }.joined(separator: "\n")
        return PlanStaticSafeHoverModifier(isStaticRender: isStaticRender, helpText: help)
    }

    private struct SecondaryRows {
        let visible: ArraySlice<PlanWindowSummary>
        let hiddenCount: Int
        let expanded: Bool
        let viewportCount: Int

        init(_ windows: PilaPlanWindows, expanded: Bool) {
            let count = windows.primary.count + windows.secondary.count
            hiddenCount = max(0, count - PilaPlanConstants.maxCollapsedWindows)
            self.expanded = hiddenCount > 0 && expanded
            visible = windows.secondary.dropLast(self.expanded ? 0 : hiddenCount)
            viewportCount = min(visible.count, PilaPlanConstants.maxExpandedWindowsBeforeScrolling - windows.primary.count)
        }

        var viewportHeight: CGFloat { CGFloat(viewportCount) * Metrics.band }
        var height: CGFloat { viewportHeight + (hiddenCount > 0 ? Metrics.overflow : 0) }
    }

    @ViewBuilder
    private func secondaryRows(_ rows: SecondaryRows) -> some View {
        let content = VStack(spacing: 0) {
            ForEach(rows.visible) { window in secondaryRow(window) }
        }
        if rows.visible.count > rows.viewportCount {
            if isStaticRender {
                content.frame(height: rows.viewportHeight, alignment: .top).clipped()
            } else {
                ScrollView(.vertical) { content }
                    .frame(height: rows.viewportHeight)
            }
        } else {
            content
        }
        if rows.hiddenCount > 0 {
            let title = rows.expanded ? loc("pilaShowLess") : String(format: loc("pilaMoreItemsFormat"), rows.hiddenCount)
            let label = rows.expanded ? title : String(format: loc("planOverflowA11yFmt"), rows.hiddenCount)
            capsule(title, token: "overflow", disclosure: rows.expanded, label: label) { router.actions.onToggleOverflow() }
                .frame(maxWidth: .infinity, minHeight: Metrics.overflow)
        }
    }

    private func bandHeading(_ title: String, amount: String, critical: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            monoText(title, 9.5, weight: .semibold, color: theme.pila.inkPrimary, tracking: 0.2)
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            monoText(amount, 11, weight: .semibold, color: critical ? theme.pila.signalTextRed : theme.pila.inkPrimary, tabular: true)
                .lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
        }
    }

    private func secondaryRow(_ window: PlanWindowSummary) -> some View {
        let remaining = window.pilaRemaining
        return VStack(spacing: 2) {
            bandHeading(window.pilaTitle, amount: "\(remaining)%", critical: window.pilaCritical)
            ZStack(alignment: .leading) {
                PilaCeramicDotBandView(fraction: Double(remaining) / 100.0)
                    .equatable()
                    .frame(width: Metrics.bandWidth, height: 8)
                PilaPlanClock(interval: window.resetAt == nil ? nil : 60) { now in
                    bandReadout(window, now: now)
                }
            }
        }
        .frame(height: Metrics.band)
        .accessibilityElement(children: .combine)
        .accessibilityHint(window.pilaCoverage)
        .modifier(burnHelp(window))
    }

    private func bandReadout(_ window: PlanWindowSummary, now: Date) -> some View {
        let pace = window.pilaPace(at: now)
        let depletion = window.pilaDepletion(updatedAt: summary.updatedAt, now: now)
        let detail = depletion?.text(loc) ?? pace?.pilaText(loc)
        let reset = window.resetAt.map {
            String(format: loc("planResetShortFmt"), formatQuotaResetDuration($0, now: now).uppercased())
        }
        let ink = depletion != nil || window.pilaExhausted ? theme.pila.signalTextRed : theme.pila.inkSecondary
        let suffix = reset.map { (detail == nil ? "" : " · ") + $0 } ?? ""
        let resetText = Text(verbatim: suffix).foregroundColor(theme.pila.inkSecondary)
        return HStack(spacing: 4) {
            Color.clear.frame(width: Metrics.bandWidth, height: 8)
                .overlay(alignment: .leading) {
                    if let pace {
                        Rectangle().fill(theme.pila.inkSecondary)
                            .frame(width: 0.9, height: 8)
                            .offset(x: pace.pilaTickX(width: Metrics.bandWidth) - 0.45)
                            .accessibilityHidden(true)
                    }
                }
            Spacer(minLength: 0)
            Text("\(detail ?? "")\(resetText)")
                .font(.mono(9, weight: .medium, tabular: true))
                .foregroundStyle(ink)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    // MARK: - Account ledger

    // The same rows drive both the height of the die cut and its contents.
    private enum LedgerRow {
        case credits(OAuthUsage)
        case extraEnabled
        case extraUsage(OAuthExtraUsage)
        case codexCredits(CodexQuotaUsage.Credits)
        case expired
        case limits([CodexLimitReason])
        case notice(QuotaRefreshNotice)

        func height(divider: Bool) -> CGFloat {
            switch self {
            case .credits: return divider ? 28 : 23
            case .extraUsage: return 33
            case .expired, .limits: return 30
            case .notice: return 32
            case .codexCredits, .extraEnabled: return 22
            }
        }
    }

    private var ledgerRows: [LedgerRow] {
        guard let quota = snapshot.phase.snapshot else { return [] }
        var rows = [LedgerRow]()
        switch snapshot.source {
        case .antigravity:
            if quota.hasCredits { rows.append(.credits(quota)) }
            if quota.extra_usage?.is_enabled == true { rows.append(.extraEnabled) }
        case .codex:
            if let credits = quota.codex?.credits { rows.append(.codexCredits(credits)) }
            if status != .staleExpired && !summary.expiredWindows.isEmpty { rows.append(.expired) }
            if let reasons = quota.codex?.limitReasons, !reasons.isEmpty { rows.append(.limits(reasons)) }
        case .claudeCode:
            if let extra = quota.extra_usage, extra.is_enabled { rows.append(.extraUsage(extra)) }
        }
        if summary.notice != .none { rows.append(.notice(summary.notice)) }
        return rows
    }

    private func ledgerView(_ rows: [LedgerRow], divider: Bool = false) -> some View {
        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
            ledgerEntry(row, divider: divider).frame(height: row.height(divider: divider))
        }
    }

    @ViewBuilder
    private func ledgerEntry(_ row: LedgerRow, divider: Bool) -> some View {
        switch row {
        case .credits(let quota):
            VStack(spacing: 0) {
                if divider {
                    Rectangle().fill(hairline).frame(height: 0.5).padding(.top, 4)
                }
                credits(quota).frame(height: 23)
            }
        case .extraEnabled:
            entry("EXTRA") { value(loc("subExtraOn"), color: theme.pila.inkSecondary) }
        case .extraUsage(let extra): extraUsage(extra)
        case .codexCredits(let credits):
            entry(loc("codexCreditsTitle")) {
                switch credits {
                case .unlimited: PilaOvalBadge(text: loc("codexUnlimited"), tone: cardTone)
                case .metered(let amount): value(amount.map { NSDecimalNumber(decimal: $0).stringValue } ?? "—")
                }
            }
        case .expired:
            entry(loc("codexStale"), warning: true) { expiredTitles }
        case .limits(let reasons):
            let message = reasons.map(reasonLabel).joined(separator: " · ")
            entry("LIMIT", warning: true) {
                value(message, color: theme.pila.signalTextAmber)
                    .modifier(PlanStaticSafeHoverModifier(isStaticRender: isStaticRender, helpText: message))
            }
        case .notice(.none): EmptyView()
        case .notice(.rateLimited(let retryAt)):
            notice(.rateLimited, retryAt: retryAt, showRetry: retryAt == nil)
        case .notice(.staleError(let error)):
            notice(error, retryAt: nil, showRetry: error != .rateLimited)
        }
    }

    private func key(_ text: String, warning: Bool = false) -> some View {
        monoText(text.uppercased(), 8.5, color: warning ? theme.pila.signalTextAmber : theme.pila.readableMetaInk,
                 tracking: 0.5).fixedSize()
    }

    private func value(_ text: String, color: Color? = nil) -> some View {
        monoText(text, 9, color: color ?? theme.pila.inkPrimary, tabular: true)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func entry<Value: View>(_ title: String, warning: Bool = false, @ViewBuilder content: () -> Value) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            key(title, warning: warning)
            Spacer(minLength: 0)
            content().multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private func credits(_ quota: OAuthUsage) -> some View {
        let pools: [(name: String, amount: Int)] = [
            (loc("subPromptCredits"), quota.promptCredits),
            (loc("subFlowCredits"), quota.flowCredits),
            (loc("subFlexCredits"), quota.flexCredits)
        ].compactMap { name, amount in amount.map { (name, $0) } }
        let title = loc("subCreditsTitle")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                key(title)
                Spacer(minLength: 0)
                ForEach(pools, id: \.name) { pool in
                    HStack(spacing: 5) {
                        monoText(pool.name.uppercased(), 8, color: theme.pila.readableMetaInk).fixedSize()
                        value(formatNumber(pool.amount), color: theme.pila.inkSecondary).fixedSize()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                key(title)
                let details = pools.map { "\($0.name.uppercased()) \(formatNumber($0.amount))" }.joined(separator: "  ")
                monoText(details, 8.5, color: theme.pila.inkSecondary, tabular: true)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .modifier(PlanStaticSafeHoverModifier(isStaticRender: isStaticRender, helpText: details))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var expiredTitles: some View {
        let titles = summary.expiredWindows.map(\.pilaTitle).joined(separator: ", ")
        return monoText(titles, 9, color: theme.pila.readableMetaInk, tabular: true)
            .lineLimit(2)
            .modifier(PlanStaticSafeHoverModifier(isStaticRender: isStaticRender, helpText: titles))
    }

    private func reasonLabel(_ reason: CodexLimitReason) -> String {
        switch reason {
        case .rateLimit(let kind):
            return kind == "true" ? loc("codexLimitReached") : "\(loc("codexLimitReached")) · \(kind)"
        case .spendControl: return loc("codexSpendLimit")
        case .individual: return loc("codexIndividualLimit")
        }
    }

    @ViewBuilder
    private func extraUsage(_ extra: OAuthExtraUsage) -> some View {
        let title = loc("claudeExtraUsageTitle")
        let used = extra.used_credits.map { max(0, $0) / 100.0 }
        let limit = extra.monthly_limit.map { max(0, $0) / 100.0 }
        if let used, let limit, limit > 0 {
            VStack(spacing: 2) {
                bandHeading(title, amount: "\(formatCostTabular(used)) / \(formatCostTabular(limit))")
                HStack {
                    PilaCeramicDotBandView(fraction: used / limit)
                        .frame(width: Metrics.bandWidth, height: 8)
                    Spacer()
                    monoText(spentLabel, 8.5, weight: .medium, color: theme.pila.readableMetaInk)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title + ", " + String(format: loc("pilaExtraUsageSpentFmt"),
                                                      formatCostTabular(used), formatCostTabular(limit)))
        } else if let used {
            entry(title) { value(formatCostTabular(used)) }
        } else {
            entry(title) { value(loc("claudeExtraUsageEnabled"), color: theme.pila.inkSecondary) }
        }
    }

    private var spentLabel: String {
        switch loc.language {
        case .en: return "SPENT"
        case .zhHans, .zhHant: return "已花"
        case .ja: return "使用済"
        }
    }

    private func retryCountdown(_ date: Date) -> some View {
        PilaPlanClock(interval: 15) { now in
            let duration = formatQuotaResetDuration(date, now: now, includeDays: false)
            let text = date > now ? String(format: loc("quotaRateLimitedRetry"), duration) : errorText(.rateLimited)
            value(text, color: errorColor(.rateLimited))
        }
    }

    private func notice(_ error: CoreQuotaError, retryAt: Date?, showRetry: Bool) -> some View {
        HStack(spacing: 8) {
            if let retryAt {
                retryCountdown(retryAt)
            } else {
                value(errorText(error), color: errorColor(error))
            }
            Spacer(minLength: 0)
            // Empty and expired cards already have the same action beside the state message.
            if showRetry && status == .ready { retry(enabled: !summary.isRefreshing) }
        }
    }
}

// The clock overlay is outside both equality boundaries. Even the 40-point
// geometry is built only when the snapshot inputs to this column change.
private struct PilaPlanStaticDial: View, Equatable {
    let title: String
    let remaining: Int
    let themeKey: AGYTheme.CacheKey
    let language: AppLanguage

    var body: some View {
        ZStack {
            PilaPlanStaticDialFace(remaining: remaining, focusOverlayOnly: false,
                                   themeKey: themeKey, language: language)
                .equatable()
            PilaPlanDialHeader(title: title).offset(y: -69)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct PilaPlanStaticDialFace: View, Equatable {
    let remaining: Int
    let focusOverlayOnly: Bool
    let themeKey: AGYTheme.CacheKey
    let language: AppLanguage

    var body: some View {
        let layout = PilaDotRingDialLayout.build(remainingFraction: Double(remaining) / 100.0)
        PilaDotRingDialView(layout: layout, diameter: 128, isUrgentFocus: focusOverlayOnly,
                            showsExpectedPaceRing: false, showsNumeral: !focusOverlayOnly,
                            focusOverlayOnly: focusOverlayOnly)
    }
}

private struct PilaPlanDialHeader: View {
    let title: String
    @Environment(\.agyTheme) private var theme

    var body: some View {
        monoText(title, 10, weight: .semibold, color: theme.pila.inkPrimary, tracking: 0.45)
            .lineLimit(1).truncationMode(.middle)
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

private extension PilaPlanDepletion {
    func text(_ loc: Localizer) -> String {
        let duration = formatQuotaBurnETADuration(secondsEarly)
        guard loc.language == .en else { return String(format: loc("pilaDepletesEarlyFmt"), duration) }
        if secondsEarly >= 86_400 { return "EARLY  −\(duration)" }
        let minutes = Int((secondsEarly / 60).rounded())
        if minutes == 0 { return "EARLY  <1m" }
        if minutes < 60 { return "EARLY  −\(minutes)m" }
        return "EARLY  −\(minutes / 60)h \(minutes % 60)m"
    }
}

private extension QuotaPaceSnapshot {
    func pilaText(_ loc: Localizer) -> String {
        String(format: loc("planPaceFmt"), formatSignedPaceDelta(paceDeltaPercent))
    }
}

private extension PlanWindowSummary {
    var pilaTitle: String {
        let name: String
        switch poolKind {
        case .codexMain: name = "CODEX"
        case .codexScoped: name = (rawDisplayName ?? label).prefix(16).uppercased()
        case .agyCustomScoped, .claudeCustomScoped: name = (rawDisplayName ?? label).uppercased()
        default: name = label.uppercased()
        }
        return durationTag.map { "\(name) · \($0.uppercased())" } ?? name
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
        case .codexScoped: return poolId.uppercased()
        }
    }
}
