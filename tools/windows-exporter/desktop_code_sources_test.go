//go:build desktop && windows

package main

import (
	"database/sql"
	"encoding/json"
	"math"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"testing"
)

func writeMiniMaxSession(t *testing.T, home, session string, messages ...string) {
	t.Helper()
	dir := filepath.Join(home, "v2", "sessions", "2026", "12", "08", "17-27-46-"+session)
	writeLines(t, filepath.Join(dir, "manifest.json"), `{"sessionId":"`+session+`"}`)
	writeLines(t, filepath.Join(dir, "messages.jsonl"), messages...)
}

func miniMaxUsageDB(t *testing.T, home string) *sql.DB {
	t.Helper()
	dir := filepath.Join(home, "v2", "sqlite")
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	db, err := sql.Open("sqlite", filepath.Join(dir, miniMaxDBName))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	if _, err := db.Exec(`PRAGMA journal_mode=WAL;
		CREATE TABLE local_runtime_token_usage (
		id INTEGER PRIMARY KEY, session_id TEXT, ts INTEGER, model TEXT, input_tokens INTEGER,
		output_tokens INTEGER, reasoning_tokens INTEGER, cache_read_tokens INTEGER, cache_write_tokens INTEGER, cost_usd REAL)`); err != nil {
		t.Fatal(err)
	}
	return db
}

func TestWindowsDiscoversAndCombinesCodeClients(t *testing.T) {
	home, roaming := t.TempDir(), t.TempDir()
	t.Setenv("USERPROFILE", home)
	t.Setenv("APPDATA", roaming)
	t.Setenv("LOCALAPPDATA", t.TempDir())
	for _, k := range []string{"CODEX_HOME", "CLAUDE_CONFIG_DIR", "XDG_DATA_HOME", "PI_CODING_AGENT_DIR", "PI_CODING_AGENT_SESSION_DIR"} {
		t.Setenv(k, "")
	}
	cli, legacyCLI, gui := t.TempDir(), t.TempDir(), filepath.Join(home, "kimi-gui")
	t.Setenv("KIMI_CODE_HOME", cli)
	t.Setenv("KIMI_SHARE_DIR", legacyCLI)
	writeLines(t, filepath.Join(roaming, "kimi-code-app", "runtime-environment.json"),
		`{"enabled":true,"overrides":{"KIMI_CODE_HOME":"~/kimi-gui"}}`)
	wire := func(root string, lines ...string) {
		writeLines(t, filepath.Join(root, "sessions", "project", "session", "wire.jsonl"), lines...)
	}
	shared := kimiUsageLine("main", 1796750000000, 10, 5, 4, 1)
	wire(filepath.Join(home, ".kimi-code"), shared)
	wire(cli, shared, kimiUsageLine("main", 1796750001000, 20, 2, 0, 0))
	wire(gui, kimiUsageLine("main", 1796750002000, 30, 3, 0, 0))
	wire(filepath.Join(roaming, "kimi-desktop", "daimon-share", "daimon", "runtime", "kimi-code", "home"),
		kimiUsageLine("main", 1796750003000, 40, 4, 0, 0))
	status := `{"type":"StatusUpdate","payload":{"message_id":"old-a","context_tokens":99999,"token_usage":{"input_other":50,"output":5,"input_cache_read":2,"input_cache_creation":3}}}`
	wire(legacyCLI, `{"timestamp":1796750004.123456,"message":{"type":"SubagentEvent","payload":{"agent_id":"research","event":`+status+`}}}`)
	wire(filepath.Join(home, ".kimi"), `{"timestamp":1796750004.123457,"message":`+status+`}`,
		`{"timestamp":1796750005,"message":{"type":"StatusUpdate","payload":{"context_tokens":99999}}}`)

	desktop, cliProfile, named := filepath.Join(home, ".minimax"), t.TempDir(), filepath.Join(home, ".minimax-work")
	t.Setenv("MINIMAX_DATA_DIR", cliProfile)
	message := `{"role":"assistant","id":"reply-1","timestamp":1796750000000,"model":"MiniMax-M3","usage":{"input":50,"output":4,"reasoning":1,"cacheRead":3,"cacheWrite":2,"cache":{"read":3,"write":2}}}`
	miniMaxFixture(t, filepath.Join(desktop, "v2", "sqlite", miniMaxDBName), [2]string{"desktop", message})
	writeMiniMaxSession(t, desktop, "desktop", `{"message_id":"msg-1","turn_id":"turn-1","message":`+message+`}`)
	runtimeDB := miniMaxUsageDB(t, desktop)
	if _, err := runtimeDB.Exec(`INSERT INTO local_runtime_token_usage VALUES
		(1,'desktop',1796750000000,'minimax/MiniMax-M3',50,4,1,3,2,0.12),
		(2,'desktop',1796750001000,'minimax/MiniMax-M3',10,2,0,0,0,NULL)`); err != nil {
		t.Fatal(err)
	}
	writeMiniMaxSession(t, cliProfile, "cli",
		`{"message_id":"msg-2","turn_id":"turn-2","message":{"role":"assistant","timestamp":1796750002000,"model":"MiniMax-M3","usage":{"input":20,"output":3,"cacheRead":0,"cache":{"read":99}}}}`)
	profileDB := miniMaxUsageDB(t, named)
	if _, err := profileDB.Exec(`INSERT INTO local_runtime_token_usage VALUES
		(1,'named',1796750003000,NULL,7,2,0,0,0,NULL),
		(2,'named',1796750003000,NULL,7,2,0,0,0,NULL)`); err != nil {
		t.Fatal(err)
	}
	d := &Desktop{db: testDB(t)}
	check := func(full bool) {
		t.Helper()
		report, err := d.Refresh(full)
		if err != nil {
			t.Fatal(err)
		}
		for _, source := range report.Sources {
			if source.Error != "" {
				t.Fatal(source)
			}
		}
		o, err := d.Overview(Filter{Range: "all"})
		if err != nil || len(o.Distribution) != 2 {
			t.Fatalf("overview: %+v, %v", o, err)
		}
		for tool, want := range map[string]struct{ requests, tokens int64 }{
			toolKimiCode: {5, 179}, toolMiniMaxCode: {5, 113},
		} {
			o, err := d.Overview(Filter{Range: "all", Source: tool})
			if err != nil || o.Totals.Requests != want.requests || o.Totals.Total != want.tokens {
				t.Fatalf("%s totals: %+v, %v", tool, o.Totals, err)
			}
		}
	}
	check(false)
	check(false)
	// The runtime migrates one history to disk and backfills a native ID for a different
	// usage row that the dashboard already knows. Both calls keep their original identity.
	if _, err := runtimeDB.Exec(`DELETE FROM local_runtime_pi_history_rows;
		INSERT INTO local_runtime_pi_history_rows(session_id,role,created_at_ms,data_json)
		VALUES('desktop','assistant',1796750001000,'{"id":"reply-2","role":"assistant","model":"MiniMax-M3","usage":{"input":10,"output":2}}')`); err != nil {
		t.Fatal(err)
	}
	check(false)
	check(true)
	var cost float64
	if err := d.db.QueryRow("SELECT cost FROM usage WHERE dedupe=?", "MiniMaxCode::request::desktop#reply-1").Scan(&cost); err != nil || cost != 0.12 {
		t.Fatalf("original reply's key and runtime cost: %v, %v", cost, err)
	}
}

// Pi keeps one log per session under %USERPROFILE%\.pi\agent\sessions, or wherever settings.json
// moves them. A fork's copy of its parent's entries counts once, and a summary takes the session's
// model. The fixtures are TokenScopeCore's (`piAdapterCountsForksOnceAndResumesWithTheModel`).
func TestWindowsDiscoversPiSessions(t *testing.T) {
	home, moved := t.TempDir(), t.TempDir()
	t.Setenv("USERPROFILE", home)
	t.Setenv("APPDATA", t.TempDir())
	t.Setenv("LOCALAPPDATA", t.TempDir())
	for _, k := range []string{"CODEX_HOME", "CLAUDE_CONFIG_DIR", "XDG_DATA_HOME", "KIMI_CODE_HOME", "KIMI_SHARE_DIR", "MINIMAX_DATA_DIR", "MAVIS_DATA_DIR", "PI_CODING_AGENT_DIR", "PI_CODING_AGENT_SESSION_DIR"} {
		t.Setenv(k, "")
	}
	agent := filepath.Join(home, ".pi", "agent")
	settings, err := json.Marshal(map[string]string{"sessionDir": moved})
	if err != nil {
		t.Fatal(err)
	}
	writeLines(t, filepath.Join(agent, "settings.json"), string(settings))
	first, second := piReply(900, 1_797_069_602_000), piAssistantLine("claude-sonnet-5-5", "anthropic", 400, 120, 3_000, 0, "0", 1_797_069_610_000)
	compaction := `{"type":"compaction","id":"c0c0c0c0","parentId":"b2b2b2b2","timestamp":"2026-12-12T10:30:00.000Z","summary":"s","firstKeptEntryId":"b0b0b0b0","tokensBefore":90000,"usage":{"input":30000,"output":700,"cacheRead":0,"cacheWrite":0,"totalTokens":30700,"cost":{"total":0.08}}}`
	writeLines(t, filepath.Join(agent, "sessions", "--C--work-app--", "2026-12-12T10-00-00-000Z_parent-0001.jsonl"), first, second, compaction)
	writeLines(t, filepath.Join(moved, "2026-12-12T11-00-00-000Z_fork-0002.jsonl"), first, second, piReply(77, 1_797_073_200_000))
	d := &Desktop{db: testDB(t)}
	for i, full := range []bool{false, false, true} {
		report, err := d.Refresh(full)
		if err != nil {
			t.Fatal(err)
		}
		found := 0
		for _, source := range report.Sources {
			if source.Error != "" {
				t.Fatal(source)
			}
			if source.Name == "Pi" && source.Found {
				found++
			}
		}
		if found != 2 || (i == 1) != (report.Skipped == 2) {
			t.Fatalf("pass %d: both Pi folders are read, and unchanged logs skipped: %+v", i, report)
		}
		o, err := d.Overview(Filter{Range: "all", Source: toolPi})
		// 4,020 + 3,520 + 30,700 + 3,197 tokens: Pi's own cost for the summary, claude-opus-5-5 and
		// claude-sonnet-5-5 list prices for the replies.
		cost := 0.08 + (900*4+120*20+3_000*0.2)/1e6 + (400*2+120*10+3_000*0.1)/1e6 + (77*4+120*20+3_000*0.2)/1e6
		if err != nil || o.Totals.Requests != 4 || o.Totals.Total != 41_437 || math.Abs(o.Totals.Cost-cost) > 1e-9 {
			t.Fatalf("pass %d: Pi totals: %+v, %v", i, o.Totals, err)
		}
	}
	var model string
	if err := d.db.QueryRow("SELECT model FROM usage WHERE dedupe=?", "Pi::request::compaction|1797071400000|30000|700|0|0").Scan(&model); err != nil || model != "claude-sonnet-5-5" {
		t.Fatalf("the summary takes the session's model: %q, %v", model, err)
	}
}

func TestDesktopToolFiltersBeforeFirstUsage(t *testing.T) {
	d := &Desktop{db: testDB(t)}
	state, err := d.State()
	if err != nil {
		t.Fatal(err)
	}
	for kind, want := range map[locationKind]SourceType{
		8: {"Kimi Code", toolKimiCode}, 9: {"MiniMax Code", toolMiniMaxCode}, 10: {"Pi", toolPi}, 11: {"Strix", toolStrix}, // persisted source IDs
	} {
		if got := state.SourceTypes[kind]; got != want {
			t.Fatalf("data source choice %d: got %+v, want %+v", kind, got, want)
		}
	}
	for _, id := range []string{"", toolKimiCode, toolMiniMaxCode} {
		f := Filter{Range: "week", Source: id}
		o, err := d.Overview(f)
		if err != nil || len(o.Distribution) != 0 || o.Totals.Requests != 0 {
			t.Fatalf("empty overview for %q: %+v, %v", id, o, err)
		}
		choices := map[string]int{}
		for _, tool := range o.Tools {
			choices[tool]++
		}
		for _, source := range state.SourceTypes {
			if choices[source.Tool] != 1 {
				t.Fatalf("expected one filter choice for %q, got %v", source.Tool, o.Tools)
			}
		}
		rows, err := d.Details(f, 0)
		if err != nil || rows.Count != 0 {
			t.Fatalf("empty records for %q: %+v, %v", id, rows, err)
		}
	}
	// A tool imported from another platform is still selectable with a different filter active.
	writeLocal(t, d.db, newRecord("ImportedOnly", "account", "local", "model", 1700000000, 1, 0, 0, 0, ptr("imported"), "backup"))
	o, err := d.Overview(Filter{Range: "today", Source: toolKimiCode})
	if err != nil || !slices.Contains(o.Tools, "ImportedOnly") || len(o.Distribution) != 0 {
		t.Fatalf("imported tool choice: %+v, %v", o, err)
	}
}

func TestWindowsCodeDataDirectoryOverrides(t *testing.T) {
	home, roaming, alternate := t.TempDir(), t.TempDir(), t.TempDir()
	t.Setenv("APPDATA", roaming)
	t.Setenv("MINIMAX_DATA_DIR", "")
	t.Setenv("MAVIS_DATA_DIR", alternate)
	if dirs := miniMaxHomes(home); len(dirs) != 2 || dirs[0] != filepath.Join(home, ".minimax") || dirs[1] != alternate {
		t.Fatalf("default desktop home and alternate CLI home: %v", dirs)
	}
	t.Setenv("KIMI_CODE_HOME", "")
	t.Setenv("KIMI_SHARE_DIR", "")
	config := filepath.Join(roaming, "kimi-code-app", "runtime-environment.json")
	raw, err := json.Marshal(map[string]string{"KIMI_CODE_HOME": alternate})
	if err != nil {
		t.Fatal(err)
	}
	writeLines(t, config, string(raw))
	before := kimiCodeHomes(home)
	writeLines(t, config, `{"enabled":false,"overrides":`+string(raw)+`}`)
	after := kimiCodeHomes(home)
	if len(before) != len(after)+1 || before[len(before)-1] != alternate {
		t.Fatalf("legacy desktop setting / disabled override: %v / %v", before, after)
	}
}

//
// Each tool's desktop app and CLI are read as one tool. The fixtures follow the runtimes' own
// formats: Kimi Code's `usage.record` wire lines and MiniMax Code's pi-history message rows.

func kimiUsageLine(agent string, millis int64, input, output, cacheRead, cacheWrite int) string {
	return `{"type":"usage.record","agentId":"` + agent + `","model":"kimi-k2.7-code","usage":{"inputOther":` +
		strconv.Itoa(input) + `,"output":` + strconv.Itoa(output) + `,"inputCacheRead":` + strconv.Itoa(cacheRead) +
		`,"inputCacheCreation":` + strconv.Itoa(cacheWrite) + `},"usageScope":"turn","time":` + strconv.FormatInt(millis, 10) + `}`
}

func TestKimiCodeParser(t *testing.T) {
	r, ok := parseKimiLine([]byte(kimiUsageLine("main", 1_796_750_002_000, 1200, 80, 9000, 0)), `C:\Users\me\.kimi-code\sessions\p\s\wire.jsonl`, "acct", desktopDefaultPrices)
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
		{"Kimi Code", kindKimi, cli},
		{"Kimi Code", kindKimi, filepath.Join(cli, "sessions")}, // the same logs: read once
		{"Kimi Code", kindKimi, desktop},
		{"Kimi Code", kindKimi, filepath.Join(root, "missing")},
	}
	records, results := collect(locations, options{account: "Windows · TEST", prices: desktopDefaultPrices, desktop: &desktopScanState{miniMaxIDs: map[string]string{}}})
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
		{"MiniMax Code", kindMiniMax, filepath.Join(root, ".minimax")},
		{"MiniMax Code", kindMiniMax, empty},
		{"MiniMax Code", kindMiniMax, filepath.Join(root, "missing")},
	}, options{account: "Windows · TEST", prices: desktopDefaultPrices, desktop: &desktopScanState{miniMaxIDs: map[string]string{}}})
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
	if db, found, err := miniMaxHistoryDatabase(filepath.Join(root, ".minimax", "v2", "sqlite")); err != nil || !found || db != filepath.Join(root, ".minimax", "v2", "sqlite", "runtime-state.sqlite") {
		t.Errorf("the database resolves from its sqlite folder: %q %v %v", db, found, err)
	}
	if _, found, err := miniMaxHistoryDatabase(filepath.Join(root, "nope")); err != nil || found {
		t.Errorf("a folder without a database is not found and no error: %v %v", found, err)
	}
}
