---
name: improve-from-telemetry
description: Read a person's own Claude Code OpenTelemetry data from their observability platform (Bronto via the Bronto MCP tools preferred; other OTLP backends such as ClickHouse, Honeycomb, Loki, Datadog or Elastic, or local transcripts as a fallback), measure how they use Claude Code, and output a ranked list of concrete recommendations for their setup and habits (hooks, subagents and models, context, images, permissions, MCP servers, telemetry gaps), each with evidence, the exact change and a query to verify it later. Use when asked to improve, tune, review or audit a Claude Code setup from telemetry or usage data, or to re-check earlier recommendations.
license: Apache-2.0
argument-hint: "[days, default 30] [--remeasure <previous recommendations file>] [--demo-safe]"
---

# Improve Claude Code from telemetry

The deliverable is a **ranked list of recommendations**, not a measurement report. Every
recommendation carries its evidence (value, window, sample size), the exact change, the
expected effect, and a query to re-run in 1–2 weeks to check it worked.

Five steps: discover the data, measure, map measurements to recommendations, add telemetry
gaps, write the output. Re-measuring an earlier file is a secondary mode (end of this file).

Files:
- `references/bronto.md`: Bronto MCP tool calls for every step (preferred backend).
- `references/other-backends.md`: SQL/ClickHouse/BigQuery, Honeycomb, Loki, Datadog, Elastic,
  and the no-backend fallback (`scripts/local-transcripts.sh`).
- `references/fixes.md`: the exact change behind each recommendation, with doc links.
- `references/telemetry-setup.md`: env vars and managed-settings snippet to turn telemetry on.
- `references/recommendations-template.md`: the output format.
- `examples/`: ready-to-copy hook scripts and subagent definitions that some fixes point to.

## Demo-safe rules (always on)

Query output is often on a shared screen, so a number that only appears in a tool result
still leaks.
- Never query cost fields (`cost_usd`, `cost_usd_micros`, the `claude_code.cost.usage`
  metric): no SUM, AVG, group-by, filter or select on them. This skill never needs them.
- Never select all fields (`*`, or omitting `select`) on `api_request` events: they carry the
  cost fields. Select only the fields you need.
- Measure spend in tokens (input, output, cache read, cache creation). Show shares as
  percentages and comparisons as ratios. Never convert tokens to money.
- Filter on the person's identity (`user.email` etc.) but never print it, and never print
  other people's identities from a shared dataset.
- Don't select raw content or error fields (`prompt`, `response`, `error`, tool output):
  error text can hold whole HTML pages with client IP addresses. Count and bucket them with
  pattern filters instead.
- Read-only: don't create or change dashboards, monitors or saved searches unless asked.

## Step 1. Discover the data

Record each answer; it goes in the output's "Data" section.

1. **Backend and dataset.** Prefer Bronto MCP if connected (`get_datasets_by_name`, or search
   for `claude-code`). Else ask which backend holds the data. No backend: use
   `scripts/local-transcripts.sh` (covers M3 and M4b only) and make "turn on telemetry" the
   top recommendation (`references/telemetry-setup.md`).
2. **Keys.** List the attribute names (`get_keys` in Bronto). Note spelling (`event.name` vs
   `event_name`, prefixes like `$` or `attributes.`) and types; numbers may be strings.
3. **Identity filter.** Count events by `user.email` (or `user.account_uuid`, `user.id`, or a
   resource attribute the team set). Pick the person's value; **every query filters on it**.
   If no identity attribute exists and the dataset is shared, say the results mix people.
4. **Window and retention.** Default: last 30 days (or the `days` argument). Run a coarse
   time series over 90 days to find where data starts and any gaps (days without events).
   Use the actual first and last day with data as the window, not the nominal range.
5. **Versions.** `app.version` counts in the window. Attribute names change between
   versions; note the main ones.
6. **Optional attributes.** Check, by count only:
   - tool details: share of `tool_result` events with `tool_input` present
     (`OTEL_LOG_TOOL_DETAILS=1`); M2, M7 and per-agent names need it;
   - traces: spans from service `claude-code`, and spans from tools Claude ran (child spans
     under Claude Code's Bash spans, e.g. a `launched_by=claude-code` resource attribute);
   - metrics: `claude_code.*` metric streams (token usage, sessions, active time);
   - content logging: whether `user_prompt`/`assistant_response` carry real text or
     `<REDACTED>` (count events matching `%REDACTED%`; never select the text);
   - `effort`, `query_source`, `agent_type`, `hook_event`, `is_async`, `mcp_server.name`.
7. **Local config (if running on the person's machine).** Read the `hooks` section of
   `~/.claude/settings.json` and project `.claude/settings*.json`, and list
   `~/.claude/agents/`. Telemetry often can't say which hook command is slow or whether it is
   async; the config can. Don't print secrets (headers, keys) from settings.

## Step 2. Measure

Run each over the window, filtered to the person. Record value, sample size (the count the
value rests on) and the exact query. Send independent queries in parallel.

| # | Measurement | Definition |
|---|---|---|
| M1 | Hook wait | SUM(`total_duration_ms`) of `hook_execution_complete` grouped by `hook_event`, plus P95 per group. Per tool call: PreToolUse + PostToolUse sum ÷ COUNT(`tool_result`). Per prompt: UserPromptSubmit + Stop sum ÷ COUNT(`user_prompt`). Async hooks can still report a duration and `is_async` is often absent, so check the config (Step 1.7) before calling a duration "wait". `hook_name` is usually `<event>:<matcher>`, not the command. |
| M2 | Large image reads | `tool_result`, `tool_name = Read`: P50/P95/MAX of `tool_result_size_bytes`. Count reads > 500 KB whose `tool_input` mentions `.png/.jpg/.jpeg` and not `shrunk-images` (the example downscaler's cache), against all image reads. Top 10 by size (`tool_input`, size) shows where they come from (screenshots, video frames, contact sheets). Split by week to see a trend. |
| M3 | Main-thread context size | `api_request`, `query_source = repl_main_thread`: P50/P90/P99 of `input_tokens + cache_read_tokens + cache_creation_tokens`. If the backend can't take percentiles of a sum (Bronto can't), use `cache_read_tokens` and say so: it is typically > 90% of the sum (check with three SUMs). Also the share of requests above 200k. |
| M4a | Delegation share | SUM(`cache_read_tokens`) of `api_request` grouped by `query_source`. Main-thread share = `repl_main_thread` ÷ total. `agent:*` are subagents, `compact` is compaction. |
| M4b | Agent calls per 1,000 main-thread requests | COUNT(`tool_result`, `tool_name = Agent`) ÷ COUNT(`api_request`, `query_source = repl_main_thread`) × 1000. |
| M5 | Subagent model × effort | `api_request`, `query_source LIKE 'agent:%'`: COUNT by `model`, `effort`; then by `query_source`, `model`; SUM(`cache_read_tokens`) by `model`. Top-model share = its requests ÷ all subagent requests. Flag `xhigh`/`max` subagents. Cross-check `subagent_completed` by `agent_type`, `model`. |
| M6 | Compactions | `compaction` by `trigger` (auto/manual): COUNT and P50 `pre_tokens`. |
| M7 | WebFetch failures | `tool_result`, `tool_name = WebFetch`: COUNT by `success` (often the strings `'true'`/`'false'`). For failures, pull `tool_input`, extract the URL host and tally per domain. |
| M8 | API errors | COUNT(`api_error`) per 1,000 `api_request`. Group by a status attribute if one exists; otherwise bucket with pattern filters on the error text, which starts with the status (`429%`, `529%` or `%overloaded%`, `403%`, `400%`, `%prompt is too long%`, `%login%`), without selecting it. Note whether errors cluster in one short burst. |
| M9 | MCP connection failures | `mcp_server_connection` by `status` (connected/failed); failures by `server_scope`, `transport_type`, `mcp_server.name` if present; weekly trend. |
| M10 | Tool failures and permission prompts | `tool_result` with `success = 'false'` by `tool_name` (rate per tool). `tool_decision` by `decision` and `source` (`config`, `hook`, `user_temporary`, `user_permanent`, `user_reject`…): prompts the person had to answer per day. |

Optional context for the summary: tool mix (`tool_result` by `tool_name`), main-thread model
and effort mix, skills used (`skill_activated`), sessions per day.

## Step 3. Map measurements to recommendations

Go through the catalogue. A row becomes a recommendation only when its threshold is met **and**
the sample is big enough (roughly ≥ 100 underlying events, or say it's low-confidence). Rows
below threshold go to "already fine". Rows you couldn't measure go to "couldn't measure", with
the reason. Exact changes, snippets and doc links are in `references/fixes.md` under the ID.

| ID | Signal | Worth acting on when | Fix | Expected effect | Verify with |
|---|---|---|---|---|---|
| R1 | M1 | Blocking hook wait > 0.2 s per tool call, or > 0.2 s per prompt for UserPromptSubmit/Stop/SubagentStop, from a hook that only has side effects | Mark that hook `"async": true`; keep hooks that decide, block or rewrite input synchronous but fast | Wait per call/prompt down to < 0.1 s | M1 by `hook_event` |
| R2 | M2 | > 1 large image read per active day, or > 10% of image reads | `PreToolUse` hook on `Read` that hands Claude a downscaled copy (`examples/hooks/shrink-image-read.sh`); write frames and contact sheets as ≤ 1280 px JPEG | Large image reads near 0; image-read P50 bytes down | M2 count, weekly |
| R3 | M3 | P50 > 150k tokens, or P90 > 250k, or > 25% of requests above 200k | Delegate legwork (R4); `/compact` at phase breaks, `/clear` between unrelated tasks; a context nudge hook (`examples/hooks/context-nudge.sh`); a status line showing context | P50 down 20–40% | M3 |
| R4 | M4a, M4b | Main-thread share > 60%, or < 20 agent calls per 1,000 main-thread requests while R3 fires | Read-only and build/test subagents with pinned model and effort (`examples/agents/`), plus a delegation rule in `~/.claude/CLAUDE.md` | Main-thread share down to 40–50%; agent calls up | M4a, M4b |
| R5 | M5 | Top model > 50% of subagent requests, or any `xhigh`/`max` subagents, or `general-purpose` is the busiest agent type | Pin `model`/`effort` in agent definitions; CLAUDE.md rule: legwork to the cheaper agents, the top model only for judgment, never inherit `xhigh` | Top-model share of subagent requests down; no `xhigh` subagents | M5 |
| R6 | M6 | Auto compactions > 50% of all, or auto P50 `pre_tokens` > 80% of the context window | Compact by hand at natural breaks; delegate earlier (R4) | Fewer auto compactions; lower `pre_tokens` | M6 |
| R7 | M7 | A domain with ≥ 3 failures and ≥ 80% failure rate; or overall failure rate > 10% | `permissions.deny` rules `WebFetch(domain:…)`; a research agent told to move on after one failure | Failure rate under 5% | M7 by domain |
| R8 | M8 | > 5 errors per 1,000 requests, or repeated 429/529, or "prompt too long" | 429/529: fewer parallel agents; too long / image 400s: R2, R3; auth errors: re-login | Errors < 2 per 1,000 | M8 |
| R9 | M9 | > 10% of connections fail over the last 2 weeks | `claude mcp list` to find dead servers; remove, fix auth, or scope project-only servers to their project | Failures near 0; faster startup | M9 weekly |
| R10 | M10 | A tool's failure rate > 10% (≥ 50 calls); or > 20 answered permission prompts per active day | Failures: a CLAUDE.md note with the right command, or a fixed tool. Prompts: `permissions.allow` rules for safe read-only commands | Failure rate and prompts per day down | M10 |

Rank what qualifies by **impact × effort**:
- Impact: High when it touches most requests or tokens (R3, R4, R5 usually), or wastes
  time on every call (R1); Medium for a clear but narrow waste; Low for rare events.
  Scale by how far past the threshold the value is.
- Effort: Low = one settings or CLAUDE.md edit; Medium = install a hook or agents;
  High = a habit change.
- Order: High/Low first, then High/Medium, Medium/Low, and so on. Cap at about 7; put the rest
  under "Also worth a look".

Only recommend what the data supports. If the person already runs a fix (from the config in
Step 1.7) and the number is still high, say the fix isn't working and why it might not be.

## Step 4. Telemetry gaps

Gaps in the data are recommendations too (rank them like the others; effort is usually Low).
Snippets in `references/telemetry-setup.md`.

| ID | Gap | Fix |
|---|---|---|
| G1 | No events at all, or only metrics | `CLAUDE_CODE_ENABLE_TELEMETRY=1`, `OTEL_LOGS_EXPORTER=otlp` |
| G2 | `tool_input` missing (M2, M7, agent names unmeasurable) | `OTEL_LOG_TOOL_DETAILS=1` (logs commands, paths, URLs; no file contents) |
| G3 | No traces, or no spans from tools Claude runs | `CLAUDE_CODE_ENHANCED_TELEMETRY_BETA=1`, `OTEL_TRACES_EXPORTER=otlp`; wrap builds and tests with `otel-cli exec` so they appear under Claude Code's `TRACEPARENT` |
| G4 | No `claude_code.*` metrics, or coarse ones | `OTEL_METRICS_EXPORTER=otlp`; `OTEL_METRIC_EXPORT_INTERVAL` (default 60000 ms) |
| G5 | No identity attribute in a shared dataset | Sign in with an account (adds `user.email`), or add `OTEL_RESOURCE_ATTRIBUTES=user.name=…` |
| G6 | Retention shorter than ~30 days, or gaps of several days | Longer retention for this dataset; telemetry set in managed settings so every machine and IDE session exports |
| G7 | Prompts or responses logged as real text | Turn `OTEL_LOG_USER_PROMPTS` / `OTEL_LOG_ASSISTANT_RESPONSES` off unless needed; it's a privacy and demo risk |
| G8 | Fields the review needed but didn't get (e.g. `is_async`, `mcp_server.name`, an HTTP status on `api_error`) | Note as a limit; check after the next Claude Code update |

## Step 5. Output

Write the file from `references/recommendations-template.md` (default:
`claude-code-recommendations-<YYYY-MM-DD>.md` in the current directory, or a path the person
gives). Then reply with the short summary and the top three recommendations, and give the
file's full absolute path.

Every recommendation must include: finding with evidence (value, window, sample size),
recommendation, exact change, expected effect, and the verification query text. Also list
"Already fine" (with the values) and "Couldn't measure" (with the reason). State caveats: one
window, the work done varies, percentiles move with a few long sessions, quality isn't
measured.

## Re-measure mode (`--remeasure <file>`)

1. Read the previous recommendations file: its window, filter, and each verification query.
2. Ask which recommendations were applied and when (or infer from config changes).
3. Re-run each verification query unchanged over the window from the change date to now;
   also run it over a same-length window just before the change, to rule out drift.
4. Write a new file with a "Since last time" table first (recommendation, before, after,
   change, sample sizes, verdict: worked / no change / worse / not applied), then a fresh
   ranked list from Steps 2–4. Keep definitions identical; if one must change, say so and run
   the old one too.
