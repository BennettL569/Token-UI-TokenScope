//go:build desktop && windows

package main

import (
	"database/sql"
	"encoding/json"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"
)

func testDB(t *testing.T) *sql.DB {
	t.Helper()
	db, err := openDesktopDB(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	return db
}

func TestDesktopHistory(t *testing.T) {
	db := testDB(t)
	root := t.TempDir()
	path := filepath.Join(root, "session.jsonl")
	first := `{"type":"assistant","timestamp":"2026-01-01T12:00:00Z","message":{"id":"one","model":"demo","usage":{"input_tokens":10,"output_tokens":2,"cache_read_input_tokens":30,"cache_creation_input_tokens":3}}}`
	final := strings.Replace(first, `"output_tokens":2`, `"output_tokens":12`, 1)
	writeLines(t, path, first)
	locations := []Location{{"Claude Code", kindClaude, root}}
	scan := func(full bool) ScanReport {
		report, err := scanDesktop(db, locations, full)
		if err != nil {
			t.Fatal(err)
		}
		return report
	}
	if r := scan(false); r.Skipped != 0 || r.Sources[0].Records != 1 {
		t.Fatal(r)
	}
	if r := scan(false); r.Skipped != 1 || r.Sources[0].Records != 0 {
		t.Fatal(r)
	}
	writeLines(t, path, first, final)
	scan(false)
	if err := os.Remove(path); err != nil {
		t.Fatal(err)
	}
	scan(true)
	now := time.Date(2026, 1, 1, 13, 0, 0, 0, time.UTC)
	o, err := overview(db, Filter{Range: "today"}, now)
	if err != nil {
		t.Fatal(err)
	}
	if v := o.Totals; v.Requests != 1 || v.Total != 55 || v.Cache != 33 || v.Creation != 3 || o.Trend[12].Total != 55 || o.Budgets[0].Tokens != 55 {
		t.Fatal(o)
	}
	filtered, err := overview(db, Filter{Range: "week", Source: "CodeX"}, now)
	if err != nil || filtered.Totals.Total != 0 || filtered.Budgets[1].Tokens != 55 || len(filtered.Trend) != 7 {
		t.Fatal(filtered, err)
	}
	s, err := settings(db)
	if err != nil {
		t.Fatal(err)
	}
	s.Budgets[0].TokenLimit = 130
	if err = saveMeta(db, "settings", s); err != nil {
		t.Fatal(err)
	}
	backup := filepath.Join(t.TempDir(), "备份.json")
	if err = exportBackup(db, backup); err != nil {
		t.Fatal(err)
	}
	restored := testDB(t)
	n, err := importBackup(restored, backup, true)
	if err != nil || n != 1 {
		t.Fatal(n, err)
	}
	s, err = settings(restored)
	if err != nil || s.Budgets[0].TokenLimit != 130 {
		t.Fatal(s, err)
	}
	if n, err = importBackup(restored, backup, false); err != nil || n != 0 {
		t.Fatal(n, err)
	}
	rows, err := details(restored, Filter{Range: "all", Search: "dem"}, 100)
	if err != nil || rows.Count != 1 || rows.Page != 0 || rows.Rows[0].Output != 12 || rows.Rows[0].CacheRead != 30 {
		t.Fatal(rows, err)
	}
	csvPath := filepath.Join(t.TempDir(), "report.csv")
	if err = exportCSV(restored, Filter{Range: "all"}, csvPath); err != nil {
		t.Fatal(err)
	}
	raw, err := os.ReadFile(csvPath)
	if err != nil || strings.Contains(string(raw), root) || strings.Contains(string(raw), "Windows ·") || !strings.Contains(string(raw), "10,12,30,3,55,") {
		t.Fatalf("CSV: %s (%v)", raw, err)
	}
}

func TestDesktopRejectsInvalidImportAtomically(t *testing.T) {
	db := testDB(t)
	record := newRecord(toolCodex, "account", "hash", "model", 1700000000, 1, 2, 0, 0, ptr("one"), "sample")
	backup := newBackup([]Record{record}, time.Now())
	backup.Budgets = []Budget{{Period: "invalid"}}
	raw, _ := json.Marshal(backup)
	path := filepath.Join(t.TempDir(), "bad.json")
	if err := os.WriteFile(path, raw, 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := importBackup(db, path, true); err == nil {
		t.Fatal("accepted invalid budget")
	}
	var count int
	if err := db.QueryRow("SELECT count(*) FROM usage").Scan(&count); err != nil || count != 0 {
		t.Fatal(count, err)
	}
}

func TestDesktopImportRepricesFallbackBeforeRestoringSettings(t *testing.T) {
	db := testDB(t)
	prices := []Price{{toolCodex, "priced-here", 2, 10, 0.1}}
	if err := saveMeta(db, "pricing", prices); err != nil {
		t.Fatal(err)
	}
	fallback := newRecord(toolCodex, "account", "hash", "priced-here", 1700000000, 1000000, 0, 0, 0, ptr("fallback"), "sample")
	fallback.EstimatedCost = 3
	reported := fallback
	reported.DedupeKey = "reported"
	reported.EstimatedCost = 7
	unknown := fallback
	unknown.DedupeKey, unknown.Model = "unknown", "unpriced"
	backup := newBackup([]Record{fallback, reported, unknown}, time.Now())
	backup.Pricing = []Price{{toolCodex, "priced-here", 9, 20, 1}}
	path := filepath.Join(t.TempDir(), "fallback.json")
	if err := writeBackup(backup, path); err != nil {
		t.Fatal(err)
	}
	if n, err := importBackup(db, path, true); n != 3 || err != nil {
		t.Fatal(n, err)
	}
	if n, err := importBackup(db, path, false); n != 0 || err != nil {
		t.Fatal(n, err)
	}
	for key, want := range map[string]float64{fallback.DedupeKey: 2, reported.DedupeKey: 7, unknown.DedupeKey: 3} {
		var cost float64
		if err := db.QueryRow("SELECT cost FROM usage WHERE dedupe=?", key).Scan(&cost); err != nil || cost != want {
			t.Fatalf("%s: cost %v, want %v (%v)", key, cost, want, err)
		}
	}
	if saved, err := desktopPrices(db); err != nil || len(saved) != 1 || saved[0] != backup.Pricing[0] {
		t.Fatal(saved, err)
	}
}

func TestDesktopRepairsLocalFallbackHistoryOnceAfterSnapshot(t *testing.T) {
	db := testDB(t)
	prices := append([]Price{}, defaultPrices...)
	prices = append(prices, Price{toolOpenCode, "gpt-5.4", 9, 20, 1})
	if err := saveMeta(db, "pricing", prices); err != nil {
		t.Fatal(err)
	}
	local := newRecord(toolCodex, "account", "hash", "gpt-5.5", 1700000000, 1000000, 0, 0, 0, ptr("local"), "sample")
	local.EstimatedCost = 3
	mirrored := local
	mirrored.DedupeKey = "mirrored"
	edited := local
	edited.DedupeKey, edited.Model = "edited", "gpt-5.4"
	reported := local
	reported.DedupeKey, reported.EstimatedCost = "reported", 7
	tx, err := db.Begin()
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback()
	if _, err = putRecords(tx, []Record{local, edited, reported}, false); err != nil {
		t.Fatal(err)
	}
	if _, err = putRecordsAs(tx, []Record{mirrored}, false, "remote-device"); err != nil {
		t.Fatal(err)
	}
	if err = tx.Commit(); err != nil {
		t.Fatal(err)
	}
	assertCost := func(key string, want float64) {
		t.Helper()
		var cost float64
		if err := db.QueryRow("SELECT cost FROM usage WHERE dedupe=?", key).Scan(&cost); err != nil || cost != want {
			t.Fatalf("%s: cost %v, want %v (%v)", key, cost, want, err)
		}
	}
	blocked := filepath.Join(t.TempDir(), "blocked")
	if err = os.WriteFile(blocked, nil, 0600); err != nil {
		t.Fatal(err)
	}
	if err = repairFallbackCosts(db, blocked); err == nil {
		t.Fatal("repair ran without a safety snapshot")
	}
	assertCost(local.DedupeKey, 3)
	backupDir := t.TempDir()
	if err = repairFallbackCosts(db, backupDir); err != nil {
		t.Fatal(err)
	}
	assertCost(local.DedupeKey, 5)
	assertCost(mirrored.DedupeKey, 3)
	assertCost(edited.DedupeKey, 3)
	assertCost(reported.DedupeKey, 7)
	files, err := filepath.Glob(filepath.Join(backupDir, "before-reprice-*.json"))
	if err != nil || len(files) != 1 {
		t.Fatal(files, err)
	}
	raw, err := os.ReadFile(files[0])
	if err != nil {
		t.Fatal(err)
	}
	var snapshot Backup
	if err = json.Unmarshal(raw, &snapshot); err != nil || snapshot.RecordCount != 4 {
		t.Fatal(snapshot, err)
	}
	for _, record := range snapshot.Records {
		if record.DedupeKey == local.DedupeKey && record.EstimatedCost != 3 {
			t.Fatalf("snapshot captured revised cost: %v", record.EstimatedCost)
		}
	}
	if _, err = db.Exec("UPDATE usage SET cost=3 WHERE dedupe=?", local.DedupeKey); err != nil {
		t.Fatal(err)
	}
	if err = repairFallbackCosts(db, blocked); err != nil {
		t.Fatal(err)
	}
	assertCost(local.DedupeKey, 3)
}

func TestDesktopExtraAdapters(t *testing.T) {
	root := t.TempDir()
	claw := filepath.Join(root, "agents", "agent", "sessions", "one.jsonl")
	writeLines(t, claw, `{"ts":"2026-11-30T10:00:00Z","id":"one","data":{"messagesSnapshot":[{"usage":{"input":10,"output":2,"cacheRead":20,"cacheWrite":3,"cost":{"total":0.45}}}]}}`)
	zcode := filepath.Join(root, "rollout", "model-io-1.jsonl")
	line := `{"type":"model_io","completedAt":"2026-11-30T10:00:00Z","requestId":"one","attempt":1,"response":{"usage":{"inputTokens":24,"outputTokens":2,"cacheReadTokens":20,"cacheWriteTokens":1}}}`
	writeLines(t, zcode, line, strings.Replace(line, `"attempt":1`, `"attempt":2`, 1))
	hermes := filepath.Join(root, "state.db")
	db, err := sql.Open("sqlite", hermes)
	if err != nil {
		t.Fatal(err)
	}
	_, err = db.Exec(`CREATE TABLE sessions(id,model,billing_provider,started_at,ended_at,input_tokens,output_tokens,reasoning_tokens,cache_read_tokens,cache_write_tokens,estimated_cost_usd);
        CREATE TABLE messages(session_id,timestamp);
        INSERT INTO sessions VALUES('id','model',NULL,1,2,10,2,1,20,3,0.54);
        INSERT INTO messages VALUES('id',4);`)
	db.Close()
	if err != nil {
		t.Fatal(err)
	}
	records, reports := collect([]Location{{"OpenClaw", kindOpenClaw, filepath.Join(root, "agents")}, {"ZCode", kindZCode, filepath.Dir(zcode)}, {"Hermes", kindHermes, hermes}}, options{prices: defaultPrices})
	if len(records) != 4 {
		t.Fatal(records, reports)
	}
	for _, r := range records {
		switch r.Source {
		case "Hermes":
			if r.Timestamp != 4 || r.EstimatedCost != 0.54 || r.OutputTokens != 3 {
				t.Fatal(r)
			}
		case "OpenClaw":
			if r.EstimatedCost != 0.45 || r.CacheTokens != 23 {
				t.Fatal(r)
			}
		case "ZCode":
			if r.InputTokens != 3 || r.CacheTokens != 21 {
				t.Fatal(r)
			}
		}
	}
}

// A tool's desktop app and CLI are one tool in the overview, however many locations read them.
func TestDesktopCountsKimiCodeAndMiniMaxCodeAsOneToolEach(t *testing.T) {
	db := testDB(t)
	root := t.TempDir()
	cli, desktop := filepath.Join(root, ".kimi-code"), filepath.Join(root, "kimi-desktop-home")
	writeLines(t, filepath.Join(cli, "sessions", "wd_p", "s1", "wire.jsonl"), kimiUsageLine("main", 1_796_750_002_000, 1200, 80, 9000, 0))
	writeLines(t, filepath.Join(desktop, "sessions", "wd_p", "s2", "wire.jsonl"), kimiUsageLine("main", 1_796_750_010_000, 1000, 100, 500, 50))
	minimax := filepath.Join(root, ".minimax")
	miniMaxFixture(t, filepath.Join(minimax, "v2", "sqlite", "runtime-state.sqlite"),
		[2]string{"mvs_1", `{"id":"resp-1","role":"assistant","model":"MiniMax-M3.1-Flash","provider":"minimax","timestamp":1796750004351,"stopReason":"stop","usage":{"input":10300,"output":38,"reasoning":27,"cacheRead":2048}}`})
	locations := []Location{
		{"Kimi Code", kindKimi, cli},
		{"Kimi Code", kindKimi, desktop},
		{"MiniMax Code", kindMiniMax, minimax},
	}
	scan := func() ScanReport {
		report, err := scanDesktop(db, locations, false)
		if err != nil {
			t.Fatal(err)
		}
		return report
	}
	if report := scan(); report.Sources[0].Name != "Kimi Code" || report.Sources[0].Records != 1 || report.Sources[1].Records != 1 || report.Sources[2].Name != "MiniMax Code" || report.Sources[2].Records != 1 || report.Skipped != 0 {
		t.Fatalf("first scan: %+v", report)
	}
	// The unchanged logs are skipped on the next scan; the SQLite source is asked again.
	if report := scan(); report.Skipped != 2 || report.Sources[2].Records != 1 || report.Sources[0].Records != 0 {
		t.Fatalf("second scan: %+v", report)
	}
	o, err := overview(db, Filter{Range: "all"}, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	if len(o.Distribution) != 2 {
		t.Fatalf("expected two tools with usage: %+v", o.Distribution)
	}
	kimi := o.Distribution[0]
	if kimi.Source == toolMiniMaxCode {
		kimi = o.Distribution[1]
	}
	if kimi.Source != toolKimiCode || kimi.Requests != 2 || kimi.Total != (1200+80+9000)+(1000+100+550) {
		t.Errorf("the CLI's and the desktop app's usage add up under one tool: %+v", kimi)
	}
	if filtered, err := overview(db, Filter{Range: "all", Source: toolKimiCode}, time.Now()); err != nil || filtered.Totals.Requests != 2 {
		t.Errorf("the tool filter covers both: %+v %v", filtered.Totals, err)
	}
}

func TestModelsAtDefaultPricesAcceptsSupersededDefaults(t *testing.T) {
	prices := slices.Clone(desktopDefaultPrices)
	i := slices.IndexFunc(prices, func(p Price) bool { return p.Tool == "CodeX" && p.Model == "gpt-5.5" })
	if i < 0 || !modelsAtDefaultPrices(prices)["gpt-5.5"] {
		t.Fatalf("an unedited default row counts")
	}
	prices[i].OutputPerMillion = 20
	if !modelsAtDefaultPrices(prices)["gpt-5.5"] {
		t.Errorf("a row an earlier version seeded at a since-corrected price is still a default")
	}
	prices[i].OutputPerMillion = 25
	if modelsAtDefaultPrices(prices)["gpt-5.5"] {
		t.Errorf("any other value is an edit")
	}
}
