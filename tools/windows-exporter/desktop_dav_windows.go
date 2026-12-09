//go:build desktop && windows

package main

import (
	"context"
	"crypto/sha256"
	"errors"
	"fmt"
	"path/filepath"
	"strings"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"
)

type WebDAVSettings struct {
	Server, Folder, Username string
	Minutes                  int
}
type davAccount struct {
	WebDAVSettings
	Protected []byte
}
type WebDAVStatus struct {
	Running        bool
	Attempt, Error string
	Result         syncResult
}

func loadAccount(q metaReader) (davAccount, error) {
	a := davAccount{WebDAVSettings: WebDAVSettings{Folder: "TokenScope"}}
	err := readMeta(q, "dav-account", &a)
	return a, err
}

// DPAPI's default scope is the current Windows user. Only the protected blob
// is stored in SQLite and account settings never enter usage exports.
func davSecret(data []byte, protect bool) ([]byte, error) {
	if len(data) == 0 {
		return nil, nil
	}
	in := windows.DataBlob{Size: uint32(len(data)), Data: &data[0]}
	var out windows.DataBlob
	var err error
	if protect {
		err = windows.CryptProtectData(&in, nil, nil, 0, nil, windows.CRYPTPROTECT_UI_FORBIDDEN, &out)
	} else {
		err = windows.CryptUnprotectData(&in, nil, nil, 0, nil, windows.CRYPTPROTECT_UI_FORBIDDEN, &out)
	}
	if err != nil {
		return nil, fmt.Errorf("Windows DPAPI: %w", err)
	}
	defer windows.LocalFree(windows.Handle(unsafe.Pointer(out.Data)))
	b := unsafe.Slice(out.Data, out.Size)
	defer clear(b)
	return append([]byte(nil), b...), nil
}

func windowsSyncID() (string, error) {
	k, err := registry.OpenKey(registry.LOCAL_MACHINE, `SOFTWARE\Microsoft\Cryptography`, registry.QUERY_VALUE|registry.WOW64_64KEY)
	if err != nil {
		return "", err
	}
	defer k.Close()
	machine, _, err := k.GetStringValue("MachineGuid")
	if err != nil {
		return "", err
	}
	user, err := windows.GetCurrentProcessToken().GetTokenUser()
	if err != nil {
		return "", err
	}
	if machine == "" || user.User.Sid == nil {
		return "", errors.New("Windows device identity is unavailable")
	}
	sum := sha256.Sum256([]byte("TokenScope Windows|" + strings.ToLower(machine) + "|" + user.User.Sid.String()))
	return fmt.Sprintf("%x", sum[:6]), nil
}

var errWebDAVBusy = errors.New("A WebDAV operation is already running")

func (d *Desktop) wakeSchedule() {
	select {
	case d.reschedule <- struct{}{}:
	default:
	}
}
func (d *Desktop) emitSync() {
	if d.notifySync != nil {
		d.notifySync()
	}
}

// Probe before saving. An omitted password can only be reused for the
// identical endpoint and username, even when a connection test fails.
func (d *Desktop) ConnectWebDAV(server, folder, username, password string) error {
	if !d.davOp.TryLock() {
		return errWebDAVBusy
	}
	defer d.davOp.Unlock()
	server = strings.TrimSpace(server)
	folder = strings.TrimSpace(folder)
	prev, err := loadAccount(d.db)
	if err != nil {
		return err
	}
	a := davAccount{WebDAVSettings: WebDAVSettings{Server: server, Folder: folder, Username: username}}
	if server == prev.Server && username == prev.Username && password == "" {
		raw, err := davSecret(prev.Protected, false)
		if err != nil {
			return err
		}
		password = string(raw)
		clear(raw)
	}
	client, err := newDAVClient(server, folder, username, password)
	if err != nil {
		return err
	}
	defer client.http.CloseIdleConnections()
	if _, err = client.list(d.ctx); err != nil {
		return err
	}
	plain := []byte(password)
	defer clear(plain)
	a.Protected, err = davSecret(plain, true)
	if err != nil {
		return err
	}
	same := prev.Server == server && prev.Folder == folder && prev.Username == username
	if same {
		a.Minutes = prev.Minutes
	}
	tx, err := d.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if !same {
		if _, err = tx.Exec("DELETE FROM sync_outbox"); err != nil {
			return err
		}
		if _, err = tx.Exec("DELETE FROM meta WHERE name IN ('dav-status','sync-held')"); err != nil {
			return err
		}
	}
	if err = saveMeta(tx, "dav-account", a); err != nil {
		return err
	}
	if err = tx.Commit(); err != nil {
		return err
	}
	d.wakeSchedule()
	return nil
}

func (d *Desktop) DisconnectWebDAV() error {
	if !d.davOp.TryLock() {
		return errWebDAVBusy
	}
	defer d.davOp.Unlock()
	tx, err := d.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err = tx.Exec("DELETE FROM sync_outbox"); err != nil {
		return err
	}
	if _, err = tx.Exec("DELETE FROM meta WHERE name IN ('dav-account','dav-status','sync-held')"); err != nil {
		return err
	}
	err = tx.Commit()
	if err == nil {
		d.wakeSchedule()
	}
	return err
}
func (d *Desktop) WebDAVInterval(minutes int) error {
	// Keep in step with the "同步频率" menu in desktop/ui/webdav.js.
	switch minutes {
	case 0, 5, 10, 30, 60, 180, 300, 720, 1440:
	default:
		return errors.New("Invalid WebDAV interval")
	}
	if !d.davOp.TryLock() {
		return errWebDAVBusy
	}
	defer d.davOp.Unlock()
	a, err := loadAccount(d.db)
	if err != nil {
		return err
	}
	if a.Server == "" {
		return errors.New("Configure a WebDAV account first")
	}
	a.Minutes = minutes
	if err = saveMeta(d.db, "dav-account", a); err != nil {
		return err
	}
	d.wakeSchedule()
	return nil
}

func (d *Desktop) SyncWebDAV() error { return d.runWebDAV(false) }

func (d *Desktop) runWebDAV(automatic bool) error {
	if !d.davOp.TryLock() {
		return errWebDAVBusy
	}
	defer d.davOp.Unlock()
	a, err := loadAccount(d.db)
	if err != nil {
		return err
	}
	if automatic && a.Minutes == 0 {
		return nil
	}
	if a.Server == "" {
		return errors.New("Configure a WebDAV account first")
	}
	d.syncing.Store(true)
	d.emitSync()
	defer func() { d.syncing.Store(false); d.emitSync() }()
	status := WebDAVStatus{Attempt: time.Now().Format(time.RFC3339)}
	status.Result, err = d.syncAccount(a)
	if err != nil {
		status.Error = err.Error()
	}
	return errors.Join(err, saveMeta(d.db, "dav-status", status))
}

func (d *Desktop) syncAccount(a davAccount) (syncResult, error) {
	var zero syncResult
	id, err := windowsSyncID()
	if err != nil {
		return zero, err
	}
	raw, err := davSecret(a.Protected, false)
	if err != nil {
		return zero, err
	}
	client, err := newDAVClient(a.Server, a.Folder, a.Username, string(raw))
	clear(raw)
	if err != nil {
		return zero, err
	}
	defer client.http.CloseIdleConnections()
	d.write.Lock()
	_, err = d.refreshLocked(false)
	d.write.Unlock()
	if err != nil {
		return zero, err
	}
	engine := syncEngine{d.db, &d.write, client, id, filepath.Join(d.dataDir, "Backups")}
	return engine.exchange(d.ctx)
}

// Go owns the timer so minimising the WebView cannot suspend automatic sync.
func (d *Desktop) scheduleWebDAV(ctx context.Context) {
	first := true
	for {
		a, err := loadAccount(d.db)
		enabled := err == nil && a.Server != "" && a.Minutes > 0
		if first && enabled {
			_ = d.runWebDAV(true)
		}
		first = false
		var tick <-chan time.Time
		var timer *time.Timer
		if enabled {
			timer = time.NewTimer(time.Duration(a.Minutes) * time.Minute)
			tick = timer.C
		}
		select {
		case <-ctx.Done():
			if timer != nil {
				timer.Stop()
			}
			return
		case <-d.reschedule:
			if timer != nil {
				timer.Stop()
			}
		case <-tick:
			_ = d.runWebDAV(true)
		}
	}
}
