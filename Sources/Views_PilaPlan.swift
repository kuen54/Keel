import SwiftUI

struct PilaPlanSourceCard: View {
    let input: PilaPlanSourceInput
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @StateObject private var routes: Routes

    @MainActor private final class Routes: ObservableObject {
        let router: PilaPlanSourceRouter

        init(actions: PilaPlanSourceActions) {
            router = PilaPlanSourceRouter(actions: actions)
        }
    }

    init(input: PilaPlanSourceInput) {
        self.input = input
        _routes = StateObject(wrappedValue: Routes(actions: input.actions))
    }

    var body: some View {
        // This shell has no revision counters. Its complete per-source values
        // participate in equality, and callbacks are always resolved at dispatch.
        let router = routes.router
        router.actions = input.actions
        let context = PilaRenderContext(
            revision: 0, effectiveUsageSources: [input.source], usageFilter: .all,
            deviceScopeRevision: 0, theme: theme.cacheKey, language: loc.language
        )
        let snapshot = PilaPlanSourceRenderSnapshot(
            context: context, source: input.source, phase: input.phase, summary: input.summary,
            isOverflowExpanded: input.isOverflowExpanded, isSingleSource: input.isSingleSource || !input.compact,
            isAlternateCoolCard: input.isAlternateCoolCard, isAuthDisclosureExpanded: input.isAuthDisclosureExpanded,
            compact: input.compact, topologyDriver: input.topologyDriver
        )
        return PilaPlanSourceRenderedView(snapshot: snapshot, now: input.now, router: router).equatable()
    }
}

struct PilaPlanSourceRenderedView: View, Equatable {
    let snapshot: PilaPlanSourceRenderSnapshot
    let now: Date
    let router: PilaPlanSourceRouter

    init(snapshot: PilaPlanSourceRenderSnapshot, now: Date, router: PilaPlanSourceRouter) {
        self.snapshot = snapshot
        self.now = now
        self.router = router
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.snapshot == rhs.snapshot && lhs.now == rhs.now && lhs.router === rhs.router
    }

    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStaticRender
    private var motion = PilaMotionGate()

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

    private var healthColor: Color? {
        switch status {
        case .loading, .noAccount, .unobserved, .staleExpired:
            return nil
        case .failed(let error, _):
            return error == .rateLimited ? theme.pila.glowCoral : theme.pila.glowRose
        case .ready:
            // Include offscreen pools so collapsing the list never hides a risk.
            let windows = summary.activeWindows
            if windows.contains(where: \.pilaCritical) {
                return theme.pila.glowRose
            }
            if windows.contains(where: { $0.alertLevel == .warning || $0.willExhaustBeforeReset }) || summary.notice != .none
                || summary.isOfflineCached || snapshot.phase.snapshot?.codex?.limitReasons.isEmpty == false {
                return theme.pila.glowCoral
            }
            return nil
        }
    }

    var body: some View {
        PilaCard(tone: cardTone, cornerRadius: 13) {
            VStack(alignment: .leading, spacing: snapshot.compact ? 8 : 10) {
                header
                Rectangle().fill(hairline).frame(width: 14, height: 0.75)
                switch status {
                case .loading:
                    loading
                case .noAccount:
                    stateRow(.at, text: noAccountText, color: theme.pila.inkSecondary,
                             hint: loc("pilaStateNoAccountHint"))
                case .failed(let error, let retryAt):
                    failure(error, retryAt: retryAt)
                case .ready, .unobserved, .staleExpired:
                    if status == .ready {
                        quotaWindows
                    } else if status == .staleExpired {
                        stateRow(.hourglass, text: loc("codexStale"), color: theme.pila.signalTextAmber,
                                 retryEnabled: canRefresh, showExpired: true)
                    } else {
                        stateRow(.signal, text: loc(snapshot.source == .codex ? "codexUnobserved" : "planRowUnobserved"),
                                 color: theme.pila.inkSecondary, hint: loc("pilaStateUnobservedHint"), retryEnabled: canRefresh)
                    }
                    if let quota = snapshot.phase.snapshot, hasLedger(quota) {
                        Rectangle().fill(hairline).frame(height: 0.75)
                        ledger(quota)
                    }
                }
            }
            .padding(.horizontal, snapshot.compact ? 14 : 15)
            .padding(.vertical, snapshot.compact ? 11 : 14)
        }
    }

    // MARK: - Source identity

    private var header: some View {
        let quota = snapshot.phase.snapshot
        let codex = quota?.codex
        let identity = [codex?.authPlanTier, codex?.accountEmail].compactMap { CoreKit.nonEmpty($0) }.joined(separator: " · ")
        let expanded = snapshot.source == .codex && !identity.isEmpty && snapshot.isAuthDisclosureExpanded && !isStaticRender
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                AgentSourceIcon(source: snapshot.source, size: snapshot.compact ? 13 : 14, color: theme.pila.inkPrimary)
                    .accessibilityHidden(true)
                Text(snapshot.source.displayName)
                    .font(.system(size: snapshot.compact ? 15 : 16, weight: .medium))
                    .tracking(-0.3)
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
                        let age = PlanSummaryBuilder.formatCompactAge(since: stamp, now: now)
                        monoText("\(prefix) · \(age)", 8.5, color: theme.pila.readableMetaInk, tabular: true)
                            .fixedSize()
                    }
                    if !identity.isEmpty {
                        capsule(loc("codexAuthDisclosureTag"), token: "auth", disclosure: expanded,
                                help: loc("codexAuthDisclosureHint"), action: { router.actions.onToggleAuthDisclosure() })
                    }
                } else if summary.isOfflineCached {
                    PilaOvalBadge(text: loc("subOfflineCached"), tone: cardTone, accent: theme.pila.signalTextAmber)
                        .fixedSize()
                } else if let email = CoreKit.nonEmpty(quota?.accountEmail) {
                    monoText(email, 8.5, color: theme.pila.readableMetaInk)
                        .lineLimit(1).truncationMode(.middle)
                }
                if summary.isRefreshing {
                    Group {
                        if motion.allows(summary.isRefreshing) {
                            ProgressView().controlSize(.mini).scaleEffect(0.55)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 9)).foregroundStyle(theme.pila.inkSecondary)
                        }
                    }
                    .frame(width: 10, height: 10)
                    .accessibilityLabel(loc("planRowSyncing"))
                }
                if let healthColor {
                    PilaGlowDot(color: healthColor, size: 14, breathing: false)
                }
            }
            if expanded {
                HStack(spacing: 5) {
                    monoText(loc("codexAuthHint"), 8.5, color: theme.pila.readableMetaInk).fixedSize()
                    monoText("· \(identity)", 8.5, color: theme.pila.inkSecondary)
                        .lineLimit(1).truncationMode(.middle)
                }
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
        .padding(.vertical, 4)
        .background(enabled ? theme.pila.cardElevated : cardTone.fill(theme.pila), in: Capsule())
        .overlay(Capsule().strokeBorder(hairline, lineWidth: 0.75))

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

    private func errorText(_ error: CoreQuotaError, retryAt: Date?) -> String {
        switch error {
        case .unauthorized:
            switch snapshot.source {
            case .antigravity: return loc("quotaTokenExpired")
            case .codex: return loc("codexTokenExpired")
            case .claudeCode: return loc("claudeTokenExpired")
            }
        case .rateLimited:
            guard let retryAt, retryAt > now else { return loc("quotaRateLimited") }
            let duration = formatQuotaResetDuration(retryAt, now: now, includeDays: false)
            return String(format: loc("quotaRateLimitedRetry"), duration)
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
        case .rateLimited(let retryAt): return retryAt.map { $0 <= now } ?? true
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
        let text = errorText(error, retryAt: retryAt)
        let ink = errorColor(error)
        switch error {
        case .rateLimited:
            stateRow(.hourglass, text: text, color: ink, hint: loc("pilaStateRateLimitedHint"),
                     retryEnabled: retryAt.map { $0 <= now } ?? true)
        case .unauthorized:
            stateRow(.at, text: text, color: ink)
        case .networkFailure:
            stateRow(.flag, text: text, color: ink, hint: loc("pilaStateNetworkErrorHint"))
        case .decodeFailure:
            stateRow(.flag, text: text, color: ink)
        }
    }

    private func stateRow(_ glyph: PilaDotGlyphKind, text: String, color: Color,
                          hint: String? = nil, retryEnabled: Bool = true, showExpired: Bool = false) -> some View {
        HStack(spacing: 10) {
            PilaDotMatrixGlyph(kind: glyph)
            VStack(alignment: .leading, spacing: 5) {
                monoText(text, 9, color: color).fixedSize(horizontal: false, vertical: true)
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

    @ViewBuilder
    private var quotaWindows: some View {
        let windows = summary.activeWindows
        let promoteAll = snapshot.isSingleSource && windows.count <= 4
        let primary = promoteAll ? windows : Array(windows.prefix(2))
        let secondary = promoteAll ? [] : Array(windows.dropFirst(2))
        // Rank the banner only. The dial and row positions always follow the source.
        if let risk = secondary.lazy.filter(\.pilaRisk).min(by: { $0.pilaRiskOrder < $1.pilaRiskOrder }) {
            riskBanner(risk)
        }

        VStack(spacing: 12) {
            dialRow(primary.prefix(2))
            if primary.count > 2 { dialRow(primary.dropFirst(2)) }
        }
        .frame(maxWidth: .infinity)

        if !secondary.isEmpty {
            secondaryRows(secondary)
        }
    }

    private func riskBanner(_ window: PlanWindowSummary) -> some View {
        let ink = window.pilaCritical ? theme.pila.signalTextRed : theme.pila.signalTextAmber
        let depletion = window.pilaDepletion(updatedAt: summary.updatedAt)
        let detail = depletion?.text(loc) ?? String(format: loc("planRemainingA11yFmt"), window.pilaRemaining)
        return HStack(spacing: 8) {
            monoText(loc("pilaOtherPoolRiskNote"), 8.5, color: ink)
                .fixedSize()
            Spacer(minLength: 0)
            monoText(window.pilaTitle, 9, weight: .medium, color: ink)
                .lineLimit(1).truncationMode(.middle)
            monoText(detail, 8.5, color: ink, tabular: true).fixedSize()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(theme.pila.cardElevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityElement(children: .combine)
        .modifier(PlanStaticSafeHoverModifier(isStaticRender: isStaticRender, helpText: loc("planOtherPoolRiskHelp")))
    }

    private func dialRow(_ windows: ArraySlice<PlanWindowSummary>) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(windows) { window in
                dial(window)
                    .frame(maxWidth: 180)
            }
            if windows.count == 1 && summary.activeWindows.count > 1 {
                Spacer(minLength: 0).frame(maxWidth: 180)
            }
        }
    }

    private func dial(_ window: PlanWindowSummary) -> some View {
        let diameter: CGFloat = snapshot.compact ? 134 : 144
        let depletion = window.pilaDepletion(updatedAt: summary.updatedAt)
        return PilaPlanStaticDial(
            title: window.pilaTitle, coverage: window.pilaCoverage, remaining: window.pilaRemaining,
            isCritical: window.pilaCritical, warnsEarly: depletion != nil,
            diameter: diameter, themeKey: snapshot.context.theme, language: snapshot.context.language
        )
        .equatable()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(dialAccessibility(window, depletion: depletion))
        .overlay(alignment: .bottom) {
            // The elapsed-time reference moves between samples. Keep it and
            // the pace/ETA text out of the cached 40-dot face.
            ZStack {
                if let pace = window.pace {
                    let marker = PilaDotRingDialLayout.markerPoint(pace.expectedRemainingFraction)
                    Circle().stroke(theme.pila.inkSecondary, lineWidth: 1.2)
                        .frame(width: diameter * 0.039, height: diameter * 0.039)
                        .offset(x: diameter * (marker.x - 0.5), y: diameter * (marker.y - 0.5))
                }
                if let depletion {
                    Text(verbatim: depletion.text(loc))
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(window.pilaCritical ? theme.pila.signalTextRed : theme.pila.signalTextAmber)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(width: diameter * 0.94)
                        .offset(y: diameter * 0.445)
                } else if let pace = window.pace {
                    PilaPlanPaceReadout(pace: pace).offset(y: diameter * 0.445)
                }
            }
            .frame(width: diameter, height: diameter)
            .accessibilityHidden(true)
            if let resetAt = window.resetAt {
                let duration = formatQuotaResetDuration(resetAt, now: now).uppercased()
                Text(verbatim: String(format: loc("planResetShortFmt"), duration))
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(theme.pila.inkSecondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: diameter * 0.44)
                    .offset(y: diameter * 0.325)
                    .frame(height: diameter)
                    .accessibilityLabel(String(format: loc("planResetA11yFmt"), duration))
            }
        }
        .accessibilityElement(children: .combine)
        .modifier(burnHelp(window))
    }

    private func dialAccessibility(_ window: PlanWindowSummary, depletion: PilaPlanDepletion?) -> String {
        var parts = [window.pilaTitle, String(format: loc("planRemainingA11yFmt"), window.pilaRemaining)]
        if let detail = depletion?.text(loc) ?? window.pilaPace(loc) { parts.append(detail) }
        if let eta = window.secondsToExhaustion {
            parts.append(String(format: loc("planETAA11yFmt"), formatQuotaBurnETADuration(eta)))
        }
        parts.append(window.pilaCoverage)
        return parts.joined(separator: ", ")
    }

    private func burnHelp(_ window: PlanWindowSummary) -> PlanStaticSafeHoverModifier {
        let tip = formatQuotaBurnTooltip(
            projection: window.burnProjection, driver: snapshot.topologyDriver,
            includeDays: QuotaPaceLogic.isWeeklyWindowDuration(window.durationSeconds ?? 0)
        )
        return PlanStaticSafeHoverModifier(isStaticRender: isStaticRender, helpText: tip)
    }

    @ViewBuilder
    private func secondaryRows(_ windows: [PlanWindowSummary]) -> some View {
        let count = summary.activeWindows.count
        let hiddenCount = max(0, count - PilaPlanConstants.maxCollapsedWindows)
        let expanded = hiddenCount > 0 && snapshot.isOverflowExpanded
        let visible = windows.dropLast(expanded ? 0 : hiddenCount)
        let rows = VStack(spacing: snapshot.compact ? 10 : 12) {
            ForEach(visible) { window in
                secondaryRow(window)
            }
        }

        if expanded && count > PilaPlanConstants.maxExpandedWindowsBeforeScrolling {
            ScrollView(.vertical) { rows }
                .frame(height: snapshot.compact ? 280 : 300)
        } else {
            rows
        }
        if hiddenCount > 0 {
            let title = expanded ? loc("pilaShowLess") : String(format: loc("pilaMoreItemsFormat"), hiddenCount)
            let label = expanded ? title : String(format: loc("planOverflowA11yFmt"), hiddenCount)
            capsule(title, token: "overflow", disclosure: expanded, label: label) { router.actions.onToggleOverflow() }
                .frame(maxWidth: .infinity)
        }
    }

    private func secondaryRow(_ window: PlanWindowSummary) -> some View {
        let remaining = window.pilaRemaining
        let depletion = window.pilaDepletion(updatedAt: summary.updatedAt)
        let risk = depletion?.text(loc) ?? window.pilaPace(loc)
        let reset = window.resetAt.map { String(format: loc("planResetShortFmt"), formatQuotaResetDuration($0, now: now).uppercased()) }
        let subtitle = [risk, reset, window.pilaCoverage].compactMap { $0 }.joined(separator: " · ")
        return HStack(alignment: .top, spacing: 6) {
            if window.pilaRisk || window.alertLevel == .warning {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(window.pilaCritical ? theme.pila.signalTextRed : theme.pila.signalTextAmber)
                    .padding(.top, 3)
                    .accessibilityLabel(loc("needsAttention"))
            }
            PilaCompactArcRowView(
                label: window.pilaTitle, value: "\(remaining)%", fraction: Double(remaining) / 100.0,
                direction: .remaining, expectedFraction: window.pace?.expectedRemainingFraction, subtitle: subtitle
            )
            .lineLimit(1)
            .minimumScaleFactor(0.9)
        }
        .accessibilityElement(children: .combine)
        .modifier(burnHelp(window))
    }

    // MARK: - Account ledger

    private func hasLedger(_ quota: OAuthUsage) -> Bool {
        if summary.notice != .none { return true }
        switch snapshot.source {
        case .antigravity: return quota.hasCredits || quota.extra_usage?.is_enabled == true
        case .claudeCode: return quota.extra_usage?.is_enabled == true
        case .codex:
            return quota.codex?.credits != nil || quota.codex?.limitReasons.isEmpty == false
                || (status != .staleExpired && !summary.expiredWindows.isEmpty)
        }
    }

    private func ledger(_ quota: OAuthUsage) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            switch snapshot.source {
            case .antigravity:
                if quota.hasCredits { credits(quota) }
                if quota.extra_usage?.is_enabled == true {
                    entry("EXTRA") { value(loc("subExtraOn"), color: theme.pila.inkSecondary) }
                }
            case .codex:
                if let credits = quota.codex?.credits {
                    entry(loc("codexCreditsTitle")) {
                        switch credits {
                        case .unlimited:
                            PilaOvalBadge(text: loc("codexUnlimited"), tone: cardTone)
                        case .metered(let amount):
                            value(amount.map { NSDecimalNumber(decimal: $0).stringValue } ?? "—")
                        }
                    }
                }
                if status != .staleExpired && !summary.expiredWindows.isEmpty {
                    entry(loc("codexStale"), warning: true) { expiredTitles }
                }
                if let reasons = quota.codex?.limitReasons, !reasons.isEmpty {
                    let message = reasons.map(reasonLabel).joined(separator: " · ")
                    entry("LIMIT", warning: true) {
                        value(message, color: theme.pila.signalTextAmber)
                            .modifier(PlanStaticSafeHoverModifier(isStaticRender: isStaticRender, helpText: message))
                    }
                }
            case .claudeCode:
                if let extra = quota.extra_usage, extra.is_enabled { extraUsage(extra) }
            }
            switch summary.notice {
            case .none: EmptyView()
            case .rateLimited(let retryAt):
                notice(.rateLimited, retryAt: retryAt, showRetry: retryAt.map { $0 <= now } ?? true)
            case .staleError(let error):
                notice(error, retryAt: nil, showRetry: error != .rateLimited)
            }
        }
    }

    private func key(_ text: String, warning: Bool = false) -> some View {
        monoText(text.uppercased(), 8.5, color: warning ? theme.pila.signalTextAmber : theme.pila.readableMetaInk,
                 tracking: 0.5).fixedSize()
    }

    private func value(_ text: String, color: Color? = nil) -> some View {
        monoText(text, 9, color: color ?? theme.pila.inkPrimary, tabular: true)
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
                        key(pool.name)
                        value(formatNumber(pool.amount)).fixedSize()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                key(title)
                ForEach(pools, id: \.name) { pool in
                    entry(pool.name) { value(formatNumber(pool.amount)) }
                }
            }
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
            PilaCompactArcRowView(
                label: title,
                value: String(format: loc("pilaExtraUsageSpentFmt"), formatCostTabular(used), formatCostTabular(limit)),
                fraction: min(1, max(0, used / limit)), direction: .spent
            )
        } else if let used {
            entry(title) { value(formatCostTabular(used)) }
        } else {
            entry(title) { value(loc("claudeExtraUsageEnabled"), color: theme.pila.inkSecondary) }
        }
    }

    private func notice(_ error: CoreQuotaError, retryAt: Date?, showRetry: Bool) -> some View {
        HStack(spacing: 8) {
            value(errorText(error, retryAt: retryAt), color: errorColor(error))
            Spacer(minLength: 0)
            // Empty and expired cards already have the same action beside the state message.
            if showRetry && status == .ready { retry(enabled: !summary.isRefreshing) }
        }
    }
}

// The clock overlay is outside both equality boundaries. Even the 40-point
// geometry is built only when the snapshot inputs to this column change.
private struct PilaPlanStaticDial: View, Equatable {
    let title, coverage: String
    let remaining: Int
    let isCritical, warnsEarly: Bool
    let diameter: CGFloat
    let themeKey: AGYTheme.CacheKey
    let language: AppLanguage

    var body: some View {
        VStack(spacing: 2) {
            PilaPlanDialHeader(title: title, coverage: coverage)
            PilaPlanStaticDialFace(remaining: remaining, isCritical: isCritical, warnsEarly: warnsEarly,
                                   diameter: diameter, themeKey: themeKey, language: language)
                .equatable()
        }
    }
}

private struct PilaPlanStaticDialFace: View, Equatable {
    let remaining: Int
    let isCritical, warnsEarly: Bool
    let diameter: CGFloat
    let themeKey: AGYTheme.CacheKey
    let language: AppLanguage

    var body: some View {
        PilaDotRingDialView(layout: .build(remainingFraction: Double(remaining) / 100),
                            isCritical: isCritical, warnsEarly: warnsEarly, diameter: diameter)
    }
}

private struct PilaPlanDialHeader: View {
    let title, coverage: String
    @Environment(\.agyTheme) private var theme

    var body: some View {
        VStack(spacing: 3) {
            monoText(title, 9, weight: .medium, color: theme.pila.inkPrimary, tracking: 0.4)
                .lineLimit(1).truncationMode(.middle)
            monoText(coverage, 8, color: theme.pila.readableMetaInk, tracking: 0.3)
                .lineLimit(1).truncationMode(.tail)
        }
    }
}

private struct PilaPlanPaceReadout: View {
    let pace: QuotaPaceSnapshot
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    var body: some View {
        let text = String(format: loc("planPaceFmt"), formatSignedPaceDelta(pace.paceDeltaPercent))
        monoText(text, 8.5, color: pace.isOverPaceWarning ? theme.pila.signalTextAmber : theme.pila.readableMetaInk,
                 tabular: true)
            .lineLimit(1)
    }
}

private struct PilaPlanDepletion: Equatable {
    let secondsToReset: TimeInterval
    let secondsToExhaustion: TimeInterval

    func text(_ loc: Localizer) -> String {
        let duration = formatQuotaBurnETADuration(secondsToReset - secondsToExhaustion)
        return String(format: loc("pilaDepletesEarlyFmt"), duration)
    }
}

private extension PlanWindowSummary {
    var pilaRemaining: Int { remainingPercent ?? (100 - usedPercent) }

    var pilaCritical: Bool { pilaRemaining == 0 || usedPercent >= 100 || alertLevel == .critical }
    var pilaRisk: Bool { pilaCritical || willExhaustBeforeReset || isLowRisk }

    // Critical first, then exhausted or soonest predicted to run out, then lowest balance.
    var pilaRiskOrder: (Int, TimeInterval, Int) {
        let eta = pilaRemaining == 0 ? 0 : secondsToExhaustion ?? .infinity
        return (pilaCritical ? 0 : 1, eta, pilaRemaining)
    }

    func pilaDepletion(updatedAt: Date?) -> PilaPlanDepletion? {
        guard willExhaustBeforeReset, let resetAt else { return nil }
        if let projectedAt = burnProjection?.projectedExhaustionAt {
            let early = resetAt.timeIntervalSince(projectedAt)
            guard early.isFinite, early > 0 else { return nil }
            let eta = max(1, secondsToExhaustion ?? 1)
            return PilaPlanDepletion(secondsToReset: eta + early, secondsToExhaustion: eta)
        }
        guard let refTime = sampledAt ?? updatedAt, let eta = secondsToExhaustion, eta > 0 else { return nil }
        let reset = resetAt.timeIntervalSince(refTime)
        guard reset.isFinite, reset > eta else { return nil }
        return PilaPlanDepletion(secondsToReset: reset, secondsToExhaustion: eta)
    }

    func pilaPace(_ loc: Localizer) -> String? {
        pace.map { String(format: loc("planPaceFmt"), formatSignedPaceDelta($0.paceDeltaPercent)) }
    }

    var pilaTitle: String {
        let name: String
        switch poolKind {
        case .codexMain, .codexScoped: name = (rawDisplayName ?? label).prefix(16).uppercased()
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
