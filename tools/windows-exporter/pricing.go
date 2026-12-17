package main

import (
	"encoding/json"
	"errors"
	"os"
	"slices"
)

// Price is one row of TokenScope's pricing table (`UsageBackup.Pricing`): USD per million tokens.
type Price struct {
	Tool             string  `json:"tool"`
	Model            string  `json:"model"`
	InputPerMillion  float64 `json:"inputPerMillion"`
	OutputPerMillion float64 `json:"outputPerMillion"`
	CachePerMillion  float64 `json:"cachePerMillion"`
}

// defaultPrices is `UsageStore.defaultPricing()`, the table a fresh TokenScope install starts
// with. The Mac app prices records with its own (often edited) table, so a `pricing.json` exported
// from it should be used whenever possible; these are only the fallback.
var defaultPrices = slices.Concat([]Price{
	{"ClaudeCode", "claude-sonnet-4.5", 3, 15, 0.3},
	{"ClaudeCode", "claude-opus-4.1", 15, 75, 1.5},
	{"CodeX", "gpt-5.5", 5, 30, 0.5},
	{"CodeX", "gpt-5.4", 2.5, 15, 0.25},
	{"CodeX", "gpt-5.4-mini", 0.75, 4.5, 0.075},
	{"CodeX", "gpt-5.1-codex", 5, 20, 0.5},
	{"CodeX", "gpt-5-mini", 0.5, 2, 0.1},
	{"Hermes", "gpt-5.5", 5, 30, 0.5},
	{"Hermes", "claude-sonnet-4", 3, 15, 0.3},
	{"OpenClaw", "openclaw-agent", 1, 3, 0.1},
	{"OpenClaw", "qwen3-coder", 0.8, 2.4, 0.08},
	{"OpenCode", "opencode", 1, 3, 0.1},
	{"OpenCode", "claude-sonnet-4", 3, 15, 0.3},
	{"OpenCode", "gpt-5.1-codex", 5, 20, 0.5},
	{"Qoder", "qoder", 1, 3, 0.1},
	{"Qoder", "qmodel_latest", 1, 3, 0.1},
	{"Qoder", "claude-sonnet-4", 3, 15, 0.3},
	{"ZCode", "GLM-5.2", 1.4, 4.4, 0.26},
	{"ZCode", "GLM-5", 1, 3.2, 0.2},
	{"DeepSeekHarness", "deepseek-flash", 0.3, 1.2, 0.006},
	{"DeepSeekHarness", "deepseek-v4.1-flash", 0.3, 1.2, 0.006},
	{"DeepSeekHarness", "deepseek-v4-pro", 1.32, 3.96, 0.044},
	{"DeepSeekHarness", "deepseek-v4-flash", 0.3, 1.2, 0.006},
	{"DeepSeekHarness", "gpt-6.1-sol", 2, 10, 0.1},
	{"DeepSeekHarness", "glm-5.3", 1.4, 4.4, 0.26},
	{"Antigravity", "gemini-4-neon", 3, 15, 0.15},
	{"Antigravity", "gemini-4-carbon", 4, 20, 0.2},
	{"Antigravity", "gemini-4-argon", 4, 20, 0.2},
	{"Antigravity", "gemini-4-hydrogen", 1.5, 7.5, 0.075},
	{"Antigravity", "gemini-3.8-flash", 1.5, 7.5, 0.15},
	{"Antigravity", "claude-opus-5-5", 4, 20, 0.2},
	{"Antigravity", "claude-sonnet-5-5", 2, 10, 0.1},
	{"MiniMaxCode", "MiniMax-M4", 0.8, 3.1, 0.05},
	{"MiniMaxCode", "MiniMax-M3.1-Flash", 0.15, 0.6, 0.015},
	{"MiniMaxCode", "MiniMax-M3.1-Flash-Preview", 0.15, 0.6, 0.015},
	{"MiniMaxCode", "MiniMax-M3", 0.3, 1.2, 0.06},
	{"MiniMaxCode", "MiniMax-M2.7", 0.3, 1.2, 0.06},
	{"MiniMaxCode", "MiniMax-M2.7-highspeed", 0.6, 2.4, 0.06},
	{"MiniMaxCode", "MiniMax-M2.5", 0.3, 1.2, 0.03},
	{"MiniMaxCode", "MiniMax-M2.5-highspeed", 0.6, 2.4, 0.03},
	{"MiniMaxCode", "MiniMax-M2.1", 0.3, 1.2, 0.03},
	{"MiniMaxCode", "MiniMax-M2", 0.3, 1.2, 0.03},
	{"KimiCode", "kimi-k3.1-pro", 2, 10, 0.2},
	{"KimiCode", "kimi-k3.1-pro-highspeed", 4, 20, 0.2},
	{"KimiCode", "kimi-k3", 3, 15, 0.3},
	{"KimiCode", "kimi-k2.7-code", 0.95, 4, 0.19},
	{"KimiCode", "kimi-k2.7-code-highspeed", 1.9, 8, 0.38},
	{"KimiCode", "kimi-k2.6", 0.95, 4, 0.16},
	{"KimiCode", "k3.1-pro", 2, 10, 0.2},
	{"KimiCode", "k3.1-pro-highspeed", 4, 20, 0.2},
	{"KimiCode", "k3", 3, 15, 0.3},
	{"KimiCode", "k3-256k", 3, 15, 0.3},
	{"KimiCode", "kimi-for-coding", 0.95, 4, 0.19},
	{"KimiCode", "kimi-for-coding-highspeed", 1.9, 8, 0.38},
	{"KimiCode", "k3-agent", 3, 15, 0.3},
	{"KimiCode", "k3d1-agent", 2, 10, 0.2},
	{"KimiCode", "k2d8-preview", 0.95, 4, 0.19},
	{"ClaudeCode", "claude-fable-5-2", 8, 40, 0.2},
	{"ClaudeCode", "claude-fable-5-1", 10, 50, 0.25},
	{"ClaudeCode", "claude-fable-5", 10, 50, 1},
	{"ClaudeCode", "claude-opus-5-5", 4, 20, 0.2},
	{"ClaudeCode", "claude-opus-5", 5, 25, 0.5},
	{"ClaudeCode", "claude-opus-4-8", 5, 25, 0.5},
	{"ClaudeCode", "claude-opus-4-7", 5, 25, 0.5},
	{"ClaudeCode", "claude-opus-4-6", 5, 25, 0.5},
	{"ClaudeCode", "claude-sonnet-5-5", 2, 10, 0.1},
	{"ClaudeCode", "claude-sonnet-5", 2, 10, 0.2},
	{"ClaudeCode", "claude-sonnet-4-6", 3, 15, 0.3},
	{"ClaudeCode", "claude-haiku-5-5", 0.1, 0.5, 0.01},
	{"ClaudeCode", "claude-haiku-4-5", 1, 5, 0.1},
	{"ClaudeCode", "claude-haiku-4-5-20251001", 1, 5, 0.1},
	{"Hermes", "anthropic/claude-opus-4.7", 5, 25, 0.5},
	{"CodeX", "gpt-5.6-sol", 5, 30, 0.5},
	{"CodeX", "gpt-5.6-terra", 2, 12, 0.2},
	{"CodeX", "gpt-6-astra", 10, 50, 1},
	{"CodeX", "gpt-6.1-sol", 2, 10, 0.1},
	{"CodeX", "gpt-6.2-astra", 8, 40, 0.4},
	{"CodeX", "gpt-6.2-sol", 2, 10, 0.1},
	{"CodeX", "codex-auto-review", 0.2, 1.2, 0.02},
	{"Hermes", "gpt-image-2", 5, 30, 1.25},
	{"OpenCode", "glm-5.3", 1.4, 4.4, 0.26},
	{"Hermes", "glm-5.1", 1.4, 4.4, 0.26},
	{"Hermes", "glm-5-turbo", 1.2, 4, 0.24},
	{"OpenCode", "deepseek-v4.1-flash-abliterated", 0.3, 1.2, 0.006},
	{"Qoder", "DeepSeek-V4-Pro", 1.32, 3.96, 0.044},
	{"Hermes", "mimo-v2.5-pro", 0.435, 0.87, 0.0036},
	{"Hermes", "moonshotai/kimi-k2.6", 0.95, 4, 0.16},
}, catalogV3, catalogV4)

// Keep each release's new rows separate so desktop upgrades can merge just the additions a saved
// table hasn't seen (`catalogAdditions`).
var catalogV3 = []Price{
	{"CodeX", "gpt-6.3-astra", 8, 40, 0.4},
	{"CodeX", "gpt-6.1-terra", 1, 5, 0.05},
	{"CodeX", "gpt-6-sol", 2, 10, 0.2},
	{"CodeX", "gpt-6-luna", 0.1, 0.5, 0.01},
	{"CodeX", "gpt-6-cyber", 20, 100, 2},
	{"ClaudeCode", "claude-mythos-5-2", 8, 40, 0.2},
	{"ClaudeCode", "claude-mythos-5-1", 10, 50, 0.25},
	{"ClaudeCode", "claude-mythos-5", 10, 50, 1},
	{"ClaudeCode", "claude-opus-4-5", 5, 25, 0.5},
	{"ClaudeCode", "claude-opus-4-5-20251101", 5, 25, 0.5},
	{"ClaudeCode", "claude-opus-4-1-20250805", 15, 75, 1.5},
	{"ClaudeCode", "claude-opus-4-20250514", 15, 75, 1.5},
	{"OpenCode", "qwen4-max", 1.5, 4.5, 0.075},
	{"OpenCode", "qwen4-35b-a3b", 0.06, 0.36, 0.003},
	{"OpenCode", "qwen4-35b-a3b-balanced", 0.06, 0.36, 0.003},
	{"OpenCode", "qwen3.8-max", 2, 6, 0.25},
	{"OpenCode", "qwen3.8-flash", 0.15, 0.47, 0.016},
	{"OpenCode", "glm-5.4", 1.4, 4.4, 0.26},
	{"OpenCode", "glm-5.3-flash", 0.15, 0.5, 0.03},
	{"OpenCode", "glm-5.3-flashx", 0.37, 1.25, 0.075},
	{"OpenCode", "deepseek-v4.1-flash-1214", 0.3, 1.2, 0.006},
	{"OpenCode", "deepseek-v4.1-flash-1017", 0.3, 1.2, 0.006},
	{"OpenCode", "deepseek-v4-pro-0813", 1.32, 3.96, 0.044},
	{"OpenCode", "kimi-k3.1-pro-ad", 2, 10, 0.2},
	{"MiniMaxCode", "MiniMax-M4-Highspeed", 1.6, 6.2, 0.1},
	{"MiniMaxCode", "DeepSeek-Flash", 0.3, 1.2, 0.006},
	{"Hermes", "mimo-v2.6-pro", 0.435, 0.87, 0.0036},
	{"Hermes", "mimo-v2.6-flash", 0.14, 0.28, 0.0028},
	{"Hermes", "mimo-v2.6-pro-ultraspeed", 4.35, 8.7, 0.036},
	{"Antigravity", "gemini-3.6-flash", 1.5, 7.5, 0.15},
	{"Antigravity", "gemini-3.7-flash", 1.5, 7.5, 0.15},
}

// catalogV4 is Pi's rows (the `.pi` rows of `UsageStore.basePricing`). Pi records carry Pi's own
// cost, so these only price a request Pi reports at 0, and only for the models no other tool's row
// prices: GitHub Copilot's dotted Claude ids at Anthropic's prices for the same models, GLM-5.2
// under Pi's lower-case id, xAI's and OpenAI's.
var catalogV4 = []Price{
	{"Pi", "claude-opus-5.5", 4, 20, 0.2},
	{"Pi", "claude-sonnet-5.5", 2, 10, 0.1},
	{"Pi", "claude-haiku-5.5", 0.1, 0.5, 0.01},
	{"Pi", "claude-fable-5.2", 8, 40, 0.2},
	{"Pi", "claude-fable-5.1", 10, 50, 0.25},
	{"Pi", "claude-opus-4.8", 5, 25, 0.5},
	{"Pi", "claude-sonnet-4.6", 3, 15, 0.3},
	{"Pi", "claude-haiku-4.5", 1, 5, 0.1},
	{"Pi", "glm-5.2", 1.4, 4.4, 0.26},
	{"Pi", "grok-4.7", 2, 6, 0.5},
	{"Pi", "grok-4.6", 2, 6, 0.5},
	{"Pi", "gpt-5.6-luna", 0.2, 1.2, 0.02},
}

// estimateCost ports `PricingEngine.estimate`: the row for this tool and model, else the first row
// for the model under any tool, else $3 / $15 / $0.30 per million.
func estimateCost(prices []Price, r Record) float64 {
	match := Price{InputPerMillion: 3, OutputPerMillion: 15, CachePerMillion: 0.3}
	found := false
	for _, p := range prices {
		if p.Tool == r.Source && p.Model == r.Model {
			match, found = p, true
			break
		}
	}
	if !found {
		for _, p := range prices {
			if p.Model == r.Model {
				match = p
				break
			}
		}
	}
	return float64(r.InputTokens)/1e6*match.InputPerMillion +
		float64(r.OutputTokens)/1e6*match.OutputPerMillion +
		float64(r.CacheTokens)/1e6*match.CachePerMillion
}

// loadPrices reads a pricing table: a TokenScope full backup (its "pricing" array) or a bare array
// of the same rows.
func loadPrices(path string) ([]Price, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var backup struct {
		Pricing []Price `json:"pricing"`
	}
	if json.Unmarshal(data, &backup) == nil && len(backup.Pricing) > 0 {
		return backup.Pricing, nil
	}
	var rows []Price
	if json.Unmarshal(data, &rows) == nil && len(rows) > 0 {
		return rows, nil
	}
	return nil, errors.New("no pricing rows found (expected a TokenScope backup or an array of pricing rows)")
}
