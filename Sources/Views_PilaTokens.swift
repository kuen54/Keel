import SwiftUI

struct PilaTokensRenderedView: View, Equatable {
    let snapshot: PilaUsageRenderSnapshot
    let router: PilaUsageRouter
    let focusObservable: ModelFocusObservable?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.router === rhs.router && lhs.focusObservable === rhs.focusObservable && lhs.snapshot == rhs.snapshot
    }

    var body: some View {
        let matrix = PilaTokenMatrixLayout.build(models: snapshot.usage.models)
        let focus = PilaUsageFocus(observable: focusObservable, fallback: snapshot.focusedModel,
                                   targets: matrix.rows.map(\.focusTarget), router: router)
        VStack(spacing: 10) {
            PilaUsageLedger(snapshot: snapshot, focus: focus)
            PilaTokensMatrixCard(layout: matrix, focus: focus, drilling: snapshot.drillDownPhase.isExpanded)
                .id(snapshot.inspectionKey)
        }
        .modifier(PilaUsagePage(focus: focus, snapshot: snapshot))
    }
}

// MARK: - Input-only denominator and recorded excess cost

struct PilaInputCache: View {
    let snapshot: PilaUsageRenderSnapshot
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    private var cliff: String {
        let usage = snapshot.usage
        if usage.cacheCliffs > 0 {
            let cost = usage.cacheCliffCost
            return String(usage.cacheCliffs) + (cost.isFinite && cost > 0 ? " · +" + formatCostTabular(cost) : "")
        }
        if snapshot.activeScope == .today, let today = snapshot.daily?.first(where: { $0.dateString == snapshot.todayKey }),
           let detail = today.pilaCliffDetail(isModelFocused: false, countFormat: "%d") { return detail }
        return "0"
    }

    var body: some View {
        let usage = snapshot.usage
        let hit = UsageTelemetryLogic.cacheHitPercent(input: usage.totalInput, cacheRead: usage.totalCacheRead)
        let help = "\(loc("pilaInputCacheFormula"))\n\(loc("tokCacheReadShort")) \(formatNumber(usage.totalCacheRead)) · \(loc("tokInputShort")) \(formatNumber(usage.totalInput))"
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                PilaUsageLabel(loc("pilaInputCacheHitLabel")).fixedSize().frame(minWidth: 104, alignment: .leading)
                PilaType.value.text(hit.map { String(format: "%.1f%%", $0) } ?? "—").fixedSize()
                Spacer(minLength: 0)
            }
            .help(help).accessibilityElement(children: .combine).accessibilityHint(help)
            PilaHatchTrack(fraction: hit.map { $0 / 100 }).help(help)
            PilaRegister(style: .kv, rows: [.init(key: loc("pilaUsageCliff"), value: cliff)])
        }
    }
}

private extension Localizer {
    func usageChannel(_ channel: TokenChannel) -> String {
        switch channel {
        case .cacheRead: return self("pilaUsageRead")
        case .input: return self("tokInputShort")
        case .output: return self("tokOutputShort")
        case .cacheWrite: return self("pilaUsageWrite")
        }
    }

    func usageModel(_ row: PilaTokenMatrixRow) -> String {
        row.focusTarget.isAggregated ? self("pilaUsageOther") : row.label
    }
}

private func tokenShare(_ fraction: Double) -> String {
    String(format: "%.1f%%", fraction * 100)
}

private extension PilaMatrixMetrics {
    // A wrapped heading already separates the matrix from the surrounding
    // text. Keep the full 34pt heading and all data row heights.
    var sectionSpacing: CGFloat { header > 17 ? 0 : 3 }
}

private struct PilaTokensMatrixCard: View {
    let layout: PilaTokenMatrixLayout
    let focus: PilaUsageFocus
    let drilling: Bool
    @State private var expanded = false
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    private var metrics: PilaMatrixMetrics {
        let names = layout.rows.map { PilaType.value.usageWidth(loc.usageModel($0), language: loc.language) }
        let labels = layout.columns.map { PilaType.label.usageWidth(loc.usageChannel($0.channel), language: loc.language) }
        return PilaMatrixMetrics(count: layout.rows.count, longestName: names.max() ?? 0, longestHeader: labels.max() ?? 0)
    }

    var body: some View {
        let geometry = metrics
        PilaCard(tone: .cool, faceId: "tokens.matrix") {
            VStack(alignment: .leading, spacing: geometry.sectionSpacing) {
                PilaUsageListHeader(title: loc("pilaUsageModels"), count: layout.rows.count,
                                    hiddenCount: drilling ? layout.rows.count : 0, expanded: $expanded) {
                    PilaUsageLabel(loc(drilling ? "pilaUsageSortCost" : "pilaUsageAbsolute"))
                        .help(drilling ? loc("drillDownLocalTopCostHint") : loc("pilaUsageAbsolute"))
                }
                if layout.rows.isEmpty {
                    PilaType.quiet.text(loc("noData"), language: loc.language).foregroundStyle(theme.pila.inkQuiet)
                } else if !drilling || expanded {
                    PilaModelFocusObserver(focus) { target in
                        PilaMatrixControl(layout: layout, metrics: geometry, focus: focus, target: target)
                    }
                    .environment(\.layoutDirection, .leftToRight)
                }
            }
        }
        .onChange(of: drilling) { _ in expanded = false }
    }
}

private struct PilaMatrixControl: View {
    typealias Target = PilaTokenMatrixHoverTarget
    let layout: PilaTokenMatrixLayout
    let metrics: PilaMatrixMetrics
    let focus: PilaUsageFocus
    let target: ModelFocusTarget?
    @StateObject private var hover = PilaChartHoverChannel<Target>()
    @State private var cursor: Target?
    @FocusState private var focused: Bool
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var isStatic
    @Environment(\.telemetryPanelVisible) private var visible
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled

    private var selection: Target? {
        layout.rows.first { $0.focusTarget == target }.map { .row($0.index) }
    }

    private var inspected: Target? {
        guard !isStatic && visible else { return nil }
        let value = hover.target ?? cursor
        if let i = value?.rowIndex, !layout.rows.indices.contains(i) { return nil }
        return value
    }

    private var current: Target {
        inspected ?? selection ?? .cell(row: 0, col: 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.sectionSpacing) {
            if isStatic || !visible {
                sheet.accessibilityHidden(true)
            } else {
                Button { select(current) } label: { sheet }
                    .buttonStyle(.plain)
                    .focused($focused)
                    .overlay {
                        Color.clear.contentShape(Rectangle())
                            .onTapGesture { point in
                                guard let hit = metrics.hit(x: point.x, y: point.y), hit.rowIndex != nil else { return }
                                focused = true
                                select(hit)
                            }
                    }
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point): hover.update(metrics.hit(x: point.x, y: point.y))
                        case .ended: hover.clear()
                        }
                    }
                    .modifier(PilaMatrixActivation(activate: { select(current) }))
                    .onMoveCommand(perform: move)
                    .onExitCommand(perform: exit)
                    .onChange(of: focused) { if !$0 { cursor = nil } }
                    .onDisappear { hover.clear(); cursor = nil }
                    .onChange(of: layout.geometryDigest) { _ in hover.clear(); cursor = nil }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: readout(current)))
                    .accessibilityHint(loc("pilaUsageCounts"))
                    .accessibilityAddTraits(current.rowIndex == selection?.rowIndex && selection != nil ? .isSelected : [])
                    .accessibilityAction { select(current) }
                    .accessibilityAdjustableAction { direction in
                        let next = metrics.move(from: current, steps: direction == .increment ? 1 : -1)
                        hover.clear()
                        cursor = next
                    }
            }
            if let inspected {
                PilaType.value.text(readout(inspected), language: loc.language)
                    .foregroundStyle(theme.pila.ink).fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 17).accessibilityHidden(true)
            } else {
                PilaUsageLabel(loc("pilaUsageCounts"))
            }
        }
    }

    private func exit() {
        cursor = nil
        hover.clear()
        // Layer one only releases keyboard focus. Model focus is owned by the page.
        focused = false
    }

    private func move(_ direction: MoveCommandDirection) {
        let start = current
        hover.clear()
        switch direction {
        case .left: cursor = metrics.move(from: start, columns: -1)
        case .right: cursor = metrics.move(from: start, columns: 1)
        case .up: cursor = metrics.move(from: start, rows: -1)
        case .down: cursor = metrics.move(from: start, rows: 1)
        @unknown default: break
        }
    }

    private func select(_ hit: Target) {
        guard visible, !isStatic, let next = layout.focusTarget(at: hit) else { return }
        focus.router.focusModel(target == next ? nil : next)
        CraftEngine.shared.perform(.tokenStreamLock, enabled: hapticsEnabled)
    }

    private func readout(_ hit: Target) -> String {
        switch hit {
        case .row(let i):
            let row = layout.rows[i]
            return "\(loc.usageModel(row)) · \(formatNumber(row.totalTokens)) · \(tokenShare(row.shareOfTotal))"
        case .column(let i):
            let column = layout.columns[i]
            return "\(loc.usageChannel(column.channel)) · \(formatNumber(column.totalTokens)) · \(tokenShare(column.shareOfTotal))"
        case .cell(let row, let col):
            let cell = layout.rows[row].cells[col]
            return "\(loc.usageModel(layout.rows[row])) · \(loc.usageChannel(cell.channel)) · \(formatNumber(cell.value)) · \(tokenShare(cell.shareOfTotal))"
        }
    }

    private var sheet: some View {
        let active = inspected ?? selection
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                ForEach(layout.columns, id: \.index) { column in
                    let selected = active?.columnIndex == column.index
                    let type: PilaType = selected ? .emphasis : .label
                    type.text(loc.usageChannel(column.channel), language: loc.language)
                        .foregroundStyle(selected ? theme.pila.ink : theme.pila.inkMuted)
                        .multilineTextAlignment(.center).lineLimit(2)
                        .frame(width: metrics.pitch, height: metrics.header)
                }
            }.padding(.leading, metrics.nameWidth)
            HStack(spacing: 0) {
                labels(totals: false, active: active)
                HStack(spacing: 0) {
                    ForEach(layout.columns, id: \.index) { col in
                        VStack(spacing: 0) {
                            ForEach(layout.rows, id: \.index) { row in
                                PilaMatrixDot(cell: row.cells[col.index], theme: theme).equatable()
                                    .frame(width: metrics.pitch, height: metrics.rowHeight)
                                    .opacity(active?.includes(row: row.index, col: col.index) == false ? 0.35 : 1)
                            }
                        }
                    }
                }
                labels(totals: true, active: active)
            }
            HStack(spacing: 0) {
                ForEach(layout.columns, id: \.index) { column in
                    let selected = active?.columnIndex == column.index
                    let quiet = active != nil && !selected
                    let level: PilaType = selected ? .emphasis : quiet ? .quiet : .value
                    VStack(spacing: 0) {
                        level.text(formatTokensShort(column.totalTokens).uppercased())
                            .foregroundStyle(quiet ? theme.pila.inkQuiet : theme.pila.ink)
                            .fixedSize().frame(height: 17)
                        PilaType.label.text(tokenShare(column.shareOfTotal))
                            .foregroundStyle(theme.pila.inkQuiet).fixedSize().frame(height: 17)
                    }.frame(width: metrics.pitch, height: metrics.footer)
                }
            }.padding(.leading, metrics.nameWidth)
        }
        .frame(width: 352, height: metrics.fullHeight, alignment: .leading)
        .contentShape(Rectangle())
        .overlay(alignment: .topLeading) {
            if let i = selection?.rowIndex {
                Circle().fill(theme.pila.ink).frame(width: 4, height: 4)
                    .position(x: -10, y: metrics.header + (Double(i) + 0.5) * metrics.rowHeight)
            }
        }
    }

    private func labels(totals: Bool, active: Target?) -> some View {
        VStack(spacing: 0) {
            ForEach(layout.rows, id: \.index) { row in
                let selected = active?.rowIndex == row.index
                let quiet = active != nil && !selected
                let type: PilaType = selected ? .emphasis : quiet ? .quiet : .value
                let name = loc.usageModel(row)
                Group {
                    if totals {
                        type.text(formatTokensShort(row.totalTokens).uppercased()).fixedSize()
                    } else {
                        type.text(name, language: loc.language).lineLimit(1).truncationMode(.middle).help(name)
                    }
                }
                .foregroundStyle(quiet ? theme.pila.inkQuiet : theme.pila.ink)
                .frame(width: totals ? metrics.totalWidth : metrics.nameWidth, height: metrics.rowHeight,
                       alignment: totals ? .trailing : .leading)
            }
        }
    }
}

private struct PilaMatrixActivation: ViewModifier {
    let activate: () -> Void

    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 14, *) {
            content.onKeyPress(keys: [.return, .space]) { _ in
                activate()
                return .handled
            }
        } else {
            // Native buttons already handle Space on Ventura.
            content.onSubmit(activate)
        }
    }
}

/// Opacity changes are composited above the immutable data glyphs.
private struct PilaMatrixDot: View, Equatable {
    let cell: PilaTokenMatrixCell
    let theme: AGYTheme

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.cell == rhs.cell && lhs.theme.cacheKey == rhs.theme.cacheKey
    }

    var body: some View {
        if cell.isZero {
            Color.clear
        } else if cell.isTinyNonZero {
            Circle().strokeBorder(theme.pila.inkFaint, lineWidth: 0.75).frame(width: 3, height: 3)
        } else {
            let d = 16 * cell.radiusNorm
            Circle().fill(theme.pila.inkSolid).frame(width: d, height: d)
        }
    }
}
