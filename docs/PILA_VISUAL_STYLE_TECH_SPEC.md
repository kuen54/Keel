# Keel Pila 技术规范 · v3.6

[设计规范](./PILA_DESIGN_SYSTEM.md) · macOS 13+ · SwiftUI / Core Graphics / Core Animation。Phase 0 提供可复用接口和测试。页面接入、整页像素验收和 Release 性能测量分别在后续阶段执行。

## 1. 数据与几何

[Core_PilaPrimitives.swift](../Sources/Core_PilaPrimitives.swift) 仅导入 Foundation。几何使用 Double，值类型满足 Equatable、Hashable、Sendable。保留旧的日柱、条码、吞吐柱、时间网格和点字接口。固定字节序的 FNV-1a `PilaGeometryDigest` 在构建布局时生成，渲染热路径只读取 UInt64。

### Plan

- `PilaDotStampFont.numeralLayout(for:dialDiameter:includePercent:ringRadiusNorm:ringDotDiameterNorm:)` 委托 `PilaDotNumeralLayout.build(value:…)`。输入夹到 0…100，按 `glyphPoints(for:)` 的非空列裁掉数字前的空列（如 100 首个 1 的第 0 列）。`allDots` 包含 `digitDots` 和可选的 `percentDots`。按所有圆点的左右外缘计算整体墨界，水平平移全部圆点，使 `(totalMinX + totalMaxX) / 2 == dialDiameter / 2`。省略百分号时，整体墨界与数字墨界 `digitMinX`、`digitMaxX` 重合。输出平移后的点阵和墨界、`trimmedLeadingColumns`、`minRingClearance` 和摘要。
- 令 s = 盘径 / 128。数字点距 / 直径分别为 (4.5, 2.5)s 和 (3.5, 2.0)s，三位数才用后者。数字横坐标相对列中点，纵坐标相对第 3 行。百分号点距为 3s 或 2.5s，直径 1.5s，首列中心距数字右墨界一个百分号点距加 0.75s，底行对齐。净距为环内半径减去各点中心距加自身半径的最大值。128pt 全部 101 个读数须 ≥ 3.7pt，另测 118、134、144pt。
- `PilaDotRingDialLayout.build` 保留剩余、应剩、节奏差与提前耗尽秒数。40 点从 130° 扫过 280°，半径 0.39D，每点占 2.5%，实点直径 `3.5s × √fillFraction`，余点不垫满尺寸灰底。陶瓷插值 `ceramicMixFactor` 为 `clamp(0.77i/max(1,end) + 0.23max(0,1−(end−i)/4))`。`numeralLayout` 取四舍五入的百分比。
- `lastFilledDotIndex` 与 `urgentGlowPoint` 在零余量时均为空。光心与末个实点同角，半径 54s。正常 `expectedMarkerPoint` 半径 0.465D，空心 Mint 环 Ø5.5s，笔宽 1.6s。紧急时先画 Ø16s 局部 Coral/Rose 光晕，位置 0 / 0.32 / 0.65 / 1 对应透明度 1 / 0.77 / 0.29 / 0。相邻实点由 Cobalt 混入 36% 光色，邻空点由雾灰混入 48%。不染整环，不用棕色或三角警告。

### Cost

`PilaBilateralApertureLayout.build(slots:availableWidth:focusedValuesByDayKey:fillInternalDayGaps:)` 复用 `PilaDailyColumnLayout` 和 `PilaBarcodeLayout.orderedSlots`。位置参数 `focusedValues:` 先按原始输入转成日期键。默认仅补同月内部缺日，保留显式短周期。

- `PilaBilateralApertureSlot` 记录日期、序号、中心、半开命中区间、通道宽度、状态、数值、焦点、峰值和今日。通道宽 `clamp(0.56 × slotPitch, 2, 6)`。未来、缺失、真零和正值分开。并列峰值取首个。首日、峰值、今日、末日索引去重排序，`activeSpanMaxX` 截至最后一个非未来槽右缘。
- `openingBounds`、`averageBounds` 和 `innerShutterBounds` 都由中轴向两侧等距展开。半高分子依次为日值、正值日均值、夹到日值以内的模型贡献，分母始终为月内峰值。无有效日均值或无正贡献时对应辅助线为空。
- `slot(dayKey:)` 用字典，`hitTest(x:)` 算术定位并校正边界的一 ULP 误差，末端包含整个宽度，两者均 O(1)。`focusing(_:)` 仅更新内闸和 `focusDigest`。基础 `geometryDigest` 不随焦点改变。

### Live

`PilaLiveHalftoneMistLayout.build(snapshot:isStale:capacity:frontierSampleCount:mintSpillRadiusPt:)` 从 `LiveTPSSnapshot.sparkline` 取最后 1–20 个样本，默认容量 20，负数与非有限值归零。当前速率和样本峰值均为正、正在工作、非思考且未过期才激活。单个正样本按常量处理，珠点置于末端。静默时插值、归一化高度、前沿权重与光溢均为零，珠点为空，保留冷灰水平基线。

- 预计算等距保形三次 Hermite 斜率。两端及相邻差分 a、b 变号或为零时取 0，同号取调和平均 2ab/(a+b)。`interpolatedRate(atSamplePosition:)` 通过所有样本，钳制在相邻观测范围。`normalizedCrest(atNormalizedX:)` 按当前样本峰值归一化。
- `frontierChromaticWeight` 默认从倒数第 5 个样本开始用 0.95 个样本间距淡入，最后四点沿 Indigo → Cobalt 过渡。`PilaLiveMistBead` 提供序号、归一化坐标、混色比和末点标记。环形珠外径 6.3pt、内径 4pt，末点 8 / 5pt。
- `sampleGrid(width:height:pitch:)` 默认间距 5.2pt，x 从 0.8 起，数据区为 [4, W−12]。令 v 为归一化值，波顶 y = H(0.91−0.77v)。上、下方 σ 分别为 13+5v 和 19+14v，密度为 (0.73+0.27v) exp(−0.5(Δy/σ)²)。`PilaLiveMistDot` 输出坐标、直径 0.96+3.85×密度、密度与颜色权重。彩色透明度为 fade × exp(−(Δy/9)²)，止于 W−11。末点光溢为 0.96 × `mintSpillWeight`，权重为 clamp((半径−距离)/7)，半径限 12–16pt。按卡片边界裁掉末行、末列的外溢。

## 2. 语义色与共享视图

[Theme.swift](../Sources/Theme.swift) 中 `PilaSurfaceTokens` 保留原有属性，`isDark` 包含 Notch。以下色值按 Light / Dark 排列，Notch 默认同 Dark，画布为纯黑。所有渐变在 sRGB 通道内用 `mixRGB` 线性插值，系数限制在 0…1。

| 语义接口 | 色值或规则 |
|---|---|
| ceramicIndigo、ceramicCobalt | 4549A3 / 8A8EF5，285CE4 / 5E92FF。`ceramicInk(index:endIndex:)` 供环与带使用，`ceramicInk(mix:)` 供点雾使用 |
| ringTrackFog、ringBandTrack | D5D9DF / 2B303A，C7CBD1 / 323844 |
| opticalCoral、opticalCoralGlow | EB6B5C / FF7D6E，FB8476 / FF8373 |
| opticalMint、opticalMintSpill | 3EC8A8 / 4EDBB9，5BD0B5 / 4EDBB9 |
| apertureChannelFill、apertureChannelBorder | FDFDFD / 0F1115，Notch 090A0D。边框为主墨 13% / 白 14% |
| apertureShutterNormal、apertureAxisLine、apertureMeanDash | 6A6C70 / 8E939D，D4D3CE / 333740，A5A5A3 / 636874 |
| apertureBracketCobalt、apertureFocusBlade | 285CE4 / 6FA3FF，4D7FE8 / 699BFF |
| dotScaleActive、dotScaleEmpty | 3A3B3E / D4D7DD，AEB3BA / 3C414C |
| mistGraySparse、mistGrayDense | CFD4DA / 2B303A，9DA4AE / 687080。`mistGray(density:)` 按密度混色 |
| waitChipBg、waitChipBorder、waitChipFg、branchRail | FDECE9 / 32181B，EFBAB4 / 7A353D，B5233E / FF8A9D，B9B8B4 / 4A4E58 |
| risoCacheRead、risoInput、risoOutput、risoCacheWrite、risoCliffNotch | 168068 / 4EDBB9，285CE4 / 699BFF，4549A3 / 969AF8，D64A6C / FF7B98，EB6B5C / FF7D6E |
| timeNightIndigo、timeDayCobalt、yearMonthHighlight | 同陶瓷两端色，DFE5EC / 212630。`timeHourInk(hour:)` 用余弦从午夜靛蓝过渡到正午钴蓝再返回 |
| mintPaperTapeBg、mintPaperTapeInk | E5F4EF / 162622，187A62 / 5FE3C1 |

[Views_PilaPrimitives.swift](../Sources/Views_PilaPrimitives.swift) 提供以下可复用组件。

- `PilaCard` 保持 warm / cool / elevated。`PilaSplitTicketCard` 横竖轴共享模切路径，默认 13pt 圆角、11pt 缝、20pt 纸桥与 5.5pt 内圆角。双点列由 `PilaBridgeTicketGeometry` 生成，缓存键包含尺寸、半点对齐的切缝位置、几何参数、色调和主题。
- `PilaDotRingDialView`（别名 `PilaDotRingDial`）保留原参数，新增 `isUrgentFocus: Bool? = nil`、`showsExpectedPaceRing = true`、`showsNumeral = true`。未指定焦点时兼容 isCritical、warnsEarly 或早耗尽预测。Phase 1 由页面对全部可信早耗尽窗口按耗尽时间选唯一焦点，其他盘显式传 false。位图只含静态环、标记和点字，三个渲染标志进入 variant。倒计时和红色 EARLY 文本在位图外，VoiceOver 只读一次百分比。
- `PilaProportionalDotScale(fraction:)` 默认 90×8pt、20 点，正值 Ø3.2√weight、空点 Ø1.6。`PilaCeramicDotBandView(fraction:expectedFraction:dotCount:)` 默认 40 点，两端内缩 2pt，正值 Ø2.7√f、空点 Ø2.5，可选 0.9pt 时间刻线。两者由相邻文本承担读数。
- `PilaWaitPaperChip(text:)` 高 18pt、水平内边距 7pt、0.55pt 描边、8.5pt 等宽半粗字。按 sRGB 相对亮度计算，WAIT 文字与纸底对比度约 5.60 / 7.31，时间纸带约 4.63 / 9.92。

## 3. v3.0 性能边界继续生效

1. 静态底图使用 `CachedCGTelemetryArtwork`，按像素尺寸、比例、主题 cacheKey、图种、FNV-1a geometryDigest 和必要渲染标志缓存。禁止把全量数组、游标、标题或秒数放入键。点雾只在有效快照、尺寸或主题变化时重采样。
2. `PilaChartHoverChannel` 只驱动局部读数与焦点层，同格早退。Week、Month、Year 和光阀 O(1) 命中。聚焦只重画内闸。
3. `PilaLiveTPSChannel` 仅由吞吐叶视图订阅，来源、过滤和认证变化隔离历史。叶级 `PilaPlanClock` 仅刷新 60s / 15s 读数与必要的时间标记。避免页面、页脚和高度估算重复构建摘要。
4. 结构快照与稳定 Router 分离。页面和静态叶节点保留 `.equatable()`，包含版本、范围、源、设备、主题、语言与路由身份。不得忽略操作目标或 epoch。回放预索引事件边界和轨道，跳过雷达几何，仅游标高频更新，语义读数跨事件才变。
5. `PilaMotionGate` 守护微接触弹簧 (0.287, 0.62)、容器移动 (0.20, 0.90) 与数据单调收敛 0.16s。`PilaGlowDotNSView` 保留颜色、bounds、scale 差异检查，隐藏、遮挡、离屏、拆卸立即停止动画。减少动态效果与静态渲染直接落终态，交互驱动空闲 120ms 停帧。

## 4. 实施 DAG 与验收

```mermaid
flowchart LR
    P0["Phase 0 · Core / Theme / Primitives / Specs / Tests"]
    P0 --> C["Phase 1 · Cost"]
    P0 --> K["Phase 1 · Tokens"]
    P0 --> T["Phase 1 · Time"]
    P0 --> L["Phase 1 · Live"]
    P0 --> P["Phase 1 · Plan"]
    C & K & T & L & P --> P2["Phase 2 · Chrome / Integration / QA"]
```

- **Phase 0** 仅改两份规范、三个基础源文件和 Core 测试。验证全量 `swift test`、macOS 13 arm64 全源编译与文件白名单。保留已有页面、包清单和高度估算。
- **Phase 1** 五页分别消费基础接口。Cost 接入双向光阀和 20 点尺。Tokens 复用 `PilaTokenMatrixLayout` 的真实绝对量，6×4 四墨面积矩阵与每日柱底 Coral 缺口。Time 使用 7×24 分钟面积、真实 24h 纸带和 Year 局部冷纸，无跨月折线。Live 接入 0.58 冷纸竖联、点雾、单图标行和 WAIT，核对 `PilaLiveGeometry` 高度。Plan 接入主盘与副带，避免旧时钟叠绘第二标记，核对 `PlanSummaryBuilder.detailLayoutBucket` 的主副表、展开与溢出桶。
- **Phase 2** 整合暖纸选中胶囊和 `04 LIVE · 3`。验收 Light 深墨占比 1.35%–1.85%、所有可读字 ≥ 4.5:1、Dark / Pure-Black Notch 和 60/95/96/112pt 窄耳、四语、键盘、VoiceOver、Reduce Motion 和静态导出。验证 Classic、Instrument 与七套预设，运行 `bash scripts/check.sh --build`。
- **Release 实机** 同数据对标 Instrument。分别测冷开、热切、连续扫 31 日与 366 日、模型切换、20 根组加委派、仅 TPS 变化、9/21 个配额窗口、长回放拖动。120Hz 主线程 P95/P99 目标 ≤ 8.33ms，同格零业务重算，扫图零底图重绘，TPS 更新零列表重评，隐藏后零动效回调。

## 5. Keel v1.2 · 三组共享契约

Phase 0 交付 Core、四语键、规范与单测。Phase 1 分组接入，保持上文 v3.6 的缓存、动效、几何与验收约束。

### A · TIME / TOK / COST

- **#1** `PilaTimeNowMarkerLayout.build` 仅匹配 `dayKey == todayKey`。使用当地公历的 `(hour × 60 + minute) / 1440`，夏令时重复小时同位。Week 短刻口和纸带竖线取 `fraction`。传入实际轴宽 `axisWidth`，轴标取 `clampedLabelFraction`，跳过 `hiddenFixedTicks` 内的小时。9pt 等宽字按半宽 15pt / 6pt 和 3pt 间距避让。分钟更新只刷新独立覆盖层，跨日重算今日键。
- **#4** `PilaDailySeries.days` 原样保留 `DailyUsage`（Core 别名 `PilaDailyPoint`）。TOK 悬停与 VoiceOver 共用 `day.pilaCliffDetail(isModelFocused: target != nil, countFormat: loc("pilaCliffTagFormat"))`。无次数不显示，只有未聚焦且当日成本有限、为正才追加金额。禁止用周期总额或其他日期回填。
- **#5** `PilaTodayEndpointTransitionKey.shouldAnimateTodayEndpoint` 比较前后快照。要求两次均有效完整，`inspectionKey`（指标、年月、周期、来源、设备）和 `todayKey` 各自相同，正峰值绝对差 ≤ 1e-9，今日值均在各自量程内且严格增长。缺今日记录不可当真零。经 `PilaMotionGate` 允许后仅在独立端点层单调插值 160ms，保留历史底图缓存与小数、单位锚点。其他情况直接更新，禁止 TPS 外推。

### B · Black Box

- **#3** 仅取单条选中轨的 `ReplayPhaseAnatomy`。合成轨或不足两项有限正时长时，`PilaReplayPhaseRulerLayout.build` 返回 nil，保留有依据的文字读数。按 `ttft / decode / tool / gateWait` 顺序计算 `recordedTotalSec` 与各项占比，禁止按墙钟跨度补差。总时长使用 `pilaReplayRecordedFmt`，图例依次使用 `pilaPhaseTTFT`、`pilaPhaseDecode`、`pilaPhaseTool`、`pilaPhaseGate`。
- `tickBudget` 默认 28，限制在 24…32。相邻组间空一格，每组至少一格，剩余格依次分给距目标格数差额最大的组，同差按阶段顺序。自零基 `firstTickIndex` 连画 `tickCount` 格，各组格数之和加组数减一等于预算。缓存使用 FNV-1a `digest`，游标移动不重建标尺。

### C · LIVE

- **#2** 先判断父会话自身告警。子委派告警的预览、选中键与点击回调必须来自同一对象。用 `onRevealDelegation` 传入委派键和对应父键，验收折叠子行展开定位及父级被过滤的场景。仅有一般等待证据用 `delegationStateWaiting`，确认、输入、停滞、错误分别复用 `badgeConfirm`、`badgeInput`、`delegationStateStalled`、`delegationStateError`。
- **#6** `PilaContactDetails` 取 `DelegationTimings.turnStartedAt − spawnedAt`。仅两端齐全且差值有限非负时用 `pilaBootLatencyFmt` 显示一位小数秒。保留现有详情高度。
- **#7** 按会话或委派身份跟踪本次连续等待。真实转换时间给出已等时长，首次见到即在等待只给下界（`pilaWaitObservedFmt`）。取已满整分钟，缺证据或时间倒置不显示。退出等待、身份变化或观测中断后重建证据，禁止从最后活跃时间倒推。仅分钟变化刷新读数。

整合时复测 420pt / 396pt / 368pt 几何、Light 深墨占比 1.35%–1.85%、WCAG ≥ 4.5:1 和单一持续运动焦点。Release 实机 120Hz 主线程 P95/P99 ≤ 8.33ms。隐藏与遮挡停动效，静态导出和 Reduce Motion 不插值。
