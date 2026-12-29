# Keel × `agy2codex` v2 兼容性审计与技术改造方案

> **审计基线**：
> - `Keel`: `main` @ `53ced2c1b8c8b531fdcc997784909bebb04ba5c5`（含 42/42 `DelegationCollaborationTests` 验证）
> - `agy2codex`: `main` @ `b63498d632e8c922ba532b91649276ec922e123e`（PR #10 `36d8ee7` v2 架构升级）
> - **联合审计**：Gemini + OpenAI Codex（`gpt-6.3-astra --effort high --mode readonly`，job `cdx-20261229-090654-8a7a6e`）双路独立交叉核验，已对照本机全部 17 份真实 manifest（含 12 份 v2 实时产物）与双方源码精确行号。

---

## 1. 总结与核心结论

**基础协议 100% 向后兼容，无解析拒绝、目录扫描冲突或崩溃；但存在 3 项 P0 行为/安全兼容缺陷和 2 项 P1 条件性硬边界缺口，建议按 Tier 1 → Tier 2 分阶段改造。**

- **不需要升级 Manifest 主版本号**：`agy2codex` v2 仍写入 `"schemaVersion": 1`（`agy2codex/src/agy2codex.py:33,5203`），仅通过独立的 `"resultSchemaVersion": 2` 标识 9 字段结果协议。Keel 绝不能通过 `schemaVersion == 2` 或 `backend == "app-server"` 猜测 v2 能力。
- **不需要引入 `agy2codex` 运行时依赖**：继续严守 Keel 的只读、工具无关、无副作用边界（`Keel/AGENTS.md:29-33,86`）。
- **两仓小协同提示**：本方案聚焦 Keel 侧改造；同时记录了 2 处 `agy2codex` 侧轻量协同建议（限制写回 manifest 的 `roundDiffStat` 字节上限、同步更新 `agy2codex/DESIGN.md:298` 旧命令示例），避免大 diff 触发 Keel 的 256 KiB 上限。

---

## 2. 已确认完全兼容的范围（无需改动）

| 维度 | `agy2codex` v2 实际行为 | `Keel` 现状与验证 |
|---|---|---|
| **Manifest 基础解析** | `schemaVersion: 1`，新增字段（`resultSchemaVersion`, `committedRounds`, `contextWindowFillPct`, `steerReceipts`, `handoffFromJobId`, `forkedFromJobId`, `takeover`, `quarantined` 等） | `Sources/Core_Sessions.swift:2058-2166` 忽略未知字段，本机 12 份真实 v2 manifest 全部 0 拒绝 |
| **生命周期状态枚举** | `starting`, `running`, `done`, `need_parent_input`, `blocked`, `failed`, `human_takeover`, `cancelled`（`abandon` 写 `cancelled` + 附加字段） | `Sources/Core_Models.swift:662-681` 8/8 精确匹配，无需新增 `DelegationState` 枚举值 |
| **子目录隔离** | 新增 `receipts/`，连同 `jobs/`、`locks/`、`worktrees/` 分目录存放 | `Sources/Core_MonitorState.swift:198`、`Sources/SessionReplayService.swift:1765-1777` 仅扫顶层非隐藏 `*.json` 普通文件，不误扫子目录与 `round-N-record.json` |
| **`watch` / `steer` 命令语法** | `agy2codex watch <jobId>`、`agy2codex steer <jobId> --message "..."` 保持兼容 | `Sources/Core_Sessions.swift:2034-2042` 语法一致（仅需补充 `finalizing` 禁 Steer 与空消息模板说明） |
| **`unix://` 远程运行存活** | 连接已有 daemon 时 `childPid == null`、仅 `supervisorPid` 存活 | `Sources/Core_Sessions.swift:2433-2447`、`Sources/SessionMonitor.swift:868-874,1230-1242` 已认可 `supervisorPid` 并正确排除非交互终端误绑 |
| **`phase` 基础映射** | `thinking`, `executing_command`, `editing_files`, `responding`, `planning`, `finalizing`（v2 另有 `calling_mcp`, `searching_web`） | `Sources/Core_UIState.swift:60-71` 现有 6 项精确匹配，`finalizing` 正确抑制误报 `STALLED`；未映射阶段安全返回 `nil` |

---

## 3. Tier 1：必修兼容性改造（P0 × 3 + P1 × 2）

### P0-1：`takeover` 命令与四语风险文案与 v2 租约 / `handback` 语义失配

**问题事实与证据**：
1. Keel 目前在两处构造接管命令（`Sources/Core_Sessions.swift:1924-1952,1958-2006`）：
   ```sh
   agy2codex takeover <jobId> && codex resume --all --include-non-interactive <tid>
   ```
2. 在 `agy2codex` v2（`src/agy2codex.py:7555-7745`、`src/agy2codex_workspace.py:485-526`）中，`takeover` **不再释放锁**，而是把 checkout 转入人工接管租约：
   - 不带 `--exec` 的 `agy2codex takeover <jobId>` 会创建 **永不自动过期的 `manual` 租约**（无 PID）；后续外部 `codex resume` 既不自动 `cd` 到 `workDir`（`--worktree` 极易 cwd 错位），也不做子进程环境清理；退出交互会话后 checkout **永久卡死在 `active_takeover`**，阻塞所有 `start`/`resume`/`handoff`/`fork`/`cleanup`，直到用户手动执行 `agy2codex handback <jobId>`。
   - 带 `--exec` 的 `agy2codex takeover <jobId> --exec`（v1 `36d8ee7^:src/agy2codex.py:7518,8571` 和 v2 均已支持）会自动验证 worktree、切入 `workDir`、登记 `exec` PID 身份并直接 `execvpe` 启动 `codex resume`；退出后同样需通过 `handback` 显式归还自动化控制权。
3. Keel 四种语言的 12 处风险提示（`Sources/Localization.swift:479,500-501,1002,1023-1024,1525,1546-1547,2048,2069-2070`）及 `docs/DELEGATION_MANIFEST_SPEC.md:145-184,252` 均仍承诺 **「停止工作进程并释放仓库锁 / releases its lock」**，会直接误导用户。
4. 术语冲突：Keel 里的 `handoffOnly` / `Copy Handoff`（"仅交接"）在 `agy2codex` v2 中与新建上下文转移任务的子命令 `agy2codex handoff` 同名，极易混淆。
5. Pila 视角缺陷：`Sources/Views_PilaSession.swift:803` 当前对**所有运行中任务**都把 `Codex ↗` 的 tooltip 绑定到 `delegationCodexRisk`（要求执行 Copy Takeover），对非 `agy2codex` 的未知 harness 与 Instrument 行为不一致。

**设计方案**：
1. **统一纯核心命令策略（单一真相源）**：
   - 在 `Sources/Core_Sessions.swift` 抽取统一的 `SessionLogic.resolveDelegationTakeoverCommand(...)`，供 `DelegationManifestRecord.fullTakeoverCommand`、`SessionInfo.takeoverCommandForCopy`、`DelegationItem` 与 `resolveDelegationActionCapability` 共同调用（覆盖 `:607-614,669-689,2908-2914,2967,3013-3022,3102-3108,3155`）。
   - **分级命令矩阵**（保持 v1 / `delegate-codex` / 第三方编排器严格向后兼容）：

| `harness` | 版本/能力信号 | 合法 manifest `childThreadId` | 推荐复制命令 | 说明 |
|---|---|---|---|---|
| `agy2codex` | 具备 v2 显式特征（见下方识别规则） | **有**（来自 manifest 本身且通过严格校验） | `agy2codex takeover <jobId> --exec` | 自动 `chdir(workDir)`、清理环境、登记 `exec` 租约并直连 `codex resume` |
| `agy2codex` | 具备 v2 显式特征 | 无（或仅 PID/旧提示反推） | `.awaitingThread`（`starting`）或手动接管 `agy2codex takeover <jobId>`（`running`/fault） | `--exec` 强依赖 manifest 中的 `childThreadId`，不可用反推 TID 猜测 |
| `agy2codex` | 纯 v1 manifest（无任何 v2 字段） | 有 | `agy2codex takeover <jobId> && codex resume --all --include-non-interactive <tid>` | 100% 保持既有行为，不破坏老版本 CLI |
| `delegate-codex` | 任意 | 有 / 无 | 保持原命令（`delegate-codex takeover <jobId> [&& codex resume ...]`） | 旧别名兼容不破坏 |
| `null` / 未知 / 第三方 | 任意 | 有 | `codex resume --all --include-non-interactive <tid>` | 零配置原生恢复，永不插值未授权 `harness` |

   - **v2 能力识别规则**（禁止按 `schemaVersion` 或 `backend` 猜测）：仅当 `harness == "agy2codex"` 且 manifest 出现明确的 v2 契约键之一（`resultSchemaVersion`, `committedRounds`, `checkoutRealpath`, `takeoverPending`, `takeover`, `quarantined`, `abandoned`, `handedBackAt`, `handoffFromJobId`, `forkedFromJobId`, `steerReceipts`, `contextWindowFillPct`, `handoffRecommended`）时判定为 v2 能力。
2. **四语文案与术语修正**：
   - `delegationRiskTakeover`（v2 `--exec`）：明确说明「停止 worker 并由人工占用工作区，自动切入任务目录并恢复 Codex；退出后需执行 `agy2codex handback <jobId>` 归还」。
   - 手动接管（无 thread 时）：文案改标为「手动接管 / Manual Takeover」（避免与 `agy2codex handoff` 混淆），说明「仅停止 worker 并取得人工接管权，不启动 Codex；完成后需用 `handback` 归还」。
   - `delegationCodexRisk`：改为中性准确表述（「运行中请仅在 Codex 查看；编辑前先复制并执行接管命令停止 worker，结束后记得 `handback`」），并修复 `Views_PilaSession.swift:803` 仅对允许接管的 harness 显示接管提示、其余仅显示 `delegationCodexViewOnly`。
   - 保留 `LiveCopyAction.handoffOnly` 内部枚举名兼容（或加清晰注释），仅修正用户可见文案与 spec。
   - **不新增 `handback` 自动执行或额外复制按钮**（在文案中提示即可，保护极简抽屉和只读边界）。

---

### P0-2：保护态（`stopPending` / `takeoverPending` / `quarantined` / 人工租约）与动作指纹安全闭环

**问题事实与证据**：
1. 在 `agy2codex` v2 中，**终态不再等于物理停机完成**：
   - `cancel` / `takeover` 在发信号前即先写 `state = "cancelled" / "human_takeover"` 并置 `stopPending: true`（`agy2codex/src/agy2codex.py:7260-7274,7585-7599`）。
   - `abandon` 写 `state = "cancelled"`, `abandoned: true`, `quarantined: true`, `stopPending: true`, `physicalStopProven: false`（`:7853-7856`）；后续 `cleanup --clear-quarantine` 后 `quarantined` 会清掉，但 `abandoned` 可能仍为 `true`（`:7886-7890`）。
   - `unix://` 远程 turn 在运行失败或 supervisor 异常退出时可能出现 `remoteTurnConfirmedTerminal: false` 或 `remoteTurnSubmitUncertain: true`（`:2264-2287`）。
   - **关键不变量**：健康运行中的 `unix://` turn 也会持久化 `remoteTurnConfirmedTerminal: false`（`agy2codex/src/agy2codex.py:3367-3370`），因此**绝不能**单凭 `remoteTurnConfirmedTerminal == false` 把正常运行的远端任务误判为异常！
2. Keel 现状缺陷：
   - `Sources/Core_Sessions.swift:2703-2737,2759-2768` 完全忽略 `takeover`、`takeoverPending`、`stopPending`、`quarantined`、`abandoned`、`physicalStopProven`，导致 `cancelled + stopPending` 会进入 30s 静默折叠；`failed`/断联任务或 `finalizing` 阶段仍可能展示不安全的 `Takeover` / `Steer` 操作（而 `app_server_backend.py:5299-5315` 已明确拒绝非 `accepting` 态的 `steer`）。
   - `DelegationActionFingerprint`（`Sources/Core_Sessions.swift:274-290`）未覆盖同轮 `runId` 变化、checkout 身份变化、保护状态变化与 takeover `epoch`；且 `SessionStore.verifiedCopyCommand`（`Sources/SessionStore.swift:750-769`）与 `Views_Session.swift:1067-1069,1615-1619` 的复制路径未统一校验 `sourceAuthEpoch`（而 Pila 路径已校验）。
   - `Core_Replay.swift:3357-3369` 将「已归还（`handedBackAt`）」「已隔离（`quarantined`）」「停止待确认（`stopPending`）」统一显示为 `Cancelled`。

**设计方案**：
1. **严格可选扩展字段 + 纯核心派生保护态**：
   - 在 `Sources/Core_Models.swift` 为 `DelegationManifestRecord` 增加可选、类型严格的只读元数据字段：
     - `runId: String?`、`checkoutIdentity: String?`（来自 `checkoutRealpath ?? effectiveWorkDir`，仅作比较标识，不作任何文件 I/O 路径）
     - `stopPending: Bool`、`stopPendingRunId: String?`、`takeoverPending: Bool`、`takeoverKind: String?`（`manual` / `exec`）、`takeoverEpoch: String?`、`handedBackAt: Date?`
     - `abandoned: Bool`、`quarantined: Bool`、`physicalStopProven: Bool?`
     - `appServerUrlKind: String?`（仅区分是否为 `unix` 远端，绝不连接 socket）、`remoteTurnConfirmedTerminal: Bool?`、`remoteTurnSubmitUncertain: Bool`
     - `hasV2HarnessContract: Bool`（按 P0-1 的显式字段集合计算）
     - `hasMalformedProtectionFields: Bool`（当任一保护字段存在但类型错误，例如 `quarantined: "yes"`，保留记录可见性但 fail-closed 关闭高风险动作）
   - 在纯核心派生独立枚举 `DelegationProtectionState`（不污染 `DelegationState`），按优先级判定：
     1. `.quarantined`：`quarantined == true`（或 `abandoned == true && physicalStopProven != true && handedBackAt == nil`）
     2. `.takeoverPending`：`takeoverPending == true`
     3. `.stopUnconfirmed`：满足 `agy2codex_common.py:812-833` 同构条件——`stopPending == true` 且 `(stopPendingRunId == nil || stopPendingRunId == runId)`，或远程 `unix` 任务处于终态/supervisor 失活且 `(remoteTurnConfirmedTerminal == false || remoteTurnSubmitUncertain == true)`
     4. `.humanHeld(kind:epoch:)`：`state == .humanTakeover` 且 `!takeoverPending`（含 `takeover != nil`）
     5. `.handedBack`：`handedBackAt != nil` 且不在上述状态
     6. `.malformed`：`hasMalformedProtectionFields == true`
     7. `.normal`
2. **动作门控与指纹加固**：
   - `DelegationActionFingerprint` 新增：`runId`、`mode`、`checkoutIdentity`、`protectionState`、`takeoverEpoch`（`DelegationKey` 保持不变；高频遥测字段如 `contextWindowFillPct` 不入指纹，避免刷屏导致点击误报 `taskUpdated`）。
   - 统一 `SessionStore.verifiedCopyCommand` 与 Instrument/Classic/Pila 全部复制入口校验 `sourceAuthEpoch`。
   - **安全门控规则**：
     - `protectionState != .normal`（`quarantined` / `takeoverPending` / `stopUnconfirmed` / `humanHeld` / `malformed`）时：**禁用 `Takeover` / `Resume` / `Steer`**，仅保留只读的查看、父会话跳转和回放。
     - `phase == "finalizing"` 时：**禁用 `Steer`**（与 `app_server_backend.py:5299-5315` 对齐）。
     - `Steer` 命令提示补充说明 `--message ""` 是待填模板（`agy2codex.py:6237-6241` 会拒绝空消息原样执行）。
     - `unix://` 远程任务在 `state.isActive` 但 `supervisorPid` 已退出时，状态副标题显示「监督进程已退出，远端停止未确认」，不错误宣称远端已停机。
     - `stopUnconfirmed` / `quarantined` 的 `cancelled` 任务**不进入** 30s 静默折叠；保护状态标签仅附着在已验证父项或已有详情/Replay 上，绝不新增虚假忙碌节点、重复声响或永久占据 Radar。
   - **Replay 终态回流 beam 标签**（`Core_Replay.swift:3357-3369`）：按 `protectionState` 区分 `Quarantined` / `Stop Unconfirmed` / `Handed Back` / `Cancelled`。

---

### P0-3：`exec` 多轮流预览跨轮泄露上一轮私有内容

**问题事实与证据**：
- `agy2codex` 的 `exec` 后端同时写分轮文件 `round-<N>-events.jsonl` 与无 `round` 字段的累计 `events.jsonl`（`agy2codex/src/agy2codex.py:4359-4366,5926-5927`）；`agy2codex_context.py:314-325` 已专门规避该问题（优先读 `round-<N>-events.jsonl`，仅单轮时允许累计无标签文件）。
- Keel 的 `DelegationTailReader`（`Sources/SessionStore.swift:1055-1071`）在 `stream.jsonl` 缺失时直接回退累计 `events.jsonl`，且 `parseDelegationStreamTail`（`Sources/Core_Sessions.swift:4375-4379`）接受 `event["round"] == nil`。当 `exec` 任务刚进入 Round 2、尚未产生新输出时，Keel 抽屉会直接把 **Round 1 的私有事件** 误显示为 Round 2 的实时活动！

**设计方案**：
1. 在 `DelegationTailReader.readTail`（`Sources/SessionStore.swift:1039-1074`）传入经过校验的 `backend: String?` 与 `runId: String?`，继续严格用固定目录 FD + `openat(..., O_NOFOLLOW | O_NONBLOCK)` 仅从受信 `jobs/<safeJobId>/` 内按规则选文件（永不读取 JSON 里的任意路径）：
   - `backend == "exec"`（或未知老后端）：优先打开 `round-<round>-events.jsonl`（`round >= 1`）；仅当 `ENOENT`（严格区分 `ELOOP`/符号链接拒绝，拒绝时直接返回空）且 `round == 1` 时，才回退累计 `events.jsonl`。若 `round > 1` 需回退累计 `events.jsonl`，必须**严格要求** `parseStrictInt(event["round"]) == round`（拒绝 `event["round"] == nil`）。
   - `backend == "app-server"`：优先 `stream.jsonl`；仅 `ENOENT` 时回退 `round-<round>-events.jsonl` →（仅 `round == 1` 允许无标签）`events.jsonl`。
2. `DelegationTailReader.Stamp` 增加 `fileKind`（`stream` / `roundEvents` / `cumulativeEvents`）与 `runId`，防止同轮重跑或切换文件时命中旧缓存。
3. 保留既有全部安全护栏：目录 FD 钉死、`O_NOFOLLOW`、`S_IFREG`、尾部 `<= 24 KiB`、最多 5 条、授权代次复核与抽屉关闭即取消轮询。Pila 当前无流预览，不新增轮询。
4. 同步更新 `docs/DELEGATION_MANIFEST_SPEC.md:190-192`、`docs/MULTI_HARNESS_UX_SPEC.md:41` 以及 `Tests/KeelCoreTests/DelegationCollaborationTests.swift:3207-3247`（拆分当前放行 R2 无标签行的旧断言，补齐空 R2、累计混轮、符号链接、FIFO、截断 UTF-8、权限撤销测试）。

---

### P1-1：大 Manifest 超过 256 KiB 静默消失 + 读取路径防软链与 Replay 缓存一致性

**问题事实与证据**：
1. `agy2codex` v2 在每轮结束时将 `git diff --stat` 原样写入 manifest 的 `roundDiffStat`（`agy2codex/src/agy2codex.py:1522-1533,2124`），并累积 `committedRounds` 与 `steerReceipts`。实测构造 5,000 行 diff stat 的单字段 JSON 已达 **275,026 字节**，直接超过 Keel 的 `256 KiB`（262,144 字节）跳过阈值（`Sources/Core_MonitorState.swift:137`、`Sources/SessionReplayService.swift:1765`）——可能导致任务恰好在结束瞬间从 Keel 中静默消失（丢失 `INPUT`、故障气泡和 Replay 关联）。
2. 当前 manifest 读取路径（`Sources/SessionMonitor.swift:1117-1123`、`Sources/SessionReplayService.swift:1765-1776`）在 `stat` 后调用 `Data(contentsOf:)`，尚不具备 `DelegationTailReader` 的固定目录 FD + `O_NOFOLLOW` + `fstat(S_IFREG)` 保证；且 Replay 缓存（`SessionReplayService.swift:1769`）仅按 `(size, mtime)` 缓存，未纳入 `inode`，原子替换产生同大小同秒 mtime 时可能命中陈旧缓存。

**设计方案**：
1. **Keel 侧（统一有界安全读取）**：
   - 抽取共用 helper（如 `AppFS.readBoundedRegularFileInDir(dirFd:name:maxBytes:)`），用 `openat(..., O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)` + `fstat(S_IFREG)` + 有界读取（建议上调至 **512 KiB** 并在 `DELEGATION_MANIFEST_SPEC.md` 同步声明，同时保留严格硬上限，绝不无限读）。
   - `DelegationDirectoryCache.File` 区分 `.oversized(Stamp)` 与 `.parseFailed(Stamp)`，避免静默复用过期动作或缓存旧文件；`SessionReplayService.delegationManifestCache` 键补充 `inode` 与纳秒级 `mtime`。
2. **`agy2codex` 侧协同建议（独立小 PR）**：
   - 在 `agy2codex` 中对写入 manifest 的 `roundDiffStat` 做一个安全字节截断（例如 `<= 16 KiB`，完整 diff stat 留在 `round-<N>-record.json`），从源头保证 manifest 长期远小于 256 KiB；同步修正 `agy2codex/DESIGN.md:298` 旧版 takeover 命令示例。

---

### P1-2：Combined Black Box Replay 单任务时间窗归属边界

**问题事实与证据**：
- `Sources/Core_Replay.swift:2942-2956` 目前**仅当同一 track 存在多个 manifest（`rounds.count > 1`）时**才按 `[startedAtEpoch, endedAtEpoch]` 裁剪 rollout 步骤。
- 对 v2 场景，这会带来两类偏差：
  1. **单任务 `human_takeover` 后的人工交互步骤**：用户接管并继续在原 `childThreadId` 上对话，这些人工步骤可能落入该单任务的 Replay 轨道并被算进委派耗时/成本。
  2. **`fork` 出的 rollout**：若 Codex `thread/fork` 产生的 rollout 文件包含分叉前的历史事件且存在无 `responseKey` 的工具/系统步骤，单任务不裁剪会把分叉前历史计入本次委派。

**设计方案**：
- 在 `Core_Replay.swift:2942-2956` 对具备充分时间边界证据的单任务也按 `[startedAtEpoch, endedAtEpoch]`（含小容差，如前 `-2s`）裁剪主轨与嵌套后代步骤；特别是 `human_takeover` / `handedBack` 场景，以 `endedAtEpoch`（接管发生时间）作为上界，排除接管后的人工操作。
- 同一任务经过多轮 `resume` 且无完整每轮边界时，保留累计窗口并显式标记累计语义，不伪造未验证的精确轮次边界。

---

## 4. Tier 2：高价值 v2 观测增强（可选，与 Tier 1 解耦）

所有 Tier 2 增强均严格遵守：**仅展示有限/非负/强类型字段、缺失不补零、420pt 零溢出、Instrument 与 Pila 双模式同步测量、列表行/Radar/Notch 不新增噪音徽标或告警**。

| 增强项 | 数据来源（v2 Manifest / Stream） | Keel 呈现与严格护栏 |
|---|---|---|
| **① `readonly` 模式 + 上下文遥测（推荐优先）** | `mode`（Keel `:2149` 已解析但未传给 `DelegationItem`）、`contextWindowFillPct`、`compactionCount`、`handoffRecommended` | - 在两套视觉模式的详情抽屉内最多新增 1 行紧凑摘要（如 `READ-ONLY · CTX 78% · COMPACT 1×`），`handoffRecommended` 放 tooltip / a11y 提示。<br>- **防脏数据不变量**：`agy2codex resume`（`src/agy2codex.py:5966-5970`）会清空 `contextWindowFillPct`/`handoffRecommended` 但未显式重置 `compactionCount`，因此 `state == .starting` 时**不显示** `compactionCount`。<br>- 绝不用 manifest 百分比反推 token 或覆盖 `Core_LiveTelemetry` 的本地 `/compact` 计算。<br>- `mode == "readonly"` 支持同目录多并发读者，按 `jobId` 独立显示，不按目录合并；默认弱化主动接管推荐（接管会要求独占写权）。<br>- 同步更新两套高度测量：`Core_UIState.swift:335-347`（Classic/Instrument）与 `Core_UIState.swift:880-906`（Pila `pilaDetailHeight`）。 |
| **② 补齐 `phaseCue`（MCP / Web）** | `phase: "calling_mcp"` / `"searching_web"`（`app_server_backend.py:2132-2148`） | `Core_UIState.swift:60-71` 补充 `"calling_mcp" -> "MCP"`、`"searching_web" -> "WEB"`（仅 2 行，零布局风险）。 |
| **③ `steer.delivery` 回执语义美化** | `stream.jsonl` 中的 `steer.delivery`（`observationOutcome`: `delivered` / `not_observed` / `unverifiable` / `pending`） | 在 `parseDelegationStreamTail`（`Core_Sessions.swift:4428-4433`）将已知 `observationOutcome` 映射为四语固定短句，按 `(round, turnId, clientId)` 合并乱序回执且「已送达不倒退」；**严禁**透出 `message`、`images`、`error` 或任意未白名单的 `steer.*` 后缀。 |
| **④ `handoff` / `fork` 血缘注释 & R2+ 起点证据** | `handoffFromJobId`、`forkedFromJobId`、`timings.turnStartedAt` / `spawnedAt` | - 详情抽屉仅展示只读来源注释（如 `From <shortJobId>`），绝不改变 Live/Radar 的 AGY 父子归属，也不跨 source 授权追溯源任务。<br>- Replay 中优先使用本轮可信 `timings.turnStartedAt`（`app-server`）作为 R2+ 本轮派发证据，缺失时保持现有 `replayTargetUnavailable` 诚实降级（绝不拿 `committedRounds` 伪造派发时间）。 |

---

## 5. 明确不做（Non-Goals / 架构红线）

为守住 Keel 作为只读遥测仪表的简洁性与安全边界，本方案明确**不做**：
1. **不执行或自动生成写/破坏性运维命令**：不在 Keel 中自动执行或新增 `handback`、`abandon`、`cleanup`、`cancel`、`handoff`、`fork`、`read` 的一键执行/复制芯片，也不生成 `--request-id`。
2. **不触碰 `agy2codex` 内部运行态**：不连接 `controlSocketPath` 或 `unix://` daemon、不读取 `locks/`、`receipts/`、`round-<N>-result.json` 正文或 prompt 文本，绝不信任 JSON 中的 `jobDir` / `resultPath` / `checkoutRealpath` 去发起任何文件 I/O。
3. **不升级 Manifest 主版本号**：保持 `DELEGATION_MANIFEST_SPEC` 为 v1 增量扩展，兼容所有第三方编排器。
4. **不在主列表行、Radar 或 Notch 增加新告警噪声**：保护态与遥测细节收敛在详情抽屉与 Replay 内，不新增虚假忙碌节点或额外提示音。

---

## 6. 并行执行 DAG（供 Codex / Swarm 实施）

遵循「薄 Phase 0 契约 → 3 条文件不交叠的并行 Track → 单一整合者合入 UI/四语/测试」结构：

```text
Phase 0 (契约与模型，单 Track)
  ├── Core_Models.swift (新增可选 v2 扩展字段 + DelegationProtectionState)
  ├── docs/DELEGATION_MANIFEST_SPEC.md (先定稿契约与 512 KiB/保护态/takeover 规则)
  └── 固定 JSON 夹具样例（v1 / v2 exec / v2 manual / abandon / unix / oversized）
          │
          ├──────────────────────────┬──────────────────────────┐
          ▼                          ▼                          ▼
Track A: 核心动作与指纹        Track B: 有界读取与按轮尾读    Track C: Replay 时间归属
(Core_Sessions.swift          (Core_MonitorState.swift      (Core_Replay.swift
 动作/保护态/指纹 +            + SessionMonitor.swift        + SessionReplayService.swift
 SessionStore.swift            + SessionStore.swift 尾读     缓存 inode + 单任务窗裁剪
 copy 授权代次校验)            + AppFS 有界 FD 读取)         + Replay 保护态回流标签)
          │                          │                          │
          └──────────────────────────┴──────────────────────────┘
                                     ▼
Phase 2: UI / 四语文案 / Spec 统一整合 (单一整合者，避免合并冲突)
  ├── Core_UIState.swift (保护态投影 + 两套高度预算 + 可选 Tier 2 字段)
  ├── Views_Session.swift + Views_PilaSession.swift (含 Pila:803 修复)
  ├── Localization.swift (EN / ZH-Hans / ZH-Hant / JA 四语同步)
  └── docs/MULTI_HARNESS_UX_SPEC.md
                                     ▼
Phase 3: 跨模块回归测试与全量验证
  ├── DelegationCollaborationTests.swift (拆 R2 无标签断言 + 新增 P0-1/2/3 & P1-2 回归)
  ├── MonitorStateTests.swift (512 KiB 边界 / oversized / inode 替换)
  ├── UIStateTests.swift + PilaLiveTests.swift + PilaV41RegressionTests.swift
  └── swift build && swift test (全量绿灯)
```

> **文件所有权防冲突规则**：`Core_Sessions.swift`、`Core_UIState.swift`、`Localization.swift`、`DelegationCollaborationTests.swift` 属于高扇入核心文件，在并行阶段分别只归属单一 Track 或推迟到 Phase 2/3 统一整合，避免工作树合并冲突。

---

## 7. 关键验收测试用例清单

1. **P0-1 Takeover 矩阵**：`agy2codex` v2（有 manifest `childThreadId` → `--exec`；仅 PID 匹配/无 thread → 手动接管且标签非 Handoff；`starting` 无 thread → `.awaitingThread`）、`agy2codex` v1（保持 `&& codex resume`）、`delegate-codex`（保持旧格式）、未知 harness（仅原生 `codex resume`）、非法 `jobId`/伪造 `takeoverCommand`（返回 `.none`）；Pila 与 Instrument 的 `Codex ↗` tooltip 一致性。
2. **P0-2 保护态与指纹**：`cancel` + `stopPending`（同 `runId` 阻断，过期 `stopPendingRunId` 不误阻断）；`abandon` → `quarantined` → 清除隔离但保留 `abandoned`；`manual` / `exec` 接管 → `handback`；健康 `unix://`（`remoteTurnConfirmedTerminal=false` 但 `supervisorPid` 存活，**不可**误判故障）vs `unix://` 断联（`supervisorPid` 退出 → 明确提示远端停止未确认）；`finalizing` 禁 `Steer`；畸形保护字段（fail-closed）；同轮换 `runId`/换 `epoch`/切换 `sourceAuthEpoch` 触发 `taskUpdated`。
3. **P0-3 按轮流预览**：`exec` R1 正常读 `round-1-events.jsonl` 与单轮回退 `events.jsonl`；`exec` R2 空文件不泄露 R1 累计事件；累计混轮严格按 `round` 过滤；符号链接（`ELOOP`）与 FIFO 拒绝；截断 UTF-8 尾块不崩溃；切换 `runId` 不命中旧缓存。
4. **P1-1 有界读取与缓存**：临界大小（`<= 512 KiB` 成功，`> 512 KiB` 明确标记 `.oversized` 不复用旧动作）；原子替换同大小同秒不同 `inode` 正确刷新 Replay 缓存；符号链接 manifest 拒绝。
5. **P1-2 Replay 时间窗**：单任务 `human_takeover` 排除接管后人工步骤；`fork` 单任务裁剪分叉前无 `responseKey` 历史；TimeWarp 单调性不变；禁用 Codex 源时保持 synthetic span 零虚构成本。
6. **Tier 2（若一并实施）**：`readonly` 多并发读者同目录独立展示；`resume` 后 `starting` 不显示上一轮遗留 `compactionCount`；四语 420pt 静态渲染零裁切与 Pila/Instrument 高度预算一致。
