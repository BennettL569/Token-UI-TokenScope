package main

import (
	"database/sql"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"unicode/utf8"
)

// This file ports `AntigravityUsageAdapter` (TokenScopeCore): Google Antigravity's desktop app and
// its `agy` CLI keep one SQLite database per conversation under `~/.gemini/antigravity/conversations`
// and `~/.gemini/antigravity-cli/conversations` (the same layout on Windows, under the user
// profile). Every model call is a row of `gen_metadata` holding a protobuf
// `CortexStepGeneratorMetadata`; see the Swift adapter for the field map. Records must equal what
// the Mac derives from the same database: same keys, tokens, model, timestamp and cost.

const toolAntigravity = "Antigravity"

// antigravityDatabases mirrors `AntigravityUsageAdapter.discoverDatabases` for one root: `~/.gemini`
// (each child directory's `conversations/`), one app-data directory, a `conversations` directory,
// or a database file. Sorted.
func antigravityDatabases(root string) ([]string, bool) {
	info, err := os.Stat(root)
	if err != nil {
		return nil, false
	}
	if !info.IsDir() {
		if strings.HasSuffix(root, ".db") {
			return []string{root}, true
		}
		return nil, true
	}
	isDir := func(path string) bool {
		info, err := os.Stat(path)
		return err == nil && info.IsDir()
	}
	inConversations := func(dir string) []string {
		entries, err := os.ReadDir(dir)
		if err != nil {
			return nil
		}
		var found []string
		for _, entry := range entries {
			name := entry.Name()
			if strings.HasSuffix(name, ".db") && !strings.HasPrefix(name, ".") {
				found = append(found, filepath.Join(dir, name))
			}
		}
		return found
	}
	var found []string
	switch own := filepath.Join(root, "conversations"); {
	case filepath.Base(root) == "conversations":
		found = inConversations(root)
	case isDir(own):
		found = inConversations(own)
	default:
		entries, _ := os.ReadDir(root)
		for _, entry := range entries {
			if strings.HasPrefix(entry.Name(), ".") {
				continue
			}
			if dir := filepath.Join(root, entry.Name(), "conversations"); isDir(dir) {
				found = append(found, inConversations(dir)...)
			}
		}
	}
	sort.Strings(found)
	return found, true
}

// readAntigravity reads every generation of one conversation database.
func readAntigravity(path string, opts options, add func(Record)) error {
	db, err := openReadOnly(path)
	if err != nil {
		return err
	}
	defer db.Close()
	rows, err := db.Query("SELECT idx, data FROM gen_metadata ORDER BY idx")
	if err != nil {
		return fmt.Errorf("%s: %w", path, err)
	}
	defer rows.Close()

	conversationID := strings.TrimSuffix(filepath.Base(path), filepath.Ext(path))
	appDataDir := filepath.Base(filepath.Dir(filepath.Dir(path)))
	fallback := 0.0
	if info, err := os.Stat(path); err == nil {
		fallback = float64(info.ModTime().UnixNano()) / 1e9
	}
	type pending struct {
		idx        int64
		generation agyGeneration
	}
	var generations []pending
	for rows.Next() {
		var idx int64
		var data []byte
		if err := rows.Scan(&idx, &data); err != nil {
			return fmt.Errorf("%s: %w", path, err)
		}
		if generation, ok := parseAgyGeneration(data); ok {
			generations = append(generations, pending{idx, generation})
		}
	}
	if err := rows.Err(); err != nil {
		return fmt.Errorf("%s: %w", path, err)
	}
	rows.Close()

	for _, g := range generations {
		key := g.generation.key()
		if key == "" {
			key = fmt.Sprintf("%s:gen:%d", conversationID, g.idx)
		}
		timestamp, ok := g.generation.createdAt, g.generation.hasCreatedAt
		if !ok && len(g.generation.stepIndices) > 0 {
			timestamp, ok = agyStepCreatedAt(db, g.generation.stepIndices[0])
		}
		if !ok {
			timestamp = fallback
		}
		for _, r := range agyRecords(g.generation, key, appDataDir, timestamp, path, opts) {
			add(r)
		}
	}
	return nil
}

// agyRecords ports `AntigravityUsageAdapter.records(for:…)`: the final usage, plus every attempt in
// `retry_infos` with its own message id and usage of its own.
func agyRecords(g agyGeneration, key, appDataDir string, timestamp float64, rawSource string, opts options) []Record {
	model := agyModelName(g.responseModel, g.responseModelFull, g.displayName)
	if appDataDir == "" {
		appDataDir = "antigravity"
	}
	record := func(u agyUsage, requestID string) Record {
		r := newRecord(toolAntigravity, opts.account, appDataDir, model, timestamp, u.input, u.output, u.cacheRead+u.cacheWrite, u.cacheWrite, ptr(requestID), rawSource)
		r.EstimatedCost = estimateCost(opts.prices, r)
		return r
	}
	var records []Record
	if g.hasUsage && g.usage.hasTokens() {
		records = append(records, record(g.usage, key))
	}
	seen := map[string]bool{}
	if g.hasUsage && g.usage.messageID != "" {
		seen[g.usage.messageID] = true
	}
	for _, attempt := range g.retryUsages {
		if !attempt.hasTokens() || attempt.messageID == "" || seen[attempt.messageID] {
			continue
		}
		seen[attempt.messageID] = true
		records = append(records, record(attempt, key+":attempt:"+attempt.messageID))
	}
	return records
}

// agyStepCreatedAt reads `CortexStepMetadata.created_at` (field 1) of one `steps` row.
func agyStepCreatedAt(db *sql.DB, step int64) (float64, bool) {
	var metadata []byte
	if err := db.QueryRow("SELECT metadata FROM steps WHERE idx = ?", step).Scan(&metadata); err != nil {
		return 0, false
	}
	var created float64
	found := false
	pbFields(metadata, func(f pbField) bool {
		if f.number == 1 && f.wireType == pbLen {
			created, found = agyTimestamp(f.payload)
		}
		return !found
	})
	return created, found
}

// MARK: - Model names

var agyThinkingLevels = []string{"-minimal", "-low", "-medium", "-high", "-xhigh", "-max"}

// agyModelName ports `AntigravityUsageAdapter.modelName`.
func agyModelName(responseModel, responseModelFull, displayName string) string {
	for _, candidate := range []string{responseModel, responseModelFull} {
		if name := agyNormalizedModelID(candidate); name != "" {
			return name
		}
	}
	if displayName != "" {
		text := displayName
		if open := strings.Index(text, "("); open >= 0 {
			text = text[:open]
		}
		slug := strings.Join(strings.Fields(strings.ToLower(strings.TrimSpace(text))), "-")
		if strings.HasPrefix(slug, "claude-") {
			slug = strings.ReplaceAll(slug, ".", "-")
		}
		if name := agyNormalizedModelID(slug); name != "" {
			return name
		}
	}
	return "antigravity"
}

func agyNormalizedModelID(raw string) string {
	id := strings.ToLower(strings.TrimSpace(raw))
	if slash := strings.LastIndex(id, "/"); slash >= 0 {
		id = id[slash+1:]
	}
	if at := strings.Index(id, "@"); at >= 0 {
		id = id[:at]
	}
	for _, suffix := range agyThinkingLevels {
		if strings.HasSuffix(id, suffix) {
			if len(id) > len(suffix) {
				id = strings.TrimSuffix(id, suffix)
			}
			break
		}
	}
	return id
}

// MARK: - Protobuf

type agyUsage struct {
	input, output, cacheRead, cacheWrite int
	messageID                            string
}

func (u agyUsage) hasTokens() bool { return u.input+u.output+u.cacheRead+u.cacheWrite > 0 }

type agyGeneration struct {
	usage                                         agyUsage
	hasUsage                                      bool
	retryUsages                                   []agyUsage
	responseModel, responseModelFull, displayName string
	requestID                                     string
	stepIndices                                   []int64
	createdAt                                     float64
	hasCreatedAt                                  bool
}

// key is `request:<request_id>`, else `message:<message_id>`, else "" (the row's position).
func (g agyGeneration) key() string {
	if g.requestID != "" {
		return "request:" + g.requestID
	}
	if g.hasUsage && g.usage.messageID != "" {
		return "message:" + g.usage.messageID
	}
	return ""
}

// parseAgyGeneration ports `AntigravityUsageAdapter.parseGeneration`; false when the blob isn't
// well-formed protobuf.
func parseAgyGeneration(b []byte) (agyGeneration, bool) {
	var g agyGeneration
	ok := pbFields(b, func(f pbField) bool {
		switch {
		case f.number == 1 && f.wireType == pbLen:
			return parseAgyChatModel(f.payload, &g)
		case f.number == 2 && f.wireType == pbVarint:
			g.stepIndices = append(g.stepIndices, int64(f.value))
		case f.number == 2 && f.wireType == pbLen:
			return pbPackedVarints(f.payload, func(v uint64) { g.stepIndices = append(g.stepIndices, int64(v)) })
		}
		return true
	})
	return g, ok
}

func parseAgyChatModel(b []byte, g *agyGeneration) bool {
	return pbFields(b, func(f pbField) bool {
		if f.wireType != pbLen {
			return true
		}
		switch f.number {
		case 4:
			usage, ok := parseAgyUsage(f.payload)
			if !ok {
				return false
			}
			g.usage, g.hasUsage = usage, true
		case 9: // ChatStartMetadata.created_at = 4
			return pbFields(f.payload, func(start pbField) bool {
				if start.number == 4 && start.wireType == pbLen {
					g.createdAt, g.hasCreatedAt = agyTimestamp(start.payload)
				}
				return true
			})
		case 17: // RetryInfo.usage = 2
			return pbFields(f.payload, func(retry pbField) bool {
				if retry.number == 2 && retry.wireType == pbLen {
					if usage, ok := parseAgyUsage(retry.payload); ok {
						g.retryUsages = append(g.retryUsages, usage)
					}
				}
				return true
			})
		case 19:
			g.responseModel = pbString(f.payload)
		case 20: // map<string, string> entry
			var key, value string
			ok := pbFields(f.payload, func(entry pbField) bool {
				if entry.wireType == pbLen {
					switch entry.number {
					case 1:
						key = pbString(entry.payload)
					case 2:
						value = pbString(entry.payload)
					}
				}
				return true
			})
			if ok && key == "request_id" {
				g.requestID = value
			}
			return ok
		case 21:
			g.displayName = pbString(f.payload)
		case 22:
			g.responseModelFull = pbString(f.payload)
		}
		return true
	})
}

func parseAgyUsage(b []byte) (agyUsage, bool) {
	var u agyUsage
	var thinking, response int
	ok := pbFields(b, func(f pbField) bool {
		switch {
		case f.wireType == pbVarint && f.number == 2:
			u.input = agyCount(f.value)
		case f.wireType == pbVarint && f.number == 3:
			u.output = agyCount(f.value)
		case f.wireType == pbVarint && f.number == 4:
			u.cacheWrite = agyCount(f.value)
		case f.wireType == pbVarint && f.number == 5:
			u.cacheRead = agyCount(f.value)
		case f.wireType == pbLen && f.number == 7:
			u.messageID = pbString(f.payload)
		case f.wireType == pbVarint && f.number == 9:
			thinking = agyCount(f.value)
		case f.wireType == pbVarint && f.number == 10:
			response = agyCount(f.value)
		}
		return true
	})
	// output_tokens is thinking + response; take the parts' sum should a provider leave the
	// thinking out of it. Counts are capped at 2^50, so the sum can't overflow.
	u.output = max(u.output, thinking+response)
	return u, ok
}

// agyTimestamp reads a `google.protobuf.Timestamp`; false outside 1970…5138.
func agyTimestamp(b []byte) (float64, bool) {
	var seconds, nanos uint64
	ok := pbFields(b, func(f pbField) bool {
		if f.wireType == pbVarint {
			switch f.number {
			case 1:
				seconds = f.value
			case 2:
				nanos = f.value
			}
		}
		return true
	})
	if !ok || seconds == 0 || seconds >= 100_000_000_000 || nanos >= 1_000_000_000 {
		return 0, false
	}
	return float64(seconds) + float64(nanos)/1e9, true
}

func agyCount(v uint64) int { return int(min(v, 1<<50)) }

// A minimal protobuf wire-format reader, like `ProtobufWire` in TokenScopeCore: malformed input
// stops the walk and reports failure, never panics.

const (
	pbVarint  = 0
	pbFixed64 = 1
	pbLen     = 2
	pbFixed32 = 5
)

type pbField struct {
	number   uint64
	wireType uint64
	value    uint64
	payload  []byte
}

// pbFields calls body for each field of b until it returns false; true when every field was
// well-formed and body never returned false.
func pbFields(b []byte, body func(pbField) bool) bool {
	for pos := 0; pos < len(b); {
		tag, n := pbReadVarint(b[pos:])
		if n == 0 {
			return false
		}
		pos += n
		f := pbField{number: tag >> 3, wireType: tag & 7}
		if f.number == 0 {
			return false
		}
		switch f.wireType {
		case pbVarint:
			v, n := pbReadVarint(b[pos:])
			if n == 0 {
				return false
			}
			f.value = v
			pos += n
		case pbFixed64, pbFixed32:
			width := 8
			if f.wireType == pbFixed32 {
				width = 4
			}
			if len(b)-pos < width {
				return false
			}
			f.payload = b[pos : pos+width]
			pos += width
		case pbLen:
			length, n := pbReadVarint(b[pos:])
			if n == 0 || length > uint64(len(b)-pos-n) {
				return false
			}
			pos += n
			f.payload = b[pos : pos+int(length)]
			pos += int(length)
		default:
			return false
		}
		if !body(f) {
			return false
		}
	}
	return true
}

func pbPackedVarints(b []byte, body func(uint64)) bool {
	for pos := 0; pos < len(b); {
		v, n := pbReadVarint(b[pos:])
		if n == 0 {
			return false
		}
		body(v)
		pos += n
	}
	return true
}

// pbReadVarint returns the value and its length in bytes, or a length of 0 when b doesn't start
// with a complete varint of at most 10 bytes.
func pbReadVarint(b []byte) (uint64, int) {
	var v uint64
	for i := 0; i < len(b) && i < 10; i++ {
		v |= uint64(b[i]&0x7f) << (7 * i)
		if b[i]&0x80 == 0 {
			return v, i + 1
		}
	}
	return 0, 0
}

// pbString is the payload as text, or "" when it isn't valid UTF-8 (Swift's `String(bytes:encoding:)`
// gives nil there).
func pbString(b []byte) string {
	if !utf8.Valid(b) {
		return ""
	}
	return string(b)
}
