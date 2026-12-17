//go:build desktop

package main

import (
	"database/sql"
	"encoding/csv"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"sort"
	"strconv"
	"strings"
	"time"
)

type Filter struct{ Range, Source, Search string }

func midnight(t time.Time) time.Time {
	return time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, t.Location())
}

func (f Filter) predicate(now time.Time) (string, []any, error) {
	where := " WHERE 1=1"
	args := []any{}
	start := midnight(now)
	switch f.Range {
	case "today":
	case "week":
		start = start.AddDate(0, 0, -6)
	case "month":
		start = start.AddDate(0, 0, -29)
	case "all":
	default:
		return "", nil, errors.New("Unknown date range")
	}
	if f.Range != "all" {
		where += " AND ts>=? AND ts<?"
		args = append(args, start.Unix(), midnight(now).AddDate(0, 0, 1).Unix())
	}
	if f.Source != "" {
		where += " AND source=?"
		args = append(args, f.Source)
	}
	if search := strings.TrimSpace(f.Search); search != "" {
		where += ` AND (instr(lower(model),lower(?))>0 OR instr(lower(source),lower(replace(?,' ','')))>0 OR
			instr(lower(account),lower(?))>0 OR instr(lower(key_hash),lower(?))>0 OR
			instr(lower(tokenscope_model_search(source,model)),lower(?))>0)`
		args = append(args, search, search, search, search, search)
	}
	return where, args, nil
}

type Totals struct {
	Input, Output, Cache, Creation, Total, Requests int64
	Cost                                            float64
}

func (t *Totals) add(input, output, cache, creation int64, cost float64) {
	t.Input += input
	t.Output += output
	t.Cache += cache
	t.Creation += creation
	t.Total += input + output + cache
	t.Requests++
	t.Cost += cost
}

type Point struct {
	Label string
	Total int64
}
type ToolTotal struct {
	Source   string
	Total    int64
	Cost     float64
	Requests int64
}
type ModelGroup struct {
	Model       string
	StoredNames []string
	Usage       Totals
	Tools       map[string]*Totals
}
type BudgetUsage struct {
	Rule   Budget
	Tokens int64
	Cost   float64
}
type Overview struct {
	Totals       Totals
	Trend        []Point
	Distribution []ToolTotal
	ModelGroups  []*ModelGroup
	Tools        []string // selectable tool IDs, including supported readers with no usage yet
	Budgets      []BudgetUsage
}

func overview(db *sql.DB, f Filter, now time.Time) (Overview, error) {
	out := Overview{Trend: []Point{}, Distribution: []ToolTotal{}, ModelGroups: []*ModelGroup{}, Tools: []string{}}
	where, args, err := f.predicate(now)
	if err != nil {
		return out, err
	}
	tx, err := db.Begin()
	if err != nil {
		return out, err
	}
	defer tx.Rollback()
	rows, err := tx.Query("SELECT DISTINCT source FROM usage")
	if err != nil {
		return out, err
	}
	for rows.Next() {
		var s string
		if err = rows.Scan(&s); err != nil {
			rows.Close()
			return out, err
		}
		out.Tools = append(out.Tools, s)
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return out, err
	}
	for _, source := range desktopSourceTypes {
		if !slices.Contains(out.Tools, source.Tool) {
			out.Tools = append(out.Tools, source.Tool)
		}
	}
	sort.Strings(out.Tools)
	rows, err = tx.Query("SELECT ts,source,model,input,output,cache,creation,cost FROM usage"+where+" ORDER BY ts", args...)
	if err != nil {
		return out, err
	}
	defer rows.Close()
	tools := map[string]*ToolTotal{}
	byStoredName := map[string]*ModelGroup{}
	byModel := map[string]*ModelGroup{}
	buckets := map[string]int64{}
	today := midnight(now)
	start, end := today, today
	format := "2006-01-02"
	switch f.Range {
	case "today":
		format = "15:00"
	case "week":
		start = start.AddDate(0, 0, -6)
	case "month":
		start = start.AddDate(0, 0, -29)
	case "all":
		format = "2006-01"
	}
	for rows.Next() {
		var ts, cost float64
		var src, raw string
		var in, output, cache, creation int64
		if err = rows.Scan(&ts, &src, &raw, &in, &output, &cache, &creation, &cost); err != nil {
			return out, err
		}
		date := time.Unix(int64(ts), 0).In(now.Location())
		if f.Range == "all" {
			month := time.Date(date.Year(), date.Month(), 1, 0, 0, 0, 0, now.Location())
			if out.Totals.Requests == 0 {
				start = month
			}
			end = month
		}
		out.Totals.add(in, output, cache, creation, cost)
		// Resolve each stored ID just once, using the same snapshot and filters
		// as the trend and tool totals, including records beyond the first page.
		model := byStoredName[raw]
		if model == nil {
			name := modelStatsName(raw)
			model = byModel[name]
			if model == nil {
				model = &ModelGroup{Model: name, Tools: map[string]*Totals{}}
				byModel[name] = model
				out.ModelGroups = append(out.ModelGroups, model)
			}
			model.StoredNames = append(model.StoredNames, raw)
			byStoredName[raw] = model
		}
		model.Usage.add(in, output, cache, creation, cost)
		if model.Tools[src] == nil {
			model.Tools[src] = &Totals{}
		}
		model.Tools[src].add(in, output, cache, creation, cost)
		total := in + output + cache
		group := tools[src]
		if group == nil {
			group = &ToolTotal{Source: src}
			tools[src] = group
		}
		group.Total += total
		group.Cost += cost
		group.Requests++
		buckets[date.Format(format)] += total
	}
	if err = rows.Err(); err != nil {
		return out, err
	}
	for _, model := range out.ModelGroups {
		sort.Strings(model.StoredNames)
	}
	sort.Slice(out.ModelGroups, func(i, j int) bool {
		a, b := out.ModelGroups[i], out.ModelGroups[j]
		if a.Usage.Total == b.Usage.Total {
			return a.Model < b.Model
		}
		return a.Usage.Total > b.Usage.Total
	})
	if f.Range == "today" {
		for h := 0; h < 24; h++ {
			label := fmt.Sprintf("%02d:00", h)
			out.Trend = append(out.Trend, Point{label, buckets[label]})
		}
	} else if f.Range != "all" || out.Totals.Requests > 0 {
		for d := start; !d.After(end); {
			label := d.Format(format)
			out.Trend = append(out.Trend, Point{label, buckets[label]})
			if f.Range == "all" {
				d = d.AddDate(0, 1, 0)
			} else {
				d = d.AddDate(0, 0, 1)
			}
		}
	}
	for _, g := range tools {
		out.Distribution = append(out.Distribution, *g)
	}
	sort.Slice(out.Distribution, func(i, j int) bool {
		a, b := out.Distribution[i], out.Distribution[j]
		if a.Total == b.Total {
			return a.Source < b.Source
		}
		return a.Total > b.Total
	})
	s, err := settings(tx)
	if err != nil {
		return out, err
	}
	for _, rule := range s.Budgets {
		first := today
		switch rule.Period {
		case "每周":
			first = today.AddDate(0, 0, -((int(today.Weekday()) + 6) % 7))
		case "每月":
			first = today.AddDate(0, 0, 1-today.Day())
		}
		b := BudgetUsage{Rule: rule}
		if err = tx.QueryRow("SELECT coalesce(sum(input+output+cache),0),coalesce(sum(cost),0) FROM usage WHERE ts>=? AND ts<?", first.Unix(), today.AddDate(0, 0, 1).Unix()).Scan(&b.Tokens, &b.Cost); err != nil {
			return out, err
		}
		out.Budgets = append(out.Budgets, b)
	}
	return out, tx.Commit()
}

type Detail struct {
	Timestamp                            float64
	Source, Model                        string
	Input, Output, CacheRead, CacheWrite int64
	Cost                                 float64
}

type DetailPage struct {
	Rows  []Detail
	Count int
	Page  int
}

const detailFields = "ts,source,model,input,output,cache-creation,creation,cost"
const detailOrder = " ORDER BY ts DESC,dedupe"

func detailRow(rows *sql.Rows) (Detail, error) {
	var r Detail
	err := rows.Scan(&r.Timestamp, &r.Source, &r.Model, &r.Input, &r.Output, &r.CacheRead, &r.CacheWrite, &r.Cost)
	r.Model = desktopModelName(r.Source, r.Model)
	return r, err
}

func details(db *sql.DB, f Filter, page int) (DetailPage, error) {
	out := DetailPage{Rows: []Detail{}}
	where, args, err := f.predicate(time.Now())
	if err != nil {
		return out, err
	}
	tx, err := db.Begin()
	if err != nil {
		return out, err
	}
	defer tx.Rollback()
	if err = tx.QueryRow("SELECT count(*) FROM usage"+where, args...).Scan(&out.Count); err != nil {
		return out, err
	}
	out.Page = max(0, min(page, (out.Count-1)/50))
	rows, err := tx.Query("SELECT "+detailFields+" FROM usage"+where+detailOrder+" LIMIT 50 OFFSET ?", append(args, out.Page*50)...)
	if err != nil {
		return out, err
	}
	defer rows.Close()
	for rows.Next() {
		r, err := detailRow(rows)
		if err != nil {
			return out, err
		}
		out.Rows = append(out.Rows, r)
	}
	if err = rows.Err(); err != nil {
		return out, err
	}
	return out, tx.Commit()
}

// Spreadsheet apps may interpret text cells starting with formula characters.
func csvText(s string) string {
	if strings.HasPrefix(s, "\t") || strings.HasPrefix(s, "\r") || strings.HasPrefix(s, "\n") || strings.ContainsAny(firstNonSpace(s), "=+-@") {
		return "'" + s
	}
	return s
}
func firstNonSpace(s string) string {
	for _, r := range strings.TrimSpace(s) {
		return string(r)
	}
	return ""
}

func exportCSV(db *sql.DB, f Filter, path string) error {
	where, args, err := f.predicate(time.Now())
	if err != nil {
		return err
	}
	rows, err := db.Query("SELECT "+detailFields+" FROM usage"+where+detailOrder, args...)
	if err != nil {
		return err
	}
	defer rows.Close()
	file, err := os.CreateTemp(filepath.Dir(path), ".tokenscope-report-*.tmp")
	if err != nil {
		return err
	}
	defer os.Remove(file.Name())
	defer file.Close()
	if _, err = file.WriteString("\ufeff"); err != nil {
		return err
	}
	w := csv.NewWriter(file)
	if err = w.Write([]string{"timestamp", "source", "model", "inputTokens", "outputTokens", "cacheReadTokens", "cacheCreationTokens", "totalTokens", "estimatedCostUSD"}); err != nil {
		return err
	}
	for rows.Next() {
		r, err := detailRow(rows)
		if err != nil {
			return err
		}
		row := []string{time.UnixMilli(int64(r.Timestamp * 1000)).UTC().Format(time.RFC3339Nano), csvText(r.Source), csvText(r.Model)}
		for _, n := range []int64{r.Input, r.Output, r.CacheRead, r.CacheWrite, r.Input + r.Output + r.CacheRead + r.CacheWrite} {
			row = append(row, strconv.FormatInt(n, 10))
		}
		row = append(row, strconv.FormatFloat(r.Cost, 'f', -1, 64))
		if err = w.Write(row); err != nil {
			return err
		}
	}
	if err = rows.Err(); err != nil {
		return err
	}
	w.Flush()
	if err = w.Error(); err != nil {
		return err
	}
	if err = file.Close(); err != nil {
		return err
	}
	return os.Rename(file.Name(), path)
}
