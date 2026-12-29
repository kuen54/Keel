# Keel Pila 技术规范 · v4.1（增量并行开发方案）

> 配套文档：[设计系统 v4.1 Final](./PILA_DESIGN_SYSTEM.md)。本文件取代 v4.0 实施计划，基于已合入并验证的 **`feat/pila-v4` @ `fd4d509`** 做增量升级——无需重做 P0-A 机械拆分，直接复用现有的分轨文件结构、字体管线、分轨本地化与分轨渲染钩子。
>
> - 基线：`feat/pila-v4` @ `fd4d509`（v4.0 全量实现，732 tests PASS，Geist 字体与分轨结构已就位；未变更 `main` @ `62e057d` 的非 Pila 路径与 `8e29d30` 能耗优化）。
> - 执行器：`agy2codex`，模型 `gpt-6.3-astra`，`--effort high`，Fast 模式关闭。
> - 编码与修复一律 `high` effort，`resume` 不得降级。并行轨道用 `--worktree`；只读评审用 `--mode readonly`。
> - 全程**无需新增任何 Swift 文件**，因此 **`Package.swift` 保持冻结不变**（`Tests/test_model_parity.py` 零改动风险）。

---

## 0. 仓库与增量硬约束（所有阶段必须遵守）

| 约束 | 依据 | 对 v4.1 的影响 |
|---|---|---|
| `Package.swift` 登记全部 `Sources/*.swift` | `Tests/test_model_parity.py:146-157` | v4.1 全程不新增/删除 `.swift` 文件，`Package.swift` 冻结 |
| `Core_*.swift` 纯 Foundation（`Double`，无 SwiftUI/AppKit/IO） | `test_model_parity.py:159-182` | 11×11 点阵、v4.1 `PilaOrbBudget`、`PilaTabLayout`、S4/S5/S8 布局、LIVE 过滤豁免投影全部落纯 Core |
| `Localization.swift` 共享键保非 Pila 零回归 | `test_model_parity.py:184-255` | **不修改** `Localization.swift` 中的 `"updated"`；Pila 无空格 CJK 时间格式写入 `Localization_PilaShell.swift`（`"pilaUpdatedFmt"`） |
| AppKit fixture 单独编译 `Core_* + Theme.swift + AGYLogo + AgentSourceGlyph + KeelLogo + AgentGlyphMotionView` | `Tests/test_agent_source_style.py:21-26` | `Theme.swift` 新增 `accent*` 与校准后的 `halftone*`/Dark `paperCool`，不得引入任何 `Views_*` 或 `PilaType` 依赖 |
| 静态审计零实时开销 | `8e29d30`、v4.0 P0-4 | `PilaOrbRegistry`、`PilaFaceRegistry`、`PilaAccentRegistry` 及首行行框顶距登记**严格门控在 `@Environment(\.telemetryStaticRender)` 内** |
| 能耗与 120Hz 基线 | `8e29d30` | 呼吸动画仅限唯一 P2 `focalLamp`（24–30Hz、遮挡/隐藏/减少动态效果停帧）；Black Box 60Hz 播放计时器保留窗口遮挡停帧 |
| Classic / Instrument 零回归 | IV-2 #7 | `--themes` / `--classic` / `--dark-instruments` 26 张基线图继续逐字节一致 |

---

## 1. v4.1 增量执行 DAG

```mermaid
flowchart LR
    BASE["feat/pila-v4 @ fd4d509 + v4.1 docs"] --> P0["v4.1 Phase 0 · 共享原语/令牌/字体/门禁骨架（串行）"]
    P0 --> A["Track A · COST + TOK"]
    P0 --> B["Track B · TIME + PLAN（含内部 TIME/PLAN 双子 agent）"]
    P0 --> C["Track C · LIVE + Black Box"]
    P0 --> D["Track D · 外壳 / 固定槽页签 / Notch / 门禁收口"]
    A & B & C & D --> P2["v4.1 Phase 2 · 集成 / 清理废弃 KPI / 全量门禁 / P1–P9"]
```

| 阶段 | 并行度 | 上游 | 预估改动量 | 交付物 |
|---|---|---|---|---|
| **v4.1 Phase 0** | 串行，1 人 | `fd4d509` + v4.1 文档提交 | 约 1.6k 行 | v4.1 令牌（6 套 `accent*`、校准 `halftone*`、Dark `paperCool`）、`PilaType.heroValue`（T2）、11×11 品牌与 2 点粗 9×9 UI 字形 + 厚度单测、v4.1 `PilaOrbBudget`（`limit=4`, `role`）、连续衰减 4 角色 `PilaOrb`、`PilaAccentRegistry`、`PilaDuplexCard` 20pt 顶距、自适应 `PilaRegister.kv`、`PilaBarcodeLayout` `01` 补零与高亮标记、`PilaHalftonePathLayout` R3 有机块面 + ≥18pt 节点内缩、PLAN `D/128` 缩放与 1.4pt 下限、`render_mockups.swift` v4.1 审计框架 |
| **v4.1 Phase 1** | **4 路并行**，`--worktree` | v4.1 Phase 0 提交 | A 约 0.9k / B 约 1.6k / C 约 1.3k / D 约 1.1k | 四轨道按严格互斥 `Allowed Files` 落地全部页面与外壳升级 |
| **v4.1 Phase 2** | 串行，1 人 | 4 轨道按 D→A→B→C 合入 | 约 0.5k 行 | 清理过渡期 KPI `PilaDotNumerals`、启用 v4.1 零违规 `--pila-lint`、补全 v4.1 全量 fixture（含品牌盲测图与 99+ 页签变体）、跑完 `--pila-audit` / `--pila-calibrate` / `--pila-compare` P1–P9 / 非 Pila 逐字节比对 / `build.sh` + `codesign` |

- **分支与提交策略**：继续在 `feat/pila-v4` 上推进。先提交修订后的 `docs/PILA_DESIGN_SYSTEM.md` 与 `docs/PILA_VISUAL_STYLE_TECH_SPEC.md`；v4.1 Phase 0 验证通过后提交作为 Phase 1 全部 4 个 `--worktree` 的共同 `HEAD`；Phase 1 完成后按 **D → A → B → C** 顺序 cherry-pick，随后立即执行 `agy2codex cleanup --worktree-only --force-worktree`。
- **并发与负载均衡**：同时最多 4 个重编译 worktree。Track B（TIME + PLAN 三联小表）最重，授权 Codex 在 Track B spec 内使用 `spawn_agent`（最多 2 个子 agent，TIME 负责 `*Time*`、PLAN 负责 `*Plan*` + `Core_QuotaState`，`/root` 负责 `Localization_PilaTimePlan`、`docs/render_pila_timeplan.swift` 与统一验证）。
- **熔断与评审纪律**：遵循 `codex-worker` 2-round circuit breaker、P0-only 门禁修复、`repeatedFileEdits` 原样透传。

---

## 2. v4.1 Phase 0 · 共享基础与冻结契约（串行，1 人）

**目标**：交付 v4.1 全部跨轨道共享令牌、原语、Core 算法与审计框架，确保所有既有测试（732+）与过渡期页面均可编译运行，且完成后 Phase 1 无需再改任何共享文件。

### Allowed Files

| 操作 | 文件 |
|---|---|
| 修改 | `Sources/Theme.swift`、`Sources/PilaType.swift`、`Sources/Core_PilaPrimitives.swift`、`Sources/Core_PilaShell.swift`、`Sources/Core_PilaPlan.swift`（仅 `PilaDotNumeralLayout` 与 `PilaDotRingDialLayout` 的 `D/128` 缩放、1.4pt 下限、刻度缩放）、`Sources/Views_PilaContracts.swift`、`Sources/Views_PilaPrimitives.swift`、`Tests/Fixtures/AgentSourceStyleTests.swift`、`Tests/KeelCoreTests/PilaSharedTests.swift`、`docs/render_mockups.swift`（仅 v4.1 审计/元数据结构骨架，保留兼容入口） |

**显式冻结（Phase 0 不改）**：`Package.swift`、`Localization.swift`、`UsageStore.swift`、`build.sh`、`Info.plist`、任何页面文件 `Views_Pila{Cost,Tokens,Time,Plan,Session,Shell,Notch}.swift`。

### 交付清单

1. **v4.1 令牌（`Sources/Theme.swift`、`Tests/Fixtures/AgentSourceStyleTests.swift`）**
   - `PilaSurfaceTokens` 新增 `accentIndigo`、`accentMint`、`accentBlue`（6 列完整取值，见设计系统 G8）；
   - Dark `paperCool` 更新为 `#181C22`（Notch `#14171C`）；
   - Light `halftoneDense` 更新为 `#9BA3AD`（与 `#E9ECEF` 最大通道差 `78 ≤ 80`，`S = 0.104 < 0.12`），Light 增强对比度 `#7D848D`（最大差 `108 ≤ 112`，`S = 0.114 < 0.12`），Light `halftoneSparse` 更新为 `#C6CCD4`（`S = 0.066 < 0.12`）；
   - `AgentSourceStyleTests` 同步验证 6 套调色板裸纸对比度、Dark `#181C22`（13.46 / 5.93 / 3.61）、Light 4% `hoverWash` 合成态 `ink` ≥ 4.5:1、`halftoneDense` 通道差 ≤ 80 / ≤ 112 与 `S < 0.12`。
2. **T2 主读数级别（`Sources/PilaType.swift`）**
   - 新增 `.heroValue`（22/24pt Geist Medium，−0.025em，强制 `kMonospacedNumbersSelector`，单位自动大写）；修复无 Geist Mono 回退分支传入 `weight` 的小问题；
   - 保留 `.kpiUnit` 为 `@available(*, deprecated, message: "Pila v4.1")` 过渡别名直至 Phase 2 删除。
3. **11×11 品牌字形 + 厚实 9×9 UI 字形（`Sources/Core_PilaPrimitives.swift`、`Sources/Views_PilaPrimitives.swift`）**
   - `PilaDotGlyphCatalog` 泛化为 `gridSize(for:) -> Int`（UI 字形 9×9，品牌字形 `brandAntigravity` / `brandCodex` / `brandClaude` / `keel` 为 11×11）；
   - 重绘全部 9×9 UI 字形与 11×11 品牌字形（Claude 3×3 实心核 + 8–12 条长短放射星芒；Antigravity 2 点粗圆拱 A；Codex 2 点粗 `>_`；Keel 2 点粗）；
   - `PilaDotGlyph` 渲染更新为实点 `0.78p`、空格点 `0.24p`，支持显式 `tint: Color?`（默认 `theme.pila.ink`）；
   - 提供 `PilaBrandGlyphView(source:size:tint:useMonochromeFallback:)` 原语（唯一允许内部包含 `// pila-lint: allow brandFallback` 的单色 `AgentSourceIcon` 回退入口，显式传 `tint` 保持选中/未选中/停用状态色阶）；
   - `PilaSharedTests` 新增字形厚度单测：9×9 实点 ≥ 21（25%）、11×11 实点 ≥ 31（目标 34–54）、禁止长度 ≥ 3 且两侧法向全空的水平/垂直单点连续段（豁免斜向与星芒尖端）。
4. **v4.1 `PilaOrbBudget` 与连续衰减 `PilaOrb`（`Sources/Core_PilaShell.swift`、`Sources/Views_PilaContracts.swift`、`Sources/Views_PilaPrimitives.swift`）**
   - `PilaOrbRole: String, Codable, Hashable, Sendable`：`lamp`, `focalLamp`, `inline`, `micro`；
   - `PilaOrbCandidate` 新增 `role: PilaOrbRole`（默认 `.lamp` 兼容旧调用点）、`cardId: String`；
   - `PilaOrbBudget.grants(for:limit:)` 默认 `limit = 4`（不再写死 `min(limit, 2)`），强制：单 `faceId` ≤ 1、同 `dedupKey` 取最高 `specificity`、最多 1 颗告警（P1）、最多 1 颗呼吸（P2）、不同色相 ≤ 3（按优先级保留）；
   - `PilaOrb` 重写为 4 角色单一连续单调 `RadialGradient`（`lamp` `D_outer=42` 占位 `22×22`、`focalLamp` `D_outer=32` 占位 `16×16`、`inline` `D_outer=22` 占位 `14×14`、`micro` `D_outer=12` 占位 `8×8`，精确停点见设计系统 II-6），彻底消除 `0→12%` 断层环；增强对比度只给精确核径描 `0.75pt` `ink`；
   - `Views_PilaContracts.swift` 新增 `PilaAccentRegistry`（`rect`, `faceId`, `semantic`）、扩展 `PilaOrbRegistry.Record`（含 `role`, `outerFrame`, `coreDiameter`, `cardWidth`）、扩展 `PilaFaceRegistry.Record`（含可选 `firstLineTopY: Double?` 用于验证 20pt±1pt 顶距）——全部严格门控在 `if isStatic` 内。
5. **共享布局与标本原语升级（`Sources/Core_PilaPrimitives.swift`、`Sources/Core_PilaPlan.swift`、`Sources/Views_PilaPrimitives.swift`）**
   - `PilaDuplexCard`：修复下半卡顶距叠加问题，确保上下两半首行文字行框均精确距卡顶 `20pt`（±1pt），并上报 `firstLineTopY`；
   - `PilaRegister` `.kv`：实现自适应键列（任一标签 > 92pt 时整表值列移至 `min(152, maxLabel + 12)`，标签与值间距 ≥ 12pt）；
   - `PilaTypeSelector`：悬挂 `●`（左侧 `−10pt` 不占槽宽），首项文字严格对齐 `x = 34pt`；悬停项由 `inkQuiet` 提级 `ink`；支持 `fixedCountWidth: Bool`（锁定 3 字符 `99+` 等宽计数防推移）；
   - `PilaBarcodeLayout` / `PilaBarcode`：日轴标签默认两位补零（`01..31`）；支持 `accentIndex: Int?` + `accentColor: Color?`（只替换实心正值胶囊，绝不着色空心环/外廓/零值，静态态上报 `PilaAccentRegistry`）；
   - `PilaHalftonePathLayout` / `PilaHalftonePath`：升级为 R3 有机块面（曲线下方 Ø3.4–4.6pt `halftoneDense`、2–3 格过渡带、曲线上方稀疏点、基于 `geometryDigest` 的确定性低频噪声边缘幅度 ≤ 1.5 格、纵向比例保证块面占 35–65%、**路径节点距出血卡边缘安全内缩 ≥ 18pt**、前沿采用 `focalLamp` `D_outer=32pt`）；
   - `PilaDotNumeralLayout` / `PilaDotRingDialLayout` / `PilaDotRing`：统一 `scale = D / 128`，数字与 `%` 分别 `max(1.4, scaledDiameter)` 重新居中，外圈点 `2.6 * scale` / `1.6 * scale`（不套 1.4pt 下限），预期剩余刻度 `markerDiameter = 5.5 * scale` / `markerStroke = 1.0 * scale`（`markerRadiusNorm = 0.465`，88pt 外缘 `43.15pt ≤ 44.0pt`），预警灯改用 `focalLamp`；
   - `PilaDotNumerals` 保留旧 KPI 构造器为 `@available(*, deprecated)` 供 Phase 1 平滑迁移，新增 R4 印章规格（点距 1.6pt / Ø1.1pt `inkFaint`）。
6. **v4.1 审计框架骨架（`docs/render_mockups.swift`）**
   - 升级 `PilaMetadata` / `PilaMeasurement.audit`：
     - `coloredPixels` 同时豁免 `PilaOrbRegistry`（`outerFrame` 外扩 2pt）和 `PilaAccentRegistry`（外扩 1pt）；
     - 放宽硬编码 `orbCount <= 2` 为 v4.1 预算（`≤ 4` 光点、`≤ 2` 高亮、`≤ 3` 色相、每面 ≤ 1）；
     - 实现 `S > 0.12` 中心连通域灯直径检测（按 `role` 独立区间：`lamp` 25–34pt、`focalLamp` 18–26pt、`inline` 13–19pt、`micro` 7–11pt），并用 R2–R6 校准；
     - G7 空白率计算剔除 `PilaOrbRegistry` 光晕圆内的柔光像素，保留 `PilaAccentRegistry` 实际着色像素计入前景；
     - 新增 `firstLineTopY` 20pt±1pt 顶距检查与 hover 合成态对比度检查；
     - 过渡期通过 `--v41-strict` 标志开关页级主卡灯数与 T2 断言，Phase 2 设为默认强制。

### 冻结跨轨道接口（Phase 0 结束后签名冻结）

| 接口 | 定义位置（Phase 0） | 消费轨道 |
|---|---|---|
| `PilaSurfaceTokens.accent{Indigo,Mint,Blue}` | `Theme.swift` | A / B / D |
| `PilaType.heroValue` | `PilaType.swift` | A / B / C |
| `PilaBrandGlyphView(source:size:tint:useMonochromeFallback:)` | `Views_PilaPrimitives.swift` | B / C / D |
| `PilaOrbCandidate(id:role:priority:semantic:faceId:cardId:dedupKey:specificity:rank:)` | `Core_PilaShell.swift` | A / B / C / D |
| `PilaOrb(candidate:role:)` & `PilaAccentRegistry` | `Views_PilaPrimitives.swift` / `Views_PilaContracts.swift` | A / B / C / D |
| `PilaDotRing(layout:diameter:candidate:showsNumeral:)` | `Views_PilaPrimitives.swift` | B |
| `PilaHalftonePath`（有机块面 + ≥18pt 内缩） | `Core_PilaPrimitives.swift` / `Views_PilaPrimitives.swift` | C / D |
| `PilaBarcode`（`01` 补零 + `accentIndex`/`accentColor`） | `Core_PilaPrimitives.swift` / `Views_PilaPrimitives.swift` | A / B |
| `PilaTypeSelector`（悬挂 `●` + `fixedCountWidth`） | `Views_PilaPrimitives.swift` | A / B / C / D |

### Phase 0 Deterministic Verification Commands

```bash
cd /Users/lijiakun/Developer/Keel
swift build && swift test
swiftc -typecheck -target "$(uname -m)-apple-macosx13.0" Sources/*.swift
/usr/bin/python3 -m unittest Tests/test_model_parity.py Tests/test_agent_source_style.py Tests/test_formal_invariants.py Tests/test_analyze_usage.py Tests/test_bug_properties.py
bash scripts/verify_fonts.sh && bash build.sh --skip-dmg && codesign --verify --deep --strict build/Keel.app
sources=(Sources/*.swift); swiftc -target "$(uname -m)-apple-macosx13.0" -warnings-as-errors ${sources:#Sources/main.swift} docs/render_*.swift \
  -framework Cocoa -framework Carbon -framework Security -framework UserNotifications -lsqlite3 -o /tmp/keel-render-v41
/tmp/keel-render-v41 --pila-calibrate docs/pila-reference
/tmp/keel-render-v41 --pila-lint Sources/Views_PilaPrimitives.swift
for m in --themes --classic --dark-instruments; do /tmp/keel-render-v41 $m /tmp/v41-p0/nonpila/${m#--}; done
diff -rq /tmp/p0a-nonpila /tmp/v41-p0/nonpila
```

---

## 3. v4.1 Phase 1 · 四路并行轨道（`--worktree`，文件严格互斥）

**共同规则**

- 每个轨道一个 Swarm worker + 一个 `agy2codex --worktree --model astra --effort high`（Fast OFF），全部从 v4.1 Phase 0 的提交 `HEAD` 切出；
- **严禁修改冻结共享文件**（`Package.swift`、`Theme.swift`、`PilaType.swift`、`Core_PilaPrimitives.swift`、`Core_PilaShell.swift`、`Views_PilaContracts.swift`、`Views_PilaPrimitives.swift`、`Localization.swift`、`UsageStore.swift`、`build.sh`、`Info.plist`、`Tests/test_model_parity.py`、`docs/*.md`）；
- 每个轨道必须把本轨道全部渲染页迁移到 v4.1（移除 KPI `PilaDotNumerals`，改用 T2 / 身份灯 / 数据高亮），并更新各自 `docs/render_pila_*.swift` 中的 fixture；
- 每个轨道在自己的 `workDir` 内独立通过：`swift build && swift test`、`swiftc -typecheck`、5 套确定性 Python 单测、轨道私有 `/tmp/keel-render-v41-<track>` 的 `--pila-lint <track files>`（0 违规）与 `--pila-audit`（PASS），并在 worktree 内提交后保留供 Phase 2 cherry-pick。

---

### Track A · COST + TOK（约 0.9k 行改动）

| 项 | 内容 |
|---|---|
| **Allowed Files** | `Sources/Views_PilaCost.swift`、`Sources/Views_PilaTokens.swift`、`Sources/Views_PilaUsagePrimitives.swift`、`Sources/Views_PilaContractsUsage.swift`、`Sources/Core_PilaUsage.swift`、`Sources/Core_CostDrillDown.swift`、`Sources/Views_Cards.swift`、`Sources/UsageStore_PilaUsage.swift`、`Sources/Localization_PilaUsage.swift`、`docs/render_pila_usage.swift`、`Tests/KeelCoreTests/PilaUsageTests.swift` |
| **只读参考** | `docs/PILA_DESIGN_SYSTEM.md` G1–G8、II-4 至 II-8、III-1、III-2、IV-1 |

**任务清单**

1. **01 COST（III-1）**：
   - 英雄卡头部改为 R5 式两行标题：T `Cost` + T2 `$923.43`（移除 KPI `PilaDotNumerals`）；右侧 `COST // 2026.12` + `lamp` `orbIndigo`（异常时 `orbCoral`）；
   - 免责说明（`API-EQUIVALENT ESTIMATE` / `PUBLIC … RATES`）下沉至英雄卡页脚（S 级，`—` 分隔，不再占用主体登记表行位）；
   - 下半 S5 `.bilateral`：修正首行行框距卡顶精确 `20pt`（移除旧 34pt 底部对齐框），日轴补零 `01..31`；峰值胶囊改用 `accentIndigo` 实色高亮（不再放光点；模型聚焦时仅当聚焦模型在峰值日贡献 > 0 才高亮内胶囊，否则高亮缺位）；
   - MODELS / WORKSPACES 行悬停提级 `ink`（保 Light 4% `hoverWash` ≥ 4.5:1），Esc 4 层退栈与钻取全部保留。
2. **02 TOK（III-2）**：
   - 区块 A（暖纸双联卡）：上半改为 T `Tokens` + T2 `22.6M` + `lamp` `orbMint`；登记表仅保留 `MESSAGES` / `COST` / `SOURCES`；下半次级 S5 顶距 `20pt`、日轴 `01` 补零、无高亮；
   - **新增区块 A2 · R4 缓存条卡（冷纸）**：左 `INPUT CACHE HIT` / 右 `79.4%`（E 级）；通栏 352pt × 9pt S6 斜线轨（上下各 8pt）；单行 S 级页脚（四语短公式：`READ / (READ + UNCACHED)`、`缓存读 ÷ (缓存读+未缓存)`、`快取讀 ÷ (快取讀+未快取)`、`読取 ÷ (読取+未キャッシュ)` + 右 `CLIFF 3 · +$3.30`，完整公式放 `.help`/VoiceOver），高度 `96pt ≤ 104pt`，无灯无标本；
   - **区块 B · Token 矩阵改为暖纸**（实现严格 暖 → 冷 → 暖 纸面交替，无身份灯）：全局最大**实心正值**格用 `accentMint` 高亮（并列按列序再行序）；模型聚焦时转移至该行最大实心正值格，若该行全零或仅 Ø3pt 空心环则高亮合法缺位；行悬停提级 `ink`。
3. **测试与渲染**：在 `PilaUsageTests` 覆盖 `accent` 合法缺位（聚焦模型峰值贡献 0、TOK 聚焦行全空心环）、并列决胜、A2 条卡高度与四语宽度；在 `docs/render_pila_usage.swift` 补齐相应 fixture 并通过 `--pila-audit` 与 `--pila-lint`。

---

### Track B · TIME + PLAN（约 1.6k 行改动，授权内部 2 子 agent）

| 项 | 内容 |
|---|---|
| **Allowed Files** | `Sources/Views_PilaTime.swift`、`Sources/Views_PilaPlan.swift`、`Sources/Views_Time.swift`、`Sources/Views_Plan.swift`、`Sources/Views_PilaTimePlanPrimitives.swift`、`Sources/Views_PilaContractsTimePlan.swift`、`Sources/Core_PilaTime.swift`、`Sources/Core_PilaPlan.swift`（窗口分桶/最紧窗口/去重/异常态）、`Sources/Core_QuotaState.swift`、`Sources/Core_TimeLogic.swift`、`Sources/UsageStore_PilaTimePlan.swift`、`Sources/Localization_PilaTimePlan.swift`、`docs/render_pila_timeplan.swift`、`Tests/KeelCoreTests/PilaTimePlanTests.swift`、`Tests/KeelCoreTests/MultiSourceStateTests.swift`、`Tests/KeelCoreTests/QuotaStateTests.swift`、`Tests/KeelCoreTests/TimeLogicTests.swift` |
| **只读参考** | `docs/PILA_DESIGN_SYSTEM.md` G1–G8、II-4 至 II-8、III-3、III-5、IV-1 |
| **内部并行护栏** | 允许 Codex 内部 `spawn_agent` 最多 2 个子 agent：TIME 子 agent 仅改 `*Time*`，PLAN 子 agent 仅改 `*Plan*` + `Core_QuotaState.swift`；`/root` 统一拥有 `Localization_PilaTimePlan.swift`、`docs/render_pila_timeplan.swift` 与最终构建测试 |

**TIME 任务（III-3）**

1. Week / Month / Year 英雄卡统一改为 T + T2（`Week` / `25.4 HR`、`December` / `82.0 HR`、`2026` / `1080.6 HR`）+ 右上 `lamp` `orbBlue`（移除 KPI `PilaDotNumerals`）；
2. 消除孤儿说明行：Week `DAILY AVG` 改为同行后缀 `6.4HR · ELAPSED DAYS` / `VALID DAYS`；Month 删除多余的 `ACTIVE DAYS` 孤儿行，选中日键名改为 `SELECTED`；
3. 数据高亮（`accentBlue`，历史周期或活跃为 0 时合法缺位）：Week 高亮今日当前小时（0 活跃则回退今日最近活跃小时）；Month 高亮今日面积点（移除紧贴数字的 `•16`，改 E 级日号 + `accentBlue` 点）；Year 高亮今日点；
4. Month 日历列头（MON–SUN）与"日号 + 面积点"严格同轴对齐；修正双联卡下半顶距精确 `20pt`；保留跨月周步进、可点击星期按钮 ≥4.5:1 对比度（悬停提级 `ink`）与 v1.2 #1。

**PLAN 任务（III-5）**

1. **三联小表取代手风琴**：
   - 区块 A（暖纸双联卡）头部 T `Quota`（四语本地化）+ 右侧 `PLAN // 03 SOURCES` + 身份灯（健康 `orbMint` 在右上；EARLY 在主环则 `focalLamp` `orbCoral` 移至该环末点；风险在副联或存在错误/429 则右上 `orbCoral`）；
   - 自适应列数：N=1 直接渲染单来源详情（128pt 双列/2×2，**不渲染无效 `× CLOSE`**）；N=2 两列 112pt；N=3 三列 88pt（严格 112pt 等宽、等高对齐）；
   - 每列拆分上下两个非重叠兄弟区：主区（14pt 品牌字形或单色回退 + 短名 + 档位徽章键 + 点环/异常态 + 窗口名 + RST + PACE/告警键；无窗口时禁用展开）+ 底区独立 `PilaLink`（`→ RETRY` / `→ LOGIN INFO`，≥24pt 高，与展开热区零重叠）；
   - 三列 112pt 异常态使用专用短键与双行布局（如 `(429 · WAIT)` + 下一行 `14M` / `1H 33M`、`(ERROR)` + 短原因最多 2 行），全四语无溢出；
2. **统一分桶、去重与生命周期**：
   - 最紧窗口、跨来源唯一 EARLY 和展开详情卡共用同一 `PilaPlanWindows(summary, isSingleSource:)` 分桶与同一 `now`；
   - `staleExpired` 且 `activeWindows == 0` 时仅展示过期态，禁止由 `usedPercent` 反推剩余额度；
   - 副联按 `(source, window.id)` 严格去重，去重为空则省略副联（彻底消除 Codex 单来源 `REMAINING` 重复卡）；
   - 点击某列在区块 A 下方展开**来源详情卡**（20pt 品牌字形/16pt 矢量回退 + 128pt 全部主窗口 + `× CLOSE`，无灯），复用 `pilaPlanPrimarySource` 并入 Esc 第 ② 层；来源消失或关闭面板时清空，且排除在收起态高度缓存之外；默认与风险出现时均不自动展开；
   - 列悬停提级 `ink`；保留 Codex `LOG/FILE`、`LOGIN INFO` 静态隐藏、429 `retryAt` 倒计时与多行 `rate_limit_reached_type`。
3. **测试与渲染**：更新 `PilaTimePlanTests`、`MultiSourceStateTests`、`QuotaStateTests` 覆盖三联布局、统一分桶、`staleExpired`、`(source, window.id)` 去重、非重叠热区与 Esc 收起；`docs/render_pila_timeplan.swift` 补齐 1/2/3 来源、展开详情、副联风险、三列 429/解码错/未观测四语 fixture。

---

### Track C · LIVE + Black Box（约 1.3k 行改动）

| 项 | 内容 |
|---|---|
| **Allowed Files** | `Sources/Views_PilaSession.swift`、`Sources/Views_Session.swift`、`Sources/Views_SessionReplay.swift`、`Sources/Views_PilaLivePrimitives.swift`、`Sources/Views_PilaContractsLive.swift`、`Sources/Core_PilaLive.swift`、`Sources/Core_Sessions.swift`、`Sources/Core_UIState.swift`、`Sources/Core_LiveTelemetry.swift`、`Sources/Core_Replay.swift`、`Sources/SessionStore.swift`、`Sources/SessionReplayService.swift`、`Sources/Localization_PilaLive.swift`、`docs/render_pila_live.swift`、`Tests/KeelCoreTests/PilaLiveTests.swift`、`Tests/KeelCoreTests/UIStateTests.swift`、`Tests/KeelCoreTests/LiveTelemetryTests.swift`、`Tests/KeelCoreTests/DelegationCollaborationTests.swift`、`Tests/KeelCoreTests/ReplayTests.swift`、`Tests/KeelCoreTests/SessionsTests.swift`、`Tests/KeelCoreTests/PilaV12LiveTelemetryTests.swift`、`Tests/KeelCoreTests/PilaV12ReplayRulerTests.swift` |
| **只读参考** | `docs/PILA_DESIGN_SYSTEM.md` G1–G8、II-4 至 II-8、III-4、IV-1 |

**任务清单**

1. **导航精简与锁宽**：移除 LIVE 页内的 `LIVE / BLACK BOX` 第一行选择器（由 Track D 迁至顶栏右侧）；仅保留一行过滤选择器（`ALL / RUN / WAIT / DONE`），开启 `fixedCountWidth: true`（锁定 `99+` 宽度防止 `9→10` 推移）。
2. **吞吐双联卡（区块 A，`topDeckPt = 136pt`）**：
   - 左半出血 S4 启用 v4.1 R3 有机块面（35–65% 块面占比 + ≥18pt 安全内缩）；流式输出时最新节点放呼吸 `focalLamp` `orbBlue`（`D_outer=32pt`）；
   - 右半（146pt 内宽）：标题改为短名 **`Flow`**（中 `吞吐` / 日 `流量`，完整 `Throughput` 放 `.accessibilityLabel`/`.help`）+ T2 `42.6 T/S`（移除 KPI `PilaDotNumerals`）+ `GLOBAL · N/20` + 状态行；非流式时右上方放静止 `lamp`（思考 `orbBlue`、空闲 `orbMint`）；**彻底移除右半重复的 `primaryPreview` 区块**；精确总高 `136pt`（左对齐、顶对齐，消除未归属居中空隙）。
3. **合并会话登记表 + 单一过滤豁免投影（区块 B，单张暖纸卡）**：
   - 在 `Core_Sessions.swift` / `Core_UIState.swift` 实现单一共享投影 `LiveProjection.buildPilaV41`：保留来源授权过滤，仅对 `primaryPreview` 对应的紧急告警按 **`LiveRowKey` 移动（绝不复制）**至置顶 `ATTENTION` 段第 0 行（若为子委派且父被过滤则透传保留 `parentSessionKey` 与 `[CDX]`）；无紧急告警时不生成 `ATTENTION` 段；
   - 渲染、键盘 `↑↓ / ↔ / ↵` 顺序、`PilaLiveGeometry` 高度计算、`visibleDelegationKeys`、告警光点排名与点击路由复验（`epoch` / `round` / `fingerprint`）全部消费同一份投影；
   - 按设计系统 III-4 精确更新 `PilaLiveGeometry`（`filterStripPt = 38`, `topDeckPt = 136`, `chromeHeight = 174`, 单卡 `65pt` 框架 + 首段 `21pt` / 后续段 `33pt` + 仅获焦点时 `20pt` 键盘提示），确保估算与 `ImageRenderer` 实测误差 `≤ 0.5pt`；
   - 行首来源改用 14pt 品牌字形；最高优先级告警行用 `inline` `orbRose`/`orbCoral` 替换来源字形（本面 ≤ 1 颗）；行悬停提级 `ink`；保留委派/孤儿详情（S3 + `pillKey` + BOOT #6 + Esc 入栈）、等待时长 #7、回放按能力显示。
4. **Black Box**：任务卡实时游标改用呼吸 `focalLamp` `orbBlue`，历史任务右上放静止 `lamp` `orbIndigo`；传输图标改 18pt 厚实 S1；键盘提示仅焦点/悬停时显示；保留 60Hz 播放计时器遮挡停帧、4 阶段细尺 #3、人工等待与键盘擦洗。
5. **测试与渲染**：在 `PilaLiveTests` / `UIStateTests` 新增 `DONE` 过滤下置顶等待子委派的移动去重、点击直达路由与 `0.0pt` 高度精准断言；更新 `docs/render_pila_live.swift` 覆盖流式/思考/空闲/置顶过滤豁免/多告警/空态/Black Box。

---

### Track D · 外壳 / 固定槽页签 / Notch / 页脚 / 门禁收口（约 1.1k 行改动）

| 项 | 内容 |
|---|---|
| **Allowed Files** | `Sources/Views.swift`、`Sources/Views_Common.swift`、`Sources/Views_Menus.swift`、`Sources/Views_PilaShell.swift`、`Sources/Views_PilaNotch.swift`、`Sources/NotchView.swift`、`Sources/NotchController.swift`、`Sources/NotchFullscreen.swift`、`Sources/AppDelegate.swift`、`Sources/Views_Specimen.swift`、`Sources/SpecimenExporter.swift`、`Sources/Core_NotchState.swift`、`Sources/Core_NotchWing.swift`、`Sources/Core_PanelChrome.swift`、`Sources/UsageStore_PilaShell.swift`、`Sources/Localization_PilaShell.swift`、`docs/render_mockups.swift`（外壳与 v4.1 完整门禁/对比图）、`Tests/KeelCoreTests/TelemetryTests.swift`、`Tests/KeelCoreTests/NotchStateTests.swift`、`Tests/KeelCoreTests/NotchWingTests.swift`、`Tests/KeelCoreTests/PanelChromeTests.swift`、`Tests/KeelCoreTests/PilaInteractionTests.swift` |
| **只读参考** | `docs/PILA_DESIGN_SYSTEM.md` G1–G8、II-1、II-2、III-6、IV-1 |

**任务清单**

1. **顶栏重构（`Views_PilaShell.swift`）**：
   - 左侧 3 个来源按钮改用 `PilaBrandGlyphView`（18pt 点阵 / 16pt 单色矢量回退，位于 24×24pt 热区）：选中 `ink` + 底部 `10×1pt` 细线（`y=22.5`）；启用未选中 **`inkQuiet`**（≥4.5:1，悬停提级 `ink`）；停用 `inkFaint`；忙碌用圆心固定在 `(21, 3)` 的 Ø4pt `ink` 角标（100% 在热区内不侵邻）；彻底删除旧 `•-` 标点组合；
   - 右侧上下文在 LIVE 页改为 `● LIVE   BLACK BOX` 牌面切换选择器（取代旧 `3 LIVE`），保留与 `KEEL` 字标 ≥12pt 间距。
2. **固定槽位页签栏（`Core_PanelChrome.swift`、`Views_PilaShell.swift`）**：
   - 重写 `PilaTabLayout` 为按 `(language, tabCount)` 一次性计算的固定槽位：固定 `14pt` 左对齐序号框 + `4pt` 间距 + E 级实测名称宽；LIVE 槽按完整 **`" · 99+"`**（~38pt）预留；`●` 悬挂在 `−10pt` 不占槽宽；
   - LIVE 告警 `micro` 角标覆盖在固定框右上角（不超 `386pt` 内层右缘），不占宽、不推动任何页签；计数 > 99 显示 `99+`；
   - 确保 5 页签、4 页签、计数 `0 / 9 / 99 / 100 / 999`、角标开/关下所有序号与名称 x 起点漂移 `≤ 0.5pt`。
3. **精简页脚与 CJK 格式（`Views_PilaShell.swift`、`Localization_PilaShell.swift`）**：
   - 仅保留更新时间 / 同步态，移除页脚的 `⌘R · ⌘I · ⌘E` 噪声（移入帮助提示）；
   - 新增 `"pilaUpdatedFmt"`（`en: "Updated %@"`, `zh-Hans: "%@更新"`, `zh-Hant: "%@更新"`, `ja: "%@に更新"`），彻底修复 CJK 多余空格且不动 `Localization.swift`；
   - 右侧按钮改用 18pt 厚实 S1 字形（热区 24pt）。
4. **面板根部与 Notch（`Views.swift`、`Views_PilaNotch.swift`、`NotchView.swift`、`Core_PanelChrome.swift`）**：
   - 面板根部 `PilaOrbBudget.grants(for:limit: 4)` 接入 v4.1 预算，同时在面板关闭时自动清空 `store.pilaPlanPrimarySource`（配合 PLAN 展开生命周期）；
   - Notch 收起态左翼改用右上角 Ø3pt `ink` 忙碌点（去下方短横），右翼告警用 14pt 品牌字形；
   - Notch 展开态沿用 `ears.requiresLowerRow(measuredWidth:)` 实测宽下移（含周导航 116.2pt 与 EN LIVE 108.6pt 在 96/112pt 耳宽下移），下移行按 **352pt 居中于 420pt 内层面板**（外窗 `x=52pt`，内层 `x=34pt`），与页签及内容左缘严丝合缝。
5. **完整 v4.1 门禁与对照 harness（`docs/render_mockups.swift`）**：
   - 补齐页签零漂移自动验证（5 选中态 + 4 页签 + `0/9/99/100/999` + 角标开关，校验序号与名称 x 起点 ±0.5pt）；
   - 补齐品牌字形 1×/2× 无标签盲测拼图生成器（`--pila-brand-blind`）；
   - 更新 `--pila-compare` P1–P9 裁剪映射到 v4.1（P1 两行标题+灯+条码、P2 有机块面+前沿灯、P4 TOK A2 缓存条卡、P5 11×11 品牌字形、P9 PLAN 三联小表），并支持生成 v4.0 vs v4.1 同页对比图。
6. **测试**：`PanelChromeTests` / `NotchStateTests` / `NotchWingTests` / `PilaInteractionTests` 覆盖固定槽零漂移、`99+` 4 页签不溢出、Notch 96/112 下移行坐标系、面板关闭清理 `pilaPlanPrimarySource`、品牌状态对比度。

---

## 4. v4.1 Phase 2 · 集成、清理与全量验收门禁（串行，1 人）

### Allowed Files

- 全仓库（限定集成合并、清理废弃过渡代码、补齐 fixture、更新文档截图）。

### 任务清单

1. 按 **D → A → B → C** 顺序 cherry-pick 4 个轨道提交回 `feat/pila-v4`，确认零冲突后立即清理 4 个受管 worktree：
   `agy2codex cleanup --job <D> --job <A> --job <B> --job <C> --worktree-only --force-worktree`。
2. **清理过渡期废弃代码**：
   - 删除 `PilaDotNumerals` 旧 KPI 构造器与 `PilaType.kpiUnit`（确认全仓零引用）；
   - 清理各 `Localization_Pila*.swift` 中不再引用的 v4.0 键（`test_model_parity.py` 零未使用键）；
   - 在 `docs/render_mockups.swift` 中默认开启全部 v4.1 严格门禁（不再需要 `--v41-strict` 开关）：
     - `--pila-lint`：全 15 个 Pila 文件 **0 违规**（含禁止 KPI 点阵规则，仅白名单 `PilaBrandGlyphView` 内部允许单色 `AgentSourceIcon`）；
     - `--pila-calibrate docs/pila-reference`：6 帧全部 PASS（同步校验 `S > 0.12` 中心连通域灯径与 G7 空白率）；
     - `--pila-audit /tmp/v41/light`：全部 Light 2×（含标准 + 增强对比度）fixture PASS——灯数/主卡唯一灯/分角色灯径/`coloredPixels` ≤ 0.02%/空白率/20pt±1pt 顶距/6 套 + 悬停合成态对比度/页签零漂移全部通过；
     - `--pila-brand-blind /tmp/v41/brand-blind`：生成 1×/2× 无标签品牌字形盲测图，交交叉评审（Astra 6.3 High + Neon XHigh）独立识别；若任一品牌识别失败，立即启用 `useMonochromeFallback` 并在审计输出中记录；
     - `--pila-compare /tmp/v41/compare`：生成 P1–P9、`five-pages.png`、`blind-test.png`。
3. **串行工程与回归门禁（安静窗口）**：
   - `swift build && swift test` 全绿；
   - `swiftc -typecheck -target "$(uname -m)-apple-macosx13.0" Sources/*.swift` 零诊断；
   - 5 套确定性 Python 单测全绿；
   - `bash scripts/verify_fonts.sh && bash build.sh --skip-dmg && codesign --verify --deep --strict build/Keel.app` PASS；
   - 非 Pila 回归：`--themes` / `--classic` / `--dark-instruments` 与 `/tmp/p0a-nonpila` 逐字节一致（`diff -rq` 为空）；
   - 能耗与遮挡复核：`AgentSourceStyleTests` 帧率断言（24/30/30）、Black Box 遮挡停帧测试与零实时 `PilaOrbRegistry`/`PilaFaceRegistry`/`PilaAccentRegistry` 开销全部通过。

### Phase 2 Deterministic Verification Commands

```bash
cd /Users/lijiakun/Developer/Keel
swift build && swift test
swiftc -typecheck -target "$(uname -m)-apple-macosx13.0" Sources/*.swift
/usr/bin/python3 -m unittest Tests/test_model_parity.py Tests/test_agent_source_style.py Tests/test_formal_invariants.py Tests/test_analyze_usage.py Tests/test_bug_properties.py
bash scripts/verify_fonts.sh && bash build.sh --skip-dmg && codesign --verify --deep --strict build/Keel.app
sources=(Sources/*.swift); swiftc -target "$(uname -m)-apple-macosx13.0" -warnings-as-errors ${sources:#Sources/main.swift} docs/render_*.swift \
  -framework Cocoa -framework Carbon -framework Security -framework UserNotifications -lsqlite3 -o /tmp/keel-render-v41
/tmp/keel-render-v41 --pila /tmp/v41/light
/tmp/keel-render-v41 --dark-pila /tmp/v41/dark
/tmp/keel-render-v41 --notch-pila /tmp/v41/notch
/tmp/keel-render-v41 --pila-foundation /tmp/v41/foundation
/tmp/keel-render-v41 --pila-audit /tmp/v41/light
/tmp/keel-render-v41 --pila-lint
/tmp/keel-render-v41 --pila-calibrate docs/pila-reference
/tmp/keel-render-v41 --pila-compare /tmp/v41/compare
/tmp/keel-render-v41 --pila-brand-blind /tmp/v41/brand-blind
for m in --themes --classic --dark-instruments; do /tmp/keel-render-v41 $m /tmp/v41/nonpila/${m#--}; done
diff -rq /tmp/p0a-nonpila /tmp/v41/nonpila
```

---

## 5. Codex 规格模板要点（v4.1）

给每个 Phase / Track 的 Codex spec 必须包含以下五节：
1. **Goal**：照抄本文件对应轨道的精确任务列表与验收条件；
2. **UI / Design Tokens & States**：引用 `docs/PILA_DESIGN_SYSTEM.md` v4.1 Final 具体章节，并用 `--image` 附 `docs/pila-reference/*.png`（以及需要的 v4.0 现状截图）；
3. **Allowed Files**：严格照抄本文件表格（零跨轨重叠、严禁碰冻结文件）；
4. **Forbidden Actions**：不 `git push` 或改写历史；不动 `Package.swift` / `Localization.swift` / `UsageStore.swift` 等冻结文件；不降低 `--effort high`；不直接与用户对话；不补造遥测；不在实时 App 路径挂载静态审计 `GeometryReader`；
5. **Deterministic Verification Commands**：运行对应阶段的编译、单测、Python 套件、lint 与 audit 命令。`wait` 输出非空 `repeatedFileEdits` 时必须原样上报 coordinator。
