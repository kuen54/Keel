# Keel Pila 技术规范 · v4.0

> 配套文档：[设计系统 v4.0 Final](./PILA_DESIGN_SYSTEM.md)。设计系统回答"做成什么样"，本文件回答"怎么并行做出来"。
>
> - 基线：`main` @ `62e057d`（tag `v1.2.1`，包含能耗优化 `8e29d30`）。
> - 执行器：`agy2codex`，模型 `gpt-6.3-astra`，`--effort high`，Fast 模式关闭。
> - 编码与修复一律 high effort，`resume` 不得降级。并行轨道用 `--worktree`；只读评审用 `--mode readonly`。
> - 文件归属依据代码地图（`62e057d` 实测）。地图副本位于 `/Users/lijiakun/.gemini/antigravity-cli/brain/e6471fa2-1314-4b3f-966e-742dca9d2d3b/scratch/code-map.md`，Phase 0 将其复制为 `docs/pila-v4/CODE_MAP.md` 入库。

## 0. 仓库硬约束（所有阶段都必须遵守）

| 约束 | 依据 | 对本计划的影响 |
|---|---|---|
| 每个 `Sources/*.swift` 都必须登记在 `Package.swift`：`Core_*` 放 `sources:`，其余放 `exclude:` | `Tests/test_model_parity.py:146-157`、`AGENTS.md` | **只有 Phase 0 可以改 `Package.swift`**。Phase 1 需要的新文件全部由 Phase 0 先建好空壳 |
| `Core_*.swift` 只能依赖 Foundation，用 `Double` 不用 `CGFloat`，不做 I/O | `test_model_parity.py:159-182` | 新增的 `Core_Pila*.swift` 同样遵守 |
| 本地化表目前是唯一的 `let i18n` 字面量；四语键集合与格式符必须一致；所有 `loc("…")` 都必须能解析 | `Localization.swift:25-30`、`test_model_parity.py:184-255` | Phase 0 引入分轨表和查找链，并改写对应测试 |
| AppKit fixture 单独编译 `Core_* + Theme.swift + AGYLogo + AgentSourceGlyph + KeelLogo + AgentGlyphMotionView` | `Tests/test_agent_source_style.py:21-26` | `Theme.swift` 不得引用任何 `Views_*` 或 `PilaType` 的符号 |
| 应用由 `build.sh` 直接调用 `swiftc Sources/*.swift` 编译成单模块，不走 SwiftPM | `build.sh:34-51` | 类型可以在文件间移动；被移动代码用到的 `private` / `fileprivate` 符号要改成 internal |
| CI 在 macos-15 上依次跑：plist lint → py 测试 → `swift test`（Xcode 16+）→ `build.sh` → codesign | `.github/workflows/build.yml` | 每个阶段的验证命令都按这个顺序跑 |
| 能耗基线 | `8e29d30` | 环境动画 24–30Hz（优先 30Hz）、遮挡停帧、`TelemetryAnimationGate` 在不可见时为 0Hz、隐藏面板后停止后台探测。**任何阶段都不得退化** |

## 1. 执行 DAG

```mermaid
flowchart LR
    P0A["P0-A · 机械拆分（行为不变）"] --> P0B["P0-B · 基础与契约"]
    P0B --> A["Track A · COST + TOK"]
    P0B --> B["Track B · TIME + PLAN"]
    P0B --> C["Track C · LIVE + Black Box"]
    P0B --> D["Track D · 外壳 / Notch / 键盘 / 光点分配"]
    A & B & C & D --> P2["Phase 2 · 集成 / 渲染 / 门禁"]
```

| 阶段 | 并行度 | 上游 | 预估改动量 | 交付物 |
|---|---|---|---|---|
| P0-A | 串行，1 人 | `62e057d` | 约 2.5k 行，以搬移为主 | 拆分后的文件结构、分轨本地化、分轨测试、分轨渲染钩子；行为与像素均不变 |
| P0-B | 串行，1 人，可在内部再起 2 个子 agent | P0-A 提交 | 约 2.8k 行 | 字体管线、v4 令牌、`PilaType`、全部 v4 原语、光点分配、Esc 栈、审计 harness |
| A / B / C / D | **4 路并行**，`--worktree` | P0-B 提交 | A 约 3.1k / B 约 3.7k / C 约 3.1k / D 约 2.6k | 各页 v4 实现与各自测试 |
| P2 | 串行，1 人 | 4 个轨道全部合并 | 约 0.8k 行 | 完整 fixture、自动门禁、R1–R6 对照图、清理、文档 |

- 分支：先建 `feat/pila-v4`。P0-A、P0-B 依次提交到该分支，P0-B 的提交作为 Phase 1 所有 worktree 的 `HEAD`。
- Phase 1 各轨道分别在自己的 worktree 中提交；完成并验证后，由 coordinator 按 D → A → B → C 的顺序 cherry-pick 回 `feat/pila-v4`。各轨道文件不相交，预期不会冲突。
- 机器负载：同时最多 4 个重编译 worktree，正好对应 4 个轨道。Track B 最重，允许在 Codex 内部用 `spawn_agent` 起 2 个子 agent，一个负责 TIME，一个负责 PLAN，文件严格不相交，最后由 `/root` 统一构建和测试。
- 计时类基准测试和 120Hz 实机测量**只在 Phase 2 的安静窗口串行执行**，并行轨道只跑功能测试。

---

## 2. Phase 0-A · 机械拆分（行为不变）

**目标**：把共享热点拆成按轨道归属的文件，删除死代码，引入分轨本地化与分轨测试。**不改任何视觉和行为**：v3.6 的渲染结果逐像素不变。

### Allowed Files

| 操作 | 文件 |
|---|---|
| 修改 | `Package.swift`、`Localization.swift`（只改查找链 L25-30）、`Tests/test_model_parity.py`、`docs/render_mockups.swift`、`AGENTS.md`、`docs/STATE_MACHINES.md`（只改路径） |
| 拆分源（保留剩余部分） | `Core_PilaPrimitives.swift`、`Views_PilaPrimitives.swift`、`Views_PilaContracts.swift`、`Core_UIState.swift`、`Core_LiveTelemetry.swift`、`UsageStore.swift`（只放宽访问级别） |
| 新建 Core（登记到 `sources:`） | `Core_PilaUsage.swift`、`Core_PilaTime.swift`、`Core_PilaPlan.swift`、`Core_PilaLive.swift`、`Core_PilaShell.swift`（空）、`Core_CostDrillDown.swift`、`Core_PanelChrome.swift`、`Core_NotchWing.swift` |
| 新建 Views（登记到 `exclude:`） | `Views_PilaUsagePrimitives.swift`、`Views_PilaTimePlanPrimitives.swift`、`Views_PilaLivePrimitives.swift`、`Views_PilaContractsUsage.swift`、`Views_PilaContractsTimePlan.swift`、`Views_PilaContractsLive.swift`、`Views_PilaShell.swift`（空）、`Views_PilaNotch.swift`（空）、`PilaType.swift`（空，P0-B 填充） |
| 新建其他（登记到 `exclude:`） | `Localization_PilaUsage.swift`、`Localization_PilaTimePlan.swift`、`Localization_PilaLive.swift`、`Localization_PilaShell.swift`、`UsageStore_PilaUsage.swift`、`UsageStore_PilaTimePlan.swift`、`UsageStore_PilaShell.swift` |
| 新建渲染钩子 | `docs/render_pila_usage.swift`、`docs/render_pila_timeplan.swift`、`docs/render_pila_live.swift` |
| 新建测试（拆分自现有 `Pila*Tests`） | `Tests/KeelCoreTests/PilaSharedTests.swift`、`PilaUsageTests.swift`、`PilaTimePlanTests.swift`、`PilaLiveTests.swift`、`PanelChromeTests.swift`、`NotchWingTests.swift` |
| 删除 | 死代码（代码地图 §1c）：`PilaCostView`、`PilaTokensView`、`PilaTimeView`、`PilaSessionView`/`PilaLiveDeckView`、`PilaCrosshairMatrix`、`PilaDotStampText`、`PilaSlashTrack`、`PilaPillBarcodeView`、`PilaLedgerBarcode`、`PilaHalftoneFieldView`/`PilaCalendarField`、`PilaDailyColumnChartView`、`PilaTokenMatrixView`、`PilaLiveThroughputStrip`/`PilaThroughputBarsView`、`PilaDayTimelineView`、`PilaCompactArcRowView`，以及只被它们引用的 `*Input` 类型。**每删一项都要编译确认无引用**；Core 中只有测试在用的布局保留，等 P0-B 再处理 |
| 入库 | `docs/pila-reference/`：复制 R1–R6 与 `z_type*.png`，源目录为 `/Users/lijiakun/.gemini/antigravity-cli/brain/bd087e28-33eb-447b-86cf-7e1c376111f1/scratch/`；`docs/pila-v4/CODE_MAP.md` |

### 拆分映射

按代码地图 §2 的行号区间做纯搬移：

1. `Core_PilaPrimitives.swift`：保留 1-183、661-705，作为共享部分。其余搬出：
   - → `Core_PilaUsage`：184-258、929-1302
   - → `Core_PilaTime`：259-413、1649-1900，外加 `Core_UIState` 中的 `PilaTapeOverlay`
   - → `Core_PilaPlan`：706-928
   - → `Core_PilaLive`：414-660、1304-1648
2. `Core_UIState.swift`：
   - `CostDrillDown*`（1678-1866）→ `Core_CostDrillDown`
   - `TabTransitionState`、`PanelHeight*`、`TelemetryAnimationGate` → `Core_PanelChrome`
   - 其余保留，归 C 所有
3. `Core_LiveTelemetry.swift`：1094-1173（Notch 两翼优先级）→ `Core_NotchWing`，归 D；其余归 C。
4. `Views_PilaPrimitives.swift`：
   - 共享的剩余部分（1-540、903-984）保留，并在 Phase 1 **冻结**；
   - `PilaProportionalDotScale` 及矩阵指标 → `Views_PilaUsagePrimitives`；
   - 表盘、陶瓷带 → `Views_PilaTimePlanPrimitives`；
   - `PilaWaitPaperChip` → `Views_PilaLivePrimitives`。
5. `Views_PilaContracts.swift`：只保留 `PilaRenderContext`。各页的 snapshot、actions、router 搬入各自轨道的契约文件，`PilaLiveTPSChannel` 归 Live。
6. **本地化**：`Localizer` 的查找链依次查 `i18n`、`i18nPilaUsage`、`i18nPilaTimePlan`、`i18nPilaLive`、`i18nPilaShell`，都找不到时回退到 en。现有键**暂时留在** `Localization.swift`。

   `test_model_parity.py` 改为解析所有 `Sources/Localization*.swift`，标记正则为 `let i18n\w*: \[AppLanguage: \[String: String\]\] = \[`，并检查三件事：每个文件内四语键集合一致；同一个键不出现在两张表中；所有 `loc("…")` 都能在并集中解析。
7. **`UsageStore`**：Phase 1 期间 `UsageStore.swift` 冻结。P0-A 只把各轨道扩展要用到的 `private` 成员放宽到 internal；新增的存储状态统一在 P0-B 加入。
8. **渲染 harness**：`docs/render_mockups.swift` 保留 main、参数解析、`render()`、`DemoPopover`、`DemoNotch` 和共享构造器，归 D 所有。三个分轨钩子 `renderPilaUsage` / `renderPilaTimePlan` / `renderPilaLive` 由 `renderPila` 调用。头部注释里的编译命令改为包含 `docs/render_*.swift`。
9. **测试拆分**按代码地图 §3：
   - `PilaPrimitivesTests`、`PilaV36PrimitivesTests`、`PilaV12ContractsTests`、`PilaV12TimeCostTokensTests` 按套件分到四个分轨测试文件；
   - `UIStateTests` 403/567/806 → `PanelChromeTests`；
   - `LiveTelemetryTests` 1627 → `NotchWingTests`；
   - 测试内容不改。

### 验收标准

1. `swift build` 与 `swift test` 全部通过，测试数量与拆分前一致（拆分前后各记录一次 `swift test` 用例数）。
2. 全源 typecheck 通过，`/usr/bin/python3 -m unittest discover -s Tests -p "test_*.py"` 全部通过。
3. 用 v3.6 的 `--pila`、`--dark-pila`、`--notch-pila` 渲染全部 fixture，与拆分前的输出**逐像素一致**：拆分前先渲染一份基线存到 `/tmp/pila-v36-baseline`，再用 `cmp` 逐文件比对。
4. `git diff --stat` 只涉及本节 Allowed Files。

### Deterministic Verification Commands

```bash
cd /Users/lijiakun/Developer/Keel
swift build && swift test 2>&1 | tail -5
swiftc -typecheck -target "$(uname -m)-apple-macosx13.0" Sources/*.swift
/usr/bin/python3 -m unittest discover -s Tests -p "test_*.py"
# 渲染一致性检查（zsh）
sources=(Sources/*.swift); swiftc -target "$(uname -m)-apple-macosx13.0" -warnings-as-errors ${sources:#Sources/main.swift} docs/render_*.swift \
  -framework Cocoa -framework Carbon -framework Security -framework UserNotifications -lsqlite3 -o /tmp/keel-render
for m in --pila --dark-pila --notch-pila; do /tmp/keel-render $m /tmp/pila-p0a/${m#--}; done
diff -rq /tmp/pila-v36-baseline /tmp/pila-p0a
```

---

## 3. Phase 0-B · 基础与契约（v4 共享层）

**目标**：交付设计系统 Part I 与 Part II 的全部共享能力，并冻结跨轨道接口。页面视觉仍可以保持 v3.6 的样子，但令牌已经切换到 v4，页面上出现过渡期的混搭可以接受。完成后 Phase 1 不再需要修改任何共享文件。

### Allowed Files

| 操作 | 文件 |
|---|---|
| 修改 | `Package.swift`（如需补登记文件，这是最后一次）、`build.sh`、`Info.plist`、`Theme.swift`、`GPUChartEngine.swift`（只改 `CGMonoFontCache` 与 `CachedCGTextLineStore` 的字体族参数）、`Core_PilaPrimitives.swift`（共享部分）、`Views_PilaPrimitives.swift`（共享部分）、`Views_PilaContracts.swift`、`UsageStore.swift`（只新增存储状态和 Esc 栈）、`Localization_PilaShell.swift`（共享键）、`Tests/Fixtures/AgentSourceStyleTests.swift`、`Tests/test_agent_source_style.py`（编译列表加入新增的纯令牌文件）、`docs/render_mockups.swift`（审计与对照入口）、`Tests/KeelCoreTests/PilaSharedTests.swift` |
| 填充 | `PilaType.swift`、`Core_PilaShell.swift`（光点分配器、Esc 栈的纯逻辑部分） |
| 新建 | `Resources/Fonts/`：`Geist[wght].ttf`、`GeistMono[wght].ttf`、`OFL.txt`、`FONTS.lock`；`scripts/verify_fonts.sh` |

### 交付清单（逐项对应设计系统章节）

**1. 字体管线（G2）**

- 从 vercel/geist-font 的**一个固定发行标签**取两款可变 TTF 和 `OFL.txt`。`FONTS.lock` 记录标签、文件名和 SHA-256；`scripts/verify_fonts.sh` 用 `shasum -a 256 -c` 校验。
- `build.sh` 在创建 bundle 之后、签名之前，执行 `verify_fonts.sh`，再把 `Resources/Fonts/*` 复制到 `Contents/Resources/Fonts/`。
- `Info.plist` 增加 `ATSApplicationFontsPath = Fonts`。
- `PilaType.swift` 提供 `PilaType.register(fontsDirectory:)`，供 harness 和测试以 `.process` 范围注册；同时提供 `isGeistAvailable` 和 `assertFontsResolved()`（只在 Debug 构建生效）。
- 级别 `title / value / quiet / label / emphasis / micro / kpiUnit` 各自返回 `Font`、`NSFont` 以及字距值，数字统一开启等宽数字特性。
- 提供 `PilaType.uppercase(_:language:)`：只对拉丁字符转大写，中日文保持原样。
- 回退链与中日文 cascade 按 G2 实现。缺少箭头字形时，`PilaArrowGlyph` 绘制矢量替代。
- `GPUChartEngine` 的 `CGMonoFontCache` 增加 `family: .sfMono | .geistMono` 参数，缓存键加入字体族；默认值保持 `.sfMono`，Classic / Instrument 不受影响。

**2. v4 令牌（G8）**

- `PilaSurfaceTokens` 重写为 v4 令牌表：Light、Dark、Notch，各自再加增强对比度版本，共 6 套。
- `AGYTheme` 新增 `isIncreasedContrast` 输入，并加入主题缓存键。旧令牌（`signal*`、`risoX`、`ceramicX`、`mintPaperTape*`、`waitChip*`、`*Pill*`）**只为 Classic / Instrument 保留**，Pila 路径中禁用：标记 `@available(*, deprecated, message: "Pila v4")`，并配合 IV-1 的审计脚本拦截。
- `AgentSourceStyleTests.checkPilaPalettes` 改为 v4 规则：
  - 画布色仍为 `0xFDFDFD` / `0x090A0C` / `0x000000`；
  - `ink`、`inkQuiet` 在暖纸、冷纸、画布上 ≥ 4.5:1；
  - `inkMuted` 落在 2.9–3.2:1；
  - 增强对比度下所有文字墨 ≥ 4.5:1；
  - Notch 的增强对比度列也要覆盖。
  
  帧率断言（24 / 30 / 30）保持不变。

**3. 纯 Core 原语**（`Core_PilaPrimitives.swift` 共享部分与 `Core_PilaShell.swift`，配套测试放在 `PilaSharedTests`）

- `PilaBridgeTicketGeometry` v4：缝 16pt、纸桥 26pt；孔距按 II-4 规则重写：`n = floor(L/12) + 1` 个孔均匀分布，间距落在 11–13pt，可用长度不足 2 孔时不画；支持左侧出血。
- `PilaDotGlyphCatalog` 新增 14 个字形（II-8 S1），每个都是 9×9 单点宽笔画。测试断言格子尺寸和非空列。
- `PilaDotStampFont` 新增 KPI 规格：字形集 `0–9 . , $ % : − /`，点距 2.2pt、点径 1.6pt，输出墨界和摘要。表盘规格保持不变，但百分号改为实点（不再描边）。
- `PilaBarcodeLayout` v4（S5），替换旧实现：
  - 槽数取真实天数；`.bilateral` / `.baseline` 两种模式；
  - 极小正值的最小可见高度（3 / 2.5pt）；
  - 真零、缺失、未来分开表示；
  - 独立的标记带（今日点、Cliff 空心环，同日时上下叠放）；
  - 峰值取唯一最大值，并列取最早；全零时无峰值。
  - **标签碰撞**：输入每个候选标签的实测宽度（由视图层通过 `PilaType` 测得后传入纯函数），按今日 > 峰值 > 首日 > 末日的优先级保留。
  - O(1) 命中测试：每个槽拥有整列的互斥区带。
  - 保留现有的 FNV-1a 摘要和聚焦机制。
- `PilaHatchTrackLayout`（S6）、`PilaHalftonePathLayout`（S4，从 `PilaLiveHalftoneMistLayout` 演进而来：单色、≤ 8 个路径节点、支持出血、真实样本数、静默判定沿用 `pilaPresentation`），以及 `PilaCrosshairFieldLayout`（S2）和 `PilaContactBlobGeometry`（S3）的 v4 参数。
- `PilaOrbBudget`（G1 分配器）：
  - 输入：候选数组，每个候选包含 `id`、`priority`（P1–P4）、`semantic`、`faceId`、`dedupKey`、`specificity`。
  - 输出：最多 2 个被授予的 id；同一 `faceId` 最多 1 个；同一 `dedupKey` 只授予 `specificity` 最高者。
  - 结果确定、与输入顺序无关。用性质测试覆盖。
- `PilaEscapeStack`（II-2 第 ② 层）：LIFO，条目为 `(id, ownerTrack, dismiss)`。纯逻辑部分在 Core，提供 `push / remove(id:) / dismissTop() -> Bool`。

**4. 视图原语**（`Views_PilaPrimitives.swift` 共享部分）

- 卡片与布局：`PilaCard` v4（20pt 圆角、22 / 20pt 内边距）、`PilaDuplexCard`（替换 `PilaSplitTicketCard`，支持出血）。
- 交互控件：`PilaTypeSelector<Option>`、`PilaLink`。
- 光点：`PilaOrb`，接收 `candidate:`，只有被授予时才渲染；复用 `PilaGlowDotNSView` 的差异更新和遮挡停帧，帧率保持 24–30Hz。
- 登记表与键：`PilaRegister`（`kv / colon / list / pillKey`）、`PilaBadgeKey`、`PilaAlertKey`。
- 标本：`PilaDotGlyph`（S1）、`PilaHatchTrack`（S6）、`PilaBarcode`（S5）、`PilaDotNumerals`（S7）、`PilaDotRing`（S8）、`PilaDotScale`（S9）、`PilaCrosshairField`（S2）、`PilaContactBlob`（S3）、`PilaHalftonePath`（S4）。
- `PilaStateCard` 和 `PilaSkeletonCard` 改为 v4 写法（II-10）。
- 光点通信：preference key `PilaOrbCandidatesKey` 收集候选；环境值 `\.pilaOrbGrants` 下发授予结果；`PilaOrbRegistry` 供审计读取实际渲染的光点。

  **能耗约束**：候选集合必须是 `Equatable` 的，只在快照变化时更新。TPS 的数值变化不会改变候选；只有"是否正在流式输出"翻转时，候选才会变化。
- 面的登记：`PilaFaceRegistry`（preference key），每个卡片面上报 frame、`kind: .register | .field` 和纸色，供空白率审计使用。

**5. Esc 栈与新增存储状态**：Phase 1 期间 `UsageStore.swift` 冻结，因此 v4 需要的存储状态全部在本阶段一次性加入：

- `let pilaEscape = PilaEscapeStackBox()`：`ObservableObject` 包装的纯逻辑栈。
- `@Published var pilaPlanPrimarySource: AgentSource?`：PLAN 手风琴中用户选中的主来源，只保存在本次运行内。
- `@Published var pilaIncreasedContrast: Bool`：订阅 `NSWorkspace.accessibilityDisplayShouldIncreaseContrast` 及其变更通知，注入 `AGYTheme`。
- 如果预判 C 要把孤儿详情提升进 reducer，那么这部分状态落在 `Core_UIState` 的 `SessionDeckState` 里，由 C 自己修改，不需要在这里预留。

配套视图修饰符 `.pilaEscapeEntry(id:active:dismiss:)`：激活时入栈，失效或视图消失时出栈。三个 Esc 入口的接线由 Track D 完成。

**6. 冻结跨轨道接口**：签名在 P0-B 写成空壳或沿用现有实现，Phase 1 只改实现，不改签名。

| 接口 | 生产方 | 消费方 |
|---|---|---|
| `PilaPlanDeckView(store:)` | B | D（`Views.swift`） |
| `PilaCostRenderedView` / `PilaTokensRenderedView(snapshot:router:focusObservable:)` | A | `Views_Cards`（A 自身） |
| `PilaTimeRenderedView(snapshot:router:)` | B | `Views_Time`（B 自身） |
| `PilaLiveRenderedView(…)` | C | `Views_Session`（C 自身） |
| `UsageStore.pilaStepTimeContext(range:offset:)`、`pilaCanStepTime(range:offset:) -> Bool`，以及时间范围标签 `pilaTimeRangeLabel(range:) -> String`。空壳先沿用现有行为，B 改为可跨月的周步进 | B（`UsageStore_PilaTimePlan.swift`） | D（顶栏导航和 ⌘[ / ⌘]） |
| `PilaLiveGeometry.chromeHeight(hasTopology:)` / `listHeight(budget:hasTopology:)` | C | D（`Views.swift`） |
| `PilaHalftonePathLayout.build(snapshot:…)`、`LiveTPSSnapshot.pilaPresentation` | P0-B / C | D（Notch 迷你半调） |
| `PilaOrbCandidatesKey`、`\.pilaOrbGrants` | P0-B | A / B / C 发布候选，D 在根节点分配 |
| `PilaEscapeStackBox` | P0-B | A / B / C 入栈，D 出栈 |
| `UsageStore.dismissActiveDrillDownIfNeeded()` | A | D。v4 中由 Esc 栈接管，保留该方法作为兼容层 |

**7. 审计与对照 harness**（`docs/render_mockups.swift`，归 D，P0-B 先建骨架）

- `--pila-audit <dir>`：对 `<dir>` 里每张 Light 2× 渲染图连同其侧车 JSON（光点登记和面登记），执行设计系统 IV-1 的自动检查：
  - 光点之外的彩色像素占比；
  - 光点计数；
  - 空白率：前景阈值 40 和 80 两档，距离 6pt，用距离变换在 Swift 中实现，不依赖 Python；
  - 对比度采样。
  
  输出 `audit.json`，任何一项失败则退出码非 0。
- `--pila-calibrate`：用同一算法跑 `docs/pila-reference/` 中的 R1–R6，**必须全部通过**，否则说明算法有误。
- `--pila-compare <dir>`：为配对 P1–P9 生成左右并排图，统一背景、尺度和裁剪方式；同时生成打乱顺序的盲测拼图。
- `--pila-lint`：源码语义审计。扫描范围是 `Sources/Views_Pila*.swift`、`Views_PilaShell.swift`、`Views_PilaNotch.swift`，查找 IV-1 列出的禁用模式；白名单原语由注释 `// pila-lint: allow <rule>` 标注，只允许出现在 `Views_PilaPrimitives.swift` 中。
- 渲染时注册字体：调用 `PilaType.register(fontsDirectory: "<repo>/Resources/Fonts")`，并断言 PostScript 名称正确。

### 验收标准

1. 全部单元测试通过。新增测试覆盖：
   - 光点分配器的性质测试；
   - Esc 栈；
   - S5 的真实天数、极小正值、碰撞和全零；
   - 孔距；
   - KPI 字形；
   - 令牌对比度。
2. `--pila-calibrate` 在 R1–R6 上全部通过。`--pila-lint` 能运行；此时允许报告违规，因为页面还没迁移，但输出格式必须稳定。
3. `bash build.sh` 成功；`codesign --verify --deep --strict` 通过；字体位于 `Keel.app/Contents/Resources/Fonts/` 下且 SHA 校验通过。记录包体增量。
4. Classic / Instrument 的 `--themes`、`--classic`、`--dark-instruments` 渲染结果与 P0-A 的基线逐像素一致。
5. 能耗：`AgentSourceStyleTests` 的帧率断言保持不变；没有引入新的 `TimelineView` 或 display link。

### Deterministic Verification Commands

```bash
swift build && swift test
swiftc -typecheck -target "$(uname -m)-apple-macosx13.0" Sources/*.swift
/usr/bin/python3 -m unittest discover -s Tests -p "test_*.py"
bash scripts/verify_fonts.sh && bash build.sh && codesign --verify --deep --strict build/Keel.app
ls build/Keel.app/Contents/Resources/Fonts && /usr/libexec/PlistBuddy -c 'Print :ATSApplicationFontsPath' build/Keel.app/Contents/Info.plist
# harness（zsh，编译命令同 P0-A）
/tmp/keel-render --pila-calibrate docs/pila-reference && /tmp/keel-render --pila-lint
for m in --themes --classic --dark-instruments; do /tmp/keel-render $m /tmp/p0b/${m#--}; done; diff -rq /tmp/p0a-nonpila /tmp/p0b
```

---

## 4. Phase 1 · 四个并行轨道

**所有轨道的共同规则**

- 每个轨道一个 Swarm worker，一个 `agy2codex` job：`--worktree --model astra --effort high`。
- 规格说明必须包含本节对应轨道的全部条目，并附上设计系统相关章节与参考帧（`--image docs/pila-reference/*.png`）。
- **只能改自己的 Allowed Files。** 共享文件冻结：`Package.swift`、`Localization.swift`、`UsageStore.swift`、`Theme.swift`、共享的 `Core_PilaPrimitives.swift` / `Views_PilaPrimitives.swift` / `Views_PilaContracts.swift`、`PilaType.swift`、`Core_PilaShell.swift`、`test_model_parity.py`、`docs/*.md`。
  - 需要新的令牌时，在自己的文件里写 `extension PilaSurfaceTokens` 的计算属性；
  - 需要新的本地化键时，写进自己的 `Localization_PilaX.swift`；
  - 需要 `UsageStore` 的新逻辑时，写进自己的 `UsageStore_PilaX.swift` 扩展。扩展不能新增存储属性；需要新存储状态时，返回 `need_parent_input`。
- Pila 路径禁止使用 `monoText(`、`.system(`、`AgentSourceIcon(`、`Image(systemName:`，必须用 `PilaType` 和 v4 原语。
- 每个页面都要做三件事：
  - 发布光点候选（`PilaOrbCandidatesKey`）；
  - 登记卡片面（`PilaFaceRegistry`）；
  - 为临时状态入栈 Esc（`.pilaEscapeEntry`）。
- fixture 放在各自的 `docs/render_pila_*.swift` 钩子里。必须覆盖设计系统 IV-2 第 2 条中与本轨道相关的全部状态，加上最长四语文案和最坏计数。
- **验收顺序**：先语法关，再功能关。
  - 本轨道的 fixture 在 `--pila-audit` 下全部通过；
  - `--pila-lint` 对本轨道文件零违规；
  - 然后才是功能测试。
- 评审发现的问题只修 P0。同一模块连续两轮评审或验证失败、或修复引入回归时，停止打补丁，回到模块的不变量重新审视，或上报 coordinator。不得换一个新 worker 绕过这条熔断规则。

### Track A · COST + TOK

| 项 | 内容 |
|---|---|
| Allowed Files | `Views_PilaCost.swift`、`Views_PilaTokens.swift`、`Views_PilaUsagePrimitives.swift`、`Views_PilaContractsUsage.swift`、`Core_PilaUsage.swift`、`Core_CostDrillDown.swift`、`Views_Cards.swift`、`Views_InstrumentCost.swift`（只改 Pila 调用点 1585-1600）、`UsageStore_PilaUsage.swift`、`Localization_PilaUsage.swift`、`docs/render_pila_usage.swift`、`Tests/KeelCoreTests/PilaUsageTests.swift` |
| 只读参考 | 设计系统 G1–G8、II-4 至 II-8、III-0 至 III-2、附录 A 中 COST / TOK 的行；`Views_Cards.swift` 495-529（来源百分比门禁）；`UsageTelemetryLogic.costDeltaPercent`；`Core_PilaPrimitives.swift`（共享部分）中的 S5 布局 |
| 依赖 | P0-B |
| 规模 | 约 3.1k 行 |

**任务**

1. COST 与 TOK 的页内选择行（从卡片内迁出）。
2. 区块 A：
   - 英雄卡上半：T 只放对象名；D 级 KPI；TODAY 时显示对比 7 日均值；来源 `PARTIAL` 标记与百分比门禁；
   - 下半：S5 `.bilateral`（COST）或 `.baseline`（TOK），带标记带、标签碰撞处理、峰值的 Indigo 候选、范围内日期全墨；
   - 悬停与固定、日明细展开区、模型聚焦（实心内胶囊加空心外廓）、今日端点 160ms 收敛（#5）。
3. MODELS 列表：列宽规则；聚焦与取消，取消要接入 Esc 栈。
4. WORKSPACES：`◆` 表示选中工作区占比；近似或截断时显示徽章键；Git 产出与提示；钻取区 Top Sessions，回放链接受可回放门禁约束，AGY 会话显示模型码；钻取的加载、空、失败状态。
5. TOK：
   - 缓存命中斜线轨；
   - CLIFF 与增量降级（#4）；
   - 矩阵：按语言分配列宽和短键表头，允许两行表头；行、格聚焦，包括 Other 目标；费用排序时标注口径；作为复合控件支持方向键和 VoiceOver。
6. `GPUChartEngine` 的 CG 绘字调用改用 `family: .geistMono`。
7. 测试：
   - 迁移 `PilaUsageTests` 中按 v3.6 光阀写的断言，改为 S5 的行为断言；
   - 保留以下行为测试：日均口径、缺失日、聚焦读数、端点过渡、Cliff 明细。

**专项验收**

- 31 天、28 天、全零、极小正值、峰值与今日相邻、TODAY / WEEK 范围、历史月份、来源不完整、Top-5 截断、日语表头。以上每种情况都有对应 fixture，并且通过 `--pila-audit`。
- COST 页最多 2 颗光点，在峰值候选与告警候选之间按分配规则取舍。

### Track B · TIME + PLAN

| 项 | 内容 |
|---|---|
| Allowed Files | `Views_PilaTime.swift`、`Views_PilaPlan.swift`、`Views_Time.swift`、`Views_Plan.swift`、`Views_PilaTimePlanPrimitives.swift`、`Views_PilaContractsTimePlan.swift`、`Core_PilaTime.swift`、`Core_PilaPlan.swift`、`Core_QuotaState.swift`、`Core_TimeLogic.swift`、`UsageStore_PilaTimePlan.swift`、`Localization_PilaTimePlan.swift`、`docs/render_pila_timeplan.swift`、`Tests/KeelCoreTests/PilaTimePlanTests.swift`、`MultiSourceStateTests.swift`、`QuotaStateTests.swift`、`TimeLogicTests.swift` |
| 只读参考 | 设计系统 III-3、III-5、II-10、附录 A 中 TIME / PLAN 的行；`Views_PilaPlan.swift` 90-358（状态行）和 592-770（各来源 ledger）；`UsageStore.swift` 1316-1331、6264-6283 |
| 依赖 | P0-B |
| 规模 | 约 3.7k 行，最重。允许 Codex 内部起 2 个子 agent：TIME 子 agent 负责 `*Time*` 文件，PLAN 子 agent 负责 `*Plan*` 与 `Core_QuotaState`；`UsageStore_PilaTimePlan`、`Localization_PilaTimePlan` 和渲染钩子由 `/root` 统一修改 |

**TIME 任务**

1. 实现 `pilaStepTimeContext` / `pilaCanStepTime` / `pilaTimeRangeLabel`：
   - WEEK 按周步进，可以跨月，跨月时同步更新 `viewingYear` / `viewingMonth`，上限为包含今天的那一周；
   - MONTH 按月，YEAR 按年。
   - 删除卡片内的周步进器。
2. Week：
   - 双联卡；D 级 KPI；日均分母区分 elapsed 和 valid；P4 Indigo 候选；**不画实时活跃呼吸点**；
   - 7×24 单色点场作为复合控件；今日刻口（#1）；
   - 选中日纸带：当前时刻线，标签按实测宽度动态避让，沿用 `PilaTimeNowMarkerLayout`，不硬编码；
   - Esc 入栈清除选中日。
3. Month：日历行高 ≤ 26pt；保留活跃日均、最长时段、选中日读数；点日进入对应周。
4. Year：点场作为复合控件；聚焦月份的淡底；12 个月的 S5 `.baseline`；`PEAK` 徽章键；点月进入该月，点日进入该周。

**PLAN 任务**

1. 手风琴结构：主来源选择规则按 III-5；面板可见期间不自动切换；本次运行记住选择。用户选择属于新的存储状态，必须在 P0-B 中加入；若遗漏，返回 `need_parent_input`。
2. 主来源双联卡：
   - 头部按来源区分（Codex 的 LOG / FILE 与 LOGIN INFO 展开）；
   - S8 点环与 S7 表盘数字（百分号为实点）；
   - 唯一的 EARLY 只在 `ready` 主窗口中选出，配告警键和 Coral 候选；
   - 其他风险各自用文字表达。
3. 副联：7D 行使用 S9；AI Credits；按来源区分的 Extra Usage 语义；隐藏副池提示。
4. 折叠来源卡；异常状态矩阵：未观测、无账号、429（有 `retryAt` 时显示倒计时、不提供重试）、未授权、网络错误、解码失败、`staleExpired`、离线缓存。已有可用快照时，通知不覆盖主表。
5. 测试：迁移表盘与数字的几何断言（v3.6 的面积和墨界规则保留，只改颜色和百分号）；保留 `MultiSourceStateTests` 中的风险排序与布局签名行为测试。

**专项验收**

- TIME：跨月周步进与边界禁用。
- PLAN：三来源同时 429、单来源 4 个窗口、只有 Codex、static render 下 LOGIN INFO 隐藏。
- 四语。
- 主表只有一组，页面高度不超过 820pt 预算，超出部分可滚动。

### Track C · LIVE + Black Box

| 项 | 内容 |
|---|---|
| Allowed Files | `Views_PilaSession.swift`、`Views_Session.swift`、`Views_SessionReplay.swift`、`Views_PilaLivePrimitives.swift`、`Views_PilaContractsLive.swift`、`Core_PilaLive.swift`、`Core_Sessions.swift`、`Core_UIState.swift`（拆分后的剩余部分）、`Core_LiveTelemetry.swift`（拆分后的剩余部分）、`Core_Replay.swift`、`SessionStore.swift`、`SessionReplayService.swift`、`Localization_PilaLive.swift`、`docs/render_pila_live.swift`、`Tests/KeelCoreTests/PilaLiveTests.swift`、`UIStateTests.swift`、`LiveTelemetryTests.swift`、`DelegationCollaborationTests.swift`、`ReplayTests.swift`、`SessionsTests.swift`、`PilaV12LiveTelemetryTests.swift`、`PilaV12ReplayRulerTests.swift` |
| 只读参考 | 设计系统 III-4、附录 A 中 LIVE / Black Box 的行；`Core_Sessions.swift` 4442-4584（`primaryPreview`、`PilaLiveAlert`）；`Views_Session.swift` 142、285-360、495-554、1241-1268；`Core_UIState.swift` 815、968-1062、1353-1376 |
| 依赖 | P0-B |
| 规模 | 约 3.1k 行 |

**任务**

1. 两行页内选择：牌面切换与过滤，过滤可换行。GLOBAL 吞吐不受过滤影响。
2. 吞吐双联卡：
   - `splitFraction` 0.50，左侧出血的 S4；
   - P2 Blue 候选只在流式输出时提出；
   - 右半：T、真实样本数、D 级 KPI、状态行、**唯一的** `primaryPreview`，点击路由沿用 `PilaPreviewTarget`。
   - 重算 `PilaLiveGeometry.topDeckHeight`（约 168pt），以及 v4 的行高和内边距常量，使渲染结果与估算误差 ≤ 0.5pt。
3. 根行与子行：
   - 状态取自 `PilaLiveAlert` 和根状态，通用 WAIT 单独表达；
   - 告警键；P1 光点替换来源字形；等待时长（#7）；CTX 热态用 E 级；
   - 回放链接按能力显示；可点击行高 34 / 24pt。
4. 委派与孤儿详情：
   - S3、`pillKey`、BOOT（#6）、WORKTREE / APP-SERVER 徽章键、按能力显示复制动作；
   - 委派详情（reducer）与孤儿详情（视图本地状态）都要入 Esc 栈。可选：把孤儿详情提升进 `SessionDeckState`，让键盘可达；做了就必须补测试。
5. 空状态使用 S2。
6. Black Box：
   - 任务切换 `‹ 02 / 05 ›` 与事件传输分成两组；目标不可用时为禁用态并附原因；
   - 擦洗；瀑布四态加人工等待（**不当作 GATE**）；
   - 折叠事件组时焦点落在组头；阶段细尺（#3），数据稀疏时回退到文字；
   - 总 Token、KPI 页脚；合成轨费用显示 `—`；
   - 实时游标为 P2 Blue，历史任务为 P4 Indigo。
7. 测试：
   - 迁移点雾的色彩前沿断言，改为单色 S4 的形状与静默断言；
   - 保留 `primaryPreview` 路由、等待追踪、BOOT、阶段细尺、预算、路径灯恢复（`UIStateTests:128`）等行为测试。

**专项验收**

- WAIT 计数为两位数；同时出现 3 条告警：只有 1 颗光点，其余用告警键；子委派告警而父级被过滤；空状态；BLACK BOX 的实时与历史两种任务。
- 列表高度估算与 `ImageRenderer` 实测误差 ≤ 0.5pt，沿用 harness 中现有的 precondition。

### Track D · 外壳 / Notch / 键盘 / 光点分配

| 项 | 内容 |
|---|---|
| Allowed Files | `Views.swift`、`Views_Common.swift`、`Views_Menus.swift`、`Views_PilaShell.swift`、`Views_PilaNotch.swift`、`NotchView.swift`、`NotchController.swift`、`NotchFullscreen.swift`、`AppDelegate.swift`、`Models.swift`、`Views_Specimen.swift`、`SpecimenExporter.swift`、`Core_NotchState.swift`、`Core_NotchWing.swift`、`Core_Telemetry.swift`、`Core_PanelChrome.swift`、`UsageStore_PilaShell.swift`、`Localization_PilaShell.swift`（P0-B 之后由 D 独占）、`docs/render_mockups.swift`（除分轨钩子外的部分）、`Tests/KeelCoreTests/TelemetryTests.swift`、`NotchStateTests.swift`、`NotchWingTests.swift`、`PanelChromeTests.swift`、`InstrumentTests.swift`、`Tests/Fixtures/AgentSourceStyleTests.swift` |
| 只读参考 | 设计系统 II-1、II-2、II-6、III-6、附录 A 中外壳 / Notch / 键盘的行；代码地图 §4(a)(b)(f)(g) |
| 依赖 | P0-B |
| 规模 | 约 2.6k 行 |

**任务**

1. 把 `Views.swift` 与 `Views_Common.swift` 中的 Pila 分支迁入 `Views_PilaShell.swift`，使 `--pila-lint` 的扫描范围完整；把 `PilaChromeTabBar` 和 `PilaTabStrip` 合并成一个实现。
2. 顶栏：
   - 来源字形 16pt，热区 24pt，区分启用、停用、选中、忙碌四种状态，快捷切换保持不变；
   - `KEEL` 字标；
   - 右侧上下文：COST / TOK 按月步进；TIME 调用 B 提供的 `pilaStepTimeContext`；LIVE 显示计数；PLAN 显示档位上下文。
3. 页签栏：按实测内在宽度分配，降级顺序为先去掉序号、再换本地化短键；支持 4 / 5 项；LIVE 未选中时显示告警光点候选（`micro`）。
4. 页脚：v4 写法，四语下实测宽度 ≤ 352pt。
5. **光点分配根节点**：在面板根部收集 `PilaOrbCandidatesKey`，加上外壳自己的候选，调用 `PilaOrbBudget`，把结果写入 `\.pilaOrbGrants`。候选不变时不重算。
6. **键盘**：
   - 三个 Esc 入口（`Views.swift:863`、`AppDelegate.swift:93-96`、`NotchController.swift:268-271`）统一为：`pilaEscape.dismissTop()` → `dismissActiveDrillDownIfNeeded()` → 关闭面板；
   - ⌘[ / ⌘] 在 TIME 页调用 `pilaStepTimeContext`；
   - 方向键在复合图表或选择器获得焦点时由该元素消费，否则交给 LIVE 的 `SessionKeyRouter`（C 所有，D 只负责分发顺序）；
   - Tab 焦点循环。
7. **Notch 收起态**：两翼没有底色；左翼为 `keel` 字形加工作区名；右翼按优先级（告警 → 流式 → 思考 → 完成 → 范围值）显示；迷你 S4 读取 `PilaHalftonePathLayout`；收起态光点预算为 1；状态不能只靠颜色表达。两翼宽度实测逻辑和 `NotchLiveTelemetryWingResolver` 的优先级保持不变。
8. **Notch 展开态**：耳宽公式不变；`compactDate` 下移规则不变；用 v4 令牌；外缘 hairline。
9. `DemoPopover` / `DemoNotch` 与真实外壳同步更新；harness 中审计、对照、lint 的完整实现由 D 完成。
10. 菜单中的 `themeLockedByPilaNote`；Specimen 与 Exporter 的 Pila 分支改用 v4 令牌。
11. 测试：
    - `TelemetryTests`：Pila 锁定预设、圆角 18、colophon；
    - `InstrumentTests`：⌘I 循环；
    - `NotchWingTests`：优先级全序；
    - `PanelChromeTests`：`TelemetryAnimationGate` 在不可见时为 0Hz；
    - 新增：Esc 分层顺序、页签宽度降级、光点根节点分配的集成测试。

**专项验收**

- 4 页签模式；三语以上最长文案；WAIT 两位数。
- Notch 收起的五种状态，以及展开的 60 / 95 / 96 / 112 四档耳宽。
- Esc 的三个入口依次清除：钻取 → 模型聚焦 → 固定日 → 关闭面板。
- 隐藏面板后没有任何动画回调：Instruments 里 Time Profiler 的采样中，不出现 `PilaGlowDotNSView` 的回调。

### 轨道负载均衡说明

| 轨道 | 主要文件规模（行） | 风险 | 均衡手段 |
|---|---|---|---|
| A | Cost 1493 + Tokens 590 + Core 约 450 + 原语约 450 + Cards 约 260 | S5 改造、钻取 | 无 |
| B | Time 1269 + Plan 907 + Core 约 650 + 外壳约 380 + 原语约 600 | 跨月周步进、PLAN 状态矩阵 | Codex 内部 2 个子 agent（TIME / PLAN） |
| C | PilaSession 1082 + Core 约 640 + Sessions/UIState 约 650 + Session/Replay 约 600 | 几何估算、路由 | 无 |
| D | Views 1103 + Notch 约 1360 的一部分 + Common 约 300 + 其他约 400 + 新增 harness | 键盘分层、光点根节点 | P0-B 先把 harness 骨架建好 |

预计墙钟耗时：每个轨道 2–3 个 Codex 轮次，每轮 ≤ 8 分钟或约 120k 上下文。轮次之间的检查点按可独立验收的单元切分。

---

## 5. Phase 2 · 集成、渲染与门禁

### Allowed Files

- 全仓库。限定在集成性质的修改：合并、清理过时的本地化键、更新 `docs/STATE_MACHINES.md` / `AGENTS.md` / `docs/*.png` 截图、补充 fixture。

### 任务

1. 按 D → A → B → C 的顺序 cherry-pick；每合入一个轨道都跑一遍全量验证。
2. 清理 `Localization.swift` 中已不再引用的 v3.6 Pila 键（`test_model_parity` 会检查未使用的键），旧令牌与旧原语只删除确认无引用的部分。
3. 补全设计系统 IV-2 第 2 条的完整 fixture 矩阵，覆盖 Light / Dark / Notch × 增强对比度开关。
4. 运行审计与对照：
   - `--pila-audit` 全部通过；
   - `--pila-lint` 零违规；
   - `--pila-calibrate` 全部通过；
   - 用 `--pila-compare` 生成 P1–P9 并排图和盲测拼图，交给交叉评审（Astra 6.3 High 与 Neon XHigh）打分。
5. 工程门禁（在安静窗口中**串行**执行）：
   - `bash scripts/check.sh --build`；
   - Classic / Instrument 与七套预设逐像素比对；
   - Release 实机 120Hz，交互时主线程 P95 / P99 ≤ 8.33ms；同格零业务重算，扫图零底图重绘，仅 TPS 变化时零列表重评；
   - 隐藏后零动画回调；空闲 CPU 不高于 `v1.2.1` 基线（同一台机器、同样数据，各测 10 分钟）；
   - 字体 PostScript 名称断言，并记录包体增量。
6. 四语、VoiceOver、键盘、减少动态效果走查，输入给 Neon High 端到端走查。

### Deterministic Verification Commands

```bash
bash scripts/check.sh --build
/tmp/keel-render --pila /tmp/v4/light && /tmp/keel-render --dark-pila /tmp/v4/dark && /tmp/keel-render --notch-pila /tmp/v4/notch
/tmp/keel-render --pila-audit /tmp/v4/light && /tmp/keel-render --pila-lint && /tmp/keel-render --pila-calibrate docs/pila-reference
/tmp/keel-render --pila-compare /tmp/v4/compare
for m in --themes --classic --dark-instruments; do /tmp/keel-render $m /tmp/v4/nonpila/${m#--}; done; diff -rq /tmp/p0a-nonpila /tmp/v4/nonpila
```

---

## 6. 写给 Codex 的规格模板要点

Coordinator 或各轨道 worker 给 Codex 写规格时，必须包含以下五节：

1. **Goal**：本节对应轨道的任务列表和专项验收。
2. **UI / Design Tokens & States**：引用设计系统的具体章节号，并用 `--image` 附上参考帧和当前 v3.6 渲染图。
3. **Allowed Files**：本文件的表格，原样照抄。
4. **Forbidden Actions**：
   - 不得 push 或改写历史；
   - 不得修改冻结文件；
   - 不得直接与用户对话，阻塞时返回 `need_parent_input`；
   - 不得加入新的存储状态；
   - 不得补造遥测；
   - 不得降低 effort。
5. **Deterministic Verification Commands**：本文件对应小节的命令。

**评审规格**：使用 `--mode readonly`，只报告新增问题，给出 `file:line`、P0 / P1 分级和最终 Gate Verdict。多个问题有共同根因时，要明确指出结构性根因。

**`wait` 结果中 `repeatedFileEdits` 不为空时**，必须原样报告给 coordinator。
