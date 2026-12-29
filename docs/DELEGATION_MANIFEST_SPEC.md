# Keel Read-Only Delegation Manifest v1 Specification

Keel observes cross-agent delegations (for example, an Antigravity session delegating work to OpenAI Codex CLI or another external agent harness) through an **open, tool-agnostic, read-only JSON manifest protocol**.

Any orchestrator, wrapper script, or CLI harness can surface live cross-agent progress, 04.1 Radar parent–child links, urgency bubbling, safe takeover commands, and Cross-Harness Combined Black Box Replay in Keel simply by writing Delegation Manifest v1 files.

> **Strict Read-Only Contract**: Keel NEVER creates, modifies, or deletes manifest files, NEVER spawns or terminates delegated child processes, and NEVER executes arbitrary commands from manifest JSON.

---

## 1. Storage Location & Atomic Write Discipline

### Canonical Directory

```text
~/.gemini/antigravity-cli/delegations/<jobId>.json
```

Resolved exclusively through `AGYLocator.delegationsDir(home:envDelegationsDir:)` (`Sources/Core_AGYLocator.swift`).

### Environment Override Precedence

When Keel reads the process environment via `AGYLocator.resolvedDelegationsEnvDir(environment:)`, overrides are checked in order:

1. `AGY_DELEGATIONS_DIR` — tool-agnostic standard override
2. `AGY2CODEX_DIR` — reference harness override
3. `DELEGATE_CODEX_DIR` — legacy compatibility override
4. Default: `~/.gemini/antigravity-cli/delegations`

### File & Atomicity Rules

- **Filename Binding**: `<jobId>.json`, where `jobId` passes `AGYLocator.isSafeConversationId` (non-empty, no leading `.`, no `..`, no `/` or `\`, no NUL or ASCII control characters). Both live monitoring (`SessionMonitor`) and Black Box Replay (`SessionReplayService`) share ONE strict decoder (`SessionLogic.parseDelegationManifestJSON(_:expectedFilename:)`) that rejects any manifest whose filename stem does not match `jobId` (preventing misnamed files from spoofing another job's round or metadata).
- **Atomic writes**: Writers MUST write to a dot-prefixed temporary file in the same directory (e.g., `.tmp-<jobId>-<pid>.json`) and atomically `rename(2)` it over `<jobId>.json`. Keel ignores dot-prefixed entries and non-`.json` files.
- **Bounded reads**: Live and Replay must pin the configured directory by file descriptor and open only top-level manifest names with `openat(dirFd, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)`. Check the opened descriptor with `fstat` and require `S_IFREG`. Reject symlinks, special files and empty files. Bound the read itself to **512 KiB** (524,288 bytes inclusive), even if the file grows. Never parse a truncated prefix.
- **Cache identity**: For each filename, both readers must compare `(device, inode, size, nanosecond mtime)` from the opened file. An atomic replacement invalidates the old entry even when size and timestamp match. Record files over the limit as `.oversized(Stamp)` separately from in-limit decoding failures (`.parseFailed(Stamp)`). Both replace the prior observation. Only a verified entry can supply a record or actions. Never reuse stale actions for an oversized file.

---

## 2. Manifest JSON Schema (`schemaVersion: 1`)

### Example Payload

```json
{
  "schemaVersion": 1,
  "jobId": "20261215-110210-a1b2c3d4",
  "harness": "agy2codex",
  "parentConversationId": "9aa33225-ae74-4386-9e1a-6bc707509d14",
  "rootConversationId": "51cdf03b-9075-482e-b3ba-9de4b9732b37",
  "parentAppDataDir": "/Users/alice/.gemini/antigravity-cli",
  "parentSource": "antigravity",
  "childSource": "codex",
  "childThreadId": "0199a001-bbbb-7000-8000-000000000001",
  "childPid": 4242,
  "supervisorPid": 4241,
  "repoRoot": "/Users/alice/Developer/project",
  "workDir": "/Users/alice/.codex/worktrees/4ef2/project",
  "isWorktree": true,
  "baseCommit": "abc1234",
  "title": "Implement settings panel",
  "model": "gpt-6.3-astra",
  "effort": "high",
  "mode": "yolo",
  "round": 1,
  "state": "running",
  "lastTool": "edit:SettingsPanel.swift",
  "startedAt": "2026-12-15T11:02:10Z",
  "lastEventAt": "2026-12-15T11:03:02Z",
  "endedAt": null,
  "errorSummary": null,
  "takeoverCommand": "codex resume --all --include-non-interactive 0199a001-bbbb-7000-8000-000000000001"
}
```

### Field Reference

Parsed by `SessionLogic.parseDelegationManifestJSON(_:)` into `DelegationManifestRecord` (`Sources/Core_Models.swift`, `Sources/Core_Sessions.swift`). Unknown fields are ignored safely for forward compatibility.

| Field | Type | Required | Default | Semantics |
|---|---|---|---|---|
| `schemaVersion` | `int` | Recommended | `1` | Must be a positive integer (`>= 1`). Invalid or `<= 0` values reject the manifest. |
| `jobId` | `string` | **Yes** | — | Unique delegation job ID. Must pass `AGYLocator.isSafeConversationId`; takeover commands additionally require `SessionLogic.isSafeShellToken`. |
| `harness` | `string \| null` | Optional | `null` | Orchestrator identifier (trimmed, lowercased, validated as a safe shell token). Used strictly against the takeover allowlist in §4. |
| `parentConversationId` | `string \| null` | Optional | `null` | Immediate parent session ID (e.g., Antigravity `ANTIGRAVITY_CONVERSATION_ID`). Primary Radar & Replay link key. |
| `rootConversationId` | `string \| null` | Optional | `null` | Root/coordinator session ID (e.g., `ANTIGRAVITY_ROOT_CONVERSATION_ID`). Fallback link key when an intermediate Swarm worker is offline. |
| `parentAppDataDir` | `string \| null` | Optional | `null` | Parent runtime data directory hint. |
| `parentSource` | `string` | Optional | `"antigravity"` | Parent harness source: `"antigravity"`, `"codex"`, or `"claude_code"`. |
| `childSource` | `string` | Optional | `"codex"` | Child harness source: `"codex"`, `"claude_code"`, or `"antigravity"`. |
| `childThreadId` | `string \| null` | Optional | `null` | Child harness thread/session ID. Primary key for live session binding, takeover resume, and Cross-Harness Replay. |
| `childPid` | `int \| null` | Optional | `null` | Live child process PID (`> 0`). Used for liveness checks and constrained PID fallback when `childThreadId` is not yet known. |
| `supervisorPid` | `int \| null` | Optional | `null` | Live supervisor/orchestrator PID (`> 0`). Used for liveness checks alongside `childPid`. |
| `repoRoot` | `string \| null` | Optional | `null` | Canonical Git repository root path. |
| `workDir` | `string \| null` | Optional | `null` | Effective working directory (defaults to `repoRoot` via `effectiveWorkDir`). |
| `isWorktree` | `bool` | Optional | `false` | When `false`, symlink-equivalent in-place paths (`/private/tmp` ↔ `/tmp`, `/private/var` ↔ `/var`) unify onto the parent's Radar hub; when `true`, the isolated worktree gets its own linked hub. |
| `baseCommit` | `string \| null` | Optional | `null` | Base Git commit SHA captured when delegation started. |
| `title` | `string \| null` | Optional | `null` | Short task title (sanitized via `TranscriptParse.cleaned`). |
| `model` | `string \| null` | Optional | `null` | Delegated model slug (used as fallback model hint for live telemetry and Replay). |
| `effort` | `string \| null` | Optional | `null` | Reasoning effort tier hint (e.g., `"medium"`, `"high"`, `"ultra"`). |
| `mode` | `string \| null` | Optional | `null` | Execution mode hint (e.g., `"yolo"`, `"workspace"`, `"readonly"`). Concurrent read-only jobs on one checkout retain separate job IDs. |
| `round` | `int` | Optional | `1` | Multi-round delegation counter (clamped `>= 1`). Higher rounds supersede earlier snapshots of the same `jobId`. |
| `state` | `string` | Recommended | `"unknown"` | Lifecycle state (see §3). Case-insensitive on parse. |
| `lastTool` | `string \| null` | Optional | `null` | Structured live-activity hint (see §5). |
| `startedAt` | `ISO-8601 \| null` | Optional | `null` | Job start timestamp (RFC 3339 / ISO-8601 UTC). |
| `lastEventAt` | `ISO-8601 \| null` | Optional | `null` | Most recent child event heartbeat. Drives startup grace and `STALLED` detection. |
| `endedAt` | `ISO-8601 \| null` | Optional | `null` | Terminal completion/failure timestamp. |
| `errorSummary` | `string \| null` | Optional | `null` | Short fault summary (redacted before display). |
| `takeoverCommand` | `string \| null` | Optional | `null` | Optional canonical native resume hint (e.g., `codex resume --all --include-non-interactive <threadId>`). Never interpolated verbatim (see §4). |

### Optional backend and timing fields

The manifest stays at schema version 1. Older writers can omit all of these fields. Missing or null strings and dates have no value. Unknown phase names produce no badge.

| Field | Type | Live behavior |
|---|---|---|
| `backend` | string | `app-server` adds a drawer tag and enables the running Watch fallback. See §4 for stream selection by backend. |
| `phase` | string | Running badges map `thinking` → THINK, `executing_command` → CMD, `editing_files` → EDIT, `responding` → REPLY, `planning` → PLAN, `calling_mcp` → MCP, `searching_web` → WEB and `finalizing` → FINAL. |
| `activeTurnId` | string | Non-empty turn identity required for Copy Steer. A turn change invalidates old actions. |
| `controlSocketPath` | string | Metadata only. Keel never opens, connects to or writes to the socket. |
| `managedWorktree` | boolean | Defaults to false. Either worktree flag enables the WORKTREE tag. |
| `jobDir` | string | Informational only. The reader ignores all JSON paths, including any supplied `manifestDir`. |
| `timings` | object | Optional ISO-8601 dates named `spawnedAt`, `initializedAt`, `threadReadyAt`, `turnStartedAt`, `firstEventAt`, `turnCompletedAt` and `finalizedAt`. Startup duration spans spawn to turn start when both exist in order. |

### Optional `agy2codex` v2 contract

Writers keep **`schemaVersion: 1`**. The separate `resultSchemaVersion: 2` identifies the v2 result payload. Keel must never infer v2 capabilities from the manifest schema version or from `backend == "app-server"`.

Set `hasV2HarnessContract` only when the normalized `harness == "agy2codex"` and at least one of these top-level keys **is present**, regardless of its value:

- `resultSchemaVersion`, `committedRounds`, `checkoutRealpath`
- `takeoverPending`, `takeover`, `quarantined`, `abandoned`, `handedBackAt`
- `handoffFromJobId`, `forkedFromJobId`, `steerReceipts`, `contextWindowFillPct`, `handoffRecommended`

Key presence establishes the contract independently of value validation. `committedRounds` and `steerReceipts` need no payload decoding for this check. All extensions below are optional. Trim identifiers. Empty protection identifiers are malformed (§2, Protection state). Missing flags default to false except where an unknown value is significant.

| Manifest field | Meaning in `DelegationManifestRecord` |
|---|---|
| `resultSchemaVersion` | Positive integer identifying the result format. Discard non-positive values. |
| `runId` | String identifying an execution, including a retry within one round. |
| `checkoutRealpath` | String used to derive `checkoutIdentity` for comparisons, falling back to `effectiveWorkDir` when parsing. |
| `stopPending`, `stopPendingRunId` | Boolean stop request and optional string identifying the run it targets. |
| `childSpawnPending` | Boolean indicating that child creation remains unresolved. |
| `takeoverPending`, `takeover` | Boolean transition flag and human lease object. Trim and lowercase `takeover.kind` to obtain `takeoverKind` (`manual` or `exec`). Retain `takeover.epoch` as an opaque string in `takeoverEpoch`. |
| `handedBackAt` | ISO-8601 timestamp of an explicit return to automation. `handedBackAtEpoch` exposes seconds since the Unix epoch. |
| `abandoned`, `quarantined`, `physicalStopProven` | Boolean abandonment and quarantine flags. Optional boolean `physicalStopProven` remains unknown when absent. Abandonment may persist after quarantine clears. |
| `appServerUrl` | Use the `unix://` scheme only to classify a remote app-server turn (`isRemoteUnixAppServer`). A remote turn can have a supervisor and no child PID. |
| `remoteTurnConfirmedTerminal`, `remoteTurnSubmitUncertain` | Optional boolean confirmation (absent means unknown) and boolean submission uncertainty. |
| `contextWindowFillPct`, `lastInputFillPct`, `compactionCount`, `handoffRecommended` | `DelegationContextTelemetry` accepts finite, non-negative percentages, a non-negative integer count and a boolean recommendation. Preserve zero. Discard invalid metrics without substituting zero or estimating tokens. |
| `handoffFromJobId`, `forkedFromJobId` | `DelegationLineage` records `handoff` or `fork`, the trimmed `sourceJobId` and, when supplied, a positive `sourceRound` and non-empty `sourceThreadId` and `sourceTurnId`. This annotation never changes parent binding or grants access to another job. |

Omit context telemetry while `starting` because a resumed job can retain the previous round's compaction count. Otherwise show it only when at least one metric is valid or `handoffRecommended` is true.

All JSON paths and endpoints, including `checkoutRealpath`, `jobDir`, `resultPath`, `controlSocketPath` and `appServerUrl`, are metadata only. Keel never performs file I/O on these paths or connects to a socket. Only the configured directory and validated names determine what Keel reads.

### Protection state

Live and Replay share `DelegationManifestRecord.derivedProtectionState(supervisorAlive:)`. A terminal lifecycle state alone cannot prove the worker stopped. Keep a record with malformed protection fields visible and set `hasMalformedProtectionFields` (for example, for `"quarantined": "yes"`). Fail closed on mutating commands. Never coerce a malformed value into a safe boolean.

Missing or null protection values are unspecified. Non-null `runId` and `stopPendingRunId` must be non-empty strings after trimming. A non-null `takeover` must be an object with at least one valid `kind` or `epoch`. Empty objects, objects containing only unrelated fields and invalid non-null values set `hasMalformedProtectionFields`.

Apply the first matching rule in this order. Unknown supervisor liveness (`nil`) does not count as a confirmed exit.

1. **`quarantined`** if `quarantined` is true, or if `abandoned` is true and `physicalStopProven != true`, even when a previous run left a `handedBackAt` timestamp.
2. **`takeoverPending`** if `takeoverPending` is true.
3. **`stopUnconfirmed`** if any of the following holds:
   - `stopPending` is true, unless both run IDs are valid and distinct.
   - `childSpawnPending && (state.isTerminal || supervisorAlive == false)`.
   - `isRemoteUnixAppServer && (state.isTerminal || supervisorAlive == false) && (remoteTurnConfirmedTerminal == false || remoteTurnSubmitUncertain)`.
4. **`humanHeld(kind:epoch:)`** if the state is `human_takeover`, `takeoverKind` is known or `takeoverEpoch` is present. Retain both optional lease values.
5. **`malformed`** if `hasMalformedProtectionFields` is true.
6. **`handedBack`** only for `cancelled` with a valid `handedBackAt`. A retained timestamp cannot label a resumed or completed run as handed back.
7. **`normal`** otherwise.

A healthy running `unix://` turn normally reports `remoteTurnConfirmedTerminal == false`. With a live or unknown supervisor and no other protection signal, it remains `normal`. If the supervisor exits, report the remote stop as unconfirmed.

Only `normal` and `handedBack` have `isActionRestricted == false`. All other states block mutating commands (§4) and suppress the 30 s teardown fold (`suppressesDrainingFold`). In particular, never silently fold a `cancelled` job marked `stopUnconfirmed` or `quarantined`. Show protection on verified parent details or Replay without creating a busy child or firing extra alerts.

---

## 3. Lifecycle States

`DelegationState` (`Sources/Core_Models.swift`) defines 8 canonical states (unrecognized strings decode safely as `unknown`):

| State | Category | Meaning & Keel Behavior |
|---|---|---|
| `starting` | Active | Job spawned; child thread or PID may not yet be visible. Treated as live active while `childPid`/`supervisorPid` is alive OR within a **10 s startup grace window** from `lastEventAt ?? startedAt` when PIDs are not yet recorded. |
| `running` | Active | Treated as live while `childPid` or `supervisorPid` is present in the OS process table. If neither PID is alive, flag an unexpected local exit within the 120 s attention window. For a remote turn with an unconfirmed stop, report the supervisor exit and uncertainty about the remote worker. |
| `done` | Terminal | Child reported completion. When protection permits, draining child processes remain folded and acoustically suppressed for up to **30 s** after `endedAt ?? lastEventAt`. |
| `need_parent_input` | Terminal (Actionable) | Child paused/exited requesting parent or human input. Surfaces `INPUT` (`waiting` urgency) on the parent row during the **120 s** attention window without adding a phantom exited child node; emits at most one acoustic ping and Notch alert per `jobId:round`, clearing automatically on Round `N+1` or terminal resolution. |
| `blocked` | Terminal (Fault) | Child cannot proceed due to an external blocker. Bubbles `ERR` urgency to the parent within the **120 s** attention window. |
| `failed` | Terminal (Fault) | Child terminated with an error. Bubbles `ERR` urgency to the parent within the **120 s** attention window (suppressed if a non-busy parent has already updated > 30 s after the fault). |
| `human_takeover` | Terminal (Unfolded) | Human explicitly took over the child session. Keel does **not** fold the resumed interactive session under the parent so the human can monitor it independently. |
| `cancelled` | Terminal | Cancellation, abandonment or handback. Apply §2 protection rules before folding draining teardown. |

When multiple manifests share a `jobId`, `SessionLogic.latestDelegations(_:)` deterministically picks the highest `(round, timestamp, statePrecedence)` version before liveness checks.

---

## 4. Security Model: `harness` Allowlist & Takeover Command Resolution

Keel can copy a normalized command to the clipboard. It never executes the command or inserts it into a terminal. Before copying, focusing a parent or child, or jumping to Replay, `SessionStore` must recheck source authorization, `sourceAuthEpoch` and the immutable `DelegationActionFingerprint` against the latest `DelegationResolution`. Reject a stale action with `taskUpdated`.

The fingerprint covers `key`, `parentSessionKey`, `rootSessionKey`, `childSessionKey`, `verifiedThreadId`, `manifestThreadId`, `state`, `kind`, `liveStatus`, `urgency`, `backend`, `activeTurnId`, `harness`, `actionCapability`, `handoffOnlyCommand` and `expectedCommand`. Include **`runId`, `mode`, `checkoutIdentity`, `protectionState` and `takeoverEpoch`** so changes within one round invalidate old actions. Keep `DelegationKey` stable and exclude frequent telemetry updates such as `contextWindowFillPct`.

When `protectionState.isActionRestricted` is true, `blocksMutatingCommands` disables **Takeover** (including Manual Takeover), **Resume** and **Steer**. Preserve authorized read-only viewing, Jump Parent and Replay. Unrestricted protection still requires a valid lifecycle state, identity and command.

1. **Strict Shell-Token, Identity-Type & Harness JobId Validation (`SessionLogic.isSafeShellToken` / `isSafeAgy2CodexJobId`)**:
   - Generic token: ASCII-only, length `1...256`, no `..`, starts with `[A-Za-z0-9]` (blocks leading `-` CLI flag injection), remaining characters `[A-Za-z0-9._:-]`.
   - `agy2codex` / `delegate-codex` harness capability additionally requires `isSafeAgy2CodexJobId`: UTF-8 length `<= 128` bytes and **no `:`** separator.
   - Temporary synthetic IDs (`__agy_synth__\u{001F}*`, `codex-job-*`, `codex-proc-*`, `cc-proc-*`, `proc-*`) are NEVER accepted as verified resume threads.
   - Missing/`null` `childThreadId` is distinct from type-error or blank `childThreadId` (e.g. `42`, `true`, `""`, `"   "`): type-error or blank identity fields (`childThreadId`, `parentConversationId`, `rootConversationId`) are rejected at parse time and NEVER downgraded to `nil` for `takeoverCommand` extraction or PID fallback. Invalid non-empty `childThreadId` strings also return `nil` / `.none` without fallback.
   - Explicit unknown or blank (`""` / `"   "`) `parentSource` or `childSource` values (distinct from omitted/`null` defaults) are rejected at manifest parse time (`SessionLogic.parseManifestSource`) so unrecognized or malformed harnesses never default to Codex or receive `codex resume` commands. Same-round conflicting manifests claiming differing parents for the same `(childSource, jobId, round)` are also rejected.

2. **Strict `harness` Allowlist (`SessionLogic.supportedTakeoverHarnesses`)**:
   - Only explicitly allowlisted lock-aware harnesses may emit a `<harness> takeover <jobId>` prefix:
     ```swift
     public static let supportedTakeoverHarnesses: Set<String> = ["agy2codex", "delegate-codex"]
     ```
   - Any omitted, unknown, third-party, or malicious `harness` value (e.g., `null`, `"custom-third-party"`, `"sh"`, `"rm"`, `"agy2codex; id"`, `"../evil"`) is **never** interpolated into the command.

3. **Canonical Fallback & Never-Interpolate `takeoverCommand`**:
   - Raw `takeoverCommand` JSON values are NEVER copied verbatim to the clipboard.
   - Legacy resume resolution for a `.codex` child with no `childThreadId` may extract a validated trailing token from the exact grammar `codex resume [--all] [--include-non-interactive] <safeToken>` with zero shell metacharacters. For v2, only a validated manifest `childThreadId` can authorize `--exec` or standalone child replay. A legacy hint or PID match cannot supply this identity under any protection state.

4. **Command & Capability Resolution Matrix (`DelegationActionCapability`)**:

For `need_parent_input` with a live parent, use `.jumpParent`. The matrix covers eligible active or faulted Codex jobs after validation and protection checks. A missing thread differs from an invalid explicit identity. Invalid identities, unknown states and ineligible commands yield `.none`.

| Harness and contract | Thread evidence and state | Primary capability and clipboard command |
|---|---|---|
| `agy2codex` v2 (§2) | Verified `childThreadId` **in the manifest** | `.copyTakeover` → `agy2codex takeover <jobId> --exec` |
| `agy2codex` v2 | No manifest thread, `starting` | `.awaitingThread` even if a PID or legacy hint suggests a thread |
| `agy2codex` v2 | No manifest thread, `running` or fault | Manual Takeover → `agy2codex takeover <jobId>` |
| `agy2codex` v1 (no v2 contract keys) | Verified `tid` | `.copyTakeover` → `agy2codex takeover <jobId> && codex resume --all --include-non-interactive <tid>` |
| `delegate-codex` | Verified `tid` | `.copyTakeover` → `delegate-codex takeover <jobId> && codex resume --all --include-non-interactive <tid>` |
| `agy2codex` v1 or `delegate-codex` | No `tid`, `starting` | `.awaitingThread` with secondary `handoffOnlyCommand` in the drawer |
| `agy2codex` v1 or `delegate-codex` | No `tid`, `running` or fault | Manual Takeover → `<harness> takeover <jobId>` |
| Omitted, `null`, unknown or third-party | Verified `tid` | `.copyResume` → `codex resume --all --include-non-interactive <tid>` |
| Omitted, `null`, unknown or third-party | No `tid` | `.awaitingThread` while `starting`, otherwise `.none` |

For eligible non-Codex children, only an allowlisted harness can offer a standalone `<harness> takeover <jobId>`. Never construct a Codex resume for another source.

### Human leases and Manual Takeover

In `agy2codex` v2, takeover stops the worker and reserves the checkout under a human lease. **The repository lock stays held.** With `--exec`, the harness verifies the checkout, enters `workDir`, cleans the environment, records the `exec` lease and resumes Codex. Without `--exec`, **Manual Takeover** records a `manual` lease without launching Codex. That lease has no automatic expiry. Use this label for the internal `.copyHandoffOnly` action to distinguish it from `agy2codex handoff`, which creates a new job.

After either form of takeover, the operator must run `agy2codex handback <jobId>` to restore automated control. Exiting Codex alone is insufficient. Handback clears `takeover` and `takeoverPending`, writes `handedBackAt` and sets `state` to `cancelled`. Keel only explains this step.

### Live navigation and command copies

The row prioritizes Parent ↗ for `need_parent_input`. Otherwise Codex ↗ opens an authorized Codex child when its thread ID is valid and LaunchServices reports a handler. The panel refreshes this probe on open. Running app-server jobs fall back to Copy Watch, then the existing capability matrix applies. The drawer keeps navigation and clipboard actions separate.

- For running `agy2codex` jobs, Copy Watch builds `agy2codex watch <jobId>`. Copy Steer also requires unrestricted protection, `backend == "app-server"` and a non-empty `activeTurnId`. Disable Copy Steer when `phase == "finalizing"`. The command `agy2codex steer <jobId> --message ""` is a template. Fill in the message before running it because the CLI rejects an empty message. Both actions require a shell-safe job ID of at most 128 ASCII characters without a colon.
- The only deep link is `codex://threads/<threadId>`. Accept 8–128 ASCII letters, digits, dots, underscores or hyphens. Reject synthetic process/job IDs, `..`, whitespace, controls, slash, query, fragment and percent escapes. Recheck the enabled child source, authorization epoch and live fingerprint before opening a child. A stale click reports `taskUpdated`. Standalone Codex desktop sessions use the same validation and fall back to app activation if opening fails.
- Opening the thread leaves the running worker and repository lock untouched. Use Codex for observation while it runs. For lock-aware jobs, copy and run Takeover before editing or sending messages.

### Read-only stream preview

The live scanner records its own `AGYLocator` delegations directory. Only the expanded, visible Live drawer for an enabled child source polls once per second. Collapse, tab switch, panel hide, disappearance or authorization change ends the task. Static rendering performs no file reads. The store checks the authorization epoch before reading and again before delivering entries.

A utility queue opens the configured root with `O_NOFOLLOW_ANY` and pins `jobs/<safeJobId>` with directory-relative `openat` calls using `O_DIRECTORY | O_NOFOLLOW`. For a validated `round >= 1`, open fixed names relative to that directory with `O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC` and require `S_IFREG` via `fstat`. No JSON path participates.

| Backend | Candidate files in order |
|---|---|
| `exec` or unknown legacy backend | `round-<round>-events.jsonl` → `events.jsonl` |
| `app-server` | `stream.jsonl` → `round-<round>-events.jsonl` → `events.jsonl` |

Advance to the next candidate **only on `ENOENT`**. A symlink rejection (`ELOOP`), FIFO, other open or validation failure, or an existing empty file ends the search with no preview. Never fill an empty new round with older output.

Both `stream.jsonl` and `events.jsonl` accumulate events across rounds. They accept untagged lines only in round 1. For round 2 and later, both require an explicit matching round. The dedicated `round-<round>-events.jsonl` file is isolated by filename and accepts untagged `codex exec --json` output in every round. In every file, a present `round` must be a JSON integer equal to the requested round. Reject nulls, booleans, strings, floating-point values and mismatches.

Cache entries per drawer by source, job, round, `runId`, `fileKind` (`stream`, `roundEvents` or `cumulativeEvents`), device, inode, nanosecond mtime and size. Changing the run or selected file invalidates the preview.

On change it seeks to the last 24 KiB at most. Malformed fragments, unrelated metadata and explicitly different rounds are skipped. The latest five structured command, file, agent, reasoning, plan, steer or turn summaries appear in file order. Only adjacent text deltas for the same item are combined when structured entries are absent. The preview uses redacted command heads and basenames, omits steer message bodies and strips controls.

---

## 5. Live Activity Hints, Radar Linking, Folding & Urgency Bubbling

### Structured `lastTool` Prefixes

`SessionLogic.formatLiveActivityFromManifestTool(_:)` formats compact, privacy-scrubbed subtitles (stripping `/Users/...` path segments):

- `thinking` / `thinking:...` → `Thinking…`
- `planning` → `Planning`
- `cmd:<command>` → `Run <sanitized head>` (unwraps `sh/zsh/bash -lc "..."`)
- `edit:<path>` → `Edit <basename>`
- `read:<path>` → `Read <basename>`
- `mcp:<tool>` → `MCP <tool>`
- `search[:<query>]` → `Search [query]`
- `collab[:<op>]` → `Collab [op]`
- `error:<msg>` → `Err <msg>`

### Thread-First Binding, Source-Qualified Keys & Headless Visibility

- **Source-Qualified Identity, Graph Validation & Collision-Free Synthetics (`SessionKey` / `DelegationKey`)**: Live deduplication (`SessionLogic.dedupBySessionKey`), parent–child folding, metadata maps, waiting menu, jump targets, `DoneUnseenKeyedState`, and Radar node positions are keyed structurally by `(source, rawId)` rather than colon-joined strings. Before mutating any `SessionInfo` across both active and 30s draining edges, `reconcileDelegationsDetailed` rejects self-loops, duplicate parent ownership, mutual cycles (`A ↔ B`, keeping both native roots intact), and unsupported multi-hop chains (`A → B → C`). Synthetic delegation IDs use a collision-free `\u{001F}`-delimited namespace (`__agy_synth__\u{001F}<source>\u{001F}<jobId>`) checked against live keys. Parented children live in `itemByChildSessionKey` while authorized orphan roots live exclusively in `orphanBySessionKey` (routing to `.root(sessionKey)` on Live and Radar).
- **Safe Activity Redaction**: If safe command or file extraction fails (`cmd:export SECRET=val`, sensitive paths, URLs with query parameters), `formatLiveActivity` / `formatLiveActivityFromManifestTool` NEVER fall back to raw substrings — they emit generic safe labels (`Run command`, `Edit file`, `Read file`, `MCP tool`, `Search`, `Collab`, `Error`).
- **Order-Independent Thread-First Binding (`SessionLogic.delegationBindings`)**: manifests with `childThreadId` bind exclusively to the live session whose `SessionKey` matches `(childSource, childThreadId)`. PID fallback is forbidden when `childThreadId` is set.
- **Constrained PID Fallback**: when `childThreadId` is `nil`, a manifest binds only if `childPid` matches a **unique**, unreserved live session of `childSource` whose start timestamp is within `±30 s` of `startedAt`.
- **Headless Synthesis & Per-Source Orphan Authorization**: active jobs whose child has not yet opened a rollout file (or when external ledger discovery is disabled) still surface as manifest-backed `DelegationItem` entries under their live parent AGY session. Orphan delegated sessions (no live parent) are authorized per `childSource` (`authorizedOrphanSources`), use reconciled stall/fault status for filtering and Notch, and jump ONLY when `matchedLive` with a verified interactive TTY/GUI target. Exited `need_parent_input` items surface in `DelegationResolution.delegationsByParent` with `.jumpParent` without appending a phantom live `SessionInfo` node.

### 420pt-Safe Tree-Nested Delegation Rows, 04.1 Radar & Urgency Bubbling

- **Tree-Nested Projection (`LiveProjection`)**: Top-level session counts remain strictly rooted on non-folded parent/standalone sessions (`SessionLogic.topLevelSessions`), while `DelegationResolution.delegationsByParent` exposes each active delegation (including exited `need_parent_input`, excluding 30s draining teardown) as a compact tree-nested child row under its parent. Parent rows retain their **own** `OriginalParentState` (`liveActivity` / `waitReason`) without being overwritten by child summaries, while matched live children propagate real `liveStatus` / `waitingToolName` / `waitReason` uniformly across filter, badge, and drawer. All urgent children (`error > stalled > waiting`) are always visible; ordinary running children show up to 2 per parent by default plus a focusable `.more` expand row, stably ordered by `(urgency desc, startedAt asc, jobId asc)` and same-status roots stably ordered without `updatedAt` reshuffling.
- **04.1 Radar**: Linked live/fault child sessions remain plotted on the Radar by `SessionKey` with dashed parent–child connectors. `LiveProjection.radarNodeToVisibleRow` provides an O(1) hover map (visible child beacons highlight that exact child row; collapsed child beacons highlight their parent row; orphan roots map to `.root`; filtered-out or draining children are dimmed and non-interactive). Clicking a parented delegated child beacon reveals/expands/scrolls to that exact delegation row and opens its single inline detail drawer.
- **Stall Detection**: Active delegated processes with no heartbeat (`max(rolloutMtime, manifestLastEventAt)`) for **> 180 s** stay `.busy` and raise `isStalled = true` instead of appearing silently `.idle`. A running job in `finalizing` suppresses heartbeat stalls while the supervisor drains. Faults and waiting signals remain independent.
- **Urgency Bubbling & Per-Candidate Notch Priority**:
  - Child urgency (`DelegatedChildUrgency`, highest wins): `error > stalled > waiting > none`.
  - Top-level alert eligibility is strictly unified across `SessionInfo.needsAttention`, Waiting filter, Notch wing, and acoustic chimes: ordinary non-delegated `idle + hasError` roots show inline fault badges without firing waiting chimes or Notch wings, while faulted orphan delegation roots (`isFaultedDelegationRoot`) alert uniformly across all four surfaces.
  - Notch wing builds ALL active `NotchWingAlertCandidate`s per `(ownerSessionKey, reason, delegationKey?)` ordered `parentConfirm > childError/parentError > childStalled/parentStalled > parentInput > childInput > done`, filters dismissed alerts BEFORE ranking, immediately re-ranks remaining waiting candidates on `.dismissedExactPresentation` (so dismissing Child A under Parent P surfaces Child B immediately without waiting for a new scan), validates full `NotchWingPresentation` identity on dismiss, and re-verifies ownership & round before revealing a delegated row in Live.
- **Acoustic Suppression & Decoupled 120s Dedup**: Folded delegated children never emit independent `doneUnseen` completion chimes while their parent is active. `BoundedAcousticDelegationFilter.stabilizeWaitingIds(resolution:now:)` strictly decouples top-level direct parent waiting (`direct\u{1F}<source>\u{1F}<rawId>`) from 120 s bounded source-qualified delegation attention deduplicated strictly by `(childSource, jobId, round)` (`deleg\u{1F}<childSource>\u{1F}<jobId>\u{1F}<round>`). Thus transient dropouts, reparenting, and same-round urgency transitions (`waiting → stalled → error`) do NOT double-chime, while a new round (`R1 → R2`), a different job/source, or a parent's own direct confirmation within 120 s ALWAYS chimes.

---

## 6. Cross-Harness Combined Black Box Replay

When opening Black Box Replay for an Antigravity mission (`SessionReplayService` + `ReplayLogic.mergeDelegatedTracks`):

1. **Reversible Mission Encoding, Threadless Track Namespace & Parent Track Matching**: Mission IDs use a reversible bijection (`ReplayLogic.replaySessionKey` / `decodeReplayMissionKey`: `cdx:<raw>`, `cc:<raw>`, and `agy:<raw>` when an AGY raw ID starts with `cdx:`/`cc:`/`agy:`/`deleg-job:`, else bare AGY `<raw>`), applied uniformly across AGY roots, native AGY child tracks, `parentId`, and SQLite maps via `ReplayLogic.canonicalizeAGYTimelineInputs`. Threadless manifest jobs use a distinct track namespace (`deleg-job:<source>:<jobId>`) so threadless `jobId == x` NEVER merges with or inherits telemetry from a real thread `threadId == x` (`cdx:x`). Manifests with `parentSource == .antigravity` attach to the exact matching track via `parentConversationId` (including Swarm workers at depth 2) or fall back to the mission root via `rootConversationId`, keyed by `(childSource, jobId)`.
2. **Targeted Delegation Seek & Strict Standalone Open (`ReplayStoreMachine`)**: Opening Replay from a delegation row opens the AGY combined replay (root first, verified parent fallback), resolves the exact spawn beam matching `(childSource, jobId, round)` + destination track `source` + `hasVerifiableRoundDispatch == true` (`ReplayLogic.resolveDelegationFocus`), and seeks directly (`ReplayPlaybackEvent.seekToProgress`). For v1 cumulative snapshots at `round > 1` without a verifiable round-specific dispatch timestamp (`roundDispatchTimestamp == nil`), Keel reports `replayTargetUnavailable` rather than mis-seeking to R1. If the primary root is readable without the target round and fallback is unreadable, Keel restores the readable root timeline with `replayTargetUnavailable` (using `replayRootUnavailable` only when both root and parent are unreadable). Standalone child-only replay playability is checked asynchronously on a background queue (`checkStandaloneReplayPlayableAsync`, cached per `(sourceAuthEpoch, source, threadId)` with zero synchronous disk scan during drawer render, and re-verified asynchronously on click) and opens via `.openStrictMission` (preserving strict target across background/⌘R refreshes via `.refreshKeepingTarget` and across source disables via `.enabledSourcesChanged`, NEVER silently redirecting to unrelated `missions[0]`).
3. **Opt-In External Rollout Loading, Monotonic `sourceAuthEpoch` & Immediate Purge**: Detailed child rollout steps and nested sub-threads (`CodexThreadIndex`) are loaded only when the corresponding child source (e.g. `.codex`) is enabled in Keel; otherwise manifest-only synthetic spans (`isSyntheticManifestOnly = true`, `stepCount = 0`, `estimatedCostUSD = 0`) render explicitly without fabricating measured cost/step counts. Any source enable/disable toggle immediately advances `sourceAuthEpoch`, purges disabled external sessions, external-log child fields, metadata maps, `liveTPS`, and acoustic state synchronously via `SessionLogic.pruneForDisabledSources` (rebuilding allowed parented delegations purely from AGY manifests), and invalidates ALL in-flight scans and Replay loads (including AGY-rooted combined replays).
4. **TimeWarp Alignment & Deduplication**:
   - Child steps are projected directly onto the parent's `TimeWarp` coordinate system (extending compression strictly beyond `parentMaxRaw` so parent timestamps remain bit-identical).
   - Multiple jobs sharing the same `childThreadId` consolidate onto one track clipped to their job windows and deduplicated by `CodexResponseKey` so tokens and costs are never double-counted.
5. **Directional Beams & Combined Totals**:
   - Dispatch beam (`deleg-dispatch-<jobId>`, kind `.spawn`, tagged with `delegationJobId` + `delegationRound`): `AGY → CDX · R<n> [· <title>]`.
   - Terminal return beam (`deleg-return-<jobId>`, kind `.subagentMessage`): `CDX → AGY · <Done|Input Needed|Blocked|Failed|Takeover|Cancelled>`. Use §2 protection state to distinguish `Quarantined`, `Stop Unconfirmed` and `Handed Back` from ordinary cancellation.
   - Upgrades `.solo` missions to `.subagentTree` (preserving `.swarm` topology) and rolls up combined tokens, USD cost, retry loops, and duration.

---

## 7. Optional Reference Implementation

[`agy2codex`](https://github.com/kuen54/agy2codex) is an optional standalone open-source reference implementation for delegating tasks from Antigravity to OpenAI Codex CLI. It writes Delegation Manifest v1 files with `"harness": "agy2codex"`. Its v2 extensions describe checkout protection and human leases (§§2 and 4).

Keel has **zero runtime dependency** on `agy2codex` — any tool writing compliant JSON files to `~/.gemini/antigravity-cli/delegations/<jobId>.json` automatically receives full Radar, urgency bubbling, native `codex resume` takeover, and Combined Black Box Replay support.
