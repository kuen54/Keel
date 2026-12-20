# Pila Visual Style — Technical Architecture & Implementation Spec (v2.1)

> **状态**：v2.1 终稿（经 `gpt-6.3-astra (high)` 两轮只读架构审查，已清零全部 P0 & P1 问题）
> **关联设计文档**：[PILA_DESIGN_SYSTEM.md](./PILA_DESIGN_SYSTEM.md)
> **架构基线**：Keel v1.0（macOS 13+，SwiftUI + CoreGraphics + Core Animation，Two-Target Build：`build.sh` + `Package.swift`）

---

## 1. 根因级架构设计原则

针对初稿中暴露的三类结构性问题，本技术方案确立三条单一真相源原则：

1. **单一展示能力真相源（`EffectiveVisualPresentation`）**：
   主题锁、有效色板、触觉开关、快捷键提示、纸噪点开关、窗口圆角与 Specimen 导出配置，全部由 `TelemetryVisualMode` + `persistedThemePreset` + `colorScheme` + `isNotch` 唯一派生——**所有写入闸门、菜单、渲染、缓存键与导出入口只消费该模型，严禁各自 `if visualMode == .instrument` 零散判断**。
2. **共享业务外壳与投影层（只替换渲染层，不复制私有逻辑）**：
   `Cost / Tokens / Time / Live / Plan` 的数据聚合、多源占比守恒、时钟 `now`、429 冷却、隐私披露、`LiveProjection`、跳转回调与状态机（`CostDrillDownMachine`、`SessionDeckMachine`、`ChartInspectionState`）全部留在现有公共外壳中；Phase 0 先冻结共享展示 DTO 与回调签名，Pila 视图作为纯渲染组件接入。
3. **三层解耦与可分阶段独立验证**：
   `Sources/Core_PilaPrimitives.swift` 严格遵循 `AGENTS.md` Core 纯度规则（仅 `import Foundation`、`Double`、`Equatable`、`Sendable`）；Phase 0 产出可独立编译并通过 `swift test` + `test_model_parity.py` 的骨架与本地化键，消除并行 Track 间的隐式耦合。

---

## 2. Core 模型与单一展示配置（`Sources/Core_Telemetry.swift`）

### 2.1 `TelemetryVisualMode` 三态能力契约

```swift
public enum TelemetryVisualMode: String, CaseIterable, Codable, Sendable {
    case instrument, pila, classic

    /// Locks Studio Theme Preset selection (single gate for UsageStore, both menus, and ⌘T).
    public var locksThemePreset: Bool { self == .pila }

    /// Enables hardware tactile haptics (Instrument & Pila both receive tactile detents).
    public var supportsTactileHaptics: Bool { self == .instrument || self == .pila }

    /// Archival paper grain applies only to Classic & Instrument.
    public var usesArchivalGrain: Bool { self != .pila }

    /// Deterministic cycle order for ⌘I: instrument -> pila -> classic -> instrument.
    public var next: TelemetryVisualMode {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }

    /// Backwards-compatible alias forwarding to `next`.
    public var toggled: TelemetryVisualMode { next }
}

/// Single source of truth for effective theme/chrome resolution.
public struct EffectiveVisualPresentation: Equatable, Hashable, Sendable {
    public let visualMode: TelemetryVisualMode
    public let persistedPreset: TelemetryThemePreset
    public let effectivePreset: TelemetryThemePreset
    public let isDark: Bool
    public let isNotch: Bool

    public init(
        visualMode: TelemetryVisualMode,
        persistedPreset: TelemetryThemePreset,
        isDark: Bool,
        isNotch: Bool
    ) {
        self.visualMode = visualMode
        self.persistedPreset = persistedPreset
        // Under Pila, effective preset is canonicalized so all 7 entry paths are byte-for-byte identical.
        self.effectivePreset = visualMode.locksThemePreset ? .monolith : persistedPreset
        self.isDark = isNotch || isDark
        self.isNotch = isNotch
    }

    public var showsThemeShortcutHint: Bool { !visualMode.locksThemePreset }
    public var usesArchivalGrain: Bool { visualMode.usesArchivalGrain }
    public var popoverCornerRadius: Double { visualMode == .pila ? 18.0 : 12.0 }
    /// Canonical specimen colophon tag so all 7 entry presets export identical Pila artifacts.
    public var specimenColophonStyleTag: String {
        visualMode == .pila ? "PILA" : effectivePreset.rawValue.uppercased()
    }
}
```

### 2.2 主题锁定的全链路唯一闸门（修补 P0 #11 & #14）

1. **`Sources/UsageStore.swift`（唯一写入闸门）**：
   - `setThemePreset(_ preset: TelemetryThemePreset)` 与 `cycleThemePreset()` 入口第一行校验：
     ```swift
     guard !visualMode.locksThemePreset else { return }
     ```
   - `loadPreferences()` 启动初始化读取 `UserDefaults` 时直接赋值给 `themePreset`（绕过写入闸门），确保无论启动时 `visualMode` 是否为 `.pila`，持久化偏好 `themePreset` 都能完整加载并在切回 `.instrument` / `.classic` 时无损恢复。
   - 新增 `cycleVisualMode()`（转发 `setVisualMode(visualMode.next)`），`toggleVisualMode()` 保留为别名转发 `cycleVisualMode()`。
2. **双菜单同步锁定**：
   - **Popover `Appearance` 菜单**（`Sources/Views_Menus.swift:188-192`）：当 `store.visualMode.locksThemePreset` 为 `true` 时，保留 `Theme` 项但置灰（`isEnabled = false`，移除交互），紧随其下插入不可点说明 `loc("themeLockedByPilaNote")`；**移除 `keyFor: { $0 == .instrument ? "i" : "" }`**（不再把 `⌘I` 错误绑定到 `.instrument`），改为在 `Visual style` 下显示当前选中项，将 `⌘I` 留给全局循环器（或标注为下一个循环项）。
   - **MenuBar 右键菜单**（`Sources/AppDelegate.swift:618-620`）：完全复用同一锁定逻辑——`store.visualMode.locksThemePreset` 为 `true` 时置灰 `Theme` 子菜单并显示 `loc("themeLockedByPilaNote")`，彻底堵死右键绕过通道。
3. **快捷键严格守约**（`Sources/Views.swift:698-700`）：
   - `⌘T`：若 `store.visualMode.locksThemePreset == true`，**直接消费事件并静默返回 `true`**（零偏好修改、零音效、零触觉反馈，防止给用户“按键生效了”的错觉）。
   - `⌘I`：调用 `store.cycleVisualMode()` 按 `Instrument → Pila → Classic` 循环。
4. **触觉全面统一到 `supportsTactileHaptics`**：
   - 更新 `Sources/Views.swift:262, 340-347, 398`、`Sources/Views_Menus.swift:205-209`、`Sources/SpecimenExporter.swift:400` 全部从 `visualMode == .instrument` 改为 `visualMode.supportsTactileHaptics`；
   - 更新 4 语 `craftHapticsInstrumentNote` 文案说明“适用于 Instrument 与 Pila 风格”；
   - 明确保留全局非风格专属触觉（如顶栏最后 1 源限位反馈）不受影响。

---

## 3. `AGYTheme` 有效色板隔离与全入口同步（修补 P0 #5, #12, #13, #14）

### 3.1 彻底杜绝 `self.preset` 泄漏（修补 P0 #12）

- **保持 `TelemetryThemePreset.allCases.count == 7` 零改动**（100% 保护 `TelemetryTests` 与 `test_agent_source_style.py`）。
- `AGYTheme` 构造器升级（保持默认参数向后兼容旧测试调用）：
  ```swift
  init(
      preset: TelemetryThemePreset = .monolith,
      visualMode: TelemetryVisualMode = .instrument,
      colorScheme: ColorScheme,
      isNotch: Bool = false
  )
  ```
- 内部立即构造 `presentation = EffectiveVisualPresentation(visualMode: visualMode, persistedPreset: preset, isDark: colorScheme == .dark, isNotch: isNotch)`，**`self.preset` 存储 `presentation.effectivePreset`**（而不是原始 `persistedPreset`）！
- **所有派生方法严格只读有效配置**：
  - 当 `visualMode == .pila` 时：`isMultiColorSpectrum = false`；`modelColor`、`bucketColor`、`bucketPattern`、`heatmapColor`、`sourceAccent`、`replayHarnessAccent`、`tokenChannelColor` 全部由 Pila 有效色板推导（保留 `singleSourcePrimary` 单源晋升能力），**保证从 7 套任意 Studio Theme 切入 Pila 后，色值、纹理、热图与 `CacheKey` 逐字节完全一致**。
- **`CacheKey` 升级**：
  ```swift
  struct CacheKey: Hashable {
      let effectivePreset: TelemetryThemePreset
      let visualMode: TelemetryVisualMode
      let isDark: Bool
      let isNotch: Bool
      let singleSourcePrimary: ExternalModelBucket?
  }
  ```
  - 结合 `GPUChartEngine`（`Sources/GPUChartEngine.swift:12-19, 1338-1363`），所有光栅缓存键继续包含 `(canvasSize, displayScale, theme.cacheKey, effectiveSourcesMask, dataHash, geometrySignature)`，不混淆主题键与完整图形键。

### 3.2 `PilaSurfaceTokens`（WCAG 校验通过的完整色板结构）

```swift
struct PilaSurfaceTokens: Equatable {
    // Surfaces
    let canvas, cardWarm, cardCool, cardElevated: Color
    // 4-tier inks + decorative
    let inkPrimary, inkSecondary, readableMetaInk, decorativeInk: Color
    // Lines & dots
    let hairlineWarm, hairlineCool, perforationWarm, perforationCool: Color
    // Micrographics
    let halftoneDense, halftoneSparse, pathStroke, barcodeFill: Color
    // Soft LED glow cores (for PilaGlowDot radial gradients only)
    let glowBlue, glowIndigo, glowMint, glowCoral, glowRose: Color
    // Readable signal text (>= 4.5:1 against both cardWarm & cardCool)
    let signalTextBlue, signalTextMint, signalTextAmber, signalTextRed: Color
    // High-contrast alert pills (Notch & Live badges, >= 4.5:1 guaranteed)
    let errorPillBg, errorPillFg: Color
    let waitingPillBg, waitingPillFg: Color
    let donePillBg, donePillFg: Color
}
```
- 对 `AGYTheme` 既有公共字段在 `visualMode == .pila` 时**严格按“文字消费”与“实心徽标消费”分离映射**（彻底消除文字套用浅黄/暗红徽标底导致的对比度退化）：
  - `inkMuted` → `pila.readableMetaInk`（保证所有未重写公共小字 ≥ 5.4:1）
  - **`signalRed` / `signalAmber` / `signalGreen` → `pila.signalTextRed` / `pila.signalTextAmber` / `pila.signalTextMint`**（保证 `Views.swift:790, 861` 浅底警告字、`NotchView.swift:254` 纯黑底红字读数与 `MenuBarContentView` 文本全部 ≥ 5.0:1）
  - **新增实心徽标独立配对接口** `alertPillStyle(for kind: AlertPillKind) -> (bg: Color, fg: Color)`：在 Pila 下返回 `errorPillBg/Fg` (`#C22D48 / #FFFFFF`, `5.58:1`)、`waitingPillBg/Fg` (`#F5A623 / #181715`, `8.84:1`)、`donePillBg/Fg` (`#28B894 / #141517`, `7.29:1`)；`NotchView.swift:157-169, 212-227` 与 Live 实心徽标统一消费该配对接口，绝不硬编码白字配低对比底色。

### 3.3 全入口 `visualMode` 同步清单（修补 P0 #13 & #14）

| 入口文件 | 具体同步改动 |
|---|---|
| `Sources/Views.swift` | `PopoverView.theme` 传入 `visualMode: store.visualMode`；背景层按 `presentation.usesArchivalGrain` 隐藏 `ArchivalGrainOverlay()`；Footer 快捷键按 `presentation.showsThemeShortcutHint` 隐藏 `⌘T` |
| `Sources/AppDelegate.swift` (`MenuBarPanelRootView`, `:687-699`) | 改为基于 `EffectiveVisualPresentation` 裁切圆角（`18pt` in Pila / `12pt` otherwise）与描边（Pila 下调轻至 `white 0.10 / black 0.08`） |
| `Sources/AppDelegate.swift` (`MenuBarModel` & `MenuBarContentView`, `:186, 705-745`) | `MenuBarModel` 新增 `@Published var visualMode: TelemetryVisualMode = .instrument`，在 `AppDelegate` 启动与 `store.$visualMode` 变更时同步；`MenuBarContentView` 构造 `AGYTheme(preset: model.preset, visualMode: model.visualMode, colorScheme: colorScheme)`，并在 Pila 分支下：**空闲态 Keel Logo 使用 `theme.inkPrimary`（仅 `status.anyBusy` 时切 `theme.pila.glowBlue`）**，等待/报错文本统一使用 `theme.signalAmber` / `theme.signalRed`（即 `signalText*`，移除 `.agyStatusWaiting` 硬编码） |
| `Sources/NotchView.swift` (`:119, 157-169, 212-227, 254`) | `darkTheme` 传入 `visualMode: store.visualMode`；实心告警 Wing 改用 `darkTheme.alertPillStyle(for:)`，纯黑底错误读数继续走 `darkTheme.signalRed`（Pila 下为 `#FF8A9D`，对比度 `9.2:1`） |
| `Sources/SpecimenExporter.swift` & `Sources/Views_Specimen.swift` (`:427, 637`) | `activePresentation` 与 `SpecimenCardSnapshot` 新增 `visualMode: TelemetryVisualMode`；预览窗口与导出渲染消费统一 `EffectiveVisualPresentation`：`:427` 按 `presentation.usesArchivalGrain` 跳过 `ArchivalGrainOverlay()`，`:637` 改打印 `presentation.specimenColophonStyleTag`（Pila 下恒为 `PILA`，确保 7 种入口导出逐像素一致且外观切换同步保真） |

---

## 4. 纯 Core 几何与投影引擎（`Sources/Core_PilaPrimitives.swift`）

仅 `import Foundation`，全部 `Double` / `Equatable` / `Sendable`，纳入 `Package.swift` `sources:` 并 100% 单元测试：

### 4.1 模切双联纸桥几何（`PilaBridgeTicketGeometry` — 修补 P0 #1）
- 取代错误的外缘小半圆模型，定义精确的双块纸面 + 中央实纸桥模型：
  ```swift
  public enum PilaSeamAxis: String, Equatable, Hashable, Sendable { case horizontalSeam, verticalSeam }

  public struct PilaBridgeTicketMetrics: Equatable, Hashable, Sendable {
      public let axis: PilaSeamAxis
      public let outerCornerRadius: Double   // 13.0
      public let seamGap: Double             // 11.0
      public let bridgeLength: Double        // 20.0
      public let bridgeFilletRadius: Double  // 5.5
      public let dotDiameter: Double         // 1.4
      public let dotBridgeClearance: Double  // 10.0 (guarantees zero dots over solid paper bridge)
      public let dotOuterMargin: Double      // 14.0 (outer edge margin)
      public let targetSlotCoverage: Double  // 0.71 (matches 02_sending reference ~71% per-side coverage)
  }
  ```
- 提供纯函数 `PilaBridgeTicketGeometry.dotCenters(inWidth:height:splitOffset:metrics:)` 按单侧可用槽长与 `targetSlotCoverage` 动态推导每侧点数与均匀步距，返回左右（或上下）**两段独立点列坐标**，并证明：(1) 任意点心落在实纸桥之外、卡片边界之内；(2) 单侧点列覆盖率落在 `[0.65, 0.78]` 区间内。

### 4.2 `9×9` 双层点阵与 `5×7` 离散印章字模（修补 P0 #2）
- `PilaDotGlyphKind`: `.at`, `.braces`, `.cube`, `.prompt`, `.signal`, `.hourglass`, `.directory`, `.flag`, `.sparkle`, `.power`；
- `PilaDotGlyphCatalog.grid(for:)` 返回 `9×9` 二维布尔前景矩阵（所有 81 格均有底点坐标，前景点叠加于其上），验证 `cube` 覆盖第 0..8 全 9 行；
- `PilaDotStampFont.glyphPoints(for text: String)` 提供 `5×7` 离散点阵字模（支持 `0-9`, `%`, `A-Z`, `-`, `.`, 空格，其中 `0` 中心 `(2, 3)` 固定点亮），返回归一化坐标与总宽高。

### 4.3 完整日历槽条形码布局（`PilaBarcodeLayout` — 修补 P0 #8）
- 输入不再是裸 `[Double]`，而是复用 `Views_DailyChart` 语义的完整日历槽：
  ```swift
  public struct PilaCalendarBarInput: Equatable, Hashable, Sendable {
      public let dayKey: String       // canonical "yyyy-MM-dd"
      public let dayOfMonth: Int      // 1...31
      public let value: Double        // >= 0
      public let isMissing: Bool
      public let isFuture: Bool
      public let isToday: Bool
  }

  public struct PilaBarcodeBar: Equatable, Hashable, Sendable {
      public let dayKey: String
      public let dayOfMonth: Int
      public let x: Double            // visual capsule minX
      public let width: Double        // visual capsule width
      public let hitMinX: Double      // contiguous hit interval [hitMinX, hitMaxX)
      public let hitMaxX: Double
      public let normalizedValue: Double
      public let alpha: Double
      public let isMissing: Bool
      public let isFuture: Bool
      public let isToday: Bool
      public let isPeak: Bool
  }
  ```
- 提供纯函数 `PilaBarcodeLayout.build(slots:availableWidth:)` 与 `PilaBarcodeLayout.hitTest(x:bars:)`:
  - 保证所有槽按日历顺序全量保留（缺失日与零值/未来日严格区分，稀疏月 1 日与 31 日绝不塌缩成相邻柱）；
  - 保证 `hitMinX / hitMaxX` 覆盖整条轨道且与视觉柱心严格对齐，点击缝隙平滑吸附至最近有效日柱；
  - 保证全零、全等、单峰、28/29/30/31 天均满足 `last.x + last.width <= availableWidth` 且无 `NaN`。

### 4.4 Halftone 场：连续空间场 vs 离散日历场分离（修补 P0 #3, #7, #9）
1. **Year 离散 Halftone 场（`PilaYearHalftoneField`）**：
   - 直接调用 `TimeLogic.yearGridStartMonday(year:)` 与 `TimeLogic.gridPosition(dayKey:startMonday:)`，动态产出 **`53` 或 `54` 列 × `7` 行**（精确覆盖 2026 年 53 列、2012 年 54 列，年外补位格标记 `isInYear = false` 不渲染、不命中）；
   - 峰值路径 `peakPathDayKeys: [String]` 严格绑定真实 `dayKey`，悬停/点击通过 `(col, row) → dayKey` 零漂移映射。
2. **Live 连续 Path 布局（`PilaLivePathLayout`）**：
   - 完整页面只读输入结构体 `PilaLivePathInput`（绝不仅传裸 `LiveProjection`）：
     ```swift
     public struct PilaLivePathInput: Equatable, Sendable {
         public let projection: LiveProjection
         public let selectedRowKey: LiveRowKey?
         public let expandedParentKeys: Set<SessionKey>
         public let liveTPS: LiveTPSSnapshot
     }

     public enum PilaLiveNodeIdentity: Equatable, Hashable, Sendable {
         case root(sessionKey: SessionKey)
         case delegation(delegationKey: DelegationKey, parentSessionKey: SessionKey, childSessionKey: SessionKey?)
     }

     public struct PilaLivePathNode: Equatable, Hashable, Sendable {
         public let rowKey: LiveRowKey
         public let identity: PilaLiveNodeIdentity
         public let title: String
         public let statusTone: PilaLiveStatusTone
         public let xNorm: Double       // clamped in [0.12, 0.88]
         public let yNorm: Double       // clamped in [0.14, 0.86]
         public let isPrimaryAccent: Bool // at most ONE node across the entire card
     }
     ```
   - 稳定确定性排序（Needs Attention → Running → Done → Idle，同级按 `rowKey` 确定性序）；
   - 右联最多展示 `5` 条可见索引；超出时输出 `overflowCount`（`+N MORE`），且当 `input.selectedRowKey` 落在第 6+ 位时，强制置换末位以保证选中项在 Path 卡内恒可见；
   - `identity` 显式允许 `childSessionKey == nil` 的合法委派（匹配 `Core_UIState.swift:382-387, 539-552`），点击路由无损回派 `onSelectRoot` / `onSelectDelegation`；
   - 左联全出血背景 Halftone 网格（满铺 `[0, 1] × [0, 1]`）由可见节点的高斯密度叠加生成，与节点交互边距完全解耦。

### 4.5 Contact Physics Metaball 双切弧解算器（`PilaMetaballGeometry` — 精确原画比例）
- 依据 `02_sending` 实测（圆心 `(362,713)/(438,682)`、间距 `82px`、半径 `22.5px`、白孔直径 `6px`）定义参数：`r1`、`r2`（近等径 `1.0 : 0.95`）、**圆心距 `distance = 3.65 × R`**、**半颈宽系数 `halfNeckRatio = 0.36`**、**内白孔半径系数 `holeRatio = 0.13`**；
- 返回两段外圆弧 + 两段平滑三次贝塞尔连接桥 + 两孔圆心，对重叠/过远边界安全降级，保证有限值输出。

### 4.6 分风格高度预算与 Plan 窗口无上限分桶（修补 P0 #5 & P1 #5）
- **`Core_QuotaState.swift` — `PlanSummaryBuilder.detailLayoutBucket`**：
  - `PilaPlanSourceCard` 默认展示最多 `PilaPlanConstants.maxCollapsedWindows = 6` 条窗口，超出时呈现折叠/展开控件（`+N MORE`），展开后以限高内滚动或完整行展示；
  - 对应 `detailLayoutBucket`：
    ```swift
    case .pila:
        dialRows = 0
        // Mirrors exact collapsed visible row count (0...6); overflow flag encoded in extrasMask bit 5
        // so 6 vs 8 vs 9 vs 21 windows never collide in PanelHeightMemory without unbounded height growth.
        vernierRows = min(PilaPlanConstants.maxCollapsedWindows, summary.activeWindows.count)
    ```
    并在 `extrasMask` bit 5 标记 `hasOverflowWindows = summary.activeWindows.count > PilaPlanConstants.maxCollapsedWindows`（同时支持展开态传入 `isOverflowExpanded` 切独立桶），彻底解决 8 / 9 / 21 窗口（`MultiSourceStateTests.swift:1174-1192`）高度桶碰撞问题。
- **`Core_UIState.swift` — 分风格 Live 高度估算参数**：
  - 保留 `.instrument` 与 `.classic` 原有 `30pt` filterStrip 预算与 `42pt` 父行估算**零变动**；
  - 为 `.pila` 新增独立高度配置结构体 `LiveLayoutHeightMetrics.forVisualMode(.pila)`：
    - `filterStripPt = 34.0`、`topDeckPt = 172.0`（对应 `396 × 172pt` 左右双联 Path 卡，忠实接近原画 `762:348` 比例）；
    - 父行预估 `68.0pt`（兼容 38pt 8 十字阵 + 上下 `12pt` 内距 + `8pt` 卡片槽距），子接力行 `46.0pt`，确保 `PanelHeightState` 在小屏、横幅、展开子任务与切换风格时无截断、无跳变。

---

## 5. 共享业务外壳、不退回状态与 120Hz 动效生命周期

### 5.1 按完整页面容器冻结只读输入与回调（解决 P0 #3, #4, #6）

Phase 0 在进入并行开发前，**按完整页面容器**冻结只读输入 DTO 与回调签名（且仅做最小 `private → internal` 声明开放，零行为变更）：
1. **Cost / Tokens**（`Views_Cards.swift`）：共享 `UsageSourceSplitSummary`（`:436-472` 缺源门槛）、`selectedPeriodScope` 绑定（确保 Tokens 与 Cost 一致支持当前月 `TODAY/WEEK/MONTH` 与历史月锁定 `MONTH`）、模型聚合函数（`Views_InstrumentCost.swift:410-416` + `Core_Instruments.swift:416-423`）、全部 5 个 Workspace 列表与 Git 核验边界（`:1273-1301`）；`Views_InstrumentCost.swift:1573-1599` 抽屉接线统一归 Phase 2。
2. **Time**（`Views_Time.swift`）：在 Phase 0 将 `:390-419` 的周投影构建函数及其返回行类型同时提为 `internal`，使 Track B 可直接调用零复制；保留 `:200, 217-239` 加载/失效/重试外壳并统一路由至 Pila 状态/骨架卡。
3. **Live & Replay**（`Views_Session.swift` & `Views_SessionReplay.swift`）：
   - Phase 0 在 `Views_Session.swift` 冻结 `PilaLiveDeckInput`（打包 `PilaLivePathInput` + 过滤/跳转/展开/复制/回放回调）；
   - 空态（`Views_Session.swift:491-508`）按风格跳过通栏十字线与 `Plate IV` 落款；
   - `Views_SessionReplay.swift`（`:270-297, 345-372`）纳入 Phase 2 集成，提供 Pila 卡片外壳与时间轴样式。
4. **Plan**（`Views_Plan.swift`）：
   - **Pila 分派提前至 `sourceSection` 顶层**（取得共享时钟 `now`、`phase`、`summary` 后立即分派至 `PilaPlanSourceCard`，不再藏在 `:265 / :378 / :478` 的 `.ready` 内部）；
   - Phase 0 冻结 `PilaPlanSourceInput`（打包 `source`, `now`, `phase`, `summary`, `isAlternateCoolCard`, `actions`），使 `PilaPlanSourceCard` 完整接管 AGY / Codex / Claude Code 的所有相态（`.ready`、`.unobserved`、`.loading`、`.failed`、`.noAccount`、`.staleExpired`、429 冷却、离线与 Codex 隐私披露），彻底消灭旧源标题与分支绕过。
5. **全状态组件**（`Views_Common.swift`）：
   - 同时为 `TelemetryStateBox`（`:1232-1255, 1283-1296`）和 **`TelemetrySkeleton`**（`:1219-1245`）新增 Pila 形态分支，使 Cost / Tokens / Time / Live / Plan 的空态、骨架加载态与失败态 100% 统一。

### 5.2 120Hz GPU 动效生命周期（修补 P1 #8）
- `PilaGlowDot` 呼吸动画**直接复用 `Core_UIState.TelemetryAnimationGate`（`:1430-1433`）与 `AgentGlyphMotionView`（`:88-89, 190-211, 270-277`）的 `NSViewRepresentable + CALayer` 生命周期**：
  - 响应 `viewWillMove(toWindow:)`、`viewDidMoveToWindow()`、`viewDidHide()`、`viewDidUnhide()`、`telemetryPanelVisible`、`telemetryReduceMotion`、`accessibilityReduceMotion` 与 `telemetryStaticRender`；
  - 任何不可见/减动效/静态渲染状态下立即 `removeAllAnimations()`，保证后台 0% GPU/CPU 唤醒；
  - 静态点阵/Halftone/Barcode 图层缓存于 `TelemetryArtworkCache`（Bounded LRU），悬停高亮为独立薄覆层，确保 ProMotion 120Hz 扫过零掉帧。

---

## 6. 并行实施 DAG 规划（含可独立编译的 Phase 0 门禁）

为防止 `Tests/test_model_parity.py`（精确校验 `Package.swift` 文件集）与本地化键在并行期间报错，调整 DAG 权属如下：

```mermaid
flowchart LR
    P0["Phase 0: Core Contracts, EffectivePresentation, Theme, Primitives, Shared DTOs & Compile Skeletons"]
    TA["Track A: Cost & Tokens (Views_PilaCost / Tokens + DrillDown Pila branch)"]
    TB["Track B: Time Halftone (Views_PilaTime)"]
    TC["Track C: Live Path & Sending (Views_PilaSession)"]
    TD["Track D: Plan Credentials (Views_PilaPlan)"]
    INT["Phase 2: Chrome, Menus, AppDelegate, Notch, Specimen, Replay, Mockups & Full QA"]

    P0 --> TA
    P0 --> TB
    P0 --> TC
    P0 --> TD
    TA --> INT
    TB --> INT
    TC --> INT
    TD --> INT
```

| 阶段 / Track | Allowed Files（严格互不重叠，每阶段独立可编译、全绿） | 交付契约 |
|---|---|---|
| **Phase 0**（基座，串行） | `Core_Telemetry.swift`, `Core_QuotaState.swift`, `Core_UIState.swift`, `Core_PilaPrimitives.swift`, `Theme.swift`, `Models.swift`, `Localization.swift`, `Views_PilaPrimitives.swift`, `Package.swift`, **共享接口与 `internal` 开放声明**（`Views_Time.swift` `:390-419`、共享输入 DTO 文件 `Sources/Views_PilaContracts.swift` 纳入 `Package.swift` `exclude:`）, **5 个可编译骨架** `Views_Pila{Cost,Tokens,Time,Session,Plan}.swift`, `Tests/KeelCoreTests/{PilaPrimitivesTests,InstrumentTests,MultiSourceStateTests,TelemetryTests,UIStateTests}.swift` | 冻结 `EffectiveVisualPresentation`、主题锁定规则、`PilaSurfaceTokens` & `alertPillStyle`、`Core_PilaPrimitives`、4 语全部新增键、按页面冻结的 `Views_PilaContracts.swift` 与 `Views_Time.swift` 共享周投影类型、5 个编译骨架与全套 Core 单测；Phase 0 结束即绿灯通过 `swift test` + `test_model_parity.py` + `build.sh` |
| **Track A**（并行 `--worktree`） | `Sources/Views_PilaCost.swift`, `Sources/Views_PilaTokens.swift` | 实现 Cost 双联账本票（含 5 行 Workspace、多源守恒、日 Barcode 与独立 `PilaDrillDownCard` 组件）与 Tokens 协议流卡（含周期切段与独立模型聚合）；不碰 `Views_InstrumentCost.swift` |
| **Track B**（并行 `--worktree`） | `Sources/Views_PilaTime.swift` | 直接调用 Phase 0 开放的周投影类型与 `Core_PilaPrimitives`，实现 Week 7×24 / Month / Year 动态 53–54 列 Halftone 场 + 峰值 Path + 节律明细 |
| **Track C**（并行 `--worktree`） | `Sources/Views_PilaSession.swift` | 消费 `PilaLiveDeckInput` / `PilaLivePathInput`，实现左右双联全出血 Path 态势卡 + `Sending` 8 十字灯阵卡 + `Metaball` 接力桥（`3.65R` / `0.13R`） |
| **Track D**（并行 `--worktree`） | `Sources/Views_PilaPlan.swift` | 消费 `PilaPlanSourceInput`，实现接管全相态（`.ready` / `.unobserved` / `.loading` / `.failed` / `.noAccount` / 429 / 隐私披露）的 Pila Plan 凭证卡（斜线进度 + `5×7` 点阵印章 + 超过 6 窗口折叠展开） |
| **Phase 2**（集成与验收） | `UsageStore.swift`, `Views.swift`, `Views_Common.swift`, `Views_Cards.swift`, `Views_InstrumentCost.swift`, `Views_Time.swift`（路由接线）, `Views_Session.swift`, `Views_SessionReplay.swift`, `Views_Plan.swift`（`sourceSection` 顶层路由）, `Views_Menus.swift`, `AppDelegate.swift`, `NotchView.swift`, `SpecimenExporter.swift`, `Views_Specimen.swift`, `docs/render_mockups.swift`, `Tests/Fixtures/AgentSourceStyleTests.swift`, `Tests/test_agent_source_style.py` | 接入双菜单与 `UsageStore` 主题锁、MenuBar/Notch/Specimen 全链路同步（含 `usesArchivalGrain` 与 `PILA` 落款）、Pila Chrome/TabBar/StateBox/Skeleton/DrillDown/Replay/Plan 顶层分派、共享生产 Chrome 的 mockup 渲染与全量验证 |

---

## 7. 确定性验证与回归测试矩阵（修补 P1 #8）

1. **Core 单元测试（`swift test`）**：
   - `InstrumentTests` & `TelemetryTests`：验证 3 态闭环、`EffectiveVisualPresentation` 从 7 套任意 preset 切入 Pila 产出完全一致的 `effectivePreset` 与能力标、`TelemetryThemePreset.allCases.count == 7` 不变；
   - `MultiSourceStateTests`：验证 `PlanSummaryBuilder.detailLayoutBucket(..., visualMode: .pila)` 覆盖 `0 / 6 / 8 / 9 / 21` 窗口、overflow 标记与全部非 ready 相态；
   - `UIStateTests`：验证 Pila 分风格高度预算不改变 Classic/Instrument 原有 `30pt` 预算，且在多父行/展开子任务/横幅下正确收敛；
   - `PilaPrimitivesTests`：
     - `PilaBridgeTicketGeometry`：验证横/竖双缝两段点列零点落入中央实纸桥、零点越界，且单侧覆盖率落在 `[0.65, 0.78]`；
     - `PilaDotGlyphCatalog` & `PilaDotStampFont`：验证 `cube` 占满 9 行、`0` 含中心点；
     - `PilaBarcodeLayout`：验证 28/29/30/31 天、稀疏月（仅 1 日 & 31 日）、全零、全等值、未来日、今日标记、宽度守恒、点击缝隙命中稳定与模型聚焦后日期不变；
     - `PilaYearHalftoneField`：验证 2026（53 列）、2012（54 列）零漏日、年外空格不可命中、峰值路径与 `dayKey` 绑定一致；
     - `PilaLivePathLayout`：验证同 workspace 双会话、跨源同 rawId、无 `childSessionKey` 合法委派、父过滤子穿透、6+ 会话切换选中保底可见、全卡最多 1 颗主灯；
     - `PilaMetaballGeometry`：验证默认 `3.65R` 圆心距、`0.36R` 半颈宽、`0.13R` 白孔比例及极近/极远安全边界无 `NaN`。
2. **主题与样式矩阵测试（`Tests/Fixtures/AgentSourceStyleTests.swift` + `Tests/test_agent_source_style.py`）**：
   - 保留既有 7 套 Studio Preset × Light/Dark/Notch 校验；
   - 新增 Pila 矩阵校验：**从 7 套任意 `persistedPreset` 构造 `AGYTheme(..., visualMode: .pila, ...)` 产出逐字节相同色值、相同 `CacheKey`、与 Classic/Instrument 异键**；并校验所有可读文字色与 Notch 告警徽标的 sRGB 对比度 ≥ 4.5:1。
3. **主题锁与交互防绕过测试**：
   - 验证 Pila 模式下 `setThemePreset`、`cycleThemePreset`、Popover 菜单、MenuBar 右键菜单与 `⌘T` 均不改写 `themePreset` 且切回后恢复原值。
4. **真实 Chrome 视觉回归（`docs/render_mockups.swift`）**：
   - 重构 `render_mockups.swift` 共享生产 Chrome 逻辑（不再硬编码噪点与 `⌘T`），新增 `--pila <dir>`、`--dark-pila <dir>` 与 `--notch-pila <dir>`（独立覆盖纯黑物理 Notch，含耳宽 `60 / 95 / 96 / 112pt`）；
   - 覆盖 7 个主画面 + 空态/加载/失败态 + Cost Drill-down 抽屉 + Black Box Replay + Plan 429/未观测态；人工对照 6 张原画参考帧执行 [PILA_DESIGN_SYSTEM.md](./PILA_DESIGN_SYSTEM.md) 第 8 节 8 条红线走查。
5. **120Hz 动效与停帧实测（不以静态 PNG 冒充动效验证）**：
   - 独立验证 `PilaGlowDot` 在面板关闭、窗口隐藏、窗口重挂、`reduceMotion` 开启与 ProMotion 120Hz 悬停扫过时的 `CALayer` 动画挂载/卸载状态（后台动画数必须为 `0`）。
6. **全量构建与安全门禁**：
   - `bash scripts/check.sh --build` 全绿（Universal `arm64 + x86_64`、零 `.py` 打入 `Keel.app`、严格 codesign 验签通过）。
