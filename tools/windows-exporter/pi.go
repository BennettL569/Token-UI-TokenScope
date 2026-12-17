package main

import (
	"bytes"
	"encoding/json"
	"io"
	"io/fs"
	"math"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"strconv"
	"strings"
)

// This file ports `PiUsage` (TokenScopeCore): Pi, the `pi` coding agent (pi.dev, npm
// `@earendil-works/pi-coding-agent`). Every session is one append-only JSONL file,
//
//	~/.pi/agent/sessions/--<cwd with separators as ->--/<timestamp>_<session-id>.jsonl
//
// (`%USERPROFILE%\.pi\agent\sessions` on Windows). `PI_CODING_AGENT_DIR` moves `~/.pi/agent`;
// `PI_CODING_AGENT_SESSION_DIR`, or `sessionDir` in the agent dir's `settings.json`, moves the
// sessions themselves. Usage is on assistant `message` entries, `usage` entries (cache warming, an
// extension's subagent), `compaction` / `branch_summary` entries (the summary request, made with
// the session's current provider and model, which the entry names neither of) and `toolResult`
// messages with a `usage` (model calls a tool made itself). `/fork`, `/clone` and `--fork` copy the
// parent's entries verbatim into a new file, so keys are made from an entry's content, never from
// the session, the path or the entry id, and the copies count once. Records must equal what the Mac derives from the
// same log: same keys, tokens, model, provider, timestamp and cost. Like every reader here, the
// account is the export's label (the Mac uses the session id from the file name), so the Mac's
// search finds this computer's records; the label isn't part of the key.

const (
	toolPi = "Pi"
	// piUnknownModel is the model of usage whose model isn't known (tool calls, or a summary
	// before any reply).
	piUnknownModel = "pi"
	// piMaxTokens: a token count above it is not usage but a damaged line (and could overflow a sum).
	piMaxTokens = 1 << 50
	// piMaxMillis is the year 10000, in milliseconds since 1970: a message time must be before it.
	piMaxMillis = 253_402_300_800_000
)

// piLocalProviders ports `PiUsage.localProviders`: providers that run models on this machine, whose
// zero cost is the real price (Pi's built-in `llama.cpp`, and the names its docs give Ollama and LM
// Studio in `models.json`).
var piLocalProviders = map[string]bool{"llama.cpp": true, "ollama": true, "lmstudio": true, "lm-studio": true}

// piSessionDirs ports `PiUsage.sessionDirectories`: `PI_CODING_AGENT_SESSION_DIR`; then for each
// agent dir (`PI_CODING_AGENT_DIR`, and always `~/.pi/agent`) the `sessionDir` of its
// `settings.json`, and its `sessions` folder. A variable or setting counts only when it is an
// absolute path (`piAbsolutePath`). A folder named twice is listed once.
func piSessionDirs(home string) []string {
	windows := runtime.GOOS == "windows"
	var dirs []string
	if dir := piAbsolutePath(os.Getenv("PI_CODING_AGENT_SESSION_DIR"), home, windows); dir != "" {
		dirs = append(dirs, dir)
	}
	var agents []string
	if dir := piAbsolutePath(os.Getenv("PI_CODING_AGENT_DIR"), home, windows); dir != "" {
		agents = append(agents, dir)
	}
	agents = append(agents, filepath.Join(home, ".pi", "agent"))
	for _, agent := range agents {
		if dir := piAbsolutePath(piConfiguredSessionDir(filepath.Join(agent, "settings.json")), home, windows); dir != "" {
			dirs = append(dirs, dir)
		}
		dirs = append(dirs, filepath.Join(agent, "sessions"))
	}
	seen := map[string]bool{}
	var unique []string
	for _, dir := range dirs {
		if key := pathKey(dir); !seen[key] {
			seen[key] = true
			unique = append(unique, dir)
		}
	}
	return unique
}

// piAbsolutePath reads a configured folder as Pi's `normalizePath` does: a `file://` URL as its
// path, a leading `~` as the home folder. It returns "" unless the result is absolute: a relative
// one resolves against each project's working folder, which the exporter doesn't know. On Windows a
// path rooted without a drive (`\pi-sessions`) is on the home folder's drive, as Node's path.win32
// resolves it.
func piAbsolutePath(raw, home string, windows bool) string {
	path := strings.TrimSpace(raw)
	if len(path) >= len("file://") && strings.EqualFold(path[:len("file://")], "file://") {
		path = piFileURLPath(path, windows)
	} else {
		path = piExpandPath(path, home, windows)
	}
	isSeparator := func(c byte) bool { return c == '/' || c == '\\' }
	if windows && len(path) > 0 && isSeparator(path[0]) && (len(path) == 1 || !isSeparator(path[1])) {
		path = filepath.VolumeName(home) + filepath.FromSlash(path)
	}
	if path == "" || !filepath.IsAbs(path) {
		return ""
	}
	return path
}

// piFileURLPath is the path of a `file://` URL, percent-decoded; "" when it isn't one. On Windows
// `file:///C:/x` is `C:\x` and `file://server/share` a UNC path, as Node's fileURLToPath reads them.
func piFileURLPath(raw string, windows bool) string {
	u, err := url.Parse(raw)
	if err != nil || u.Scheme != "file" {
		return ""
	}
	path := u.Path
	if !windows {
		return path
	}
	if u.Host != "" && !strings.EqualFold(u.Host, "localhost") {
		return `\\` + u.Host + filepath.FromSlash(path)
	}
	if len(path) >= 3 && path[0] == '/' && path[2] == ':' {
		path = path[1:]
	}
	return filepath.FromSlash(path)
}

var piShellDrivePath = regexp.MustCompile(`(?i)^/(?:mnt/|cygdrive/)?([a-z])(?:/(.*))?$`)

// piExpandPath expands a leading `~` the way Pi does (`normalizePath`). On Windows Pi also takes
// `~\` and turns a Git Bash, MSYS, Cygwin or WSL drive path (`/c/Users/me`) into `C:\Users\me`.
func piExpandPath(path, home string, windows bool) string {
	path = strings.TrimSpace(path)
	if windows && strings.HasPrefix(path, "/") && !strings.HasPrefix(path, "//") && !strings.Contains(path, `\`) {
		if m := piShellDrivePath.FindStringSubmatch(path); m != nil {
			path = strings.ToUpper(m[1]) + `:\` + strings.ReplaceAll(m[2], "/", `\`)
		}
	}
	switch {
	case path == "~":
		return home
	case strings.HasPrefix(path, "~/") || windows && strings.HasPrefix(path, `~\`):
		return filepath.Join(home, path[2:])
	}
	return path
}

// piConfiguredSessionDir ports `PiUsage.configuredSessionDirectory`: the `sessionDir` of a Pi
// `settings.json`, as written. Pi strips a byte-order mark before parsing it (Notepad writes one).
func piConfiguredSessionDir(settingsPath string) string {
	data, err := os.ReadFile(settingsPath)
	if err != nil {
		return ""
	}
	var settings map[string]any
	if json.Unmarshal(bytes.TrimPrefix(data, []byte("\xef\xbb\xbf")), &settings) != nil {
		return ""
	}
	dir, _ := stringValue(settings["sessionDir"])
	return strings.TrimSpace(dir)
}

// piLinkedFolders ports `PiUsage.linkedFolders`: the entries of a sessions folder that link to a
// folder (symbolic links, and junctions on Windows), sorted by name. Pi lists linked project
// folders, but a walk doesn't enter them, so each one is walked on its own; its files keep the
// path through the link.
func piLinkedFolders(dir string) []string {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return nil
	}
	var folders []string
	for _, entry := range entries {
		if entry.IsDir() || entry.Type()&(fs.ModeSymlink|fs.ModeIrregular) == 0 {
			continue
		}
		path := filepath.Join(dir, entry.Name())
		if info, err := os.Stat(path); err == nil && info.IsDir() {
			folders = append(folders, path)
		}
	}
	return folders
}

// piState is the per-file state `PiUsage.parseLine` keeps in `LineContext` (`carry`,
// `sessionModel`): the session's current provider and model, from the latest `model_change` or
// reply, which the summaries take. A carry without a provider clears it. Reset for every file.
type piState struct{ provider, model string }

func (s *piState) carry(provider, model string) { s.provider, s.model = provider, model }

// parsePiLine ports `PiUsage.parseLine`. The exporter reads every file whole on each run, so the
// carried model never needs the Mac's cursor.
func parsePiLine(line []byte, path, account string, prices []Price, state *piState) (Record, bool) {
	// Cheap gates before the JSON parse: usage is always a `"usage":` object, and model changes are
	// the only other lines that matter. Pi writes compact JSON (`JSON.stringify`).
	if !bytes.Contains(line, []byte(`"usage":`)) && !bytes.Contains(line, []byte(`"model_change"`)) {
		return Record{}, false
	}
	entry, ok := piParseObject(line)
	if !ok {
		return Record{}, false
	}
	kind, ok := stringValue(entry["type"])
	if !ok {
		return Record{}, false
	}
	entryMillis, hasEntryTime := int64(0), false
	if seconds, ok := parseDate(entry["timestamp"]); ok {
		entryMillis, hasEntryTime = int64(math.Round(seconds*1000)), true
	}
	switch kind {
	case "model_change":
		if model, ok := piNonEmpty(entry["modelId"]); ok {
			provider, _ := piNonEmpty(entry["provider"])
			state.carry(provider, model)
		}
		return Record{}, false
	case "message":
		message, ok := entry["message"].(map[string]any)
		if !ok {
			return Record{}, false
		}
		millis, hasTime := piMillis(message["timestamp"])
		if !hasTime {
			millis, hasTime = entryMillis, hasEntryTime
		}
		role, _ := stringValue(message["role"])
		switch role {
		case "assistant":
			// The key keeps the requested model; the record names the model that answered.
			model, hasModel := piNonEmpty(message["model"])
			if !hasModel {
				model, hasModel = piNonEmpty(message["responseModel"])
			}
			provider, _ := piNonEmpty(message["provider"])
			if hasModel {
				state.carry(provider, model)
			}
			usage, ok := message["usage"].(map[string]any)
			if !ok {
				return Record{}, false
			}
			recordModel := model
			if answered, ok := piAnsweringModel(message); ok {
				recordModel = answered
			} else if !hasModel {
				recordModel = piUnknownModel
			}
			return piRecord(usage, millis, hasTime, recordModel, provider, []string{"assistant", provider, model}, path, account, prices)
		case "toolResult":
			usage, ok := message["usage"].(map[string]any)
			if !ok {
				return Record{}, false
			}
			callID, _ := piNonEmpty(message["toolCallId"])
			return piRecord(usage, millis, hasTime, piUnknownModel, "", []string{"tool", callID}, path, account, prices)
		}
		return Record{}, false
	case "usage":
		usage, ok := entry["usage"].(map[string]any)
		if !ok {
			return Record{}, false
		}
		model, hasModel := piNonEmpty(entry["model"])
		provider, _ := piNonEmpty(entry["provider"])
		usageKind, _ := piNonEmpty(entry["kind"])
		recordModel := model
		if !hasModel {
			recordModel = piUnknownModel
		}
		return piRecord(usage, entryMillis, hasEntryTime, recordModel, provider, []string{"usage", usageKind, provider, model}, path, account, prices)
	case "compaction", "branch_summary":
		usage, ok := entry["usage"].(map[string]any)
		if !ok {
			return Record{}, false
		}
		model := state.model
		if model == "" {
			model = piUnknownModel
		}
		// The provider and model are carried state, so they stay out of the key: the Mac's full and
		// incremental reads of the same entry must give the same key. The provider names the
		// record's apiKeyHash, and a local runtime's summary costs nothing, like its replies.
		return piRecord(usage, entryMillis, hasEntryTime, model, state.provider, []string{kind}, path, account, prices)
	}
	return Record{}, false
}

// piAnsweringModel ports `PiUsage.answeringModel`: the fallback model that answered an Anthropic
// request, which Pi names in `responseModel` only then and bills at that model's price. Other APIs
// echo the provider's spelling of the requested model there, so it isn't used for them.
func piAnsweringModel(message map[string]any) (string, bool) {
	if api, _ := stringValue(message["api"]); api != "anthropic-messages" {
		return "", false
	}
	return piNonEmpty(message["responseModel"])
}

// piRecord ports `PiUsage.record`: one `usage` object; nothing when it is all zero, implausibly
// large or has no time. `key` starts the request id, which goes on with the time and the four token
// counts.
func piRecord(usage map[string]any, millis int64, hasTime bool, model, provider string, key []string, path, account string, prices []Price) (Record, bool) {
	input := max(0, piInt(usage["input"]))
	output := max(0, piInt(usage["output"]))
	cacheRead := max(0, piInt(usage["cacheRead"]))
	cacheWrite := max(0, piInt(usage["cacheWrite"]))
	if input > piMaxTokens || output > piMaxTokens || cacheRead > piMaxTokens || cacheWrite > piMaxTokens ||
		input+output+cacheRead+cacheWrite <= 0 || !hasTime || millis <= 0 {
		return Record{}, false
	}
	parts := append(append([]string{}, key...), strconv.FormatInt(millis, 10),
		strconv.FormatInt(input, 10), strconv.FormatInt(output, 10), strconv.FormatInt(cacheRead, 10), strconv.FormatInt(cacheWrite, 10))
	apiKeyHash := provider
	if apiKeyHash == "" {
		apiKeyHash = "local-pi"
	}
	record := newRecord(toolPi, account, apiKeyHash, model, millisToTimestamp(float64(millis)),
		int(input), int(output), int(cacheRead+cacheWrite), int(cacheWrite), ptr(strings.Join(parts, "|")), path)
	// Pi's own price for the request (its model catalog, or the provider's reported cost) wins. A
	// zero is kept for a local runtime; elsewhere it usually means a token plan or a custom model
	// without prices, and the cost is estimated.
	cost, _ := usage["cost"].(map[string]any)
	if total, ok := decimalValue(piFloat(cost["total"])); ok && total > 0 {
		record.EstimatedCost = total
	} else if piIsLocalProvider(provider) {
		record.EstimatedCost = 0
	} else {
		record.EstimatedCost = estimateCost(prices, record)
	}
	return record, true
}

// piIsLocalProvider is `localProviders.contains(provider.lowercased())`. Swift lower-cases "İ" to
// "i" plus a combining dot, Go to a plain "i", so a name with it is never one of these.
func piIsLocalProvider(provider string) bool {
	return !strings.ContainsRune(provider, 'İ') && piLocalProviders[strings.ToLower(provider)]
}

// piParseObject is parseObject keeping numbers as written (json.Number), so a token count reads as
// Foundation reads it: 9223372036854775807 is Int.max (a damaged line), while 9223372036854775808,
// which rounds to the same double, isn't an Int and reads as 0.
func piParseObject(line []byte) (map[string]any, bool) {
	decoder := json.NewDecoder(bytes.NewReader(line))
	decoder.UseNumber()
	var obj map[string]any
	if decoder.Decode(&obj) != nil || obj == nil {
		return nil, false
	}
	if _, err := decoder.Token(); err != io.EOF {
		return nil, false // more than one value, as json.Unmarshal refuses
	}
	// A number past the double range (1e400) fails json.Unmarshal, and JSONSerialization.
	if piOverflows(obj) {
		return nil, false
	}
	return obj, true
}

func piOverflows(v any) bool {
	switch t := v.(type) {
	case json.Number:
		_, err := strconv.ParseFloat(string(t), 64)
		return err != nil
	case map[string]any:
		for _, value := range t {
			if piOverflows(value) {
				return true
			}
		}
	case []any:
		for _, value := range t {
			if piOverflows(value) {
				return true
			}
		}
	}
	return false
}

// piInt ports `LocalUsageParser.int` on the NSNumber JSONSerialization makes of a JSON number, the
// same on every platform: an integer that fits Int64 is exact; a fraction, or an exponent form,
// within Int64's range truncates (`as? Int`, or `Int(Double)` below ±9.2e18); an integer past Int64
// (an unsigned or decimal NSNumber) and a double past its range read as 0. Strings and booleans
// read as `intValue` reads them.
func piInt(v any) int64 {
	switch t := v.(type) {
	case json.Number:
		s := string(t)
		if n, err := strconv.ParseInt(s, 10, 64); err == nil {
			return n
		}
		f, err := strconv.ParseFloat(s, 64)
		if err != nil || !strings.ContainsAny(s, ".eE") || f < -(1<<63) || f >= 1<<63 {
			return 0
		}
		return int64(f)
	case string:
		n, err := strconv.ParseInt(t, 10, 64)
		if err != nil {
			return 0
		}
		return n
	}
	return int64(intValue(v))
}

// piFloat is the float64 encoding/json would have decoded a json.Number into, for the shared
// value helpers.
func piFloat(v any) any {
	if n, ok := v.(json.Number); ok {
		f, err := strconv.ParseFloat(string(n), 64)
		if err != nil {
			return nil
		}
		return f
	}
	return v
}

// piNonEmpty is a JSON string with surrounding whitespace trimmed, when anything is left.
func piNonEmpty(v any) (string, bool) {
	s, _ := v.(string)
	s = strings.TrimSpace(s)
	return s, s != ""
}

// piMillis ports `PiUsage.milliseconds`: a JSON number (not a boolean or a string) of milliseconds
// since 1970, before the year 10000, rounded.
func piMillis(v any) (int64, bool) {
	n, ok := v.(json.Number)
	if !ok {
		return 0, false
	}
	ms, err := strconv.ParseFloat(string(n), 64)
	if err != nil || math.IsNaN(ms) || ms <= 0 || ms >= piMaxMillis {
		return 0, false
	}
	return int64(math.Round(ms)), true
}
