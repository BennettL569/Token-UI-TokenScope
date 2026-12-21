package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"math"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/klauspost/compress/zstd"
)

// Expected values below were produced by TokenScopeCore itself (LocalUsageParser, Dedupe.makeKey,
// Swift's Double description), so these tests pin the port to the Swift behaviour.

func TestSwiftDoubleMatchesSwiftDescription(t *testing.T) {
	for _, c := range []struct {
		bits uint64
		want string
	}{
		{4745255765447540736, "1780738223.5"},
		{4745255765445443584, "1780738223.0"},
		{4745252458513244881, "1779949788.924"},
		{4532020583610935537, "1e-05"},
		{4547006384149180840, "9.999e-05"},
		{4547007122018943789, "0.0001"},
		{4533405181463712916, "1.23456e-05"},
		{4845873199050653696, "9007199254740992.0"},
		{4845873199050653697, "9.007199254740994e+15"},
		{4846369599423283200, "1e+16"},
		{4848869599423283200, "1.5e+16"},
		{13836183955189006336, "-2.5"},
	} {
		if got := swiftDouble(math.Float64frombits(c.bits)); got != c.want {
			t.Errorf("swiftDouble(%v) = %q, want %q", math.Float64frombits(c.bits), got, c.want)
		}
	}
}

func TestTimestampsMatchFoundation(t *testing.T) {
	ts, ok := parseDate("2026-05-11T19:59:41.206Z")
	if !ok || math.Float64bits(ts) != 4745246501730332443 {
		t.Fatalf("parseDate = %v (bits %d), want Foundation's bits 4745246501730332443", ts, math.Float64bits(ts))
	}
	if _, ok := parseDate("2026-05-11T19:59:41Z"); !ok {
		t.Error("timestamps without fractional seconds must parse")
	}
	if _, ok := parseDate("yesterday"); ok {
		t.Error("garbage must not parse")
	}
}

func TestFallbackDedupeKeysMatchSwift(t *testing.T) {
	if got := dedupeKey(toolCodex, nil, 1_700_000_000, "m", 1, 2, 3, "raw"); got != "CodeX::fallback::e79fb38d41a9cf5d3f21952c34cea3786d750c19898d07cca3f3269596153b7c" {
		t.Errorf("fallback key = %s", got)
	}
	if got := dedupeKey(toolClaudeCode, nil, 1_779_949_788.924, "claude", 5, 6, 7, "/a b/c.jsonl"); got != "ClaudeCode::fallback::bf2a90d4f7843c2692f141613693b3f3f2f48ca233b7119e8a6b43ba30474bca" {
		t.Errorf("fallback key with a fractional timestamp = %s", got)
	}
	if got := dedupeKey(toolClaudeCode, ptr(""), 1, "m", 1, 1, 1, "r"); got[:len("ClaudeCode::fallback::")] != "ClaudeCode::fallback::" {
		t.Errorf("an empty request id must fall back, got %s", got)
	}
}

func TestClaudeParserReadsUsageLine(t *testing.T) {
	line := `{"type":"assistant","uuid":"u1","timestamp":"2026-05-11T19:59:41.206Z","message":{"id":"m1","model":"claude-sonnet-4.5","usage":{"input_tokens":10,"output_tokens":20,"cache_creation_input_tokens":3,"cache_read_input_tokens":4}}}`
	r, ok := parseClaudeLine([]byte(line), "/tmp/claude.jsonl", "acct", nil)
	if !ok {
		t.Fatal("no record")
	}
	if r.Source != toolClaudeCode || r.InputTokens != 10 || r.OutputTokens != 20 || r.CacheTokens != 7 || r.CacheCreationTokens != 3 {
		t.Errorf("unexpected tokens: %+v", r)
	}
	if r.Model != "claude-sonnet-4.5" || r.DedupeKey != "ClaudeCode::request::m1" || r.APIKeyHash != "local-claude-code" || r.AccountID != "acct" {
		t.Errorf("unexpected identity: %+v", r)
	}
	if math.Abs(r.EstimatedCost-0.0003321) > 1e-12 {
		t.Errorf("cost at the $3/$15/$0.30 fallback = %v", r.EstimatedCost)
	}
}

func TestClaudeParserDoesNotDoubleCountCacheCreation(t *testing.T) {
	line := `{"type":"assistant","uuid":"u2","timestamp":"2026-05-11T19:59:41.206Z","message":{"id":"m2","model":"claude-sonnet-4.5","usage":{"input_tokens":2,"output_tokens":10,"cache_creation_input_tokens":2170,"cache_read_input_tokens":16218,"cache_creation":{"ephemeral_5m_input_tokens":2170,"ephemeral_1h_input_tokens":0}}}}`
	r, _ := parseClaudeLine([]byte(line), "/tmp/claude.jsonl", "acct", nil)
	if r.CacheTokens != 18388 || r.CacheCreationTokens != 2170 {
		t.Errorf("cache = %d, creation = %d; want 18388 and 2170", r.CacheTokens, r.CacheCreationTokens)
	}
	breakdownOnly := `{"type":"assistant","timestamp":"2026-05-11T19:59:41.206Z","message":{"id":"m3","usage":{"input_tokens":1,"cache_creation":{"ephemeral_5m_input_tokens":5,"ephemeral_1h_input_tokens":6}}}}`
	r, _ = parseClaudeLine([]byte(breakdownOnly), "/tmp/claude.jsonl", "acct", nil)
	if r.CacheCreationTokens != 11 || r.Model != "unknown" {
		t.Errorf("breakdown fallback: creation = %d, model = %q", r.CacheCreationTokens, r.Model)
	}
}

func TestCodexParserSplitsCachedInputAndKeysByFileName(t *testing.T) {
	line := `{"timestamp":"2026-04-18T15:41:12.238Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":17,"cached_input_tokens":7,"output_tokens":3,"reasoning_output_tokens":2,"total_tokens":20}}}}`
	r, ok := parseCodexLine([]byte(line), "/x/sessions/2026/04/18/rollout-A.jsonl", "acct", "", nil)
	if !ok {
		t.Fatal("no record")
	}
	if r.InputTokens != 10 || r.OutputTokens != 3 || r.CacheTokens != 7 || r.CacheCreationTokens != 0 || r.Model != "codex" {
		t.Errorf("unexpected record: %+v", r)
	}
	if *r.RequestID != "rollout-A.jsonl#1776526872.238#10#3#7" || r.DedupeKey != "CodeX::request::rollout-A.jsonl#1776526872.238#10#3#7" {
		t.Errorf("request id = %s, key = %s", *r.RequestID, r.DedupeKey)
	}
	if math.Float64bits(r.Timestamp) != 4745238101760097124 {
		t.Errorf("timestamp bits = %d", math.Float64bits(r.Timestamp))
	}
	archived, _ := parseCodexLine([]byte(line), `C:\Users\me\.codex\archived_sessions\rollout-A.jsonl`, "acct", "gpt-5.5", nil)
	if filepath.Separator == '\\' && archived.DedupeKey != r.DedupeKey {
		t.Errorf("an archived session must keep its key: %s vs %s", archived.DedupeKey, r.DedupeKey)
	}
	moved, _ := parseCodexLine([]byte(line), "/x/archived_sessions/rollout-A.jsonl", "acct", "gpt-5.5", nil)
	if moved.DedupeKey != r.DedupeKey || moved.Model != "gpt-5.5" {
		t.Errorf("moved session: key %s, model %s", moved.DedupeKey, moved.Model)
	}
	// Codex 0.173+ compresses a cold session into rollout-A.jsonl.zst; its events keep their keys.
	compressed, _ := parseCodexLine([]byte(line), "/x/sessions/2026/04/18/rollout-A.jsonl.zst", "acct", "", nil)
	if compressed.DedupeKey != r.DedupeKey || compressed.RawSource != "/x/sessions/2026/04/18/rollout-A.jsonl.zst" {
		t.Errorf("compressed session: key %s, raw source %s", compressed.DedupeKey, compressed.RawSource)
	}
	cumulativeOnly := `{"timestamp":"2026-06-13T16:45:40.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":9999,"output_tokens":8888,"total_tokens":18887}}}}`
	if _, ok := parseCodexLine([]byte(cumulativeOnly), "/tmp/c.jsonl", "acct", "", nil); ok {
		t.Error("a cumulative-only token_count must be skipped")
	}
	if m, ok := codexModel([]byte(`{"timestamp":"2026-06-13T16:45:32.000Z","type":"turn_context","payload":{"turn_id":"t1","model":"gpt-5.5"}}`)); !ok || m != "gpt-5.5" {
		t.Errorf("turn_context model = %q", m)
	}
}

func TestOpenCodeRows(t *testing.T) {
	r, ok := parseOpenCodeRow("row_1", 1_777_777_777_000, `{"id":"msg_1","providerID":"anthropic","modelID":"claude-sonnet-4","role":"assistant","usage":{"inputTokens":31,"outputTokens":41,"cacheReadTokens":5,"cacheWriteTokens":7,"cost":0.234}}`, "/tmp/opencode.db:message", "acct", nil)
	if !ok || r.InputTokens != 31 || r.OutputTokens != 41 || r.CacheTokens != 12 || r.CacheCreationTokens != 7 || r.EstimatedCost != 0.234 || r.APIKeyHash != "anthropic" || r.Model != "claude-sonnet-4" || r.DedupeKey != "OpenCode::request::msg_1" {
		t.Errorf("message row: %+v", r)
	}
	if r.Timestamp != 1_777_777_777 {
		t.Errorf("millisecond time_created should become seconds, got %v", r.Timestamp)
	}
	nested, _ := parseOpenCodeRow("row_nested", 1_778_759_081_253, `{"role":"assistant","modelID":"gpt-5.5","providerID":"xomodel-opencode-gpt","tokens":{"total":9807,"input":299,"output":292,"reasoning":11,"cache":{"write":13,"read":9216}},"time":{"created":1778759081253,"completed":1778759095240},"finish":"stop"}`, "/tmp/opencode.db:message", "acct", nil)
	if nested.InputTokens != 299 || nested.OutputTokens != 303 || nested.CacheTokens != 9229 || nested.DedupeKey != "OpenCode::request::row_nested" {
		t.Errorf("nested tokens shape: %+v", nested)
	}
	openAI, _ := parseOpenCodeRow("row_oa", 1_777_000_000, `{"role":"assistant","modelID":"gpt-5.1-codex","providerID":"openai","usage":{"input_tokens":120,"output_tokens":48,"cached_input_tokens":30,"reasoning_output_tokens":8}}`, "/tmp/opencode.db:message", "acct", nil)
	if openAI.InputTokens != 90 || openAI.OutputTokens != 56 || openAI.CacheTokens != 30 || openAI.CacheCreationTokens != 0 {
		t.Errorf("OpenAI cached subset: %+v", openAI)
	}
	if _, ok := parseOpenCodeRow("u", 1, `{"role":"user","time":{"created":1}}`, "/tmp/opencode.db:message", "acct", nil); ok {
		t.Error("a message without usage must be skipped")
	}
}

func TestPricing(t *testing.T) {
	prices := []Price{
		{"CodeX", "gpt-5.5", 5, 30, 0.5},
		{"Hermes", "shared", 1, 1, 1},
		{"CodeX", "shared", 2, 2, 2},
	}
	cost := func(source, model string) float64 {
		return estimateCost(prices, Record{Source: source, Model: model, InputTokens: 1_000_000, OutputTokens: 1_000_000, CacheTokens: 1_000_000})
	}
	if cost("CodeX", "gpt-5.5") != 35.5 {
		t.Error("exact tool + model row should be used")
	}
	if cost("OpenCode", "gpt-5.5") != 35.5 || cost("OpenCode", "shared") != 3 {
		t.Error("model-only match should take the first row for the model")
	}
	if cost("CodeX", "shared") != 6 {
		t.Error("exact match should beat an earlier model-only row")
	}
	if math.Abs(cost("CodeX", "unknown")-18.3) > 1e-9 {
		t.Error("unknown models fall back to $3 / $15 / $0.30")
	}

	dir := t.TempDir()
	backup := filepath.Join(dir, "backup.json")
	os.WriteFile(backup, []byte(`{"format":"tokenscope-backup","records":[],"pricing":[{"tool":"CodeX","model":"gpt-5.5","inputPerMillion":5,"outputPerMillion":30,"cachePerMillion":0.5}]}`), 0o644)
	if rows, err := loadPrices(backup); err != nil || len(rows) != 1 || rows[0].OutputPerMillion != 30 {
		t.Errorf("pricing from a TokenScope backup: %v %v", rows, err)
	}
	array := filepath.Join(dir, "pricing.json")
	os.WriteFile(array, []byte(`[{"tool":"ClaudeCode","model":"claude-opus-4-8","inputPerMillion":5,"outputPerMillion":25,"cachePerMillion":0.5}]`), 0o644)
	if rows, err := loadPrices(array); err != nil || len(rows) != 1 || rows[0].Model != "claude-opus-4-8" {
		t.Errorf("pricing array: %v %v", rows, err)
	}
	garbage := filepath.Join(dir, "garbage.json")
	os.WriteFile(garbage, []byte(`{"hello":1}`), 0o644)
	if _, err := loadPrices(garbage); err == nil {
		t.Error("a file without pricing rows must be rejected")
	}
}

func writeLines(t *testing.T, path string, lines ...string) {
	t.Helper()
	os.MkdirAll(filepath.Dir(path), 0o755)
	var data []byte
	for _, l := range lines {
		data = append(append(data, l...), '\n')
	}
	if err := os.WriteFile(path, data, 0o644); err != nil {
		t.Fatal(err)
	}
}

func TestCollectReadsCompressedCodexSessions(t *testing.T) {
	dir := t.TempDir()
	content := `{"timestamp":"2026-06-13T16:45:32.000Z","type":"turn_context","payload":{"model":"gpt-5.5"}}` + "\n" +
		`{"timestamp":"2026-06-13T16:45:40.000Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":17,"cached_input_tokens":7,"output_tokens":3}}}}` + "\n"
	encoder, err := zstd.NewWriter(nil)
	if err != nil {
		t.Fatal(err)
	}
	frame := encoder.EncodeAll([]byte(content), nil)
	write := func(path string, data []byte) {
		os.MkdirAll(filepath.Dir(path), 0o755)
		if err := os.WriteFile(path, data, 0o644); err != nil {
			t.Fatal(err)
		}
	}
	// The same session compressed in sessions/ and still plain in archived_sessions/: one record.
	write(filepath.Join(dir, "codex", "sessions", "2026", "06", "13", "rollout-C.jsonl.zst"), frame)
	write(filepath.Join(dir, "codex", "archived_sessions", "rollout-C.jsonl"), []byte(content))
	// A damaged file is reported, and the rest is still read.
	write(filepath.Join(dir, "codex", "archived_sessions", "rollout-D.jsonl.zst"), frame[:len(frame)/2])
	// Claude logs are never compressed; a .zst there is not a log.
	write(filepath.Join(dir, "claude", "projects", "p", "s.jsonl.zst"), frame)

	records, results := collect([]Location{
		{"Codex", kindCodex, filepath.Join(dir, "codex")},
		{"Claude Code", kindClaude, filepath.Join(dir, "claude", "projects")},
	}, options{account: "Windows · TEST", prices: defaultPrices})
	if len(records) != 1 {
		t.Fatalf("got %d records, want 1: %+v", len(records), records)
	}
	if r := records[0]; r.DedupeKey != "CodeX::request::rollout-C.jsonl#1781369140.0#10#3#7" || r.Model != "gpt-5.5" {
		t.Errorf("compressed session record: %+v", r)
	}
	if results[0].Files != 3 || results[0].Err == nil {
		t.Errorf("want 3 Codex files read and the damaged one reported: %+v", results[0])
	}
	if results[1].Files != 0 {
		t.Errorf("a .zst under Claude projects must not be read: %+v", results[1])
	}
}

// Mirrors `codexAdapterSkipsAForksCopyOfItsParent`: a forked session's log opens with a copy of its
// parent's turn (a turn id older than the session id in the file name), whose usage isn't counted.
func TestCollectSkipsAForksCopyOfItsParent(t *testing.T) {
	const (
		forkSession   = "019f3ed8-0000-7000-8000-000000000b01"
		parentSession = "019f3c00-0000-7000-8000-000000000a01"
		parentTurn    = "019f3c00-1000-7000-8000-000000000a02"
		ownTurn       = "019f3ed8-1000-7000-8000-000000000001"
	)
	if ms, ok := uuidV7Millis(forkSession); !ok || ms != 0x019f3ed80000 {
		t.Fatalf("uuidV7Millis(%s) = %x, %v", forkSession, ms, ok)
	}
	if _, ok := uuidV7Millis("9b2c3f4e-1a2b-4c3d-8e9f-0a1b2c3d4e5f"); ok {
		t.Error("a UUIDv4 has no time")
	}
	if isInheritedCodexTurn(parentTurn, "/tmp/codex.jsonl") {
		t.Error("without a session id in the name nothing is skipped")
	}
	name := "rollout-2026-07-08T07-09-31-" + forkSession + ".jsonl"
	content := strings.Join([]string{
		`{"timestamp":"2026-07-07T23:09:31.009Z","type":"session_meta","payload":{"id":"` + forkSession + `","forked_from_id":"` + parentSession + `"}}`,
		`{"timestamp":"2026-07-07T23:09:31.010Z","type":"turn_context","payload":{"turn_id":"` + parentTurn + `","model":"gpt-5.4"}}`,
		`{"timestamp":"2026-07-07T23:09:31.011Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":900,"cached_input_tokens":0,"output_tokens":9}}}}`,
		`{"timestamp":"2026-07-07T23:09:40.000Z","type":"turn_context","payload":{"turn_id":"` + ownTurn + `","model":"gpt-5.5"}}`,
		`{"timestamp":"2026-07-07T23:09:44.000Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":40,"cached_input_tokens":10,"output_tokens":4}}}}`,
	}, "\n") + "\n"
	dir := t.TempDir()
	path := filepath.Join(dir, "sessions", "2026", "07", "08", name)
	os.MkdirAll(filepath.Dir(path), 0o755)
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
	records, _ := collect([]Location{{"Codex", kindCodex, dir}}, options{account: "Windows · TEST", prices: defaultPrices})
	if len(records) != 1 {
		t.Fatalf("got %d records, want only the fork's own: %+v", len(records), records)
	}
	if r := records[0]; r.DedupeKey != "CodeX::request::"+name+"#1783465784.0#30#4#10" || r.Model != "gpt-5.5" {
		t.Errorf("fork's own record: %+v", r)
	}
}

func TestCollectMatchesMacSemantics(t *testing.T) {
	dir := t.TempDir()
	// Claude Code repeats a message as it streams; only the last line has the final output count.
	writeLines(t, filepath.Join(dir, "claude", "projects", "p", "s.jsonl"),
		`{"type":"assistant","timestamp":"2026-05-11T19:59:41.206Z","message":{"id":"m1","model":"claude-opus-4-8","usage":{"input_tokens":2,"output_tokens":3,"cache_read_input_tokens":100}}}`,
		`not json at all`,
		`{"type":"assistant","timestamp":"2026-05-11T19:59:45.000Z","message":{"id":"m1","model":"claude-opus-4-8","usage":{"input_tokens":2,"output_tokens":277,"cache_read_input_tokens":100}}}`)
	// Codex: the model comes from the turn's turn_context; a file without one falls back to "codex".
	writeLines(t, filepath.Join(dir, "codex", "sessions", "2026", "06", "13", "rollout-A.jsonl"),
		`{"timestamp":"2026-06-13T16:45:32.000Z","type":"turn_context","payload":{"model":"gpt-5.5"}}`,
		`{"timestamp":"2026-06-13T16:45:40.000Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":17,"cached_input_tokens":7,"output_tokens":3}}}}`)
	writeLines(t, filepath.Join(dir, "codex", "archived_sessions", "rollout-B.jsonl"),
		`{"timestamp":"2026-06-14T10:00:00.000Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":5,"output_tokens":1}}}}`)
	// Cowork: the transcript counts; audit.jsonl repeats the same messages and must be ignored.
	session := filepath.Join(dir, "cowork", "local-agent-mode-sessions", "org", "user", "local_1")
	cowork := `{"type":"assistant","timestamp":"2026-07-01T09:00:00.000Z","message":{"id":"cw1","model":"claude-opus-4-8","usage":{"input_tokens":1,"output_tokens":9}}}`
	writeLines(t, filepath.Join(session, ".claude", "projects", "-session", "t.jsonl"), cowork)
	writeLines(t, filepath.Join(session, "audit.jsonl"), cowork, `{"type":"assistant","message":{"id":"audit-only","usage":{"input_tokens":50}}}`)

	locations := []Location{
		{"Claude Code", kindClaude, filepath.Join(dir, "claude", "projects")},
		{"Cowork", kindCowork, filepath.Join(dir, "cowork", "local-agent-mode-sessions")},
		{"Codex", kindCodex, filepath.Join(dir, "codex")},
		{"Codex again", kindCodex, filepath.Join(dir, "codex")}, // the same files twice are read once
		{"Missing", kindClaude, filepath.Join(dir, "nope")},
	}
	records, results := collect(locations, options{account: "Windows · TEST", prices: defaultPrices})
	byKey := map[string]Record{}
	for _, r := range records {
		byKey[r.DedupeKey] = r
	}
	if len(records) != 4 {
		t.Fatalf("got %d records, want 4: %v", len(records), byKey)
	}
	if r := byKey["ClaudeCode::request::m1"]; r.OutputTokens != 277 {
		t.Errorf("the last line of a streamed message must win, got output %d", r.OutputTokens)
	}
	if r := byKey["CodeX::request::rollout-A.jsonl#1781369140.0#10#3#7"]; r.Model != "gpt-5.5" {
		t.Errorf("codex model not threaded from turn_context: %+v (keys %v)", r, keysOf(byKey))
	}
	for _, r := range records {
		if r.Source == toolCodex && r.RawSource == filepath.Join(dir, "codex", "archived_sessions", "rollout-B.jsonl") && r.Model != "codex" {
			t.Errorf("a file without turn_context should fall back to codex, got %q", r.Model)
		}
	}
	if r, ok := byKey["ClaudeCode::request::cw1"]; !ok || r.AccountID != "Windows · TEST · Cowork" {
		t.Errorf("cowork transcript record: %+v", r)
	}
	if _, ok := byKey["ClaudeCode::request::audit-only"]; ok {
		t.Error("audit.jsonl must not be read")
	}
	if results[3].Files != 0 || results[4].Found {
		t.Errorf("duplicate location should read nothing new, missing location should be not found: %+v %+v", results[3], results[4])
	}
	for i := 1; i < len(records); i++ {
		if records[i-1].Timestamp > records[i].Timestamp {
			t.Error("records should be sorted by time")
		}
	}
}

func mustTime(t *testing.T, s string) time.Time {
	t.Helper()
	v, err := time.Parse(time.RFC3339Nano, s)
	if err != nil {
		t.Fatal(err)
	}
	return v
}

func keysOf(m map[string]Record) []string {
	var keys []string
	for k := range m {
		keys = append(keys, k)
	}
	return keys
}

// openCodeFixture creates an OpenCode-shaped WAL database and returns it with the writer still open.
func openCodeFixture(t *testing.T) (string, *sql.DB) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "opencode.db")
	writer, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	writer.SetMaxOpenConns(1)
	for _, stmt := range []string{
		"PRAGMA journal_mode=WAL",
		"CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT NOT NULL, time_created INTEGER NOT NULL, time_updated INTEGER NOT NULL, data TEXT NOT NULL)",
		`INSERT INTO message VALUES ('row_1', 'ses_1', 1777777777000, 1777777777000, '{"id":"msg_1","providerID":"anthropic","modelID":"claude-sonnet-4","usage":{"inputTokens":31,"outputTokens":41}}')`,
	} {
		if _, err := writer.Exec(stmt); err != nil {
			t.Fatal(err)
		}
	}
	return path, writer
}

func readAll(t *testing.T, path string) []Record {
	t.Helper()
	var got []Record
	if err := readOpenCode(path, options{account: "a", prices: defaultPrices}, func(r Record) { got = append(got, r) }); err != nil {
		t.Fatal(err)
	}
	return got
}

func TestOpenCodeDatabaseOfAClosedApp(t *testing.T) {
	// The app closed: its SQLite checkpointed and removed the -wal/-shm files.
	path, writer := openCodeFixture(t)
	writer.Close()
	os.Remove(path + "-wal")
	os.Remove(path + "-shm")
	got := readAll(t, path)
	if len(got) != 1 || got[0].DedupeKey != "OpenCode::request::msg_1" || got[0].RawSource != path+":message" {
		t.Errorf("records from a closed WAL database: %+v", got)
	}
	for _, sidecar := range []string{"-wal", "-shm"} {
		if _, err := os.Stat(path + sidecar); err == nil {
			t.Errorf("reading must not create %s next to the app's database", sidecar)
		}
	}
}

func TestOpenCodeDatabaseOfARunningApp(t *testing.T) {
	// The app is running: a row written after the last checkpoint lives only in the -wal file,
	// which an immutable read would miss.
	path, writer := openCodeFixture(t)
	defer writer.Close()
	if _, err := writer.Exec("PRAGMA wal_autocheckpoint=0"); err != nil {
		t.Fatal(err)
	}
	if _, err := writer.Exec(`INSERT INTO message VALUES ('row_2', 'ses_1', 1777777778000, 1777777778000, '{"id":"msg_2","usage":{"inputTokens":5,"outputTokens":6}}')`); err != nil {
		t.Fatal(err)
	}
	if got := readAll(t, path); len(got) != 2 {
		t.Errorf("a running app's latest rows (still in the WAL) must be read, got %d records", len(got))
	}
}

func TestBackupFileFormat(t *testing.T) {
	r := newRecord(toolCodex, "Windows · TEST", "local-codex", "gpt-5.5", 1781369140.5, 10, 3, 7, 0, nil, `C:\x.jsonl`)
	path := filepath.Join(t.TempDir(), "export.json")
	if err := writeBackup(newBackup([]Record{r}, mustTime(t, "2026-10-06T14:00:00.123Z")), path); err != nil {
		t.Fatal(err)
	}
	data, _ := os.ReadFile(path)
	var raw map[string]any
	if err := json.Unmarshal(data, &raw); err != nil {
		t.Fatal(err)
	}
	if raw["format"] != "tokenscope-backup" || raw["formatVersion"] != 1.0 || raw["recordCount"] != 1.0 {
		t.Errorf("header: %v", raw)
	}
	// Foundation's .iso8601 date decoding rejects fractional seconds.
	if !regexp.MustCompile(`^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$`).MatchString(raw["exportedAt"].(string)) {
		t.Errorf("exportedAt %q must be whole-second ISO 8601", raw["exportedAt"])
	}
	// Swift decodes [Pricing] / [Budget]: they must be empty arrays, never null.
	if p, ok := raw["pricing"].([]any); !ok || len(p) != 0 {
		t.Errorf("pricing must be [], got %v", raw["pricing"])
	}
	if b, ok := raw["budgets"].([]any); !ok || len(b) != 0 {
		t.Errorf("budgets must be [], got %v", raw["budgets"])
	}
	rec := raw["records"].([]any)[0].(map[string]any)
	if v, present := rec["requestId"]; !present || v != nil {
		t.Errorf("a missing request id must be written as null, got %v", v)
	}
	if !regexp.MustCompile(`^[0-9A-F]{8}-[0-9A-F]{4}-5[0-9A-F]{3}-[89AB][0-9A-F]{3}-[0-9A-F]{12}$`).MatchString(rec["id"].(string)) {
		t.Errorf("id %q must be a UUID", rec["id"])
	}
	if rec["id"] != newRecord(toolCodex, "other label", "x", "gpt-5.5", 1781369140.5, 10, 3, 7, 0, nil, `C:\x.jsonl`).ID {
		t.Error("ids must be stable across exports")
	}
}

// MARK: - Antigravity
//
// The fixtures and expected values mirror the Antigravity tests of TokenScopeCore, so the port
// yields the records the Mac adapter derives from the same databases.

func pbVarintBytes(v uint64) []byte {
	var b []byte
	for {
		c := byte(v & 0x7f)
		v >>= 7
		if v != 0 {
			c |= 0x80
		}
		b = append(b, c)
		if v == 0 {
			return b
		}
	}
}

func pbIntField(number, value int) []byte {
	return append(pbVarintBytes(uint64(number<<3)), pbVarintBytes(uint64(value))...)
}

func pbBytesField(number int, payload []byte) []byte {
	b := append(pbVarintBytes(uint64(number<<3|2)), pbVarintBytes(uint64(len(payload)))...)
	return append(b, payload...)
}

func pbStringField(number int, s string) []byte { return pbBytesField(number, []byte(s)) }

func cat(parts ...[]byte) []byte {
	var b []byte
	for _, p := range parts {
		b = append(b, p...)
	}
	return b
}

func agyUsageFixture(messageID string, input, output, thinking, cacheRead int) []byte {
	b := cat(pbIntField(1, 1427), pbIntField(2, input), pbIntField(3, output))
	if cacheRead > 0 {
		b = cat(b, pbIntField(5, cacheRead))
	}
	b = cat(b, pbIntField(6, 24), pbStringField(7, messageID))
	if thinking > 0 {
		b = cat(b, pbIntField(9, thinking))
	}
	return cat(b, pbIntField(10, output-thinking), pbStringField(11, messageID))
}

type agyFixture struct {
	requestID, messageID               string
	input, output, thinking, cacheRead int
	steps                              []int
	extraAttempts                      map[string]int
	createdAt                          int
	noUsage                            bool
}

func agyGenerationFixture(f agyFixture) []byte {
	if f.steps == nil {
		f.steps = []int{1}
	}
	chat := cat(pbStringField(1, "You are Antigravity."), pbIntField(3, 1427))
	final := agyUsageFixture(f.messageID, f.input, f.output, f.thinking, f.cacheRead)
	if !f.noUsage {
		chat = cat(chat, pbBytesField(4, final))
	}
	if f.createdAt != 0 {
		chat = cat(chat, pbBytesField(9, pbBytesField(4, cat(pbIntField(1, f.createdAt), pbIntField(2, 500_000_000)))))
	}
	for id, input := range f.extraAttempts {
		chat = cat(chat, pbBytesField(17, cat(pbBytesField(2, agyUsageFixture(id, input, 0, 0, 0)), pbStringField(3, "RESOURCE_EXHAUSTED"), pbStringField(4, "trace"))))
	}
	if !f.noUsage {
		chat = cat(chat, pbBytesField(17, cat(pbBytesField(2, final), pbStringField(4, "trace"))))
	}
	chat = cat(chat, pbStringField(19, "gemini-4-carbon"))
	if f.requestID != "" {
		chat = cat(chat, pbBytesField(20, cat(pbStringField(1, "request_id"), pbStringField(2, f.requestID))))
	}
	chat = cat(chat, pbBytesField(20, cat(pbStringField(1, "model_enum"), pbStringField(2, "MODEL_PLACEHOLDER_M427"))), pbStringField(21, "Gemini 4 Carbon (High)"))
	var indices []byte
	for _, s := range f.steps {
		indices = append(indices, pbVarintBytes(uint64(s))...)
	}
	return cat(pbBytesField(2, indices), pbStringField(4, "exec-"+f.requestID), pbBytesField(1, chat))
}

func agyConversation(t *testing.T, path string, steps map[int]int, generations ...agyFixture) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	db, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	for _, stmt := range []string{
		"CREATE TABLE steps (idx integer, step_type integer NOT NULL DEFAULT 0, metadata blob, PRIMARY KEY (idx))",
		"CREATE TABLE gen_metadata (idx integer, data blob, size integer NOT NULL DEFAULT 0, PRIMARY KEY (idx))",
	} {
		if _, err := db.Exec(stmt); err != nil {
			t.Fatal(err)
		}
	}
	for idx, seconds := range steps {
		metadata := cat(pbBytesField(1, cat(pbIntField(1, seconds), pbIntField(2, 137_000_000))), pbIntField(3, 2))
		if _, err := db.Exec("INSERT INTO steps (idx, metadata) VALUES (?, ?)", idx, metadata); err != nil {
			t.Fatal(err)
		}
	}
	for idx, g := range generations {
		if _, err := db.Exec("INSERT INTO gen_metadata (idx, data) VALUES (?, ?)", idx, agyGenerationFixture(g)); err != nil {
			t.Fatal(err)
		}
	}
}

func TestAntigravityParser(t *testing.T) {
	blob := agyGenerationFixture(agyFixture{requestID: "traj-1-0", messageID: "resp-1", input: 10300, output: 38, thinking: 26, cacheRead: 2048, extraAttempts: map[string]int{"resp-0": 500}})
	g, ok := parseAgyGeneration(blob)
	if !ok || !g.hasUsage || g.usage != (agyUsage{input: 10300, output: 38, cacheRead: 2048, messageID: "resp-1"}) {
		t.Fatalf("usage = %+v (ok %v)", g.usage, ok)
	}
	if g.requestID != "traj-1-0" || g.responseModel != "gemini-4-carbon" || len(g.stepIndices) != 1 || g.stepIndices[0] != 1 || len(g.retryUsages) != 2 {
		t.Errorf("generation = %+v", g)
	}
	split := pbBytesField(1, pbBytesField(4, cat(pbIntField(2, 100), pbIntField(3, 12), pbIntField(9, 26), pbIntField(10, 12))))
	if g, _ := parseAgyGeneration(split); g.usage.output != 38 {
		t.Errorf("output must cover thinking and response, got %d", g.usage.output)
	}
	for _, bad := range [][]byte{blob[:len(blob)-1], {0x08}, {0x0B}} {
		if _, ok := parseAgyGeneration(bad); ok {
			t.Errorf("malformed blob %x accepted", bad)
		}
	}
	for _, c := range [][4]string{
		{"gemini-4-carbon", "", "Gemini 4 Carbon (High)", "gemini-4-carbon"},
		{"", "", "Gemini 4 Carbon (High)", "gemini-4-carbon"},
		{"", "models/gemini-3.8-flash", "", "gemini-3.8-flash"},
		{"claude-opus-5-5@20261001", "", "", "claude-opus-5-5"},
		{"", "", "Claude Sonnet 5.5 (Medium)", "claude-sonnet-5-5"},
		{"Gemini-4-Neon-XHigh", "", "", "gemini-4-neon"},
		{"", "", "", "antigravity"},
	} {
		if got := agyModelName(c[0], c[1], c[2]); got != c[3] {
			t.Errorf("agyModelName(%q, %q, %q) = %q, want %q", c[0], c[1], c[2], got, c[3])
		}
	}
}

func TestAntigravityDesktopAndCLI(t *testing.T) {
	gemini := filepath.Join(t.TempDir(), ".gemini")
	desktop := filepath.Join(gemini, "antigravity", "conversations", "desk-1.db")
	cli := filepath.Join(gemini, "antigravity-cli", "conversations", "cli-1.db")
	agyConversation(t, desktop, map[int]int{1: 1_795_000_435},
		agyFixture{requestID: "d-0", messageID: "rd-0", input: 14000, output: 40, thinking: 27},
		agyFixture{requestID: "d-1", messageID: "rd-1", input: 15000, output: 20, cacheRead: 13000, steps: []int{3}, extraAttempts: map[string]int{"rd-1a": 400}, createdAt: 1_795_000_500},
		agyFixture{requestID: "d-2", messageID: "rd-2", steps: []int{5}, noUsage: true}) // still running
	agyConversation(t, cli, nil, agyFixture{requestID: "c-0", messageID: "rc-0", input: 10300, output: 38, createdAt: 1_795_000_289})
	agyConversation(t, filepath.Join(gemini, "tmp", "other.db"), nil)

	locations := []Location{
		{"Antigravity", kindAntigravity, filepath.Join(gemini, "antigravity")},
		{"Antigravity", kindAntigravity, filepath.Join(gemini, "antigravity-cli")},
		{"Antigravity", kindAntigravity, gemini}, // finds the same two conversations: read once
	}
	records, results := collect(locations, options{account: "Windows · TEST", prices: defaultPrices})
	byKey := map[string]Record{}
	for _, r := range records {
		byKey[r.DedupeKey] = r
	}
	want := []string{"Antigravity::request::request:d-0", "Antigravity::request::request:d-1", "Antigravity::request::request:d-1:attempt:rd-1a", "Antigravity::request::request:c-0"}
	if len(records) != len(want) {
		t.Fatalf("got %d records, want %d: %v", len(records), len(want), keysOf(byKey))
	}
	for _, key := range want {
		if _, ok := byKey[key]; !ok {
			t.Errorf("missing %s (have %v)", key, keysOf(byKey))
		}
	}
	d0 := byKey["Antigravity::request::request:d-0"]
	if d0.APIKeyHash != "antigravity" || d0.AccountID != "Windows · TEST" || d0.Model != "gemini-4-carbon" || d0.InputTokens != 14000 || d0.OutputTokens != 40 || math.Abs(d0.EstimatedCost-0.0568) > 1e-12 {
		t.Errorf("desktop record = %+v", d0)
	}
	if math.Abs(d0.Timestamp-1_795_000_435.137) > 0.001 {
		t.Errorf("a call without a start time takes its step's: %v", d0.Timestamp)
	}
	if c0 := byKey["Antigravity::request::request:c-0"]; c0.APIKeyHash != "antigravity-cli" || c0.Timestamp != 1_795_000_289.5 {
		t.Errorf("CLI record = %+v", c0)
	}
	if d1 := byKey["Antigravity::request::request:d-1"]; d1.InputTokens != 15000 || d1.CacheTokens != 13000 || d1.CacheCreationTokens != 0 {
		t.Errorf("input is the uncached part; cache reads are added once: %+v", d1)
	}
	if a := byKey["Antigravity::request::request:d-1:attempt:rd-1a"]; a.InputTokens != 400 {
		t.Errorf("a failed attempt with its own usage is counted: %+v", a)
	}
	if results[0].Files != 1 || results[1].Files != 1 || results[2].Files != 0 || !results[2].Found {
		t.Errorf("each conversation is read once: %+v", results)
	}
}

func kimiWireLine(agent, model string, input, output, cacheRead, cacheWrite, ms int) string {
	return fmt.Sprintf(`{"type":"usage.record","agentId":%q,"model":%q,"usage":{"inputOther":%d,"output":%d,"inputCacheRead":%d,"inputCacheCreation":%d},"usageScope":"turn","time":%d}`, agent, model, input, output, cacheRead, cacheWrite, ms)
}

func TestKimiWireLine(t *testing.T) {
	path := "/Users/x/.kimi-code/sessions/wd_app_1a2b/session_ca42/agents/main/wire.jsonl"
	r, ok := parseKimiWireLine([]byte(kimiWireLine("main", "kimi-code/k3", 634, 52, 1600, 12, 1_796_769_776_550)), path, "acct", defaultPrices)
	if !ok || r.Source != "KimiCode" || r.Model != "k3" || r.APIKeyHash != "kimi-cli" || r.AccountID != "acct" {
		t.Fatalf("usage.record line: %+v", r)
	}
	if r.InputTokens != 634 || r.OutputTokens != 52 || r.CacheTokens != 1612 || r.CacheCreationTokens != 12 || r.Timestamp != 1_796_769_776.55 {
		t.Errorf("tokens and time: %+v", r)
	}
	if r.DedupeKey != "KimiCode::request::main|1796769776550|kimi-code/k3|634|52|1600|12" {
		t.Errorf("key = %s", r.DedupeKey)
	}
	if want := (634*3 + 52*15 + 1612*0.3) / 1e6; math.Abs(r.EstimatedCost-want) > 1e-12 {
		t.Errorf("cost = %v, want %v (k3)", r.EstimatedCost, want)
	}
	desktop := "/Users/x/Library/Application Support/kimi-desktop/daimon-share/daimon/runtime/kimi-code/home/sessions/wd_a/session_b/agents/main/wire.jsonl"
	if d, _ := parseKimiWireLine([]byte(kimiWireLine("main", "k3-agent", 1, 0, 0, 0, 1)), desktop, "acct", nil); d.APIKeyHash != "kimi-desktop" || d.Model != "k3-agent" {
		t.Errorf("desktop record: %+v", d)
	}
	if _, ok := parseKimiWireLine([]byte(kimiWireLine("main", "kimi-code/k3", 0, 0, 0, 0, 5)), path, "acct", nil); ok {
		t.Error("an all-zero record must be skipped")
	}
	if _, ok := parseKimiWireLine([]byte(`{"type":"context.append_loop_event","agentId":"main","event":{"type":"step.end","usage":{"inputOther":5,"output":1}},"time":1}`), path, "acct", nil); ok {
		t.Error("only usage.record lines count")
	}
	if lastPathComponent("mock", "kimi") != "mock" || lastPathComponent("", "kimi") != "kimi" || lastPathComponent("a//b/", "x") != "b" {
		t.Error("model naming")
	}
}

func TestCollectKimiCountsForksOnce(t *testing.T) {
	root := t.TempDir()
	write := func(relative string, lines ...string) {
		path := filepath.Join(root, filepath.FromSlash(relative))
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(strings.Join(lines, "\n")+"\n"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	metadata := `{"type":"metadata","protocol_version":"1.5","created_at":1796769776430}`
	first := kimiWireLine("main", "kimi-code/k3", 634, 52, 1600, 0, 1_796_769_776_550)
	second := kimiWireLine("main", "kimi-code/k3", 2000, 52, 0, 0, 1_796_769_790_000)
	write("cli/sessions/wd_app/session_parent/agents/main/wire.jsonl", metadata, first, second)
	write("cli/sessions/wd_app/session_parent/agents/sub-1/wire.jsonl", kimiWireLine("sub-1", "kimi-code/k3", 50, 52, 1600, 0, 1_796_769_780_000))
	// `kimi fork` copies the parent's log, usage lines included, and marks where the copy ends.
	write("cli/sessions/wd_app/session_fork/agents/main/wire.jsonl", metadata, first, second, `{"type":"forked","agentId":"main","time":1796769850884}`, kimiWireLine("main", "kimi-code/k3", 700, 52, 1600, 0, 1_796_769_900_000))
	write("cli/sessions/wd_app/session_parent/logs/debug.jsonl", kimiWireLine("main", "kimi-code/k3", 999, 52, 1600, 0, 1_796_769_999_000))
	write("desktop/daimon-share/daimon/runtime/kimi-code/home/sessions/wd_b/session_d/agents/main/wire.jsonl", kimiWireLine("main", "k3-agent", 10, 52, 1600, 0, 1_796_770_000_000))
	locations := []Location{
		{"Kimi Code", kindKimi, filepath.Join(root, "cli")},
		{"Kimi Code", kindKimi, filepath.Join(root, "desktop", "daimon-share", "daimon", "runtime", "kimi-code", "home")},
		{"Kimi Code", kindKimi, filepath.Join(root, "missing")},
	}
	records, results := collect(locations, options{account: "Windows · TEST", prices: defaultPrices})
	if len(records) != 5 {
		t.Fatalf("five requests: a fork's copies are its parent's records again; got %d: %+v", len(records), records)
	}
	desktop := 0
	for _, r := range records {
		if r.InputTokens == 999 {
			t.Error("only the agents' wire.jsonl logs are read")
		}
		if r.APIKeyHash == "kimi-desktop" {
			desktop++
		}
	}
	if desktop != 1 {
		t.Errorf("the desktop app's sessions are read too: %+v", records)
	}
	if results[0].Files != 3 || results[1].Files != 1 || results[2].Found {
		t.Errorf("results: %+v", results)
	}
}

func TestMiniMaxRows(t *testing.T) {
	row := miniMaxRow{sessionID: "sess-1", agentName: "bunny", turnID: "turn-1", model: "MiniMax-M4", timestampMilliseconds: 1_796_800_000_123, input: 1000, output: 200, reasoning: 50, cacheRead: 3000, cacheWrite: 400}
	r, ok := parseMiniMaxRow(row, "/x/runtime-state.sqlite:local_runtime_token_usage", "acct", defaultPrices)
	if !ok || r.Source != "MiniMaxCode" || r.Model != "MiniMax-M4" || r.APIKeyHash != "bunny" || r.AccountID != "acct" {
		t.Fatalf("usage row: %+v", r)
	}
	if r.InputTokens != 1000 || r.OutputTokens != 250 || r.CacheTokens != 3400 || r.CacheCreationTokens != 400 || r.Timestamp != 1_796_800_000.123 {
		t.Errorf("reasoning counts as output; cache reads and writes are cache: %+v", r)
	}
	if r.DedupeKey != "MiniMaxCode::request::sess-1|turn-1|1796800000123|1000|200|50|3000|400" {
		t.Errorf("key = %s", r.DedupeKey)
	}
	if want := (1000*0.8 + 250*3.1 + 3400*0.05) / 1e6; math.Abs(r.EstimatedCost-want) > 1e-12 {
		t.Errorf("a row without a cost is estimated: %v, want %v", r.EstimatedCost, want)
	}
	row.costUSD, row.hasCost = 0.0123, true
	if r, _ := parseMiniMaxRow(row, "r", "acct", nil); r.EstimatedCost != 0.0123 {
		t.Errorf("the runtime's own cost is kept: %v", r.EstimatedCost)
	}
	row.model = "minimax/MiniMax-M3"
	if r, _ := parseMiniMaxRow(row, "r", "acct", nil); r.Model != "MiniMax-M3" {
		t.Errorf("a provider prefix is dropped: %s", r.Model)
	}
	if r, _ := parseMiniMaxRow(miniMaxRow{sessionID: "s", timestampMilliseconds: 1, input: 1}, "r", "acct", nil); r.Model != "minimax" || r.APIKeyHash != "local-minimax-code" || r.DedupeKey != "MiniMaxCode::request::s||1|1|0|0|0|0" {
		t.Errorf("a row without model, agent or turn: %+v", r)
	}
	if _, ok := parseMiniMaxRow(miniMaxRow{sessionID: "s", timestampMilliseconds: 1}, "r", "acct", nil); ok {
		t.Error("an all-zero row must be skipped")
	}
}

func TestCollectReadsMiniMaxDatabaseOnce(t *testing.T) {
	home := t.TempDir()
	dataDir := filepath.Join(home, ".minimax")
	path := filepath.Join(dataDir, "v2", "sqlite", "runtime-state.sqlite")
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	writer, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	for _, stmt := range []string{
		"PRAGMA journal_mode=WAL",
		"CREATE TABLE local_runtime_token_usage (id INTEGER PRIMARY KEY AUTOINCREMENT, session_id TEXT NOT NULL, agent_name TEXT NOT NULL, framework_type TEXT NOT NULL, turn_id TEXT, model TEXT, ts INTEGER NOT NULL, input_tokens INTEGER NOT NULL, output_tokens INTEGER NOT NULL, reasoning_tokens INTEGER NOT NULL, cache_read_tokens INTEGER NOT NULL, cache_write_tokens INTEGER NOT NULL, cost_usd REAL, raw TEXT)",
		`INSERT INTO local_runtime_token_usage (session_id, agent_name, framework_type, turn_id, model, ts, input_tokens, output_tokens, reasoning_tokens, cache_read_tokens, cache_write_tokens, cost_usd, raw) VALUES
			('s1', 'bunny', 'pi-agent', 't-1', 'MiniMax-M3', 1796800000000, 1, 10, 0, 100, 0, 0, '{}'),
			('s1', 'bunny', 'pi-agent', 't-2', 'MiniMax-M3', 1796800001000, 2, 10, 5, 100, 0, NULL, '{}')`,
	} {
		if _, err := writer.Exec(stmt); err != nil {
			t.Fatal(err)
		}
	}
	defer writer.Close()
	empty := filepath.Join(home, ".minimax-empty", "v2", "sqlite", "runtime-state.sqlite")
	os.MkdirAll(filepath.Dir(empty), 0o755)
	if db, err := sql.Open("sqlite", empty); err == nil {
		db.Exec("CREATE TABLE other (x INTEGER)")
		db.Close()
	}
	locations := []Location{{"MiniMax Code", kindMiniMax, dataDir}, {"MiniMax Code", kindMiniMax, path}, {"MiniMax Code", kindMiniMax, filepath.Join(home, ".minimax-empty")}}
	if os.Symlink(dataDir, filepath.Join(home, ".mavis")) == nil {
		locations = append(locations, Location{"MiniMax Code", kindMiniMax, filepath.Join(home, ".mavis")})
	}
	records, results := collect(locations, options{account: "Windows · TEST", prices: defaultPrices})
	if len(records) != 2 || records[0].InputTokens != 1 || records[1].OutputTokens != 15 || records[1].RawSource != path+":local_runtime_token_usage" {
		t.Fatalf("records: %+v", records)
	}
	if results[0].Files != 1 || results[1].Files != 0 || !results[1].Found || results[2].Err != nil || results[2].Records != 0 {
		t.Errorf("one database, however it is reached; a database without the table is empty: %+v", results)
	}
	if len(results) > 3 && results[3].Files != 0 {
		t.Errorf("a linked data folder is the same database: %+v", results[3])
	}
}

func TestDefaultPricesCoverTheNewToolsAndNotQoderCN(t *testing.T) {
	tools := map[string]int{}
	for _, p := range defaultPrices {
		tools[p.Tool]++
	}
	if tools["QoderCN"] != 0 || tools["MiniMaxCode"] != 12 || tools["KimiCode"] != 15 || tools["Pi"] != 12 {
		t.Errorf("rows per tool: %v", tools)
	}
	// TokenScopeCore's `piIsPricedForUpgradingUsers`: Pi's rows price only models no other tool's
	// row prices, and a model another tool prices is priced by that row.
	for _, p := range catalogV4 {
		if p.Tool != "Pi" || slices.ContainsFunc(defaultPrices, func(o Price) bool { return o.Tool != "Pi" && o.Model == p.Model }) {
			t.Errorf("%+v: not Pi's, or priced by another tool's row already", p)
		}
	}
	if cost := estimateCost(defaultPrices, Record{Source: "Pi", Model: "gpt-6.2-sol", InputTokens: 1_000_000, OutputTokens: 1_000_000}); cost != 12 {
		t.Errorf("gpt-6.2-sol is priced by Codex's row: %v", cost)
	}
	cost := estimateCost(defaultPrices, Record{Source: "KimiCode", Model: "kimi-for-coding", InputTokens: 1_000_000, OutputTokens: 1_000_000})
	if math.Abs(cost-4.95) > 1e-9 {
		t.Errorf("kimi-for-coding is priced as kimi-k2.7-code: %v", cost)
	}
}

// piAssistantLine is TokenScopeCore's `piAssistantLine` fixture: an assistant reply as Pi writes it.
func piAssistantLine(model, provider string, input, output, cacheRead, cacheWrite int, cost string, ms int64) string {
	return fmt.Sprintf(`{"type":"message","id":"a1b2c3d4","parentId":"9f8e7d6c","timestamp":"2026-12-12T10:00:00.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Done."}],"api":"anthropic-messages","provider":%q,"model":%q,"usage":{"input":%d,"output":%d,"cacheRead":%d,"cacheWrite":%d,"totalTokens":%d,"cost":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"total":%s}},"stopReason":"stop","timestamp":%d}}`,
		provider, model, input, output, cacheRead, cacheWrite, input+output+cacheRead+cacheWrite, cost, ms)
}

func piReply(input int, ms int64) string {
	return piAssistantLine("claude-opus-5-5", "anthropic", input, 120, 3_000, 0, "0", ms)
}

// The lines and expected values are those of TokenScopeCore's `piParserReadsSessionEntries`.
func TestPiParserReadsSessionEntries(t *testing.T) {
	path := "/Users/x/.pi/agent/sessions/--Users-x-app--/2026-12-12T10-00-00-000Z_0b8f6d2e-1c3a-4e5f-9a7b-2c4d6e8f0a1b.jsonl"
	var state piState
	parse := func(line string) (Record, bool) {
		return parsePiLine([]byte(line), path, "Windows · TEST", defaultPrices, &state)
	}

	reply, ok := parse(piAssistantLine("claude-opus-5-5", "anthropic", 634, 120, 3_000, 12, "0.0123", 1_797_069_900_550))
	if !ok || reply.Source != "Pi" || reply.Model != "claude-opus-5-5" || reply.APIKeyHash != "anthropic" || reply.AccountID != "Windows · TEST" || reply.RawSource != path {
		t.Fatalf("tool, model, provider and the export's label: %+v", reply)
	}
	if reply.InputTokens != 634 || reply.OutputTokens != 120 || reply.CacheTokens != 3_012 || reply.CacheCreationTokens != 12 {
		t.Errorf("uncached input, output and both cache counts: %+v", reply)
	}
	if reply.Timestamp != 1_797_069_900.55 {
		t.Errorf("the message's own time, in milliseconds: %v", reply.Timestamp)
	}
	if reply.DedupeKey != "Pi::request::assistant|anthropic|claude-opus-5-5|1797069900550|634|120|3000|12" {
		t.Errorf("keyed by content, not by session, path or entry id: %s", reply.DedupeKey)
	}
	if reply.EstimatedCost != 0.0123 || state.model != "claude-opus-5-5" {
		t.Errorf("Pi's own cost is kept (%v) and a reply sets the session's model (%q)", reply.EstimatedCost, state.model)
	}
	// No cost from Pi: estimated at claude-opus-5-5's 4 / 20 / 0.2.
	if r, _ := parse(piReply(1_000, 1_797_069_901_000)); math.Abs(r.EstimatedCost-(1_000*4+120*20+3_000*0.2)/1e6) > 1e-12 {
		t.Errorf("a reply without a cost is estimated: %v", r.EstimatedCost)
	}

	if _, ok := parse(`{"type":"model_change","id":"e5f6a7b8","parentId":"a1b2c3d4","timestamp":"2026-12-12T10:05:30.000Z","provider":"openai","modelId":"gpt-6.2-sol"}`); ok || state.model != "gpt-6.2-sol" {
		t.Errorf("a model change sets the session's model: %q", state.model)
	}
	compactionLine := `{"type":"compaction","id":"f6a7b8c9","parentId":"e5f6a7b8","timestamp":"2026-12-12T10:06:00.250Z","summary":"The user asked for X.","firstKeptEntryId":"c3d4e5f6","tokensBefore":50000,"usage":{"input":40000,"output":900,"cacheRead":0,"cacheWrite":0,"totalTokens":40900,"cost":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"total":0}}}`
	compaction, ok := parse(compactionLine)
	if !ok || compaction.Model != "gpt-6.2-sol" || compaction.APIKeyHash != "openai" || compaction.Timestamp != 1_797_069_960.25 {
		t.Fatalf("a summary is the session's provider's and model's, at the entry's time: %+v", compaction)
	}
	if compaction.DedupeKey != "Pi::request::compaction|1797069960250|40000|900|0|0" {
		t.Errorf("a summary's key leaves out the carried model: %s", compaction.DedupeKey)
	}
	if math.Abs(compaction.EstimatedCost-(40_000*2+900*10)/1e6) > 1e-12 {
		t.Errorf("priced as gpt-6.2-sol: %v", compaction.EstimatedCost)
	}
	var fresh piState
	if unknown, _ := parsePiLine([]byte(compactionLine), path, "acct", nil, &fresh); unknown.Model != "pi" || unknown.APIKeyHash != "local-pi" || unknown.DedupeKey != compaction.DedupeKey {
		t.Errorf(`with no model known it is "pi", under the same key: %+v`, unknown)
	}
	if r, _ := parse(`{"type":"branch_summary","id":"a0b1c2d3","parentId":"f6a7b8c9","timestamp":"2026-12-12T10:07:00.000Z","fromId":"b2c3d4e5","summary":"Tried A.","usage":{"input":1200,"output":80,"cacheRead":0,"cacheWrite":0,"totalTokens":1280,"cost":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"total":0.002}}}`); r.DedupeKey != "Pi::request::branch_summary|1797070020000|1200|80|0|0" || r.EstimatedCost != 0.002 {
		t.Errorf("a branch summary counts: %+v", r)
	}
	if _, ok := parse(`{"type":"branch_summary","id":"a0b1c2d4","parentId":"f6a7b8c9","timestamp":"2026-12-12T10:07:00.000Z","fromId":"b2c3d4e5","summary":"Tried B."}`); ok {
		t.Error("a summary without usage adds nothing")
	}

	warm, ok := parse(`{"type":"usage","id":"b1c2d3e4","parentId":"a0b1c2d3","timestamp":"2026-12-12T10:08:30.125Z","kind":"cache_warm","provider":"anthropic","model":"claude-sonnet-5-5","usage":{"input":0,"output":0,"cacheRead":50000,"cacheWrite":0,"totalTokens":50000,"cost":{"input":0,"output":0,"cacheRead":0.015,"cacheWrite":0,"total":0.015}}}`)
	if !ok || warm.Model != "claude-sonnet-5-5" || warm.CacheTokens != 50_000 || warm.EstimatedCost != 0.015 || warm.APIKeyHash != "anthropic" {
		t.Fatalf("usage entries name their own model and cost: %+v", warm)
	}
	if warm.DedupeKey != "Pi::request::usage|cache_warm|anthropic|claude-sonnet-5-5|1797070110125|0|0|50000|0" {
		t.Errorf("a usage entry is keyed by kind and content: %s", warm.DedupeKey)
	}
	if state.model != "gpt-6.2-sol" {
		t.Errorf("a usage entry doesn't change the session's model: %q", state.model)
	}

	tool, ok := parse(`{"type":"message","id":"c2d3e4f5","parentId":"b1c2d3e4","timestamp":"2026-12-12T10:09:00.000Z","message":{"role":"toolResult","toolCallId":"call_7","toolName":"codemode","content":[{"type":"text","text":"Script completed"}],"usage":{"input":300,"output":40,"cacheRead":0,"cacheWrite":0,"totalTokens":340,"cost":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0,"total":0.0009}},"isError":false,"timestamp":1797070140000}}`)
	if !ok || tool.Model != "pi" || tool.DedupeKey != "Pi::request::tool|call_7|1797070140000|300|40|0|0" || tool.EstimatedCost != 0.0009 {
		t.Errorf(`a tool's own model calls count under "pi": %+v`, tool)
	}

	for line, why := range map[string]string{
		`{"type":"session","version":3,"id":"0b8f6d2e-1c3a-4e5f-9a7b-2c4d6e8f0a1b","timestamp":"2026-12-12T10:00:00.000Z","cwd":"/Users/x/app"}`:                                                                                                                    "the header adds nothing",
		`{"type":"message","id":"d3e4f5a6","parentId":"c2d3e4f5","timestamp":"2026-12-12T10:10:00.000Z","message":{"role":"user","content":"What does \"usage\": mean?","timestamp":1797070200000}}`:                                                                "a user message adds nothing",
		`{"type":"message","id":"d3e4f5a7","parentId":"c2d3e4f5","timestamp":"2026-12-12T10:10:00.000Z","message":{"role":"toolResult","toolCallId":"call_8","toolName":"bash","content":[{"type":"text","text":"ok"}],"isError":false,"timestamp":1797070200000}}`: "a tool result without usage adds nothing",
	} {
		if r, ok := parse(line); ok {
			t.Errorf("%s: %+v", why, r)
		}
	}
	if _, ok := parse(piAssistantLine("claude-opus-5-5", "anthropic", 0, 0, 0, 0, "0", 1_797_070_260_000)); ok || state.model != "claude-opus-5-5" {
		t.Errorf("an all-zero reply (aborted before usage) is skipped, but its model is the session's now: %q", state.model)
	}
	anonymous, ok := parse(`{"type":"message","id":"e4f5a6b7","parentId":"d3e4f5a6","timestamp":"2026-12-12T10:11:00.000Z","message":{"role":"assistant","content":[],"usage":{"input":5,"output":1,"cacheRead":0,"cacheWrite":0,"totalTokens":6,"cost":{"total":0}},"stopReason":"error","timestamp":1797070260000}}`)
	if !ok || anonymous.Model != "pi" || anonymous.APIKeyHash != "local-pi" || anonymous.DedupeKey != "Pi::request::assistant|||1797070260000|5|1|0|0" || state.model != "claude-opus-5-5" {
		t.Errorf(`a reply without a model is "pi" and keeps the session's model: %+v (%q)`, anonymous, state.model)
	}

	// Lines that pass the cheap gate but carry no usage of their own.
	if r, ok := parse(`{"type":"message","id":"f5a6b7c8","parentId":"e4f5a6b7","timestamp":"2026-12-12T10:12:00.000Z","message":{"role":"toolResult","toolCallId":"call_9","toolName":"subagent","content":[{"type":"text","text":"done"}],"details":{"results":[{"agent":"scout","usage":{"input":800,"output":60,"cacheRead":0,"cacheWrite":0}}]},"isError":false,"timestamp":1797070320000}}`); ok {
		t.Errorf("usage inside a tool's details isn't the tool result's own: %+v", r)
	}
	if r, ok := parse(`{"type":"custom","customType":"stats","id":"a6b7c8d9","parentId":"f5a6b7c8","timestamp":"2026-12-12T10:12:30.000Z","data":{"usage":{"input":5,"output":1}}}`); ok || state.model != "claude-opus-5-5" {
		t.Errorf("an extension's custom entry adds nothing and changes no model: %+v (%q)", r, state.model)
	}
	// A v1 entry (no id or parentId) is the same request after Pi's migration gives it ids.
	migrated := strings.Replace(piAssistantLine("claude-opus-5-5", "anthropic", 634, 120, 3_000, 12, "0.0123", 1_797_069_900_550), `"id":"a1b2c3d4","parentId":"9f8e7d6c",`, "", 1)
	if r, _ := parse(migrated); r.DedupeKey != reply.DedupeKey {
		t.Errorf("keys don't depend on entry ids: %s", r.DedupeKey)
	}

	// Anthropic answered with an allowed fallback: Pi names and bills it in responseModel.
	fallbackLine := strings.Replace(piAssistantLine("claude-fable-5", "anthropic", 2_000, 120, 3_000, 0, "0.05", 1_797_070_400_000), `"model":"claude-fable-5",`, `"model":"claude-fable-5","responseModel":"claude-opus-5",`, 1)
	if r, _ := parse(fallbackLine); r.Model != "claude-opus-5" || r.DedupeKey != "Pi::request::assistant|anthropic|claude-fable-5|1797070400000|2000|120|3000|0" || r.EstimatedCost != 0.05 || state.model != "claude-fable-5" {
		t.Errorf("the record names the model that answered; the key and the session keep the requested one: %+v (%q)", r, state.model)
	}
	echoedLine := piAssistantLine("gpt-6.2-sol", "openai", 50, 120, 3_000, 0, "0", 1_797_070_410_000)
	echoedLine = strings.Replace(echoedLine, `"api":"anthropic-messages"`, `"api":"openai-completions"`, 1)
	echoedLine = strings.Replace(echoedLine, `"model":"gpt-6.2-sol",`, `"model":"gpt-6.2-sol","responseModel":"gpt-6.2-sol-2026-11-01",`, 1)
	if r, _ := parse(echoedLine); r.Model != "gpt-6.2-sol" {
		t.Errorf("an OpenAI-style echo of the model isn't a different model: %+v", r)
	}
	responseOnly, _ := parse(`{"type":"message","timestamp":"2026-12-12T10:13:00.000Z","message":{"role":"assistant","content":[],"provider":"openai","responseModel":"gpt-6.2-sol","usage":{"input":10,"output":2,"cacheRead":0,"cacheWrite":0},"timestamp":1797070380000}}`)
	if responseOnly.Model != "gpt-6.2-sol" || responseOnly.DedupeKey != "Pi::request::assistant|openai|gpt-6.2-sol|1797070380000|10|2|0|0" || state.model != "gpt-6.2-sol" {
		t.Errorf("without a model, responseModel names it: %+v (%q)", responseOnly, state.model)
	}

	// Times: a missing, boolean or absurd message time falls back to the entry's.
	for _, bad := range []string{"", `,"timestamp":true`, `,"timestamp":1e20`} {
		line := `{"type":"message","timestamp":"2026-12-12T10:14:00.500Z","message":{"role":"assistant","content":[],"provider":"p","model":"m","usage":{"input":3,"output":1,"cacheRead":0,"cacheWrite":0}` + bad + "}}"
		if r, _ := parse(line); r.Timestamp != 1_797_070_440.5 {
			t.Errorf("message time %q falls back to the entry's: %+v", bad, r)
		}
	}
	// Absurd token counts are a damaged line, never a crash, and the same on every platform.
	if r, ok := parse(`{"type":"usage","timestamp":"2026-12-12T10:15:00.000Z","kind":"subagent","provider":"p","model":"m","usage":{"input":9223372036854775807,"output":1}}`); ok {
		t.Errorf("a count past 2^50 skips the line: %+v", r)
	}
	if r, ok := parse(`{"type":"usage","timestamp":"2026-12-12T10:15:00.000Z","kind":"subagent","provider":"p","model":"m","usage":{"input":1e19,"output":0}}`); ok {
		t.Errorf("a count past Int's range reads as 0: %+v", r)
	}
	// Entries that don't name everything.
	bare, _ := parse(`{"type":"usage","timestamp":"2026-12-12T10:16:00.000Z","usage":{"input":7,"output":3}}`)
	if bare.Model != "pi" || bare.APIKeyHash != "local-pi" || bare.DedupeKey != "Pi::request::usage||||1797070560000|7|3|0|0" {
		t.Errorf("a usage entry without kind, provider or model: %+v", bare)
	}
	if r, _ := parse(`{"type":"message","timestamp":"2026-12-12T10:17:00.000Z","message":{"role":"toolResult","content":[],"usage":{"input":4,"output":2},"timestamp":1797070620000}}`); r.DedupeKey != "Pi::request::tool||1797070620000|4|2|0|0" {
		t.Errorf("a tool result without a call id: %+v", r)
	}
	// A local runtime costs nothing; a zero elsewhere is estimated.
	local, ok := parse(piAssistantLine("qwen3-coder-30b-a3b", "llama.cpp", 5_000, 120, 3_000, 0, "0", 1_797_070_700_000))
	ollama, ok2 := parse(piAssistantLine("qwen2.5-coder:7b", "Ollama", 5_000, 120, 3_000, 0, "0", 1_797_070_701_000))
	if !ok || !ok2 || local.EstimatedCost != 0 || ollama.EstimatedCost != 0 {
		t.Errorf("llama.cpp and Ollama keep Pi's $0: %+v, %+v", local, ollama)
	}
	if r, _ := parse(piAssistantLine("qwen3-coder-30b-a3b", "custom-gpu", 1_000_000, 0, 0, 0, "0", 1_797_070_702_000)); r.EstimatedCost != 3 {
		t.Errorf("another provider's zero is estimated (here at the fallback): %v", r.EstimatedCost)
	}
	// A summary takes the session's provider too, so a local session's summary costs nothing.
	if _, ok := parse(`{"type":"model_change","timestamp":"2026-12-12T10:18:00.000Z","provider":"llama.cpp","modelId":"qwen3-coder-30b-a3b"}`); ok || state.provider != "llama.cpp" || state.model != "qwen3-coder-30b-a3b" {
		t.Errorf("a model change carries its provider: %+v", state)
	}
	localSummary, ok := parse(`{"type":"compaction","timestamp":"2026-12-12T10:19:00.000Z","summary":"s","firstKeptEntryId":"x","tokensBefore":60000,"usage":{"input":50000,"output":800,"cacheRead":0,"cacheWrite":0,"cost":{"total":0}}}`)
	if !ok || localSummary.Model != "qwen3-coder-30b-a3b" || localSummary.APIKeyHash != "llama.cpp" || localSummary.EstimatedCost != 0 || localSummary.DedupeKey != "Pi::request::compaction|1797070740000|50000|800|0|0" {
		t.Errorf("a local session's summary costs nothing: %+v", localSummary)
	}
	// A carry without a provider clears it; a usage-less reply carries both.
	parse(`{"type":"model_change","timestamp":"2026-12-12T10:20:00.000Z","modelId":"m2"}`)
	if r, _ := parse(`{"type":"compaction","timestamp":"2026-12-12T10:21:00.000Z","usage":{"input":10,"output":1}}`); state.provider != "" || r.Model != "m2" || r.APIKeyHash != "local-pi" {
		t.Errorf("a model change without a provider clears it: %+v (%+v)", r, state)
	}
	parse(`{"type":"message","timestamp":"2026-12-12T10:22:00.000Z","message":{"role":"assistant","provider":"ollama","model":"m3","content":[],"stopReason":"aborted","usage":null}}`)
	if r, _ := parse(`{"type":"compaction","timestamp":"2026-12-12T10:23:00.000Z","usage":{"input":10,"output":1}}`); r.Model != "m3" || r.APIKeyHash != "ollama" || r.EstimatedCost != 0 {
		t.Errorf("a reply without usage carries its provider and model: %+v", r)
	}

	// A message without its own time takes the entry's; one with neither is skipped.
	if r, _ := parse(`{"type":"message","timestamp":"2026-12-12T10:12:00.000Z","message":{"role":"assistant","model":"m","usage":{"input":1}}}`); r.Timestamp != 1_797_070_320 || r.DedupeKey != "Pi::request::assistant||m|1797070320000|1|0|0|0" {
		t.Errorf("the entry's time: %+v", r)
	}
	if _, ok := parse(`{"type":"message","message":{"role":"assistant","model":"m","usage":{"input":1}}}`); ok {
		t.Error("a record without a time is skipped")
	}
}

// TokenScopeCore's `piSessionDirectoriesFollowPiSettings`, plus the Windows path forms Pi accepts.
func TestPiSessionDirsFollowPiSettings(t *testing.T) {
	home := t.TempDir()
	t.Setenv("PI_CODING_AGENT_SESSION_DIR", "")
	t.Setenv("PI_CODING_AGENT_DIR", "")
	defaultDir := filepath.Join(home, ".pi", "agent", "sessions")
	if got := piSessionDirs(home); !slices.Equal(got, []string{defaultDir}) {
		t.Errorf("the default session folder: %v", got)
	}
	if !slices.Contains(commonLocations(home), Location{"Pi", kindPi, defaultDir}) {
		t.Error("the default locations read Pi")
	}
	custom := filepath.Join(home, "custom-agent")
	t.Setenv("PI_CODING_AGENT_SESSION_DIR", "~/pi-sessions")
	t.Setenv("PI_CODING_AGENT_DIR", custom)
	if got := piSessionDirs(home); !slices.Equal(got, []string{filepath.Join(home, "pi-sessions"), filepath.Join(custom, "sessions"), defaultDir}) {
		t.Errorf("the variables come first, and the default folder stays: %v", got)
	}
	t.Setenv("PI_CODING_AGENT_DIR", "")
	t.Setenv("PI_CODING_AGENT_SESSION_DIR", defaultDir+string(filepath.Separator))
	if got := piSessionDirs(home); len(got) != 1 {
		t.Errorf("a folder named twice is read once: %v", got)
	}
	t.Setenv("PI_CODING_AGENT_SESSION_DIR", "relative/sessions")
	t.Setenv("PI_CODING_AGENT_DIR", "agent")
	if got := piSessionDirs(home); !slices.Equal(got, []string{defaultDir}) {
		t.Errorf("relative variables are skipped: %v", got)
	}
	t.Setenv("PI_CODING_AGENT_SESSION_DIR", "")
	t.Setenv("PI_CODING_AGENT_DIR", "")

	settings := filepath.Join(home, ".pi", "agent", "settings.json")
	writeLines(t, settings, `{"theme":"dark","sessionDir":"~/archive/pi"}`)
	if got := piSessionDirs(home); !slices.Equal(got, []string{filepath.Join(home, "archive", "pi"), defaultDir}) {
		t.Errorf("settings.json's sessionDir is read: %v", got)
	}
	writeLines(t, settings, "\ufeff"+`{"sessionDir":"`+strings.ReplaceAll(filepath.Join(home, "elsewhere"), `\`, `\\`)+`"}`)
	if got := piSessionDirs(home); !slices.Equal(got, []string{filepath.Join(home, "elsewhere"), defaultDir}) {
		t.Errorf("an absolute sessionDir, in a file with a byte-order mark: %v", got)
	}
	writeLines(t, settings, `{"sessionDir":"local-sessions"}`)
	if got := piSessionDirs(home); !slices.Equal(got, []string{defaultDir}) {
		t.Errorf("a relative sessionDir belongs to each project and is skipped: %v", got)
	}
	// A file URL is read as its path (file:///C:/… on Windows).
	shared := filepath.Join(home, "pi sessions")
	slashed := filepath.ToSlash(shared)
	if !strings.HasPrefix(slashed, "/") {
		slashed = "/" + slashed
	}
	writeLines(t, settings, `{"sessionDir":"`+(&url.URL{Scheme: "file", Path: slashed}).String()+`"}`)
	if got := piSessionDirs(home); !slices.Equal(got, []string{shared, defaultDir}) {
		t.Errorf("a file URL is read as its path: %v", got)
	}
	if runtime.GOOS != "windows" {
		if got := piAbsolutePath("file:///Volumes/Shared/pi%20sessions", home, false); got != "/Volumes/Shared/pi sessions" {
			t.Errorf("a percent-encoded file URL: %q", got)
		}
	}
	// The custom agent dir's own settings.json is read too, before its sessions folder.
	if err := os.Remove(settings); err != nil {
		t.Fatal(err)
	}
	moved := filepath.Join(home, "srv", "pi")
	writeLines(t, filepath.Join(custom, "settings.json"), `{"sessionDir":"`+strings.ReplaceAll(moved, `\`, `\\`)+`"}`)
	t.Setenv("PI_CODING_AGENT_DIR", custom)
	if got := piSessionDirs(home); !slices.Equal(got, []string{moved, filepath.Join(custom, "sessions"), defaultDir}) {
		t.Errorf("every agent dir's settings are read: %v", got)
	}
	t.Setenv("PI_CODING_AGENT_DIR", "")

	for path, want := range map[string]string{
		"/c/Users/me/pi":    `C:\Users\me\pi`,
		"/mnt/d/pi":         `D:\pi`,
		"/cygdrive/e/x/y":   `E:\x\y`,
		"/c":                `C:\`,
		"//server/share/pi": "//server/share/pi",
		`C:\Users\me\pi`:    `C:\Users\me\pi`,
		"/opt/pi":           "/opt/pi",
		"~":                 home,
		`~\pi`:              filepath.Join(home, "pi"),
		" ~/pi ":            filepath.Join(home, "pi"),
	} {
		if got := piExpandPath(path, home, true); got != want {
			t.Errorf("on Windows %q => %q, want %q", path, got, want)
		}
	}
	if got := piExpandPath("/c/Users/me/pi", home, false); got != "/c/Users/me/pi" {
		t.Errorf("a drive path is only converted on Windows: %q", got)
	}
	windows := runtime.GOOS == "windows"
	for _, relative := range []string{"", "  ", "pi-sessions", "./pi", "~user/pi", "file://", "file:relative"} {
		if got := piAbsolutePath(relative, home, windows); got != "" {
			t.Errorf("%q isn't an absolute folder: %q", relative, got)
		}
	}
	if windows {
		// Rooted without a drive: on the home folder's drive, as Node's path.win32 resolves it.
		volume := filepath.VolumeName(home)
		for path, want := range map[string]string{
			`\pi-sessions`:         volume + `\pi-sessions`,
			"/pi-sessions/x":       volume + `\pi-sessions\x`,
			`\\server\share\pi`:    `\\server\share\pi`,
			"file:///D:/pi%20x":    `D:\pi x`,
			"file://server/share/": `\\server\share\`,
		} {
			if got := piAbsolutePath(path, home, true); got != want {
				t.Errorf("on Windows %q => %q, want %q", path, got, want)
			}
		}
	}

	// Pi lists project folders that are links; a walk doesn't enter them.
	sessions := defaultDir
	if err := os.MkdirAll(filepath.Join(sessions, "--Users-x-app--"), 0o755); err != nil {
		t.Fatal(err)
	}
	elsewhere := filepath.Join(home, "elsewhere", "project")
	writeLines(t, filepath.Join(elsewhere, "2026-12-12T10-00-00-000Z_linked.jsonl"), "{}")
	if err := os.Symlink(elsewhere, filepath.Join(sessions, "--Users-x-linked--")); err != nil {
		t.Skipf("symbolic links aren't permitted here: %v", err)
	}
	if got := piLinkedFolders(sessions); !slices.Equal(got, []string{filepath.Join(sessions, "--Users-x-linked--")}) {
		t.Errorf("a linked project folder is listed: %v", got)
	}
	files, found, err := jsonlFiles(Location{"Pi", kindPi, sessions}, map[string]bool{}, false)
	if err != nil || !found || !slices.Equal(files, []string{filepath.Join(sessions, "--Users-x-linked--", "2026-12-12T10-00-00-000Z_linked.jsonl")}) {
		t.Errorf("and its sessions are found, through the link: %v (%v)", files, err)
	}
}

// A folder read from that is itself a link (a sessions folder moved to another drive and linked
// back) is read like a folder, for every JSONL source, and its files keep the path through the link,
// as on the Mac.
func TestJSONLRootsThroughLinks(t *testing.T) {
	dir := t.TempDir()
	real := filepath.Join(dir, "real")
	session := filepath.Join("--Users-x-app--", "2026-12-12T10-00-00-000Z_s-0001.jsonl")
	writeLines(t, filepath.Join(real, session), piReply(900, 1_797_069_602_000))
	writeLines(t, filepath.Join(real, "top.jsonl"), piReply(901, 1_797_069_603_000))
	link := filepath.Join(dir, "sessions")
	if err := os.Symlink(real, link); err != nil {
		t.Skipf("symbolic links aren't permitted here: %v", err)
	}
	records, results := collect([]Location{{"Pi", kindPi, link}}, options{account: "Windows · TEST"})
	if len(records) != 2 || !results[0].Found || results[0].Files != 2 || results[0].Err != nil {
		t.Fatalf("a linked sessions folder is read: %+v, %+v", records, results)
	}
	if records[0].RawSource != filepath.Join(link, session) || records[1].RawSource != filepath.Join(link, "top.jsonl") {
		t.Errorf("files keep the path through the link: %q, %q", records[0].RawSource, records[1].RawSource)
	}
	for kind, want := range map[locationKind][]string{
		kindClaude: {filepath.Join(link, session), filepath.Join(link, "top.jsonl")},
		kindZCode:  {filepath.Join(link, "top.jsonl")}, // not recursive
	} {
		files, found, err := jsonlFiles(Location{"", kind, link}, map[string]bool{}, false)
		if err != nil || !found || !slices.Equal(files, want) {
			t.Errorf("kind %d: %v, %v, %v", kind, files, found, err)
		}
	}
}

// piInt reads a token count as TokenScopeCore's `LocalUsageParser.int` reads the NSNumber
// JSONSerialization makes of it (values checked against Foundation).
func TestPiTokenCountsReadAsFoundationDoes(t *testing.T) {
	for literal, want := range map[string]int64{
		"0": 0, "5": 5, "3.7": 3, "-3.7": -3, "1e3": 1000, "5.0": 5, "1125899906842625": 1125899906842625,
		"9.2e18": 9_200_000_000_000_000_000, "9.21e18": 9_210_000_000_000_000_000, "9223372036854775807": math.MaxInt64,
		"9223372036854775808": 0, "18446744073709551615": 0, "18446744073709551616": 0, "9.3e18": 0, "1e19": 0,
		"-9223372036854775808": math.MinInt64, "-9223372036854775809": 0, "-9.21e18": -9_210_000_000_000_000_000, "-1e19": 0,
		"1.5e-400": 0, "0.9999999999999999999": 1, "9007199254740993": 9007199254740993, "9007199254740993.0": 9007199254740992,
		"12345678901234567890.5": 0, "true": 1, "false": 0, `"12"`: 12, `"1e3"`: 0, `" 12"`: 0, "null": 0,
	} {
		object, ok := piParseObject([]byte(`{"v":` + literal + `}`))
		if !ok {
			t.Errorf("%s: not parsed", literal)
		} else if got := piInt(object["v"]); got != want {
			t.Errorf("%s => %d, want %d", literal, got, want)
		}
	}
	for _, line := range []string{`{"v":1e400}`, `{"v":[1e309]}`, `{"a":1} {"b":2}`, `{"a":1}}`} {
		if _, ok := piParseObject([]byte(line)); ok {
			t.Errorf("%s: parsed", line)
		}
	}
	if _, ok := piParseObject([]byte("{\"a\":1}\r")); !ok {
		t.Error("a line ending in CRLF")
	}
}

// TokenScopeCore's `piAdapterCountsForksOnceAndResumesWithTheModel`, read the exporter's way: every
// file whole on each run.
func TestCollectPiCountsForksOnce(t *testing.T) {
	sessions := filepath.Join(t.TempDir(), "sessions")
	parentPath := filepath.Join(sessions, "--Users-x-app--", "2026-12-12T10-00-00-000Z_parent-0001.jsonl")
	system := `{"type":"message","id":"a0a0a0a0","parentId":null,"timestamp":"2026-12-12T10:00:00.000Z","message":{"role":"system","content":"","sections":{"preamble":"You are a coding agent."},"timestamp":1797069600000}}`
	user := `{"type":"message","id":"b0b0b0b0","parentId":"a0a0a0a0","timestamp":"2026-12-12T10:00:01.000Z","message":{"role":"user","content":"Fix the bug.","timestamp":1797069601000}}`
	first := piReply(900, 1_797_069_602_000)
	second := piAssistantLine("claude-sonnet-5-5", "anthropic", 400, 120, 3_000, 0, "0", 1_797_069_610_000)
	parent := []string{`{"type":"session","version":3,"id":"parent-0001","timestamp":"2026-12-12T10:00:00.000Z","cwd":"/Users/x/app"}`, system, user, first, second}
	writeLines(t, parentPath, parent...)
	// `/fork` and `--fork` copy the parent's entries verbatim into a new session's file.
	writeLines(t, filepath.Join(sessions, "--Users-x-other--", "2026-12-12T11-00-00-000Z_fork-0002.jsonl"),
		`{"type":"session","version":3,"id":"fork-0002","timestamp":"2026-12-12T11:00:00.000Z","cwd":"/Users/x/other","parentSession":"/Users/x/.pi/agent/sessions/--Users-x-app--/2026-12-12T10-00-00-000Z_parent-0001.jsonl"}`,
		system, user, first, second, piReply(77, 1_797_073_200_000))
	writeLines(t, filepath.Join(sessions, "notes.txt"), first)
	locations := []Location{{"Pi", kindPi, sessions}, {"Pi", kindPi, filepath.Join(sessions, "..", "missing")}}
	records, results := collect(locations, options{account: "Windows · TEST"})
	if len(records) != 3 {
		t.Fatalf("three requests: a fork's copies are its parent's records again; got %d: %+v", len(records), records)
	}
	if results[0].Files != 2 || results[0].Records != 3 || !results[0].Found || results[1].Found {
		t.Errorf("results: %+v", results)
	}
	want := map[string]string{
		"Pi::request::assistant|anthropic|claude-opus-5-5|1797069602000|900|120|3000|0":   "claude-opus-5-5",
		"Pi::request::assistant|anthropic|claude-sonnet-5-5|1797069610000|400|120|3000|0": "claude-sonnet-5-5",
		"Pi::request::assistant|anthropic|claude-opus-5-5|1797073200000|77|120|3000|0":    "claude-opus-5-5",
	}
	for _, r := range records {
		if want[r.DedupeKey] != r.Model {
			t.Errorf("unexpected record: %+v", r)
		}
	}

	compaction := `{"type":"compaction","id":"c0c0c0c0","parentId":"b2b2b2b2","timestamp":"2026-12-12T10:30:00.000Z","summary":"s","firstKeptEntryId":"b0b0b0b0","tokensBefore":90000,"usage":{"input":30000,"output":700,"cacheRead":0,"cacheWrite":0,"totalTokens":30700,"cost":{"total":0.08}}}`
	writeLines(t, parentPath, append(parent, compaction)...)
	records, _ = collect(locations, options{account: "Windows · TEST"})
	var summary *Record
	for i := range records {
		if records[i].DedupeKey == "Pi::request::compaction|1797071400000|30000|700|0|0" {
			summary = &records[i]
		}
	}
	if len(records) != 4 || summary == nil || summary.Model != "claude-sonnet-5-5" || summary.APIKeyHash != "anthropic" || summary.EstimatedCost != 0.08 {
		t.Errorf("a later summary takes the provider and model its file's latest reply set: %+v", records)
	}
}

// strixLine is one `llm_request` line as Strix's request log writes it (`%(levelname)-7s`, then a space).
type strixLineSpec struct {
	time, level, run, route, provider, model, outcome, requestID, input, output, cached, cost, agent, attempt, tail string
	upstream                                                                                                        *string
}

func strixLine(change func(*strixLineSpec)) string {
	dash := "-"
	s := strixLineSpec{time: "2026-12-18 09:15:42.250", level: "DEBUG", run: "example-com_1a2b", route: "openai", provider: "openai", upstream: &dash, model: "openai/gpt-6.1-sol", outcome: "success", requestID: "req_0001", input: "60000", output: "250", cached: "4000", cost: "-", agent: "a1b2c3d4", attempt: "0"}
	if change != nil {
		change(&s)
	}
	upstream := ""
	if s.upstream != nil {
		upstream = "upstream=" + *s.upstream + " upstream_error=- "
	}
	return fmt.Sprintf("%s %-7s %s - strix.llm.request_log: llm_request route=%s provider=%s %smodel=%s host=api.example.com outcome=%s status=200 request_id=%s response_id=- stream=1 duration_ms=5000 ttft_ms=4000 req_bytes=240000 res_bytes=2000 finish=- in=%s out=%s cached=%s cost=%s agent=%s attempt=%s%s",
		s.time, s.level, s.run, s.route, s.provider, upstream, s.model, s.outcome, s.requestID, s.input, s.output, s.cached, s.cost, s.agent, s.attempt, s.tail)
}

func TestStrixParserReadsRequestLines(t *testing.T) {
	path := "/Users/x/work/strix_runs/example-com_1a2b/strix.log"
	shanghai := time.FixedZone("CST", 8*3600)
	parse := func(line string) (Record, bool) {
		return parseStrixLineIn([]byte(line), path, "acct", defaultPrices, shanghai)
	}
	r, ok := parse(strixLine(nil))
	if !ok || r.Source != "Strix" || r.Model != "gpt-6.1-sol" || r.APIKeyHash != "openai" || r.AccountID != "acct" {
		t.Fatalf("request line: %+v", r)
	}
	if r.InputTokens != 56_000 || r.CacheTokens != 4_000 || r.CacheCreationTokens != 0 || r.OutputTokens != 250 || r.Timestamp != 1_797_556_542.25 {
		t.Errorf("the cached part of the prompt is cache; local time to the millisecond: %+v", r)
	}
	const key = "Strix::request::example-com_1a2b|a1b2c3d4|2026-12-18 09:15:42.250|openai/gpt-6.1-sol|60000|250|4000|0|req_0001"
	if r.DedupeKey != key {
		t.Errorf("key = %s", r.DedupeKey)
	}
	// gpt-6.1-sol: 2 / 10 / 0.1 per million; the native OpenAI route reports no cost.
	if want := (56_000*2 + 250*10 + 4_000*0.1) / 1e6; math.Abs(r.EstimatedCost-want) > 1e-12 {
		t.Errorf("cost = %v, want %v", r.EstimatedCost, want)
	}
	if utc, _ := parseStrixLineIn([]byte(strixLine(nil)), path, "acct", nil, time.UTC); utc.DedupeKey != key || utc.Timestamp != 1_797_585_342.25 {
		t.Errorf("the key doesn't depend on the time zone: %+v", utc)
	}
	if crlf, _ := parse(strixLine(nil) + "\r"); crlf.DedupeKey != key {
		t.Errorf("a line written on Windows: %+v", crlf)
	}

	// LiteLLM's route: its cost is kept; an upstream name may hold spaces.
	routed, _ := parse(strixLine(func(s *strixLineSpec) {
		studio := "Google AI Studio"
		s.route, s.provider, s.upstream, s.model, s.cost = "litellm", "openrouter", &studio, "openrouter/z-ai/glm-5.3", "0.012345"
	}))
	if routed.Model != "glm-5.3" || routed.APIKeyHash != "openrouter" || routed.EstimatedCost != 0.012345 || routed.InputTokens != 56_000 {
		t.Errorf("a routed request keeps LiteLLM's cost: %+v", routed)
	}
	if old, _ := parse(strixLine(func(s *strixLineSpec) { s.upstream = nil })); old.DedupeKey != key {
		t.Errorf("Strix 1.7.0's lines have no upstream: %+v", old)
	}
	if later, _ := parse(strixLine(func(s *strixLineSpec) { s.cached = "4000 cache_write=50" })); later.CacheTokens != 4_000 {
		t.Errorf("a key a later version adds doesn't break the line: %+v", later)
	}
	for _, cost := range []string{"0.000000", "-"} {
		local, _ := parse(strixLine(func(s *strixLineSpec) { s.provider, s.model, s.cost = "ollama", "ollama/llama4", cost }))
		if local.EstimatedCost != 0 || local.Model != "llama4" {
			t.Errorf("a local runtime costs nothing: %+v", local)
		}
	}
	// A zero cost from elsewhere is estimated, here at the fallback's 3 / 15 / 0.3.
	if fallback, _ := parse(strixLine(func(s *strixLineSpec) { s.model, s.cost = "openai/unknown-model-x", "0.000000" })); math.Abs(fallback.EstimatedCost-0.17295) > 1e-12 {
		t.Errorf("fallback cost = %v", fallback.EstimatedCost)
	}
	if over, _ := parse(strixLine(func(s *strixLineSpec) { s.input, s.cached = "100", "150" })); over.CacheTokens != 100 || over.InputTokens != 0 {
		t.Errorf("no more cache than prompt: %+v", over)
	}
	if none, _ := parse(strixLine(func(s *strixLineSpec) { s.cached = "-" })); none.CacheTokens != 0 || none.InputTokens != 60_000 {
		t.Errorf("a provider that reports no cache: %+v", none)
	}

	// Lines that aren't a request's usage.
	for name, line := range map[string]string{
		"a failed attempt has no tokens": strixLine(func(s *strixLineSpec) {
			s.level, s.outcome, s.input, s.output, s.cached, s.tail = "WARNING", "error", "-", "-", "-", " error=RateLimitError: limit reached in=5 out=6"
		}),
		"a line cut short":       strings.TrimSuffix(strixLine(nil), " attempt=0"),
		"an empty request":       strixLine(func(s *strixLineSpec) { s.input, s.output, s.cached = "0", "0", "0" }),
		"a quoted request line":  "2026-12-18 09:20:00.000 DEBUG   example-com_1a2b - strix.tools.terminal: output: " + strixLine(nil),
		"another log line":       "2026-12-18 09:15:40.000 INFO    example-com_1a2b - strix.core.runner: LLM model resolved: openai/gpt-6.1-sol",
		"a time without seconds": strings.Replace(strixLine(nil), "09:15:42.250", "9:15:42.250 ", 1),
	} {
		if r, ok := parse(line); ok {
			t.Errorf("%s: %+v", name, r)
		}
	}
	if lastPathComponent("openai/zai-org/glm-5.3", strixUnknownModel) != "glm-5.3" || lastPathComponent("", strixUnknownModel) != "strix" {
		t.Error("LiteLLM's provider path is dropped")
	}
}

func TestCollectStrixFindsRunsAndReadsOnlyFinishedLines(t *testing.T) {
	root := t.TempDir()
	start := "2026-12-18 09:15:00.000 INFO    example-com_1a2b - strix.core.runner: Starting Strix scan example-com_1a2b"
	first := strixLine(nil)
	second := strixLine(func(s *strixLineSpec) {
		s.time, s.requestID, s.input, s.cached = "2026-12-18 09:15:50.500", "req_0002", "61000", "60000"
	})
	failed := strixLine(func(s *strixLineSpec) {
		s.level, s.outcome, s.input, s.output, s.cached, s.attempt, s.tail = "WARNING", "error", "-", "-", "-", "1", " error=Timeout: stream idle"
	})
	writeLines(t, filepath.Join(root, "app", "strix_runs", "example-com_1a2b", "strix.log"), start, first, failed, second)
	writeLines(t, filepath.Join(root, "app", "strix_runs", "example-com_1a2b", "run.json"), `{"run_name":"example-com_1a2b"}`)
	api := filepath.Join(root, "work", "api", "strix_runs", "api_3c4d", "strix.log")
	writeLines(t, api, strixLine(func(s *strixLineSpec) {
		s.time, s.run, s.requestID, s.agent = "2026-12-18 10:00:00.000", "api_3c4d", "req_0003", "e5f6a7b8"
	}))
	// A run folder copied somewhere else holds the same requests; too deep to be found by itself.
	writeLines(t, filepath.Join(root, "backup", "a", "b", "strix_runs", "example-com_1a2b", "strix.log"), start, first, second)
	writeLines(t, filepath.Join(root, ".hidden", "strix_runs", "x_0000", "strix.log"), first)
	writeLines(t, filepath.Join(root, "node_modules", "strix_runs", "x_0000", "strix.log"), first)

	folders := strixRunsFolders(root)
	want := []string{filepath.Join(root, "app", "strix_runs"), filepath.Join(root, "work", "api", "strix_runs")}
	if !slices.Equal(folders, want) {
		t.Fatalf("runs folders: %v, want %v", folders, want)
	}
	locations := []Location{
		{"Strix", kindStrix, folders[0]},
		{"Strix", kindStrix, folders[1]},
		{"Strix", kindStrix, filepath.Join(root, "backup")},
		{"Strix", kindStrix, api}, // already read
		{"Strix", kindStrix, filepath.Join(root, "missing")},
	}
	records, results := collect(locations, options{account: "Windows · TEST", prices: defaultPrices})
	if len(records) != 3 {
		t.Fatalf("three requests: the copy's are the same records; got %d: %+v", len(records), records)
	}
	// A record read twice counts for the location that read it last (the copy).
	if results[0].Files != 1 || results[1].Files != 1 || results[2].Files != 1 || results[2].Records != 2 || results[3].Files != 0 || !results[3].Found || results[4].Found {
		t.Errorf("results: %+v", results)
	}
	if !slices.Contains(commonLocations(root), Location{"Strix", kindStrix, filepath.Join(root, "strix_runs")}) ||
		!slices.Contains(commonLocations(root), Location{"Strix", kindStrix, folders[1]}) {
		t.Errorf("default locations: %+v", commonLocations(root))
	}

	// A line is read once its newline is written, even if it would parse before.
	next := strixLine(func(s *strixLineSpec) {
		s.time, s.run, s.requestID, s.attempt = "2026-12-18 10:00:30.000", "api_3c4d", "req_0004", "12"
	})
	file, err := os.OpenFile(api, os.O_APPEND|os.O_WRONLY, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer file.Close()
	if _, err = file.WriteString(strings.TrimSuffix(next, "2")); err != nil {
		t.Fatal(err)
	}
	apiOnly := []Location{{"Strix", kindStrix, api}}
	if records, _ = collect(apiOnly, options{account: "Windows · TEST"}); len(records) != 1 {
		t.Errorf("a line without its newline waits, though `attempt=1` would parse: %+v", records)
	}
	if _, err = file.WriteString("2\r\n"); err != nil {
		t.Fatal(err)
	}
	records, _ = collect(apiOnly, options{account: "Windows · TEST"})
	if len(records) != 2 || !strings.HasSuffix(records[1].DedupeKey, "|12|req_0004") {
		t.Errorf("the finished line is read whole: %+v", records)
	}
}
