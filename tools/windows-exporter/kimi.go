package main

import (
	"bytes"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
)

// This file ports `KimiCodeUsage` (TokenScopeCore): Kimi Code, the `kimi` CLI and the Kimi desktop
// app, whose agent runs the same runtime. Each keeps a home folder with one append-only event log
// per agent, `<home>/sessions/<workspace>/session_<id>/agents/<agent>/wire.jsonl`, and every
// finished model request appends a `usage.record` line to it. Records must equal what the Mac
// derives from the same log: same keys, tokens, model, timestamp and cost.

const toolKimiCode = "KimiCode"

// kimiHomes lists the Kimi Code homes on this OS: `KIMI_CODE_HOME` (the CLI honours it), the CLI's
// `~/.kimi-code`, the desktop app's runtime home under its app-data folder, and a stand-alone
// daemon's under `~/.kimi`.
func kimiHomes(home string) []string {
	var homes []string
	if dir := strings.TrimSpace(os.Getenv("KIMI_CODE_HOME")); dir != "" {
		homes = append(homes, dir)
	}
	homes = append(homes, filepath.Join(home, ".kimi-code"))
	runtimeHome := filepath.Join("daimon-share", "daimon", "runtime", "kimi-code", "home")
	switch runtime.GOOS {
	case "windows":
		homes = append(homes, filepath.Join(os.Getenv("APPDATA"), "kimi-desktop", runtimeHome))
	case "darwin":
		homes = append(homes, filepath.Join(home, "Library", "Application Support", "kimi-desktop", runtimeHome))
	default:
		homes = append(homes, filepath.Join(home, ".config", "kimi-desktop", runtimeHome))
	}
	return append(homes, filepath.Join(home, ".kimi", "daimon", "runtime", "kimi-code", "home"))
}

// parseKimiWireLine ports `KimiCodeUsage.parseWireLine`. The key is made from the line's content
// (agent, time, model alias, tokens), not from the session or path: `kimi fork` copies the parent's
// usage lines into the new session, and the copies must add nothing.
func parseKimiWireLine(line []byte, path, account string, prices []Price) (Record, bool) {
	if !bytes.Contains(line, []byte("usage.record")) {
		return Record{}, false
	}
	obj, ok := parseObject(line)
	if !ok || obj["type"] != "usage.record" {
		return Record{}, false
	}
	usage, ok := obj["usage"].(map[string]any)
	if !ok {
		return Record{}, false
	}
	input := max(0, intValue(usage["inputOther"]))
	output := max(0, intValue(usage["output"]))
	cacheRead := max(0, intValue(usage["inputCacheRead"]))
	cacheWrite := max(0, intValue(usage["inputCacheCreation"]))
	if input+output+cacheRead+cacheWrite <= 0 {
		return Record{}, false
	}
	ms := intValue(obj["time"])
	if ms <= 0 {
		return Record{}, false
	}
	alias, _ := stringValue(obj["model"])
	agent, ok := stringValue(obj["agentId"])
	if !ok {
		agent = "main"
	}
	requestID := strings.Join([]string{agent, strconv.Itoa(ms), alias, strconv.Itoa(input), strconv.Itoa(output), strconv.Itoa(cacheRead), strconv.Itoa(cacheWrite)}, "|")
	apiKeyHash := "kimi-cli"
	if strings.Contains(filepath.ToSlash(path), "/daimon/runtime/kimi-code/") {
		apiKeyHash = "kimi-desktop"
	}
	record := newRecord(toolKimiCode, account, apiKeyHash, lastPathComponent(alias, "kimi"), float64(ms)/1000, input, output, cacheRead+cacheWrite, cacheWrite, ptr(requestID), path)
	record.EstimatedCost = estimateCost(prices, record)
	return record, true
}

// lastPathComponent ports the Swift adapters' model naming: the part after the last "/" of a
// provider-qualified name (`kimi-code/k3` → `k3`), or `fallback` when there is none.
func lastPathComponent(name, fallback string) string {
	parts := strings.FieldsFunc(strings.TrimSpace(name), func(r rune) bool { return r == '/' })
	if len(parts) == 0 {
		return fallback
	}
	return parts[len(parts)-1]
}
