package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
)

// Kimi Code keeps one append-only event log (wire.jsonl) per agent. The standalone desktop
// app and CLI share ~/.kimi-code by default. Kimi's integrated desktop app embeds the runtime
// under %APPDATA%\kimi-desktop\daimon-share\daimon\runtime\kimi-code\home.
// A home holds `sessions/<project>/<session>/wire.jsonl` for the main agent and
// `sessions/<project>/<session>/agents/<agent>/wire.jsonl` for each subagent. Every model call
// ends with one `usage.record` line, one JSON record per line:
//
//	{"type":"usage.record","agentId":"main","model":"kimi-k2.7-code","time":1796750866726,
//	 "usage":{"inputOther":1200,"output":80,"inputCacheRead":9000,"inputCacheCreation":0}}
//
// `inputOther` is the uncached part of the prompt (prompt tokens minus cached tokens), `output`
// covers reasoning tokens, `inputCacheRead` may be absent, and `time` is `Date.now()` in
// milliseconds. A call that reported no usage is written with all-zero counts.

const toolKimiCode = "KimiCode"

// The standalone desktop app and CLI normally share ~/.kimi-code. Either can use a separate
// home, and Kimi's integrated desktop app embeds its own runtime.
func kimiCodeHomes(home string) []string {
	homes := []string{filepath.Join(home, ".kimi-code"), filepath.Join(home, ".kimi")}
	for _, key := range []string{"KIMI_CODE_HOME", "KIMI_SHARE_DIR"} {
		if dir := os.Getenv(key); dir != "" {
			homes = append(homes, dir)
		}
	}
	if appData := os.Getenv("APPDATA"); runtime.GOOS == "windows" && appData != "" {
		homes = append(homes, filepath.Join(appData, "kimi-desktop", "daimon-share", "daimon", "runtime", "kimi-code", "home"))
		// Desktop's runtime settings can override the home independently of the shell.
		raw, err := os.ReadFile(filepath.Join(appData, "kimi-code-app", "runtime-environment.json"))
		var config struct {
			Enabled   bool
			Overrides struct {
				Home string `json:"KIMI_CODE_HOME"`
			}
			Home string `json:"KIMI_CODE_HOME"` // earlier, flat settings
		}
		if err == nil && json.Unmarshal(bytes.TrimPrefix(raw, []byte("\xef\xbb\xbf")), &config) == nil {
			dir := config.Home
			if config.Enabled {
				dir = config.Overrides.Home
			}
			dir = filepath.FromSlash(strings.TrimSpace(dir))
			if dir == "~" {
				dir = home
			} else if strings.HasPrefix(dir, "~"+string(filepath.Separator)) {
				dir = filepath.Join(home, dir[2:])
			}
			if filepath.IsAbs(dir) {
				homes = append(homes, dir)
			}
		}
	}
	return homes
}

func isKimiWireLog(path string) bool { return strings.EqualFold(filepath.Base(path), "wire.jsonl") }

// kimiWireLogs lists a location's `wire.jsonl` files in sorted order. The location is a home (only
// its `sessions/` folder is walked, past the plugins, caches and logs beside it), any folder under
// one such as a project, a session or an `agents/` folder, or a single log file.
func kimiWireLogs(root string) ([]string, bool, error) {
	info, err := os.Stat(root)
	if err != nil {
		if !os.IsNotExist(err) {
			return nil, false, err
		}
		return nil, false, nil
	}
	if !info.IsDir() {
		if isKimiWireLog(root) {
			return []string{root}, true, nil
		}
		return nil, true, nil
	}
	if sessions := filepath.Join(root, "sessions"); kimiIsDir(sessions) {
		root = sessions
	}
	var logs []string
	var walkErr error
	_ = filepath.WalkDir(root, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			walkErr = errors.Join(walkErr, err)
			return nil
		}
		if !d.IsDir() && isKimiWireLog(path) {
			logs = append(logs, path)
		}
		return nil
	})
	return logs, true, walkErr
}

func kimiIsDir(path string) bool {
	info, err := os.Stat(path)
	return err == nil && info.IsDir()
}

// parseKimiLine reads one `usage.record`. Its request id is built from the record alone (agent,
// time, model and token counts), never from the session folder: a forked session's log opens with
// a byte-for-byte copy of its parent's, and the copy's usage is the parent's, already counted
// from the parent's own log. Records that share a key are merged into one, like a Claude Code
// message repeated across lines as it streams.
func parseKimiLine(line []byte, path, account string, prices []Price) (Record, bool) {
	if !bytes.Contains(line, []byte("usage.record")) && !bytes.Contains(line, []byte("StatusUpdate")) {
		return Record{}, false
	}
	obj, ok := parseObject(line)
	if !ok {
		return Record{}, false
	}
	if obj["type"] != "usage.record" {
		return parseLegacyKimiUsage(obj, path, account, prices)
	}
	usage, ok := obj["usage"].(map[string]any)
	if !ok {
		return Record{}, false
	}
	input := intValue(usage["inputOther"])
	output := intValue(usage["output"])
	cacheRead := intValue(usage["inputCacheRead"])
	cacheWrite := intValue(usage["inputCacheCreation"])
	cache := cacheRead + cacheWrite
	if input < 0 || output < 0 || cacheRead < 0 || cacheWrite < 0 || input+output+cache <= 0 {
		return Record{}, false
	}
	// The record's time is its identity: without one a record couldn't be told apart from its
	// own re-reads, so it is skipped rather than stamped with the current time.
	millis, ok := decimalValue(obj["time"])
	if !ok || !(millis > 0 && millis < 253402300800000) {
		return Record{}, false
	}
	model, ok := stringValue(obj["model"])
	if !ok {
		model = "kimi-code"
	}
	agent, _ := stringValue(obj["agentId"])
	requestID := agent + "#" + strconv.FormatInt(int64(millis), 10) + "#" + model + "#" +
		strconv.Itoa(input) + "#" + strconv.Itoa(output) + "#" + strconv.Itoa(cache)
	record := newRecord(toolKimiCode, account, "local-kimi-code", model, millisToTimestamp(millis), input, output, cache, cacheWrite, ptr(requestID), path)
	record.EstimatedCost = estimateCost(prices, record)
	return record, true
}

// Python Kimi CLI stores Unix seconds and a nested WireMessageEnvelope. StatusUpdate reports
// the usage of one step. SubagentEvent wraps the same envelope and keeps its provider message ID.
func parseLegacyKimiUsage(obj map[string]any, path, account string, prices []Price) (Record, bool) {
	msg, _ := obj["message"].(map[string]any)
	payload, _ := msg["payload"].(map[string]any)
	agent := "main"
	for msg["type"] == "SubagentEvent" {
		agent, _ = stringFromKeys(payload, "agent_id", "parent_tool_call_id", "task_tool_call_id")
		msg, _ = payload["event"].(map[string]any)
		payload, _ = msg["payload"].(map[string]any)
	}
	if msg["type"] != "StatusUpdate" {
		return Record{}, false
	}
	ts, ok := decimalValue(obj["timestamp"])
	if !ok || !(ts > 0 && ts < 253402300800) {
		return Record{}, false
	}
	usage, _ := payload["token_usage"].(map[string]any)
	input, output := intValue(usage["input_other"]), intValue(usage["output"])
	read, write := intValue(usage["input_cache_read"]), intValue(usage["input_cache_creation"])
	if input < 0 || output < 0 || read < 0 || write < 0 || input+output+read+write <= 0 {
		return Record{}, false
	}
	model, ok := stringValue(payload["model"])
	if !ok {
		model = "kimi-code"
	}
	id, ok := stringValue(payload["message_id"])
	if !ok {
		id = strings.Join([]string{agent, strconv.FormatFloat(ts, 'f', -1, 64), model,
			strconv.Itoa(input), strconv.Itoa(output), strconv.Itoa(read), strconv.Itoa(write)}, "#")
	}
	record := newRecord(toolKimiCode, account, "local-kimi-code", model, ts, input, output, read+write, write, ptr("wire#"+id), path)
	record.EstimatedCost = estimateCost(prices, record)
	return record, true
}

// millisToTimestamp converts a JavaScript timestamp (`Date.now()`) to the `timeIntervalSince1970`
// Foundation reports for the same instant; see swiftTimestamp.
func millisToTimestamp(millis float64) float64 {
	const referenceOffset = 978307200.0
	return (millis/1000.0 - referenceOffset) + referenceOffset
}
