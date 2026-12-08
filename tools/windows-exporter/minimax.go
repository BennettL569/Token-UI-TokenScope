package main

import (
	"database/sql"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
)

// This file ports `MiniMaxCodeUsageAdapter` (TokenScopeCore): MiniMax Code, the desktop app and the
// `mcode` CLI, which run the same local runtime on one data folder, `~/.minimax`
// (`MINIMAX_DATA_DIR` overrides it; other builds use `~/.minimax-<name>`). The runtime writes one
// row per assistant message with usage to `local_runtime_token_usage` in
// `<data folder>/v2/sqlite/runtime-state.sqlite`. Records must equal what the Mac derives from the
// same database: same keys, tokens, model, timestamp and cost.

const toolMiniMaxCode = "MiniMaxCode"

// miniMaxDataDirs lists MiniMax Code's data folders: `MINIMAX_DATA_DIR` when set, then `~/.minimax`
// and every `~/.minimax-<name>`.
func miniMaxDataDirs(home string) []string {
	var dirs []string
	if dir := strings.TrimSpace(os.Getenv("MINIMAX_DATA_DIR")); dir != "" {
		dirs = append(dirs, dir)
	}
	dirs = append(dirs, filepath.Join(home, ".minimax"))
	entries, _ := os.ReadDir(home)
	var named []string
	for _, entry := range entries {
		if strings.HasPrefix(entry.Name(), ".minimax-") {
			named = append(named, filepath.Join(home, entry.Name()))
		}
	}
	sort.Strings(named)
	return append(dirs, named...)
}

// miniMaxDatabase resolves a location to its usage database: a data folder or the database itself.
func miniMaxDatabase(root string) (string, bool) {
	path := root
	if !strings.HasSuffix(root, ".sqlite") {
		path = filepath.Join(root, "v2", "sqlite", "runtime-state.sqlite")
	}
	info, err := os.Stat(path)
	if err != nil || info.IsDir() {
		return "", false
	}
	return path, true
}

// miniMaxRow is one row of `local_runtime_token_usage`; NULL text reads as "".
type miniMaxRow struct {
	sessionID, agentName, turnID, model             string
	timestampMilliseconds                           int64
	input, output, reasoning, cacheRead, cacheWrite int
	costUSD                                         float64
	hasCost                                         bool
}

// readMiniMax ports `MiniMaxCodeUsageAdapter.readUsage`: every row, oldest first.
func readMiniMax(path string, opts options, add func(Record)) error {
	db, err := openReadOnly(path)
	if err != nil {
		return err
	}
	defer db.Close()
	var tables int
	if err := db.QueryRow("SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = 'local_runtime_token_usage'").Scan(&tables); err != nil {
		return fmt.Errorf("%s: %w", path, err)
	}
	if tables == 0 {
		return nil // a runtime that hasn't created the table yet has nothing to read
	}
	rows, err := db.Query(`SELECT session_id, agent_name, turn_id, model, ts, input_tokens, output_tokens, reasoning_tokens,
		cache_read_tokens, cache_write_tokens, cost_usd
		FROM local_runtime_token_usage ORDER BY ts ASC, id ASC`)
	if err != nil {
		return fmt.Errorf("%s: %w", path, err)
	}
	defer rows.Close()
	for rows.Next() {
		var session, agent, turn, model sql.NullString
		var ts, input, output, reasoning, cacheRead, cacheWrite, cost sql.NullFloat64
		if err := rows.Scan(&session, &agent, &turn, &model, &ts, &input, &output, &reasoning, &cacheRead, &cacheWrite, &cost); err != nil {
			return fmt.Errorf("%s: %w", path, err)
		}
		row := miniMaxRow{
			sessionID: session.String, agentName: agent.String, turnID: turn.String, model: model.String,
			timestampMilliseconds: int64(ts.Float64),
			input:                 int(input.Float64), output: int(output.Float64), reasoning: int(reasoning.Float64),
			cacheRead: int(cacheRead.Float64), cacheWrite: int(cacheWrite.Float64),
			costUSD: cost.Float64, hasCost: cost.Valid,
		}
		if r, ok := parseMiniMaxRow(row, path+":local_runtime_token_usage", opts.account, opts.prices); ok {
			add(r)
		}
	}
	return rows.Err()
}

// parseMiniMaxRow ports `MiniMaxCodeUsageAdapter.parse`. Reasoning is reported apart from output,
// so output is the two together; the key is the row's content (session, turn, time, tokens).
func parseMiniMaxRow(row miniMaxRow, rawSource, account string, prices []Price) (Record, bool) {
	input := max(0, row.input)
	output := max(0, row.output) + max(0, row.reasoning)
	cacheRead := max(0, row.cacheRead)
	cacheWrite := max(0, row.cacheWrite)
	if input+output+cacheRead+cacheWrite <= 0 {
		return Record{}, false
	}
	requestID := strings.Join([]string{row.sessionID, row.turnID, strconv.FormatInt(row.timestampMilliseconds, 10),
		strconv.Itoa(row.input), strconv.Itoa(row.output), strconv.Itoa(row.reasoning), strconv.Itoa(row.cacheRead), strconv.Itoa(row.cacheWrite)}, "|")
	apiKeyHash := row.agentName
	if apiKeyHash == "" {
		apiKeyHash = "local-minimax-code"
	}
	record := newRecord(toolMiniMaxCode, account, apiKeyHash, lastPathComponent(row.model, "minimax"), float64(row.timestampMilliseconds)/1000,
		input, output, cacheRead+cacheWrite, cacheWrite, ptr(requestID), rawSource)
	// The runtime's own price, unless it has none (0 on a Token Plan model).
	if row.hasCost && row.costUSD > 0 {
		record.EstimatedCost = row.costUSD
	} else {
		record.EstimatedCost = estimateCost(prices, record)
	}
	return record, true
}
