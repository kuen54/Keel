import SwiftUI

struct PilaTokensView: View {
    let input: PilaTokensInput
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let entries = InstrumentMath.tokenFlowDisplayEntries(models: input.usage.models, maxModels: 6)
        VStack(spacing: 8) {
            PilaUsageTicket(input: input, metric: .tokens, lowerHeight: 124) {
                cacheReadout
            } lower: {
                PilaFocusedContent(input: input, entries: entries) { focused in
                    PilaTokenChannels(usage: input.usage, focused: focused)
                        .id(input.inspectionKey)
                }
            }
            PilaCard(tone: .cool) {
                VStack(spacing: 13) {
                    PilaDailyBarcode(input: input, metric: .tokens, entries: entries)
                    Rectangle().fill(theme.pila.hairlineCool).frame(height: 0.75)
                    PilaModelArchive(input: input, metric: .tokens, entries: entries)
                        .padding(.horizontal, 2)
                }
                .padding(.horizontal, 14).padding(.vertical, 16)
            }
            if input.drillDownPhase.activeDay != nil {
                PilaDrillDownCard(input: input.drillDown(.tokens))
            }
            monoText(loc("tokensColophonNote"), 8.5, color: theme.pila.readableMetaInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var cacheReadout: some View {
        let usage = input.usage
        let todayEntry = input.activeScope == .today ? input.daily?.first { $0.dateString == input.todayKey } : nil
        let effectiveCliffs = usage.cacheCliffs > 0 ? usage.cacheCliffs : (todayEntry?.cacheCliffs ?? 0)
        if let hit = UsageTelemetryLogic.cacheHitPercent(input: usage.totalInput, cacheRead: usage.totalCacheRead) {
            monoText(String(format: loc("cacheHitFmt"), Int(hit.rounded())).uppercased(),
                     8.5, weight: .medium, color: theme.pila.inkSecondary, tabular: true)
        }
        if effectiveCliffs > 0 {
            let excess = usage.cacheCliffs > 0 ? usage.cacheCliffCost : (todayEntry?.cacheCliffCost ?? 0)
            let help = "Cache Cliffs: \(effectiveCliffs) turns · \(formatCostTabular(excess)) excess uncached input"
            PilaOvalBadge(text: String(format: loc("pilaCliffTagFormat"), effectiveCliffs),
                          tone: .warm, accent: theme.pila.signalTextAmber)
                .help(help).accessibilityHint(help)
        }
    }
}

private struct PilaTokenChannels: View {
    let usage: PeriodUsage
    let focused: DisplayModelEntry?
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @Environment(\.telemetryPanelVisible) private var panelVisible
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled
    @State private var hovered: TokenChannel?

    var body: some View {
        let model = focused?.usage
        let total = model?.totalTokens ?? usage.totalTokens
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                monoText("CHANNELS // 04", 8.5, weight: .medium, color: theme.pila.readableMetaInk, tracking: 0.8)
                if let focused {
                    PilaOvalBadge(text: focused.focusTarget.shortCode, tone: .warm)
                }
                Spacer(minLength: 4)
                if let hovered, !isStaticRender {
                    let data = channel(hovered)
                    monoText("\(data.code) · \(formatNumber(data.count)) TOK", 8.5,
                             weight: .medium, color: theme.pila.inkPrimary, tabular: true)
                }
            }
            .frame(height: 13).padding(.bottom, 5)
            ForEach(TokenChannel.allCases, id: \.self) { item in
                channelRow(item, total: total)
            }
        }
        .onChange(of: panelVisible) { if !$0 && !isStaticRender { hovered = nil } }
    }

    private func channel(_ item: TokenChannel) -> (code: String, label: String, count: Int) {
        let model = focused?.usage
        switch item {
        case .cacheRead: return ("RD", loc("tokCacheReadShort"), model?.cacheRead ?? usage.totalCacheRead)
        case .input: return ("IN", loc("tokInputShort"), model?.inputTokens ?? usage.totalInput)
        case .output: return ("OUT", loc("tokOutputShort"), model?.outputTokens ?? usage.totalOutput)
        case .cacheWrite: return ("WR", loc("tokCacheWriteShort"), model?.cacheWrite ?? usage.totalCacheWrite)
        }
    }

    private func channelRow(_ item: TokenChannel, total: Int) -> some View {
        let data = channel(item)
        let fraction = total > 0 ? Double(data.count) / Double(total) : 0
        let active = !isStaticRender && hovered == item
        return HStack(spacing: 6) {
            PilaOvalBadge(text: data.code, tone: .warm)
                .frame(width: 28, alignment: .leading)
            monoText(data.label, 8.5, color: theme.pila.readableMetaInk)
                .frame(width: 58, alignment: .leading)
            PilaSlashTrack(progress: fraction, showsMarker: fraction > 0.02)
                .accessibilityHidden(true)
            monoText(String(format: "%.1f%%", fraction * 100), 8.5, color: theme.pila.inkSecondary, tabular: true)
                .frame(width: 36, alignment: .trailing)
            monoText(formatTokensShort(data.count).uppercased(), 9.5, weight: .medium,
                     color: theme.pila.inkPrimary, tabular: true)
                .frame(minWidth: 52, alignment: .trailing).fixedSize()
        }
        .padding(.horizontal, 4).frame(height: 20)
        .background(Capsule().fill(theme.pila.cardElevated.opacity(active ? 1 : 0)))
        .contentShape(Rectangle())
        .onHover { inside in
            guard !isStaticRender, panelVisible else { return }
            if inside, hovered != item {
                hovered = item
                CraftEngine.shared.perform(.tokenStreamLock, enabled: hapticsEnabled)
            } else if !inside, hovered == item {
                hovered = nil
            }
        }
        .allowsHitTesting(!isStaticRender)
        .accessibilityElement(children: .combine)
        .accessibilityValue(formatNumber(data.count))
    }
}
