//go:build desktop && windows

package main

import (
	"database/sql"
	"encoding/json"
	"os"
	"path/filepath"
	"slices"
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
	for _, k := range []string{"CODEX_HOME", "CLAUDE_CONFIG_DIR", "XDG_DATA_HOME"} {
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

func TestDesktopToolFiltersBeforeFirstUsage(t *testing.T) {
	d := &Desktop{db: testDB(t)}
	state, err := d.State()
	if err != nil {
		t.Fatal(err)
	}
	for kind, want := range map[locationKind]SourceType{
		kindKimiCode: {"Kimi Code", toolKimiCode}, kindMiniMaxCode: {"MiniMax Code", toolMiniMaxCode},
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
