package main

import (
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"
)

// This file ports `StrixUsage` (TokenScopeCore): Strix (usestrix/strix, `strix-agent` on PyPI), the
// open-source AI penetration-testing agent. Every scan writes a run folder under `strix_runs` in
// the folder `strix` was started from,
//
//	<folder>\strix_runs\<run-name>\strix.log      (and run.json, .state, reports)
//
// so runs have no fixed home: they are looked for in the home folder and the folders up to two
// levels below it (`strixRunsFolders`; the Mac asks Spotlight instead), and a folder can be named
// with -strix or added in the Windows app. `strix.log` is the scan's Python log, always at DEBUG
// level and only ever appended to (`--resume` continues the same file). Since Strix 1.7.0 every
// attempt against a model provider writes one `llm_request` line:
//
//	2026-12-18 09:15:42.250 DEBUG   example-com_1a2b - strix.llm.request_log: llm_request
//	  route=openai provider=openai upstream=- upstream_error=- model=openai/gpt-6.1-sol
//	  host=api.openai.com outcome=success status=200 request_id=req_0001 response_id=- stream=1
//	  duration_ms=5000 ttft_ms=4000 req_bytes=240000 res_bytes=2000 finish=- in=60000 out=250
//	  cached=4000 cost=- agent=a1b2c3d4 attempt=0
//
// (wrapped here). The time is local, to the millisecond; then the level, the run, the agent and the
// logger. `in` is the whole prompt and `cached` the part read from the cache; `out` includes
// reasoning. A failed attempt carries no tokens. `model` is LiteLLM's `provider/model`: the record
// keeps the part after the last `/`, and the provider is its apiKeyHash. `cost` is LiteLLM's price on
// its route (`-` on the native OpenAI one), kept when positive; a local runtime costs $0, and any
// other request is estimated. Keys are made from the line's content, never from the path, so a run
// folder copied elsewhere is the same records again. Records must equal what the Mac derives from
// the same log; like every reader here, the account is the export's label (the Mac uses the run).

const (
	toolStrix = "Strix"
	// strixUnknownModel is the model of a line that names none.
	strixUnknownModel = "strix"
	// strixMarker starts a request line's message, right after the logger's name.
	strixMarker = ": llm_request "
	// strixMaxTokens: a token count above it is not usage but a damaged line (and could overflow a sum).
	strixMaxTokens = 1 << 50
	// strixSearchDepth is how far below the home folder strixRunsFolders looks for the folder a
	// scan was started from: the home folder itself, and two levels of folders below it.
	strixSearchDepth = 2
)

// strixLocalProviders ports `StrixUsage.localProviders`: LiteLLM's providers for models that run on
// this machine, whose requests cost nothing.
var strixLocalProviders = map[string]bool{"ollama": true, "ollama_chat": true, "lm_studio": true, "llamafile": true}

// parseStrixLine ports `StrixUsage.parseLogLine`, in this computer's time zone.
func parseStrixLine(line []byte, path, account string, prices []Price) (Record, bool) {
	return parseStrixLineIn(line, path, account, prices, time.Local)
}

func parseStrixLineIn(raw []byte, path, account string, prices []Price, zone *time.Location) (Record, bool) {
	line := strings.TrimSuffix(string(raw), "\r") // a log written on Windows
	at := strings.Index(line, strixMarker)
	if at < 0 {
		return Record{}, false
	}
	// `<date> <time>.<ms> <LEVEL> <run> <agent> <logger>`: no colon in it, so the marker isn't part
	// of a longer message that quotes a request line.
	header := line[:at]
	if len(header) < 24 || header[23] != ' ' || strings.Contains(header[23:], ":") {
		return Record{}, false
	}
	stamp := header[:23]
	timestamp, ok := strixLocalTime(stamp, zone)
	if !ok {
		return Record{}, false
	}
	var names []string
	for _, name := range strings.Split(header[24:], " ") {
		if name != "" {
			names = append(names, name)
		}
	}
	if len(names) < 4 || !strixUppercase(names[0]) {
		return Record{}, false
	}
	run := strings.Join(names[1:len(names)-2], " ")

	fields := strixFields(line[at+len(strixMarker):])
	promptText, outputText, cachedText := strixField(fields, "in"), strixField(fields, "out"), strixField(fields, "cached")
	prompt, promptOK := strixCount(promptText)
	output, outputOK := strixCount(outputText)
	if !promptOK && !outputOK || prompt+output <= 0 {
		return Record{}, false
	}
	agent, attempt := fields["agent"], fields["attempt"]
	rawModel := strings.TrimSpace(fields["model"])
	if agent == "" || !strixDigits(attempt) || rawModel == "" {
		return Record{}, false
	}
	// Strix's own ledger reads no more cache than prompt.
	cached, _ := strixCount(cachedText)
	cached = min(cached, prompt)
	provider := strixProvider(fields["provider"], rawModel)

	requestID := strings.Join([]string{run, agent, stamp, rawModel, promptText, outputText, cachedText, attempt, strixField(fields, "request_id")}, "|")
	apiKeyHash := provider
	if apiKeyHash == "" {
		apiKeyHash = "local-strix"
	}
	record := newRecord(toolStrix, account, apiKeyHash, lastPathComponent(rawModel, strixUnknownModel), timestamp,
		prompt-cached, output, cached, 0, ptr(requestID), path)
	if cost, ok := strixPrice(fields["cost"]); strixLocalProviders[provider] {
		record.EstimatedCost = 0
	} else if ok && cost > 0 {
		record.EstimatedCost = cost
	} else {
		record.EstimatedCost = estimateCost(prices, record)
	}
	return record, true
}

// strixFields ports `StrixUsage.fields`: the `key=value` pairs of a request line's message. A value
// runs until the next word that starts with a key (`[a-z_]+=`), so it may hold spaces. A failed
// attempt's line ends with `error=<type>: <message>`, free text that isn't read.
func strixFields(message string) map[string]string {
	fields := map[string]string{}
	key, value, open := "", "", false
	for _, word := range strings.Split(message, " ") {
		if equals := strings.IndexByte(word, '='); equals > 0 && strixKeyName(word[:equals]) {
			if open {
				fields[key] = value
			}
			if word[:equals] == "error" {
				return fields
			}
			key, value, open = word[:equals], word[equals+1:], true
		} else if open {
			value += " " + word
		}
	}
	if open {
		fields[key] = value
	}
	return fields
}

// strixField is a field's text, or "-" when the line has no such key (as Strix writes a value it
// doesn't know).
func strixField(fields map[string]string, key string) string {
	if value, ok := fields[key]; ok {
		return value
	}
	return "-"
}

func strixKeyName(name string) bool {
	for i := 0; i < len(name); i++ {
		if c := name[i]; (c < 'a' || c > 'z') && c != '_' {
			return false
		}
	}
	return true
}

func strixUppercase(name string) bool {
	for i := 0; i < len(name); i++ {
		if name[i] < 'A' || name[i] > 'Z' {
			return false
		}
	}
	return true
}

func strixDigits(text string) bool {
	for i := 0; i < len(text); i++ {
		if text[i] < '0' || text[i] > '9' {
			return false
		}
	}
	return text != ""
}

// strixCount is a token count as the line writes it: digits, at most strixMaxTokens. `-` (not
// reported) is not a count.
func strixCount(text string) (int, bool) {
	if !strixDigits(text) {
		return 0, false
	}
	value, err := strconv.Atoi(text)
	if err != nil || value > strixMaxTokens {
		return 0, false
	}
	return value, true
}

// strixPrice is LiteLLM's cost, `%.6f` dollars; `-` or anything else is no price.
func strixPrice(text string) (float64, bool) {
	parts := strings.Split(text, ".")
	if len(parts) > 2 {
		return 0, false
	}
	for _, part := range parts {
		if !strixDigits(part) {
			return 0, false
		}
	}
	value, err := strconv.ParseFloat(text, 64)
	return value, err == nil
}

// strixLocalTime ports `StrixUsage.localTime`: `2026-12-18 09:15:42.250` in `zone`, the time zone
// the line was written in, as the timestamp Foundation reports for it.
func strixLocalTime(text string, zone *time.Location) (float64, bool) {
	if len(text) != 23 || text[4] != '-' || text[7] != '-' || text[10] != ' ' || text[13] != ':' || text[16] != ':' || text[19] != '.' {
		return 0, false
	}
	number := func(from, to int) (int, bool) {
		value := 0
		for i := from; i < to; i++ {
			if text[i] < '0' || text[i] > '9' {
				return 0, false
			}
			value = value*10 + int(text[i]-'0')
		}
		return value, true
	}
	year, ok1 := number(0, 4)
	month, ok2 := number(5, 7)
	day, ok3 := number(8, 10)
	hour, ok4 := number(11, 13)
	minute, ok5 := number(14, 16)
	second, ok6 := number(17, 19)
	millis, ok7 := number(20, 23)
	if !(ok1 && ok2 && ok3 && ok4 && ok5 && ok6 && ok7) || month < 1 || month > 12 || day < 1 || day > 31 || hour > 23 || minute > 59 || second > 59 {
		return 0, false
	}
	seconds := time.Date(year, time.Month(month), day, hour, minute, second, 0, zone).Unix()
	return millisToTimestamp(float64(seconds*1000 + int64(millis))), true
}

// strixProvider is the line's `provider`, else the provider part of its model; "" when neither
// names one.
func strixProvider(field, model string) string {
	if field = strings.TrimSpace(field); field != "" && field != "-" {
		return field
	}
	if slash := strings.IndexByte(model, '/'); slash > 0 {
		return model[:slash]
	}
	return ""
}

// strixRunsFolders lists the `strix_runs` folders of the home folder and of the folders up to
// strixSearchDepth levels below it. Hidden folders, AppData, Library and node_modules are passed
// over, and so are links (a junction such as `Application Data` can't be listed anyway).
func strixRunsFolders(home string) []string {
	var folders []string
	var visit func(dir string, depth int)
	visit = func(dir string, depth int) {
		entries, err := os.ReadDir(dir)
		if err != nil {
			return
		}
		for _, entry := range entries {
			name := entry.Name()
			path := filepath.Join(dir, name)
			if name == "strix_runs" {
				if info, err := os.Stat(path); err == nil && info.IsDir() {
					folders = append(folders, path)
				}
				continue
			}
			if depth < strixSearchDepth && entry.IsDir() && !strings.HasPrefix(name, ".") && !strings.HasPrefix(name, "$") &&
				name != "AppData" && name != "Library" && name != "node_modules" {
				visit(path, depth+1)
			}
		}
	}
	visit(home, 0)
	sort.Strings(folders)
	return folders
}

// strixLogs lists the logs a location names, in sorted order: the file itself, or every
// `strix.log` in or below the folder (a run, a `strix_runs` folder, or any folder above them).
// Files another location already covers are skipped.
func strixLogs(root string, readFiles map[string]bool) ([]string, bool, error) {
	info, err := os.Stat(root)
	if err != nil {
		if os.IsNotExist(err) {
			return nil, false, nil
		}
		return nil, false, err
	}
	var logs []string
	var walkErr error
	if !info.IsDir() {
		logs = []string{root}
	} else {
		// As in jsonlFiles: a trailing separator lets WalkDir enter a folder that is itself a link.
		start := root
		if !os.IsPathSeparator(start[len(start)-1]) {
			start += string(filepath.Separator)
		}
		walkErr = filepath.WalkDir(start, func(path string, d fs.DirEntry, err error) error {
			if err != nil {
				walkErr = errors.Join(walkErr, err)
				return nil
			}
			if !d.IsDir() && d.Name() == "strix.log" {
				logs = append(logs, path)
			}
			return nil
		})
	}
	sort.Strings(logs)
	unique := logs[:0]
	for _, log := range logs {
		if key := pathKey(log); !readFiles[key] {
			readFiles[key] = true
			unique = append(unique, log)
		}
	}
	return unique, true, walkErr
}

// readStrixLog reads a log with readLog and hands on only the lines that end with a newline, like
// the Mac adapter: a line Strix is still writing could parse, cut short, into the wrong record
// (`attempt=1` of `attempt=12`). readLog hands every line on without its "\n", the last one even
// when it has none, so each line is held back until the next one arrives, and the last one until
// the byte after it, read once readLog is done, turns out to be a newline. Strix only appends to
// its log, so a byte once written never changes.
func readStrixLog(readLog func(string, func([]byte)) error, path string, handle func([]byte)) error {
	var pending []byte
	held := false
	var offset int64
	err := readLog(path, func(line []byte) {
		if held {
			handle(pending)
			offset += int64(len(pending)) + 1
		}
		pending = append(pending[:0], line...)
		held = true
	})
	if held && strixNewlineAt(path, offset+int64(len(pending))) {
		handle(pending)
	}
	return err
}

func strixNewlineAt(path string, offset int64) bool {
	file, err := os.Open(path)
	if err != nil {
		return false
	}
	defer file.Close()
	b := make([]byte, 1)
	n, _ := file.ReadAt(b, offset)
	return n == 1 && b[0] == '\n'
}
