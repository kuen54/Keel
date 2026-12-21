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
        let cache = PilaInputCache(snapshot: snapshot)
        VStack(spacing: 8) {
            PilaUsageHero(snapshot: snapshot, router: router, lowerHeight: cache.lowerHeight) {
                cache.padding(.horizontal, 14)
            }
            PilaTokensMatrixCard(layout: matrix, focus: focus)
                .id(snapshot.inspectionKey)
            PilaCard(tone: .warm) {
                PilaDailyTokens(snapshot: snapshot, focus: focus)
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

    let effectiveCliffs: Int
    let effectiveCliffCost: Double

    init(snapshot: PilaUsageRenderSnapshot) {
        self.snapshot = snapshot
        let usage = snapshot.usage
        let today = snapshot.activeScope == .today ? snapshot.daily?.first { $0.dateString == snapshot.todayKey } : nil
        effectiveCliffs = usage.cacheCliffs > 0 ? usage.cacheCliffs : (today?.cacheCliffs ?? 0)
        effectiveCliffCost = usage.cacheCliffs > 0 ? usage.cacheCliffCost : (today?.cacheCliffCost ?? 0)
    }

    var lowerHeight: CGFloat { effectiveCliffs > 0 ? 54 : 48 }

    var body: some View {
        let usage = snapshot.usage
        let hit = UsageTelemetryLogic.cacheHitPercent(input: usage.totalInput, cacheRead: usage.totalCacheRead)
        let help = "\(loc("pilaInputCacheFormula"))\n\(loc("tokCacheReadShort")) \(formatNumber(usage.totalCacheRead)) · \(loc("tokInputShort")) \(formatNumber(usage.totalInput))"
        VStack(spacing: 7) {
            HStack(spacing: 7) {
                HStack(spacing: 7) {
                    monoText(loc("pilaInputCacheHitLabel"), 8.5, weight: .medium, color: theme.pila.readableMetaInk)
                    monoText(hit.map { String(format: "%.1f%%", $0) } ?? "—", 11, weight: .medium,
                             color: theme.pila.inkPrimary, tabular: true)
                }
                .help(help)
                .accessibilityElement(children: .combine)
                .accessibilityHint(help)
                Spacer(minLength: 0)
                if effectiveCliffs > 0 {
                    PilaOvalBadge(text: String(format: loc("pilaCliffTagFormat"), effectiveCliffs),
                                  accent: theme.pila.signalTextRed)
                    monoText("+\(formatCostTabular(effectiveCliffCost))", 9, weight: .medium,
                             color: theme.pila.signalTextRed, tabular: true)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.85)
            GeometryReader { proxy in
                if let hit {
                    ZStack(alignment: .leading) {
                        theme.pila.dotScaleEmpty
                        theme.pila.risoCacheRead.frame(width: proxy.size.width * hit / 100)
                    }
                    .clipShape(Capsule())
                }
            }
            .frame(height: 4.5)
            .help(help)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Model × channel proof sheet

private extension PilaSurfaceTokens {
    func riso(_ channel: TokenChannel) -> Color {
        switch channel {
        case .cacheRead: return risoCacheRead
        case .input: return risoInput
        case .output: return risoOutput
        case .cacheWrite: return risoCacheWrite
        }
    }
}

private struct PilaProofMetrics {
    let width: CGFloat
    let count: Int
    let rowHeight: CGFloat = 26
    let header: CGFloat = 26
    let footer: CGFloat = 32
    var labelWidth: CGFloat { width * 0.25 }
    var totalWidth: CGFloat { width * 0.14 }
    var pitch: CGFloat { (width - labelWidth - totalWidth) / 4 }
    var height: CGFloat { rowHeight * CGFloat(count) }
    var fullHeight: CGFloat { header + height + footer }
    var maxRadius: CGFloat { min(rowHeight, pitch) * 0.37 }

    func hit(_ point: CGPoint) -> PilaTokenMatrixHoverTarget? {
        guard width > 0, CGRect(x: 0, y: 0, width: width, height: fullHeight).contains(point) else { return nil }
        let inRows = point.y >= header && point.y < header + height
        let row = Int((point.y - header) / rowHeight)
        guard point.x >= labelWidth, point.x < width - totalWidth else { return inRows ? .row(row) : nil }
        let col = min(3, Int((point.x - labelWidth) / pitch))
        return inRows ? .cell(row: row, col: col) : .column(col)
    }

    func row(_ index: Int) -> CGRect {
        CGRect(x: 0, y: header + CGFloat(index) * rowHeight, width: width, height: rowHeight)
    }

    func column(_ index: Int) -> CGRect {
        CGRect(x: labelWidth + CGFloat(index) * pitch, y: 0, width: pitch, height: fullHeight)
    }
}

private func tokenShare(_ fraction: Double) -> String {
    String(format: "%.1f%%", fraction * 100)
}

private struct PilaTokensMatrixCard: View {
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
                    monoText(String(format: "%@ // %02d", loc.pilaModels, layout.rows.count), 8.5, weight: .medium,
                             color: theme.pila.readableMetaInk, tracking: 0.6).fixedSize()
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
                    GeometryReader { proxy in
                        let metrics = PilaProofMetrics(width: proxy.size.width, count: layout.rows.count)
                        ZStack(alignment: .topLeading) {
                            PilaModelFocusObserver(focus) { target in
                                if let row = layout.rows.first(where: { $0.id == target?.rowId }) {
                                    RoundedRectangle(cornerRadius: 6).fill(theme.pila.cardElevated)
                                        .frame(width: metrics.width + 12, height: metrics.rowHeight)
                                        .offset(x: -6, y: metrics.row(row.index).minY)
                                }
                            }
                            if visible && !staticRender {
                                PilaMatrixWash(channel: matrixHoverChannel, metrics: metrics)
                            }
                            sheet(metrics)
                            if visible && !staticRender {
                                PilaProofInteraction(channel: matrixHoverChannel, metrics: metrics,
                                                     layout: layout, select: select)
                            }
                        }
                    }
                    .frame(height: PilaProofMetrics(width: 0, count: layout.rows.count).fullHeight)
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityRepresentation {
                        PilaModelFocusObserver(focus) { target in
                            ForEach(layout.rows, id: \.id) { row in
                                let channels = row.cells.map {
                                    "\(loc.pilaChannel($0.channel)) \(formatNumber($0.value)) (\(tokenShare($0.shareOfRow)))"
                                }.joined(separator: " · ")
                                let label = "\(row.label) · \(formatNumber(row.totalTokens)) · \(channels)"
                                if visible && !staticRender {
                                    Button(label) { select(.row(row.index)) }
                                        .accessibilityAddTraits(target?.rowId == row.id ? .isSelected : [])
                                } else {
                                    Text(label)
                                }
                            }
                            ForEach(layout.columns, id: \.index) { column in
                                let mix = layout.rows.map {
                                    "\($0.label) \(tokenShare($0.cells[column.index].shareOfColumn))"
                                }.joined(separator: " · ")
                                Text("\(loc.pilaChannel(column.channel)) · \(formatNumber(column.totalTokens)) · \(tokenShare(column.shareOfTotal)) · \(mix)")
                            }
                        }
                    }
                    PilaMatrixDetail(channel: matrixHoverChannel, layout: layout)
                        .frame(maxWidth: .infinity, minHeight: 14, maxHeight: 14)
                        .accessibilityHidden(true)
                }
            }
            .padding(14)
        }
    }

    private func sheet(_ metrics: PilaProofMetrics) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                ForEach(layout.columns, id: \.index) { column in
                    VStack(spacing: 3) {
                        Circle().fill(theme.pila.riso(column.channel)).frame(width: 4.5, height: 4.5)
                        monoText(loc.pilaChannel(column.channel), 8.5, weight: .medium, color: theme.pila.readableMetaInk)
                    }
                    .frame(width: metrics.pitch)
                }
            }
            .padding(.leading, metrics.labelWidth)
            .frame(height: metrics.header)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    ForEach(layout.rows, id: \.index) { row in
                        Text(row.label).font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(theme.pila.inkPrimary)
                            .frame(width: metrics.labelWidth, height: metrics.rowHeight, alignment: .leading)
                    }
                }
                PilaProofDots(layout: layout, metrics: metrics, theme: theme).equatable()
                VStack(spacing: 0) {
                    ForEach(layout.rows, id: \.index) { row in
                        monoText(formatTokensShort(row.totalTokens), 9, weight: .medium,
                                 color: theme.pila.inkPrimary, tabular: true)
                            .frame(width: metrics.totalWidth, height: metrics.rowHeight, alignment: .trailing)
                    }
                }
            }
            HStack(spacing: 0) {
                ForEach(layout.columns, id: \.index) { column in
                    VStack(spacing: 2) {
                        monoText(formatTokensShort(column.totalTokens), 9, weight: .medium,
                                 color: theme.pila.inkPrimary, tabular: true)
                        monoText(tokenShare(column.shareOfTotal), 8.5, color: theme.pila.readableMetaInk, tabular: true)
                    }
                    .frame(width: metrics.pitch)
                }
            }
            .padding(.leading, metrics.labelWidth)
            .frame(height: metrics.footer)
        }
        .lineLimit(1).minimumScaleFactor(0.88)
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

private struct PilaProofDots: View, Equatable {
    let layout: PilaTokenMatrixLayout
    let metrics: PilaProofMetrics
    let theme: AGYTheme

    private struct Key: Hashable {
        let digest: UInt64
        let theme: AGYTheme.CacheKey
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.layout.geometryDigest == rhs.layout.geometryDigest && lhs.theme.cacheKey == rhs.theme.cacheKey
            && lhs.metrics.width == rhs.metrics.width
    }

    var body: some View {
        let key = Key(digest: layout.geometryDigest, theme: theme.cacheKey)
        CachedCGTelemetryArtwork(key: key, width: metrics.pitch * 4, height: metrics.height) { ctx, _ in
            ctx.setLineWidth(1)
            for column in layout.columns {
                let ink = resolveCGColor(theme.pila.riso(column.channel), isDark: theme.isDark)
                ctx.setStrokeColor(ink)
                ctx.setFillColor(ink)
                let x = metrics.pitch * (CGFloat(column.index) + 0.5)
                for row in layout.rows {
                    let cell = row.cells[column.index]
                    guard !cell.isZero else { continue }
                    let y = metrics.rowHeight * (CGFloat(row.index) + 0.5)
                    let radius = cell.isTinyNonZero ? 1.8 : metrics.maxRadius * cell.radiusNorm
                    let dot = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                    if cell.isTinyNonZero { ctx.strokeEllipse(in: dot) }
                    else { ctx.fillEllipse(in: dot) }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// Paint behind the sheet to leave the four printing inks and all text at full contrast.
private struct PilaMatrixWash: View {
    @ObservedObject var channel: PilaChartHoverChannel<PilaTokenMatrixHoverTarget>
    let metrics: PilaProofMetrics
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let target = channel.target
        Canvas { context, _ in
            context.translateBy(x: 6, y: 0)
            var wash = Path()
            let corner = CGSize(width: 5, height: 5)
            switch target {
            case .row(let index): wash.addRoundedRect(in: metrics.row(index).insetBy(dx: -6, dy: 0), cornerSize: corner)
            case .column(let index): wash.addRoundedRect(in: metrics.column(index), cornerSize: corner)
            case .cell(let row, let col):
                wash.addRoundedRect(in: metrics.row(row).insetBy(dx: -6, dy: 0), cornerSize: corner)
                wash.addRoundedRect(in: metrics.column(col), cornerSize: corner)
            case nil: return
            }
            context.fill(wash, with: .color(theme.pila.inkPrimary.opacity(theme.isDark ? 0.08 : 0.055)))
        }
        .frame(width: metrics.width + 12)
        .offset(x: -6)
    }
}

private struct PilaProofInteraction: View {
    @ObservedObject var channel: PilaChartHoverChannel<PilaTokenMatrixHoverTarget>
    let metrics: PilaProofMetrics
    let layout: PilaTokenMatrixLayout
    let select: (PilaTokenMatrixHoverTarget) -> Void
    @Environment(\.agyTheme) private var theme

    var body: some View {
        Color.clear
            .overlay {
                if case .cell(let row, let col) = channel.target, let cell = layout.cell(row: row, col: col) {
                    let radius = max(5, metrics.maxRadius * cell.radiusNorm + 2.3)
                    Circle().stroke(theme.pila.riso(cell.channel), lineWidth: 1.1)
                        .frame(width: 2 * radius, height: 2 * radius)
                        .position(x: metrics.column(col).midX, y: metrics.row(row).midY)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase { channel.update(metrics.hit(point)) }
                else { channel.clear() }
            }
            .onTapGesture(coordinateSpace: .local) { point in
                if let target = metrics.hit(point) { select(target) }
            }
            .onChange(of: layout.geometryDigest) { _ in channel.clear() }
            .onDisappear { channel.clear() }
    }
}

private struct PilaMatrixDetail: View {
    @ObservedObject var channel: PilaChartHoverChannel<PilaTokenMatrixHoverTarget>
    let layout: PilaTokenMatrixLayout
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var staticRender
    @Environment(\.telemetryPanelVisible) private var visible

    var body: some View {
        monoText(visible && !staticRender ? detail : "", 8.5, color: theme.pila.inkSecondary, tabular: true)
            .lineLimit(1).minimumScaleFactor(0.88)
    }

    private var detail: String {
        switch channel.target {
        case .row(let index) where layout.rows.indices.contains(index):
            return layout.rows[index].cells.map {
                "\(loc.pilaChannel($0.channel)) \(tokenShare($0.shareOfRow))"
            }.joined(separator: " · ")
        case .column(let col) where layout.columns.indices.contains(col):
            return layout.rows.map {
                "\($0.shortCode) \(tokenShare($0.cells[col].shareOfColumn))"
            }.joined(separator: "  ")
        case .cell(let row, let col):
            guard let cell = layout.cell(row: row, col: col) else { return "" }
            return "\(formatNumber(cell.value)) · \(loc("pilaTotalShareLabel")) \(tokenShare(cell.shareOfTotal))"
        default: return ""
        }
    }
}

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
            .onDisappear { if !staticRender { point(false) } }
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

// MARK: - Daily token volume and recorded cache cliffs

extension PilaDailyColumn: PilaUsageDay {
    var centerX: Double { (hitMinX + hitMaxX) / 2 }
}

extension PilaDailyColumnLayout: PilaUsageCalendar {
    var slots: [PilaDailyColumn] { columns }
    var peakSlot: PilaDailyColumn? { peakColumn }
    func slot(dayKey: String) -> PilaDailyColumn? { column(dayKey: dayKey) }

    func drawActive(_ slot: PilaDailyColumn, in context: inout GraphicsContext, scale: Double,
                    colors: PilaSurfaceTokens) {
        guard slot.state == .value else {
            // Zero and missing markers are already printed at full contrast on the reference layer.
            let guide = slot.tokenBar(scale: scale, fraction: 1).boundingBox.insetBy(dx: 0, dy: 3)
            context.fill(Capsule().path(in: guide), with: .color(colors.inkPrimary.opacity(0.06)))
            return
        }
        let bar = slot.tokenBar(scale: scale, fraction: slot.heightFraction)
        context.fill(Path(bar), with: .color(colors.inkPrimary))
        if slot.focusedHeightFraction > 0 {
            let segment = slot.tokenBar(scale: scale, fraction: slot.focusedHeightFraction)
            context.fill(Path(segment), with: .color(colors.apertureFocusBlade))
        }
    }
}

private struct PilaDailyTokens: View {
    let snapshot: PilaUsageRenderSnapshot
    let focus: PilaUsageFocus
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let series = PilaDailySeries(snapshot)
        let layout = PilaDailyColumnLayout.build(slots: series.slots, availableWidth: 368)
        let focusedLayouts = series.focusedPlots(focus.targets, focusing: layout.focusing)
        let cliffDigest = series.cliffDayKeys.sorted().reduce(into: PilaGeometryDigest()) { $0.combine($1) }.value
        PilaDailyPlot(snapshot: snapshot, focus: focus, series: series, layout: layout, focusedLayouts: focusedLayouts) {
            PilaTokenReferences(layout: layout, cliffDayKeys: series.cliffDayKeys, cliffDigest: cliffDigest,
                                theme: theme).equatable()
        } bars: { focused in
            PilaTokenBars(layout: layout, theme: theme).equatable()
                .opacity(focused == nil ? 1 : 0.25)
                .overlay {
                    if let focused {
                        Canvas { context, size in
                            let scale = size.width / focused.availableWidth
                            for column in focused.columns where column.focusedHeightFraction > 0 {
                                let path = column.tokenBar(scale: scale, fraction: column.focusedHeightFraction)
                                context.fill(Path(path), with: .color(theme.pila.apertureFocusBlade))
                            }
                        }
                    }
                }
        }
        .id(snapshot.inspectionKey)
    }
}

private extension PilaDailyColumn {
    static let tokenBaseline = 54.0

    func tokenBar(scale: Double, fraction: Double) -> CGPath {
        let width = min(5.5, (hitMaxX - hitMinX) * scale * 0.50)
        let height = Self.tokenBaseline * fraction
        let rect = CGRect(x: centerX * scale - width / 2, y: Self.tokenBaseline - height, width: width, height: height)
        let radius = min(width, height) / 2
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
}

// Separate the two plates so focus softens only the bars, never the labels or marks.
private struct PilaTokenBars: View, Equatable {
    let layout: PilaDailyColumnLayout
    let theme: AGYTheme

    private struct Key: Hashable {
        let digest: UInt64
        let theme: AGYTheme.CacheKey
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.layout.geometryDigest == rhs.layout.geometryDigest && lhs.theme.cacheKey == rhs.theme.cacheKey
    }

    var body: some View {
        GeometryReader { proxy in
            let key = Key(digest: layout.geometryDigest, theme: theme.cacheKey)
            CachedCGTelemetryArtwork(key: key, width: proxy.size.width, height: proxy.size.height) { ctx, size in
                let scale = size.width / layout.availableWidth
                let regular = resolveCGColor(theme.pila.apertureShutterNormal, isDark: theme.isDark)
                let emphasis = resolveCGColor(theme.pila.inkPrimary, isDark: theme.isDark)
                for column in layout.columns where column.state == .value {
                    ctx.setFillColor(column.isPeak || column.isToday ? emphasis : regular)
                    ctx.addPath(column.tokenBar(scale: scale, fraction: column.heightFraction))
                    ctx.fillPath()
                }
            }
        }
    }
}

private struct PilaTokenReferences: View, Equatable {
    let layout: PilaDailyColumnLayout
    let cliffDayKeys: Set<String>
    let cliffDigest: UInt64
    let theme: AGYTheme

    private struct Key: Hashable {
        let digest, cliffDigest: UInt64
        let theme: AGYTheme.CacheKey
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.layout.geometryDigest == rhs.layout.geometryDigest && lhs.theme.cacheKey == rhs.theme.cacheKey
            && lhs.cliffDigest == rhs.cliffDigest
    }

    var body: some View {
        GeometryReader { proxy in
            let key = Key(digest: layout.geometryDigest, cliffDigest: cliffDigest, theme: theme.cacheKey)
            CachedCGTelemetryArtwork(key: key, width: proxy.size.width, height: proxy.size.height) { ctx, size in
                let scale = size.width / layout.availableWidth
                let baseline = PilaDailyColumn.tokenBaseline
                let pen = PilaDayInk(ctx: ctx, colors: theme.pila)
                if layout.activeAverageFraction > 0, let last = layout.columns.last(where: { $0.state != .future }) {
                    pen.line(y: baseline * (1 - layout.activeAverageFraction), end: last.hitMaxX * scale, mean: true)
                }
                for column in layout.columns {
                    let x = column.centerX * scale
                    pen.mark(column.state, x: x, y: baseline)
                    if column.state != .future && cliffDayKeys.contains(column.dayKey) {
                        let center = x + (column.isToday ? 2 : 0)
                        let rect = CGRect(x: center - 1.25, y: baseline + 2.75, width: 2.5, height: 4.5)
                        ctx.setFillColor(pen.ink(theme.pila.risoCliffNotch))
                        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 1, cornerHeight: 1, transform: nil))
                        ctx.fillPath()
                    }
                }
                let labels = layout.columns.filter {
                    $0.isToday || $0.dayKey == layout.peakColumn?.dayKey || $0.dayOfMonth == 1 || $0.dayOfMonth == layout.columns.count
                }
                let todayCliff = labels.contains { $0.isToday && $0.state != .future && cliffDayKeys.contains($0.dayKey) }
                pen.labels(labels, scale: scale, todayY: baseline + 5, todayOffset: todayCliff ? -2 : 0)
            }
        }
    }
}
