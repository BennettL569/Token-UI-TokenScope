package main

import (
	"bytes"
	"database/sql"
	"strconv"
)

func stringOr(v any, fallback string) string {
	if s, ok := stringValue(v); ok {
		return s
	}
	return fallback
}

func parseOpenClawLine(line []byte, path, account string, prices []Price) (Record, bool) {
	if !bytes.Contains(line, []byte("\"usage\"")) {
		return Record{}, false
	}
	obj, ok := parseObject(line)
	if !ok {
		return Record{}, false
	}
	message, _ := obj["message"].(map[string]any)
	if message == nil {
		data, _ := obj["data"].(map[string]any)
		messages, _ := data["messagesSnapshot"].([]any)
		for i := len(messages) - 1; i >= 0; i-- {
			m, _ := messages[i].(map[string]any)
			if m["usage"] != nil {
				message = m
				break
			}
		}
	}
	u, _ := message["usage"].(map[string]any)
	input, output, write := intValue(u["input"]), intValue(u["output"]), intValue(u["cacheWrite"])
	cache := intValue(u["cacheRead"]) + write
	if input+output+cache <= 0 {
		return Record{}, false
	}
	ts, ok := parseDate(stringOr(obj["timestamp"], stringOr(obj["ts"], "")))
	if !ok {
		ts = float64(intValue(message["timestamp"])) / 1000
	}
	model := stringOr(message["model"], stringOr(obj["modelId"], "openclaw"))
	provider := stringOr(message["provider"], stringOr(obj["provider"], "local-openclaw"))
	var id *string
	if key, ok := stringFromKeys(obj, "id", "runId"); ok {
		id = ptr(key)
	}
	r := newRecord("OpenClaw", account, provider, model, ts, input, output, cache, write, id, path)
	cost, _ := u["cost"].(map[string]any)
	if n, ok := decimalValue(cost["total"]); ok {
		r.EstimatedCost = n
	} else {
		r.EstimatedCost = estimateCost(prices, r)
	}
	return r, true
}

func parseZCodeLine(line []byte, path, account string, prices []Price) (Record, bool) {
	if !bytes.Contains(line, []byte("model_io")) || !bytes.Contains(line, []byte("\"usage\"")) {
		return Record{}, false
	}
	obj, ok := parseObject(line)
	if !ok || obj["type"] != "model_io" {
		return Record{}, false
	}
	response, _ := obj["response"].(map[string]any)
	u, _ := response["usage"].(map[string]any)
	write := intValue(u["cacheWriteTokens"])
	cache := intValue(u["cacheReadTokens"]) + write
	input, output := max(0, intValue(u["inputTokens"])-cache), intValue(u["outputTokens"])
	if input+output+cache <= 0 {
		return Record{}, false
	}
	ts, ok := parseDate(stringOr(obj["completedAt"], stringOr(obj["startedAt"], "")))
	if !ok {
		return Record{}, false
	}
	var id *string
	if key, ok := stringValue(obj["requestId"]); ok {
		id = ptr(key + "#" + strconv.Itoa(intValue(obj["attempt"])))
	}
	model, _ := obj["model"].(map[string]any)
	r := newRecord("ZCode", account, stringOr(model["providerId"], "local-zcode"), stringOr(model["modelId"], stringOr(response["modelId"], "zcode")), ts, input, output, cache, write, id, path)
	r.EstimatedCost = estimateCost(prices, r)
	return r, true
}

func readHermes(path string, opts options, add func(Record)) error {
	db, err := openReadOnly(path)
	if err != nil {
		return err
	}
	defer db.Close()
	rows, err := db.Query(`SELECT s.id,coalesce(s.billing_provider,'local-hermes'),coalesce(s.model,'unknown'),
        coalesce(max(m.timestamp),s.ended_at,s.started_at,0),coalesce(s.input_tokens,0),
        coalesce(s.output_tokens,0)+coalesce(s.reasoning_tokens,0),coalesce(s.cache_read_tokens,0),
        coalesce(s.cache_write_tokens,0),s.estimated_cost_usd
        FROM sessions s LEFT JOIN messages m ON m.session_id=s.id GROUP BY s.id`)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var id, provider, model string
		var timestamp float64
		var input, output, read, write int
		var cost sql.NullFloat64
		if err = rows.Scan(&id, &provider, &model, &timestamp, &input, &output, &read, &write, &cost); err != nil {
			return err
		}
		if input+output+read+write <= 0 {
			continue
		}
		r := newRecord("Hermes", opts.account, provider, model, timestamp, input, output, read+write, write, ptr(id), path+":sessions")
		r.EstimatedCost = cost.Float64
		if !cost.Valid || cost.Float64 == 0 {
			r.EstimatedCost = estimateCost(opts.prices, r)
		}
		add(r)
	}
	return rows.Err()
}
