package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"time"
)

const version = "1.0.3" // standalone exporter version

type Budget struct {
	Period     string  `json:"period"`
	TokenLimit int64   `json:"tokenLimit"`
	CostLimit  float64 `json:"costLimit"`
}

// Backup is TokenScope's full-backup format (`UsageBackup` in TokenScopeCore, format version 1),
// which the Mac app's Export / Import screen imports. Pricing and budgets are left empty so the
// import only adds records and never offers to overwrite the Mac's settings.
type Backup struct {
	AppVersion    string   `json:"appVersion"`
	Budgets       []Budget `json:"budgets"`
	ExportedAt    string   `json:"exportedAt"`
	Format        string   `json:"format"`
	FormatVersion int      `json:"formatVersion"`
	Pricing       []Price  `json:"pricing"`
	RecordCount   int      `json:"recordCount"`
	Records       []Record `json:"records"`
}

func newBackup(records []Record, now time.Time) Backup {
	return Backup{
		AppVersion: "TokenScope Windows Exporter " + version,
		Budgets:    []Budget{},
		// Foundation's .iso8601 decoding rejects fractional seconds.
		ExportedAt:    now.UTC().Format("2006-01-02T15:04:05Z"),
		Format:        "tokenscope-backup",
		FormatVersion: 1,
		Pricing:       []Price{},
		RecordCount:   len(records),
		Records:       records,
	}
}

// Verify the staged file before replacing any existing backup.
func writeBackup(backup Backup, path string) error {
	file, err := os.CreateTemp(filepath.Dir(path), ".tokenscope-backup-*.tmp")
	if err != nil {
		return err
	}
	defer os.Remove(file.Name())
	defer file.Close()
	encoder := json.NewEncoder(file)
	encoder.SetEscapeHTML(false)
	if err := encoder.Encode(backup); err != nil {
		return err
	}
	if err := file.Close(); err != nil {
		return err
	}
	data, err := os.ReadFile(file.Name())
	if err == nil {
		var reread Backup
		if err = json.Unmarshal(data, &reread); err == nil && !reflect.DeepEqual(reread, backup) {
			err = errors.New("contents differ after reading the file back")
		}
	}
	if err != nil {
		return fmt.Errorf("backup verification failed: %w", err)
	}
	return os.Rename(file.Name(), path)
}
