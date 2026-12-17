//go:build desktop

package main

import (
	"database/sql"
	"math"
	"slices"
	"strings"
)

// Desktop history keeps MiniMax's provider-qualified IDs. Price those IDs from
// the same defaults the standalone exporter uses for its unqualified records.
func withMiniMaxAliases(base []Price) []Price {
	prices := slices.Clone(base)
	for _, price := range base {
		if price.Tool == toolMiniMaxCode {
			price.Model = "minimax/" + price.Model
			prices = append(prices, price)
		}
	}
	return prices
}

var desktopDefaultPrices = withMiniMaxAliases(defaultPrices)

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

func sameRates(a, b Price) bool {
	return math.Abs(a.InputPerMillion-b.InputPerMillion) < 1e-9 &&
		math.Abs(a.OutputPerMillion-b.OutputPerMillion) < 1e-9 &&
		math.Abs(a.CachePerMillion-b.CachePerMillion) < 1e-9
}

// A restored table can omit defaults intentionally. Only merge this catalog's
// additions, and don't shadow a model already priced under a different tool.
func upgradeDesktopPrices(saved, additions []Price) []Price {
	prices := slices.Clone(saved)
	for i, p := range prices {
		if !slices.ContainsFunc(supersededDefaultPrices, func(old Price) bool {
			return old.Tool == p.Tool && old.Model == p.Model && sameRates(old, p)
		}) {
			continue
		}
		for _, current := range desktopDefaultPrices {
			if current.Tool == p.Tool && current.Model == p.Model {
				prices[i] = current
				break
			}
		}
	}
	for _, p := range additions {
		if !slices.ContainsFunc(saved, func(row Price) bool {
			return row.Model == p.Model || (row.Tool == p.Tool && strings.EqualFold(row.Model, p.Model))
		}) {
			prices = append(prices, p)
		}
	}
	return prices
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
			return sameRates(price, base)
		})
		if eligible, seen := models[price.Model]; !seen || eligible {
			models[price.Model] = unchanged
		}
	}
	return models
}

// pricingCatalogs are the rows each catalog version added (4: Pi). A saved table records the
// newest version it has merged under "pricing-catalog-version".
var pricingCatalogs = map[int][]Price{3: catalogV3, 4: catalogV4}

const pricingCatalogVersion = 4

// catalogAdditions are the rows of the catalog versions newer than `version`, oldest first.
func catalogAdditions(version int) []Price {
	var rows []Price
	for v := version + 1; v <= pricingCatalogVersion; v++ {
		rows = append(rows, pricingCatalogs[v]...)
	}
	return rows
}

func repairFallbackCosts(db *sql.DB, backupDir string) error {
	const migration = "fallback-costs-repaired"
	const catalogKey = "pricing-catalog-version"
	const catalogVersion = pricingCatalogVersion
	tx, err := db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var version int
	if err = readMeta(tx, catalogKey, &version); err != nil || version >= catalogVersion {
		return err
	}
	var repaired bool
	if err = readMeta(tx, migration, &repaired); err != nil {
		return err
	}
	var saved []Price
	if err = readMeta(tx, "pricing", &saved); err != nil {
		return err
	}
	additions := withMiniMaxAliases(catalogAdditions(version))
	prices := desktopDefaultPrices
	if saved != nil {
		prices = upgradeDesktopPrices(saved, additions)
	}
	eligible := modelsAtDefaultPrices(prices)
	if repaired {
		// 1.1.23 already checked older models. Leave those records alone, even
		// if a tool-reported cost happens to equal the generic fallback.
		newModels := map[string]bool{}
		for _, p := range additions {
			newModels[p.Model] = eligible[p.Model]
		}
		for _, p := range saved {
			delete(newModels, p.Model)
		}
		eligible = newModels
	}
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
	// Commit prices and both markers with the repairs. A failed safety
	// snapshot leaves the original table intact and the migration retryable.
	if saved != nil && !slices.Equal(saved, prices) {
		if err = saveMeta(tx, "pricing", prices); err != nil {
			return err
		}
	}
	if err = saveMeta(tx, catalogKey, catalogVersion); err != nil {
		return err
	}
	if err = saveMeta(tx, migration, true); err != nil {
		return err
	}
	return tx.Commit()
}
