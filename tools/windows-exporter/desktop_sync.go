//go:build desktop

package main

import (
	"bytes"
	"compress/flate"
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"regexp"
	"sort"
	"strconv"
	"sync"
	"time"
)

// The wire format, revision selection, digest field order and ownership rules
// are shared with TokenScopeCore/Services/UsageSync.swift.
type syncSlot struct {
	Device string
	Week   int64
}
type syncFile struct {
	syncSlot
	Revision int64
	Digest   string
	Size     int64
}

var syncName = regexp.MustCompile(`^usage_([0-9a-f]+)_w(-?[0-9]+)_r([0-9]+)_([0-9a-f]+)_([0-9]+)\.tokenscope$`)

func parseSyncFile(s string) (syncFile, bool) {
	m := syncName.FindStringSubmatch(s)
	if m == nil {
		return syncFile{}, false
	}
	week, e1 := strconv.ParseInt(m[2], 10, 64)
	rev, e2 := strconv.ParseInt(m[3], 10, 64)
	n, e3 := strconv.ParseInt(m[5], 10, 64)
	f := syncFile{syncSlot{m[1], week}, rev, m[4], n}
	return f, e1 == nil && e2 == nil && e3 == nil && n < math.MaxInt64 && f.name() == s
}
func (f syncFile) name() string {
	return fmt.Sprintf("usage_%s_w%d_r%d_%s_%d.tokenscope", f.Device, f.Week, f.Revision, f.Digest, f.Size)
}
func usageWeek(ts float64) int64 { return int64(math.Floor(ts / 604800)) }

type weekPack struct {
	Records   []Record
	Retracted []string
}

func (p weekPack) digest() string {
	hash := sha256.New()
	for _, r := range p.Records {
		id := "\x00"
		if r.RequestID != nil {
			id = *r.RequestID
		}
		for _, s := range []string{r.DedupeKey, r.Source, r.AccountID, r.APIKeyHash, r.Model, id, r.RawSource} {
			io.WriteString(hash, s)
			io.WriteString(hash, "\x01")
		}
		fmt.Fprintf(hash, "%d %d %d %d %d %d\x02", math.Float64bits(r.Timestamp), r.InputTokens, r.OutputTokens, r.CacheTokens, r.CacheCreationTokens, math.Float64bits(r.EstimatedCost))
	}
	for _, key := range p.Retracted {
		io.WriteString(hash, key)
		io.WriteString(hash, "\x03")
	}
	return hex.EncodeToString(hash.Sum(nil)[:8])
}

type syncBackup struct {
	Backup
	Retracted []string `json:"retractedKeys,omitempty"`
}

func (p weekPack) encode() ([]byte, error) {
	records := make([]Record, len(p.Records))
	copy(records, p.Records)
	for i := range records {
		records[i].ID = ""
	}
	b := syncBackup{newBackup(records, time.Now()), p.Retracted}
	b.AppVersion = "TokenScope Windows " + desktopVersion
	var buf bytes.Buffer
	w, err := flate.NewWriter(&buf, flate.DefaultCompression)
	if err != nil {
		return nil, err
	}
	if err = json.NewEncoder(w).Encode(b); err != nil {
		w.Close()
		return nil, err
	}
	if err = w.Close(); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}

func decodeSyncFile(data []byte, f syncFile) (weekPack, error) {
	invalid := errors.New("Invalid TokenScope sync file")
	if int64(len(data)) != f.Size {
		return weekPack{}, invalid
	}
	r := flate.NewReader(bytes.NewReader(data))
	defer r.Close()
	var b syncBackup
	dec := json.NewDecoder(r)
	if err := dec.Decode(&b); err != nil {
		return weekPack{}, err
	}
	if dec.Decode(new(any)) != io.EOF || b.Format != "tokenscope-backup" || b.FormatVersion != 1 || b.Records == nil || b.RecordCount != len(b.Records) {
		return weekPack{}, invalid
	}
	p := weekPack{b.Records, b.Retracted}
	if p.digest() != f.Digest {
		return weekPack{}, invalid
	}
	for i := range p.Records {
		r := &p.Records[i]
		if r.DedupeKey == "" || r.Source == "" || r.Timestamp < -62135596800 || r.Timestamp >= 253402300800 || usageWeek(r.Timestamp) != f.Week || r.InputTokens < 0 || r.OutputTokens < 0 || r.CacheTokens < 0 || r.CacheCreationTokens < 0 || r.CacheCreationTokens > r.CacheTokens {
			return weekPack{}, invalid
		}
		normalizeBackupRecord(r)
		r.ID = uuidFromKey(r.DedupeKey)
	}
	return p, nil
}

type syncRow struct {
	Record
	Origin string
}
type rowsByKey map[string]syncRow
type queryRows interface {
	Query(string, ...any) (*sql.Rows, error)
}

func loadSyncRows(q queryRows) (rowsByKey, error) {
	rows, err := q.Query("SELECT " + usageFields + ",COALESCE(sync_device,'') FROM usage")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	all := rowsByKey{}
	for rows.Next() {
		var origin string
		r, err := readRecord(rows, &origin)
		if err != nil {
			return nil, err
		}
		all[r.DedupeKey] = syncRow{r, origin}
	}
	return all, rows.Err()
}

type catalog struct {
	current  map[syncSlot]syncFile
	revision map[syncSlot]int64
}

func indexListing(list []listedFile) catalog {
	c := catalog{map[syncSlot]syncFile{}, map[syncSlot]int64{}}
	for _, item := range list {
		f, ok := parseSyncFile(item.Name)
		if !ok {
			continue
		}
		slot := f.syncSlot
		c.revision[slot] = max(c.revision[slot], f.Revision)
		if item.Size >= 0 && item.Size != f.Size {
			continue
		}
		prev, ok := c.current[slot]
		if !ok || f.Revision > prev.Revision || f.Revision == prev.Revision && f.Digest > prev.Digest {
			c.current[slot] = f
		}
	}
	return c
}
func weeklyPacks(rows rowsByKey, retracted map[string]int64, c catalog, device string) map[int64]*weekPack {
	weeks := map[int64]*weekPack{}
	get := func(w int64) *weekPack {
		if weeks[w] == nil {
			weeks[w] = &weekPack{}
		}
		return weeks[w]
	}
	for slot := range c.current {
		if slot.Device == device {
			get(slot.Week)
		}
	}
	for _, r := range rows {
		w := usageWeek(r.Timestamp)
		if _, present := c.current[syncSlot{r.Origin, w}]; r.Origin != "" && present {
			continue
		}
		p := get(w)
		p.Records = append(p.Records, r.Record)
	}
	for key, w := range retracted {
		if r, ok := rows[key]; ok && r.Origin == "" {
			continue
		}
		p := get(w)
		p.Retracted = append(p.Retracted, key)
	}
	for _, p := range weeks {
		sort.Slice(p.Records, func(i, j int) bool {
			a, b := p.Records[i], p.Records[j]
			if a.Timestamp != b.Timestamp {
				return a.Timestamp < b.Timestamp
			}
			return a.DedupeKey < b.DedupeKey
		})
		sort.Strings(p.Retracted)
	}
	return weeks
}

type downloaded struct {
	file syncFile
	pack weekPack
}
type syncResult struct {
	Added, Downloaded, Uploaded, Unreadable int
	Completed                               string
}
type syncEngine struct {
	db                *sql.DB
	guard             *sync.Mutex
	client            *davClient
	device, backupDir string
}

func (e syncEngine) snapshot() error {
	tx, err := e.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	return safetyBackup(tx, e.backupDir, "sync")
}

// Only a record previously mirrored from this device may be updated or
// retracted by it. Absence without a retraction adopts the surviving copy.
func mergeDownload(all rowsByKey, changed map[string]bool, retracted map[string]int64, device string, d downloaded) {
	origin := d.file.Device
	if origin == device {
		for _, key := range d.pack.Retracted {
			retracted[key] = d.file.Week
		}
		for _, r := range d.pack.Records {
			old, exists := all[r.DedupeKey]
			_, removed := retracted[r.DedupeKey]
			if (!exists || old.Origin != "") && !removed {
				all[r.DedupeKey] = syncRow{Record: r}
				changed[r.DedupeKey] = true
			}
		}
		return
	}
	seen := map[string]bool{}
	for _, r := range d.pack.Records {
		key := r.DedupeKey
		seen[key] = true
		if old, ok := all[key]; !ok || old.Origin == origin {
			all[key] = syncRow{r, origin}
			changed[key] = true
		}
	}
	for _, key := range d.pack.Retracted {
		if all[key].Origin == origin {
			delete(all, key)
			changed[key] = true
		}
	}
	for key, r := range all {
		if r.Origin == origin && usageWeek(r.Timestamp) == d.file.Week && !seen[key] {
			r.Origin = ""
			all[key] = r
			changed[key] = true
		}
	}
}

func (e syncEngine) merge(downloads []downloaded, c catalog, held map[string]bool, retracted map[string]int64) (map[int64]*weekPack, int, error) {
	e.guard.Lock()
	defer e.guard.Unlock()
	all, err := loadSyncRows(e.db)
	if err != nil {
		return nil, 0, err
	}
	before := len(all)
	known := map[string]bool{}
	for name := range held {
		if f, ok := parseSyncFile(name); ok {
			known[f.Device] = true
		}
	}
	for _, d := range downloads {
		if before > 0 && d.file.Device != e.device && (!known[d.file.Device] || len(d.pack.Retracted) > 0) {
			if err = e.snapshot(); err != nil {
				return nil, 0, err
			}
			break
		}
	}
	changed := map[string]bool{}
	for _, d := range downloads {
		mergeDownload(all, changed, retracted, e.device, d)
		if d.file.Device != e.device {
			held[d.file.name()] = true
		}
	}
	retained := map[string]bool{}
	for _, f := range c.current {
		if held[f.name()] {
			retained[f.name()] = true
		}
	}
	tx, err := e.db.Begin()
	if err != nil {
		return nil, 0, err
	}
	defer tx.Rollback()
	byOrigin := map[string][]Record{}
	for key := range changed {
		if r, ok := all[key]; ok {
			byOrigin[r.Origin] = append(byOrigin[r.Origin], r.Record)
		} else if _, err = tx.Exec("DELETE FROM usage WHERE dedupe=?", key); err != nil {
			return nil, 0, err
		}
	}
	for origin, records := range byOrigin {
		var owner any
		if origin != "" {
			owner = origin
		}
		if _, err = putRecordsAs(tx, records, true, owner); err != nil {
			return nil, 0, err
		}
	}
	if err = saveMeta(tx, "sync-held", retained); err != nil {
		return nil, 0, err
	}
	if err = saveMeta(tx, "sync-retracted", retracted); err != nil {
		return nil, 0, err
	}
	if err = tx.Commit(); err != nil {
		return nil, 0, err
	}
	return weeklyPacks(all, retracted, c, e.device), max(0, len(all)-before), nil
}

func (e syncEngine) exchange(ctx context.Context) (syncResult, error) {
	var result syncResult
	list, err := e.client.list(ctx)
	if err != nil {
		return result, err
	}
	c := indexListing(list)
	recovered, retries, err := e.retryUploads(ctx, c)
	result.Uploaded = retries
	if err != nil {
		return result, err
	}
	if recovered {
		list, err = e.client.list(ctx)
		if err != nil {
			return result, err
		}
		c = indexListing(list)
	}
	held := map[string]bool{}
	retracted := map[string]int64{}
	if err = readMeta(e.db, "sync-held", &held); err != nil {
		return result, err
	}
	if err = readMeta(e.db, "sync-retracted", &retracted); err != nil {
		return result, err
	}
	rows, err := loadSyncRows(e.db)
	if err != nil {
		return result, err
	}
	local := weeklyPacks(rows, retracted, c, e.device)
	var downloads []downloaded
	readBack := map[syncFile]bool{}
	for _, f := range c.current {
		if f.Device == e.device {
			if p := local[f.Week]; p != nil && p.digest() == f.Digest {
				continue
			}
		} else if held[f.name()] {
			continue
		}
		data, err := e.client.read(ctx, f)
		if err != nil {
			return result, err
		}
		if data == nil {
			continue
		}
		pack, err := decodeSyncFile(data, f)
		if err != nil {
			result.Unreadable++
			continue
		}
		downloads = append(downloads, downloaded{f, pack})
		readBack[f] = true
	}
	sort.Slice(downloads, func(i, j int) bool {
		a, b := downloads[i].file, downloads[j].file
		if a.Week == b.Week {
			return a.Device < b.Device
		}
		return a.Week > b.Week
	})
	result.Downloaded = len(downloads)
	weeks, added, err := e.merge(downloads, c, held, retracted)
	if err != nil {
		return result, err
	}
	result.Added = added
	uploads := map[syncSlot]syncFile{}
	for w, p := range weeks {
		slot := syncSlot{e.device, w}
		digest := p.digest()
		if old, ok := c.current[slot]; ok && (old.Digest == digest || !readBack[old]) {
			continue
		}
		data, err := p.encode()
		if err != nil {
			return result, err
		}
		if c.revision[slot] == math.MaxInt64 {
			return result, errors.New("WebDAV revision limit reached")
		}
		f := syncFile{slot, c.revision[slot] + 1, digest, int64(len(data))}
		if _, err = e.db.Exec("INSERT OR REPLACE INTO sync_outbox(name,payload) VALUES(?,?)", f.name(), data); err != nil {
			return result, err
		}
		if err = e.client.change(ctx, "PUT", f, data); err != nil {
			return result, err
		}
		uploads[slot] = f
		result.Uploaded++
	}
	if err = e.confirmUploads(ctx, uploads); err != nil {
		return result, err
	}
	result.Completed = time.Now().Format(time.RFC3339)
	return result, nil
}

// A timeout can occur after the server accepted a PUT. Keep its exact bytes
// until verified, so an interrupted or damaged upload is repairable on restart.
func (e syncEngine) retryUploads(ctx context.Context, c catalog) (bool, int, error) {
	rows, err := e.db.Query("SELECT name,payload FROM sync_outbox")
	if err != nil {
		return false, 0, err
	}
	pending := map[syncFile][]byte{}
	for rows.Next() {
		var name string
		var data []byte
		if err = rows.Scan(&name, &data); err != nil {
			rows.Close()
			return false, 0, err
		}
		f, ok := parseSyncFile(name)
		if !ok {
			rows.Close()
			return false, 0, errors.New("Invalid pending sync file")
		}
		pending[f] = data
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return false, 0, err
	}
	uploads := map[syncSlot]syncFile{}
	count := 0
	for f, data := range pending {
		current := c.current[f.syncSlot]
		if f.Device != e.device || current.Revision > f.Revision {
			if _, err = e.db.Exec("DELETE FROM sync_outbox WHERE name=?", f.name()); err != nil {
				return false, count, err
			}
			continue
		}
		if _, err = decodeSyncFile(data, f); err != nil {
			return false, count, fmt.Errorf("Invalid queued upload: %w", err)
		}
		if current == f {
			remote, err := e.client.read(ctx, f)
			if err != nil {
				return false, count, err
			}
			if _, err = decodeSyncFile(remote, f); err == nil {
				uploads[f.syncSlot] = f
				continue
			}
		}
		if err = e.client.change(ctx, "PUT", f, data); err != nil {
			return false, count, err
		}
		count++
		uploads[f.syncSlot] = f
	}
	return len(uploads) > 0, count, e.confirmUploads(ctx, uploads)
}

func (e syncEngine) confirmUploads(ctx context.Context, uploads map[syncSlot]syncFile) error {
	if len(uploads) == 0 {
		return nil
	}
	listed, err := e.client.list(ctx)
	if err != nil {
		return err
	}
	latest := indexListing(listed)
	for slot, f := range uploads {
		if latest.current[slot] != f {
			return errors.New("WebDAV upload has not been confirmed; retry sync")
		}
		data, err := e.client.read(ctx, f)
		if err != nil {
			return err
		}
		if _, err = decodeSyncFile(data, f); err != nil {
			return fmt.Errorf("WebDAV upload verification failed: %w", err)
		}
	}
	for _, item := range listed {
		old, ok := parseSyncFile(item.Name)
		if f, exists := uploads[old.syncSlot]; ok && exists && old.Revision < f.Revision {
			_ = e.client.change(ctx, "DELETE", old, nil)
		}
	}
	for _, f := range uploads {
		if _, err = e.db.Exec("DELETE FROM sync_outbox WHERE name=?", f.name()); err != nil {
			return err
		}
	}
	return nil
}
