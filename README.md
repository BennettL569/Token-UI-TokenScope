# TokenScope

> A local-first desktop app for macOS and Windows that tracks **token usage, estimated cost, trends and budgets** across local AI coding/chat tools. Both editions can optionally sync usage through your own WebDAV server.

<p>
  <img alt="version" src="https://img.shields.io/badge/version-1.1.27-7728ff">
  <img alt="platform" src="https://img.shields.io/badge/macOS-14%2B-blue">
  <img alt="swift" src="https://img.shields.io/badge/Swift-6-orange">
  <img alt="ui" src="https://img.shields.io/badge/UI-SwiftUI-72e7ff">
  <img alt="storage" src="https://img.shields.io/badge/storage-SQLite-lightgrey">
  <img alt="license" src="https://img.shields.io/badge/license-GPL--3.0-green">
</p>

---

## Table of contents

- [What it is](#what-it-is)
- [Features](#features)
- [Supported tools & data sources](#supported-tools--data-sources)
- [Install](#install)
- [Build from source](#build-from-source)
- [Development & test commands](#development--test-commands)
- [Architecture](#architecture)
- [Storage, dedup & incremental sync](#storage-dedup--incremental-sync)
- [Cost estimation & budgets](#cost-estimation--budgets)
- [Language (English / 中文)](#language-english--中文)
- [Token accuracy](#token-accuracy)
- [Performance](#performance)
- [Privacy & security](#privacy--security)
- [Project structure](#project-structure)
- [Version history](#version-history)
- [Known limitations / roadmap](#known-limitations--roadmap)
- [License](#license)

---

## What it is

**TokenScope** is for developers who use multiple AI agents / CLI tools and want one **unified, private** dashboard of token usage that is otherwise scattered across each tool's local logs and databases: today / week / month totals, estimated cost, trend charts, tool distribution, budget progress and recent activity.

It **only reads local files and local SQLite databases**, normalizes and aggregates everything on-device, and needs **no API key** to count usage. The UI is a native macOS app in Apple’s system colors, with Liquid Glass on macOS 26, light and dark appearance and quiet motion, and it also ships a menu-bar mini panel plus WidgetKit widget source.

> The interface is **bilingual (English / 中文)** and defaults to **English**; switch it live in **Settings**. Internally, some enum `rawValue`s are still Chinese because they are persisted as SQLite keys — those are mapped to localized labels for display and never shown raw (see the conventions note under [Architecture](#architecture)).

---

## Features

- **Bilingual UI (English / 中文)** — English by default; switch language live in Settings and the choice is persisted.
- **Native macOS design** — sidebar navigation, Apple system colors, light and dark appearance, Liquid Glass cards and controls on macOS 26 (frosted material on macOS 14–15), a Swift Charts trend with a hover readout, and figures that roll when they change. Motion follows *Reduce Motion* and the glass follows *Reduce Transparency*. **⌘R** refreshes every source.
- **Unified multi-tool tracking** — aggregates usage from Claude Code, Codex, Hermes, OpenClaw, OpenCode, Qoder, DeepSeek Harness, Antigravity, MiniMax Code, Kimi Code, Pi, Strix and more in one place. A tool with both a desktop app and a CLI counts as one tool.
- **Local-first** — reads local logs / SQLite only; data stays on your machine. No telemetry. The only upload is the optional WebDAV sync, to a server you choose.
- **WebDAV sync across Windows and macOS** — combine usage through your own WebDAV storage (Nutstore/坚果云, Nextcloud, a NAS …), manually or on a schedule. Each device publishes its own weekly files and can recover its published history after reinstalling.
- **Incremental sync** — per-file resume cursors mean only newly appended data is parsed by default; a full re-read is one click away and keeps history whose original logs are already gone.
- **SQLite persistence** — normalized records, pricing, budgets and cursors are stored in SQLite (WAL). Records are keyed independently of sources/accounts, so historical usage survives source/account removal.
- **Cost estimation** — per-million-token pricing; when a source already reports cost (Hermes, OpenClaw, OpenCode, MiniMax Code, Pi, Strix), the source-provided cost is preferred.
- **Budget radar** — daily / weekly / monthly token and cost budgets, with a "by tokens" or "by cost" progress mode and 80% / 100% tiered alerts.
- **Trends & distribution** — hour/day/month-bucketed trend chart, tool distribution and cache-hit rate.
- **Model statistics** — a **Models** screen (Overview group) with a donut of each model's share by tokens, cost or requests and a per-model breakdown. Hovering a slice shows its exact figures, its share, and the share of each tool that called that model; small models are folded into "Other", and each row of the breakdown expands into its tools. It follows the same range, tool and search filters as the dashboard.
- **Cache-creation & request counts** — cache *creation* (write) is tracked separately from cache *read*, and request counts are aggregated per range/tool — surfaced on the dashboard, the Usage detail table and the tool distribution.
- **Menu bar + widgets** — a `MenuBarExtra` mini panel (shows today's tokens or today's cost); WidgetKit widget source is included.
- **In-app updates** — check GitHub Releases and update in place from **Settings → Updates**, with a safe backup-and-rollback swap (an interrupted update never leaves you without an app). Checks run only when you click — no background network.
- **Export** — CSV / JSON export that **redacts** account / API-key identifiers by default.
- **Full backup & restore** — export every record plus pricing and budgets to one verified JSON file, and import it on any Mac to get all of it back. Importing only adds missing records and never changes existing ones. The database is also snapshotted automatically before every full re-read, clear, import or data migration, and those snapshots can be imported too.
- **Windows usage export** — a small standalone program ([tools/windows-exporter](tools/windows-exporter)) exports a Windows PC's Claude Code, Claude Desktop Cowork, Codex, OpenCode, Antigravity, MiniMax Code, Kimi Code, Pi and Strix usage into a backup file that the Mac app imports.

---

## Supported tools & data sources

Built-in adapters include (`AdapterRegistry.defaultAdapters()` has the full list):

| Tool | Data source | Type |
|---|---|---|
| **Claude Code** | `~/.claude/projects/**/*.jsonl` | JSONL, line-by-line |
| **Codex** | `~/.codex/sessions/**/*.jsonl`, `~/.codex/archived_sessions/*.jsonl`, and the `.jsonl.zst` Codex 0.173+ compresses cold sessions into | JSONL (`token_count` events), zstd-compressed or not |
| **Hermes** | `~/.hermes/state.db` | SQLite (`sessions` table, incl. `estimated_cost_usd`) |
| **OpenClaw** | `~/.openclaw/agents/*/sessions/*.jsonl` | JSONL (incl. `usage.cost.total`) |
| **OpenCode** | `~/.local/share/opencode/opencode.db` | SQLite (message rows, incl. cost fields) |
| **DeepSeek Harness** | `~/.dsh/sessions/*/*/session.vN.jsonl.zstd` (or `$DSH_HOME/sessions`) | zstd-compressed JSONL event logs (`assistant/message`, `assistant/attempt`, `compaction/summary`), decoded by a built-in zstd decoder |
| **Antigravity** (desktop app and `agy` CLI) | `~/.gemini/antigravity/conversations/*.db` (desktop), `~/.gemini/antigravity-cli/conversations/*.db` (CLI) | SQLite, one database per conversation; each model call is a protobuf row of `gen_metadata`, decoded by a built-in reader |
| **Qoder** (Qoder and Qoder CN) | `~/Library/Application Support/Qoder/SharedClientCache/cache/db/local.db` and the same path under `QoderCN` | SQLite (`chat_message` rows); the two editions are one tool |
| **MiniMax Code** (desktop app and `mcode` CLI) | `~/.minimax/v2/sqlite/runtime-state.sqlite` (shared by both; or `$MINIMAX_DATA_DIR`, plus any `~/.minimax-<name>`) | SQLite (`local_runtime_token_usage`, one row per assistant message; reasoning counts as output) |
| **Kimi Code** (`kimi` CLI and the Kimi desktop app) | `~/.kimi-code/sessions/**/wire.jsonl` (CLI, or `$KIMI_CODE_HOME`), `~/Library/Application Support/kimi-desktop/daimon-share/daimon/runtime/kimi-code/home/sessions/**/wire.jsonl` (desktop) | JSONL (`usage.record` lines, one per model request); a forked session's copied lines count once |
| **Pi** (the `pi` coding agent, pi.dev) | `~/.pi/agent/sessions/**/*.jsonl`, linked project folders included (or `$PI_CODING_AGENT_SESSION_DIR` / `$PI_CODING_AGENT_DIR/sessions` when TokenScope is started from a shell, or an absolute, `~` or `file://` `sessionDir` in the agent dir's `settings.json`; a project's own or relative `sessionDir` and `--session-dir` need a custom log path) | JSONL session trees (assistant replies, `usage` entries such as cache warming, compaction and branch summaries, tools' own model calls; incl. `usage.cost.total`); a forked or cloned session's copied entries count once |
| **Strix** (the AI penetration-testing agent, usestrix/strix) | `strix_runs/<run>/strix.log` in the folder each scan was started from: `~/strix_runs` and every `strix_runs` folder Spotlight has indexed (or a custom log path: one log, one run, or any folder above them) | Python scan log, one `llm_request` line per model request (Strix 1.7.0+; incl. LiteLLM's `cost`); a run folder copied elsewhere counts once |

> **Adding a tool** (Cursor / OpenAI / Gemini …): add a `ToolKind` case in `Models.swift`, implement an adapter, register it in `AdapterRegistry`, add default rows in `UsageStore.defaultPricing()` (mirrored in `tools/windows-exporter/pricing.go`), add the tool to `UsageStore.toolsSeededWhenFirstSeen` so upgrading users receive those rows, and give it a `ToolKind.displayColor` in `Theme.swift`. JSONL-based tools can reuse `LocalJSONLUsageAdapter` by passing a parser closure.

---

## Install

### Windows desktop

Download the Windows desktop ZIP for [x64](https://github.com/BennettL569/Token-UI-TokenScope/releases/download/v1.1.25/TokenScope-1.1.25-Windows-x64.zip) or [ARM64](https://github.com/BennettL569/Token-UI-TokenScope/releases/download/v1.1.25/TokenScope-1.1.25-Windows-arm64.zip). Close any older copy, extract the ZIP and open `TokenScope.exe`. The portable app uses Microsoft Edge WebView2 Runtime on Windows 10 or 11. The first launch scans local usage. Open **数据源 / Data sources** to inspect detected paths or add a custom location. The UI starts in Chinese and supports English under **设置与备份 / Settings & backup**.

The Windows scanner supports Claude Code, Claude Desktop Cowork, Codex, OpenCode, Antigravity, OpenClaw, ZCode, Hermes, Kimi Code and MiniMax Code. Pi is read by Windows exporter 1.0.6 and by Windows desktop builds after 1.1.25; Strix by Windows exporter 1.0.7 and by Windows desktop builds after 1.1.26, which look for its runs in `%USERPROFILE%\strix_runs` and in the folders up to two levels below the user folder. The dashboard combines desktop and CLI usage under one entry per tool. Kimi Code reads the shared `~/.kimi-code` sessions, legacy `~/.kimi` sessions, and the Kimi desktop app's embedded runtime. MiniMax Code reads session history and usage from the shared `~/.minimax` runtime, named profiles, and the configured CLI data directory. Both readers support custom locations in **Data sources**.

**用量总览 / Overview**, **模型统计 / Models** and **用量明细 / Usage records** share the same date range, tool and search filters. Search by model name, original ID, tool, account or key label. In **Models**, choose tokens, cost or requests. Hover over a slice to see the exact values and tool shares, or click it to keep those figures on screen. Expand a model in the table for each tool's usage. The chart groups models beyond the first five into **Other** when more than six have a positive value. The table keeps every model.

Usage records can be exported to CSV. Calendar budgets support token and USD limits. History and settings are stored in `%LOCALAPPDATA%\TokenScope\usage.sqlite`. Refresh skips unchanged JSONL files, rereads changed files and queries SQLite sources. Missing logs retain their history. When an upgrade gives a previously unpriced model a price, TokenScope saves a JSON snapshot in `%LOCALAPPDATA%\TokenScope\Backups` before updating eligible local fallback estimates. Custom prices and costs received through WebDAV are preserved.

For two-way sync, open **WebDAV 同步 / WebDAV sync** on Windows and use the same server, account and folder as on the Mac. Choose **Test & save**, then **Sync now**. Manual mode is the default. Automatic mode runs once at launch and then every 5, 10, 30 or 60 minutes, or every 3, 5, 12 or 24 hours, while the app is open. Windows protects the saved app password with current-user DPAPI. The first merge with another device and merges containing retractions create a recovery JSON in `%LOCALAPPDATA%\TokenScope\Backups` when the database contains usage. The five most recent sync snapshots are retained.

Use **Settings & backup** to exchange a version 1 JSON backup manually. An import adds missing records. Applying the backup's prices and budgets is optional. The menu-bar panel, widgets, in-app updates, and native scanning of Qoder and DeepSeek Harness are currently macOS features.

To build on Windows, install Go 1.26 or later and run from the repository root:

```powershell
.\packaging\build_windows.ps1
.\packaging\build_windows.ps1 -Architecture arm64
```

The executable and ZIP are written to `dist`. From `tools/windows-exporter`, run `go test ./...` for the shared parsers, `go test -tags desktop,production ./...` for the Windows desktop app and `node --test desktop/models.test.js` for the model share calculations.

### Option A — download a release (recommended for most users)

1. Grab the latest `TokenScope-<version>.dmg` or `TokenScope-<version>-macOS.zip` from [Releases](https://github.com/BennettL569/Token-UI-TokenScope/releases).
2. Open the `.dmg` and drag `TokenScope.app` into Applications (or unzip and drag it in).
3. **First launch (Gatekeeper)**: this build is **ad-hoc signed and not notarized by Apple**, so macOS blocks it the first time. Allow it one of two ways:
   - **No Terminal:** double-click it once and dismiss the warning, then open **System Settings → Privacy & Security**, scroll to the message about *TokenScope* and click **Open Anyway** → **Open**. _(On macOS 15+ the old right-click → Open shortcut no longer works — use this.)_
   - **Terminal:** remove the quarantine flag, then open it normally:

     ```bash
     xattr -dr com.apple.quarantine /Applications/TokenScope.app
     ```

> Requires **macOS 14+** on **Apple Silicon or Intel** — the release is a **universal binary**. The app is a **non-sandboxed** build so it can read local logs under `~/.claude`, `~/.codex`, etc. It is **not notarized** (no paid Apple Developer ID), which is why the first-launch step above is needed.

### Option B — build & install yourself

```bash
git clone https://github.com/BennettL569/Token-UI-TokenScope.git
cd Token-UI-TokenScope
packaging/build_app.sh          # → dist/TokenScope.app (universal arm64+x86_64, ad-hoc signed, non-sandboxed)
cp -R dist/TokenScope.app /Applications/
```

### Keeping it up to date

From **v1.1.6** the app updates itself — no need to re-download manually. Open **Settings → Updates**:

- **Check for Updates** asks GitHub for the latest [release](https://github.com/BennettL569/Token-UI-TokenScope/releases) (only when you click it; there is no background or automatic network access).
- **Update Now** — enabled only when a newer release exists — downloads that release's `…-macOS.zip`, replaces the app **in place**, and relaunches. The swap is staged with a backup-and-rollback, so a failed or interrupted update restores the previous version rather than leaving you with no app.
- For reliable in-place updates, keep TokenScope in **/Applications**. If it is running from a read-only or Gatekeeper-translocated location (e.g. launched straight from the DMG), the updater can't replace itself there and instead opens the Releases page so you can update manually.

> The first launch after an in-place update does not re-trigger Gatekeeper (the updater clears the quarantine flag on the new copy).

---

## Build from source

### Requirements

- macOS 14+
- Swift 6 (`swift-tools-version: 6.0`) — Xcode or Command Line Tools
- Links the system `sqlite3` (already configured in `Package.swift`)
- `hdiutil` to build a DMG, `codesign` to sign (both ship with macOS)

```bash
swift --version
```

### Build & run

```bash
swift build                                   # debug build of all products
swift run TokenScope                          # run the app (non-sandboxed; can read ~/.claude etc.)
swift build -c release --product TokenScope   # release build
```

### Package

```bash
packaging/build_app.sh    # → dist/TokenScope.app (universal arm64+x86_64 + .icns + ad-hoc signing; non-sandboxed/unnotarized)
packaging/build_dmg.sh    # → dist/TokenScope-<version>.dmg (universal; with an /Applications drag symlink)
```

> SwiftPM **cannot** build the WidgetKit extension. `TokenScope.xcodeproj` mirrors the same sources and is the **only** way to build `TokenScopeWidgetsExtension`. Note: the Xcode build enables App Sandbox (`files.user-selected.read-only` only), under which the home-directory log adapters cannot read — which is why `swift run` / `build_app.sh` produce **non-sandboxed** binaries.

---

## Development & test commands

There are **two parallel test suites** covering the same logic (update both when you change core logic):

```bash
# 1) Hand-rolled fast checker (no XCTest/Swift Testing runtime dependency)
swift run TokenScopeCoreTestsRunner
#    expected: TokenScopeCoreTestsRunner: 111 checks passed (count is derived, so it stays in sync)

# 2) Swift Testing suite
swift test
swift test --filter aggregationFiltersToday   # run a single test

# 3) Smoke test against real local data sources (runs twice to exercise incremental sync)
swift run TokenScopeSmoke
#    prints record counts and per-tool sync status for both passes
```

> No linter / formatter is configured.

---

## Architecture

Dependency direction, bottom-up:

```mermaid
flowchart TD
  App[TokenScopeApp · SwiftUI shell]
  Store[UsageStore · ObservableObject hub]
  Snapshot[DashboardSnapshot · precomputed]
  Registry[AdapterRegistry]
  Adapters[UsageAdapter implementations]
  Repo[(PersistentUsageRepository · SQLite)]
  Pricing[PricingEngine]
  Budget[BudgetEngine]
  Agg[AggregationEngine]
  Widget[WidgetSummaryStore · App Group]

  App --> Store
  Store --> Snapshot
  Store --> Registry --> Adapters
  Adapters --> Repo
  Store --> Repo
  Store --> Agg
  Store --> Pricing
  Store --> Budget
  Store --> Widget
```

### Modules

| Module | Role |
|---|---|
| `TokenScopeCore` (library, links `sqlite3`) | All logic, no SwiftUI: `Models/`, `Adapters/`, `Services/` (engines, import/export, keychain, config, widget summary), `Storage/`. Everything testable lives here. |
| `TokenScopeApp` (executable) | SwiftUI shell, depends on Core. Entry: `App.swift` + `AppDelegate.swift`. |
| `TokenScopeCoreTestsRunner` / `TokenScopeSmoke` (executables) | Verification / smoke harnesses. |
| `TokenScopeWidgets/` | WidgetKit source, compiled **only** by the Xcode `TokenScopeWidgetsExtension` target. |

### Runtime flow

`UsageStore` (`Storage/UsageStore.swift`) is the `ObservableObject` hub the whole UI binds to. It holds `records`, `pricing`, `budgets`, the active filters (time range / search / tool) and a precomputed `dashboardSnapshot`. Filter/range/budget changes trigger a snapshot rebuild via `didSet` — **the snapshot, not live filtering, is the dashboard's source of truth**.

`refreshAll(fullScan:)` is the sync entry point: for each enabled source it resolves an adapter from `AdapterRegistry` by `ToolKind`, calls `adapter.scan(...)`, upserts results into `PersistentUsageRepository` (SQLite), reloads `records`, rebuilds the snapshot, and writes a `WidgetSummary` to the App Group.

`rebuildAllData()` (the "full re-read") never empties the database. Claude Code deletes transcripts after 30 days, so for older usage the database is the only copy. The rebuild snapshots the database, re-reads every log and upserts, then deletes only records `RebuildPruning` proves stale: ones the current parser no longer produces from an append-only log that still exists, was read in full and hasn't shrunk.

### Adapter protocol

```swift
public protocol UsageAdapter: Sendable {
    var id: String { get }
    var tool: ToolKind { get }
    var displayName: String { get }
    var capabilities: AdapterCapabilities { get }
    func refresh(source: UsageSource,
                 pricing: [ModelPricing],
                 cursorStore: UsageCursorStore?,
                 fullScan: Bool) async throws -> [UsageRecord]
    // Defaults to `refresh`; append-only readers also report which files they read in full.
    func scan(source: UsageSource,
              pricing: [ModelPricing],
              cursorStore: UsageCursorStore?,
              fullScan: Bool) async throws -> AdapterScanResult
}
```

Two reusable adapter shapes: `LocalJSONLUsageAdapter` (a generic line-by-line JSONL reader taking a `parser` closure) and SQLite adapters (`HermesSQLiteUsageAdapter`, `OpenCodeSQLiteUsageAdapter`, opened read-only).

### Conventions & gotchas

- **Chinese enum `rawValue`s are persisted keys, not just labels.** For example `BudgetPeriod.daily = "每日"` is a SQLite primary key; `ToolKind` / `TimeRange` / `BudgetProgressMode` raw values appear in the DB and in CSV export. Changing a `rawValue` silently breaks stored data and dedup keys — migrate, don't rename casually.

---

## Storage, dedup & incremental sync

### Location

```text
~/Library/Application Support/TokenScope/usage.sqlite   # WAL mode
```

Tables: `usage_records`, `model_pricing`, `budget_rules`, `refresh_cursors`, plus `synced_files` and `retracted_records` for WebDAV sync. A legacy `usage-records.json` is auto-migrated once on first open.

Automatic safety snapshots live in `Backups/` next to the database (`usage-<date>-<reason>.sqlite`, newest 5 kept). One is written before every full re-read, clear, import and data migration, and an operation that deletes or rewrites records doesn't run without one.

### Dedup

`UsageRecord.dedupeKey` is the primary key of `usage_records`; upserts overwrite:

- with a request id: `source::request::<requestId>`
- otherwise: `source::fallback::sha256(timestamp|model|tokens|source|rawSource)`

Because the key is independent of source/account, **historical usage survives source or account removal**. `totalTokens = input + output + cache`, computed in the initializer.

Codex events carry no id, so their request id is `<session file name>#<timestamp>#<tokens>`. It uses the file *name*, not the path, because Codex moves archived sessions from `sessions/YYYY/MM/DD/` to `archived_sessions/`. The earlier path-based key counted every archived session twice; the database is re-keyed (and those duplicates removed) automatically on open. Codex 0.173+ also compresses a session once it goes cold (`rollout-….jsonl` → `rollout-….jsonl.zst`, same bytes); the name in the key drops the `.zst`, so compressed sessions keep their keys. A compressed log is read once: it resumes where its `.jsonl` predecessor's cursor stopped, and one whose session is already stored isn't reparsed — not even by a full rebuild — because Codex rewrote older logs when it moved them to its paginated format (their `turn_context` lines dropped, a forked session's events given one timestamp).

A forked Codex session (a fork, or a subagent) starts its log with a copy of its parent's turns, `token_count` events included, all stamped at the moment of the fork. That usage is already counted from the parent's own log, so it is skipped: Codex ids are UUIDv7s, which carry their creation time, and a copied turn keeps the parent's `turn_id`, older than the forked session's own id in the log's file name. Records already stored from such copies are removed once at launch, after a safety snapshot (the deletion reaches other Macs through sync), and a backup import leaves them out.

### WebDAV sync across devices

Configure the same account and folder on each device. On the Mac, sync runs on demand or automatically every 5 min – 24 h, plus once at launch. macOS stores the password in Keychain and Windows encrypts it with current-user DPAPI. Both clients use WebDAV Basic authentication and the same file format.

- Each device publishes one raw-DEFLATE-compressed usage file per UTC week since 1970. The name `usage_<device>_w<week>_r<revision>_<digest>_<bytes>.tokenscope` lets both clients detect revisions and incomplete uploads. Windows derives its device identifier from the Windows machine GUID and account SID. macOS uses the hardware UUID and home folder.
- Mirrored records follow their originating device's latest revision. If that device stops publishing a week, another device that still holds the records can preserve them. Locally collected records take precedence on their own device.
- A device recovers its published history before replacing a weekly file. Windows keeps a local copy of each pending upload until the server copy passes a read-back check. A remote retraction can remove only records mirrored from that device.
- Costs travel with usage records. Pricing tables and budget settings stay on each device.

### Incremental sync (cursors)

`refresh_cursors` stores a per-file resume point:

- **JSONL adapters** store the byte offset where reading stopped and seek past it next time → only newly appended lines are parsed. A last line that has no newline yet and gave no record is left after the cursor and read whole on the next pass, so a line caught mid-write isn't lost.
- **SQLite adapters** store a timestamp and query rows newer than `cursor − 24h` (the lookback absorbs late-written rows).
- `fullScan: true` clears/ignores cursors; the default refresh is incremental.

---

## Cost estimation & budgets

Cost is estimated with per-million-token pricing:

```text
cost = inputTokens  / 1_000_000 * inputPrice
     + outputTokens / 1_000_000 * outputPrice
     + cacheTokens  / 1_000_000 * cachePrice
```

Matching order is `(tool, model)` → `(model)` → a hardcoded fallback. **Source-provided cost is preferred when present** (Hermes `estimated_cost_usd`, OpenClaw and Pi `usage.cost.total`, OpenCode cost fields, MiniMax Code `cost_usd`, Strix's LiteLLM `cost`). Money is `Decimal` internally, bridged to `Double` only for SQLite / SwiftUI. You can add, update or delete model pricing on the **Pricing** screen (persisted to SQLite). Prices are USD per million tokens (input / output / cache read), and default rows cover current Claude, OpenAI, Gemini, Qwen, GLM, DeepSeek, MiniMax, MiMo, Kimi and xAI Grok models at their official list prices. A record's cost is fixed when it is read, except that records priced by the $3 / $15 / $0.30 fallback (their model had no price yet) are re-priced on the next launch once the model gets one; a safety snapshot is taken first. Editing an existing price only affects records read afterwards. When a default price is corrected in a later release, a row that still holds the old default gets the corrected one; a row you edited is left alone. Imported records that carry the fallback cost (from an exporter that had no price for the model) get this Mac's price on import. Records synced from another Mac keep that Mac's cost, so every Mac shows the same totals.

Budget progress has two modes (toggle in-app):

- **Tokens** — used total tokens / token budget
- **Cost** — estimated cost / cost budget

Alert levels: `< 0.8` normal · `< 1` warning · `≥ 1` exceeded.

---

## Language (English / 中文)

The whole interface is available in **English** (default) and **中文**. Switch it live under **Settings → Language**; the choice is saved to `UserDefaults` and applied immediately to every view (including the menu-bar panel). Time ranges, budget periods and progress modes have localized labels while their persisted SQLite keys stay unchanged.

---

## Token accuracy

Token counting is normalized to **disjoint `input` + `output` + `cache` buckets that sum to the total**, matching each tool's own accounting:

- **Claude Code** — `cache_creation_input_tokens` is the canonical cache-creation total; its `cache_creation.ephemeral_*` breakdown is no longer added on top (it previously double-counted cache, inflating totals).
- **Codex** — follows OpenAI accounting where `total = input + output`: `cached_input_tokens` is split out of `input` (instead of added on top) and `reasoning_output_tokens` is kept inside `output` (instead of added again). This removes a large over-count on big sessions.
- **OpenCode / Hermes (SQLite)** — WAL-mode databases are now opened robustly: a plain read-only open of a WAL database whose `-wal`/`-shm` sidecars are absent (the writing app isn't running) used to fail and **silently drop that tool's usage**; it now falls back to an immutable read.
- On first launch after upgrading, a one-time full rescan re-derives historical records with the corrected math (tracked by an internal parser version); afterwards, incremental sync is unaffected.

---

## Performance

The app does heavy work (parsing potentially **gigabytes** of local logs) without blocking the UI. Beyond the v1.0.1 dashboard work, v1.1.0 makes a full rescan dramatically cheaper:

- **Parsing** — JSONL parsers gate on a cheap substring before the full JSON decode (e.g. only Codex `token_count` lines are decoded), and the ISO-8601 date formatters are created once instead of per line. The gates compare bytes (`memmem`), and the line reader scans each byte once however long the line (Codex keeps screenshots inline, so single lines run to megabytes). Together these cut a multi-gigabyte rescan from minutes toward seconds of CPU.
- **Persistence** — batch upserts reuse one prepared statement inside a single transaction instead of re-compiling SQL and running an implicit transaction per row.
- **Dashboard snapshot** — the snapshot (base today/week/month/all aggregates, trend bucketing, and the filtered selection) is recomputed **off the main thread and coalesced**, so changing the range, custom dates, search or tool never blocks the UI — a filter change costs ~0 ms on the main thread instead of ~25–30 ms over a large record set. The base aggregates use one precomputed-bounds pass instead of several `Calendar`-membership passes, and the search field and custom date pickers are debounced to avoid spawning redundant background recomputes.
- **Off-main refresh/persistence** — log parsing, upsert, full-table reload and widget-summary aggregation run off the main thread, so launch/refresh and the one-time corrective rescan never freeze the UI.
- **Window configuration** — windows are configured once instead of on every AppKit `applicationDidUpdate` tick.

---

## Privacy & security

- Reads local files and local SQLite only — **no telemetry**. Nothing is uploaded unless you set up WebDAV sync, which sends usage records (token counts, costs, model names, account labels and log file paths — never conversation content) only to the server you enter. Use `https://`; plain `http://` is accepted only for servers on the local network.
- Counting usage **does not require an API key**.
- The UI shows only account / API identity labels or masked values; real keys go through macOS Keychain via `KeychainService`.
- Export **redacts** account / API-key identifiers by default.
- A **full backup** is meant for restoring, so it keeps everything, including local file paths and account identifiers. Keep it private.

---

## Project structure

```text
Token-UI-TokenScope/
├── Package.swift
├── Sources/
│   ├── TokenScopeApp/            # SwiftUI shell (App / AppDelegate / Views / Theme)
│   ├── TokenScopeCore/           # logic core
│   │   ├── Adapters/             # UsageAdapter + per-tool adapters and parsers
│   │   ├── Models/               # Models.swift
│   │   ├── Services/             # Engines / ImportExport / Backup / UsageSync / WebDAVClient / CodexDedupeKey / CodexFork / Keychain / WidgetSummary / Config
│   │   └── Storage/              # UsageStore / PersistentUsageRepository / SafetyBackups / RebuildPruning
│   ├── TokenScopeCoreTestsRunner/
│   └── TokenScopeSmoke/
├── Tests/TokenScopeTests/        # Swift Testing suite
├── TokenScopeWidgets/            # WidgetKit source (Xcode build only)
├── TokenScope.xcodeproj/         # mirrors the sources; only way to build the widget extension
├── Config/                       # entitlements / widget Info.plist
├── packaging/                    # build_app.sh / build_dmg.sh
├── tools/windows-exporter/       # Go: exports a Windows PC's usage as a backup file the app imports
├── docs/ARCHITECTURE.md
└── dist/                         # build output (git-ignored)
```

---

## Version history

| Version | Notes |
|---|---|
| **v1.1.27** | **Strix:** usage from Strix (usestrix/strix), the open-source AI penetration-testing agent, is counted now: every model request a scan makes, from the request log Strix 1.7.0+ writes to each run's `strix.log`, with LiteLLM's cost when the log has one (a local runtime such as Ollama stays at $0). Runs are found in `~/strix_runs` and in every `strix_runs` folder Spotlight has indexed, on every refresh. A run folder copied elsewhere counts once, and a line Strix is still writing is read on the next refresh. **Windows exporter 1.0.7** reads Strix runs too (`-strix`). |
| **v1.1.26** | **Pi:** usage from the `pi` coding agent (pi.dev) is counted now: replies, cache warming, extension subagents, compaction and branch summaries, and tools' own model calls, with Pi's own cost (a local runtime such as llama.cpp or Ollama stays at $0). A forked or cloned session's copied entries count once. Pi gets default prices (GitHub Copilot's dotted Claude ids, GLM-5.2, Grok 4.6 / 4.7, gpt-5.6-luna). **Incremental reads:** a log line still being written when TokenScope reads the file is read whole on the next pass instead of being lost, and lines appended during a read are no longer read twice. **Windows exporter 1.0.6** reads Pi sessions too, and a sessions folder that is a link or junction. |
| **v1.1.25** | **Windows desktop (x64 and ARM64)** adds the Models screen and pricing updates from v1.1.24. Filters carry across Overview, Models and Usage records. **Toolbar** on both platforms keeps the sync status separate from the refresh button so it stays in place. On macOS 26 the status appears outside the button's Liquid Glass capsule. Screen readers announce “Refreshing” while the button is busy. |
| **v1.1.24** | **Model statistics:** a new **Models** screen in the Overview group shows each model's share of tokens, cost or requests as a donut (the smaller models fold into "Other") and lists every model with its input, output, cache, requests and cost. Hovering a slice shows its exact figures, its share and each tool's share of that model, and each row of the list expands into its tools. It follows the same range, tool and search filters as the dashboard. **New prices:** default prices for models released since the last update (GPT-6.3 Astra, Claude Mythos, Qwen4 Max, GLM-5.4, MiniMax M4 Highspeed, MiMo V2.6 and more) and for model names the tools already logged without a price (dated Claude Opus 4 / 4.1 / 4.5 ids, dated DeepSeek ids). On first launch the rows your table lacks are added once, and records priced at the $3 / $15 / $0.30 fallback because their model had no price yet are re-priced, after a safety snapshot. **Corrected defaults:** gpt-5.5, gpt-5.4, gpt-5.4-mini and Z.ai's GLM-5.2 / GLM-5 default to their list prices; a row still at the old default is updated, a row you edited is left alone, and a default row you deleted stays deleted. **Windows exporter 1.0.5** carries the same default prices. |
| **v1.1.23** | **MiniMax Code and Kimi Code:** usage from MiniMax Code (the desktop app and the `mcode` CLI, which share `~/.minimax`) and Kimi Code (the `kimi` CLI and the Kimi desktop app) is counted now; a desktop app and its CLI count as one tool. Both get default prices. **Qoder CN merged into Qoder:** one tool reads both editions; this Mac's Qoder CN records are relabelled once at launch, after a safety snapshot, and keep their history. **Usage details show the time** of each record, and **model names are unified** for display, grouping and search (`moonshotai/kimi-k2.6` reads as `kimi-k2.6`, and the Kimi desktop app's aliases such as `k3d1-agent` and `k2d8-preview` read as `k3.1` and `k2.8-preview`; stored names don't change). **WebDAV auto-sync** can run every 3, 5, 12 or 24 hours. **New design:** Apple system colors, Liquid Glass cards, filter bar and buttons on macOS 26 (frosted material on macOS 14–15), a calm backdrop, figures that roll, a trend chart with a hover readout and ⌘R to refresh every source. Earlier builds ran in macOS 26's compatibility mode with the old design; this one gets the current design, Liquid Glass sidebar and toolbar included. **Windows exporter 1.0.4** reads MiniMax Code and Kimi Code too. |
| **Windows 1.1.23** | The x64 and ARM64 desktop builds combine desktop and CLI usage for each of Kimi Code and MiniMax Code, show model display names in history, and add 3, 5, 12 and 24 hour WebDAV sync intervals. |
| **v1.1.22** | **TokenScope for Windows:** the first Windows build of the app is attached to the release (`TokenScope-1.1.22-Windows-x64.zip` for most PCs, `-arm64.zip` for ARM PCs). **Codex compressed sessions:** Codex 0.173+ compresses sessions once they go cold (`.jsonl` → `.jsonl.zst`); these are now read too, each once, so usage stays complete and keys don't change. **Codex forks no longer counted twice:** a forked session or subagent starts its log with a copy of its parent's turns, which was counted again. Those copies are now skipped, and the ones already stored are removed once at launch, after a safety snapshot (the removal reaches your other Macs through sync; a backup import leaves them out too). **GPT-6.2 prices:** gpt-6.2-astra and gpt-6.2-sol get their list prices, and their records that carried the fallback cost are re-priced. **Faster reading:** very long log lines (Codex keeps screenshots inline) no longer slow a rescan down, e.g. a 274 MB log now parses in 0.5 s instead of 9 s. The Windows exporter (`TokenScopeExport-windows-1.0.3.zip`) gets the same Codex fixes and prices. |
| **Windows 1.1.22** | Matches the macOS Codex update. Reads the compressed `.jsonl.zst` sessions Codex 0.173+ creates, with keys unchanged by compression. A forked session or subagent's copies of its parent's turns are no longer counted twice. Adds the GPT-6.2 Astra and Sol default prices, and log reading is faster. |
| **Windows 1.1.21.5** | Matches the macOS v1.1.21 backup cost repair. New imports use the local pricing table for records charged at the generic fallback rates. A one-time repair updates existing local fallback-priced records for models still using default prices, with a recovery snapshot in `%LOCALAPPDATA%\TokenScope\Backups`. WebDAV records keep the originating device’s cost. |
| **Windows 1.1.21.4** | Redesigned the Windows app around the icon’s cyan and violet palette. The overview pairs total tokens with an interactive usage curve. Switch time ranges from the header and inspect values with the pointer or arrow keys. Page and chart transitions respect the system’s reduced-motion setting. |
| **Windows 1.1.21.3** | The overview highlights peak token usage and shows each tool’s token count and share in a ring chart. The Windows app now uses a jade and warm-neutral palette across navigation, usage records, budgets, sync and settings. |
| **v1.1.21** | **WebDAV sync between Macs:** the new **Sync** screen combines the usage statistics of several Macs through your own WebDAV storage (Jianguoyun, Nextcloud, a NAS, …), on demand or automatically every 5 to 60 minutes. Each Mac writes only its own files, one per week, so syncs running at the same time never overwrite each other. A missing file never deletes anything, and a cleared or reinstalled Mac gets its history back on its first sync. The password is kept in the Keychain, and plain `http://` is allowed only on the local network. Budgets aren't synced. Costs travel with the records, so every Mac shows the same totals. **Imported costs fixed:** records imported from an older Windows exporter that had no price for their model carried the $3 / $15 / $0.30 fallback cost. They are re-priced once with the default prices, after a safety snapshot; models whose price you edited are left alone. Later imports give such records this Mac's price. |
| **v1.1.20** | **Antigravity support:** usage from Google Antigravity is now tracked, from both the desktop app (`~/.gemini/antigravity`) and the `agy` CLI (`~/.gemini/antigravity-cli`). Each conversation is a SQLite database whose model calls are stored as protobuf, read by a built-in decoder. Every model call is counted once, including thinking tokens and cache reads, and a failed attempt with usage of its own is counted too. Desktop and CLI records are tagged `antigravity` / `antigravity-cli`, so the two can be told apart. Default prices cover Gemini 4 Neon, Carbon, Argon and Hydrogen, Gemini 3.8 Flash and the Claude models Antigravity offers, at their standard list prices. The Windows exporter (now `TokenScopeExport-windows-1.0.2.zip`) exports Antigravity usage as well. |
| **v1.1.19** | **DeepSeek Harness support:** usage from DeepSeek Harness sessions (`~/.dsh/sessions`, or `$DSH_HOME/sessions`) is now tracked. Its zstd-compressed session logs are read by a built-in decoder. Every billed request is counted once: final replies, failed or retried attempts, and context compaction. Forked sessions don't count their parent's history again, and older log generations kept after a migration are skipped. **Current prices:** default rows now cover current Claude, OpenAI, GLM, DeepSeek, MiMo and Kimi models at their official list prices (USD per million tokens). On upgrade, rows your table lacks are added once and your own prices are never overwritten. **Fairer history:** records that were priced at the $3 / $15 / $0.30 fallback because their model had no price yet are re-priced once that model gets one. A safety snapshot is taken first, and editing an existing price still only affects records read afterwards. The Windows exporter (now `TokenScopeExport-windows-1.0.1.zip`) carries the same default prices. |
| **v1.1.18** | **Windows usage export:** a new standalone program ([tools/windows-exporter](tools/windows-exporter), attached to the release as `TokenScopeExport-windows-1.0.0.zip`) exports a Windows PC's Claude Code, Claude Desktop Cowork, Codex and OpenCode usage into a backup file that the Mac app imports from Export / Import. It reads only, and every exported record matches what the Mac app derives from the same log. **Log reading fix:** a log line with invalid UTF-8 no longer stops the whole file from being read. Previously every record after that line was skipped, and a full re-read could then have pruned those records as stale. |
| **v1.1.17** | **Your history is kept:** a full re-read no longer empties the database first. Claude Code deletes transcripts after 30 days, so that used to permanently lose all older usage. It now keeps every record whose log is gone and prunes only provably stale leftovers, and the database is snapshotted automatically before every full re-read, clear, import and data migration (`Backups/`, newest 5 kept). **Full backup & restore:** Export / Import saves every record plus pricing and budgets to one verified JSON file that you can import on any Mac. Importing only adds missing records and never changes existing ones, and the automatic snapshots can be imported too. **Codex accuracy:** an archived Codex session (moved to `archived_sessions/`) was counted twice. Records are now keyed by the session file's name, and existing duplicates are merged automatically on first launch, so Codex totals drop by those duplicates. **Qoder fix:** Qoder usage read as zero whenever Qoder wasn't running, because its closed WAL database couldn't be opened read-only; it is now read correctly. |
| **v1.1.16** | **Auto-refresh:** a Settings toggle plus an interval picker (1h / 30m / 10m / 5m / 1m / 30s / 10s / 5s / real-time) runs an incremental sync on a timer, skipping a tick while one is still in flight. **Tool colors:** every tool now has its own color in the tool distribution (was only Claude Code / Codex / Hermes; the rest were white), with a color swatch per row. **Clearer empty state:** when a search / tool filter matches nothing, the tool distribution says so and offers a one-click **Clear filter** instead of the misleading "no data" message. **Hardening:** all refresh triggers (timer, manual buttons, clear, full rebuild) share one reentrancy gate so they can't interleave on the main actor. Also adds the remaining Core sources to the Xcode targets so the Xcode build path matches SwiftPM. |
| **v1.1.7** | Correctness, privacy & trust pass. **Privacy:** a redacted export no longer leaks the local file path / username (`rawSource` is gated behind the identifiers toggle). **Codex accuracy:** usage is taken only from each event's per-turn delta, never the session-cumulative total (prevents large over-counts), and file discovery keeps the **newest** sessions when a directory exceeds the cap (was non-deterministic). **Updater trust:** the downloaded build is verified (version match + valid code signature) before the in-place swap; Settings now shows release notes, last-checked time and an opt-in "check on launch". **Visibility:** sync failures now show a dashboard banner instead of silently lowering totals. Plus a single `VERSION` source of truth and a self-counting test runner. |
| **v1.1.6** | Add an **in-app updater** in Settings. **Check for Updates** queries GitHub Releases; **Update Now** downloads the new build and replaces the app in place (backup-and-rollback swap, so a failed swap never destroys the install) then relaunches. Update Now stays disabled until a check finds a newer release that can be installed in place — if the app is running from a read-only or Gatekeeper-translocated location it routes you to the releases page instead. Checks run only on click (no automatic/background network calls). |
| **v1.1.5** | Clarify the dashboard **Cache Creation** metric for tools that don't report cache-write tokens: when filtered to Codex (OpenAI accounting reports cache *reads* only, no cache writes), the card shows an info-icon hint explaining the structural 0 instead of it looking like a bug. UI only — no data, parser or pricing changes. |
| **v1.1.4** | Fix Codex usage being recorded under the model name `codex`: the real model (e.g. `gpt-5.5`, `gpt-5.4`, `gpt-5.4-mini`) is now read from each turn's `turn_context` event and carried onto the token-count records — including across incremental syncs, where the model is persisted alongside the resume cursor. Adds default pricing for the new Codex models (seeded for upgrading users without overwriting edited or deleted prices) and a one-time corrective rescan on first launch. |
| **v1.1.3** | New statistics: **cache creation** (write) tokens tracked separately from cache read, and **request counts** per range/tool — shown on the dashboard, the Usage detail table and the tool distribution. Adds an auto-migrated `cache_creation_tokens` column and a one-time backfill rescan on first launch. Also adds a **delete** action (with confirmation) to the Pricing screen so manually added prices can be removed. |
| **v1.1.2** | Ship a **universal binary** (arm64 + x86_64) so the release runs on both Apple Silicon and Intel Macs. Update the install docs for macOS 15+/26 Gatekeeper (System Settings → Open Anyway / `xattr`). No code changes. |
| **v1.1.1** | Fix dropped frames when changing the time range or custom dates: the dashboard snapshot is recomputed off the main thread (coalesced), so a filter change costs ~0 ms on the main thread instead of ~25–30 ms. Also debounce the date pickers and precompute custom-range bounds. |
| **v1.1.0** | Bilingual UI (English default + 中文, live switch). Token-accuracy fixes (Claude cache double-count; Codex cached/reasoning de-dup) with a one-time corrective rescan. Fix WAL-mode SQLite read-only open that silently dropped OpenCode/Hermes usage. Faster rescans (substring-gated parsing, cached date formatters, batched transactional upserts, single-pass base aggregates, debounced search). |
| **v1.0.1** | Performance: eliminate dashboard frame drops (snapshot caching + single-pass + precomputed bounds); configure windows once; move refresh/persistence off the main thread. |
| **v1.0.0** | Initial release: 5-tool adapters, SQLite persistence, cost estimation, budgets, export, menu bar, WidgetKit source. |

See the [commit history](https://github.com/BennettL569/Token-UI-TokenScope/commits/main) and [Releases](https://github.com/BennettL569/Token-UI-TokenScope/releases) for full details.

---

## Known limitations / roadmap

- The app is **ad-hoc signed and not notarized**; public distribution needs an Apple Developer ID certificate + `notarytool` notarization.
- The WidgetKit widget must be built in an Xcode Widget Extension target (with a matching App Group); SwiftPM does not build it.
- Data source / account configuration is not persisted yet (historical usage is).
- Planned: CSV import UI, SQLite-backed export history, local budget-threshold notifications, more adapters (Cursor / OpenAI / Gemini …), Developer ID signing & notarization.

---

## License

Licensed under the **GNU General Public License v3.0** (GPL-3.0). See [LICENSE](LICENSE) for the full text.
