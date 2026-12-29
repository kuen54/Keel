# Keel · Pila v3.6 → v4.0 code map (read-only investigation)

Repo `/Users/lijiakun/Developer/Keel` @ `62e057d` (tag v1.2.1). All paths are relative to the repo. "L" means line.

## 0. Hard build/test constraints that drive the split

| Constraint | Evidence | Consequence for parallel work |
|---|---|---|
| Every `Sources/*.swift` must be listed in `Package.swift`: `Core_*` under `sources:` and everything else under `exclude:` | `Tests/test_model_parity.py:146-157`, `AGENTS.md:25-27` | **Any new file means editing Package.swift.** Only Phase 0 should touch `Package.swift`, so Phase 0 must create every new Phase-1 file, even as an empty stub. |
| `Core_*.swift` may only use Foundation, must use `Double` (not `CGFloat`), and must not do I/O | `test_model_parity.py:159-182`, AGENTS.md "Core Purity" | New `Core_Pila*.swift` split files must follow these rules. |
| Localization keys come from **one** literal, `let i18n: [AppLanguage:[String:String]] = [` in `Localization.swift`. Each `loc("key")` in `Sources/*.swift` must resolve in it. All 4 locales need the same key set and format specifiers. | `Localization.swift:25-30`; `test_model_parity.py:184-255` (marker at L186, scan at L249-255) | `Localization.swift` would be a merge hotspot. Phase 0 should add per-track tables and a lookup chain (see §2). |
| The AppKit fixture compiles `Core_*.swift + Theme.swift + AGYLogo + AgentSourceGlyph + KeelLogo + AgentGlyphMotionView + Tests/Fixtures/AgentSourceStyleTests.swift` on their own | `Tests/test_agent_source_style.py:21-26` | `Theme.swift` must not reference anything defined in `Views_*.swift`. Palette changes break the fixture contrast checks (§3). |
| The app is built with `swiftc Sources/*.swift` (one module, no SwiftPM) | `build.sh:34-51` | Moving types between files needs no import changes. `private`/`fileprivate` helpers that are used by moved code must become internal. |
| The render harness is not compiled by CI or tests | `docs/render_mockups.swift:1-7` (manual `swiftc ... -warnings-as-errors`) | Splitting it is safe. Only the compile-command comment changes. |

## 1. Pila file graph

### 1a. Pila-native files: what they define and who uses it

Counts come from a whole-word grep over `Sources/`, `docs/render_mockups.swift` and `Tests/`. Generic method names are omitted.

**`Views_PilaContracts.swift` (240 L)**: page-boundary contracts. It is shared, and it is the main coupling point.

| Symbol (L) | Users outside this file |
|---|---|
| `PilaUsageActions` 6 | Views_Cards, Views_InstrumentCost:1592, Views_PilaCost |
| `PilaUsageInput` 13, `PilaCostInput`/`PilaTokensInput` 35-36 | Views_PilaCost, Views_PilaTokens (only from dead `PilaCostView`/`PilaTokensView`, see 1c) |
| `PilaDrillDownInput` 38 | Views_InstrumentCost:1590, Views_PilaCost |
| `PilaTimeActions` 45, `PilaTimeInput` 53 | Views_Time, Views_PilaTime |
| `PilaLiveDeckActions` 66, `PilaLiveDeckInput` 84 | Views_Session (actions); Views_PilaSession (input, dead path) |
| `PilaPlanSourceActions` 97 | Views_PilaPlan, Views_Plan |
| `PilaRenderContext` 107 | Cards, PilaCost, PilaPlan, PilaSession, PilaTime, Plan, Session, Time (8 files, every track) |
| `PilaUsageRenderSnapshot` 116 | Views_Cards, Views_PilaCost, Views_PilaTokens |
| `PilaTimeRenderSnapshot` 135 | Views_PilaTime, Views_Time |
| `PilaLiveRenderSnapshot` 151 | Views_PilaSession, Views_Session |
| `PilaPlanSourceRenderSnapshot` 172 | Views_PilaPlan, Views_Plan |
| `PilaUsageRouter` 184 / `PilaTimeRouter` 196 / `PilaLiveRouter` 206 / `PilaPlanSourceRouter` 211 | Cards+PilaCost+PilaTokens / PilaTime+Time / PilaSession+Session / PilaPlan+Plan |
| `PilaLiveTPSChannel` 216 | Views_PilaPrimitives, Views_PilaSession, Views_Session |

**`Views_PilaPrimitives.swift` (1752 L)**: SwiftUI primitives. Shared, and a hotspot.

| Symbol (L) | Users | Owner if split |
|---|---|---|
| `PilaCardTone` 7, `PilaCard` 19 | Cost, Plan, Session, Time, Tokens, SessionReplay | shared |
| `PilaBridgeTicketShape` 33, `PilaSplitTicketCard` 72 | Cost, Plan, Session, Time | shared |
| `PilaMotionGate` 148, `PilaMotion` 903 | Views, Views_Common, Cost, Time | shared |
| `PilaGlowDot` 161 / `PilaGlowDotNSView` 208 (occlusion-gated pulse, see §4g) | Cost, SessionReplay | shared |
| `PilaDotMatrixGlyph` 351 | Plan | shared |
| `PilaOvalBadge` 451 | Views, Cost, Plan, Session, Time, Tokens, SessionReplay, render_mockups | shared |
| `PilaStateCard` 475, `PilaSkeletonCard` 513 | Views_Common, Session, Time, Views_Session, SessionReplay, SpecimenExporter | shared |
| `PilaSegmentedTrack` 913 | PilaSession, PilaTime, Views_Session | shared |
| `PilaChartHoverChannel` 973 | Cost, Time, Tokens | shared |
| `PilaDotRingDialView` 1002 (+`PilaArtworkKey` 985, `pilaCapsule` 993) | Plan only | **B** |
| `PilaCeramicDotBandView` 1148 | Plan only | **B** |
| `PilaDayTimelineView` 1708 | none (dead) | B |
| `PilaCalendarField` 657, `PilaHalftoneFieldView` 724 | none (dead) | B |
| `PilaPillBarcodeView` 541, `PilaLedgerBarcode` 637 | none (dead) | B |
| `PilaProportionalDotScale` 1114 | Cost only | **A** |
| `PilaTokenMatrixHoverTarget` 1449, `PilaTokenMatrixView` 1489 (dead), `PilaMatrixMetrics` 1455 | Tokens | **A** |
| `PilaDailyColumnChartView` 1270 (dead), `PilaCompactArcRowView` 1201 (dead) | none | A |
| `PilaWaitPaperChip` 1187 | PilaSession only | **C** |
| `PilaThroughputBarsView` 1641, `PilaLiveThroughputStrip` 1676 (both dead) | none | C |

**`Core_PilaPrimitives.swift` (1900 L, in KeelCore)**: pure layouts, all tested. Shared, and a hotspot.

| Range | Symbols | Users | Owner if split |
|---|---|---|---|
| 1-183 | `PilaPoint2D`, `PilaSeamAxis`, `PilaBridgeTicketMetrics/Geometry`, `PilaDotGlyphKind/Catalog`, `PilaGridCoord`, `PilaDotStampFont` | PilaPrimitives, Plan, Time, tests | shared |
| 184-258 | `PilaCalendarBarInput`, `PilaBarcodeBar/Layout` | Cost; barcode only from dead views + tests | A |
| 259-347 | `TimeInteractionScope`, `PilaTimeScope`, `PilaTimeInspection`, `PilaTimeSelection` | Views_Time, PilaTime, Contracts, render_mockups | B |
| 349-413 | `PilaYearHalftoneCell/Field` | PilaTime, dead HalftoneFieldView | B |
| 414-660 | `PilaLiveStatusTone`, `PilaLivePathInput`/`delegationDisplay`, `PilaLivePath*`, `PilaMetaball*` | Core_Sessions, Contracts, PilaSession, Views_Session | C |
| 661-705 | `PilaGeometryDigest`, `Point2D`/`ActiveInterval: Hashable` | Cost, PilaPrimitives | shared |
| 706-928 | `PilaDotNumeral*`, `PilaRingDot`, `PilaPlanPresentationRisk`, `PilaPlanFocus`, `PilaDotRingDialLayout` (used by Theme.swift:174) | Plan, PilaPrimitives, Theme, render_mockups | B |
| 929-1302 | `PilaDailyPoint`, `PilaTodayEndpointTransitionKey`, `PilaDailyColumn*`, `PilaBilateralAperture*`, `PilaTokenMatrix*` | Cost, Tokens, Time (DailyColumn ×7), PilaPrimitives | A (note: Views_PilaTime uses `PilaDailyColumn`/`Layout`, so B reads A's types) |
| 1304-1648 | `PilaLiveMist*` (used by **NotchView:114**), `PilaThroughputBar*`, `PilaTopology*`, `PilaLiveOverviewLayout` (dead), `PilaReplayPhaseRulerLayout` | PilaSession, NotchView, SessionReplay, Contracts | C (NotchView, owned by D, reads it) |
| 1649-1900 | `PilaTimeNowMarkerLayout` (also used by Core_UIState:1868), `PilaDayTimeline*`, `PilaTime{Week,Month,Year}GridLayout` | PilaTime, Views_Time, Contracts | B |

**Page files** (each is used only by its shell, so they are clean per-track files):

| File (L) | Public entry used by others | Used by |
|---|---|---|
| `Views_PilaCost.swift` (1493) | `PilaCostRenderedView` 85 | Views_Cards:330 |
|  | `PilaUsageBridge` 14, `PilaUsageFocus` 157, `PilaModelFocusObserver` 184, `PilaUsagePage` 203, `PilaUsageHero` 260, `PilaDailySeries` 423, `PilaUsageDay`/`PilaUsageCalendar` 488/503, `PilaHistoryLayer` 518, `PilaDailyPlot` 592, `PilaDayInk` 905 | Views_PilaTokens |
|  | `PilaDrillDownCard` 1341 | Views_InstrumentCost:1590, Views_PilaTokens |
| `Views_PilaTokens.swift` (590) | `PilaTokensRenderedView` 12 | Views_Cards:332, Views_PilaCost |
| `Views_PilaTime.swift` (1269) | `PilaTimeRenderedView` 85 | Views_Time:192 |
| `Views_PilaPlan.swift` (907) | `PilaPlanDeckView` 21 | **Views.swift:434, 618**, render_mockups:750 |
|  | `PilaPlanSourceRenderedView` 72 | Views_Plan:193 |
| `Views_PilaSession.swift` (1082) | `PilaLiveRenderedView` 104 | Views_Session:813 |
|  | `PilaSessionView` 21, `PilaLiveDeckView` 29 | dead |

### 1b. Shared shell / non-Pila files that contain Pila code

| File | Pila code (L) | Uses | Track |
|---|---|---|---|
| `Views.swift` (1103) | `TelemetryStepper.compactDate` 11-13; `PilaChromeTabBar` 55-110; `pilaContentBudget` 147-158, 319-334, 394-404; tab bar 426-427; plan deck 432-434, 617-618; header/ears 641-745; footer 786-809; update rows 1000-1100; `PopoverKeyboardShortcutMonitor` 816-913 | PilaMotionGate/Motion, PilaOvalBadge, PilaLiveGeometry, PilaPlanDeckView, theme.pila | D |
| `Views_Common.swift` (1764) | `PilaRouteHost` 132 (used by Views_Session:553, Views_Time:189); glyph busy gating 200-299; `pila.glowBlue` 442; skeleton/state dispatch 1286-1359; `PilaTabStrip` 1626-1736; **typography `Font.mono`/`monoText` 11-20** | PilaSkeletonCard, PilaStateCard, PilaMotion | D |
| `Views_Menus.swift` | `themeLockedByPilaNote` 25 | none | D |
| `NotchView.swift` (683) | `PilaNotchCeramicWave` 109-133; compact wings 145-310; panel hairline 390-400 | **PilaLiveHalftoneMistLayout (C), `liveTPS.pilaPresentation` (C)**, PilaSurfaceTokens | D |
| `NotchController.swift` | no Pila symbols; Esc at 270; pointer gating from the energy commit 535-548 | none | D |
| `Theme.swift` (655) | `PilaSurfaceTokens` 42-190 (paper/matte/notch); `AGYTheme.pila` 225, 314-336; alert pills 366-370; heatmap 609 | PilaDotRingDialLayout (B core) at 174 | Phase 0, then D |
| `Views_Session.swift` (2731) | contextKeys 195/233; `handlePreviewReveal` 495; Pila deck branch 531-554; `pilaReplayHeader` 727; `pilaDeck` 746-829; `PilaLiveLifetime` 1274; key monitor 1240-1270; `PilaDeckModeTrack` 2717 | Live contracts, PilaLiveGeometry, PilaStateCard, PilaSegmentedTrack | C |
| `Views_SessionReplay.swift` (3103) | `usesPila` gating 32-79, 465-468, 508, 630-646, 804; `pilaRulers` 177; Pila layouts 548-579, 688, 850-903, 1297-1430, 1586-1637 | PilaReplayPhaseRulerLayout, PilaCard, GlowDot, OvalBadge, StateCard, Skeleton, PilaReplayInspection | C |
| `Views_Cards.swift` (1209) | `PilaUsageRoutes` 78-92; route 109; `pilaTitle` 226-271; Pila branch 308-332 | Usage contracts, PilaCost/TokensRenderedView | A |
| `Views_Time.swift` (1640) | `pilaTimeScope` 16-20; `PilaTimeCache` 77-120; selection 129-169; `pilaContent` 254-312; `step`/`selectDay` 314-343; disclosure 345-354 | Time contracts, grids, PilaRouteHost | B |
| `Views_Plan.swift` (911) | `PilaPlanRoutes` 79-96 (duplicates `PilaPlanDeckRoutes` in Views_PilaPlan:3-19); Pila branch 113, 156, 182-193 | Plan contracts, PilaPlanSourceRenderedView | B |
| `Views_InstrumentCost.swift` | `PilaDrillDownCard` call 1589-1600 | A's drill-down | A |
| `Views_Specimen.swift` 381-752, `SpecimenExporter.swift` 464-571, `AppDelegate.swift` 707/750 (border) and 95 (Esc), `Models.swift` 190 | small Pila branches | PilaSkeletonCard | D |
| `GPUChartEngine.swift` | no Pila symbols. CG text font path (§4h); `cachedCGMonoFont` is also used by Views_PilaCost:951 | none | D |
| `Core_UIState.swift` (1915) | `LiveLayoutSignature.pilaListHeightPt/hasPilaTopology` 103-190; `LiveLayoutHeightMetrics` .pila 261-282; `PilaLiveGeometry` 284-316; `DelegationItem.pila*` 318-350; Pila list height 440-760; **`SessionKeyRouter` 1353-1376**; `PilaTapeOverlay` 1867 (**B**); `PilaReplayInspection` 1878; `PilaPreviewReveal` 1886. Non-Pila: `CostDrillDown*` 1678-1866 (**A**), `PanelHeight*` 1414-1511, `TabTransitionState` 1318, `TelemetryAnimationGate` 1573 (**D**) | | multi-track, needs a split |
| `Core_LiveTelemetry.swift` (1173) | `pilaBootDuration` 156; `pilaPresentation` 757; **`NotchCompactRightMode`/`NotchCompactWingPresentation`/`NotchLiveTelemetryWingResolver` 1094-1173 (D's notch priority)** | | C + D, needs a split |
| `Core_Sessions.swift` 4442-4584 | `PilaLiveAlert`, `PilaPreviewTarget`, `primaryPreview`, `pilaOrdinaryStatus` | | C |
| `Core_QuotaState.swift` 1489-1640, 2243-2266 | `PilaPlanDepletion`, `pilaPace`, `pilaDepletion`, `PilaPlanWindows`, `PilaPlanConstants`, plan layout signature | | B |
| `Core_Replay.swift` 181 | `PilaSparklineHistory` (used by Contracts `PilaLiveTPSChannel`) | | C |
| `Core_Telemetry.swift` 1022-1070 | `TelemetryVisualMode .pila`, `locksThemePreset`, `popoverCornerRadius 18`, colophon "PILA" | | D |
| `UsageStore.swift` (6494) | `hasPlanTabSurface` 504 (D); `togglePlanOverflow` 1316, `planPresentationSummary` 1331 (B); `dismissActiveDrillDownIfNeeded` 1734 (A, but called by D's Esc paths); `navigateMonth` 3868, `navigateTimeYear` 6264, `navigateTimeWeek` 6269 (B/D) | | **A, B and D all need it**, so it is a hotspot |
| `Localization.swift` (2187) | 180 Pila keys inside the single `i18n` literal | | hotspot for all tracks |
| `docs/render_mockups.swift` (1707) | `DemoPopover` 605-865 (a copy of the Views.swift chrome); `DemoNotch` 866-996; `renderPila` 1052-1290 with fixtures for every page | | hotspot for all tracks |

### 1c. Dead Pila code (whole-word count = definition only)

These are left over from the old `*Input` API; the live path is now `*RenderSnapshot` + router.

- Views: `PilaCostView`, `PilaTokensView`, `PilaTimeView`, `PilaSessionView` → `PilaLiveDeckView` (so `PilaUsageInput`, `PilaTimeInput` and `PilaLiveDeckInput` are only reachable from dead code).
- Primitives: `PilaCrosshairMatrix`, `PilaDotStampText`, `PilaSlashTrack`, `PilaPillBarcodeView`, `PilaLedgerBarcode`, `PilaHalftoneFieldView` (+`PilaCalendarField`), `PilaDailyColumnChartView`, `PilaTokenMatrixView`, `PilaLiveThroughputStrip` (+`PilaThroughputBarsView`), `PilaDayTimelineView`, `PilaCompactArcRowView` (count 2: the second hit is probably `PilaArcArtwork`; verify).
- Core with tests only: `PilaLiveOverviewLayout`, `PilaBarcodeLayout` (tests `yearBarcode`/`barcodes`), `PilaYearHalftoneField`.

Phase 0 can delete the dead views. That leaves less code to split; a compile confirms nothing else uses them.

### 1d. Couplings that would make two worktrees edit the same file

1. **Package.swift**: any new file needs an edit here.
2. **Localization.swift**: every track adds keys.
3. **Views_PilaContracts.swift**: A, B and C all change their snapshot/actions types here.
4. **Views_PilaPrimitives.swift** and **Core_PilaPrimitives.swift**: all tracks.
5. **Theme.swift**: all tracks need palette tokens. It is also pinned by the AppKit fixture.
6. **Core_UIState.swift**: C (LIVE deck/key router), A (`CostDrillDownMachine`), B (`PilaTapeOverlay`), D (`PanelHeight*`, `TabTransitionState`, `TelemetryAnimationGate`).
7. **Core_LiveTelemetry.swift**: C (TPS/pilaPresentation) and D (notch wing priority, 1094-1173).
8. **UsageStore.swift**: A (drill-down), B (time week/plan overflow), D (tab visibility, Esc).
9. **docs/render_mockups.swift**: every track's fixtures plus D's chrome copy.
10. **Test files**: `PilaPrimitivesTests`, `PilaV36PrimitivesTests`, `PilaV12ContractsTests` and `PilaV12TimeCostTokensTests` each mix A/B/C suites (§3). `UIStateTests` mixes C and D; `LiveTelemetryTests` mixes C and D (wing priority at 1627).
11. **Typography**: fonts are written inline as `.font(.system(size:…))` in every page (Cost 7, Primitives 16, Session 10, Plan 3, Time 3, Tokens 1). The mono helpers live in `Views_Common.swift:11-20` (D). A v4 font change in that helper would reach every track.
12. Cross-track reads (read-only, fine once contracts are frozen):
    - NotchView (D) reads `PilaLiveHalftoneMistLayout` and `pilaPresentation` (C).
    - Views_PilaTime (B) reads `PilaDailyColumn*` (A core).
    - Views.swift (D) instantiates `PilaPlanDeckView(store:)` (B).
    - D's Esc calls `dismissActiveDrillDownIfNeeded` (A).

## 2. Proposed Phase 0 and disjoint Phase-1 tracks

### Phase 0: shared contracts (one agent, sequential, behavior-neutral, must end green on `scripts/check.sh --build`)

| Step | Files | What |
|---|---|---|
| P0.1 | `Package.swift` | Add every new file below. New `Core_*` files go in `sources:`; the rest go in `exclude:`. **No Package.swift edits after Phase 0.** |
| P0.2 | `Core_PilaPrimitives.swift` → keep 1-183 and 661-705; create `Core_PilaUsage.swift` (184-258, 929-1302), `Core_PilaTime.swift` (259-413, 1649-1900, plus `PilaTapeOverlay` from Core_UIState:1863-1877), `Core_PilaPlan.swift` (706-928), `Core_PilaLive.swift` (414-660, 1304-1648) | Pure move. Watch the `private` helpers. |
| P0.3 | `Core_UIState.swift` → create `Core_CostDrillDown.swift` (1678-1866), `Core_PanelChrome.swift` (`TabTransitionState` 1316-1335, `PanelHeight*` 1414-1511, `TelemetryAnimationGate` 1573-1578) | Residual LIVE/deck/key router stays with C. The A/D moves are optional if the spec does not touch those reducers. |
| P0.4 | `Core_LiveTelemetry.swift` → create `Core_NotchWing.swift` (1094-1173) | So that D owns notch priority. |
| P0.5 | `Views_PilaPrimitives.swift` → create `Views_PilaUsagePrimitives.swift` (1114-1147, 1201-1269, 1270-1640), `Views_PilaTimePlanPrimitives.swift` (541-902, 985-1113, 1148-1186, 1708-1752), `Views_PilaLivePrimitives.swift` (1187-1200, 1641-1707). Or delete the dead ones (1c). | The shared remainder (1-540, 903-984) is **frozen** in Phase 1. |
| P0.6 | `Views_PilaContracts.swift` → keep `PilaRenderContext` only; create `Views_PilaContractsUsage.swift` (6-43, 116-133, 184-194), `Views_PilaContractsTimePlan.swift` (45-64, 97-101, 135-149, 172-180, 196-214), `Views_PilaContractsLive.swift` (66-95, 151-170, 206-209, 216-end) | The contract and its producer then live in the same track. |
| P0.7 | `Localization.swift` (Localizer L25-28) + new `Localization_PilaUsage.swift`, `Localization_PilaTimePlan.swift`, `Localization_PilaLive.swift`, `Localization_PilaShell.swift` (each `let i18nPilaX: [AppLanguage: [String: String]] = [.en: [:], .zhHans: [:], .zhHant: [:], .ja: [:]]`) + `Tests/test_model_parity.py` | Lookup chain: `for t in [i18n, i18nPilaUsage, …] { if let v = t[language]?[key] { return v } }`, then fall back to en. Test change: parse every `Sources/Localization*.swift` with the marker regex `let i18n\w*: \[AppLanguage: \[String: String\]\] = \[`, check per-file locale parity, check that no key appears in two tables, and resolve `loc("…")` against the union. Existing Pila keys stay in `Localization.swift` until integration cleanup. |
| P0.8 | `UsageStore.swift` + new `UsageStore_PilaUsage.swift`, `UsageStore_PilaTimePlan.swift`, `UsageStore_PilaShell.swift` (empty `extension UsageStore {}`) | Extensions cannot add stored `@Published` properties, so Phase 0 adds **all v4 stored state** (e.g. LIVE/TIME keyboard focus, week-stepper source of truth) and widens `private` members (e.g. `assign`) that the track extensions need. |
| P0.9 | `Theme.swift` (+ `Tests/Fixtures/AgentSourceStyleTests.swift`) | Land the final v4 `PilaSurfaceTokens` palette and a typography token set, e.g. `PilaType` (if it lives in Theme.swift it must avoid `Views_*` symbols). Update the fixture's canvas hexes and contrast pins (§3). In Phase 1 tracks only add **computed** `extension PilaSurfaceTokens` members in their own files. |
| P0.10 | `Tests/KeelCoreTests/Pila*Tests.swift` → `PilaSharedTests.swift`, `PilaUsageTests.swift`, `PilaTimePlanTests.swift`, `PilaLiveTests.swift`. Also move UIStateTests 403/567/806 → `PanelChromeTests.swift` and LiveTelemetryTests 1627 → `NotchWingTests.swift` | Test files need no Package.swift change: the target path is `Tests/KeelCoreTests`. |
| P0.11 | `docs/render_mockups.swift` → keep main/arg parsing/`render()`/`DemoPopover`/`DemoNotch`/shared builders (D); create `docs/render_pila_usage.swift`, `docs/render_pila_timeplan.swift`, `docs/render_pila_live.swift`, each with `func renderPila<Track>(capture: …)` called from `renderPila` | Update the header compile command to `docs/render_*.swift`. |
| P0.12 | `docs/STATE_MACHINES.md`, `AGENTS.md` | File-path updates only. Each track later records new machines in an integration pass, not in Phase 1. |

### Phase-1 tracks (no file appears in two tracks)

| Track | Allowed files (exclusive) | Approx LOC in scope |
|---|---|---|
| **A · COST+TOK** | Views_PilaCost.swift, Views_PilaTokens.swift, Views_PilaUsagePrimitives.swift, Views_PilaContractsUsage.swift, Core_PilaUsage.swift, Core_CostDrillDown.swift, Views_Cards.swift, Views_InstrumentCost.swift (Pila call site 1585-1600 only), UsageStore_PilaUsage.swift, Localization_PilaUsage.swift, docs/render_pila_usage.swift, Tests/KeelCoreTests/PilaUsageTests.swift, (if moved) CostDrillDown tests in UIStateTests → own file | ~3.1k (Cost 1493, Tokens 590, core ~450, primitives ~450, Cards ~260) |
| **B · TIME+PLAN** | Views_PilaTime.swift, Views_PilaPlan.swift, Views_Time.swift, Views_Plan.swift, Views_PilaTimePlanPrimitives.swift, Views_PilaContractsTimePlan.swift, Core_PilaTime.swift, Core_PilaPlan.swift, Core_QuotaState.swift, Core_TimeLogic.swift, UsageStore_PilaTimePlan.swift, Localization_PilaTimePlan.swift, docs/render_pila_timeplan.swift, Tests: PilaTimePlanTests.swift, MultiSourceStateTests.swift, QuotaStateTests.swift, TimeLogicTests.swift | ~3.7k, the heaviest (Time 1269, Plan 907, core ~650, Time/Plan shells ~380, primitives ~600 incl. dead). **Option:** split into B1 TIME / B2 PLAN with separate contract/primitive/loc files if a 5th worktree is allowed. |
| **C · LIVE+Black Box** | Views_PilaSession.swift, Views_Session.swift, Views_SessionReplay.swift, Views_PilaLivePrimitives.swift, Views_PilaContractsLive.swift, Core_PilaLive.swift, Core_Sessions.swift, Core_UIState.swift (residual), Core_LiveTelemetry.swift (residual), Core_Replay.swift, SessionStore.swift, SessionReplayService.swift, Localization_PilaLive.swift, docs/render_pila_live.swift, Tests: PilaLiveTests.swift, UIStateTests.swift, LiveTelemetryTests.swift, DelegationCollaborationTests.swift, ReplayTests.swift, SessionsTests.swift | ~3.1k (PilaSession 1082, core live ~640, Core_Sessions/UIState Pila ~650, Session/Replay Pila ~600) |
| **D · Shell/Popover/Notch/Nav/Keys/Menus** | Views.swift, Views_Common.swift, Views_Menus.swift, NotchView.swift, NotchController.swift, NotchFullscreen.swift, AppDelegate.swift, Theme.swift (computed additions only after P0.9), Models.swift, Views_Specimen.swift, SpecimenExporter.swift, GPUChartEngine.swift, Core_NotchState.swift, Core_NotchWing.swift, Core_Telemetry.swift, Core_PanelChrome.swift, **new** Core_PilaShell.swift (global key/nav reducer; reserve it in P0.1), UsageStore_PilaShell.swift, Localization_PilaShell.swift, docs/render_mockups.swift, Tests: TelemetryTests.swift, NotchStateTests.swift, NotchWingTests.swift, PanelChromeTests.swift, InstrumentTests.swift, Tests/Fixtures/AgentSourceStyleTests.swift, Tests/test_agent_source_style.py | ~2.5k (Views 1103, Notch 683+681 partial, Common ~300, Menus/Specimen/AppDelegate ~200, new keyboard core ~200) |

**Frozen in Phase 1 (nobody edits them):**

- Package.swift
- Localization.swift
- the residual Views_PilaPrimitives.swift and Core_PilaPrimitives.swift
- the residual Views_PilaContracts.swift
- UsageStore.swift
- test_model_parity.py
- docs/*.md

**Integration-phase items:**

- deleting obsolete v3.6 keys from Localization.swift
- STATE_MACHINES.md and AGENTS.md updates
- regenerating the `docs/*.png` screenshots

Cross-track interfaces to freeze in Phase 0:

- `PilaPlanDeckView(store:)` (D→B)
- `PilaCostRenderedView`/`PilaTokensRenderedView(snapshot:router:focusObservable:)` (A)
- `PilaTimeRenderedView(snapshot:router:)` (B)
- `PilaLiveRenderedView(snapshot:router:tpsChannel:…)` (C)
- `LiveTPSSnapshot.pilaPresentation` and `PilaLiveHalftoneMistLayout.build(snapshot:)`, which NotchView (D) reads from C
- `UsageStore.dismissActiveDrillDownIfNeeded()` (D→A)
- `PilaLiveGeometry.chromeHeight/listHeight` (Views.swift:333/395, D→C)

## 3. Tests pinning v3.6 Pila visuals

| Test (file:line) | Pins | Owner |
|---|---|---|
| `Tests/Fixtures/AgentSourceStyleTests.swift:134-206` `checkPilaPalettes` (run by `Tests/test_agent_source_style.py`) | All 7 presets collapse to `.monolith` under Pila. Canvas **0xFDFDFD light / 0x090A0C dark / 0x000000 notch** (L183-184). `inkMuted==readableMetaInk`, `signal*==signalText*`. **WCAG ≥4.5** for inkPrimary/Secondary/readableMeta on canvas+cardElevated, and for those plus signalText{Blue,Mint,Amber,Red} on cardWarm+cardCool (L178-198). Alert-pill fg/bg contrast (L199-202). Heatmap 5 levels. | Phase 0 (P0.9), then D |
| same file L362-366 | Glyph track 1.8s, **frame rate 24/30/30** (energy) | D |
| `PilaPrimitivesTests.swift` "Pila micrographics" | week inspection 7, weekPinScope 33, weekForwarding 54 (B); yearBarcode 81, barcodes 165, sparse 196 (A/B barcode); **ticket 99 (split-ticket dot bands/geometry)**, matrices 138 (glyph masks + stamp bounds) (shared/P0); years 217 (B); delegationDisplay 250, live 283, contact/metaball 346 (C) | split per P0.10 |
| `PilaPrimitivesTests.swift` "Pila v3 instruments" | openDial 378 (B); dailyColumns 419, matrix 473 (A); throughput 503, trackerIdleHistory 529, pilaLiveBudget 556, topology 573 (C); hourCellsAndBand 612, calendarGrids 638 (B) | split |
| `PilaV36PrimitivesTests.swift` | **ceramic dial**: opticalBounds/weights at diameters 118/128/134/144 L7, entirePercentRange 47, invalidNumeralInputs 59, endpointAndRamp 65 (**dial/numeral layout**) → B. **Bilateral aperture** 86-170 → A. **Chromatic halftone mist** 173-292 (shape, quietGuard, sampling capacity, chromatic frontier, gaussian) → C. Live/drawing boundaries 294-420: sameStepStreamingRefreshesMistAndNotch, hungStream, quietTail → C; exactTapeEdges 380, yearDots 396 → B; blades 406 → A. Plan presentation 422-583 → B. | split |
| `PilaV12ContractsTests.swift` | civil clock 5-62 (B), recorded phases 64-135 (C), daily readouts/endpoints 137-201 (A) | split |
| `PilaV12TimeCostTokensTests.swift` | time marker/DST 18-86 (B); cost/token scales 95, missing day 123, focused readouts 138 (A) | split |
| `PilaV12LiveTelemetryTests.swift` (679) | wait tracker, preview routing (`primaryPreview`), alert labels | C |
| `PilaV12ReplayRulerTests.swift` (114) | replay phase ruler | C |
| `UIStateTests.swift` 8, 61, 100, 128 | Pila list budgets, 114pt root, insets; **Path lights resume only when motion is allowed** | C |
| `UIStateTests.swift` 403, 567, 806 | PanelHeightState, **TelemetryAnimationGate 0Hz when hidden**, PanelHeightBudget 860pt | D (move to PanelChromeTests) |
| `TelemetryTests.swift:8` | Pila locks preset, corner radius **18**, colophon "PILA", notch forces dark | D |
| `InstrumentTests.swift:11-12` | ⌘I cycle instrument→pila→classic | D |
| `MultiSourceStateTests.swift` 1220, 1256, 1293 | Pila plan layout changes only on credible depletion; exhausted ranking; non-ready phases | B |
| `LiveTelemetryTests.swift` 700-820 (`pilaPresentation`, mist `isActive`); 357 (notch/menubar hysteresis); 1627 (**Notch wing priority total order**) | 700-820 and 357 → C; 1627 → D | |
| `MonitorStateTests.swift`, `ReplayTests.swift` (energy commit additions, see §4g) | proc cache / delegation dir cache / standalone replay probes | not touched by v4 UI (C if touched) |

## 4. Facts for the design spec

### (a) Notch geometry

**Collapsed wings.**

- `NotchGeometryState` defaults are `leftWingWidth: 39`, `rightWingWidth: 56` (`Core_NotchState.swift:204`).
- `compactWindowSize` (L229-233):
  - `halfSpan = nw/2 + max(L,R) + (hasActiveWing ? 96 : 48)`
  - `width = min(maxWidth, max(nw + 260, ceil(halfSpan*2)))`
  - `height = max(closedH + 24, 60)`
- Wing widths are measured live through `NotchWingWidthsKey` (`NotchView.swift:162,168`).
- **Left wing** (L150-162): padding 12 leading, 9 trailing; Keel glyph 19.5pt with dotSize 5.5; optional `mode.leftWorkspace` as mono 10pt semibold, `maxWidth: 108`. The workspace only appears for `.alert`/`.done` (`Core_LiveTelemetry.swift:1118-1123`).
- **Right block**: padding 10 leading, 14 trailing (L166-167).
- **Priority** `alert > streaming > thinking > done > fallbackValue` (`Core_LiveTelemetry.swift:1147-1170`):

| Mode | Pila rendering (`NotchView.swift`) |
|---|---|
| `.alert` | coral dot, source icon 12, label + " ↗" 9pt bold, padding h7 v3, `waitChipBg/Fg/Border` (L179-209) |
| `.streaming` | TPS 10.5pt with `minWidth: 44`; `PilaNotchCeramicWave` 32×12, 11 dots, newest = `opticalMint` r1.75, others r0.95 (L109-133); coral dot if any session is waiting (L212-224) |
| `.thinking` | 3 ceramic dots 3pt + "THINK ×n" 9.5pt (L230-249) |
| `.done` | mint paper-tape pill, h7 v3, "DONE · SURF ↗" (L251-290) |
| `.fallbackValue` | `CollapsedScopeBadgeView` + coral dot if attention + `menuBarValue` 11.5pt (L292-303) |

- Pila uses `liveTPS.pilaPresentation` for the notch (L147).

**Expanded ears** (`Views.swift:641-685`).

- `notchWidth = AGYTheme.panelWidth (420, Theme.swift:215) + 2*18 = 456`
- `earWidth = max(0, (456 − (camera + 12))*0.5 − 18)`; it is 160 when there is no camera or the notch is synthetic.
- `compactDate` (`TelemetryStepper.compactWidth = 70`) applies when the mode is Pila, `earWidth < 96`, and the tab is cost/tokens/time (L11-15). That is equivalent to camera > 216pt.
- The wordmark shows only when `earWidth ≥ 96` (L644, 670).
- Left ear: `NotchHeaderSources` scaled by `min(1, width/60)`.
- Right ear: the accessory is framed to `max(minimum, width)` and scaled by `min(1, width/minimum)` (L677-680).
- Header height is `max(28, closedNotch.h ?? 32)`.
- The render harness exercises ear widths via `capture("ear-\(width)")` (render_mockups ~L1232).

### (b) Keyboard routing

**`PopoverKeyboardShortcutMonitor`** (`Views.swift:816-913`): a local keyDown monitor that only acts when the panel is visible, there is no modal, the window is a `FloatingOverlayPanel`, and no text field is editing.

| Key | Action |
|---|---|
| Esc (keyCode 53, no modifiers) | `if !store.dismissActiveDrillDownIfNeeded() { onClose() }` (L863-866) |
| ⌥0-3 | reset/toggle sources (L867-878) |
| ⌘1-5 | `selectTab` over `canonicalTabOrder` `[.cost,.tokens,.time,.session,.subscription]`, or 4 tabs without a plan surface (L882-886, 903-906) |
| ⌘[ / ⌘] | `stepContext`: if time+year → `navigateTimeYear`; else if cost/tokens/time → `navigateMonth` (L887-888, 908-911). **Week range steps the MONTH, not the week.** |
| ⌘R | refresh |
| ⌘T | theme (no-op under Pila) |
| ⌘I | visual mode |
| ⌘E | specimen |

Arrows are not consumed here.

**Esc also has two panel-level paths, with the same semantics:**

- `AppDelegate.swift:93-96` (`MenuBarPanel.onCancelOperation`)
- `NotchController.swift:268-271`

`dismissActiveDrillDownIfNeeded` only collapses the cost/tokens drill-down (`UsageStore.swift:1734-1738`). Esc does **not** close the LIVE detail, TIME selection, or PLAN disclosure.

**Arrows: LIVE only, through a second local monitor.**

- The monitor is `Views_Session.swift:1241-1268`, and it is limited to the session tab and that window.
- It calls `SessionKeyRouter.route` (`Core_UIState.swift:1353-1376`). Modifiers must be empty apart from numericPad/function (`arrowKeyBenign`, L1345).

| Mode | Key | Action |
|---|---|---|
| live | ↓/↑ | `moveSelection ±1` |
| live | → | `expandSelection` |
| live | ← | `collapseSelection` |
| live | Return/Enter | `activateSelected`; yields to a focused action control (L1259-1263) |
| blackBox | Space | togglePlay |
| blackBox | ←/→ | step |

**Reducers** (`Core_UIState.swift`):

- `moveSelectionRow` 968-977
- `expandSelectionRow` 979-997:
  - delegation → `expandedDetailKey = dk`
  - `.more` → expand parent
  - root → expand hidden children
- `collapseSelectionRow` 999-1030:
  - close the detail, or jump to the parent, or collapse more
- `activateSelectedRow` 1033-1048: `.initialUnselected` falls back to row 0, `.selectionInvalidated` does nothing.

TIME, COST, TOKENS and PLAN have no arrow handling.

### (c) LIVE preview and detail

**`primaryPreview`** (`Core_Sessions.swift:4512-4575`).

Order of precedence:
1. `projection.attentionGroups.first` → root
2. `attentionPassthroughRows.first` → child
3. per workspace section, the first group with a running/stalled orphan, busy own state, or a running child, then the first running passthrough row
4. the first group or passthrough row overall
5. nil

- A root shows its own alert (`PilaLiveAlert.own`), or the orphan's alert, or redirects to its first urgent visible child, or shows "RUNNING", or "R{n} · status" of a running child, or DONE, or `liveTagFmt`.
- A child must pass a source/visibility/fingerprint guard (L4519-4525). Its route is `.reveal(fp,parent:)` when urgent, otherwise `.activate(fp)`. Its status is `"R{round} · tag"`.
- `PilaLiveAlert` cases are confirm, input, waiting(tool), stalled, error, with label copy at L4444-4489.

**Detail state is asymmetric:**

- **Delegation detail** lives in the pure reducer:
  - `SessionDeckState.expandedDetailKey` (`Core_UIState.swift:815`)
  - `.toggleDetail` (L1054-1062) also selects the row
  - `expandSelectionRow`/`collapseSelectionRow` change it
- **Root (orphan) detail** is view-local `@State expandedOrphanKey` (`Views_Session.swift:142`):
  - toggled at L285-291
  - cleared when a delegation detail opens (L359-360)
  - **it is not reachable by keyboard**
  - `PilaLiveDeckActions.onToggleDetail(DelegationKey)` vs `onToggleOrphanDetail(SessionKey)` (`Views_PilaContracts.swift:66-81`)

Height budget:

- `pilaDetailHeight` = `detailDrawerPt` +17 (model) +28 (copy) +28 (separate copy row when nav + copy > 4) (`Core_UIState.swift:337-349`)
- The list estimate adds the orphan or child detail (L698-720)

### (d) TIME navigation

**In-card toolbar** (`Views_PilaTime.swift:157-190`):

- `PilaSegmentedTrack` Week/Month/Year, width 176, tone warm.
- **Only in week range:** ‹ `weekRangeLabel` (minWidth 88) ›. The buttons are 26×26 circles calling `onDecrementRange`/`onIncrementRange`.

**Top-bar accessory** (`Views.swift:713-722`):

- cost/tokens → `monthStepper`
- time+year → year stepper (`navigateTimeYear`; can increment while `viewingTimeYear < currentCalendarYear`)
- time+week/month → `monthStepper` (L747-751; `canIncrement: !isCurrentMonth`)
- **In week range two steppers are visible: month in the top bar, week in the card.**

**Step handler** (`Views_Time.swift:314-322`):

- week → `pilaSelection.reset()` + `store.navigateTimeWeek(offset)`
- month → `navigateMonth`
- year → `navigateTimeYear`

**`navigateTimeWeek`** (`UsageStore.swift:6269-6283`) clamps inside `weeksOfMonth(viewingYear, viewingMonth)`, so it **does not cross month boundaries**.

**Enablement** (`Views_Time.swift:270-280`):

- week: `week?.canDecrement/canIncrement`
- month: `!isCurrentMonth`
- year: `> 1970` and `< currentYear`

**Year click on a month** (L301-311) navigates the month and sets range=.month. **Selecting a day** in month/year (L324-343) jumps to that week and sets range=.week.

**`PilaTimeRenderSnapshot`** (`Views_PilaContracts.swift:135-149`): `context`, `timeRange`, `viewingYear`, `viewingMonth`, `todayKey`, `timeData`, `weekChartData`, `weekGrid`, `monthGrid`, `yearSecondsByDay`, `yearGrid`, `selection: PilaTimeSelection?`, `canDecrementRange`, `canIncrementRange`, `isLoading`, `loadFailed`.

**Pane metrics** (`Views_PilaTime.swift:198-224`): axis 14, readout 28, band 34, spacing 12, footer 22, inset 14, weekRow 22, monthRow 27, yearRow 13.

### (e) PLAN per-source states and actions (`Views_PilaPlan.swift`)

- **Actions** (L3-19, duplicated in Views_Plan:79-96):

| Action | Calls |
|---|---|
| `onRetry` | `refreshQuota(for:force:true)` |
| `onToggleOverflow` | `togglePlanOverflow(for:)`, Pila + active only (`UsageStore.swift:1316-1319`) |
| `onToggleAuthDisclosure` | `isPlanAuthDisclosureExpanded.toggle()` (global flag, Codex only, L50) |

- The deck schedules `nextPlanBoundary` with a `.task` sleep and reconciles (L59-66). The focus winner comes from `PilaPlanFocus(readyOnly)` (L33-37).
- **Status** (L90-101): `.loading | .noAccount | .failed(error, retryAt) | ready → .unobserved` (no active and no expired windows) / `.staleExpired` (expired only) / `summary.status`.
- **State rows** (L176-190, 344-358):

| State | Glyph | Copy / behavior |
|---|---|---|
| noAccount | `.at` | `subNoToken`/`codexNoToken`/`claudeNoToken` + hint |
| rateLimited | `.hourglass` | amber; **retry countdown when `retryAt`**; retry is disabled while `retryAt != nil` |
| unauthorized | `.at` | red; per-source `*TokenExpired` |
| network | `.flag` | + hint |
| decode | `.flag` | |
| staleExpired | `.hourglass` | `codexStale` + retry when `canRefresh` |
| unobserved | `.signal` | |

- `canRefresh` is false while refreshing, or when the notice is a rate limit with `retryAt` or a stale rate limit (L329-336).
- **Header** (L196-240): icon 13; name 14.5pt semibold; tier `PilaOvalBadge`.
  - **Codex only:** "`LOG · age`", or "`FILE · age`" when `isSampleTimestampFallback`, refreshed every 60s; plus an "auth" capsule when the identity is non-empty. The disclosure shows `authPlanTier · accountEmail` (L103-110), and never during static render.
  - Others: `subOfflineCached` amber badge, or the account email.
  - A spinner shows when `isRefreshing`.
- **Ledger rows per source** (L592-630):

| Source | Rows |
|---|---|
| AGY | `.credits` (prompt/flow/flex credits) when `hasCredits`; `.extraEnabled` when `extra_usage.is_enabled` |
| Codex | `.codexCredits` (unlimited badge or metered amount); `.expired` when not staleExpired and there are expired windows; `.limits(reasons)` (rateLimit/spendControl/individual) |
| Claude | `.extraUsage` (used_credits/100 of monthly_limit/100, "SPENT" label per language, L740-770) |
| all | `.notice` (rateLimited(retryAt) or staleError) |

- Row heights: credits 23/28, extraUsage 33, expired/limits 30, notice 32, codexCredits/extraEnabled 22.
- **Layout** (L113-151, Metrics 154-162): header 34, auth 18, risk 28, dial row 146 per two primaries, band 34, bandWidth 186, overflow 26. A split ticket is used when there are secondary windows or a ledger; otherwise a single card with corner radius 13.

### (f) Tab visibility

- `hasPlanTabSurface = dataSources.enabledSources != [.antigravity] || hasOAuthToken` (`UsageStore.swift:504`).
- `visibleTabs` is all 5 tabs or `[.cost,.tokens,.time,.session]` (`Views.swift:375`); ⌘N mapping uses the same rule (L904).
- The Pila tab bar is `PilaChromeTabBar` (`Views.swift:55-110`, matchedGeometry "pilaTab"). There is a second, near-identical `PilaTabStrip` in `Views_Common.swift:1626-1736`, which is a consolidation candidate for D.

### (g) Energy constraints (commit `8e29d30`, 15 files, +1164/−139)

**Frame-rate caps.** Ambient CA animations go from 60-120 to `CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)` in:

- `AgentGlyphMotionView.swift:303` (glyphs 14-19.5pt)
- `Views_Common.swift:433` (`AnimatedRelayChevron`)
- `Views_PilaPrimitives.swift:318` (`PilaGlowDot` pulse)

This is pinned by `AgentSourceStyleTests.swift:364-365` (`rate.minimum == 24 && maximum == 30 && preferred == 30`).

**Other UI-relevant changes in the commit:**

- **Notch pointer gating**: `NotchController.swift:538-548` skips pointer dispatch while the pill is closed and the mouse is below all bands.
- **Background probes stop when the panel is hidden**: `StandaloneReplayProbeState` (Core_Replay), `setProbeVisibility`/`trimIdleMemory` (SessionStore), and the `ProcExecCacheEntry`/`DelegationDirectoryCache` scan caches (Core_MonitorState).
- New tests: `MonitorStateTests` (+310), `ReplayTests` (+136; e.g. "Closing the panel cancels queued and running checks").

**Occlusion stop** (it predates the commit and the commit keeps it): `PilaGlowDotNSView.updateAnimations` requires `window.isVisible && occlusionState.contains(.visible) && !isHiddenOrHasHiddenAncestor && !bounds.isEmpty`. It observes `didChangeOcclusionStateNotification` and stops on hide, removal or window move (`Views_PilaPrimitives.swift:266-321`).

**Rules v4 must keep:**

- `TelemetryAnimationGate` gives 0Hz when the panel is hidden, motion is reduced, rendering is static, or the view is inactive (`UIStateTests.swift:567`).
- Path lights resume only when motion is allowed (`UIStateTests.swift:128`).
- Glyph busy animation is disabled under Pila (`Views_Common.swift:200-201, 282, 299`: "Pila reserves continuous motion for the page").

**Existing tickers:**

- `TimelineView(.periodic … 60s)` for the TIME now-marker (`Views_PilaTime.swift:454`) and the Plan clock (`Views_PilaPlan.swift:858`).
- Non-Pila 12fps `TimelineView(.animation(minimumInterval: 1/12))` (`Views_Common.swift:1255, 1297`).
- **The only display link above 30Hz is GPUChartEngine `CADisplayLink` 80-120Hz** (`GPUChartEngine.swift:959`), used by the instrument charts.

### (h) Fonts in CG-drawn text

- `CachedCGTextLineStore` (`GPUChartEngine.swift:135-180`) is an LRU of 512 entries, keyed by text, size, weight, tracking and tabular. It always resolves fonts through `cachedCGMonoFont`.
- `CGMonoFontCache.font` (L414-459):
  - `NSFont.monospacedSystemFont(ofSize:weight:)` (SF Mono)
  - when tabular, adds the `kNumberSpacingType/kMonospacedNumbersSelector` feature
  - caps the cache at 64
  - falls back to size 10 when the size is invalid
- There is **no family parameter**, so a new v4 face needs changes here.
- Pila CG text use: `Views_PilaCost.swift:951` (day numerals 8pt).
- SwiftUI mono text goes through `Font.mono` (`Font.system(design: .monospaced)`, optional `monospacedDigit`) and `monoText()` (`Views_Common.swift:11-20`).
- Proportional (SF Pro) sizes are inline `.font(.system(size:…))` per page (counts in §1d.11): hero 30/16 (`Views_PilaCost.swift:323-331`), plan name 14.5 (`Views_PilaPlan.swift:204`), state title 16 (`Views_PilaPrimitives.swift:489, 523`), throughput 19/28 (`Views_PilaPrimitives.swift:1687`, `Views_PilaSession.swift:457`).
- Recommendation: a Phase 0 typography token.

### (i) CI and checks

**`.github/workflows/build.yml`.** Triggers on push or PR to main. `runs-on: macos-15`. Steps:

1. `plutil -lint Info.plist`
2. `python3 -m py_compile Tests/Fixtures/reference_scanner.py Tests/test_*.py`, then `unittest discover -s Tests -p "test_*.py"`. This includes `test_agent_source_style.py`, which compiles the AppKit fixture with `swiftc`.
3. `swift test`, with `DEVELOPER_DIR` set to the newest `/Applications/Xcode_1[6-9]*|[2-9][0-9]` (swift-testing needs Swift 6)
4. `bash build.sh` (default runner Xcode; `swiftc -O -target {arm64,x86_64}-apple-macosx13.0`, lipo, sign, DMG)
5. Zero `.py` in `build/Keel.app` and `codesign --verify --deep --strict`
6. Upload `dist/Keel.dmg`

**`scripts/check.sh`** runs the same sequence locally, using `/usr/bin/python3`: plist lint → py_compile → unittest → `swift test` → (`--build`) build.sh + zero-py + codesign.

`Package.swift` uses tools 5.9, with target `KeelCore` (path `Sources`, explicit sources/exclude) and test target `KeelCoreTests`.

### (j) Static render harness (`docs/render_mockups.swift`)

- **Build** (L1-7): `swiftc -target "$(uname -m)-apple-macosx13.0" -warnings-as-errors ${sources:#Sources/main.swift} docs/render_mockups.swift -framework Cocoa -framework Carbon -framework Security -framework UserNotifications -lsqlite3 -o /tmp/keel-render-mockups`.
- **Run**: `/tmp/keel-render-mockups --pila|--dark-pila|--notch-pila <outDir>` (`RenderApp.main` L1292-1305).
- Other flags: `--update-banner`, `--themes`, `--classic`, `--dark-instruments`, `--google-audit`, `--duotone-verify`, `--v22-verify`, `--v23-verify`, `--v31-verify` (L1308-1517).
- **Data**:
  - `demoDate` = 2026-12-16 22:00
  - `makeStore(tab:range:notch:preset:visualMode:…)` L478
  - `populateSessions` L271 (a single relay when Pila+session)
  - `timeMock` L77
  - `externalQuotas` L435
  - `unobservedCodexQuota` L419
- **Chrome**: `DemoPopover` L605 and `DemoNotch` L866 (with `cameraWidth(for: earWidth)` L875) duplicate the Views.swift header/footer/tab logic. **When D changes the chrome, they must be updated too.**
- `render(name, view, to:, scale: 2, maxHeightBudget:)` L997 uses `ImageRenderer` and enforces the height budget.
- **Pila fixtures** (`renderPila` L1052-1290):
  - **Usage**: cost, cost-focused, tokens, tokens-focused, drilldown
  - **Session**: session, session-compact, session-detail-expanded, replay, replay-scrub-*
  - **Plan**: plan, plan-single-source, plan-claude, plan-overflow-expanded, plan-unobserved-429
  - **Time**: time-week (with `PilaTimeSelection(dayKey:"2026-12-11",hour:14)`), time-month, time-year
  - **Other**: loading, empty, ear-{widths}
  - File names are `pila-<suffix>` or `notch-pila-<suffix>`.
  - Session fixtures also assert LIVE height estimates against `ImageRenderer` measurement (L1076-1113).
- **To add a fixture**: build a store with `fixture(tab, range)` or `makeStore`, mutate its state, then call `capture("<suffix>", store, earWidth:, detail:, focus:, day:)` inside `renderPila`. After P0.11 this happens inside the track's `renderPila<Track>` hook.
