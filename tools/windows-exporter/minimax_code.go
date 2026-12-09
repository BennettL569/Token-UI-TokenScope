package main

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

const toolMiniMaxCode = "MiniMaxCode"
const miniMaxDBName = "runtime-state.sqlite"

// Desktop and mcode normally share the default home. A shell override or a named CLI
// profile can coexist with a desktop runtime still writing to the default location.
func miniMaxHomes(home string) []string {
	dirs := []string{filepath.Join(home, ".minimax")}
	for _, key := range []string{"MINIMAX_DATA_DIR", "MAVIS_DATA_DIR"} {
		if dir := strings.TrimSpace(os.Getenv(key)); dir != "" {
			dirs = append(dirs, dir)
			break
		}
	}
	profiles, _ := fs.Glob(os.DirFS(home), ".minimax-*")
	for _, profile := range profiles {
		dir := filepath.Join(home, profile)
		if info, err := os.Stat(filepath.Join(dir, "v2")); err == nil && info.IsDir() {
			dirs = append(dirs, dir)
		}
	}
	return dirs
}

// Accept the runtime home, v2, sqlite, or the database itself.
func miniMaxDatabase(location string) (string, bool, error) {
	info, err := os.Stat(location)
	if errors.Is(err, fs.ErrNotExist) {
		return "", false, nil
	}
	if err != nil {
		return "", false, err
	}
	if !info.IsDir() {
		return location, true, nil
	}
	for _, dir := range []string{filepath.Join("v2", "sqlite"), "sqlite", "."} {
		path := filepath.Join(location, dir, miniMaxDBName)
		if info, err := os.Stat(path); err == nil && info.Mode().IsRegular() {
			return path, true, nil
		} else if err != nil && !errors.Is(err, fs.ErrNotExist) {
			return "", false, err
		}
	}
	return "", false, nil
}

func scanMiniMax(location string, opts options, seen map[string]bool, readLog func(string, func([]byte)) error, legacyIDs map[string]string, add func(Record)) (int, bool, error) {
	db, found, err := miniMaxDatabase(location)
	if err != nil {
		return 0, false, err
	}
	sessions := filepath.Join(location, "v2", "sessions")
	switch {
	case db != "" && strings.EqualFold(filepath.Base(filepath.Dir(db)), "sqlite"):
		sessions = filepath.Join(filepath.Dir(filepath.Dir(db)), "sessions")
	case db != "":
		sessions = "" // a standalone copy of the database
	case strings.EqualFold(filepath.Base(location), "v2"):
		sessions = filepath.Join(location, "sessions")
	case strings.EqualFold(filepath.Base(location), "sessions"):
		sessions = location
	}
	files := 0
	if sessions != "" {
		// v2/sessions/YYYY/MM/DD/<time>-<session>/messages.jsonl. Snapshots and
		// repair copies below a session can contain the very same replies.
		logs, listErr := fs.Glob(os.DirFS(sessions), "*/*/*/*/messages.jsonl")
		err = errors.Join(err, listErr)
		for _, log := range logs {
			found = true
			path := filepath.Join(sessions, filepath.FromSlash(log))
			key := pathKey(path)
			if seen[key] {
				continue
			}
			seen[key] = true
			files++
			err = errors.Join(err, readMiniMaxLog(path, opts, readLog, add))
		}
	}
	if db != "" && !seen[pathKey(db)] {
		seen[pathKey(db)] = true
		files++
		err = errors.Join(err, readMiniMaxCode(db, opts, add, legacyIDs))
	}
	return files, found, err
}

// The runtime projects a committed assistant reply into local_runtime_token_usage. Older
// releases kept Pi history in SQLite, newer ones in messages.jsonl. The usage table has no
// message ID. Session, timestamp and the reported token buckets are common to all three forms.
// The occurrence count preserves independent identical calls in the same millisecond.
type miniMaxCall struct {
	session                              string
	millis                               float64
	input, output, cacheRead, cacheWrite int
}

type miniMaxOccurrences map[miniMaxCall]int

func miniMaxWithID(r Record, id string) Record {
	r.RequestID = ptr(id)
	r.DedupeKey = dedupeKey(r.Source, r.RequestID, r.Timestamp, r.Model, r.InputTokens, r.OutputTokens, r.CacheTokens, r.RawSource)
	r.ID = uuidFromKey(r.DedupeKey)
	return r
}

func (seen miniMaxOccurrences) record(call miniMaxCall, model string, cost float64, path string, opts options, add func(Record)) {
	if !(call.millis > 0 && call.millis < 253402300800000) || call.input < 0 || call.output < 0 ||
		call.cacheRead < 0 || call.cacheWrite < 0 || call.input+call.output+call.cacheRead+call.cacheWrite == 0 {
		return
	}
	seen[call]++
	id := fmt.Sprintf("%s#%s#%d#%d#%d#%d#%d", call.session, strconv.FormatFloat(call.millis, 'f', -1, 64),
		call.input, call.output, call.cacheRead, call.cacheWrite, seen[call])
	r := newRecord(toolMiniMaxCode, opts.account, "local-minimax-code", model, millisToTimestamp(call.millis),
		call.input, call.output, call.cacheRead+call.cacheWrite, call.cacheWrite, ptr(id), path)
	r.EstimatedCost = estimateCost(opts.prices, r)
	if cost > 0 {
		r.EstimatedCost = cost
	}
	add(r)
}

func miniMaxModel(model, provider string) string {
	if model == "" {
		return "minimax-code"
	}
	if strings.Contains(model, "/") {
		return model
	}
	if provider == "" && strings.HasPrefix(strings.ToLower(model), "minimax-") {
		provider = "minimax"
	}
	if provider != "" {
		return provider + "/" + model
	}
	return model
}

func (seen miniMaxOccurrences) message(data []byte, session string, rowMillis float64, path string, opts options, add func(Record), legacyIDs map[string]string) {
	if !bytes.Contains(data, []byte(`"usage"`)) {
		return
	}
	obj, _ := parseObject(data)
	if msg, ok := obj["message"].(map[string]any); ok {
		obj = msg // canonical history envelope
	}
	usage, _ := obj["usage"].(map[string]any)
	if obj["role"] != "assistant" || obj["stopReason"] == "error" || usage == nil {
		return
	}
	millis := rowMillis
	for _, key := range []string{"timestamp", "created_at"} {
		if ts, ok := decimalValue(obj[key]); ok && ts > 0 {
			millis = ts
			break
		}
		if ts, ok := parseDate(obj[key]); ok {
			millis = ts * 1000
			break
		}
	}
	input, output := intValue(usage["input"]), intValue(usage["output"])
	if input == 0 && output == 0 {
		input = intValue(usage["total_tokens"])
	}
	// Each spelling refers to the same cache counter. A reported zero also takes precedence.
	cache, _ := usage["cache"].(map[string]any)
	cacheTokens := func(camel, nested, snake string) int {
		for _, value := range []any{usage[camel], cache[nested], usage[snake]} {
			if value != nil {
				return intValue(value)
			}
		}
		return 0
	}
	call := miniMaxCall{session, millis, input, output + intValue(usage["reasoning"]),
		cacheTokens("cacheRead", "read", "cache_read"), cacheTokens("cacheWrite", "write", "cache_write")}
	model, _ := stringValue(obj["model"])
	provider, _ := stringValue(obj["provider"])
	cost, _ := usage["cost"].(map[string]any)
	total, _ := decimalValue(cost["total"])
	seen.record(call, miniMaxModel(model, provider), total, path, opts, func(r Record) {
		if legacyIDs != nil {
			key := *r.RequestID
			if id, ok := stringFromKeys(obj, "id", "msg_id"); ok {
				if _, exists := legacyIDs[key]; !exists {
					legacyIDs[key] = session + "#" + id
				}
			}
		}
		add(r)
	})
}

func readMiniMaxLog(path string, opts options, readLog func(string, func([]byte)) error, add func(Record)) error {
	var manifest struct {
		SessionID string `json:"sessionId"`
	}
	raw, err := os.ReadFile(filepath.Join(filepath.Dir(path), "manifest.json"))
	if err != nil {
		return err
	}
	if err := json.Unmarshal(raw, &manifest); err != nil || manifest.SessionID == "" {
		return fmt.Errorf("%s: invalid MiniMax session manifest", path)
	}
	seen := miniMaxOccurrences{}
	return readLog(path, func(line []byte) { seen.message(line, manifest.SessionID, 0, path, opts, add, nil) })
}

func readMiniMaxCode(path string, opts options, add func(Record), legacyIDs map[string]string) error {
	db, err := openReadOnly(path)
	if err != nil {
		return err
	}
	defer db.Close()
	tx, err := db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var history, usage bool
	if err := tx.QueryRow(`SELECT
		EXISTS(SELECT 1 FROM sqlite_master WHERE type='table' AND name='local_runtime_pi_history_rows'),
		EXISTS(SELECT 1 FROM sqlite_master WHERE type='table' AND name='local_runtime_token_usage')`).Scan(&history, &usage); err != nil {
		return err
	}
	if history {
		err = readMiniMaxHistory(tx, path, opts, add, legacyIDs)
	}
	if usage {
		err = errors.Join(err, readMiniMaxUsage(tx, path, opts, add))
	}
	return err
}

func readMiniMaxHistory(tx *sql.Tx, path string, opts options, add func(Record), legacyIDs map[string]string) error {
	rows, err := tx.Query("SELECT session_id, created_at_ms, data_json FROM local_runtime_pi_history_rows WHERE role='assistant' OR role IS NULL ORDER BY id")
	if err != nil {
		return err
	}
	defer rows.Close()
	seen := miniMaxOccurrences{}
	for rows.Next() {
		var session string
		var millis float64
		var data []byte
		if err := rows.Scan(&session, &millis, &data); err != nil {
			return err
		}
		seen.message(data, session, millis, path+":pi_history", opts, add, legacyIDs)
	}
	return rows.Err()
}

func readMiniMaxUsage(tx *sql.Tx, path string, opts options, add func(Record)) error {
	rows, err := tx.Query(`SELECT session_id, ts, coalesce(model, ''), input_tokens, output_tokens + reasoning_tokens,
		cache_read_tokens, cache_write_tokens, coalesce(cost_usd, 0) FROM local_runtime_token_usage ORDER BY id`)
	if err != nil {
		return err
	}
	defer rows.Close()
	seen := miniMaxOccurrences{}
	for rows.Next() {
		var call miniMaxCall
		var model string
		var cost float64
		if err := rows.Scan(&call.session, &call.millis, &model, &call.input, &call.output, &call.cacheRead, &call.cacheWrite, &cost); err != nil {
			return err
		}
		seen.record(call, miniMaxModel(model, ""), cost, path+":token_usage", opts, add)
	}
	return rows.Err()
}
