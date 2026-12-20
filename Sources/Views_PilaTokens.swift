import SwiftUI

struct PilaTokensView: View {
    let input: PilaTokensInput

    var body: some View {
        PilaUsageBridge(input: input, metric: .tokens)
            .id(input.focusObservable.map(ObjectIdentifier.init))
    }
}

struct PilaTokensRenderedView: View, Equatable {
    let snapshot: PilaUsageRenderSnapshot
    let router: PilaUsageRouter
    let focusObservable: ModelFocusObservable?
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.router === rhs.router && lhs.focusObservable === rhs.focusObservable && lhs.snapshot == rhs.snapshot
    }

    var body: some View {
        let matrix = PilaTokenMatrixLayout.build(models: snapshot.usage.models)
        let focus = PilaUsageFocus(observable: focusObservable, fallback: snapshot.focusedModel,
                                   targets: matrix.rows.map(\.focusTarget), router: router)
        VStack(spacing: 8) {
            PilaUsageHero(snapshot: snapshot, router: router) {
                PilaInputCache(snapshot: snapshot)
            }
            PilaMatrixCard(layout: matrix, focus: focus)
                .id(snapshot.inspectionKey)
            PilaCard(tone: .warm) {
                PilaDailyTrend(snapshot: snapshot, focus: focus)
                    .padding(14)
            }
            if snapshot.drillDownPhase.activeDay != nil {
                PilaDrillDownCard(input: snapshot.drillDown(router: router))
            }
            monoText(loc("tokensColophonNote"), 8.5, color: theme.pila.readableMetaInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .modifier(PilaUsagePage(focus: focus, inspectionKey: snapshot.inspectionKey))
    }
}

// MARK: - Input-only denominator and recorded excess cost

private struct PilaInputCache: View {
    let snapshot: PilaUsageRenderSnapshot
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let usage = snapshot.usage
        let hit = UsageTelemetryLogic.cacheHitPercent(input: usage.totalInput, cacheRead: usage.totalCacheRead)
        let todayEntry = snapshot.activeScope == .today ? snapshot.daily?.first { $0.dateString == snapshot.todayKey } : nil
        let effectiveCliffs = usage.cacheCliffs > 0 ? usage.cacheCliffs : (todayEntry?.cacheCliffs ?? 0)
        let effectiveCliffCost = usage.cacheCliffs > 0 ? usage.cacheCliffCost : (todayEntry?.cacheCliffCost ?? 0)
        let help = "\(loc("pilaInputCacheFormula"))\n\(loc("tokCacheReadShort")) \(formatNumber(usage.totalCacheRead)) · \(loc("tokInputShort")) \(formatNumber(usage.totalInput))"
        return HStack(spacing: 10) {
            HStack(spacing: 7) {
                monoText(loc("pilaInputCacheHitLabel"), 8.5, weight: .medium, color: theme.pila.readableMetaInk)
                if let hit {
                    hitBar(hit / 100, hasRead: usage.totalCacheRead > 0, hasInput: usage.totalInput > 0)
                } else {
                    Spacer(minLength: 0)
                }
                monoText(hit.map { String(format: "%.1f%%", $0) } ?? "—", 11, weight: .medium,
                         color: theme.pila.inkPrimary, tabular: true)
            }
            .help(help)
            .accessibilityElement(children: .combine)
            .accessibilityHint(help)
            if effectiveCliffs > 0 {
                HStack(spacing: 5) {
                    PilaOvalBadge(text: String(format: loc("pilaCliffTagFormat"), effectiveCliffs),
                                  tone: .warm, accent: theme.pila.signalTextAmber)
                    monoText("+\(formatCostTabular(effectiveCliffCost))", 9, weight: .medium,
                             color: theme.pila.signalTextAmber, tabular: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.8)
    }

    private func hitBar(_ fraction: Double, hasRead: Bool, hasInput: Bool) -> some View {
        GeometryReader { proxy in
            let gap: CGFloat = hasRead && hasInput ? 1.5 : 0
            let width = max(0, proxy.size.width - gap)
            HStack(spacing: gap) {
                if hasRead {
                    Rectangle().fill(theme.pila.inkPrimary).frame(width: width * fraction)
                }
                if hasInput {
                    Rectangle().fill(theme.pila.decorativeInk.opacity(0.35)).frame(width: width * (1 - fraction))
                }
            }
            .clipShape(Capsule())
        }
        .frame(minWidth: 36, maxWidth: .infinity, minHeight: 6, maxHeight: 6)
        .accessibilityHidden(true)
    }
}

// MARK: - Model × channel area matrix

private struct PilaMatrixCard: View {
    let layout: PilaTokenMatrixLayout
    let focus: PilaUsageFocus
    @State private var matrixHoverChannel = PilaChartHoverChannel<PilaTokenMatrixHoverTarget>()
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var staticRender
    @Environment(\.telemetryPanelVisible) private var visible
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled

    var body: some View {
        PilaCard(tone: .cool) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    monoText(loc.pilaModels, 9, weight: .medium, color: theme.pila.inkPrimary, tracking: 0.6)
                    PilaModelFocusObserver(focus) { target in
                        if let target {
                            HStack(spacing: 3) {
                                PilaOvalBadge(text: target.shortCode, tone: .cool)
                                monoText("✕", 9, weight: .medium, color: theme.pila.inkPrimary)
                            }
                            .padding(.horizontal, 3)
                            .frame(height: 18)
                            .modifier(TelemetryStaticSafeActionModifier(
                                isStaticRender: staticRender || !visible, cursorToken: "pila-matrix-clear",
                                enabled: true, helpText: loc("specimenClose"),
                                a11yLabel: "\(loc("specimenClose")) · \(target.shortCode)",
                                isSelected: false, onHoverChanged: nil, onActivate: { setFocus(nil) }
                            ))
                        }
                    }
                    Spacer(minLength: 0)
                    PilaMatrixReadout(channel: matrixHoverChannel, layout: layout)
                    monoText(loc("pilaTotalShareLabel"), 8.5, weight: .medium, color: theme.pila.readableMetaInk)
                        .fixedSize()
                }
                .frame(height: 18)
                if layout.rows.isEmpty {
                    monoText(loc("noData"), 9, color: theme.pila.readableMetaInk)
                } else {
                    PilaModelFocusObserver(focus) { target in
                        PilaTokenMatrixView(layout: layout, focusedModelId: target?.rowId,
                                            hoverChannel: matrixHoverChannel, onSelect: select)
                    }
                        .accessibilityRepresentation {
                            ForEach(layout.rows, id: \.id) { row in
                                let channels = row.cells.map {
                                    "\(loc.pilaChannel($0.channel)) \(formatNumber($0.value))"
                                }.joined(separator: " · ")
                                let label = "\(row.label) · \(formatNumber(row.totalTokens)) · \(channels)"
                                if visible && !staticRender {
                                    Button(label) { select(.row(row.index)) }
                                } else {
                                    Text(label)
                                }
                            }
                            ForEach(layout.columns, id: \.index) { column in
                                Text("\(loc.pilaChannel(column.channel)) · \(formatNumber(column.totalTokens)) · \(String(format: "%.1f%%", column.shareOfTotal * 100))")
                            }
                        }
                }
            }
            .padding(14)
        }
    }

    private func select(_ target: PilaTokenMatrixHoverTarget) {
        switch target {
        case .column: return
        case .row(let index), .cell(let index, _):
            guard layout.rows.indices.contains(index) else { return }
            let next = layout.rows[index].focusTarget
            setFocus(focus.current?.rowId == next.rowId ? nil : next)
        }
    }

    private func setFocus(_ target: ModelFocusTarget?) {
        guard visible, !staticRender else { return }
        focus.router.onFocus(target)
        CraftEngine.shared.perform(.tokenStreamLock, enabled: hapticsEnabled)
    }
}

extension Localizer {
    func pilaChannel(_ channel: TokenChannel) -> String {
        switch channel {
        case .cacheRead: return self("tokCacheReadShort")
        case .input: return self("tokInputShort")
        case .output: return self("tokOutputShort")
        case .cacheWrite: return self("tokCacheWriteShort")
        }
    }
}

/// The primitive supplies the mix or exact cell count. This label identifies
/// its denominator without changing the layout of the matrix during inspection.
private struct PilaMatrixReadout: View {
    @ObservedObject var channel: PilaChartHoverChannel<PilaTokenMatrixHoverTarget>
    let layout: PilaTokenMatrixLayout
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var staticRender
    @Environment(\.telemetryPanelVisible) private var visible

    var body: some View {
        let target = visible && !staticRender ? channel.target : nil
        let detail = readout(target)
        monoText(detail.text, 8.5, color: theme.pila.inkSecondary, tabular: true)
            .lineLimit(1).minimumScaleFactor(0.8)
            .onChange(of: detail.actionable) { point($0) }
            .onDisappear { point(false) }
    }

    private func point(_ active: Bool) {
        PointingCursorCoordinator.shared.setPointing(active, token: "pila-token-matrix")
    }

    private func readout(_ target: PilaTokenMatrixHoverTarget?) -> (text: String, actionable: Bool) {
        switch target {
        case .row(let index) where layout.rows.indices.contains(index):
            let row = layout.rows[index]
            return ("\(row.shortCode) · \(formatNumber(row.totalTokens))", true)
        case .column(let index) where layout.columns.indices.contains(index):
            let column = layout.columns[index]
            return ("\(loc.pilaChannel(column.channel)) · \(formatNumber(column.totalTokens))", false)
        case .cell(let row, let col):
            guard let cell = layout.cell(row: row, col: col) else { return ("", false) }
            return ("\(layout.rows[row].shortCode) · \(loc.pilaChannel(cell.channel))", true)
        default: return ("", false)
        }
    }
}
