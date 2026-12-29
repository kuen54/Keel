# Keel Multi-Harness UX & Visual Architecture (`v3.4.0`)

This document records the shipped architectural and visual design decisions for **Keel v3.4.0** across Antigravity (`AGY`), OpenAI Codex (`agy2codex` `app-server` v2), and Claude Code.

---

## 1. Design Principles

1. **Craft & Theme Integrity**: Every glyph, swatch, focus indicator, and chart layer obeys the active Studio Theme preset (`Monolith`, `Google`, `Blueprint`, `Risograph`, `Amber`, `Racing`, `Volt` × Light / Dark / Notch). No macOS default focus rings bleed through custom chrome, no alien third hues break 2-ink palettes, and no redundant prefixes (`≈`) clutter narrow telemetry wings.
2. **Glanceable & Zero Redundant Chrome**: As a menu bar / notch instrument, core status must be readable in under one second — flat stacked multi-source quotas on Plan, one unified `26pt` source filter strip on Cost / Tokens, and one unified `28pt` range + source toolbar on Time.
3. **Tactile & Physical Honesty**: Hovering discrete daily data on smooth ridge plots snaps magnetically to exact daily data coordinates (`crosshair elevation === HUD readout === clicked drill-down day`), pairing silky transitions with crisp haptic detents.
4. **Strict Read-Only Security Boundary**: Keel never executes shell commands on behalf of the user, never injects keystrokes into terminal panes, and never writes to `agy2codex` control sockets.

---

## 2. Shipped Modules (`M1–M8` + Final Polish)

### M1 — Zero System Blue Focus Rings
- All custom macOS 14+ `.focusable(...)` controls (`TelemetryStaticSafeActionModifier` in `Views_Common.swift`, `PlanStaticSafeTapModifier` in `Views_InstrumentPlan.swift`, `LiveFocusableActionModifier` in `Views_Session.swift`) apply `.focusEffectDisabled(true)`.
- macOS 13 fallback (`LegacyKeyboardActionNSView`) uses `focusRingType = .none` and a no-op `drawFocusRingMask()`.
- Full keyboard navigation (`↑/↓/←/→/↵/Esc`), VoiceOver traits/actions, and `isStaticRender` purity remain intact.

### M2 — Pure-Vector Monochrome Brand Marks (`AgentSourceGlyph.swift`)
- `.antigravity` delegates to standalone `AGYLogo.cgPath` (keeping `AGYLogo.swift` dependency-free for `build.sh:63`).
- `.codex` renders a faithful 6-fold interlocking **OpenAI Blossom** geometry with consistent `.winding` / `.evenOdd` fill parity and crisp apertures at `11–14pt @2x`.
- `.claudeCode` renders a balanced radial spark glyph.
- Verified automatically across sizes and coordinate flips by `Tests/test_agent_source_style.py`.

### M3 — Flat Stacked Multi-Source Plan Tab (`Views_Plan.swift`, `Views_InstrumentPlan.swift`, `Core_QuotaState.swift`)
- Removed the master-detail overview switcher (`PlanSourceOverviewRows`) so all enabled sources stack directly in canonical order (`AGY`, `Codex`, `Claude Code`), separated by subtle tinted `28pt` source bands (with no redundant `05.x` numbering in multi-source mode and a single `FIG. 05` colophon at the bottom).
- Removed the meaningless `1.5pt` blue balance progress bar from `aiCreditsSection` across both Instrument and Classic modes, collapsing multi-source AI Credits into a clean `28pt` inline strip.
- **Real-world Codex `7D` Promotion**: Shared `PlanSummaryBuilder.partitionCodexInstrumentWindows` promotes observed main `"codex"` `5H` (`300m`) and `7D` (`10080m`, ±60s tolerance via `QuotaPaceLogic.isWeeklyWindowDuration`) windows:
  - Single main window (`7D`-only, matching current Codex Pro accounts): renders **one centered 270° `OrbitalQuotaDial`** on the `420pt` midline with zero filler columns.
  - Dual main windows (`5H` + `7D`): renders symmetric 50/50 dual 270° dials aligned to AGY's centerline.
  - Additional scoped windows render in a 2-column compact vernier strip below.
- Independent per-source `.loading` / `.failed` / `.noAccount` / `.unobserved` strips with scoped Retry and finite multi-source `PlanFlatLayoutBucket` / `PanelHeightKey` memory (synced in `docs/STATE_MACHINES.md`).

### M4 — Live Tab · `agy2codex` v2 and Codex deep links

- The canvas connects parents and children. Existing phase cues include `calling_mcp` → `MCP` and `searching_web` → `WEB`. Finalizing suppresses stalled detection and disables Steer. The list, Radar and Notch gain no protection or context badges.
- Live and Replay share the pinned-directory `AppFS` reader. It accepts only nonempty, top-level regular manifest files up to **512 KiB** inclusive, using `openat`, `O_NOFOLLOW` and `O_NONBLOCK`. A second `fstat` checks the device, inode, nanosecond modification time and size before parsing. Replay caches that exact identity for valid, oversized and malformed manifests.
- Manifest schema 1 remains valid. Explicit v2 contract fields and a verified manifest thread ID enable `agy2codex takeover <jobId> --exec`, which stops the worker, grants the human exclusive write custody and resumes Codex in the task directory. Manual Takeover stops the worker and takes the same custody without launching Codex. Both v2 leases require `agy2codex handback <jobId>` after use, including after exiting Codex. Keel only copies commands and never performs handback. Legacy commands retain their [manifest contract](DELEGATION_MANIFEST_SPEC.md).
- **Expanded drawers only** show protection and its explanation. Quarantined, Takeover Pending, Stop Unconfirmed, Human Held and Protection Unverified suppress Steer, Takeover, Manual Takeover and Resume. Handed Back is informational. Watch, parent focus, Codex viewing and Replay remain available when authorized. Snapshot fingerprints include the source authorization epoch, checked again after asynchronous replay probes.
- Classic, Instrument and Pila reserve drawer space for a single optional `READ-ONLY · CTX 78% · COMPACT 1×` line and a safe shortened handoff or fork origin. Startup hides carried telemetry. Handoff recommendations use help and accessibility text. Read-only jobs never promote takeover as the primary row action.
- **Stream preview** runs only while a Classic or Instrument drawer is visible. `DelegationTailReader` pins the trusted jobs directory, ignores manifest paths, and reads at most the final 24 KiB of a regular file without following symlinks. App-server tries `stream.jsonl` first. All backends then try `round-<N>-events.jsonl` and finally `events.jsonl`, falling back only on absence. Cumulative events after round one require an explicit matching round. File kind and run ID isolate the cache. The latest five summaries use fixed localized phrases for `steer.delivery` outcomes and failures, omitting message and error bodies. Copy Steer provides a template whose empty `--message ""` must be filled before use.
- **Codex ↗** opens a validated `codex://threads/<threadId>` with a registered handler. Pila and Instrument share the same tooltip policy. Running jobs show takeover guidance only when eligible, otherwise viewing only. Non-running jobs show ordinary open-thread help. See the [delegation manifest specification](DELEGATION_MANIFEST_SPEC.md).

### M5 — Theme-Native Multi-Harness Palette (`Theme.swift`, `bucketStyleRevision = 4`)
- Eliminated hardcoded alien cyan/purple colors across `externalBucketColor` and `replayHarnessAccent`.
- Dual-ink presets map Codex onto `accentSecondary` tonal steps + distinct patterns/lithologies and Claude onto neutral graphite steps; `Monolith` stays purely monochrome + cobalt/slate; `Google` stays inside the 4-color spectrum; single-source views (`CDX` / `CC`) promote their primary model to `theme.accent` via `AGYTheme.singleSourcePrimary`.

### M6 — Global TPS `≈` Cleanup
- Removed redundant `≈` prefixes across `NotchView.swift`, `Views_InstrumentSession.swift`, and `Views_Session.swift`, preserving estimation disclosures in hover tooltips (`liveTpsHelp`).

### M7 — Unified Single-Layer Source Switching & Single-Row `28pt` Time Toolbar
- Deleted the redundant below-Hero `UsageSourceSplitBar`.
- Cost & Tokens share a single fixed `26pt` `UsageSourceFilterStrip` with uniform selection rules (`surfaceRaised` plate + `1.5pt theme.accent` bottom rule on the selected cell only, zero overlapping ribbon) and conserved source share percentages + amber partial indicator.
- Time merges range tabs (`WEEK | MONTH | YEAR`, left primary underline) and compact source pills (`ALL / AGY / CDX / CC`, right subordinate capsule pills without a second underline) into a single `28pt` toolbar row verified across all 4 locales (`en`, `zh-Hans`, `zh-Hant`, `ja`).

### M8 — Physically Honest Magnetic Node-Snap Hover (`Core_Instruments.swift`, `Views_SignalPlot.swift`)
- `InstrumentMath.magneticSnapDayPosition` locks the reticle dead-center on precomputed daily anchors (`dayAnchorPoints`) within a `±34%` deadzone and glides smoothly via cubic smoothstep across day midpoints into the neighbor node, backed by `nodeDotsLayer`, `snapHaloLayer`, haptic detents, and zero warm-frame heap allocations.

### Storage & Concurrency Foundations
- **Archive Schema v7** (`Core_UsageArchive.swift`): Persisted optional `utcIntervals` & `extraTimeLayers` (DST spring-forward/fall-back & ±2-day date-line safe), non-cascading two-phase persistence with `dirtyPendingMonths` retry.
- **Native Scan Cache v4** (`scan-cache-v4.bin`): Exact `stem` + `memcmp` snapshot verification, `.abortIOError` WAL guard, and atomic `ExternalAuthGuard` revocation.
