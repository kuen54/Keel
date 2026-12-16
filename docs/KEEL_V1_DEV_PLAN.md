# Keel v1.0 — 新仓库工程架构与分阶段开发文档

> **配套设计稿**：[KEEL_V1_DESIGN_SPEC.md](./KEEL_V1_DESIGN_SPEC.md)
> **仓库策略**：方案 B — 创建全新独立仓库 **`github.com/kuen54/Keel`**（本地目录 `/Users/lijiakun/Developer/Keel`），以 **`Keel v1.0.0`** 纯净身份发布；旧仓库 `github.com/kuen54/AGYMonitor` 保留完整历史并归档（Archived），在 README 顶部附迁移指引。
> **工程纪律**：延续既有核心工程标准——双目标构建（`build.sh` 通用二进制 + `Package.swift` 纯测试包）、`KeelCore` 纯 `Foundation`、显式纯状态机禁止平行布尔、Single Source of Truth、零 Python 打包、macOS 13+ 兼容。

---

## 1. 全新独立身份与底层命名规范（彻底告别 AGY 命名债）

因为选择**新建独立仓库 `kuen54/Keel`**，系统级标识与持久化路径在 `v1.0.0` 一次性彻底洗净，不背历史命名包袱：

| 标识项 | Keel v1.0.0 规范取值 | 旧 AGYMonitor 对比 |
|---|---|---|
| **GitHub 仓库 / 本地路径** | `kuen54/Keel` · `/Users/lijiakun/Developer/Keel` | `kuen54/AGYMonitor`（保留归档） |
| **App 名称 / 包产物** | `Keel` · `build/Keel.app` · `dist/Keel.dmg` | `AGYMonitor.app` / `.dmg` |
| **Bundle Identifier** | `com.kuen54.Keel` | `com.kuen54.AGYMonitor` |
| **版本号（4 处锁步）** | `1.0.0`（`Info.plist`、`Core_NativeScanner.swift`、`QuotaService.swift`、`Tests/Fixtures/reference_scanner.py`） | `3.4.0` |
| **本地应用数据目录** | `~/Library/Application Support/Keel/`（含 `archive/`、`sync-identity.json`） | `~/Library/Application Support/AGYMonitor/` |
| **本地缓存目录** | `~/Library/Caches/Keel/` | `~/Library/Caches/AGYMonitor/` |
| **iCloud Drive 云同步目录** | `~/Library/Mobile Documents/com~apple~CloudDocs/Keel/` | `.../CloudDocs/AGYMonitor/` |
| **Swift Testing 包名** | `KeelCore` / `KeelCoreTests`（`Package.swift`） | `AGYCore` / `AGYCoreTests` |
| **本地自签名证书名** | `"Keel Self-Signed"`（`setup_signing.sh` / `build.sh`） | `"AGYMonitor Self-Signed"` |
| **更新检查器 & User-Agent** | `repoName = "Keel"` · `User-Agent: Keel/1.0.0` | `AGYMonitor` |

**命名重构边界（务实防过度扰动）**：
- **对外可见 & 系统级标识**（Bundle ID、App 名、路径、菜单、文案、通知、队列标签、UpdateService、Package Target、README/docs）：**全部升级为 `Keel`**。
- **内部特定于 Antigravity 源的模块**（例如 `AGYLogo.swift`、`AGYSurface`、读取 `~/.gemini/antigravity-*` 的定位辅助函数）：保持语义准确的名称（Antigravity 本身就是被监控的三大 Agent 之一！），而应用级定位器拆分或演进为 `KeelLocator`（其中保留 `legacyAGYMonitorArchiveDir(home:)` 只读常量用于一次性旧史导入）。

---

## 2. 一次性只读导入旧 `AGYMonitor` 历史（安全边界设计）

为了既保持 Keel 自身完全纯净，又不让老用户丢失数月历史账单与时间记录：

1. **只读探测路径（集中声明于 `KeelLocator`）**：
   - `legacyAGYMonitorArchiveDir(home:)`: `~/Library/Application Support/AGYMonitor/archive/`
   - `legacyAGYMonitorDefaultsDomain`: `"com.kuen54.AGYMonitor"`
2. **纯状态机 `LegacyImportMachine`（`Core_UsageArchive.swift`）**：
   - 状态：`LegacyImportPhase`（`.notAvailable` / `.available(monthCount: Int)` / `.importing` / `.imported(monthsMerged: Int)` / `.dismissed` / `.failed(String)`）
   - 触发条件：启动时 `Keel/archive/` 尚无归档 **且** 未曾完成/忽略导入 **且** `legacyAGYMonitorArchiveDir` 下存在有效月度 JSON 分片。
   - **合并幂等与防双计**：按 `UsageArchiveData`（schema v7）逐月按 `(dayKey, source)` 幂等合并（已有同日同源且更新的数据不被旧数据覆盖），**绝对不修改或删除 `AGYMonitor` 目录内任何文件**。
   - 菜单随时可手动触发：`⋯ → Data & Sources → Import from AGYMonitor…`（仅当检测到旧归档目录存在时展示）。
   - 首次启动若 Keel 无偏好记录，可只读读取旧 domain 的 `appLanguage`、`themePreset`、`displayMode`、`visualMode` 作为友善初始值。

---

## 3. `KeelCore` 纯数据模型与状态机改造（`import Foundation` only）

> 所有 `Sources/Core_*.swift` 必须严守 `import Foundation` only、日期走 `AppDate.gregorian`、`Equatable & Sendable`，并同步维护 `Package.swift` 的 `sources:` 与 `exclude:`。

### 3.1 数据源平权与子集多选：`DataSourceSelectionState`（`Sources/Core_UsageState.swift`）

**核心数据结构**：
```swift
public struct DataSourceSelectionState: Equatable, Sendable {
    /// 设置中启用的 Agent 集合（不变量：!enabledSources.isEmpty）
    public private(set) var enabledSources: Set<AgentSource>
    /// 顶栏当前点亮的 Agent 集合（不变量：!activeSources.isEmpty && activeSources.isSubset(of: enabledSources)）
    public private(set) var activeSources: Set<AgentSource>
    /// 单源 Plan 菜单栏回退锚点，自动归一化到 activeSources 内
    public private(set) var selectedPlanSource: AgentSource

    public var hasMultipleSources: Bool { enabledSources.count > 1 }
    public var isFiltered: Bool { activeSources != enabledSources }
    public var orderedEnabledSources: [AgentSource] { AgentSource.allCases.filter(enabledSources.contains) }
    public var orderedActiveSources: [AgentSource] { AgentSource.allCases.filter(activeSources.contains) }

    /// 直接无缝驱动 UsageStore 既有全链路 projection
    public var effectiveUsageSources: Set<AgentSource> { activeSources }
    public var effectiveUsageSourcesMask: Int {
        orderedActiveSources.reduce(0) { $0 | $1.maskBit }
    }
    public var singleActiveSource: AgentSource? {
        activeSources.count == 1 ? activeSources.first : nil
    }
}
```

**核心事件与归约不变量（`DataSourceSelectionMachine`）**：
- **首次启动自动探测构造器**：`DataSourceSelectionState.initial(savedEnabledRaw:savedActiveRaw:detectedLocalSources:)`：
  - 若有持久化 `enabledSources` → 按持久化恢复（保非空）；
  - 否则首次启动：采用本机只读探测到的 `detectedLocalSources`（检测 `~/.gemini`、`~/.codex`、`~/.claude`），若为空则回退 `[.antigravity]`；初始 `activeSources = enabledSources`。
- `.setSourceEnabled(AgentSource, Bool)` / `.toggleSource(AgentSource)`：
  - **三源完全平权**，Antigravity 可关闭；
  - 试图关闭最后一个已启用源时直接返回 `[]`（守住非空不变量）；
  - 新启用源 `S` 时：若之前处于全选态（`activeSources == prevEnabled`），自动同步点亮 `S`；
  - 关闭源 `S` 时：同步从 `activeSources` 移除；若变空则回退 `activeSources = nextEnabled`。
- `.toggleActiveSource(AgentSource)`（顶栏单击）：
  - 若 `activeSources.contains(source)`：
    - 若 `activeSources.count <= 1`：**不动**，返回 `[.hapticLimitBump]`；
    - 否则移除，返回 `[.persistActiveSources(...), .hapticDetent]`；
  - 否则插入，返回 `[.persistActiveSources(...), .hapticDetent]`。
- `.soloActiveSource(AgentSource)`（顶栏 `⌥+Click`）：
  - 若 `activeSources == [source]` → 恢复 `activeSources = enabledSources`；
  - 否则置 `activeSources = [source]`。
- `.resetActiveToAll`（`⌥0`）：置 `activeSources = enabledSources`。

### 3.2 分源实时状态模型与动效分发（`Sources/Core_MonitorState.swift`）

```swift
public enum GlyphVisualKind: Equatable, Hashable, Sendable {
    case keel
    case agent(AgentSource)
}

public enum GlyphMotionMode: Equatable, Sendable {
    case idle
    case keelRelayPulse   // Keel 2A：龙骨稳固，肩/臂序贯微脉
    case agySheen         // AGY：纯内部扫光（顶栏无上下位移）
    case codexSpin        // Codex：6重对称顺时针慢旋
    case claudeRadiate    // Claude：径向光波由圆心向外放射
    case reducedBreathe   // Reduce Motion 降级慢呼吸
}

public struct AgentLiveIndicatorState: Equatable, Sendable {
    public let source: AgentSource
    public let isBusy: Bool
    public let isWaiting: Bool
    public let hasError: Bool
    public let hasDoneUnseen: Bool
    public let activeRelayTargets: Set<AgentSource>

    public var dot: LogoStatusDot {
        if hasError { return .errorRed }
        if isWaiting { return .waitingAmber }
        if hasDoneUnseen { return .doneUnseenGreen }
        return .none
    }
}
```
- `AgentLiveStatusResolver.build(resolution:doneUnseenKeys:enabledSources:)`：
  - 同步统计独立顶层会话与 `resolution.itemByKey.values` 中的活跃委派子任务（确保 Codex 被 AGY 调起干活时，顶栏 Codex 图标诚实旋转）；
  - 输出有向活跃接力边 `activeRelayEdges: [(from: AgentSource, to: AgentSource)]`。
- `GlyphVisualState.resolve(kind:isBusy:dot:reduceMotion:isActive:)`：纯函数输出 `(mode: GlyphMotionMode, dot: LogoStatusDot)`。

### 3.3 Live 与 Black Box 过滤 + 接力穿透（`Sources/Core_Sessions.swift` & `Sources/Core_Replay.swift`）

- `LiveProjection.build(...)` 新增 `activeSources: Set<AgentSource>`：
  - 顶层会话 `P.source ∈ activeSources` 正常保留（连带其委派子任务树）；
  - **接力穿透规则**：若 `P.source ∉ activeSources`，但存在活跃委派子任务 `C.source ∈ activeSources`，则将 `C` 投影为可见的接力穿透行（携带 `viaSource: P.source`、`parentSessionKey: P.sessionKey` 与既有 `Parent ↗ / Codex ↗ / Replay` 操作），保持 `LiveRowKey` 稳定与 O(1) hover 隔离；
  - 输出 `filteredLiveCount` 驱动顶栏右侧 `LIVE N` 与 MenuBar 计数。
- `ReplayLogic.filterMissions(_:activeSources:)`：匹配主源或任一委派子源。

### 3.4 收起态归属微标解析器（`Sources/Core_Telemetry.swift`）

```swift
public enum CollapsedScopeBadge: Equatable, Sendable {
    case none                                  // 全选：纯裸显数值
    case icons([AgentSource])                  // 非全选且 1–2 个源
    case fraction(selected: Int, total: Int)   // 超窄空间或 > 2 源降级
}
```

---

## 4. 图形资产与纯 GPU 动效层实现

### 4.1 `Sources/KeelLogo.swift`（Standalone · 零外部依赖）
- 仅 `import AppKit` / `import SwiftUI` / `import CoreGraphics`，供 `build.sh` 与 `generate_icon.swift` 独立联合编译。
- 固化 **Concept 2A** 精确矢量路径（`viewBox = 100×100`）：
  - `spinePath`: `M13 12 L28 12 L28 30 L35.5 40 L35.5 54 L28 64 L28 93 L18 93 L10 73 L10 16 Z`
  - `armsPath`:  `M45 40 L66 12 L91 12 L70 40 L70 54 L91 82 L66 82 L45 54 Z`
- 提供 `cgPath(in:flippedForCoreAnimation:)`、`spineCGPath`、`armsCGPath`、`nsBezierPath(in:)`、`swiftUIPath(in:)`。

### 4.2 `generate_icon.swift`
- 由 `build.sh` 与 `Sources/KeelLogo.swift` 联合编译，生成全尺寸 `.iconset` 与规范 `.icns`：
  - 深黑 Monolith Squircle（`0.2237` 圆角）+ 精细内描边 + 上下精密游标刻度 + 左右钴蓝支点/底线基准刻度（`y = 47` / `y = 82`）+ 居中纯白 2A 标志。

### 4.3 `Sources/AgentGlyphMotionView.swift`（多源通用纯 GPU 渲染器）
替代旧 `CoreAnimationLogoNSView`，统一承载 `.keel` / `.antigravity` / `.codex` / `.claudeCode`：
- **`.keelRelayPulse`**：龙骨主脊静止，高光脉波以 `180ms` 掠过中心支点（总周期 `2.0s`），中缝恒透明；
- **`.agySheen`**：`AGYLogo` 路径遮罩 + 内部斜向 `CAGradientLayer` 扫光（`1.8s` linear，**移除悬浮位移与底影**）；`isDimmed` 时采用 `alpha 0.42` 浅银光带；
- **`.codexSpin`**：6 瓣花结绕 `(0.5, 0.5)` 顺时针 `CABasicAnimation("transform.rotation.z")`（`5.2s`/圈，linear）；
- **`.claudeRadiate`**：8 射线星芒遮罩内 `CAGradientLayer(type: .radial)` 同心环 `scale 0.15 → 1.48` + 尾段淡出（`2.0s` easeOut）；`isDimmed` 时峰值 `alpha 0.40`；
- **防泄漏与静态安全**：窗口移出/隐藏/idle 立即 `removeAllAnimations()`；`telemetryStaticRender == true` 时零 `NSViewRepresentable` 实例化，退化为纯 SwiftUI `Shape`。

---

## 5. UI 层逐文件改造清单

| 模块 / 文件 | 改造要点 |
|---|---|
| `Sources/Views.swift` | 1. 顶栏左侧改用 `AgentCommandStrip`（≥2 源）或 `[AgentGlyphMotionView] KEEL`（单源）；移除 `LiveHeaderTagView`。<br>2. `PanelHeightKey` 使用 `activeSourcesMask: Int`（覆盖全 5 个 Tab）。<br>3. `PopoverKeyboardShortcutMonitor` 增加 `⌥1/2/3/0`。 |
| `Sources/Views_Common.swift` | 移除旧单源 `SessionAwareLogo` / `CoreAnimationLogoNSView`；新增 `AgentCommandStrip`、`RelayMicroBridgeView`、`CollapsedScopeBadgeView`。 |
| `Sources/Views_Cards.swift` | **删除** 26pt `UsageSourceFilterStrip`；Hero 副行加轻量只读 `UsageSourceSplitFootnote`；`theme.forActiveSources`。 |
| `Sources/Views_Time.swift` | **删除** `TimeToolbar` 右侧 4 个 source pills，恢复纯净三等分 `WEEK \| MONTH \| YEAR`。 |
| `Sources/Views_Session.swift` & `Sources/Views_SessionReplay.swift` | 接入 `activeSources` 过滤；新增接力穿透卡片（含 `via <Source>` 上下文）；Black Box 列表同步过滤。 |
| `Sources/Views_Plan.swift` & `Sources/Views_InstrumentPlan.swift` | `planBody` 遍历 `orderedActiveSources`；单源时关闭 `compact` 多源横幅。 |
| `Sources/NotchView.swift` & `Sources/AppDelegate.swift` | 左侧常驻 `AgentGlyphMotionView(kind: .keel, ...)`；右侧 `.fallbackValue` 按 `activeSources` 计算并挂载 `CollapsedScopeBadgeView`；`WAIT/ERR` 告警全源穿透。 |
| `Sources/Views_Menus.swift` | 三源平权勾选（至少保留 1 源）+ `Detected` 只读标记 + `Import from AGYMonitor…` 入口 + Keel 品牌菜单。 |
| `Sources/UsageStore.swift` & `Sources/SessionStore.swift` | 接入新 `DataSourceSelectionMachine`、`LegacyImportMachine`、启动本地源只读探测、`menuBarValue` 按 `activeSources` 投影；`SessionStore` 发布分源 `sourceLiveStatuses` 与 `activeRelayEdges`（严格隔离 `liveTPS`）。 |
| `Sources/Views_Specimen.swift` & `Sources/WallpaperGenerator.swift` | 海报与壁纸全部替换为 `KeelLogo` 与 `KEEL` 落款。 |
| `Sources/Localization.swift` | 四语全部更新为 `Keel` 品牌文案，补齐顶栏 Tooltip、`via %@`、`Detected`、旧归档导入词条。 |

---

## 6. 分阶段开发与交付路线（支持 Codex `--worktree` 并行）

### Phase 0 — 新仓库初始化（干净起步，~15 min）
- 创建 `/Users/lijiakun/Developer/Keel`（并关联新远端 `github.com/kuen54/Keel`）；
- 从 `AGYMonitor v3.4.0` 导入成熟底层引擎源码与测试套件，初始化干净的 `Keel` 初始提交（保留 Apache 2.0 `LICENSE` 与完整文档体系）；
- 拷贝本套设计稿与开发文档至 `Keel/docs/`，更新 `AGENTS.md` 契约为 `Keel` / `KeelCore`。

### Phase 1 — 身份洁净化 & `KeelCore` 纯状态机基座（单主线先行）
- **范围**：`Package.swift`（`KeelCore` / `KeelCoreTests`）、`Core_KeelLocator.swift`、`Core_Models.swift`、`Core_UsageState.swift`、`Core_MonitorState.swift`、`Core_Sessions.swift`、`Core_Replay.swift`、`Core_Telemetry.swift`、`Core_QuotaState.swift`、`Core_UpdateState.swift`、`Core_UsageArchive.swift`（含 `LegacyImportMachine`）及全套单元测试。
- **验收门禁**：`swift test` 全绿；覆盖全部不变量（三源平权可关 AGY、最后 1 个点击不动、`⌥+Click` Solo/全亮、首次探测本地目录、接力穿透投影、`CollapsedScopeBadge`、只读导入 `AGYMonitor` 归档幂等性）。

### Phase 2 — Keel Logo 2A + 纯 GPU 四源动效引擎 + App Icon（可与 Phase 3 并行 `--worktree`）
- **范围**：`Sources/KeelLogo.swift`、`Sources/AgentGlyphMotionView.swift`、`generate_icon.swift`、`build.sh`（Step 1.5 编译 `KeelLogo.swift`）、`Tests/test_agent_source_style.py` 扩展（Keel 2A `28×28px` 中缝双列全透明 + `.winding == .evenOdd` 逐字节校验 + 7 主题全测）。
- **验收门禁**：`generate_icon` 生成全套 `.icns` 并目检 1024px / 32px；`test_agent_source_style.py` 全绿；静态渲染与动画启停无内存/GPU 泄漏。

### Phase 3 — 顶栏重构、5 Tab 统一联调 & 收起态改版（可与 Phase 2 并行 `--worktree`）
- **范围**：`UsageStore.swift`、`SessionStore.swift`、`Theme.swift`、`Views.swift`、`Views_Common.swift`、`Views_Cards.swift`、`Views_Time.swift`、`Views_Session.swift`、`Views_SessionReplay.swift`、`Views_Plan.swift`、`Views_InstrumentPlan.swift`、`NotchView.swift`、`AppDelegate.swift`、`Views_Menus.swift`。
- **验收门禁**：编译零警告；验证 5 个 Tab 切换顶栏开关时数据、高度（`PanelHeightKey`）、主题主色、接力穿透、收起态微标与告警穿透 100% 一致。

### Phase 4 — 品牌全表面重塑、文档与构建发布锁步（合并后收口）
- **范围**：`Info.plist`（`com.kuen54.Keel`, `1.0.0`）、`build.sh`（`Keel.app` / `dist/Keel.dmg`）、`setup_signing.sh`、`.github/workflows/build.yml`、`Localization.swift`、`Views_Specimen.swift`、`WallpaperGenerator.swift`、`Core_NativeScanner.swift`、`QuotaService.swift`、`Tests/Fixtures/reference_scanner.py`（版本 `1.0.0` 四处锁步）、`README.md`、`docs/STATE_MACHINES.md`、`docs/render_mockups.swift`。
- **验收门禁**：`bash scripts/check.sh --build` 全绿（含零 `.py` 打包守卫、通用二进制 `arm64 + x86_64`、严格 codesign 校验、Golden Oracle 差分一致性）。

### Phase 5 — 真机实测 & 旧库归档收尾
- [ ] **旧史导入实测**：在本机保留原 `~/Library/Application Support/AGYMonitor/archive/` 启动 `build/Keel.app`，验证一键只读导入后全月/全年数据完整、零双计，且原 `AGYMonitor` 目录字节未变。
- [ ] **三态正交目检**：同时跑 AGY + `agy2codex`（Codex）+ Claude Code，在顶栏置灰其中两个，目检：
  - AGY 灰态纯扫光、Codex 灰态匀速慢旋、Claude 灰态中心放射；
  - `AGY → Codex` 接力活跃时顶栏微桥接点亮；
  - 灰态 Agent 触发 `WAIT` 时顶栏琥珀点 + 收起态刘海 Wing 穿透弹出。
- [ ] **收起态检验**：全选时 `[Keel]  $18.4` 裸显；仅选 Codex 时 `[Keel]  [CDX标] $4.2`；选 AGY+Codex 时 `[Keel]  [AGY][CDX] $14.1`；左侧 Keel Logo 恒定零抖动。
- [ ] **性能与功耗检验**：收起面板且空闲时，Activity Monitor 确认 CPU ≈ 0%，无后台 `CAAnimation` 残留。
- [ ] **旧库归档**：在 `kuen54/AGYMonitor` README 顶部添加迁移公告指向 `kuen54/Keel`，并将旧库设为 Archived。
