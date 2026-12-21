# TokenScope usage exporter (Windows)

A small standalone program for computers that can't run TokenScope, such as a Windows PC. It reads
that machine's local usage logs for Claude Code, Claude Desktop's Cowork sessions, Codex,
OpenCode, Antigravity, MiniMax Code, Kimi Code, Pi and Strix, and writes one TokenScope full-backup file (`tokenscope-backup`, format 1). The Mac app
imports that file from **Export / Import → Import backup…**. An import only adds records the Mac
doesn't have yet, so the same machine can be exported and imported again at any time.

End-user instructions (Chinese) are in [README.txt](README.txt), which ships in the package.

## What it reads

| Tool | Default location on Windows |
|---|---|
| Claude Code (CLI, and Claude Desktop's Code tab) | `%USERPROFILE%\.claude\projects\**\*.jsonl`, or under `CLAUDE_CONFIG_DIR` if set |
| Claude Desktop Cowork | `local-agent-mode-sessions\**\.claude\projects\**\*.jsonl` under `%APPDATA%\Claude`, the Microsoft Store package's `LocalCache\Roaming\Claude`, and the `Claude-3p` variants. Each session's `audit.jsonl` repeats the same messages and is skipped. |
| Codex | `%USERPROFILE%\.codex\sessions\**\*.jsonl` and `archived_sessions\*.jsonl`, plus the `.jsonl.zst` files Codex 0.173+ compresses cold sessions into, or under `CODEX_HOME` if set |
| OpenCode | `%USERPROFILE%\.local\share\opencode\opencode.db`; `XDG_DATA_HOME`, `%APPDATA%` and `%LOCALAPPDATA%` are also checked |
| Antigravity (desktop app and `agy` CLI) | `%USERPROFILE%\.gemini\antigravity\conversations\*.db` and `%USERPROFILE%\.gemini\antigravity-cli\conversations\*.db`, plus any other `.gemini\*\conversations` folder. One SQLite database per conversation; each model call is a protobuf row of `gen_metadata`. |
| MiniMax Code (desktop app and `mcode` CLI) | `%USERPROFILE%\.minimax\v2\sqlite\runtime-state.sqlite` (both share it), or under `MINIMAX_DATA_DIR` if set, plus any `%USERPROFILE%\.minimax-<name>` data folder. Each assistant message with usage is a row of `local_runtime_token_usage`. |
| Kimi Code (`kimi` CLI and the Kimi desktop app) | `sessions\**\wire.jsonl` under the CLI's `%USERPROFILE%\.kimi-code` (or `KIMI_CODE_HOME`) and the desktop agent's `%APPDATA%\kimi-desktop\daimon-share\daimon\runtime\kimi-code\home`. Each model request is a `usage.record` line; a `kimi fork` copies its parent's lines, which are keyed by content and so count once. |
| Pi (the `pi` coding agent) | `%USERPROFILE%\.pi\agent\sessions\**\*.jsonl`, one log per session, plus the folders that `PI_CODING_AGENT_SESSION_DIR`, `PI_CODING_AGENT_DIR` (its `sessions`) and the `sessionDir` of Pi's `settings.json` name. Assistant replies, `usage` entries (cache warming, subagents), compaction and branch summaries, and tools' own model calls each count. `/fork` and `/clone` copy their parent's entries, which are keyed by content and so count once. |
| Strix (the AI penetration-testing agent) | `strix_runs\<run>\strix.log` in the folder each scan was started from: `%USERPROFILE%\strix_runs`, and the `strix_runs` folders of the folders up to two levels below `%USERPROFILE%` (hidden folders, links, `AppData` and `node_modules` are passed over). Give any other folder with `-strix`. Each model request is one `llm_request` line of the scan log (Strix 1.7.0+), keyed by its content, so a run folder copied elsewhere counts once; a line Strix is still writing is left for the next export. |

Claude Desktop's ordinary chats keep no token usage on the device, so there is nothing to export
for them. The program also runs on macOS and Linux, using those platforms' paths.

It never writes next to the logs it reads. A SQLite database with no `-wal` file belongs to a
closed app, so it is opened `immutable=1`, which takes no lock and creates no sidecar files. A
database with a `-wal` file is opened read-only, so rows a running app hasn't checkpointed yet are
still read.

## Keeping it in step with the Mac app

The parsers are ports of `LocalUsageParser` (Claude, Codex, OpenCode), `AntigravityUsageAdapter`,
`MiniMaxCodeUsageAdapter`, `KimiCodeUsage`, `PiUsage`, `StrixUsage`, `PricingEngine.estimate`, `Dedupe.makeKey`,
`CodexDedupeKey` and `CodexFork` (a forked Codex
session's copy of its parent's turns is skipped). A record exported here must equal what the Mac
app derives from the same log: same token buckets, model, request id and dedupe key, with the last line of a
streamed message winning. Otherwise an import would double count or disagree with the Mac.
**When one of those Swift functions changes, change its port here and its test.**

The tests' expected values were produced by TokenScopeCore itself, including the exact `Double`
timestamps Foundation parses and Swift's number formatting. The port was also checked against the
Swift adapters on a real Mac's logs: 24,508 records, with every field identical. The Antigravity
port was checked the same way against the Swift adapter, on the desktop app's and the CLI's
conversations. The Strix port was checked against `StrixUsageAdapter` on two real scans' logs: 1,673
records with identical keys, tokens, models, providers and timestamps, and costs equal to the last
bit or within 1e-15 (Swift computes them in `Decimal`).

Costs use the Mac's pricing table when a `pricing.json` sits next to the program. That file is
either an array of `UsageBackup.Pricing` rows or a whole TokenScope backup. Without it, TokenScope's
default prices are used. Records carry the account label `Windows · <computer name>`, with
` · Cowork` appended for Cowork sessions, and the Mac's search box matches that label.

## Build and test

```bash
go test ./...
./build.sh                    # dist/windows-exporter/TokenScopeExport-windows-<version>.zip
INCLUDE_PRICING=0 ./build.sh  # a generic package, without this Mac's pricing.json
```

The package holds x64 and ARM64 executables, README.txt and, by default, this Mac's pricing table.
Building needs Go 1.26. SQLite comes from `modernc.org/sqlite`, which is pure Go, so there is no
cgo and the Windows binaries cross-compile from macOS.
