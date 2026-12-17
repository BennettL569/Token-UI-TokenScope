//go:build desktop

package main

import (
	"database/sql/driver"
	"encoding/json"
	"maps"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"sort"
	"strings"
	"sync"

	"modernc.org/sqlite"
)

// Keep display names in the desktop view. The original model is also used for
// request identity, pricing and synchronization, including in existing databases.
func init() {
	sqlite.MustRegisterDeterministicScalarFunction("tokenscope_model_search", 2, func(_ *sqlite.FunctionContext, args []driver.Value) (driver.Value, error) {
		source, _ := args[0].(string)
		model, ok := args[1].(string)
		if !ok {
			return args[1], nil
		}
		// Usage records retain the desktop client's friendly names. Also match
		// the cross-tool spelling shown on Models, even for imported history.
		return desktopModelName(source, model) + "\n" + modelStatsName(model), nil
	})
}

var (
	claudeSnapshot = regexp.MustCompile(`-[0-9]{8}$`)
	kimiVersion    = regexp.MustCompile(`^k[0-9]+(d[0-9]+)*$`)
)

// Match ModelName.display on macOS, regardless of which tool logged the ID.
func modelStatsName(raw string) string {
	name := strings.ToLower(strings.TrimSpace(raw))
	if name == "" {
		return raw
	}
	if i := strings.LastIndexByte(name, '/'); i >= 0 && i < len(name)-1 {
		name = name[i+1:]
	}
	if strings.HasPrefix(name, "claude-") {
		name = strings.ReplaceAll(name, ".", "-")
		if strings.Count(name, "-") > 1 {
			name = claudeSnapshot.ReplaceAllString(name, "")
		}
		return name
	}
	if strings.HasPrefix(name, "k") {
		parts := strings.Split(name, "-")
		i := 0
		if parts[0] == "kimi" {
			i++
		}
		if i < len(parts) && kimiVersion.MatchString(parts[i]) {
			parts[i] = strings.ReplaceAll(parts[i], "d", ".")
			tail := slices.DeleteFunc(parts[i+1:], func(s string) bool { return s == "agent" })
			return strings.Join(parts[:i+1+len(tail)], "-")
		}
	}
	return name
}

func desktopModelName(source, model string) string {
	switch source {
	case toolKimiCode:
		id := strings.ToLower(model)
		if provider, name, ok := strings.Cut(id, "/"); ok {
			switch provider {
			case "moonshotai", "moonshotai-cn", "kimi-code-plan-cn", "kimi-code-plan-global":
				id = name
			default:
				return model
			}
		}
		names := kimiDisplayNames()
		if name := names[id]; name != "" {
			return name
		}
		// The public API also uses kimi-k... IDs and an explicit speed suffix.
		id = strings.TrimPrefix(id, "kimi-")
		base, fast := strings.CutSuffix(id, "-highspeed")
		if name := names[base]; name != "" {
			if fast {
				return name + " Highspeed"
			}
			return name
		}
	case toolMiniMaxCode:
		id := model
		if provider, name, ok := strings.Cut(model, "/"); ok {
			switch strings.ToLower(provider) {
			case "minimax", "minimax-cn", "minimax-coding-plan", "minimax-cn-coding-plan":
				if strings.Contains(name, "/") || !strings.HasPrefix(strings.ToLower(name), "minimax-") {
					return model
				}
				id = name
			default:
				return model
			}
		}
		for _, name := range miniMaxDisplayIDs {
			if strings.EqualFold(id, name) {
				return name
			}
		}
		return id
	}
	return model
}

var miniMaxDisplayIDs = []string{
	"MiniMax-M2", "MiniMax-M2.1", "MiniMax-M2.1-highspeed", "MiniMax-M2.5", "MiniMax-M2.5-highspeed",
	"MiniMax-M2.7", "MiniMax-M2.7-highspeed", "MiniMax-M3", "MiniMax-M3.1-Flash", "MiniMax-M3.1-Flash-Preview", "MiniMax-M4",
	"MiniMax-M4-Highspeed",
}

var kimiDisplayNames = sync.OnceValue(func() map[string]string {
	return loadKimiDisplayNames(os.Getenv("APPDATA"))
})

func loadKimiDisplayNames(appData string) map[string]string {
	// The bundled names also work for CLI-only installations and synced history.
	names := map[string]string{
		"k3d1-agent": "K3.1 Pro", "k3.1-pro": "K3.1 Pro",
		"k3-agent": "K3", "k3": "K3", "k3-256k": "K3 256K",
		"k2d8-preview": "K2.8 Preview", "k2.8-preview": "K2.8 Preview",
		"k2.7-code": "K2.7 Code", "k2.6": "K2.6", "k2.5": "K2.5",
		// The provider can change which version serves these rolling IDs.
		"kimi-for-coding": "Kimi for Coding", "kimi-for-coding-highspeed": "Kimi for Coding Highspeed",
	}
	if appData == "" {
		return names
	}
	data, err := os.ReadFile(filepath.Join(appData, "kimi-desktop", "kimi-agent", "kimi-work-models-cache.json"))
	if err != nil {
		return names
	}
	type model struct{ Key, ModelID, ModelAlias, DisplayName string }
	var catalogs map[string]struct {
		Models, MoreModels []model
		FetchedAt          int64
	}
	if json.Unmarshal(data, &catalogs) != nil {
		return names
	}
	// The desktop client may keep several catalog snapshots. Newer names win,
	// including when an older snapshot was for a different account or locale.
	keys := slices.Sorted(maps.Keys(catalogs))
	sort.SliceStable(keys, func(i, j int) bool { return catalogs[keys[i]].FetchedAt < catalogs[keys[j]].FetchedAt })
	for _, k := range keys {
		catalog := catalogs[k]
		for _, m := range slices.Concat(catalog.Models, catalog.MoreModels) {
			label := strings.TrimSpace(m.DisplayName)
			if label == "" {
				continue
			}
			// legacyIds redirect model selection and can point to a different
			// generation. They do not identify the model used by an old request.
			for _, id := range []string{m.Key, m.ModelID, m.ModelAlias} {
				if id = strings.ToLower(strings.TrimSpace(id)); id != "" {
					names[id] = label
				}
			}
		}
	}
	return names
}
