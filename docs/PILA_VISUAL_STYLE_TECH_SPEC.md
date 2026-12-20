# Pila Visual Style — Technical Architecture, 120Hz Performance & Implementation Spec (v3.0)

> **状态**：v3.0 重塑方案（基于 `9608c83` 源码实证审计与 `gpt-6.3-astra (high)` 深度共识，待用户确认后启动开发）
> **关联设计文档**：[PILA_DESIGN_SYSTEM.md](./PILA_DESIGN_SYSTEM.md) (v3.0)
> **架构基线**：Keel v1.0（macOS 13+，SwiftUI + CoreGraphics + Core Animation，Two-Target Build：`build.sh` + `Package.swift`）

---

## 1. 架构目标：把 Pila 的 120Hz 性能与信息密度做到与 `Instrument` 同级

v2.1 已经打通了三态 `TelemetryVisualMode`、全链路主题锁、`EffectiveVisualPresentation`、`AGYTheme` 7 预设同色同键、WCAG ≥ 4.5:1、以及四语本地化（全部保留不回退）。

v3.0 聚焦两大硬升级：
1. **可视化与交互内化重构**：升级 `Core_PilaPrimitives` 与 5 个 `Views_Pila*.swift` 视图，落地 Plan 280° 点环大数字主表、Live 真实 TPS 概览 + 瘦身原生拓扑、Cost 变高圆头柱 + 模型内透、Tokens `6×4` 圆点面积矩阵、Time 去重 + 24h 真实胶囊带 + Year 去假白线。
2. **源码级 120Hz 性能重构（根治 A–G 七大瓶颈）**：实现**静态底图层 / 瞬时交互层 / 低频快照层**彻底三层分离，在 Release 配置下对标 `9608c83` 的 `Instrument`，严守 120Hz 单帧 `8.33ms` 预算。

---

## 2. 七大性能根因治理架构（基于 `9608c83` 源码实证）

| 优先级 | 现状源码实证瓶颈（`9608c83`） | v3.0 根治方案 |
|---|---|---|
| **A · Time 连续扫图（最高体感影响）** | `Views_PilaTime.swift:305–332, 372–415, 521–562` 把小时/日 hover 直接写回 `WeekPage`/`MonthPage` 触发子树重评；`YearChart:616–648` 每次切格重建 `PilaCalendarField(year:)` 做全年 `compactMap` 并 `cells.first` 线性扫描 | 1. 悬停状态彻底移入轻隔离 `PilaChartHoverChannel`（类似 `DirectHeaderBadgeChannel`），仅局部刷新焦点环与单行读数，**父级页卡片 body 0 重评**；<br>2. Year 直接复用 `Core_PilaPrimitives` 预计算 `O(1)` `(col, row) → Cell` 坐标索引；Week (`7×24`) 与 Month (`6×7`) 同样提供 `O(1)` 网格命中 + 同格早退 |
| **B · Black Box 60Hz 播放热路径** | `Views_SessionReplay.swift:207–224, 511–542` 顶层 60Hz `Timer` 每帧扫区间与 beam（Pila 无雷达仍在算 beam！）；`1330–1382, 1734–1746` 跨源检测每行扫 tracks 最坏 $O(N^2)$ + 多层游标重算 | 1. 预索引事件边界并缓存轨道元数据/筛选结果；<br>2. Pila 回放跳过无用雷达 beam 几何计算（仅保留 Smart Skip 所需的时间边界索引）；<br>3. 合成单一轻量游标层（保持 LTR/RTL 滚动条对齐与不遮 pill 字），仅越过事件边界才更新语义读数 |
| **C · Live TPS 串扰整页列表** | `Views_Session.swift:1251–1264` 每次 `liveTPS` 变化都重建整个 `PilaLiveDeckInput` 与全部 13 回调，导致 `Views_PilaSession` 全列表与 Path 重排，而实际读 TPS 的仅右上 4 行 | 1. `PilaLiveDeckInput` 移除 `liveTPS`，结构投影只在结构/筛选/展开变更时更新；<br>2. 顶部 `PilaLiveThroughputStrip` 独立订阅轻量 `SessionStore.$liveTPS`（与 `Views_InstrumentSession.swift:328–347` 同架构），**仅 TPS 变化时会话列表 body 0 重评** |
| **D · 缺 `.equatable()` 防火墙与重复投影** | `Views_Cards.swift:281–305` 派发 Pila 无 `.equatable()`；大快照与闭包混在同一 Input；`Views_Time:206–244` ↔ `Views_PilaTime:34–52` 年数据秒数来回转空时段对象 | 1. 将大 Input 拆分为 **纯值可比较的 `RenderSnapshot`（含版本/范围/日期/源/设备/主题/语言）+ 稳定路由对象 `Router`**（绝不写忽略闭包的危险 `==`，杜绝过期操作目标/epoch！）；<br>2. 五页主内容与静态图表子视图全面加上合法 `.equatable()` 防火墙；<br>3. `TimeTabView` 直接把年总秒数与预构建 `PilaYearField` 传入，消除来回转换及 `:25–28` 可见性 `id` 销毁重建 |
| **E · 重型 CacheKey 与主线程同步冷绘** | `Views_PilaPrimitives.swift:546–558, 681–711` 的 `Artwork` 键打包完整 31/365 元素数组；Live 键混入标题/选中等非底图状态引发高频 miss，单次 miss 同步算 ~6720 次 `exp` + 1344 次圆填充 | 1. **静动态彻底分离**：底图键只含 `(pixelSize, scale, theme.cacheKey, O(1) FNV-1a geometryDigest)`，动态选中/文字/光斑全部放独立薄层；<br>2. 删除无意义的 6720 次 `exp` 预设高斯点阵，Live 概览改为轻量 20 柱缓存底图 + 单颗末柱光斑 |
| **F · Plan 批量斜线与摘要重复构造** | `Views_PilaPrimitives.swift:354–399` 每条斜线单独 `Path` + `stroke`（9 窗口约 650 次独立 stroke）；`0%` 时 `showsMarker` 仍可能点亮首线；`UsageStore:1290–1329` 在页/脚/高度多次生成配额摘要 | 1. 合并为已用/未用 **2 个批量 `CGPath`** 并缓存进 `CachedCGTelemetryArtwork`；修复 `0%` 边界不误亮首线；<br>2. 280° 40 点开口点环（`PilaDotRingDialView`）纯静态底环走 `CachedCGTelemetryArtwork`；<br>3. 倒计时读数与静态表盘拆离，60s/15s `TimelineView` 仅刷新读数小标签 |
| **G · 票根合成与 `NSViewRepresentable` diff** | `PilaSplitTicketCard` 嵌套 `GeometryReader` + 同色仍建 `LinearGradient` + 异形 `clipShape` + 未缓存点列 `Canvas`；`PilaGlowDotNSView.updateNSView` 未做 diff 反复重写渐变与几何 | 1. 仅在真正需要主附并读处保留双联卡，且背景纸面 + 打孔点列合并为单次缓存绘制，静态内容不做多余双重裁切；<br>2. `PilaGlowDotNSView.configure` 严格比较 `(cgColor, radial, bounds, scale)` 变化才写 `CAGradientLayer`，避免冗余图层提交；滚动出视口/隐藏/遮挡立即停帧 |

---

## 3. 纯 Core v3 算法与高度契约（`Sources/Core_PilaPrimitives.swift`, `Core_QuotaState.swift`, `Core_UIState.swift`）

严格保持 `import Foundation`、`Double`、`Equatable`、`Sendable`，全量单测覆盖：

### 3.1 `Core_PilaPrimitives.swift` 新增/修订算法
1. **`PilaDotRingDialLayout`（Plan 280° 40 点开口点环）**：
   - 常量：`dotCount = 40`、`startAngleDeg = 130`、`sweepAngleDeg = 280`（开口正对底部 `50°` 放重置时间），每点精确代表 `2.5%`；
   - 输入：`remainingFraction: Double`（`0...1`）、`expectedRemainingFraction: Double?`（来自 `Core_Telemetry.swift:38–46`）；
   - 输出：`[PilaRingDot]`（`index`, `xNorm`, `yNorm`, `fillFraction` ∈ `[0, 1]`：确保 `0%` 全 `0`、`100%` 全 `1`，尾点精确表达 `2.5%` 内余数）、`expectedMarkerPoint: Point2D?`（外侧空心时间基准点坐标）、`paceDelta: Double?`（真实余量与应剩之差）及提前耗尽时长计算（仅可信 ETA 存在时产出）。
2. **`PilaDailyColumnLayout`（Cost / Tokens 共用零线变高圆头柱 & 12 月变高柱）**：
   - 复用 `PilaCalendarBarInput`（含 `dayKey`, `dayOfMonth`, `value`, `isMissing`, `isFuture`, `isToday`）与可选 `focusedValues: [Double]?`（用于模型聚焦时在同一固定纵轴内透出该模型每日贡献！）；
   - 输出等宽、**线性映射高度**的 `[PilaDailyColumn]`（`x`, `width`, `heightFraction`, `focusedHeightFraction`, `hitMinX`, `hitMaxX`, `state: .value | .zero | .missing | .future`, `isPeak`, `isToday`）、`activeAverageFraction`（活跃日均值线）、`peakColumn`、`geometryDigest: UInt64`（O(1) 缓存键）及 `O(1)` 区间命中 `hitTest(x:)`。
3. **`PilaTokenMatrixLayout`（Tokens `6 × 4` 模型 × 通道圆点面积矩阵）**：
   - 输入：复用 `Core_Instruments.swift:418–455, 475–528` 的独立 Token 排序模型（Top-5 + `Other`）与真实 `link.value`（绝不使用含最小几何展宽的视觉 span）；
   - 输出 `6` 行 × `4` 列（`cacheRead`, `input`, `output`, `cacheWrite`）共 `24` 个 `PilaMatrixCell`：统一全局最大单元基准，`radiusNorm = sqrt(value / maxCellValue)`（**圆点面积严格正比于绝对 Token 量**），极小正值标记 `isTinyNonZero = true`（空心细标），零值标记 `isZero = true`；同步输出每行总量、每列总量与占比、`geometryDigest: UInt64`。
4. **`PilaLiveOverviewLayout`（Live 真实吞吐短柱 + 轻量委派轨）**：
   - 取代旧 `PilaLivePathLayout`（移除固定螺旋坐标与强连白线！）；
   - 输入：`LiveProjection`（仅用于真实根组/委派结构与 `attentionCount`）、独立的 `LiveTPSSnapshot` 仅送往吞吐短柱组件；
   - 输出：
     - `PilaThroughputBarsLayout`：将 `sparkline`（最多 20 样本）映射为等距圆头短柱高度 + 末柱唯一活动柔光索引 + `scopeLabel`（全局 vs 筛选口径透明标注）；
     - `PilaTopologyStripLayout`：仅为真实含委派/Swarm 的根组输出横向短轨与分支节点（独立会话无连线；仅 1 独立会话时 `shouldShowTopology = false` 自动收起）。
5. **`PilaTimeGridLayout`（Time Week/Month/Year O(1) 索引 & 24h 真实胶囊带）**：
   - Week：预计算 `7 × 24` 网格，每个小时格严格分离 **`hourActiveMinutes: Int`** 与 **`containingInterval: ActiveInterval?`**（杜绝一小时格误报 4.7h 峰值）；新增 `PilaDayTimelineLayout` 按 `ActiveInterval` 精确起止生成 `[0, 1440]` 24h 胶囊段；
   - Month：预计算 `6 × 7` O(1) 索引 + 每周右侧真实 `weekTotalSeconds`；
   - Year：保留 `53/54 × 7`（`yearGridStartMonday`）O(1) 坐标表，**移除 `peakPath` 折线连接**，仅保留每月峰值日坐标用于细环标记，外加 `12` 个月线性变高柱（点击月柱直接进入该月，不再硬跳某峰值周）。

### 3.2 高度预算与布局桶同步（`Core_QuotaState.swift`, `Core_UIState.swift`）
- **`PlanSummaryBuilder.detailLayoutBucket`（`.pila`）**：
  - 单源且窗口 `<= 4`：`dialRows = (count + 1) / 2`（2 列主表行），`vernierRows = 0`；
  - 多源或窗口 `> 4`：`dialRows = min(1, count > 0 ? 1 : 0)`（每源固定最多 1 行 = 2 个主表盘），其余窗口落入 `vernierRows = min(4, max(0, count - 2))`（紧凑副表）+ `extrasMask` bit 5/6 溢出与展开标记，彻底避免 6/8/9/21 窗口桶碰撞。
- **`PilaLiveGeometry`（`Core_UIState.swift`）**：
  - 瘦身对齐新卡片真实高度：`topDeckPt = 118`（仅吞吐概览时 `86pt`，含真实委派轨时 `118pt`）、常态父行 `54pt`（带标签 `58pt`）、子行 `34pt`、去掉每行 `38pt` 十字阵与子行 `40pt` 哑铃占位，单屏信息量大幅提升且预测与实测 `0px` 误差。

---

## 4. 动效引擎与零后台开销契约（`Sources/Views_PilaPrimitives.swift`）

- **`PilaMotion` 常量表**（全量受 `PilaMotionGate` 保护，静态渲染 / Reduce Motion 强制确定终态）：
  - `microContact`: `.spring(response: 0.287, dampingFraction: 0.62)`（精确对应 `SPRING 480, ZETA 0.62`——**仅用于** 1–2pt 按压回弹、焦点环吸附、真实委派建立的短暂 Metaball 拉颈）；
  - `surfaceMove`: `.spring(response: 0.20, dampingFraction: 0.90)`（TabBar 共享滑动选中底片、周期/范围/过滤弹簧滑块、钻取抽屉展开，零过度晃动且支持反向打断）；
  - `dataSettle`: `.easeOut(duration: 0.16)`（同口径新快照到达时柱高/点环/矩阵面积单调收敛，绝不超调；数值更新 `.contentTransition(.numericText())` 定宽 `140ms`）；
- **共享滑动底片组件 `PilaSegmentedTrack`**（基于 `@Namespace` + `matchedGeometryEffect`）：
  - 统一复用于 `PilaTabBar`（补回旧 TabBar 已有、v2 Pila 丢失的共享底片动效！）、Cost/Tokens `TODAY/WEEK/MONTH`、Time `WEEK/MONTH/YEAR`、Live `ALL/RUN/WAIT/DONE` 与 `LIVE/BLACK BOX`。
- **单焦点持续动效与零后台 CPU**：
  - 全页最多 1 个活跃 GPU `PilaGlowDot` 呼吸；
  - 仅在交互连续跟随时按需唤醒 `GPUChartEngine` 驱动，空闲 `120ms` 自动停帧；隐藏、遮挡、离屏、拆卸零回调。

---

## 5. 并行实施 DAG（确认本规范后再启动，全编码 `gpt-6.3-astra high`）

```mermaid
flowchart LR
    P0["Phase 0: Core v3 Algorithms, RenderSnapshot/Router Contracts, Cached Primitives, Motion & Unit Tests"]
    TA["Track A (--worktree): Cost & Tokens (Daily Columns + 6x4 Dot Matrix)"]
    TB["Track B (--worktree): Time (Week O(1) + 24h Band + Year No-Line + 12m Jump)"]
    TC["Track C (--worktree): Live & Replay (TPS Isolation + Lean Cards + Replay Perf)"]
    TD["Track D (--worktree): Plan (280deg 40-Dot Dials + Time Ref + Secondary Arcs)"]
    P2["Phase 2: TabBar Sliding Pill, Chrome/State Polish, Mockups & 120Hz Perf Benchmark"]

    P0 --> TA
    P0 --> TB
    P0 --> TC
    P0 --> TD
    TA --> P2
    TB --> P2
    TC --> P2
    TD --> P2
```

| 阶段 / Track | Allowed Files（互不重叠） | 核心交付 |
|---|---|---|
| **Phase 0**（串行基座） | `Core_PilaPrimitives.swift`, `Core_QuotaState.swift`, `Core_UIState.swift`, `Views_PilaContracts.swift`, `Views_PilaPrimitives.swift`, `Localization.swift`, `Tests/KeelCoreTests/{PilaPrimitivesTests,MultiSourceStateTests,UIStateTests}.swift` | 全部 v3 纯 Core 算法、O(1) 缓存键与坐标索引、窄 `RenderSnapshot`+`Router` 契约、`PilaMotion`/`PilaSegmentedTrack`/五大缓存可视化原语、`PilaGlowDotNSView` diff 守卫 + 全量 Core 单测绿灯 |
| **Track A**（并行） | `Sources/Views_PilaCost.swift`, `Sources/Views_PilaTokens.swift` | Cost 变高圆头柱+模型内透+分段总带；Tokens `6×4` 模型×通道圆点面积矩阵+双口径 Cache Hit+Cliff 缺口；全 `.equatable()` + 局部悬停隔离 |
| **Track B**（并行） | `Sources/Views_PilaTime.swift` | Week 行尾时长+去重+24h 真实胶囊带+精确小时活跃分钟；Month 周小计+口径说明；Year 去假白线+12 月变高柱进月；全 `O(1)` 局部悬停隔离 |
| **Track C**（并行） | `Sources/Views_PilaSession.swift`, `Sources/Views_SessionReplay.swift` | 砍装饰 Path 改真实 TPS 概览（独立订阅零列表重评）+ 轻量真实委派轨 + 瘦身去 Logo 堆叠父子卡 + Metaball 瞬态动效；Replay 预索引+跳无用 beam+单游标合成优化 |
| **Track D**（并行） | `Sources/Views_PilaPlan.swift` | 280° 40 点开口点环大数字主表（零双百分比）+ 外侧时间应剩基准点 + 提前耗尽风险文案 + 副表软弧 + Extra Usage 已花方向 + 独立时钟标签刷新 |
| **Phase 2**（集成与实机测速） | `Views.swift`, `Views_Common.swift`, `Views_Cards.swift`, `Views_Time.swift`, `Views_Session.swift`, `Views_Plan.swift`, `UsageStore.swift`, `docs/render_mockups.swift`, `Tests/Fixtures/AgentSourceStyleTests.swift` | 接入共享滑动 TabBar、窄快照 `.equatable()` 派发、Live TPS 独立通道、Time 零来回转换、差异化状态页、全套 Light/Dark/Notch 截图与 **Release 120Hz 实机基准验收** |

---

## 6. 实机 120Hz 性能与多维验收矩阵（不再仅靠静态 PNG 放行）

1. **Core 单元测试（`swift test`）**：
   - `PilaDotRingDialLayout`（0%/2.5%/50%/78%/100%、尾点余数、时间基准点与提前耗尽计算）；
   - `PilaDailyColumnLayout`（28–31 天、12 月、真零/缺失/未来、模型聚焦固定纵轴、O(1) 命中）；
   - `PilaTokenMatrixLayout`（6×4 严格面积比例、tiny-nonzero 空心标、零值留空、独立 Token 排序）；
   - `PilaLiveOverviewLayout`（独立会话零连线、仅 1 独立会话收起关系区、Swarm 计数点簇、nil `childSessionKey` 委派）；
   - `PilaTimeGridLayout`（小时活跃分钟 vs 所属连续时段分离、53/54 列、无峰值白折线、点月柱进月）。
2. **Release 实机性能基准（同机同数据对标 `9608c83` 的 `Instrument`，120Hz 预算 `8.33ms`）**：
   - 分开验证 8 个场景：**冷开页 / 热切页 / 连续扫过 31 日 & 366 日 / 模型聚焦 / 20 根组+委派 / 仅 TPS 变化 / 9 & 21 配额窗口 / 长时间轴回放与拖动**；
   - 硬指标：同格移动 **0** 业务重算、扫图 **0** 底图重绘、仅 TPS 变化时会话列表 **0** body 重评、面板隐藏后 **0** Pila 动效回调、主线程 P95/P99 满足 `<= 8.33ms`。
3. **视觉与双路验收**：
   - Light / Dark / Pure-Black Notch（含 60/95/96/112pt 窄耳）/ Reduce Motion / 静态 Specimen 导出 / 键盘导航 / VoiceOver 全量走查；
   - 保持 `bash scripts/check.sh --build` 全绿（Universal `arm64 + x86_64`、0 `.py`、strict codesign、DMG VALID）。
