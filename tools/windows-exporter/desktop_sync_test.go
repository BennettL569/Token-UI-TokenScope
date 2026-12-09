//go:build desktop && windows

package main

import (
	"bytes"
	"compress/flate"
	"context"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"testing/synctest"
	"time"

	"golang.org/x/net/webdav"
)

func TestWebDAVWireVector(t *testing.T) {
	// Independent raw-DEFLATE/IEEE-754 reference vector for UsageSync.swift,
	// including an omitted request ID, fractional timestamp and a retraction.
	name := "usage_0a1b_w2926_r7_c2fc3d640d75890c_318.tokenscope"
	f, ok := parseSyncFile(name)
	if !ok {
		t.Fatal(name)
	}
	data, err := base64.StdEncoding.DecodeString("VVAxTsNAEPxKNPXZsY1C0HXIDSiiIlAQpbjcbZIjtte6OwNRlJ9Q8AD69Dwm70C2YwlW28zMrkYzB6zZlSpAIvCOKq+5pmil9K6pIS7iMzlvuYJMBeijZhfI3LYvWZJdR2kWJVfzJJHdvkDAkWZnPOTiAEOmqWlGe0jkhWoM5WxIyrUqitZGyvPX6fz5DQFrIAEBz43T9O8eAkprbqpw3x49KD36OY0MvbVCbWe0v1N+C4mCtSogULKhog1FPkQ9EAi2JB9UWUOm02nST5xmEwFb1U2Ydw1ApokAN+EPMxHQSm9pwDcXnDtSwXI18JkA+WBLFcjk7ANkEiedgVPvj0Ou8ZMn58eGSh7Hugs57luIXz1XBY7LocS8zdwVXzurbbWBXCwFVo3ZUPA9cBSc0oHMjPYtBS5MtKM9lsdf")
	if err != nil {
		t.Fatal(err)
	}
	p, err := decodeSyncFile(data, f)
	if err != nil || p.Records[0].RequestID != nil || p.Records[0].AccountID != "Mac · dev" || p.Retracted[0] != "old-key" {
		t.Fatal(p, err)
	}
	out, err := p.encode()
	if err != nil {
		t.Fatal(err)
	}
	r := flate.NewReader(bytes.NewReader(out))
	defer r.Close()
	var b syncBackup
	if err = json.NewDecoder(r).Decode(&b); err != nil {
		t.Fatal(err)
	}
	if b.Records[0].ID != "" || b.FormatVersion != 1 || b.Records[0].EstimatedCost != 0.0125 || b.Retracted[0] != "old-key" || p.digest() != f.Digest {
		t.Fatal(b)
	}
	f.Digest = "00"
	f.Size = int64(len(out))
	if _, err = decodeSyncFile(out, f); err == nil {
		t.Fatal("accepted incorrect digest")
	}
}

func testFolder(t *testing.T) (*davClient, string, *httptest.Server) {
	t.Helper()
	root := t.TempDir()
	dav := &webdav.Handler{Prefix: "/dav", FileSystem: webdav.Dir(root), LockSystem: webdav.NewMemLS()}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if u, p, ok := r.BasicAuth(); !ok || u != "demo" || p != "test-only" {
			http.Error(w, "unauthorized", 401)
			return
		}
		dav.ServeHTTP(w, r)
	}))
	t.Cleanup(srv.Close)
	client, err := newDAVClient(srv.URL+"/dav/", "山 /TokenScope", "demo", "test-only")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(client.http.CloseIdleConnections)
	return client, filepath.Join(root, "山", "TokenScope"), srv
}
func sample(id string, ts float64, n int) Record {
	return newRecord("CodeX", "demo", "local", "model", ts, n, 2, 3, 0, ptr(id), "fixture")
}
func writeLocal(t *testing.T, db *sql.DB, rs ...Record) {
	t.Helper()
	tx, err := db.Begin()
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback()
	if _, err = putRecords(tx, rs, true); err != nil {
		t.Fatal(err)
	}
	if err = tx.Commit(); err != nil {
		t.Fatal(err)
	}
}
func mustExchange(t *testing.T, e syncEngine) syncResult {
	t.Helper()
	r, err := e.exchange(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	return r
}
func remotePack(t *testing.T, dir, id string, week, rev int64, p weekPack) syncFile {
	t.Helper()
	data, err := p.encode()
	if err != nil {
		t.Fatal(err)
	}
	f := syncFile{syncSlot{id, week}, rev, p.digest(), int64(len(data))}
	if err = os.WriteFile(filepath.Join(dir, f.name()), data, 0600); err != nil {
		t.Fatal(err)
	}
	return f
}

func TestWebDAVTwoDevicesAndRestore(t *testing.T) {
	client, dir, _ := testFolder(t)
	makeEngine := func(id string) syncEngine { return syncEngine{testDB(t), new(sync.Mutex), client, id, t.TempDir()} }
	a, b := makeEngine("aa"), makeEngine("bb")
	const ts = 1770000000
	one, two := sample("one", ts, 10), sample("two", ts+1, 20)
	writeLocal(t, a.db, one)
	writeLocal(t, b.db, two)
	if r := mustExchange(t, a); r.Uploaded != 1 {
		t.Fatal(r)
	}
	if r := mustExchange(t, b); r.Added != 1 || r.Uploaded != 1 {
		t.Fatal(r)
	}
	if r := mustExchange(t, a); r.Added != 1 || r.Uploaded != 0 {
		t.Fatal(r)
	}
	if r := mustExchange(t, b); r.Downloaded+r.Uploaded != 0 {
		t.Fatal(r)
	}
	one.InputTokens = 100
	writeLocal(t, a.db, one)
	if r := mustExchange(t, a); r.Downloaded != 1 || r.Uploaded != 1 {
		t.Fatal(r)
	}
	mustExchange(t, b)
	all, err := loadSyncRows(b.db)
	if err != nil || len(all) != 2 || all[one.DedupeKey].Origin != "aa" || all[one.DedupeKey].InputTokens != 100 {
		t.Fatal(all, err)
	}
	// A local scan takes ownership of a previously mirrored key.
	one.InputTokens = 999
	writeLocal(t, b.db, one)
	mustExchange(t, b)
	restored := makeEngine("aa")
	if r := mustExchange(t, restored); r.Added != 2 {
		t.Fatal(r)
	}
	// When devices publish colliding keys, this device's own records win.
	all, err = loadSyncRows(restored.db)
	if err != nil || all[one.DedupeKey].InputTokens != 100 || all[one.DedupeKey].Origin != "" {
		t.Fatal(all, err)
	}
	if err = os.WriteFile(filepath.Join(dir, "notes.txt"), []byte("keep"), 0600); err != nil {
		t.Fatal(err)
	}
	// An omitted row is preserved; only an explicit retraction can delete a mirror.
	week := usageWeek(ts)
	c := makeEngine("cc")
	three := sample("three", ts+4, 7)
	gone := sample("gone", ts+5, 8)
	remotePack(t, dir, "dd", week, 1, weekPack{Records: []Record{three, gone}})
	mustExchange(t, c)
	remotePack(t, dir, "dd", week, 2, weekPack{Retracted: []string{gone.DedupeKey, two.DedupeKey}})
	mustExchange(t, c)
	all, err = loadSyncRows(c.db)
	if err != nil {
		t.Fatal(err)
	}
	if _, exists := all[gone.DedupeKey]; exists || all[three.DedupeKey].Origin != "" || all[two.DedupeKey].Source == "" {
		t.Fatal(all)
	}
	snapshots, _ := filepath.Glob(filepath.Join(c.backupDir, "before-sync-*.json"))
	if len(snapshots) == 0 {
		t.Fatal("missing recovery snapshot")
	}
	if _, err = os.Stat(filepath.Join(dir, "notes.txt")); err != nil {
		t.Fatal(err)
	}
}
func TestWebDAVPartialOrUnreadableFiles(t *testing.T) {
	client, dir, _ := testFolder(t)
	a := syncEngine{testDB(t), new(sync.Mutex), client, "aa", t.TempDir()}
	r := sample("a", 1770000000, 50)
	writeLocal(t, a.db, r)
	mustExchange(t, a)
	files, err := os.ReadDir(dir)
	if err != nil {
		t.Fatal(err)
	}
	name := filepath.Join(dir, files[0].Name())
	f, _ := parseSyncFile(files[0].Name())
	if err = os.WriteFile(name, []byte("partial"), 0600); err != nil {
		t.Fatal(err)
	}
	if result := mustExchange(t, a); result.Uploaded != 1 {
		t.Fatal(result)
	}
	files, _ = os.ReadDir(dir)
	if len(files) != 1 {
		t.Fatal(files)
	}
	newFile, _ := parseSyncFile(files[0].Name())
	if newFile.Revision <= f.Revision {
		t.Fatal(newFile)
	}
	if err = os.WriteFile(filepath.Join(dir, newFile.name()), bytes.Repeat([]byte{1}, int(newFile.Size)), 0600); err != nil {
		t.Fatal(err)
	}
	writeLocal(t, a.db, sample("new", r.Timestamp, 2))
	if result := mustExchange(t, a); result.Unreadable != 1 || result.Uploaded != 0 {
		t.Fatal(result)
	}
}

type davTestTransport func(*http.Request) (*http.Response, error)

func (f davTestTransport) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func TestWebDAVRetriesUnverifiedUpload(t *testing.T) {
	client, dir, _ := testFolder(t)
	engine := syncEngine{testDB(t), new(sync.Mutex), client, "aa", t.TempDir()}
	r := sample("record", 1770000000, 10)
	writeLocal(t, engine.db, r)
	mustExchange(t, engine)
	r.InputTokens = 42
	writeLocal(t, engine.db, r)
	original := client.http.Transport
	client.http.Transport = davTestTransport(func(req *http.Request) (*http.Response, error) {
		if req.Method == "PUT" {
			body, err := io.ReadAll(req.Body)
			req.Body.Close()
			if err != nil {
				return nil, err
			}
			body[0] ^= 0xff
			req.Body = io.NopCloser(bytes.NewReader(body))
		}
		return original.RoundTrip(req)
	})
	if _, err := engine.exchange(context.Background()); err == nil {
		t.Fatal("damaged PUT reported success")
	}
	client.http.Transport = original
	files, _ := os.ReadDir(dir)
	if len(files) != 2 {
		t.Fatal("previous revision was not retained")
	}
	restarted := syncEngine{engine.db, new(sync.Mutex), client, "aa", engine.backupDir}
	if r := mustExchange(t, restarted); r.Uploaded != 1 {
		t.Fatal(r)
	}
	files, _ = os.ReadDir(dir)
	if len(files) != 1 {
		t.Fatal(files)
	}
	f, _ := parseSyncFile(files[0].Name())
	data, err := os.ReadFile(filepath.Join(dir, f.name()))
	if err != nil {
		t.Fatal(err)
	}
	p, err := decodeSyncFile(data, f)
	if err != nil || p.Records[0].InputTokens != 42 {
		t.Fatal(p, err)
	}
	var count int
	if err = engine.db.QueryRow("SELECT count(*) FROM sync_outbox").Scan(&count); err != nil || count != 0 {
		t.Fatal(count, err)
	}
}

func TestWebDAVDownloadRedirectScopesCredentials(t *testing.T) {
	storage := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "" {
			t.Error("credentials reached redirected origin")
		}
		w.Write([]byte("fixture"))
	}))
	defer storage.Close()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if _, _, ok := r.BasicAuth(); !ok {
			t.Error("missing configured authentication")
		}
		http.Redirect(w, r, storage.URL+"/content", http.StatusFound)
	}))
	defer srv.Close()
	client, err := newDAVClient(srv.URL, "", "demo", "test-only")
	if err != nil {
		t.Fatal(err)
	}
	defer client.http.CloseIdleConnections()
	client.http.Transport.(davTransport).secure.TLSClientConfig = storage.Client().Transport.(*http.Transport).TLSClientConfig.Clone()
	resp, err := client.request(context.Background(), "GET", client.base, nil)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if _, err = client.request(context.Background(), "PUT", client.base, []byte("fixture")); err == nil {
		t.Fatal("write redirected outside the configured origin")
	}
}
func TestWebDAVSaveAndForget(t *testing.T) {
	_, _, srv := testFolder(t)
	d := &Desktop{db: testDB(t), ctx: context.Background(), dataDir: t.TempDir()}
	if err := d.ConnectWebDAV(srv.URL+"/dav", "nested/folder", "demo", "test-only"); err != nil {
		t.Fatal(err)
	}
	var raw string
	if err := d.db.QueryRow("SELECT value FROM meta WHERE name='dav-account'").Scan(&raw); err != nil || strings.Contains(raw, "test-only") {
		t.Fatal("credential storage", err)
	}
	if err := d.ConnectWebDAV(srv.URL+"/dav", "nested/folder", "demo", ""); err != nil {
		t.Fatal("same endpoint should reuse password", err)
	}
	if err := d.ConnectWebDAV(srv.URL+"/dav", "nested/folder", "other", ""); err == nil {
		t.Fatal("invalid login saved")
	}
	if err := d.WebDAVInterval(5); err != nil {
		t.Fatal(err)
	}
	a, err := loadAccount(d.db)
	if err != nil || a.Minutes != 5 || a.Username != "demo" {
		t.Fatal(err)
	}
	id, err := windowsSyncID()
	if err != nil || len(id) != 12 {
		t.Fatal("device id", err)
	}
	if _, err = newDAVClient("https://user:secret@example.com", "a", "", ""); err == nil {
		t.Fatal("inline credentials accepted")
	}
	if err = d.DisconnectWebDAV(); err != nil {
		t.Fatal(err)
	}
	a, err = loadAccount(d.db)
	if err != nil || a.Server != "" || len(a.Protected) > 0 {
		t.Fatal("disconnect", err)
	}
	_, err = dialLocal(context.Background(), "tcp", "192.0.2.1:80")
	if err == nil {
		t.Fatal("public cleartext allowed")
	}
	d.davOp.Lock()
	defer d.davOp.Unlock()
	if !errors.Is(d.SyncWebDAV(), errWebDAVBusy) {
		t.Fatal("concurrent sync accepted")
	}
}

// The "同步频率" menu offers manual, 5 / 10 / 30 / 60 minutes and 3 / 5 / 12 / 24 hours.
func TestWebDAVIntervalAcceptsTheOfferedIntervals(t *testing.T) {
	_, _, srv := testFolder(t)
	d := &Desktop{db: testDB(t), ctx: context.Background(), dataDir: t.TempDir()}
	if err := d.ConnectWebDAV(srv.URL+"/dav", "nested/folder", "demo", "test-only"); err != nil {
		t.Fatal(err)
	}
	for _, minutes := range []int{0, 5, 10, 30, 60, 180, 300, 720, 1440} {
		if err := d.WebDAVInterval(minutes); err != nil {
			t.Fatalf("%d minutes: %v", minutes, err)
		}
		a, err := loadAccount(d.db)
		if err != nil || a.Minutes != minutes {
			t.Fatalf("%d minutes was saved as %d (%v)", minutes, a.Minutes, err)
		}
	}
	for _, minutes := range []int{-60, 7, 90, 1441} {
		if err := d.WebDAVInterval(minutes); err == nil {
			t.Errorf("%d minutes isn't offered and must be rejected", minutes)
		}
	}
}

func TestWebDAVHourlyTimer(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		ctx, cancel := context.WithCancel(context.Background())
		defer cancel()
		d := &Desktop{db: testDB(t), ctx: ctx, reschedule: make(chan struct{}, 1)}
		// Stop each attempt at URL validation. The exchange tests cover the server interaction.
		account := davAccount{WebDAVSettings: WebDAVSettings{Server: "invalid", Minutes: 180}}
		if err := saveMeta(d.db, "dav-account", account); err != nil {
			t.Fatal(err)
		}
		attempts := 0
		d.notifySync = func() {
			if d.syncing.Load() {
				attempts++
			}
		}
		go d.scheduleWebDAV(ctx)
		synctest.Wait()
		if attempts != 1 {
			t.Fatalf("expected one sync at startup, got %d", attempts)
		}
		for i, hours := range []int{3, 5, 12, 24} {
			if err := d.WebDAVInterval(hours * 60); err != nil {
				t.Fatal(err)
			}
			synctest.Wait()
			time.Sleep(time.Duration(hours)*time.Hour - time.Second)
			synctest.Wait()
			if attempts != i+1 {
				t.Fatalf("%dh sync started early: %d attempts", hours, attempts)
			}
			time.Sleep(time.Second)
			synctest.Wait()
			if attempts != i+2 {
				t.Fatalf("%dh sync missed its deadline: %d attempts", hours, attempts)
			}
		}
		if err := d.WebDAVInterval(0); err != nil {
			t.Fatal(err)
		}
		synctest.Wait()
		time.Sleep(24 * time.Hour)
		synctest.Wait()
		if attempts != 5 {
			t.Fatalf("sync continued in manual mode: %d attempts", attempts)
		}
	})
}
