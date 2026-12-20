import SwiftUI

struct PilaPlanSourceCard: View {
    let input: PilaPlanSourceInput
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStaticRender
    private var motion = PilaMotionGate()

    init(input: PilaPlanSourceInput) { self.input = input }

    private var cardTone: PilaCardTone { input.isAlternateCoolCard ? .cool : .warm }
    private var hairline: Color { cardTone == .cool ? theme.pila.hairlineCool : theme.pila.hairlineWarm }

    // A phase without a snapshot takes precedence over any previous summary.
    private var status: PlanSourceRowStatus {
        switch input.phase {
        case .loading: return .loading
        case .noAccount: return .noAccount
        case .failed(let error, let retryAt): return .failed(error: error, retryAt: retryAt)
        case .ready:
            if input.summary.status == .ready && input.summary.activeWindows.isEmpty {
                return input.summary.expiredWindows.isEmpty ? .unobserved : .staleExpired
            }
            return input.summary.status
        }
    }

    private var healthColor: Color? {
        switch status {
        case .loading, .noAccount, .unobserved, .staleExpired:
            return nil
        case .failed(let error, _):
            return error == .rateLimited ? theme.pila.glowCoral : theme.pila.glowRose
        case .ready:
            // Include offscreen pools so collapsing a credential never hides its risk.
            let windows = input.summary.activeWindows
            if windows.contains(where: { $0.pilaRemaining == 0 || $0.usedPercent >= 100 || $0.alertLevel == .critical }) {
                return theme.pila.glowRose
            }
            if windows.contains(where: { $0.alertLevel == .warning }) || input.summary.notice != .none
                || input.summary.isOfflineCached || input.phase.snapshot?.codex?.limitReasons.isEmpty == false {
                return theme.pila.glowCoral
            }
            return theme.pila.glowMint
        }
    }

    var body: some View {
        PilaCard(tone: cardTone, cornerRadius: 13) {
            VStack(alignment: .leading, spacing: input.compact ? 8 : 10) {
                header
                Rectangle().fill(hairline).frame(width: 14, height: 0.75)
                switch status {
                case .loading:
                    loading
                case .noAccount:
                    stateRow(.at, text: noAccountText, color: theme.pila.readableMetaInk)
                case .failed(let error, let retryAt):
                    stateRow(.flag, text: errorText(error, retryAt: retryAt), color: errorColor(error),
                             retryEnabled: retryAt.map { $0 <= input.now } ?? true)
                case .ready, .unobserved, .staleExpired:
                    if status == .ready {
                        credentials
                    } else if status == .staleExpired {
                        stateRow(.hourglass, text: loc("codexStale"), color: theme.pila.signalTextAmber,
                                 retryEnabled: canRefresh, showExpired: true)
                    } else {
                        stateRow(.signal, text: loc(input.source == .codex ? "codexUnobserved" : "planRowUnobserved"),
                                 color: theme.pila.readableMetaInk, retryEnabled: canRefresh)
                    }
                    if let quota = input.phase.snapshot, hasLedger(quota) {
                        Rectangle().fill(hairline).frame(height: 0.75)
                        ledger(quota)
                    }
                }
            }
            .padding(.horizontal, input.compact ? 14 : 15)
            .padding(.vertical, input.compact ? 11 : 14)
        }
    }

    // MARK: - Source identity

    private var header: some View {
        let quota = input.phase.snapshot
        let codex = quota?.codex
        let identity = [codex?.authPlanTier, codex?.accountEmail].compactMap { CoreKit.nonEmpty($0) }.joined(separator: " · ")
        let expanded = input.source == .codex && !identity.isEmpty && input.isAuthDisclosureExpanded && !isStaticRender
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                AgentSourceIcon(source: input.source, size: input.compact ? 13 : 14, color: theme.pila.inkPrimary)
                    .accessibilityHidden(true)
                Text(input.source.displayName)
                    .font(.system(size: input.compact ? 15 : 16, weight: .medium))
                    .tracking(-0.3)
                    .foregroundStyle(theme.pila.inkPrimary)
                    .lineLimit(1)
                    .fixedSize()
                if let tier = PlanSummaryBuilder.compactTierLabel(input.summary.planTier) {
                    PilaOvalBadge(text: tier, tone: cardTone)
                        .layoutPriority(1)
                }
                Spacer(minLength: 0)
                if input.source == .codex {
                    if let stamp = input.summary.updatedAt {
                        let prefix = input.summary.isSampleTimestampFallback ? "FILE" : "LOG"
                        let age = PlanSummaryBuilder.formatCompactAge(since: stamp, now: input.now)
                        monoText("\(prefix) · \(age)", 8.5, color: theme.pila.readableMetaInk, tabular: true)
                            .fixedSize()
                    }
                    if !identity.isEmpty {
                        capsule(loc("codexAuthDisclosureTag"), token: "auth", disclosure: expanded,
                                help: loc("codexAuthDisclosureHint"), action: input.actions.onToggleAuthDisclosure)
                    }
                } else if input.summary.isOfflineCached {
                    PilaOvalBadge(text: loc("subOfflineCached"), tone: cardTone, accent: theme.pila.signalTextAmber)
                        .fixedSize()
                } else if let email = CoreKit.nonEmpty(quota?.accountEmail) {
                    monoText(email, 8.5, color: theme.pila.readableMetaInk)
                        .lineLimit(1).truncationMode(.middle)
                }
                if input.summary.isRefreshing {
                    Group {
                        if motion.allows(input.summary.isRefreshing) {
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
                    PilaGlowDot(color: healthColor, size: 18, breathing: false)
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
                isStaticRender: isStaticRender, cursorToken: "pila-plan-\(input.source.rawValue)-\(token)",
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
        switch input.source {
        case .antigravity: return loc("subNoToken")
        case .codex: return loc("codexNoToken")
        case .claudeCode: return loc("claudeNoToken")
        }
    }

    private func errorText(_ error: CoreQuotaError, retryAt: Date?) -> String {
        switch error {
        case .unauthorized:
            switch input.source {
            case .antigravity: return loc("quotaTokenExpired")
            case .codex: return loc("codexTokenExpired")
            case .claudeCode: return loc("claudeTokenExpired")
            }
        case .rateLimited:
            guard let retryAt, retryAt > input.now else { return loc("quotaRateLimited") }
            let duration = formatQuotaResetDuration(retryAt, now: input.now, includeDays: false)
            return String(format: loc("quotaRateLimitedRetry"), duration)
        case .decodeFailure: return loc("quotaDecodeFail")
        case .networkFailure: return loc("quotaFetchFail")
        }
    }

    private func errorColor(_ error: CoreQuotaError) -> Color {
        error == .rateLimited ? theme.pila.signalTextAmber : theme.pila.signalTextRed
    }

    private var canRefresh: Bool {
        guard !input.summary.isRefreshing else { return false }
        switch input.summary.notice {
        case .rateLimited(let retryAt): return retryAt.map { $0 <= input.now } ?? true
        case .staleError(.rateLimited): return false
        default: return true
        }
    }

    private func retry(enabled: Bool) -> some View {
        capsule(loc("retry"), token: "retry", enabled: enabled,
                label: "\(loc("retry")) \(input.source.displayName)", action: input.actions.onRetry)
    }

    private func stateRow(_ glyph: PilaDotGlyphKind, text: String, color: Color,
                          retryEnabled: Bool = true, showExpired: Bool = false) -> some View {
        HStack(spacing: 10) {
            PilaDotMatrixGlyph(kind: glyph)
            VStack(alignment: .leading, spacing: 5) {
                monoText(text, 9, color: color).fixedSize(horizontal: false, vertical: true)
                if showExpired && !input.summary.expiredWindows.isEmpty { expiredTitles }
            }
            Spacer(minLength: 0)
            retry(enabled: retryEnabled)
        }
    }

    // MARK: - Slash credentials

    @ViewBuilder
    private var credentials: some View {
        let windows = input.summary.activeWindows
        let limit = PilaPlanConstants.maxCollapsedWindows
        let hiddenCount = windows.count - limit
        let expanded = hiddenCount > 0 && input.isOverflowExpanded
        if expanded && windows.count > PilaPlanConstants.maxExpandedWindowsBeforeScrolling {
            ScrollView(.vertical) {
                credentialRows(windows)
            }
            .frame(height: input.compact ? 400 : 450)
        } else {
            credentialRows(expanded ? windows : Array(windows.prefix(limit)))
        }
        if hiddenCount > 0 {
            let title = expanded ? loc("pilaShowLess") : String(format: loc("pilaMoreItemsFormat"), hiddenCount)
            let label = expanded ? title : String(format: loc("planOverflowA11yFmt"), hiddenCount)
            capsule(title, token: "overflow", disclosure: expanded, label: label, action: input.actions.onToggleOverflow)
                .frame(maxWidth: .infinity)
        }
    }

    private func credentialRows(_ windows: [PlanWindowSummary]) -> some View {
        VStack(spacing: input.compact ? 12 : 15) {
            ForEach(windows) { window in
                credential(window)
            }
        }
    }

    private func credential(_ window: PlanWindowSummary) -> some View {
        let remaining = window.pilaRemaining
        let isWeekly = QuotaPaceLogic.isWeeklyWindowDuration(window.durationSeconds ?? 0)
        let ink = remaining < 10 ? theme.pila.signalTextRed : remaining < 30 ? theme.pila.signalTextAmber : theme.pila.inkPrimary
        let tip = formatQuotaBurnTooltip(projection: window.burnProjection, driver: input.topologyDriver, includeDays: isWeekly)
        return VStack(spacing: input.compact ? 4 : 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                monoText(window.pilaTitle, 9, weight: .medium, color: theme.pila.inkPrimary, tracking: 0.6)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if let projection = window.burnProjection,
                   let eta = formatQuotaBurnETABadge(projection: projection, driver: input.topologyDriver,
                                                     includeDays: isWeekly, includeTopology: false) {
                    let urgent = window.isUrgentExhaustion || remaining < 15
                    monoText(eta, 8.5, color: urgent ? theme.pila.signalTextRed : theme.pila.signalTextAmber, tabular: true)
                        .fixedSize()
                } else if let pace = window.pace {
                    let paceText = String(format: loc("planPaceFmt"), formatSignedPaceDelta(pace.paceDeltaPercent))
                    let color = pace.isOverPaceWarning ? theme.pila.signalTextAmber : theme.pila.readableMetaInk
                    monoText(paceText, 8.5, color: color, tabular: true).fixedSize()
                }
                if let resetAt = window.resetAt {
                    let duration = formatQuotaResetDuration(resetAt, now: input.now).uppercased()
                    monoText(String(format: loc("planResetShortFmt"), duration), 8.5, color: theme.pila.readableMetaInk, tabular: true)
                        .fixedSize()
                        .accessibilityLabel(String(format: loc("planResetA11yFmt"), duration))
                }
            }
            PilaSlashTrack(progress: Double(remaining) / 100.0, showsMarker: true)
                .accessibilityHidden(true)
            HStack(spacing: 6) {
                monoText(window.pilaCoverage, 8, color: theme.pila.readableMetaInk, tracking: 0.4)
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                PilaDotStampText(text: "\(remaining)%", accessibilityText: String(format: loc("planRemainingA11yFmt"), remaining),
                                 height: input.compact ? 13.5 : 14)
                monoText("\(remaining)% LEFT", 9, weight: .medium, color: ink, tabular: true)
                    .fixedSize()
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .modifier(PlanStaticSafeHoverModifier(isStaticRender: isStaticRender, helpText: tip))
    }

    // MARK: - Account ledger

    private func hasLedger(_ quota: OAuthUsage) -> Bool {
        if input.summary.notice != .none { return true }
        switch input.source {
        case .antigravity: return quota.hasCredits || quota.extra_usage?.is_enabled == true
        case .claudeCode: return quota.extra_usage?.is_enabled == true
        case .codex:
            return quota.codex?.credits != nil || quota.codex?.limitReasons.isEmpty == false
                || (status != .staleExpired && !input.summary.expiredWindows.isEmpty)
        }
    }

    private func ledger(_ quota: OAuthUsage) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            switch input.source {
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
                if status != .staleExpired && !input.summary.expiredWindows.isEmpty {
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
            switch input.summary.notice {
            case .none: EmptyView()
            case .rateLimited(let retryAt):
                notice(.rateLimited, retryAt: retryAt, showRetry: retryAt.map { $0 <= input.now } ?? true)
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
        let titles = input.summary.expiredWindows.map(\.pilaTitle).joined(separator: ", ")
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
            entry(title) { value("\(formatCostTabular(used)) / \(formatCostTabular(limit))") }
            PilaSlashTrack(progress: min(1, max(0, used / limit)), showsMarker: false)
                .accessibilityHidden(true)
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
            if showRetry && status == .ready { retry(enabled: !input.summary.isRefreshing) }
        }
    }
}

private extension PlanWindowSummary {
    var pilaRemaining: Int { remainingPercent ?? (100 - usedPercent) }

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
