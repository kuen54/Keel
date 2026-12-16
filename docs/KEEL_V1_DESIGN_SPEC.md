# Keel v1.0 — 产品与视觉交互设计方案

> **状态**：已定稿（待在新仓库 `kuen54/Keel` 按 [KEEL_V1_DEV_PLAN.md](./KEEL_V1_DEV_PLAN.md) 分阶段实施）
> **项目策略**：建立全新独立仓库 **`kuen54/Keel`**，以 **`Keel v1.0.0`** 全新起航；旧仓库 `kuen54/AGYMonitor` 保留完整历史并归档（Archived）挂迁移指引；Keel 提供只读无损导入旧 `AGYMonitor` 历史归档的能力。
> **核心定位**：`Keel — Multi-Agent Telemetry for macOS`（面向多 Coding Agent 与多 Agent 接力的瑞士精密桌面遥测仪）

---

## 1. 背景与第一性原理

在 `AGYMonitor` 的多轮迭代中，产品实质能力已经从「Google Antigravity 专属监控」跃迁为「多 Agent 桌面指挥台」（覆盖 Antigravity、OpenAI Codex、`agy2codex` 实时接力树与 Claude Code）。回顾旧架构暴露的三类根因级错位：

1. **坐标轴倒置**：`Agent` 是全局观测对象（Subject），`Cost / Tokens / Time / Live / Plan` 是观测仪表（Lens）。此前将 Agent 过滤分散在各 Tab 内部（Cost/Tokens 占 26pt 横栏、Time 挤成右侧 4 个胶囊、Live 缺失、Plan 强制全量堆叠），造成视觉疲劳与心智割裂。
2. **身份锚定滞后**：顶部 20pt 黄金位常驻静态无交互的 `AGYMONITOR` 文本；收起态刘海/菜单栏永远渲染 AGY 图标；底层写死 Antigravity 不可关闭，将 Codex 与 Claude Code 视为“附加插件”。
3. **实时并发感知缺位**：在非 Live Tab 下无法一眼分辨究竟是哪几个 Agent 正在运转、是否正在跨 Agent 接力。

**Keel v1.0 的核心解法**：以全新独立品牌 **Keel（龙骨）** 与干净的系统身份重新出发；把顶栏设计为极简纯图标的 **多 Agent 状态与视角控制栏**，彻底消除所有 Tab 内部的重复过滤控件；用**明度（选中）× 专属物理动效（工作）× 角标微点（告警）**三通道正交编码多 Agent 实时状态。

---

## 2. 品牌定位与 Logo 投放规范

### 2.1 品牌命名与多语言
- **应用显示名**：`Keel`（`en` / `zh-Hans` / `zh-Hant` / `ja` 四语统一写作 `Keel`，等宽大写抬头写作 `KEEL`）
- **定位副标**：`Multi-Agent Telemetry for macOS`
- **品牌隐喻**：龙骨（Keel）是船体水下最深、最稳固的脊梁，稳住甲板上高速并行奔跑与接力的多个自治 Agent。

### 2.2 品牌投放铁律（防符号污染）
> **铁律：绝不让「Keel 自己的 Logo」与「各 Agent 的 Logo」在同一行并排出现。**

| 承载位置 | 显示元素 | 设计理由 |
|---|---|---|
| **macOS App Icon / Spotlight / DMG / 系统通知** | **Keel Logo**（Concept 2A） | 系统级独立产品身份 |
| **Notch 收起态左侧 / MenuBar 左侧** | **常驻 Keel Logo** | 无论 0/1/2/3 个 Agent 工作，左侧恒定稳态，**彻底避免宽度抖动与图标频繁换脸** |
| **Specimen 海报印章 / Blueprint 壁纸落款 / `⋯` 关于菜单** | **Keel Logo + `KEEL`** | 品牌签名与导出作品资产 |
| **展开态面板顶栏（启用 ≥ 2 个 Agent）** | **仅显示已启用的 Agent 图标组** | Keel 隐身退居幕后，把最黄金的顶栏 100% 让给干活的 Agent，避免 4 个矢量图标排排坐产生歧义 |
| **展开态面板顶栏（仅启用 1 个 Agent）** | `[该 Agent 动效图标]  KEEL` | 单源无需切换开关，以极细等宽文字 `KEEL` 作抬头，不并排双图标 |

---

## 3. Keel Logo（Concept 2A · Deep Keel Spine K）定稿规格

已选定 **Concept 2A（下探龙骨脊 / Deep Keel Spine K）** 作为 Keel 官方矢量徽标。

### 3.1 核心几何特征
- **结构**：双闭合轮廓构成极克制的瑞士几何 `K`——左侧为向下深探的建筑感**龙骨脊**，右侧为 3:4 倾角的**接力折臂**，两片以平头隔空相对，形成清晰的中心**接力支点间隙**。
- **吃水落差**：左右共用 `y = 12` 甲板基准线；支点略抬至 `y = 47`；右臂下端收于 `y = 82`，左侧龙骨脊自 `y = 73` 前斜收刃直探 `y = 93`（比右臂深出 `11` 单位，清晰呈现“龙骨吃水”张力）。
- **14pt @2×（28×28 px）像素级铁律**：
  - 主脊宽 `5.04 px`、斜臂法向宽 `5.60 px`、接合面高 `3.92 px`、龙骨平底宽 `2.80 px`（绝无 1px 虚尖）
  - 中心接力间隙宽 `2.66 px`，实测第 `10–11` 列（0-based）全高完全透明（`alpha == 0`）
  - 两个子路径均为顺时针、互不重叠，CoreGraphics `.winding` 与 `.evenOdd` 填充逐字节一致

### 3.2 标准 SVG 矢量坐标（`viewBox="0 0 100 100"`，左上原点）
```svg
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">
  <path fill="currentColor" fill-rule="nonzero"
        d="M13 12 L28 12 L28 30 L35.5 40 L35.5 54 L28 64 L28 93 L18 93 L10 73 L10 16 Z
           M45 40 L66 12 L91 12 L70 40 L70 54 L91 82 L66 82 L45 54 Z"/>
</svg>
```
- **主题着色**：纯单色矢量，无缝继承全部 7 套 Studio 主题（`Monolith` / `Google` / `Blueprint` / `Risograph` / `Amber` / `Racing` / `Volt` × Light / Dark / Notch）。

### 3.3 macOS App Icon 规格（`generate_icon.swift`）
- **形态**：macOS 标准 Squircle（`cornerRadius = 0.2237 * size`），**Monolith Dark 游标仪器表盘**风格。
- **构成**：深曜石底板 + 极克制微边框 + 上下边缘精雕游标刻度 + 左右中轴钴蓝长刻度（对齐 `y = 47` 支点线）与右侧钴蓝短刻度（对齐 `y = 82` 右臂底线） + 居中高对比纯白 2A 标志。

---

## 4. 顶栏交互设计：多 Agent 状态与视角控制栏

### 4.1 布局结构（面板宽 `420pt`，Header 高 `20pt`，左右内边距 `14pt`）
```
[多源启用态]  [AGY]  [CDX]  [CC]   (若有接力则在图标间现微桥接)      ◄ DEC 2026 ►
[单源启用态]  [AGY]  KEEL                                           ◄ DEC 2026 ►
```
- **仅展示已启用的 Agent**：未启用的源绝不出现在顶栏（零噪音、不推销）。
- **数据源平权与首次自动发现**：
  - Antigravity / Codex / Claude Code 三者完全平权，设置菜单（`⋯ → Data & Sources`）中均可自由开关（唯一约束：至少保持 1 个启用）。
  - **首次启动无配置时**：只读检测本机存在的 `~/.gemini`、`~/.codex`、`~/.claude`，自动启用检测到的本地 Agent（若全无则默认启用 Antigravity），让纯 Codex 或纯 Claude Code 用户开箱即用。
  - 设置菜单对已检测到本地目录的数据源标注轻量只读 `Detected`。

### 4.2 极简纯图标多选开关规则（零土味选中态）
- **视觉克制**：零外框、零胶囊、零下划线、零 `ALL` 文字按钮。纯靠**墨色/明度阶差**表达选中与否。
- **直接操纵点击逻辑（Toggle）**：
  - 初始默认：**全部已启用源均为亮态（选中）**，下方展示全员聚合数据。
  - **单击亮图标** → 该图标变灰（从当前视角排除）；
  - **单击灰图标** → 该图标点亮（重新纳入当前视角）；
  - **底线防呆**：当仅剩 **最后 1 个亮图标** 时，再次单击该图标 **保持不变（不动）**，并触发一次极轻的触觉限位反馈，绝不允许选 0 个。
  - **进阶效率手势（不打扰普通点击）**：
    - `⌥+Click`（Option-Click）：快速 **Solo**（若当前非仅选中它，则一键仅保留它亮、其余全灰；若当前已仅选中它，则一键恢复全部已启用源全亮）。
    - 快捷键：`⌥1` / `⌥2` / `⌥3` 对应切换第 1/2/3 个已启用源的开关；`⌥0` 一键恢复全亮。
- **Hover 与可访问性**：
  - 鼠标悬停未选中的灰图标时，亮度微升至 `theme.inkSecondary`，手形光标，Tooltip 展示：`"<DisplayName> · <当前占比或实时状态> · Click to toggle / ⌥Click to solo"`。
  - 完整 VoiceOver 标签与键盘 `Return/Space` 激活，保持零系统蓝框规范（`.focusEffectDisabled(true)`）。

### 4.3 三态正交视觉矩阵（过滤 × 工作 × 告警完全解耦）

| 视觉通道 | 状态维度 | 视觉规范 |
|---|---|---|
| **明度 / 墨色通道** | **是否选中** | 选中：`theme.inkPrimary`（100% 锐利墨色）<br>未选中：`theme.inkMuted.opacity(0.42)`（静默灰） |
| **纯 GPU 几何动效通道** | **是否工作** | 空闲：完全静止<br>工作中：**执行该 Agent 专属物理动效——即使处于未选中灰态，依然运转！**<br>（选中态配明亮主题光效；未选中灰态配低饱和银灰微光，眼角可见而不抢主焦点） |
| **角标色点通道** | **是否需介入 / 完成** | 图标右上角 `4.5pt` 微点（带细黑描边隔离）：<br>等待批准/输入 = `theme.signalAmber`；出错 = `theme.signalRed`；已完成未读 = `theme.signalGreen`。<br>**即使未选中也必须显示**，避免漏掉后台阻塞 |

### 4.4 多 Agent 接力微桥接（Relay Micro-Bridge）
- 当实时监测到活跃的跨 Agent 委派（例如 `AGY → Codex` 正在执行 `agy2codex` 任务），且父源与子源均在顶栏可见时：
  - 在两图标之间的间距槽内（`8–10pt`）渲染一条极克制的 `1px` 方向微光脉动指示（自父源流向子源，周期 `1.4s`，纯 GPU 动画）。
  - 鼠标悬停微桥接 Tooltip 显示活跃接力摘要（如 `AGY → Codex · 1 active relay`），点击直接切入 `04 Live` 并滚动高亮该接力任务。

---

## 5. 纯 GPU 物理动效规格（120Hz · 零 CPU · 主题原生）

所有动效均通过 `CALayer` / `CAAnimation` 在 GPU 合成器运行（零后台 CPU 唤醒），严格遵循：**面板不可见即停帧、`telemetryReduceMotion` 降级、`telemetryStaticRender` 强制静止**。

| 标志 | 物理语义 | GPU 实现规格 | 周期与曲线 | 灰态（未选中但工作）调校 |
|---|---|---|---|---|
| **Keel（2A）**<br>*(仅收起态左侧)* | 龙骨定锚、支点交接脉冲 | 左龙骨本体稳固静止；中缝始终透底；左肩与右折臂按序贯极轻提亮（`180ms` 脉波掠过支点） | `2.0s` 循环（含静默停顿），`easeInEaseOut` | 不适用（收起态始终为主体亮态） |
| **Antigravity（AGY）** | 反重力场内部扫光 | `CAShapeLayer` 路径遮罩 + 内部 `CAGradientLayer` 倾斜光带自下而上扫过。**顶栏内取消上下悬浮位移与底影**，守住 20pt 网格基线 | `1.8s`，`linear` | 本体静默灰，扫光带改用低饱和浅银白（`alpha 0.42`） |
| **Codex** | 精密六瓣花结旋转 | 6 重对称花结绕中心 `(0.5, 0.5)` 顺时针匀速慢旋（`transform.rotation.z` 从 `0` 到 `-2π`） | `5.2s` / 圈，`linear`（机械表擒纵轮质感，绝不急促） | 本体静默灰，保持同等匀速慢旋（光感降暗、动势清晰） |
| **Claude Code** | 星芒中心能量放射 | 星芒路径作遮罩，内部 `CAGradientLayer(.radial)` 同心光环从圆心向 8 射线尖端缩放扩张并淡出（`scale 0.15 → 1.45` + 尾段 `opacity → 0`），不溢出 14pt 边界 | `2.0s`，`easeOut` | 本体静默灰，径向光波改用柔和银灰微脉冲（`alpha 0.40`） |

- **Reduce Motion 降级**：四者统一降级为极缓慢的静态透明度微呼吸（`0.62 ↔ 1.0`, `2.6s`），零位移、零旋转。

---

## 6. 五大 Tab 对全局 `activeSources` 的统一响应契约

1. **01 Cost & 02 Tokens**
   - **彻底移除** 26pt 的 `UsageSourceFilterStrip`（面板立省 26pt 垂直空间，消除双层下划线）。
   - **占比信息保留**：当 `activeSources.count >= 2` 时，在 Hero 副行保留一条极轻只读遥测比例注记（例如 `AGY 62% · CDX 31% · CC 7%`，含缺失源琥珀点提示），零按钮外观。
   - **主题单源晋升**：当 `activeSources.count == 1` 时触发 `theme.forActiveSources`（单一源主模型晋升为 `theme.accent`）；当 `activeSources.count >= 2` 时保持多源区分色板。
2. **03 Time**
   - **彻底移除** `TimeToolbar` 右侧 4 个小胶囊 `ALL / AGY / CDX / CC`。
   - `TimeToolbar` 回归纯粹的三等分 `WEEK | MONTH | YEAR` 精密刻度条；所有周/月/年区间严格按 `activeSources` 做 UTC 区间并集投影与重叠去重。
3. **04 Live & Black Box**
   - Live 会话列表与 Radar 严格响应 `activeSources` 过滤；顶栏右侧 `LIVE N` 同步反映过滤后的活跃会话数。
   - **多 Agent 接力穿透保留原则**：当父会话 `P`（如 AGY）正在委派子任务 `C`（如 Codex），且用户顶栏**排除了 AGY、仅保留 Codex** 时，不能因为父会话被过滤而把正在干活的 Codex 子任务藏起来——该子任务依然可见，并以轻量 `via AGY` 上下文角标呈现（仍保留 `Parent ↗`、`Codex ↗` 与 Black Box 回放入口）。
   - Black Box 历史任务列表按 `activeSources` 过滤（含作为委派子任务参与的历史任务）。
4. **05 Plan**
   - 当 `activeSources.count >= 2` 时，按所选源维持 Flat Stacked 堆叠视图（仅堆叠当前选中的源）。
   - 当 `activeSources.count == 1` 时，仅聚焦展示该单一源的精细配额（不显示多余多源分割带，空间更舒展）。

---

## 7. Notch 收起态与 MenuBar 规范

### 7.1 左侧：常驻 Keel Logo
- 收起态 Notch 左侧与 MenuBar 左侧**永远渲染 Keel Logo（2A）**，宽度恒定不抖动。
- **驱动信号**（全局全已启用源，不因过滤盲视后台）：
  - 任一已启用 Agent 工作中 → Keel Logo 执行忙碌微脉动效；
  - 任一已启用 Agent `waiting` / `error` → 右上角 `5pt` 琥珀/红点；
  - 任一已启用 Agent `doneUnseen` → 右上角 `5pt` 绿点；
  - 全部空闲 → Keel 静立。

### 7.2 右侧：数值遵循 `activeSources` + 非全选极轻归属提示
- **动态优先层**：
  - **告警穿透（最高优先级）**：无论触发源是否被顶栏过滤（哪怕灰着），一旦触发 `WAIT / ERR`，右侧立即弹出 `[触发源图标] WAIT · tool ↗` 或 `ERR ↗` 告警 Wing，绝不漏报。
  - **实时流式 TPS / 思考态 / 完成态**：按原有优先级展示（完成态自带触发源图标）。
- **日常静默数值层（`.fallbackValue`，如今日/本月花费、Tokens、时长、配额）**：
  - 数值严格按当前 `activeSources` 计算（与展开态 100% 所见即所得）。
  - **全选态（`activeSources == enabledSources`）**：纯净裸显数值，零多余图标（例如 `$18.4`）。
  - **非全选过滤态（`activeSources ⊂ enabledSources`）**：在数值紧左侧附带极轻归属提示：
    - 仅选中 **1 个源**：显示 `10pt` 单色 `AgentSourceIcon`（低对比 `inkSecondary`）+ `4pt` 间距 + 数值，例：`[CDX标] $4.2`；
    - 选中 **2 个源（如 2/3 子集）**：并排显示 2 枚 `9pt` 单色微标（间距 `2pt`，`inkSecondary`）+ `4pt` 间距 + 数值，例：`[AGY][CDX] $14.1`（MenuBar 超窄或未来扩展超过 2 枚时自动降级为极轻 `2/3` 等宽角标）。

---

## 8. 旧 `AGYMonitor` 用户的无损迁移体验

- Keel 作为独立新 App 使用独立的 `com.kuen54.Keel` 身份与存储目录，**永不修改、不删除、不污染**用户原有的 `AGYMonitor` 数据。
- **只读一次性导入**：首次启动 Keel 且 `Keel/archive/` 为空时，若探测到本机存在 `~/Library/Application Support/AGYMonitor/archive/`，自动提供温和的无损导入提示（且随时可在 `⋯ → Data & Sources → Import history from AGYMonitor…` 幂等触发），将历史月度归档安全合并进 `Keel/archive/`，并可继承原语言/主题/展示模式偏好，绝不双计、绝不回写旧目录。

---

## 9. 验收标准与体验红线

1. **视觉克制**：顶栏无任何选中框/胶囊/下划线；7 套 Studio 主题 × Light/Dark/Notch 全部保持双墨色体系纯度，零系统蓝 focus ring。
2. **像素清晰**：Keel 2A 标志在 `28×28 px`（`14pt @2x`）下中缝全透明、底宽 ≥ `2.2px`、`.winding == .evenOdd` 逐字节一致。
3. **三态正交**：灰态（未选中）Agent 工作时动效清晰可见但不刺眼；灰态 Agent 触发 `WAIT/ERR` 时顶栏角标与收起态刘海均穿透报警。
4. **性能零退化**：面板隐藏时所有 `CALayer` 动效完全停止（0% 后台 GPU/CPU 唤醒）；120Hz ProMotion 悬停零掉帧；零 `.py` 文件打入 `Keel.app`。
5. **全新纯净身份 + 无损旧史导入**：零 `AGYMonitor` 历史目录/Bundle ID 残留，同时老用户一键导入历史归档零丢失、零双计。
