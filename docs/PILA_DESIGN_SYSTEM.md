# Pila Design System — Keel Visual Style Specification (v2.1)

> **状态**：v2.1 终稿（经 `gpt-6.3-astra (high)` 两轮像素级与架构级只读评审，已清零全部 P0 & P1 问题）
> **目标风格名**：`Pila`（`TelemetryVisualMode.pila`）
> **视觉母本**：`@rafcespedes` — *more PILA micrographics and artifacts*（2026-12-15，6 组 1080×1080 原画帧：`01_icons` / `02_sending` / `03_path` / `04_llms` / `05_tidewatch` / `06_ledger`）
> **核心定位**：**轻硬件模切小票与微图形标本系统（Die-Cut Artifact & Micrographic Card System）**——锁定专属策划级色板（**禁用 7 套 Theme Preset 选择**），与 Keel 的 `Classic` 与 `Instrument` 形成结构、材质、排版、图形与色板五个维度的代差。

---

## 0. 三层设计规范原则（防绝对值混用）

为了避免将“1080px 原画展板”与“420pt 高频桌面工具”生硬混为同一套绝对数值，本规范严格分为三层：

1. **Layer 1 · 原画实测基线（Reference Ground Truth）**：严格记录 6 帧 1080×1080 原图的像素测量事实，仅用于视觉校准与回归对照。
2. **Layer 2 · 按模板归一化几何（Template-Normalized Proportions）**：各模板（Icons / Sending / Path / LLMS / Tidewatch / Ledger）各自拥有独立宽深比、留白节奏与模切比例，**不共用单一缩放系数**。
3. **Layer 3 · Keel 420pt 实装与可读约束（Production Adaptation & WCAG Floor）**：落入 `420pt` Popover 与物理 `Notch` 后，一切可读文字与告警徽标必须满足 **WCAG AA ≥ 4.5:1** 对比度，同时守住 Keel 多源平等、告警穿透、窄耳退让与零状态回退铁律。

---

## 1. 三种 Visual Style 的正交区分度

| 维度 | `Classic` | `Instrument` | `Pila`（本规范） |
|---|---|---|---|
| **产品隐喻** | 清晰高效的工具表 | 瑞士测绘局精密仪盘 / 地质蚀刻图版 | 激光模切状态小票 / 协议凭证 / 轻硬件卡片 |
| **主题策略** | 7 套 Studio Theme 自由换 | 7 套 Studio Theme 自由换 | **风格锁定专属色板**（仅自动适配 Light Paper / Dark-Notch Matte，禁用 Theme Preset） |
| **底板与容器** | 通栏 1px 发丝线、直角矩形、纸噪点 | 十字准星发丝线、`1.5pt` 微圆角、高密度平铺 | **净白/纯黑底板 + 大圆角无描边浮卡 + 双深槽中央纸桥双联卡（Die-Cut Bridge Ticket）**；零纸噪点、零通栏表格线 |
| **排版语法** | 全等宽体系 | 全等宽体系（+ 斜体衬线图注） | **软硬反差**：几何无衬线标题/Hero 数字 × 全大写等宽元数据 × `5×7` 离散点阵印章 |
| **信号克制** | 实心几何点 / 方框徽标 | 实心点 / 菱形 / 瞄准框 `[ ]` / 同心环 | **单卡主信号 ≤ 1 颗柔焦磨砂 LED**；默认图形与节点全部无彩石墨，仅活动端点与必要告警亮色 |
| **核心微图形** | 柱状图 / 进度条 / 热力方格 | 地形脊线 / 岩芯剖面 / 极坐标表盘 / 等高线 / 雷达 | **`9×9` 双层点阵微标** / **8 十字中央灯阵** / **全出血 Halftone + 粗白 Path 折线** / **Metaball 双圆粘连桥** / **斜线轨道** / **错落圆角条形码** |

---

## 2. Layer 1：原画 6 帧像素级实测基线

以下数值经 Python PIL/NumPy 直接对 6 张 1080×1080 关键帧拟合实测得出：

| 原画帧 | 卡片实测尺寸 (px) | 画布 / 纸面色 | 实测外圆角 (px) | 主墨色（中位 / 最深） | 关键几何与细节实测 |
|---|---|---|---|---|---|
| `01_icons` | `768 × 380` | `#FDFDFD` / `#E9ECEF`（冷雾） | `~24.0px` | `#4A4C50` / `#3C3E42` | 3×7 网格；每个图标是 **`9 × 9` 双层点阵**（步距 `4.8–5.0px`：全格浅灰底点 `~2px` + 前景深石墨点 `~4px`，`CUBE` 占满 9 行） |
| `02_sending` | `482 × 506` | `#FDFDFD` / `#EEECE8`（暖纸） | `~23.3px` | `#515049` / `#3B3835` | **上下双联纸桥卡**：缝在 `y=581–602`（槽高 `22px`），**中央实纸桥宽 `32px`（`x=524–555`）**，桥左右各 12 颗稀疏点列（单侧覆盖约 `71%` 槽长，不穿过实纸桥）；左上 **8 个 `+` 十字围住中央蓝灯（中心无十字）**；蓝灯半峰径 `~16px`、10% 径 `~30px`（`#71A0F5`）；下联两圆近等径 `R ≈ 22.5px`（直径 `45px`）、圆心距 `~82px`（`3.65 × R`）、全颈宽 `~17px`（半颈宽 `≈ 0.36 × R`）+ 两白孔（直径 `~6px`, 半径 `≈ 0.13 × R`）+ 冒号对齐 KV |
| `03_path` | `762 × 348` | `#FDFDFD` / `#E9ECEF`（冷雾） | `~24.2px` | `#56585B` / `#36383C` | **左右双联纸桥卡**：**中央实纸桥高 `32px`（`y=524–555`）**，桥上下各一段点列；左联 Halftone **全出血至左/上/下裁切边**，密区实测 `~#A6ACB4`；前景白色折线宽 `~6–7px`，节点白环外径 `~20px`、石墨中心 `~6px`；仅当前端点与右联标题旁共 **2 颗同色玫瑰红灯（`#FA8198`）** |
| `04_llms` | `764 × 200` | `#FDFDFD` / `#EEECE8`（暖纸） | `~24.2px` | `#504D49` / `#413E3B` | 单条长凭证卡；左侧 `9×9` 双层点阵 `@ {}`；中部 **71 条细斜线**（步距 `9.6px`、高 `13px`）；右上薄荷灯（`#5BD0B5`）；右下 `200 OK` 为 **`~5×7` 离散逐点断开字模**（两个 `0` 中心含单点，非连续描边） |
| `05_tidewatch` | `416 × 532` | `#FDFDFD` / `#E9ECEF`（冷雾） | `~24.5px` | `#505257` / `#3C3E44` | 竖版档案卡；强留白节奏（标题距左 `~93px`、距顶 `~101px`，双行标题后 `~47px` 出现短横线 `—`）；大号珊瑚红灯（`#FB8476`，半峰径 `~26px`、10% 径 `~44px`）；字段**无冒号**；底部 5 枚极细椭圆胶囊 `(REF)(KEY)(FP)(GEN)(KEPT)` |
| `06_ledger` | `709 × 287` | `#FDFDFD` / `#EEECE8`（暖纸） | `~24.7px` | `#514F49` / `#3E3D36` | **左右双联纸桥卡**：**中央实纸桥高 `32px`（`y=524–555`）**，桥上下对称深槽 + 两段独立点列；左联顶部靛蓝灯（`#8689EB`）距标题 `~76px`，两联分割线不共线；右联顶部 **16 根等高（`~26px`）错落宽（`8–17px`）且不等距的粗胶囊条码**；左下微图形为与 `04_llms` 同款的 **`{}` braces** |

---

## 3. Color, Surface & WCAG 对比度契约（Layer 3 锁定色板）

Pila 锁定独立色板，忽略 `TelemetryThemePreset`（7 套主题预设在 Pila 下全局锁定）。以下**全部可读墨色与信号色均经 sRGB 相对亮度公式校验 ≥ 4.5:1**：

### 3.1 表面与五层墨色分工（严禁将装饰墨用于可读文字）

| Token 角色 | Light Paper（Popover 浅色） | Light 对比度校验 | Dark / Notch Matte | Dark 对比度校验 | 严格使用边界 |
|---|---|---|---|---|---|
| `canvas` | `#FDFDFD` | — | `#090A0C`（Popover）/ `#000000`（Notch） | — | 面板净底板与槽距负空间 |
| `cardWarm` | `#EEECE8` | — | `#181715` | — | 暖纸卡片（Cost / Tokens / Sending / Ledger / Plan-A） |
| `cardCool` | `#E9ECEF` | — | `#16181C` | — | 冷雾卡片（Path / Time Halftone / Models / Plan-B） |
| `cardElevated` | `#F6F5F2` | — | `#222327` | — | 悬停行/轻胶囊交互反馈面 |
| **`inkPrimary`** | `#3A3B3E` | vs 暖 `9.7:1` / 冷 `9.6:1` | `#E4E5E7` | vs 暖 `14.1:1` / 冷 `13.9:1` | 主标题、Hero 数字、选中态、前景点阵（**禁纯黑 `#000000`**） |
| **`inkSecondary`** | `#4E5054` | vs 暖 `7.0:1` / 冷 `6.9:1` | `#B2B5BC` | vs 暖 `8.7:1` / 冷 `8.6:1` | 常规正文、次级值、未焦点活跃行 |
| **`readableMetaInk`** | `#5C5F65` | vs 暖 `5.4:1` / 冷 `5.4:1` / 白 `6.4:1` | `#9196A0` | vs 暖 `6.0:1` / 冷 `5.9:1` | **所有 8–9.5pt 可读元数据**：未选 Tab、索引编号 `01..09`、时间戳、Reset 倒计时、KV 键名 |
| **`decorativeInk`** | `#9A9DA0`（暖 `#A09F9A`） | 仅装饰（`2.3:1`） | `#696D75` | 仅装饰（`3.4:1`） | **严禁用于任何可读文字！** 仅用于 `9×9` 点阵底网、空斜线底纹、非文字装饰符 |
| `hairline` | `#CAC9C4`（暖）/ `#C6C9CC`（冷） | — | `#FFFFFF` @ `10%` | — | 卡内 `0.75–1pt` 分割线与椭圆胶囊描边 |
| `perforationDot` | `#B8B7B2`（暖）/ `#B5B9BE`（冷） | — | `#FFFFFF` @ `18%` | — | 纸桥两侧负空间槽外点列 |
| `halftoneDense` / `Sparse` | `#A6ACB4` / `#C5CAD1` | — | `#8E97A8` / `#3C424E` | — | Path 与 Time Halftone 变径圆点（确保白线在稀疏区仍可辨） |
| `pathStroke` | `#FFFFFF`（+ `0.5pt` `#8F959E` @ `18%` 外柔边） | 密区强对比 | `#E8ECF4`（+ 暗柔边） | 密区强对比 | Path 粗折线与节点空心白环 |
| `barcodeFill` | `#464542`（失焦 `35%`） | — | `#C9CACD`（失焦 `32%`） | — | 默认全无彩石墨条形码 |

### 3.2 柔焦 LED、可读信号文字与实心徽标彻底三分（防职责冲突）

1. **柔焦磨砂灯珠（`PilaGlowDot`）**：保留原画低侵略性粉彩核心（仅作光斑渲染，不承担文字或实心徽标底色职责）：
   - `glowBlue`（`#71A0F5` Light / `#6FA3FF` Dark）：**仅用于 Running / Sending 活跃运转态**（含 MenuBar/Notch 忙碌脉动；空闲态 MenuBar Keel Logo 使用 `inkPrimary` 无彩石墨，绝不滥用 `glowBlue`）
   - `glowIndigo`（`#8689EB` Light / `#8C8FF7` Dark）：**统一用于所有静态数据主卡标识（Cost / Tokens / Time 主卡灯）**
   - `glowMint`（`#5BD0B5` Light / `#4EDBB9` Dark）：**仅用于 Done / 200 OK / Plan 已观测健康态**
   - `glowCoral`（`#FB8476` Light / `#FF8373` Dark）：**仅用于 Waiting / Plan 配额预警 / Needs Attention**
   - `glowRose`（`#FA8198` Light / `#FF6E88` Dark）：**仅用于 Error / 致命阻塞 / Live 实时错误端点**（正常高产峰值一律用 `inkPrimary` 或 `glowIndigo`）
2. **可读信号文字（`signalText` — 绑定至 `AGYTheme.signal*` 供全库文字消费，全部 ≥ 4.5:1）**：
   - `signalTextBlue`：`#1E54C8`（Light vs `#FDFDFD` `6.6:1`）/ `#8AB4FF`（Dark vs `#000000` `10.1:1`）
   - `signalTextMint`：`#0F6F58`（Light vs `#EEECE8` `5.1:1`）/ `#5FE3C1`（Dark vs `#000000` `13.2:1`）
   - `signalTextAmber`：`#9A4D00`（Light vs `#EEECE8` `5.1:1`）/ `#FFB85C`（Dark vs `#000000` `12.0:1`）
   - `signalTextRed`：`#B5233E`（Light vs `#EEECE8` `5.6:1`）/ `#FF8A9D`（Dark vs `#000000` `9.2:1`）
3. **高危实心徽标独立配色对（`alertPillBg / alertPillFg` — 专供 Notch Wing 与 Live 实心徽标，与文字色完全解耦）**：
   - `errorPill`：底色 `#C22D48` + 前景 `#FFFFFF`（实测 `5.58:1` ≥ AA）
   - `waitingPill`：底色 `#F5A623` + 前景 `#181715`（实测 `8.84:1` ≥ AAA）
   - `donePill`：底色 `#28B894` + 前景 `#141517`（实测 `7.29:1` ≥ AAA；或在 Notch 沿用黑字配 `#1B8E72` = `5.16:1` ≥ AA，**严禁在 `#1B8E72` 上放白字**）

### 3.3 单卡主信号预算铁律（反“圣诞树彩灯”）

严格忠实于 `03_path` 与 `02_sending` 的克制感：
- **每张卡片最多 1 颗主柔焦 LED**（唯一允许的例外是 `03_path` 范式：左联当前活动端点 + 右联标题旁共 2 颗**同色**呼应灯）。
- **无彩默认态**：Path 历史节点用石墨芯（`inkPrimary`）、Barcode 柱全用 `barcodeFill`、Plan 斜线轨道已用/剩余用 `inkPrimary` 与 `decorativeInk`（**严禁把整条斜线涂成大面积红/橙，也严禁每条配额轨道都挂一颗灯**；单张 Plan 源卡仅右上角 1 颗源级健康灯，且当该源处于 `unobserved / loading / noAccount / staleExpired` 时**显示静默灰点或隐藏灯珠，严禁显示健康绿灯**）。
- **状态双编码**：所有 `WAIT / ERR / DONE` 状态除灯珠或微色外，必配文字或几何标（如 `WAIT` / `ERR` / `200 OK` / 椭圆标签），保障色弱可访问性。

---

## 4. Typography（按模板分层的软硬反差排版）

| 层级 | 字体族 | 实装字号 / 字重 | Tracking | 使用与模板留白规则 |
|---|---|---|---|---|
| **Artifact Title** | `.system(design: .default)`（SF Pro） | `16–18pt` / `.medium` | `-0.3pt` | `Sending`、`Path`、`Ledger`、`Cost`、`Tokens`、`Plan`；模板头留白分档（见 §5.1） |
| **Hero Value** | `.system(design: .default).monospacedDigit()` | `26–28pt` / `.medium` | `-0.6pt` | `$2,511.44`、`1.6B`、`36.2h`（小数部分 `15pt` `inkSecondary`） |
| **Dot-Matrix Stamp** | **纯矢量 `5×7` 离散圆点字模**（非 CoreText 描边） | 格高 `14–16pt`（`0` 含中心点） | 字符间距 `2.5pt` | 复刻 `04_llms` 右下 `200 OK`——用于 Plan 主窗口状态印章（如 `78%` / `OK` / `LOW`）；**同步在旁侧/上行提供清晰等宽可读文本，并设置 `.accessibilityLabel` 为标准数值** |
| **Section Route** | `.monospaced` | `8.5–9pt` / `.medium` | `+0.8pt` | 全大写 `readableMetaInk`：`COST.LEDGER // 2026.12`、`EVENTS.TS // LIVE` |
| **KV Meta / Label** | `.monospaced` | `8.5pt` / `.regular` | `+0.5pt` | 统一使用 `readableMetaInk`（≥ 5.4:1）；**冒号对齐 `KEY : VALUE` 仅用于 Sending 物理/明细联；Tidewatch 与 Ledger 卡片保持无冒号双列/三列对齐** |
| **Tabular Row** | `.monospaced.monospacedDigit()` | `9.5–10pt` / `.medium` | `0pt` | 两位序号 `01..09` + 数据值；长工作区名中间截断（`.truncationMode(.middle)`）+ Hover Tooltip 全名 |
| **Oval Pill Tag** | `.monospaced` | `7.5pt` / `.medium` | `+0.4pt` | 高 `13pt`、`0.75pt` `hairline` 椭圆细框、字色 `inkSecondary`：`(CRB)` `(CTX 18%)` `(VIA AGY)` |

---

## 5. Layer 2 & Layer 3：核心几何与六大微图形原语（像素级校准）

### 5.1 卡片容器与分模板留白节奏
- 面板净宽 `420pt`，左右外边距 `12pt` → 卡片宽 `396pt`，卡片间槽距 `8pt`；
- **外圆角按模板比例实装**：常规全宽卡片 `13pt`（严格对应原画 `~24px @ 764px` 缩至 `396pt` 的 `12.4–13pt`）；紧凑半宽/竖版档案卡 `14–15pt`（对应 `416–482px` 卡片相对更圆润的体感），全部采用 `style: .continuous`；
- **分模板留白（不搞千卡一律紧贴左上角）**：
  - **Ledger 风格卡（Cost / Tokens 上联）**：顶部放小光斑与路线标，留出 `10–14pt` 呼吸间隙再起无衬线标题与 Hero 数字；双联若分左右，两联分割线错位不强行共线；
  - **Tidewatch 风格卡（Model 档案 / Plan 源卡）**：左/顶留白偏宽（`16pt`），标题下方用短横线 `—` 隔出 `10pt` 呼吸区再起无冒号 KV 行与椭圆胶囊；
  - **Sending 风格卡（Live 会话）**：紧凑 `14×12pt` 内边距，下联 `CONTACT_PHYSICS` 用冒号对齐 KV。

### 5.2 激光模切双联纸桥卡（`PilaBridgeTicketShape` — 纠正负空间结构）

严格复刻 `02_sending`、`03_path`、`06_ledger` 真实结构——**不是边缘半圆小凹口，而是两块独立大圆角纸面由中央实心纸桥相连**：

```
  ╭──────────────────────╮            ╭──────────────────────╮
  │                      │            │                      │
  │      Primary Pane    │            │    Secondary Pane    │
  │                      │            │                      │
  ╰────────╮    ╭────────╯  ← 槽端圆角  ╰────────╮    ╭────────╯
  • • • •  │    │  • • • •  ← 桥外两段点列      │    │   （桥宽 bridgeLength）
  ╭────────╯    ╰────────╮                      │    │   （绝无点穿过实纸桥！）
  │    Secondary Pane    │
  ╰──────────────────────╯
```

- **统一参数模型（横缝/竖缝共享一套旋转对称几何）**：
  - `seamsAxis`: `.horizontalSeam`（上下双联，如 `02_sending`）或 `.verticalSeam`（左右双联，如 `03_path`、`06_ledger`）
  - `outerCornerRadius`: `13pt`
  - `seamGap`: `11pt`（两块纸面之间的清晰负空间切缝宽度，对应原画 `22px @ 482–764px`）
  - `bridgeLength`: `18–22pt`（正中央实心纸桥宽/高，对应原画 `32px` 比例，实纸连贯过渡）
  - `bridgeFilletRadius`: `5.5pt`（纸桥与纸面接合处的内凹平滑圆弧，保证光顺无尖角）
  - `dotSegments`: **桥外左右（或上下）各一段独立稀疏圆点列**，按单侧可用槽长 `slotLength` 动态计算点数与步距（复刻原画单侧 12 点约 **`71%` 槽长覆盖率**）：起点距纸桥留 `dotBridgeClearance = 10pt`，终点距卡片外缘留 `dotOuterMargin = 14pt`，覆盖率严格落在 **`[65%, 78%]`**（例如 `396pt` 横缝扣除 `20pt` 纸桥后单侧 `188pt`，有效点带 `~134pt`，排布 `12–16` 颗 `1.4pt` 圆点），**绝对不穿过中央实纸桥**
  - **双色面支持**：允许两联同纸面（暖+暖，如 `02_sending`、`06_ledger`）或左右/上下渐变衔接，所有点列画在负空间槽内。

### 5.3 六大微图形原语（校准至原画实测形态）

1. **柔焦磨砂 LED（`PilaGlowDot`）**
   - 依据 `02_sending`（半峰 `16px` / 10% 径 `30px`）与 `05_tidewatch`（半峰 `26px` / 10% 径 `44px`）的实测径向衰减曲线，改用 **4-Stop 平滑胖核径向渐变**（绝不用针尖核，绝不用 `.blur()`）：
     - `0.00`: `color @ 0.96`
     - `0.34`: `color @ 0.72`（形成饱满磨砂灯芯，避免尖锐针点）
     - `0.56`: `color @ 0.36`（贴近 53% 半峰实测）
     - `1.00`: `color @ 0.00`
   - 规范尺寸：Hero/档案大灯 `20pt`、常规卡角灯 `14pt`、Path 端点灯 `12pt`、Tab 微灯 `7pt`。

2. **8 十字中央灯矩阵（`PilaCrosshairMatrix` — 还原 `02_sending`）**
   - `3×3` 格网（格距 `14pt`，总宽 `38×38pt`）；
   - **中心格 `(1, 1)` 由 `PilaGlowDot`（`14pt`）直接替代——不绘制中心 `+`，仅绘制外围 8 个 `+`（臂长 `3.2pt`、线宽 `0.9pt`）**，杜绝深色十字穿透灯芯；
   - 空闲态时中心格可静默留空或渲染第 9 个浅十字。

3. **`9×9` 双层点阵微图标 & `5×7` 离散印章（`PilaDotMatrixGlyph` / `PilaDotStampText`）**
   - **微图标**：固定 **`9 × 9` 离散圆点阵**（步距 `2.1pt`，总尺寸 `18.5 × 18.5pt`）：
     - 底层：全部 `81` 格绘制 `0.9pt` 直径浅点（`decorativeInk @ 0.45`）；
     - 前景：按 `[UInt16]` 9 行位掩码绘制 `1.75pt` 直径深点（`inkPrimary`）；
     - 内置原型严格对照 `01_icons` / `04_llms` / `06_ledger`：`.at` (`@`), `.braces` (`{}`), `.cube`（9 行完整立方体）, `.prompt` (`>_`), `.signal`, `.hourglass`, `.directory`, `.flag`, `.sparkle`, `.power`。
   - **离散数字/状态印章**：`5 × 7` 离散圆点字模（`0`–`9`、`%`、`O`、`K`、`L`、`W`、`E`、`R`、`-`，其中 `0` 中心保留标志性单点），专供 Plan 凭证右下角印章，并配可读等宽副文本与辅助功能标签。

4. **全出血 Halftone 密度场 & 粗白 Path 折线（`PilaHalftoneField`）**
   - **两种严格分离的底层模式**：
     - **连续空间场（`04 Live Path`）**：左联**全出血至卡片左/上/下边缘**（零内边距，纸面边缘圆角直接裁切点阵），格距 `5.5pt`，底层满铺淡点（`halftoneSparse`, `r = 0.85pt`）+ 节点周围高斯密度核生成大圆点（`halftoneDense`, `r_max = 2.6pt`）；前景叠加 **粗白实线折线（`3.2pt` `pathStroke` + 极淡描边阴影）** + **空心白环节点（外径 `10pt`、内圆石墨芯 `3.2pt`）**；仅当前选中/最高优先级活跃端点叠加一颗 `12pt` 柔焦光斑；`10%` 安全边距**仅约束交互节点圆心**，绝不裁切背景圆点。
     - **离散日历场（`03 Time`）**：严格按日历坐标排布（Week `7×24`、Month 日历周行、Year 动态 **`53/54 × 7`** 由 `TimeLogic.yearGridStartMonday` / `gridPosition` 驱动，绝不写死 `52×7`），每个有效日格绑定真实 `dayKey`，年外补位格置空；高产峰值连线基于同一 `dayKey` 坐标绘制粗白折线（`2.4pt`），所有悬停/点击命中严格绑定 `dayKey`。

5. **Contact Physics Metaball 接力桥（`PilaMetaballGlyph`）**
   - 忠实复刻 `02_sending` 下联实测比例：两颗近等径圆（默认 $R_1 = 6.5\text{pt}, R_2 = 6.2\text{pt}$，圆心距 **`d = 3.65 × R`**，对应原图 `82px / 22.5px`，水平/倾斜 `22°`），**半颈宽 `0.36 × R`**（全颈宽 `≈ 0.72 × R`），内嵌两颗居中白色圆孔（半径 **`0.13 × R`**，对应原图 `3px / 22.5px`）；
   - 用于 `04 Live` 跨 Agent 委派（如 `AGY → Codex`）的物理连接标。

6. **斜线纹理带与错落圆角条形码（`PilaSlashTrack` / `PilaPillBarcode`）**
   - **斜线带**：按 `04_llms` 实测（71 条、步距 `9.6px`、高 `13px`）等比定为：**步距 `5.0pt`、高 `7.0pt`、线宽 `0.9pt`、倾角 `62°`**（`368pt` 宽约 `73` 条，呼吸感精确还原原画）；作 Plan 进度条时，已用/剩余段以 `inkPrimary` vs `decorativeInk` 表达（**无大面积高饱和红条**），水位分界处以 1 根加粗石墨刻度标记（而非每条都亮灯）。
   - **错落条形码**：
     - **装饰/紧凑账本摘要**：支持 `16` 根错落宽胶囊节奏（复刻 `06_ledger`）；
     - **真实每日趋势条形码（Cost / Tokens）**：严格接收完整日历槽（28/29/30/31 日，含 `dayKey / value / isMissing / isFuture / isToday`），所有条柱默认使用无彩 `barcodeFill`（未来日极淡底线，今日底部加 `2pt` 石墨/靛蓝小圆点标记），通过宽度与透明度双调制表现日高低起伏，全零月呈现均匀基准细柱（零视觉坍塌），悬停某日时该日高亮为 `inkPrimary`、其余退至 `32%` 透明并显示精确日期与数值。

---

## 6. 外壳 Chrome、异常态、抽屉与窄耳契约

1. **展开态顶栏 & 窄 Notch 退让**
   - 保持 `KEEL_V1_DESIGN_SPEC.md` 品牌铁律（多源仅 `AgentCommandStrip`，单源 `[Agent] KEEL`）；
   - 严格复用 `Views.swift:506-538` 的窄耳宽度退让逻辑（实测覆盖耳宽 `60 / 95 / 96 / 112pt`）：耳宽不足时隐藏/迁移 `KEEL` 字标至 Footer，右侧保留上下文 Accessory（月/年步进器、Live 活跃计数、单源 Plan 档位）。
2. **Pila 轻胶囊 TabBar（完整保留未选状态与告警）**
   - 消费现有 `visibleTabs`（动态隐藏无 Plan 表面时的 Plan Tab）；
   - 未选 Tab 文字使用 `readableMetaInk`（≥ 5.4:1）；选中 Tab 用 `cardWarm` `10pt` 圆角轻胶囊 + `inkPrimary`；
   - **`04 LIVE` 无论选中与否**，均完整保留现有计数与告警优先级（`error → alertRed` / `waiting → amber` / `doneUnseen → mint` / `running → glowBlue`，配清晰数字计数，不丢未选告警）。
3. **底栏（Footer）**
   - 无通栏十字发丝线，净距 `6pt`；
   - 快捷键注记按有效能力生成：Pila 模式下隐藏 `⌘T`，仅显示 `· ⌘R · ⌘I · ⌘E`。
4. **全状态零回退（空态 / 骨架加载 / 错误 / 抽屉 / Black Box Replay）**
   - **空态 / 骨架加载 / 错误态**：同时替换 `TelemetryStateBox` 与 **`TelemetrySkeleton`**，且移除 Live 空态的通栏十字线与 `Plate IV` 落款——统一包裹在 `cardCool` 大圆角卡片中，配 `9×9` 点阵微图标（空态 `.directory` / 加载 `.hourglass` / 失败 `.flag`）、柔和骨架条、无衬线短标题、可读等宽说明及圆角胶囊重试按钮；
   - **Cost / Tokens 日/工作区 Drill-down 抽屉**：不使用 `Views_InstrumentCost` 左侧硬竖色条，改为贴合在父卡片下方的联体暖纸扩展区（细分割线 + 两位序号明细 + 椭圆胶囊关闭/回放按钮）；
   - **Black Box Replay**：完全适配 Pila 卡片语言（去除 `Plate IV` / 通栏十字线 / 仪器雷达，顶部改为冷雾回放时间轴卡 + 暖纸事件轨道卡，保留 100% 既有回放控制、键盘跳转与过滤逻辑）；
   - **Specimen 导出**：当快照为 `.pila` 时去除 `ArchivalGrainOverlay`，底段落款固定输出 `PILA`（不打印底层持久化 `themePreset` 名称）。
5. **主题锁定的全入口一致性**
   - `Popover → Options → Appearance → Theme` 与 `MenuBar 右键菜单 → Theme` **两处同时置灰并显示 `Fixed palette in Pila style`**；
   - `⌘T` 静默消费不改偏好、不触发触觉；切换回 `Instrument` / `Classic` 时原 `themePreset` 完好无损。

---

## 7. 五大 Tab 的 Pila 实装契约（含真实数据守恒）

| Tab | 卡片堆叠结构 | 真实数据与交互守恒约束 |
|---|---|---|
| **01 Cost** | ① **暖纸上下双联纸桥卡**：上联 Ledger 留白 + `Cost` / Hero `$2,511.44` + 1 颗 `glowIndigo` 灯 + `TODAY/WEEK/MONTH` 轻胶囊 + 多源比例；下联完整日历槽 `PilaPillBarcode`（悬停/点击日 Drill-down）<br>② **冷雾 Tidewatch 模型卡**：`01..06` 编号 + `(CRB)` 椭圆胶囊 + 点阵比例条（支持双向模型聚焦）<br>③ **暖纸 Workspaces 卡**：最多 5 行（**保留全部 5 个钻取入口**，长名 `.middle` 截断 + Tooltip 全名，金额优先，Git 核验沿用 `Views_InstrumentCost` 边界） | 复用 `Views_Cards.swift:436-472` 多源可展示门槛（**任一源扫描失败绝不将其余源归一成 100%**，显示缺源提示）；模型聚合沿用 `Core_Instruments` Top-5 + 聚合尾部 `Other` 映射 |
| **02 Tokens** | ① **暖纸上下双联纸桥卡**：上联 `9×9` 点阵 `@ {}` + `Tokens` / Hero `1.6B` + 1 颗 **`glowIndigo`** 静态主卡灯（与 Cost/Time 统一，高 Cliff 改由可读椭圆标 `(CLIFF 12)` 表达）+ **完整复用当前月 `TODAY/WEEK/MONTH` 周期切换胶囊（历史月显式锁定 `MONTH`）** + 多源比例与缺源提示；下联 4 通道斜线分布条（`(RD)(IN)(OUT)(WR)`）<br>② **冷雾吞吐卡**：日吞吐 `PilaPillBarcode` + 按 Token 独立聚合的模型表 | Tokens 独立聚合模型排序（不混用 Cost 排序）；共享 `selectedPeriodScope` 避免从 Cost `Today` 切换过来口径割裂；与 Cost 共享多源守恒门槛与模型聚焦联动 |
| **03 Time** | 顶行极简胶囊 `WEEK \| MONTH \| YEAR` + 步进器<br>① **冷雾 Halftone 时空卡**：右上 1 颗 `glowIndigo` 灯 + 3 列摘要 KV；Week 为 `7×24` 变径圆点阵；Month 为日历变径圆点阵；Year 为 **动态 `53/54 × 7`（`yearGridStartMonday`）变径圆点场 + 峰值粗白折线**<br>② **暖纸节律明细 / 脚注卡**：周明细或年度月度条码 + 重叠去重/估算说明 | 保留 `Views_Time.swift:217-239` 加载/失效/重试外壳（Pila 卡片与 Pila 骨架呈现）；所有悬停与点击严格绑定真实 `dayKey`，绝不漏 365/366 日 |
| **04 Live & Black Box** | 顶行状态过滤胶囊 `ALL · RUN · WAIT · DONE` + `LIVE \| BLACK BOX`<br>① **冷雾左右双联纸桥卡（`03_path` 核心范式，约 `396 × 172pt`）**：左联（`58%`）全出血 Halftone 连续场 + `3.2pt` 白折线 + 白环节点（仅当前活动端点 1 颗主灯，其余全石墨芯）；右联（`42%`）`Path` / 1 颗同色呼应灯 + 实时 `T/S` + `01..05` 紧凑索引（>5 项显示 `+N MORE` 且当前选中项强制保底可见）<br>② **暖纸 `Sending` 会话卡**：Needs Attention 顶卡配 `38pt` 8 十字中央灯阵；跨 Agent 接力用上下双联纸桥连接父子，并呈现 `PilaMetaballGlyph`（`3.65R` 间距、`0.13R` 白孔）+ `(VIA AGY)` 椭圆标签 | **输入打包 `(LiveProjection, selectedRowKey, expandedParentKeys, liveTPS)`**；节点身份区分根会话与可缺 `childSessionKey` 的委派；完整支持同 workspace 多会话、跨源同 rawId、父过滤子穿透；按钮与键盘导航复用 `Views_Session` 路由；空态与 Black Box 均去十字线与 `Plate IV` |
| **05 Plan** | 在 `sourceSection` 顶层统一按活跃源交替渲染 **暖纸 / 冷雾独立大圆角凭证卡**（复用 `Views_Plan` 共享时钟 `now` 与源状态数据）：<br>· 顶行：源微标 + 无衬线源名 + `(ULTRA)/(PLUS)/(MAX)` 椭圆标 + **右上最多 1 颗源级健康灯**（仅 `.ready` 且有观测窗口时亮灯；`unobserved/loading/noAccount/staleExpired/failed` 禁亮绿灯）<br>· 主配额窗口（单卡默认最多渲染 `6` 条窗口，超出时通过可展开 `+N MORE` 控件查看）：窗口名 + `RST / ETA`（`readableMetaInk`）+ `5.0pt` 步距无彩斜线进度条 + 右下 **`5×7` 离散点阵印章**（旁配清晰等宽百分比读数）<br>· Credits / Extra Usage / 429 冷却 / Codex 隐私披露 / 加载与错误态：全部在 Pila 凭证卡内承载，零旧源标题泄漏 | 分派前移至 `sourceSection` 顶层，100% 接管 AGY / Codex / Claude Code 的所有状态（含 Codex 未观测、失败、加载、未登录）；窗口可见行数上限与高度分桶严格对齐（含 8/9/21 窗口用例） |

---

## 8. 修订版 P0 还原度核验红线（8 条可量化门禁）

1. **模切纸桥而非普通票根**：所有双联卡均为双块大圆角纸面 + 正中央实心纸桥 + 两侧深切槽 + 桥外两段点列（零圆点穿过实纸桥）。
2. **`9×9` 双层点阵与 `5×7` 离散印章**：微图标 9 行完整（`CUBE` 不裁顶底）含底网浅点；印章为离散点阵（`0` 含中心点）而非连续描边，且带清晰读数与辅助标签。
3. **全出血 Path 与粗白折线**：Live Path 左联点阵满铺至左/上/下裁切边，折线 ≥ `3.0pt`，节点外环 `10pt`/石墨芯 `3pt`，稀疏区底点保证白线可辨。
4. **单卡 ≤ 1 颗主灯（Path 同色双灯例外）与无彩默认态**：默认节点、条码、斜线轨道零彩噪；峰值与错误色彻底分离；未观测 Plan 严禁亮绿灯。
5. **100% 可读文本 ≥ 4.5:1**：`decorativeInk` 零文字使用；所有 8–9pt 元数据、未选 Tab 与 Notch `ERR/WAIT` 徽标均通过 sRGB 对比度实测。
6. **无纯黑墨、无纸噪点、无生硬卡片框**：Light 主墨 `#3A3B3E`，双纸面 `#EEECE8` / `#E9ECEF` 浮于 `#FDFDFD`（Notch 纯黑 `#000000` 浮 `#181715` / `#16181C`）。
7. **全状态零样式退回**：空态、加载、失败、Drill-down 抽屉、Black Box Replay、三个 Plan 源与窄 Notch 均保持 Pila 一致性。
8. **全链路主题锁定**：Popover 菜单、MenuBar 右键菜单、`⌘T` 快捷键与 `UsageStore` 写入闸门全部锁定，7 种切入路径产出严格同色同键。
