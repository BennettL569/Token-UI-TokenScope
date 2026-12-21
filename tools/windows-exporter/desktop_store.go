//go:build desktop

package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"maps"
	"os"
	"path/filepath"
	"strings"
	"time"
)

const desktopSchema = `
CREATE TABLE IF NOT EXISTS usage (
  dedupe TEXT PRIMARY KEY, id TEXT NOT NULL, source TEXT NOT NULL, account TEXT NOT NULL,
  key_hash TEXT NOT NULL, model TEXT NOT NULL, ts REAL NOT NULL, input INTEGER NOT NULL,
  output INTEGER NOT NULL, cache INTEGER NOT NULL, creation INTEGER NOT NULL, cost REAL NOT NULL,
  request_id TEXT, raw_source TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS usage_time ON usage(ts DESC, dedupe);
CREATE TABLE IF NOT EXISTS meta (name TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS sync_outbox (name TEXT PRIMARY KEY, payload BLOB NOT NULL);
CREATE TABLE IF NOT EXISTS scanned_files (path TEXT PRIMARY KEY, size INTEGER NOT NULL, modified INTEGER NOT NULL);`

const usageFields = "dedupe,id,source,account,key_hash,model,ts,input,output,cache,creation,cost,request_id,raw_source"

func openDesktopDB(dir string) (*sql.DB, error) {
	if err := os.MkdirAll(dir, 0700); err != nil {
		return nil, err
	}
	db, err := sql.Open("sqlite", sqliteURI(filepath.Join(dir, "usage.sqlite"), "_pragma=busy_timeout(5000)&_pragma=journal_mode(WAL)"))
	if err != nil {
		return nil, err
	}
	if _, err = db.Exec(desktopSchema); err != nil {
		db.Close()
		return nil, err
	}
	var hasOrigin int
	err = db.QueryRow("SELECT count(*) FROM pragma_table_info('usage') WHERE name='sync_device'").Scan(&hasOrigin)
	if err == nil && hasOrigin == 0 {
		_, err = db.Exec("ALTER TABLE usage ADD COLUMN sync_device TEXT")
	}
	if err != nil {
		db.Close()
		return nil, err
	}
	return db, nil
}

type metaReader interface{ QueryRow(string, ...any) *sql.Row }
type metaWriter interface {
	Exec(string, ...any) (sql.Result, error)
}

func readMeta(q metaReader, name string, target any) error {
	var raw string
	err := q.QueryRow("SELECT value FROM meta WHERE name=?", name).Scan(&raw)
	if errors.Is(err, sql.ErrNoRows) {
		return nil
	}
	if err != nil {
		return err
	}
	return json.Unmarshal([]byte(raw), target)
}

func saveMeta(q metaWriter, name string, value any) error {
	raw, err := json.Marshal(value)
	if err != nil {
		return err
	}
	_, err = q.Exec("INSERT OR REPLACE INTO meta(name,value) VALUES(?,?)", name, string(raw))
	return err
}

func putRecords(tx *sql.Tx, records []Record, replace bool) (int, error) {
	return putRecordsAs(tx, records, replace, nil)
}

func putRecordsAs(tx *sql.Tx, records []Record, replace bool, origin any) (int, error) {
	mode := "IGNORE"
	if replace {
		mode = "REPLACE"
	}
	stmt, err := tx.Prepare("INSERT OR " + mode + " INTO usage(" + usageFields + ",sync_device) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)")
	if err != nil {
		return 0, err
	}
	defer stmt.Close()
	n := 0
	for _, r := range records {
		result, err := stmt.Exec(r.DedupeKey, r.ID, r.Source, r.AccountID, r.APIKeyHash, r.Model, r.Timestamp, r.InputTokens, r.OutputTokens, r.CacheTokens, r.CacheCreationTokens, r.EstimatedCost, r.RequestID, r.RawSource, origin)
		if err != nil {
			return 0, err
		}
		count, err := result.RowsAffected()
		if err != nil {
			return 0, err
		}
		n += int(count)
	}
	return n, nil
}

func readRecord(rows *sql.Rows, extra ...any) (Record, error) {
	var r Record
	fields := []any{&r.DedupeKey, &r.ID, &r.Source, &r.AccountID, &r.APIKeyHash, &r.Model, &r.Timestamp, &r.InputTokens, &r.OutputTokens, &r.CacheTokens, &r.CacheCreationTokens, &r.EstimatedCost, &r.RequestID, &r.RawSource}
	err := rows.Scan(append(fields, extra...)...)
	return r, err
}

type Settings struct {
	Language       string
	RefreshMinutes int
	Budgets        []Budget
}

var budgetPeriods = []string{"每日", "每周", "每月"}

func settings(q metaReader) (Settings, error) {
	s := Settings{Language: "zh", Budgets: []Budget{{Period: "每日"}, {Period: "每周"}, {Period: "每月"}}}
	err := readMeta(q, "settings", &s)
	return s, err
}

func validateBudget(b Budget) bool {
	return (b.Period == "每日" || b.Period == "每周" || b.Period == "每月") && b.TokenLimit >= 0 && b.CostLimit >= 0
}

func validateSettings(s Settings) error {
	if s.Language != "zh" && s.Language != "en" {
		return errors.New("Unknown language")
	}
	if s.RefreshMinutes != 0 && s.RefreshMinutes != 1 && s.RefreshMinutes != 5 && s.RefreshMinutes != 15 && s.RefreshMinutes != 60 {
		return errors.New("Invalid refresh interval")
	}
	seen := map[string]bool{}
	for _, b := range s.Budgets {
		if !validateBudget(b) || seen[b.Period] {
			return errors.New("Invalid budget")
		}
		seen[b.Period] = true
	}
	if len(seen) != len(budgetPeriods) {
		return errors.New("Expected daily, weekly and monthly budgets")
	}
	return nil
}

type SourceType struct{ Name, Tool string }

// Indexes are the locationKind values saved in custom locations. Two readers can
// contribute to one tool in the dashboard (e.g. Claude Code and Cowork).
var desktopSourceTypes = []SourceType{
	kindClaude:      {"Claude Code", toolClaudeCode},
	kindCowork:      {"Claude Desktop Cowork", toolClaudeCode},
	kindCodex:       {"Codex", toolCodex},
	kindOpenCode:    {"OpenCode", toolOpenCode},
	kindAntigravity: {"Antigravity", toolAntigravity},
	kindOpenClaw:    {"OpenClaw", "OpenClaw"},
	kindZCode:       {"ZCode", "ZCode"},
	kindHermes:      {"Hermes", "Hermes"},
	kindKimi:        {"Kimi Code", toolKimiCode},
	kindMiniMax:     {"MiniMax Code", toolMiniMaxCode},
	kindPi:          {"Pi", toolPi},
	kindStrix:       {"Strix", toolStrix},
}

type SourceStatus struct {
	Name, Path, Error string
	Found             bool
	Files, Records    int
}

type ScanReport struct {
	Updated string
	Skipped int
	Sources []SourceStatus
}

type stamp struct{ size, modified int64 }

// Only mark a JSONL file as scanned if it remained stable for the entire read.
// The marks and the usage upserts commit together. SQLite sources may have live
// WALs, so always ask those adapters for the latest rows.
func scanDesktop(db *sql.DB, locations []Location, full bool) (ScanReport, error) {
	var report ScanReport
	known := map[string]stamp{}
	if !full {
		rows, err := db.Query("SELECT path,size,modified FROM scanned_files")
		if err != nil {
			return report, err
		}
		for rows.Next() {
			var path string
			var s stamp
			if err = rows.Scan(&path, &s.size, &s.modified); err != nil {
				rows.Close()
				return report, err
			}
			known[path] = s
		}
		err = rows.Err()
		rows.Close()
		if err != nil {
			return report, err
		}
	}
	updated := map[string]stamp{}
	readLog := func(path string, handle func([]byte)) error {
		info, err := os.Stat(path)
		if err != nil {
			return err
		}
		key, mark := pathKey(path), stamp{info.Size(), info.ModTime().UnixNano()}
		if old, ok := known[key]; ok && old == mark {
			report.Skipped++
			return nil
		}
		if err = readLines(path, handle); err != nil {
			return err
		}
		after, err := os.Stat(path)
		if err == nil && after.Size() == mark.size && after.ModTime().UnixNano() == mark.modified {
			updated[key] = mark
		}
		return nil
	}
	prices, err := desktopPrices(db)
	if err != nil {
		return report, err
	}
	// A MiniMax runtime can migrate history from SQLite to files between scans. Preserve
	// the ID already used by backups even after the table supplying it disappears.
	previousIDs := map[string]string{}
	if err := readMeta(db, "minimax-history-ids", &previousIDs); err != nil {
		return report, err
	}
	miniMaxIDs := make(map[string]string, len(previousIDs))
	maps.Copy(miniMaxIDs, previousIDs)
	host, _ := os.Hostname()
	records, results := collect(dedupeLocations(locations), options{account: "Windows · " + host, prices: prices, readLog: readLog, desktop: &desktopScanState{miniMaxIDs: miniMaxIDs}})
	for _, r := range results {
		s := SourceStatus{Name: r.Name, Path: r.Path, Found: r.Found, Files: r.Files, Records: r.Records}
		if r.Err != nil {
			s.Error = r.Err.Error()
		}
		report.Sources = append(report.Sources, s)
	}
	tx, err := db.Begin()
	if err != nil {
		return report, err
	}
	defer tx.Rollback()
	if len(miniMaxIDs) != len(previousIDs) {
		if err := preserveMiniMaxIDs(tx, previousIDs, miniMaxIDs, records); err != nil {
			return report, err
		}
	}
	if _, err = putRecords(tx, records, true); err != nil {
		return report, err
	}
	for path, s := range updated {
		if _, err = tx.Exec("INSERT OR REPLACE INTO scanned_files VALUES(?,?,?)", path, s.size, s.modified); err != nil {
			return report, err
		}
	}
	report.Updated = time.Now().Format(time.RFC3339)
	if err = saveMeta(tx, "scan", report); err != nil {
		return report, err
	}
	return report, tx.Commit()
}

// If the usage table was scanned before its legacy message history became available, the
// projected ID is already in the dashboard and may already have been synced to other devices.
func preserveMiniMaxIDs(tx *sql.Tx, previous, ids map[string]string, records []Record) error {
	projected := map[string]string{}
	for key, id := range ids {
		if _, known := previous[key]; known {
			continue
		}
		var exists bool
		if err := tx.QueryRow("SELECT EXISTS(SELECT 1 FROM usage WHERE dedupe=?)", toolMiniMaxCode+"::request::"+key).Scan(&exists); err != nil {
			return err
		}
		if exists {
			projected[id] = key
			ids[key] = ""
		}
	}
	for i, r := range records {
		if r.Source == toolMiniMaxCode && r.RequestID != nil {
			if key, ok := projected[*r.RequestID]; ok {
				records[i] = miniMaxWithID(r, key)
			}
		}
	}
	return saveMeta(tx, "minimax-history-ids", ids)
}

func exportBackup(db *sql.DB, path string) error {
	tx, err := db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	b, err := desktopBackup(tx)
	if err != nil {
		return err
	}
	if err = tx.Commit(); err != nil {
		return err
	}
	return writeBackup(b, path)
}

func desktopBackup(tx *sql.Tx) (Backup, error) {
	rows, err := tx.Query("SELECT " + usageFields + " FROM usage ORDER BY ts,dedupe")
	if err != nil {
		return Backup{}, err
	}
	records := []Record{}
	for rows.Next() {
		r, err := readRecord(rows)
		if err != nil {
			rows.Close()
			return Backup{}, err
		}
		records = append(records, r)
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return Backup{}, err
	}
	b := newBackup(records, time.Now())
	b.AppVersion = "TokenScope Windows " + desktopVersion
	b.Pricing, err = desktopPrices(tx)
	if err != nil {
		return Backup{}, err
	}
	s, err := settings(tx)
	if err != nil {
		return Backup{}, err
	}
	b.Budgets = s.Budgets
	return b, nil
}

func safetyBackup(tx *sql.Tx, dir, reason string) error {
	b, err := desktopBackup(tx)
	if err != nil {
		return err
	}
	if err = os.MkdirAll(dir, 0700); err != nil {
		return err
	}
	prefix := "before-" + reason + "-"
	name := prefix + time.Now().UTC().Format("20060102-150405.000000000") + ".json"
	if err = writeBackup(b, filepath.Join(dir, name)); err != nil {
		return err
	}
	files, err := filepath.Glob(filepath.Join(dir, prefix+"*.json"))
	if err == nil && len(files) > 5 {
		for _, path := range files[:len(files)-5] {
			_ = os.Remove(path)
		}
	}
	return nil
}

func importBackup(db *sql.DB, path string, restoreSettings bool) (int, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return 0, err
	}
	var b Backup
	if err = json.Unmarshal(raw, &b); err != nil {
		return 0, err
	}
	if b.Format != "tokenscope-backup" || b.FormatVersion != 1 || b.Records == nil || b.RecordCount != len(b.Records) {
		return 0, errors.New("Invalid or incomplete TokenScope v1 backup")
	}
	for i := range b.Records {
		r := &b.Records[i]
		if r.DedupeKey == "" || r.ID == "" || r.Source == "" || r.Timestamp < 0 || r.Timestamp >= 253402300800 || r.InputTokens < 0 || r.OutputTokens < 0 || r.CacheTokens < 0 || r.CacheCreationTokens < 0 || r.CacheCreationTokens > r.CacheTokens {
			return 0, fmt.Errorf("Invalid usage record %d", i+1)
		}
		normalizeBackupRecord(r)
	}
	tx, err := db.Begin()
	if err != nil {
		return 0, err
	}
	defer tx.Rollback()
	prices, err := desktopPrices(tx)
	if err != nil {
		return 0, err
	}
	for i := range b.Records {
		b.Records[i].EstimatedCost = repriceFallback(b.Records[i], prices)
	}
	count, err := putRecords(tx, b.Records, false)
	if err != nil {
		return 0, err
	}
	if restoreSettings {
		s, err := settings(tx)
		if err != nil {
			return 0, err
		}
		for _, budget := range b.Budgets {
			if !validateBudget(budget) {
				return 0, errors.New("Invalid budget in backup")
			}
			for i := range s.Budgets {
				if s.Budgets[i].Period == budget.Period {
					s.Budgets[i] = budget
				}
			}
		}
		if err = saveMeta(tx, "settings", s); err != nil {
			return 0, err
		}
		if len(b.Pricing) > 0 {
			for _, p := range b.Pricing {
				if p.Tool == "" || p.Model == "" || p.InputPerMillion < 0 || p.OutputPerMillion < 0 || p.CachePerMillion < 0 {
					return 0, errors.New("Invalid pricing row in backup")
				}
			}
			if err = saveMeta(tx, "pricing", b.Pricing); err != nil {
				return 0, err
			}
		}
	}
	return count, tx.Commit()
}

func normalizeBackupRecord(r *Record) {
	if r.Source == toolCodex && r.RequestID != nil && strings.HasPrefix(*r.RequestID, r.RawSource+"#") {
		base := filepath.Base(strings.ReplaceAll(r.RawSource, "\\", "/"))
		if base != r.RawSource {
			r.RequestID = ptr(base + strings.TrimPrefix(*r.RequestID, r.RawSource))
			r.DedupeKey = toolCodex + "::request::" + *r.RequestID
		}
	}
}
