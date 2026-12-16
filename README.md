<h1 align="center">Keel</h1>

<p align="center">
  <b>Multi-agent telemetry for the macOS menu bar and notch</b><br/>
  在 macOS 菜单栏和刘海查看 Antigravity、Codex 和 Claude Code 的用量与会话
</p>

<p align="center">
  <a href="https://github.com/kuen54/Keel/releases/tag/v1.0.0"><img src="https://img.shields.io/badge/release-v1.0.0-1D4ED8?style=flat-square" alt="Release v1.0.0"/></a>
  <img src="https://img.shields.io/badge/macOS-13%2B%20Universal-111111?style=flat-square" alt="macOS 13+ Universal"/>
  <img src="https://img.shields.io/badge/runtime-Zero%20Python-0F766E?style=flat-square" alt="Zero Python at runtime"/>
  <img src="https://img.shields.io/badge/tokens-0%20extra-0F766E?style=flat-square" alt="Zero extra tokens"/>
  <img src="https://img.shields.io/badge/busy%20CPU-0%25%20idle-111111?style=flat-square" alt="Busy CPU · 0% idle"/>
  <a href="https://github.com/kuen54/Keel/blob/main/LICENSE"><img src="https://img.shields.io/badge/license-Apache%202.0-555555?style=flat-square" alt="Apache License 2.0"/></a>
</p>

<p align="center">
  <a href="#english">English</a> · <a href="#中文">中文</a> · <a href="https://github.com/kuen54/Keel/releases/tag/v1.0.0">Download v1.0.0</a>
</p>

<table>
  <tr>
    <td align="center" valign="top" width="33%"><img src="docs/cost.png" width="250" alt="Cost by source, model and workspace"/><br/><sub><b>01 Cost</b> · Trace daily spending peaks to models and workspaces.</sub></td>
    <td align="center" valign="top" width="33%"><img src="docs/tokens.png" width="250" alt="Token flows from models to input, output and cache channels"/><br/><sub><b>02 Tokens</b> · See how much each model reads, writes and caches.</sub></td>
    <td align="center" valign="top" width="33%"><img src="docs/plan.png" width="250" alt="Stacked orbital gauges for Google AI Ultra, ChatGPT Plus and Claude Max"/><br/><sub><b>05 Plan</b> · Compare remaining quota and reset times across all three plans.</sub></td>
  </tr>
  <tr>
    <td align="center" valign="top"><img src="docs/time-week.png" width="250" alt="Seven days of activity plotted on a 24-hour dial"/><br/><sub><b>03 Time · Week</b> · Each ring traces one day, Monday through Sunday.</sub></td>
    <td align="center" valign="top"><img src="docs/time-month.png" width="250" alt="Daily active hours and activity by time of day"/><br/><sub><b>03 Time · Month</b> · Find the busiest days and hours.</sub></td>
    <td align="center" valign="top"><img src="docs/time-year.png" width="250" alt="Annual activity contours and monthly totals"/><br/><sub><b>03 Time · Year</b> · Follow weekday patterns and compare monthly totals.</sub></td>
  </tr>
  <tr>
    <td align="center" colspan="3"><img src="docs/session.png" width="360" alt="Live session radar and a delegation tree with two Codex tasks under Antigravity"/><br/><sub><b>04 Live</b> · Follow an Antigravity → Codex relay, spot a tool waiting for approval and check context remaining.</sub></td>
  </tr>
</table>

<sub>All eight screenshots use Keel’s SwiftUI views and synthetic data from <a href="docs/render_mockups.swift"><code>docs/render_mockups.swift</code></a>. No personal usage or account data is shown.</sub>

### ✳ Notch mode

<table>
  <tr>
    <td align="center" width="320"><img src="docs/notch.png" width="320" alt="Expanded Keel panel around the camera, with a bare reading and a WAIT alert below"/></td>
    <td valign="middle">
      Choose <b>⋯ → Display location → Notch</b>.
      <ul>
        <li>The <b>456 pt</b> panel lines up with the camera cutout. The left ear holds <code>KEEL | [AGY][CDX][CC]</code>. The right holds the date stepper or live count.</li>
        <li>The bold <b>19.5 pt Keel 2A</b> mark on the left wing reveals its spine from the bottom up, then its arms. The monochrome GPU animation uses only the mark’s geometry.</li>
        <li>The smart <b>ALL</b> rule keeps the reading bare when all sources with data are included. Otherwise, compact glyphs show the active subset.</li>
        <li>The <b>Live Activity Wing</b> passes through WAIT and ERR from every enabled source. Here, <code>WAIT · CMD</code> means <code>run_command</code> needs approval.</li>
        <li>Hover or press <code>⌥⇧A</code> to expand. External displays get a synthetic notch. In fullscreen, move the pointer to the top edge to slide it into view.</li>
      </ul>
    </td>
  </tr>
</table>

---

## English

Keel shows API-equivalent cost, tokens, active time, live sessions and plan quota for **Antigravity, Codex and Claude Code**. Use any one agent on its own, compare two, or combine all three. The same selection follows you across all five tabs.

### Install Keel 1.0.0

Keel runs on macOS 13 or later on Apple Silicon and Intel. Download `Keel.dmg` from [Releases](https://github.com/kuen54/Keel/releases), drag `Keel.app` to Applications, then launch it. For a trusted build blocked by macOS, use **System Settings → Privacy & Security → Open Anyway**.

Click the Keel mark in the menu bar or press `⌥⇧A`. Choose the notch under display settings if you prefer it. The interface supports English, Simplified Chinese, Traditional Chinese and Japanese.

### Choose what to watch

Open **⋯ → Data & Shortcuts** to enable sources. Keel detects local data directories on startup. Antigravity covers the `agy` CLI, Desktop and IDE under `~/.gemini/`. Codex includes local threads and `agy2codex` relays. The default directories for Codex and Claude Code are `~/.codex/` and `~/.claude/`.

With two or more sources enabled, the **multi-agent command bar** controls the visible subset. Filtering leaves collection and alerting enabled.

| Control | Effect |
|---|---|
| Click a glyph | Add or remove that source. At least one stays active. |
| `⌥+Click` | Solo that source. Repeat to restore all enabled sources. |
| `⌥1–3` | Toggle the first, second or third enabled source in display order. |
| `⌥0` | Restore all enabled sources. |

The GPU animates each monochrome glyph using only its geometry. Antigravity appears from top to bottom, Codex rotates smoothly, and Claude Code radiates outward from the center. The Keel mark appears in two phases, first up the spine from the bottom, then out along the arms. A subtle chevron (`›`) between agents points toward the agent receiving an active delegation.

The collapsed notch and menu bar treat a selection as **ALL** when it includes every source with data for the current metric. Excluding a source with no data leaves the reading bare. Excluding one with data adds compact glyphs for the sources still selected. **WAIT/ERR alerts still pass through from every enabled source.**

### Read the five tabs

| Tab | What to look for |
|---|---|
| **01 Cost** | Inspect daily and workspace totals, model mix and contributing sessions. Local Git changes provide context for a workspace. |
| **02 Tokens** | Compare input, output and cache traffic by model and day. |
| **03 Time** | Explore the week, month or year. Overlapping activity intervals count once in the combined view. |
| **04 Live** | Follow an agent and its delegation tree, jump to a session or replay a mission in Black Box. If Antigravity delegates to Codex and you Solo Codex, the active child stays visible with its parent identified. Replay matches primary and delegated sources. |
| **05 Plan** | Check available quota windows and reset times side by side. Each source refreshes independently. |

Cost estimates use [LiteLLM](https://github.com/BerriAI/litellm) rates and model-specific pricing rules. Actual subscription charges and plan limits can differ. Keel reads local records with a native Swift scanner, read-only SQLite access and incremental caches. The app bundles **zero Python**. Pricing, quota and release checks can use the network.

### History and sync

| Location | Contents |
|---|---|
| `~/Library/Application Support/Keel/` | Monthly history in `archive/YYYY-MM.json`, sync identity and blueprint wallpapers |
| `~/Library/Caches/Keel/` | Rebuildable scan, pricing and snapshot caches |
| `~/Library/Mobile Documents/com~apple~CloudDocs/Keel/` | Optional iCloud Drive sync. A custom folder is also supported. |

Cloud Sync is off by default. Each Mac publishes its own archive shards to avoid counting other devices twice. Local history retains daily totals after session files are pruned.

**Moving from AGYMonitor** is optional. If history is detected, choose **Import from AGYMonitor…** under **Data & Shortcuts**. The one-time, read-only import merges by source and day. Repeating it does not duplicate history. Keel can also copy language and appearance preferences once when its own are unset. All writes go to Keel, leaving the original archive and defaults untouched.

### Shortcuts

| Keys | Action |
|---|---|
| `⌘1–5` · `⌘[` / `⌘]` | Jump to a tab · move between months or years |
| `⌘R` · `⌘T` · `⌘I` | Refresh · cycle seven themes · switch Instrument / Classic |
| `↑` / `↓` then Return | Select a live session and jump to its window |
| Space · `←` / `→` | Play or pause Black Box · step between events |
| `⌘E` then `⌘C` / `⌘S` | Preview a specimen card, then copy or save the PNG |

### Build and verify

Use Xcode 16+ with Swift 6 and Python 3.9+ for the test suite.

```bash
git clone https://github.com/kuen54/Keel.git
cd Keel
bash scripts/check.sh --build
open build/Keel.app
```

`build.sh` compiles the universal app directly with `swiftc` and produces `build/Keel.app` (`com.kuen54.Keel`) and `dist/Keel.dmg`. For a stable local identity, run `bash setup_signing.sh` once before building. Without an explicit identity or a local **Keel Self-Signed** certificate, the build uses ad-hoc signing.

`Package.swift` isolates the Foundation-only `KeelCore` target and `KeelCoreTests` for `swift test`. Run `bash scripts/check.sh` for plist, localization, Python, [Golden Oracle](Tests/Fixtures/reference_scanner.py) differential and Swift tests. Adding `--build` also checks the bundle for Python files and verifies the code signature. See the [architecture map](docs/STATE_MACHINES.md) and [developer guide](AGENTS.md).

## 中文

Keel 在同一个面板里展示 **Antigravity、Codex 和 Claude Code** 的 API 等价费用、Token 用量、活跃时长、实时会话和套餐配额。三个来源都可以独立使用，也可以任选两个或全部汇总。切换标签页时，筛选范围保持一致。

### 安装 Keel 1.0.0

支持 macOS 13 及以上版本，兼容 Apple 芯片和 Intel。到 [发布页](https://github.com/kuen54/Keel/releases) 下载 `Keel.dmg`，把 `Keel.app` 拖到「应用程序」后打开。如果 macOS 拦截了已确认来源可信的构建，可在「系统设置 → 隐私与安全性」中选择「仍要打开」。

点击菜单栏的 Keel 图标或按 `⌥⇧A` 打开面板。显示位置可切换到刘海。界面支持简体中文、繁体中文、英语和日语。

### 选择数据源

打开「⋯ → 数据与快捷键」管理启用的来源。Keel 启动时会检测本地目录。Antigravity 覆盖 `~/.gemini/` 下的 `agy` CLI、桌面版和 IDE。Codex 包含本地会话与 `agy2codex` 委派任务。Codex 和 Claude Code 的默认目录分别是 `~/.codex/` 和 `~/.claude/`。

启用两个及以上来源后，顶部会显示**多来源命令栏**。筛选只改变展示范围，已启用来源仍会采集数据并发出提醒。

| 操作 | 效果 |
|---|---|
| 点击图标 | 加入或移出当前范围，至少保留一个来源 |
| `⌥+点击` | 单独查看该来源，再次操作恢复全部已启用来源 |
| `⌥1–3` | 按显示顺序切换第一个、第二个或第三个已启用来源 |
| `⌥0` | 恢复全部已启用来源 |

GPU 只用单色图标自身的几何形状呈现动效。Antigravity 从上到下显现，Codex 平滑旋转，Claude Code 从中心向外展开。Keel 标志分两步显现，先沿主干自下而上，再沿分支向外展开。跨来源委派进行时，图标之间的小箭头（`›`）指向接收任务的一方。

面板收起后，刘海和菜单栏会根据当前指标判断是否显示范围标记。如果选中的来源已覆盖全部有数据的来源，就按「ALL」处理，只显示读数。排除有数据的来源后，读数旁会显示当前选中来源的小图标。**所有已启用来源的 WAIT/ERR 提醒都会保留。**

### 五个标签页

| 标签页 | 可以查看的内容 |
|---|---|
| **01 费用** | 按天、工作区和模型查看费用，展开关联会话，对照本地 Git 变更。 |
| **02 Tokens** | 比较不同日期和模型的输入、输出与缓存用量。 |
| **03 时长** | 按周、月、年查看活跃时长。汇总时，重叠的活跃时间区间只计算一次。 |
| **04 Live** | 查看委派关系、跳转会话窗口或打开 Black Box 回放。例如 Antigravity 把任务交给 Codex 后，即使只看 Codex，运行中的子任务仍会显示，并注明父来源。回放也能按主来源或委派来源筛选。 |
| **05 套餐** | 并排查看可用配额和重置时间，各来源独立刷新。 |

费用按 [LiteLLM](https://github.com/BerriAI/litellm) 费率和模型定价规则估算，实际订阅账单和套餐限额可能不同。原生 Swift 引擎通过只读 SQLite 和增量缓存分析本地记录，应用无需 Python。定价、配额和版本检查可能访问网络。

### 历史与同步

| 路径 | 内容 |
|---|---|
| `~/Library/Application Support/Keel/` | 月度归档 `archive/YYYY-MM.json`、同步身份与蓝图壁纸 |
| `~/Library/Caches/Keel/` | 可重建的扫描、定价和快照缓存 |
| `~/Library/Mobile Documents/com~apple~CloudDocs/Keel/` | 可选的 iCloud Drive 同步目录，也可选择其他文件夹 |

云同步默认关闭。每台 Mac 只上传本机归档，避免重复汇总。清理原始会话文件后，本地归档仍可保留每日汇总。

**AGYMonitor 历史可按需一次性只读导入。** 检测到旧归档后，可在「数据与快捷键」选择「从 AGYMonitor 导入…」。Keel 按来源和日期合并，重复导入不会重复计数。首次运行时，如果 Keel 尚未设置语言和外观偏好，也可沿用旧设置。所有写入都在 Keel 内完成，旧归档与偏好保持原样。

### 快捷键

| 按键 | 操作 |
|---|---|
| `⌘1–5` · `⌘[` / `⌘]` | 切换标签页 · 切换月份或年份 |
| `⌘R` · `⌘T` · `⌘I` | 刷新 · 轮换七套主题 · 切换仪表与经典视图 |
| `↑` / `↓` 后按回车 | 选中实时会话并跳到所在窗口 |
| 空格 · `←` / `→` | 播放或暂停回放 · 切换关键事件 |
| `⌘E` 后按 `⌘C` / `⌘S` | 预览月度海报后复制或保存 PNG |

### 构建与验证

测试需要 Xcode 16 及以上版本、Swift 6 和 Python 3.9 及以上版本。

```bash
git clone https://github.com/kuen54/Keel.git
cd Keel
bash scripts/check.sh --build
open build/Keel.app
```

`build.sh` 直接用 `swiftc` 编译通用二进制，生成 `build/Keel.app`（`com.kuen54.Keel`）和 `dist/Keel.dmg`。需要稳定的本地签名时，可提前运行一次 `bash setup_signing.sh` 创建「Keel Self-Signed」证书。未指定签名身份且没有该证书时，构建会使用临时签名。

`Package.swift` 仅供测试使用。`swift test` 运行依赖纯 Foundation 核心 `KeelCore` 的 `KeelCoreTests`。`bash scripts/check.sh` 还会检查 plist、四语文案、Python 测试和 [Golden Oracle](Tests/Fixtures/reference_scanner.py) 差分结果。加上 `--build` 会打包应用与 DMG，确认应用内没有 Python 文件并严格校验签名。详见[状态机索引](docs/STATE_MACHINES.md)和[开发指南](AGENTS.md)。

## Acknowledgments · 致谢

The architecture and notch interaction draw on [CCCostMonitor](https://github.com/kuen54/CCCostMonitor).

架构设计与刘海交互参考了 [CCCostMonitor](https://github.com/kuen54/CCCostMonitor)。

## License · 许可

[Apache License 2.0](LICENSE)
