//go:build windows && desktop

package main

import (
	"context"
	"database/sql"
	"embed"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/wailsapp/wails/v2"
	appoptions "github.com/wailsapp/wails/v2/pkg/options"
	"github.com/wailsapp/wails/v2/pkg/options/assetserver"
	"github.com/wailsapp/wails/v2/pkg/options/windows"
	"github.com/wailsapp/wails/v2/pkg/runtime"
	win "golang.org/x/sys/windows"
)

//go:embed desktop/ui/*
var desktopAssets embed.FS

var desktopVersion = "dev"

type Desktop struct {
	db         *sql.DB
	ctx        context.Context
	write      sync.Mutex
	davOp      sync.Mutex
	syncing    atomic.Bool
	reschedule chan struct{}
	notifySync func()
	dataDir    string
}

type DesktopState struct {
	Settings    Settings
	Scan        ScanReport
	Extra       []Location
	SourceTypes []SourceType
	Version     string
	WebDAV      WebDAVSettings
	SyncStatus  WebDAVStatus
}

func (d *Desktop) State() (DesktopState, error) {
	out := DesktopState{Version: desktopVersion, Extra: []Location{}, SourceTypes: desktopSourceTypes}
	s, err := settings(d.db)
	if err != nil {
		return out, err
	}
	out.Settings = s
	account, err := loadAccount(d.db)
	if err != nil {
		return out, err
	}
	out.WebDAV = account.WebDAVSettings
	if err = readMeta(d.db, "dav-status", &out.SyncStatus); err != nil {
		return out, err
	}
	out.SyncStatus.Running = d.syncing.Load()
	if err = readMeta(d.db, "locations", &out.Extra); err != nil {
		return out, err
	}
	err = readMeta(d.db, "scan", &out.Scan)
	return out, err
}

func (d *Desktop) Overview(f Filter) (Overview, error)            { return overview(d.db, f, time.Now()) }
func (d *Desktop) Details(f Filter, page int) (DetailPage, error) { return details(d.db, f, page) }

func (d *Desktop) Refresh(full bool) (ScanReport, error) {
	if !d.write.TryLock() {
		return ScanReport{}, errors.New("Another operation is in progress")
	}
	defer d.write.Unlock()
	return d.refreshLocked(full)
}

func (d *Desktop) refreshLocked(full bool) (ScanReport, error) {
	var extra []Location
	if err := readMeta(d.db, "locations", &extra); err != nil {
		return ScanReport{}, err
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return ScanReport{}, err
	}
	locations := commonLocations(home)
	for _, dir := range kimiCodeHomes(home) {
		locations = append(locations, Location{"Kimi Code", kindKimi, filepath.Join(dir, "sessions")})
	}
	for _, dir := range miniMaxHomes(home) {
		locations = append(locations, Location{"MiniMax Code", kindMiniMax, dir})
	}
	locations = append(locations,
		Location{"OpenClaw", kindOpenClaw, filepath.Join(home, ".openclaw", "agents")},
		Location{"ZCode", kindZCode, filepath.Join(home, ".zcode", "cli", "rollout")},
		Location{"Hermes", kindHermes, filepath.Join(home, ".hermes", "state.db")})
	return scanDesktop(d.db, append(locations, extra...), full)
}

func (d *Desktop) SaveSettings(s Settings) error {
	if err := validateSettings(s); err != nil {
		return err
	}
	d.write.Lock()
	defer d.write.Unlock()
	return saveMeta(d.db, "settings", s)
}

func (d *Desktop) AddSource(kind int) (bool, error) {
	if kind < 0 || kind >= len(desktopSourceTypes) {
		return false, errors.New("Invalid source")
	}
	name := desktopSourceTypes[kind].Name
	var path string
	var err error
	if locationKind(kind) == kindOpenCode || locationKind(kind) == kindHermes {
		path, err = runtime.OpenFileDialog(d.ctx, runtime.OpenDialogOptions{Title: name, Filters: []runtime.FileFilter{{DisplayName: "SQLite", Pattern: "*.db"}}})
	} else {
		path, err = runtime.OpenDirectoryDialog(d.ctx, runtime.OpenDialogOptions{Title: name})
	}
	if err != nil || path == "" {
		return false, err
	}
	d.write.Lock()
	defer d.write.Unlock()
	var extra []Location
	if err = readMeta(d.db, "locations", &extra); err != nil {
		return false, err
	}
	extra = dedupeLocations(append(extra, Location{name, locationKind(kind), path}))
	return true, saveMeta(d.db, "locations", extra)
}

func (d *Desktop) RemoveSource(kind int, path string) error {
	d.write.Lock()
	defer d.write.Unlock()
	var extra []Location
	if err := readMeta(d.db, "locations", &extra); err != nil {
		return err
	}
	keep := []Location{}
	for _, l := range extra {
		if int(l.Kind) != kind || pathKey(l.Path) != pathKey(path) {
			keep = append(keep, l)
		}
	}
	return saveMeta(d.db, "locations", keep)
}

func (d *Desktop) savePath(ext string) (string, error) {
	title := "TokenScope " + strings.ToUpper(ext)
	path, err := runtime.SaveFileDialog(d.ctx, runtime.SaveDialogOptions{Title: title, DefaultFilename: "TokenScope-" + time.Now().Format("20060102-150405") + "." + ext, Filters: []runtime.FileFilter{{DisplayName: title, Pattern: "*." + ext}}})
	if err != nil || path == "" {
		return "", err
	}
	if filepath.Ext(path) == "" {
		path += "." + ext
	}
	if !strings.EqualFold(filepath.Ext(path), "."+ext) {
		return "", fmt.Errorf("Expected .%s", ext)
	}
	return path, nil
}

func (d *Desktop) Backup() (string, error) {
	path, err := d.savePath("json")
	if err != nil || path == "" {
		return "", err
	}
	d.write.Lock()
	defer d.write.Unlock()
	return path, exportBackup(d.db, path)
}

func (d *Desktop) ExportCSV(f Filter) (string, error) {
	path, err := d.savePath("csv")
	if err != nil || path == "" {
		return "", err
	}
	return path, exportCSV(d.db, f, path)
}

func (d *Desktop) Import(restoreSettings bool) (int, error) {
	path, err := runtime.OpenFileDialog(d.ctx, runtime.OpenDialogOptions{Title: "TokenScope JSON", Filters: []runtime.FileFilter{{DisplayName: "TokenScope backup", Pattern: "*.json"}}})
	if err != nil || path == "" {
		return -1, err
	}
	d.write.Lock()
	defer d.write.Unlock()
	return importBackup(d.db, path, restoreSettings)
}

func main() {
	dir, err := os.UserCacheDir()
	if err == nil {
		dir = filepath.Join(dir, "TokenScope")
		var db *sql.DB
		db, err = openDesktopDB(dir)
		if err == nil {
			defer db.Close()
			repairErr := repairFallbackCosts(db, filepath.Join(dir, "Backups"))
			app := &Desktop{db: db, dataDir: dir, reschedule: make(chan struct{}, 1)}
			var cancel context.CancelFunc
			assets, _ := fs.Sub(desktopAssets, "desktop/ui")
			err = wails.Run(&appoptions.App{
				Title: "TokenScope", Width: 1216, Height: 820, MinWidth: 820, MinHeight: 580,
				BackgroundColour: &appoptions.RGBA{R: 246, G: 248, B: 255, A: 255},
				AssetServer:      &assetserver.Options{Assets: assets}, Bind: []interface{}{app},
				OnStartup: func(ctx context.Context) {
					app.ctx, cancel = context.WithCancel(ctx)
					app.notifySync = func() { runtime.EventsEmit(app.ctx, "dav-status") }
					if repairErr != nil {
						runtime.LogWarningf(app.ctx, "Could not repair fallback-priced usage: %v", repairErr)
					}
					go app.scheduleWebDAV(app.ctx)
				},
				OnShutdown: func(context.Context) {
					if cancel != nil {
						cancel()
					}
				},
				DragAndDrop: &appoptions.DragAndDrop{DisableWebViewDrop: true},
				SingleInstanceLock: &appoptions.SingleInstanceLock{UniqueId: "TokenScope.Windows.Desktop", OnSecondInstanceLaunch: func(_ appoptions.SecondInstanceData) {
					if app.ctx != nil {
						runtime.WindowUnminimise(app.ctx)
						runtime.WindowShow(app.ctx)
					}
				}},
				Windows: &windows.Options{Theme: windows.Light, WebviewUserDataPath: filepath.Join(dir, "WebView2"), WindowClassName: "TokenScopeDesktop"},
			})
		}
	}
	if err != nil {
		msg, _ := win.UTF16PtrFromString(err.Error())
		title, _ := win.UTF16PtrFromString("TokenScope")
		win.MessageBox(0, msg, title, 0x10)
		os.Exit(1)
	}
}
