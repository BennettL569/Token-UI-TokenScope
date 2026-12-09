package main

import (
	"database/sql"
	"encoding/json"
	"math"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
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

// MARK: - Kimi Code and MiniMax Code
//
// Each tool's desktop app and CLI are read as one tool. The fixtures follow the runtimes' own
// formats: Kimi Code's `usage.record` wire lines and MiniMax Code's pi-history message rows.

func kimiUsageLine(agent string, millis int64, input, output, cacheRead, cacheWrite int) string {
	return `{"type":"usage.record","agentId":"` + agent + `","model":"kimi-k2.7-code","usage":{"inputOther":` +
		strconv.Itoa(input) + `,"output":` + strconv.Itoa(output) + `,"inputCacheRead":` + strconv.Itoa(cacheRead) +
		`,"inputCacheCreation":` + strconv.Itoa(cacheWrite) + `},"usageScope":"turn","time":` + strconv.FormatInt(millis, 10) + `}`
}

func TestKimiCodeParser(t *testing.T) {
	r, ok := parseKimiLine([]byte(kimiUsageLine("main", 1_796_750_002_000, 1200, 80, 9000, 0)), `C:\Users\me\.kimi-code\sessions\p\s\wire.jsonl`, "acct", defaultPrices)
	if !ok {
		t.Fatal("no record")
	}
	if r.Source != toolKimiCode || r.InputTokens != 1200 || r.OutputTokens != 80 || r.CacheTokens != 9000 || r.CacheCreationTokens != 0 || r.Model != "kimi-k2.7-code" {
		t.Errorf("unexpected record: %+v", r)
	}
	if r.APIKeyHash != "local-kimi-code" || r.AccountID != "acct" || *r.RequestID != "main#1796750002000#kimi-k2.7-code#1200#80#9000" || r.DedupeKey != "KimiCode::request::main#1796750002000#kimi-k2.7-code#1200#80#9000" {
		t.Errorf("unexpected identity: %+v", r)
	}
	if math.Abs(r.Timestamp-1_796_750_002) > 1e-6 {
		t.Errorf("a JavaScript timestamp in milliseconds should become seconds, got %v", r.Timestamp)
	}
	if math.Abs(r.EstimatedCost-(1200*0.95/1e6+80*4/1e6+9000*0.19/1e6)) > 1e-12 {
		t.Errorf("cost at the kimi-k2.7-code list price = %v", r.EstimatedCost)
	}
	if cache, _ := parseKimiLine([]byte(kimiUsageLine("explorer", 5, 300, 40, 0, 100)), "w", "acct", nil); cache.CacheTokens != 100 || cache.CacheCreationTokens != 100 {
		t.Errorf("cache creation is both cache and cache creation: %+v", cache)
	}
	if unnamed, _ := parseKimiLine([]byte(`{"type":"usage.record","agentId":"main","usage":{"inputOther":1,"output":1},"time":7}`), "w", "acct", nil); unnamed.Model != "kimi-code" || *unnamed.RequestID != "main#7#kimi-code#1#1#0" {
		t.Errorf("a record without a model: %+v", unnamed)
	}
	for name, line := range map[string]string{
		"a call without usage":       kimiUsageLine("main", 9, 0, 0, 0, 0),
		"a record without a time":    `{"type":"usage.record","agentId":"main","usage":{"inputOther":5,"output":5}}`,
		"a negative time":            `{"type":"usage.record","agentId":"main","usage":{"inputOther":5,"output":5},"time":-1}`,
		"another record type":        `{"type":"context.append_loop_event","usage":{"inputOther":5,"output":5},"time":9}`,
		"usage that isn't an object": `{"type":"usage.record","agentId":"main","usage":7,"time":9}`,
		"not json":                   `{"type":"usage.record","agentId":"main","usage":{`,
	} {
		if _, ok := parseKimiLine([]byte(line), "w", "acct", nil); ok {
			t.Errorf("%s must be skipped", name)
		}
	}
}

func TestKimiCodeCLIAndDesktopAreOneTool(t *testing.T) {
	root := t.TempDir()
	cli, desktop := filepath.Join(root, ".kimi-code"), filepath.Join(root, "kimi-desktop-home")
	writeLines(t, filepath.Join(cli, "sessions", "wd_project_1", "sess_a", "wire.jsonl"),
		`{"type":"metadata","protocol_version":"1.5","created_at":1796750000000,"min_protocol_version":"1.5"}`,
		`{"type":"context.append_message","agentId":"main","message":{"role":"user","id":"u1","content":[{"type":"text","text":"usage.record"}]},"time":1796750001000}`,
		kimiUsageLine("main", 1_796_750_002_000, 1200, 80, 9000, 0),
		kimiUsageLine("main", 1_796_750_003_000, 0, 0, 0, 0),
	)
	writeLines(t, filepath.Join(cli, "sessions", "wd_project_1", "sess_a", "agents", "explorer", "wire.jsonl"),
		kimiUsageLine("explorer", 1_796_750_002_500, 300, 40, 0, 100))
	// A forked session's log opens with a byte-for-byte copy of its parent's, then its own calls.
	writeLines(t, filepath.Join(cli, "sessions", "wd_project_1", "sess_fork", "wire.jsonl"),
		kimiUsageLine("main", 1_796_750_002_000, 1200, 80, 9000, 0),
		kimiUsageLine("main", 1_796_750_009_000, 77, 7, 10, 0))
	writeLines(t, filepath.Join(cli, "plugins", "managed", "wire.jsonl"), kimiUsageLine("main", 1, 1, 1, 0, 0))
	writeLines(t, filepath.Join(desktop, "sessions", "wd_other_2", "sess_d", "wire.jsonl"),
		kimiUsageLine("main", 1_796_750_010_000, 1000, 100, 500, 50))

	locations := []Location{
		{"Kimi Code", kindKimiCode, cli},
		{"Kimi Code", kindKimiCode, filepath.Join(cli, "sessions")}, // the same logs: read once
		{"Kimi Code", kindKimiCode, desktop},
		{"Kimi Code", kindKimiCode, filepath.Join(root, "missing")},
	}
	records, results := collect(locations, options{account: "Windows · TEST", prices: defaultPrices})
	want := []string{
		"KimiCode::request::main#1796750002000#kimi-k2.7-code#1200#80#9000",
		"KimiCode::request::explorer#1796750002500#kimi-k2.7-code#300#40#100",
		"KimiCode::request::main#1796750009000#kimi-k2.7-code#77#7#10",
		"KimiCode::request::main#1796750010000#kimi-k2.7-code#1000#100#550",
	}
	byKey := map[string]Record{}
	for _, r := range records {
		byKey[r.DedupeKey] = r
		if r.Source != toolKimiCode {
			t.Errorf("every record belongs to the one tool, got %q", r.Source)
		}
	}
	if len(records) != len(want) {
		t.Fatalf("got %d records, want %d: %v", len(records), len(want), keysOf(byKey))
	}
	for _, key := range want {
		if _, ok := byKey[key]; !ok {
			t.Errorf("missing %s (have %v)", key, keysOf(byKey))
		}
	}
	if fork := byKey["KimiCode::request::main#1796750009000#kimi-k2.7-code#77#7#10"]; fork.CacheTokens != 10 || fork.InputTokens != 77 {
		t.Errorf("the fork's own call is counted: %+v", fork)
	}
	if results[1].Files != 0 || !results[1].Found || results[3].Found || results[3].Err != nil {
		t.Errorf("an overlapping location reads nothing new; a missing home is not found: %+v", results)
	}
	if results[2].Files != 1 || results[0].Files != 3 {
		t.Errorf("the CLI home holds three logs (main, subagent, fork), the desktop one: %+v %+v", results[0], results[2])
	}
	if single, found, err := kimiWireLogs(filepath.Join(desktop, "sessions", "wd_other_2", "sess_d", "wire.jsonl")); err != nil || !found || len(single) != 1 {
		t.Errorf("one log file as a location: %v %v %v", single, found, err)
	}
	if _, found, err := kimiWireLogs(filepath.Join(root, "nope")); err != nil || found {
		t.Errorf("a missing location is not found and no error: %v %v", found, err)
	}
}

// miniMaxFixture creates a MiniMax Code runtime database with the given history rows.
func miniMaxFixture(t *testing.T, path string, rows ...[2]string) {
	t.Helper()
	os.MkdirAll(filepath.Dir(path), 0o755)
	writer, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	defer writer.Close()
	if _, err = writer.Exec("CREATE TABLE local_runtime_pi_history_rows (id INTEGER PRIMARY KEY AUTOINCREMENT, session_id TEXT NOT NULL, role TEXT, created_at_ms INTEGER NOT NULL, data_json TEXT NOT NULL)"); err != nil {
		t.Fatal(err)
	}
	for _, row := range rows {
		if _, err = writer.Exec("INSERT INTO local_runtime_pi_history_rows (session_id, role, created_at_ms, data_json) VALUES (?, ?, 0, ?)", row[0], "assistant", row[1]); err != nil {
			t.Fatal(err)
		}
	}
}

func TestMiniMaxCodeHistory(t *testing.T) {
	root := t.TempDir()
	miniMaxFixture(t, filepath.Join(root, ".minimax", "v2", "sqlite", "runtime-state.sqlite"),
		[2]string{"mvs_1", `{"id":"resp-1","role":"assistant","model":"MiniMax-M3.1-Flash","provider":"minimax","timestamp":1796750004351.137,"stopReason":"stop","usage":{"input":10300,"output":38,"reasoning":27,"cacheRead":2048,"cacheWrite":3,"cost":{"input":0.001545,"output":0.00231,"cacheRead":0.0000307,"cacheWrite":0.000000045,"total":0.0038857}}}`},
		[2]string{"mvs_1", `{"id":"resp-err","role":"assistant","model":"MiniMax-M3.1-Flash","timestamp":1796750005000,"stopReason":"error","usage":{"input":9999,"output":999}}`},
		[2]string{"mvs_1", `{"id":"u1","role":"user","timestamp":1796750001000,"content":[]}`},
		[2]string{"mvs_2", `{"id":"resp-2","role":"assistant","model":"MiniMax-M4","provider":"minimax","created_at":1796750010000,"stopReason":"stop","usage":{"total_tokens":500,"cache":{"read":10,"write":2}}}`},
		[2]string{"mvs_2", `{"id":"resp-3","role":"assistant","model":"minimax/MiniMax-M3","timestamp":1796750020000,"stopReason":"stop","usage":{"input":10,"output":5,"reasoning":0,"cost":{"total":0}}}`},
		[2]string{"mvs_2", `{"id":"resp-4","role":"assistant","model":"MiniMax-M3","usage":{"input":10,"output":5}}`},
		[2]string{"mvs_2", `{"id":"resp-5","role":"assistant","model":"MiniMax-M3","timestamp":1796750030000,"stopReason":"stop","usage":{"input":0,"output":0,"reasoning":0,"cacheRead":0,"cacheWrite":0}}`},
	)
	// A runtime without the history table (or a folder without a database) is simply empty.
	empty := filepath.Join(root, "old", "v2", "sqlite", "runtime-state.sqlite")
	os.MkdirAll(filepath.Dir(empty), 0o755)
	legacy, err := sql.Open("sqlite", empty)
	if err != nil {
		t.Fatal(err)
	}
	legacy.Close()

	records, results := collect([]Location{
		{"MiniMax Code", kindMiniMaxCode, filepath.Join(root, ".minimax")},
		{"MiniMax Code", kindMiniMaxCode, empty},
		{"MiniMax Code", kindMiniMaxCode, filepath.Join(root, "missing")},
	}, options{account: "Windows · TEST", prices: defaultPrices})
	byKey := map[string]Record{}
	for _, r := range records {
		byKey[r.DedupeKey] = r
	}
	if len(records) != 3 || results[0].Files != 1 || results[0].Records != 3 || results[1].Err != nil || results[1].Found || results[2].Found {
		t.Fatalf("got %d records: %+v (%+v)", len(records), records, results)
	}
	if r := byKey["MiniMaxCode::request::mvs_1#resp-1"]; r.Source != toolMiniMaxCode || r.Model != "minimax/MiniMax-M3.1-Flash" || r.InputTokens != 10300 || r.OutputTokens != 65 || r.CacheTokens != 2051 || r.CacheCreationTokens != 3 || r.EstimatedCost != 0.0038857 || r.APIKeyHash != "local-minimax-code" || math.Abs(r.Timestamp-1_796_750_004.351137) > 1e-6 {
		t.Errorf("reasoning joins output, cache reads and writes join cache, the runtime's cost wins: %+v", r)
	}
	if r := byKey["MiniMaxCode::request::mvs_2#resp-2"]; r.InputTokens != 500 || r.OutputTokens != 0 || r.CacheTokens != 12 || r.CacheCreationTokens != 2 || r.Model != "minimax/MiniMax-M4" || r.DedupeKey != "MiniMaxCode::request::mvs_2#resp-2" || math.Abs(r.EstimatedCost-(500*0.8/1e6+12*0.05/1e6)) > 1e-12 {
		t.Errorf("a reply that reports only total_tokens, with a nested cache, is estimated at its model's list price when it reports no cost: %+v", r)
	}
	if r := byKey["MiniMaxCode::request::mvs_2#resp-3"]; r.Model != "minimax/MiniMax-M3" || math.Abs(r.EstimatedCost-(10*0.3/1e6+5*1.2/1e6)) > 1e-15 {
		t.Errorf("a model already carrying its provider keeps its name; a zero cost is estimated: %+v", r)
	}
	if db, found, err := miniMaxDatabase(filepath.Join(root, ".minimax", "v2", "sqlite")); err != nil || !found || db != filepath.Join(root, ".minimax", "v2", "sqlite", "runtime-state.sqlite") {
		t.Errorf("the database resolves from its sqlite folder: %q %v %v", db, found, err)
	}
	if _, found, err := miniMaxDatabase(filepath.Join(root, "nope")); err != nil || found {
		t.Errorf("a folder without a database is not found and no error: %v %v", found, err)
	}
}