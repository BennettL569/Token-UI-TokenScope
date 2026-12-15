//go:build desktop

package main

import (
	"database/sql"
	"math"
	"slices"
)

// Desktop history keeps MiniMax's provider-qualified IDs. Price those IDs from
// the same defaults the standalone exporter uses for its unqualified records.
var desktopDefaultPrices = func() []Price {
	prices := slices.Clone(defaultPrices)
	for _, price := range defaultPrices {
		if price.Tool == toolMiniMaxCode {
			price.Model = "minimax/" + price.Model
			prices = append(prices, price)
		}
	}
	return prices
}()

func desktopPrices(q metaReader) ([]Price, error) {
	var prices []Price
	if err := readMeta(q, "pricing", &prices); err != nil {
		return nil, err
	}
	if prices == nil {
		return desktopDefaultPrices, nil
	}
	return prices, nil
}

// Match the Mac's tolerance for costs converted to floating point by a backup.
func repriceFallback(r Record, prices []Price) float64 {
	close := func(a, b float64) bool {
		return math.Abs(a-b) <= 1e-9*max(math.Abs(a), math.Abs(b))
	}
	if close(r.EstimatedCost, estimateCost(nil, r)) {
		cost := estimateCost(prices, r)
		if !close(cost, r.EstimatedCost) {
			return cost
		}
	}
	return r.EstimatedCost
}

// supersededDefaultPrices mirrors `UsageStore.supersededDefaultPricing`: default
// rows whose values were corrected since, at the values earlier versions shipped.
// A saved table may still hold them, and a row at one was not edited either.
var supersededDefaultPrices = []Price{
	{"CodeX", "gpt-5.5", 5, 20, 0.5},
	{"CodeX", "gpt-5.4", 5, 20, 0.5},
	{"CodeX", "gpt-5.4-mini", 0.5, 2, 0.1},
	{"Hermes", "gpt-5.5", 5, 20, 0.5},
	{"ZCode", "GLM-5.2", 0.6, 2.2, 0.11},
	{"ZCode", "GLM-5", 0.6, 2.2, 0.11},
}

// An edited row under any tool excludes the model because pricing can fall
// back to another tool's row for the same model. A row at a current or a
// superseded default is unedited.
func modelsAtDefaultPrices(prices []Price) map[string]bool {
	defaults := make(map[[2]string][]Price, len(desktopDefaultPrices))
	for _, price := range append(slices.Clone(desktopDefaultPrices), supersededDefaultPrices...) {
		key := [2]string{price.Tool, price.Model}
		defaults[key] = append(defaults[key], price)
	}
	models := make(map[string]bool)
	for _, price := range prices {
		unchanged := slices.ContainsFunc(defaults[[2]string{price.Tool, price.Model}], func(base Price) bool {
			return math.Abs(price.InputPerMillion-base.InputPerMillion) < 1e-9 &&
				math.Abs(price.OutputPerMillion-base.OutputPerMillion) < 1e-9 &&
				math.Abs(price.CachePerMillion-base.CachePerMillion) < 1e-9
		})
		if eligible, seen := models[price.Model]; !seen || eligible {
			models[price.Model] = unchanged
		}
	}
	return models
}

func repairFallbackCosts(db *sql.DB, backupDir string) error {
	const migration = "fallback-costs-repaired"
	tx, err := db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var done bool
	if err = readMeta(tx, migration, &done); err != nil || done {
		return err
	}
	prices, err := desktopPrices(tx)
	if err != nil {
		return err
	}
	eligible := modelsAtDefaultPrices(prices)
	rows, err := tx.Query("SELECT dedupe,source,model,input,output,cache,cost FROM usage WHERE sync_device IS NULL")
	if err != nil {
		return err
	}
	defer rows.Close()
	repairs := make(map[string]float64)
	for rows.Next() {
		var r Record
		if err = rows.Scan(&r.DedupeKey, &r.Source, &r.Model, &r.InputTokens, &r.OutputTokens, &r.CacheTokens, &r.EstimatedCost); err != nil {
			return err
		}
		if eligible[r.Model] {
			if cost := repriceFallback(r, prices); cost != r.EstimatedCost {
				repairs[r.DedupeKey] = cost
			}
		}
	}
	if err = rows.Err(); err != nil {
		return err
	}
	if len(repairs) > 0 {
		if err = safetyBackup(tx, backupDir, "reprice"); err != nil {
			return err
		}
		update, err := tx.Prepare("UPDATE usage SET cost=? WHERE dedupe=?")
		if err != nil {
			return err
		}
		defer update.Close()
		for key, cost := range repairs {
			if _, err = update.Exec(cost, key); err != nil {
				return err
			}
		}
	}
	if err = saveMeta(tx, migration, true); err != nil {
		return err
	}
	return tx.Commit()
}
