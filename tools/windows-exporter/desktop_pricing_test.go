//go:build desktop && windows

package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"slices"
	"testing"
)

func TestDesktopUpgradesPricingCatalogAfterLegacyRepair(t *testing.T) {
	db := testDB(t)
	saved := []Price{
		{toolCodex, "gpt-5.5", 5, 20, .5},
		{toolCodex, "gpt-5.4", 7, 20, .5}, // edited
		{"Hermes", "qwen4-max", 6, 12, 1}, // an existing cross-tool price
		{toolOpenCode, "GLM-5.4", 9, 15, 2},
	}
	if err := saveMeta(db, "pricing", saved); err != nil {
		t.Fatal(err)
	}
	if err := saveMeta(db, "fallback-costs-repaired", true); err != nil {
		t.Fatal(err)
	}
	record := func(id, model string, cost float64) Record {
		r := newRecord(toolCodex, "account", "hash", model, 1700000000, 1000000, 0, 0, 0, ptr(id), "sample")
		r.EstimatedCost = cost
		return r
	}
	writeLocal(t, db, record("astra", "gpt-6.3-astra", 3), record("reported", "gpt-6.3-astra", 4),
		record("edited", "gpt-5.4", 3), record("old", "gpt-5.5", 3),
		record("cross", "qwen4-max", 3), record("remote", "gpt-6.3-astra", 3),
		record("qualified", "minimax/MiniMax-M4-Highspeed", 3))
	if _, err := db.Exec("UPDATE usage SET sync_device='other-device' WHERE request_id='remote'"); err != nil {
		t.Fatal(err)
	}
	blocked := filepath.Join(t.TempDir(), "blocked")
	if err := os.WriteFile(blocked, nil, 0600); err != nil {
		t.Fatal(err)
	}
	if err := repairFallbackCosts(db, blocked); err == nil {
		t.Fatal("expected a backup error")
	}
	if prices, err := desktopPrices(db); err != nil || !slices.Equal(prices, saved) {
		t.Fatalf("failed migration changed prices: %v, %v", prices, err)
	}
	dir := t.TempDir()
	if err := repairFallbackCosts(db, dir); err != nil {
		t.Fatal(err)
	}
	files, err := filepath.Glob(filepath.Join(dir, "before-reprice-*.json"))
	if err != nil || len(files) != 1 {
		t.Fatal(files, err)
	}
	var b Backup
	raw, err := os.ReadFile(files[0])
	if err != nil || json.Unmarshal(raw, &b) != nil || !slices.Equal(b.Pricing, saved) || b.RecordCount != 7 {
		t.Fatalf("missing original price table or records in snapshot: %+v %v", b, err)
	}
	for id, expected := range map[string]float64{
		"astra": 8, "reported": 4, "edited": 3, "old": 3, "cross": 3, "remote": 3, "qualified": 1.6,
	} {
		var got float64
		if err := db.QueryRow("SELECT cost FROM usage WHERE request_id=?", id).Scan(&got); err != nil || got != expected {
			t.Errorf("%s: got %g, expected %g (%v)", id, got, expected, err)
		}
	}
	prices, err := desktopPrices(db)
	if err != nil || prices[0].OutputPerMillion != 30 || !slices.Equal(prices[1:4], saved[1:]) {
		t.Fatalf("incorrect price correction: %v (%v)", prices, err)
	}
	for _, p := range prices {
		if p.Model == "gpt-5.4-mini" || p.Model == "glm-5.4" || (p.Tool == toolOpenCode && p.Model == "qwen4-max") {
			t.Errorf("overrode a custom price or restored a deleted default: %+v", p)
		}
	}
	// A later restore can remove an entry. The next launch must respect that.
	if err := saveMeta(db, "pricing", saved[1:]); err != nil {
		t.Fatal(err)
	}
	if err := repairFallbackCosts(db, blocked); err != nil {
		t.Fatal(err)
	}
	if got, err := desktopPrices(db); err != nil || !slices.Equal(got, saved[1:]) {
		t.Fatalf("catalog merged twice: %v (%v)", got, err)
	}
}

// A table saved at catalog 3 (Windows 1.1.25) gains Pi's rows, and nothing it deleted comes back.
func TestDesktopAddsPiPricesToATableSavedAtCatalog3(t *testing.T) {
	if !slices.Equal(catalogAdditions(0), slices.Concat(catalogV3, catalogV4)) || !slices.Equal(catalogAdditions(3), catalogV4) || len(catalogAdditions(4)) != 0 {
		t.Fatal("catalog additions per saved version")
	}
	db := testDB(t)
	saved := []Price{{toolCodex, "gpt-6.2-sol", 2, 10, .1}} // the user deleted catalog 3's rows
	for name, value := range map[string]any{"pricing": saved, "pricing-catalog-version": 3, "fallback-costs-repaired": true} {
		if err := saveMeta(db, name, value); err != nil {
			t.Fatal(err)
		}
	}
	record := func(id, model string, cost float64) Record {
		r := newRecord(toolPi, "account", "local-pi", model, 1700000000, 1000000, 0, 0, 0, ptr(id), "sample")
		r.EstimatedCost = cost
		return r
	}
	writeLocal(t, db, record("fallback", "claude-opus-5.5", 3), record("reported", "claude-opus-5.5", 2.5), record("older", "gpt-6.2-sol", 3))
	dir := t.TempDir()
	if err := repairFallbackCosts(db, dir); err != nil {
		t.Fatal(err)
	}
	if prices, err := desktopPrices(db); err != nil || !slices.Equal(prices, slices.Concat(saved, catalogV4)) {
		t.Fatalf("Pi's rows are added after the saved ones: %v (%v)", prices, err)
	}
	// Only a newly priced model's fallback cost is repriced; Pi's own cost is kept.
	for id, expected := range map[string]float64{"fallback": 4, "reported": 2.5, "older": 3} {
		var got float64
		if err := db.QueryRow("SELECT cost FROM usage WHERE request_id=?", id).Scan(&got); err != nil || got != expected {
			t.Errorf("%s: got %g, expected %g (%v)", id, got, expected, err)
		}
	}
	var version int
	if err := readMeta(db, "pricing-catalog-version", &version); err != nil || version != 4 {
		t.Fatal(version, err)
	}
	if files, err := filepath.Glob(filepath.Join(dir, "before-reprice-*.json")); err != nil || len(files) != 1 {
		t.Fatal("a snapshot before repricing", files, err)
	}
}

func TestDesktopImplicitCatalogAfterLegacyRepair(t *testing.T) {
	db := testDB(t)
	if err := saveMeta(db, "fallback-costs-repaired", true); err != nil {
		t.Fatal(err)
	}
	r := newRecord(toolCodex, "account", "hash", "gpt-6.3-astra", 1700000000, 1000000, 0, 0, 0, ptr("local"), "sample")
	r.EstimatedCost = 3
	writeLocal(t, db, r)
	if err := repairFallbackCosts(db, t.TempDir()); err != nil {
		t.Fatal(err)
	}
	var cost float64
	if err := db.QueryRow("SELECT cost FROM usage").Scan(&cost); err != nil || cost != 8 {
		t.Fatal(cost, err)
	}
}
