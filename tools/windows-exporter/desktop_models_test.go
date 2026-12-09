//go:build desktop && windows

package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestDesktopModelNamesInHistory(t *testing.T) {
	t.Setenv("APPDATA", t.TempDir())
	db := testDB(t)
	tests := []struct{ source, raw, display string }{
		{toolKimiCode, "k3d1-agent", "K3.1 Pro"},
		{toolKimiCode, "k3-agent", "K3"},
		{toolKimiCode, "k2d8-preview", "K2.8 Preview"},
		{toolKimiCode, "k3-256k", "K3 256K"},
		{toolKimiCode, "k3.1-pro-highspeed", "K3.1 Pro Highspeed"},
		{toolKimiCode, "KIMI-CODE-PLAN-CN/K3", "K3"},
		{toolKimiCode, "kimi-k2.7-code", "K2.7 Code"},
		{toolKimiCode, "kimi-k2.7-code-highspeed", "K2.7 Code Highspeed"},
		{toolKimiCode, "kimi-for-coding", "Kimi for Coding"},
		{toolKimiCode, "moonshotai/kimi-k3.1-pro", "K3.1 Pro"},
		{toolKimiCode, "lab/k3-agent", "lab/k3-agent"},
		{toolMiniMaxCode, "minimax/MiniMax-M3.1-Flash", "MiniMax-M3.1-Flash"},
		{toolMiniMaxCode, "MiniMax-M4", "MiniMax-M4"},
		{toolMiniMaxCode, "minimax/minimax-m3.1-flash", "MiniMax-M3.1-Flash"},
		{toolMiniMaxCode, "MiniMax-CN/MiniMax-M2.7-highspeed", "MiniMax-M2.7-highspeed"},
		{toolMiniMaxCode, "minimax-coding-plan/MiniMax-M3.1-Flash-Preview", "MiniMax-M3.1-Flash-Preview"},
		{toolMiniMaxCode, "minimax-cn-coding-plan/MiniMax-M2.1", "MiniMax-M2.1"},
		{toolMiniMaxCode, "minimax/MiniMax-Future-Variant", "MiniMax-Future-Variant"},
		{toolMiniMaxCode, "custom/org/model", "custom/org/model"},
		{toolMiniMaxCode, "minimax/custom/model", "minimax/custom/model"},
		{toolMiniMaxCode, "custom/MiniMax-M3", "custom/MiniMax-M3"},
		{"ImportedTool", "k3d1-agent", "k3d1-agent"},
	}
	for i, tc := range tests {
		r := newRecord(tc.source, "test", "local", tc.raw, 1700000000+float64(i), 2, 1, 0, 0, ptr(tc.raw), "fixture")
		r.EstimatedCost = 0.125
		writeLocal(t, db, r)
	}
	page, err := details(db, Filter{Range: "all"}, 0)
	if err != nil || len(page.Rows) != len(tests) {
		t.Fatal(page, err)
	}
	for i, row := range page.Rows {
		tc := tests[len(tests)-1-i]
		if row.Model != tc.display || row.Cost != 0.125 {
			t.Errorf("%s %q: got %q, cost %g, want %q", tc.source, tc.raw, row.Model, row.Cost, tc.display)
		}
	}
	for search, count := range map[string]int{"3.1 pRo": 3, "K2.8 Preview": 1, "k3d1-agent": 1, "highspeed": 2} {
		f := Filter{Range: "all", Source: toolKimiCode, Search: search}
		page, err := details(db, f, 5)
		if err != nil || page.Count != count || len(page.Rows) != count || page.Page != 0 {
			t.Errorf("details search %q: %+v, %v", search, page, err)
		}
		o, err := overview(db, f, time.Now())
		if err != nil || o.Totals.Requests != int64(count) || o.Totals.Total != int64(3*count) {
			t.Errorf("overview search %q: %+v, %v", search, o.Totals, err)
		}
	}
	path := filepath.Join(t.TempDir(), "models.csv")
	if err := exportCSV(db, Filter{Range: "all", Source: toolMiniMaxCode, Search: "minimax/MiniMax-M3.1"}, path); err != nil {
		t.Fatal(err)
	}
	csv, err := os.ReadFile(path)
	if err != nil || !strings.Contains(string(csv), ",MiniMax-M3.1-Flash,") || strings.Contains(string(csv), "minimax/") {
		t.Fatalf("CSV with original ID filter: %q, %v", csv, err)
	}
	var raw string
	if err := db.QueryRow("SELECT model FROM usage WHERE source=? AND request_id=?", toolKimiCode, "k3d1-agent").Scan(&raw); err != nil || raw != "k3d1-agent" {
		t.Fatalf("stored model: %q, %v", raw, err)
	}
}

func TestKimiDesktopCatalogNames(t *testing.T) {
	roaming := t.TempDir()
	path := filepath.Join(roaming, "kimi-desktop", "kimi-agent", "kimi-work-models-cache.json")
	for _, invalid := range []bool{false, true} {
		if invalid {
			writeLines(t, path, "{")
		}
		if got := loadKimiDisplayNames(roaming)["k3d1-agent"]; got != "K3.1 Pro" {
			t.Fatalf("built-in name with invalid=%t: %q", invalid, got)
		}
	}
	writeLines(t, path, `{
		"older":{"fetchedAt":10,"models":[{"key":"runtime-id","displayName":"Old name"}]},
		"newer":{"fetchedAt":20,"moreModels":[
			{"key":"runtime-id","modelId":"API-ID","modelAlias":"agent-alias","displayName":"Catalog name","legacyIds":["retired-model"]},
			{"key":"k3-agent","displayName":" "}
		]}
	}`)
	got := loadKimiDisplayNames(roaming)
	for id, want := range map[string]string{
		"runtime-id": "Catalog name", "api-id": "Catalog name", "agent-alias": "Catalog name",
		"retired-model": "", "k3-agent": "K3",
	} {
		if got[id] != want {
			t.Errorf("catalog[%q] = %q, want %q", id, got[id], want)
		}
	}
}
