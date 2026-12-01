# Bronto MCP

Bronto's MCP server (EU or US; tool names look like `mcp__<server>__timeseries`) has what this
skill needs: `get_datasets_by_name`, `get_keys`, `get_sources`, `timeseries` (aggregates) and
`search_logs` (raw records). If its tools are deferred, load them first (e.g. a tool search
for `+Bronto`). This skill only reads; leave `create_*` tools alone unless asked.

Placeholders: `<LOG_ID>` is the dataset id; `<USER>` is the person's `user.email`. Filter on
`<USER>`, never print it.

## Syntax that works (checked against real data)

- Attributes are `"$name"`: `"$event.name"`, `"$query_source"`, `"$user.email"`.
- `search_filter` is SQL-like: `=`, `IN (...)`, `LIKE`, `ILIKE`, `NOT ILIKE`, `>`,
  `IS NULL` / `IS NOT NULL`, `AND`/`OR`, parentheses. Strings in single quotes, numbers bare.
- `metric_functions`: `COUNT(*)`, `SUM("$x")`, `AVG`, `P50`, `P90`, `P95`, `P99`, `MAX`.
- **No arithmetic inside a function**: `P50("$input_tokens" + "$cache_read_tokens")` returns
  `400 Invalid query`. For M3 use `P50("$cache_read_tokens")` (and P90, P99), and check the
  proxy with `SUM` of `input_tokens`, `cache_read_tokens`, `cache_creation_tokens` on the same
  filter: cache reads are usually > 90% of the total.
- **With `group_by_keys`, only the first function comes back** (plus the event count). Put the
  one you need first, or send one call per function in parallel.
- `minimal_output: true` drops per-bucket values. Leave it off when you need a time series
  (retention, weekly trends); keep it on for single totals.
- `get_keys` may list `$success` as BOOLEAN, but comparing to the strings `'true'`/`'false'`
  works on `tool_result`.
- Time: `"time_range": "Last 30 days"`, or `timerange_start`/`timerange_end` in epoch ms.
- Dataset by name: `"from_expr": "(\"collection\" IN ('dev-tooling')) AND (\"dataset\" IN ('claude-code'))"`.
  Bronto files data under collection = `service.namespace`, dataset = `service.name`.
- Traces: `timeseries`/`search_logs` with `"from": ["traces"]` and keys like
  `"Resource:service.name"`, `"Resource:launched_by"`, `"Span:name"`.
- Metrics: `get_sources` with `"name": "metrics.claude_code.%"` lists the streams.
  Never query `claude_code.cost.usage`.

Base for every `timeseries` call below:

```json
{"log_ids": ["<LOG_ID>"], "time_range": "Last 30 days", "num_of_slices": 1, "minimal_output": true,
 "search_filter": "\"$user.email\" = '<USER>' AND <suffix>", "metric_functions": ["..."]}
```

## Step 1: discover

| What | Call |
|---|---|
| Dataset | `get_datasets_by_name` with `collection_name`, `dataset_name` (e.g. `dev-tooling`, `claude-code`) |
| Keys | `get_keys` with `log_id` |
| Identity | `timeseries`, no user clause, `"$event.name" = 'api_request'`, group by `["$user.email"]`, `COUNT(*)` (don't echo the values) |
| Event mix | user clause only, group by `["$event.name"]` |
| Retention, gaps | suffix `"$event.name" = 'api_request'`, `"time_range": "Last 90 days"`, `num_of_slices: 13`, **no** `minimal_output` |
| Versions | suffix `"$event.name" = 'api_request'`, group by `["$app.version"]` |
| Tool details | suffix `"$event.name" = 'tool_result' AND "$tool_input" IS NOT NULL`, `COUNT(*)`, against all `tool_result` |
| Content logging | suffix `"$event.name" IN ('user_prompt','assistant_response') AND ("$prompt" ILIKE '%REDACTED%' OR "$response" ILIKE '%REDACTED%')` vs. all such events (count only) |
| Traces | `"from": ["traces"]`, filter `"Resource:service.name" = 'claude-code' OR "Resource:launched_by" = 'claude-code'`, group by `["Resource:service.name"]` |
| Metrics | `get_sources` with `"name": "metrics.claude_code.%"` |

## Step 2: measurements (suffix after the user clause)

| # | `search_filter` suffix | `metric_functions` | `group_by_keys` |
|---|---|---|---|
| M1 | `"$event.name" = 'hook_execution_complete'` | `SUM("$total_duration_ms")`; then `P95("$total_duration_ms")` | `["$hook_event"]`, then `["$hook_name"]` |
| M1 calls | `"$event.name" = 'tool_result'` / `"$event.name" = 'user_prompt'` | `COUNT(*)` | none |
| M2 sizes | `"$event.name" = 'tool_result' AND "$tool_name" = 'Read'` | `COUNT(*)`, `P50("$tool_result_size_bytes")`, `P95(...)`, `MAX(...)` | none |
| M2 images | `... "$tool_name" = 'Read' AND ("$tool_input" ILIKE '%.png%' OR "$tool_input" ILIKE '%.jpg%' OR "$tool_input" ILIKE '%.jpeg%')` | `COUNT(*)` | none |
| M2 large | M2 images `AND "$tool_result_size_bytes" > 500000 AND "$tool_input" NOT ILIKE '%shrunk-images%'` | `COUNT(*)`; also `num_of_slices: 5` without `minimal_output` for the trend | none |
| M2 downscaled | `... "$tool_name" = 'Read' AND "$tool_input" ILIKE '%shrunk-images%'` | `COUNT(*)` | none |
| M3 | `"$event.name" = 'api_request' AND "$query_source" = 'repl_main_thread'` | `COUNT(*)`, `P50("$cache_read_tokens")`, `P90(...)`, `P99(...)`, `SUM("$input_tokens")`, `SUM("$cache_read_tokens")`, `SUM("$cache_creation_tokens")` | none |
| M3 > 200k | M3 suffix `AND "$cache_read_tokens" > 200000` | `COUNT(*)` | none |
| M4a | `"$event.name" = 'api_request'` | `SUM("$cache_read_tokens")` | `["$query_source"]` |
| M4b | `"$event.name" = 'tool_result' AND "$tool_name" = 'Agent'` | `COUNT(*)` | none |
| M5 | `"$event.name" = 'api_request' AND "$query_source" LIKE 'agent:%'` | `COUNT(*)` | `["$model", "$effort"]`, `["$query_source", "$model"]` |
| M5 tokens | same | `SUM("$cache_read_tokens")` | `["$model"]` |
| M5 check | `"$event.name" = 'subagent_completed'` | `COUNT(*)` | `["$agent_type", "$model"]` |
| M6 | `"$event.name" = 'compaction'` | `P50("$pre_tokens")` | `["$trigger"]` |
| M7 | `"$event.name" = 'tool_result' AND "$tool_name" = 'WebFetch'` | `COUNT(*)` | `["$success"]` |
| M8 | `"$event.name" = 'api_error'` | `COUNT(*)` | none; then one call per pattern, e.g. `AND "$error" ILIKE '429%'` |
| M9 | `"$event.name" = 'mcp_server_connection'` | `COUNT(*)` | `["$status"]`; failures by `["$server_scope", "$transport_type"]` |
| M10 | `"$event.name" = 'tool_result' AND "$success" = 'false'` | `COUNT(*)` | `["$tool_name"]` |
| M10 prompts | `"$event.name" = 'tool_decision'` | `COUNT(*)` | `["$decision", "$source"]` |

Raw records (M2 top 10, M7 domains) come from `search_logs` with the same filter and a narrow
`select`:

```json
{"log_ids": ["<LOG_ID>"], "time_range": "Last 30 days", "limit": 15,
 "order_by": "\"$tool_result_size_bytes\" DESC",
 "search_filter": "\"$user.email\" = '<USER>' AND \"$event.name\" = 'tool_result' AND \"$tool_name\" = 'Read' AND \"$tool_result_size_bytes\" > 500000",
 "select": ["$tool_input", "$tool_result_size_bytes"]}
```

For M7 use `"$tool_name" = 'WebFetch' AND "$success" = 'false'` and `"select": ["$tool_input"]`,
then tally hosts yourself. Never select `*` on `api_request`, and never select `$error`
(it can hold a whole HTML error page, including client IP addresses).

Quirks seen in real data (Claude Code 2.1.3xx):
- `hook_execution_complete` is one event per hook event, not per command: `$hook_name` is
  `<event>:<matcher>` (e.g. `PreToolUse:Bash`), with `$num_hooks`. `$is_async` was empty, and
  async hooks still reported durations, so read the settings to tell blocking from async.
- `api_error` had no HTTP status attribute; the status is the first token of `$error`.
- `mcp_server_connection` had `$status`, `$server_scope`, `$transport_type` but an empty
  `$mcp_server.name`.
- `tool_decision` has `$decision` and `$source` (`config`, `hook`, `user_temporary`,
  `user_permanent`, `user_reject`, `user_abort`); `$decision_source` was empty.

## Verification queries

Write each recommendation's verification as one of the calls above with an explicit window,
e.g. `timerange_start` = the change date in epoch ms and `time_range` omitted. In re-measure
mode, run the same call with `timerange_start`/`timerange_end` for the "before" window too.

## Optional: monitors to watch a fix (only if asked)

`create_monitor` supports `dry_run: true`; run that first. Example shape:

```json
{"monitors": [
  {"name": "Claude: xhigh subagents", "comparison_operator": "ABOVE", "threshold": 0, "window": "Last 24 hours",
   "queries": [{"name": "q", "select": "COUNT(*)", "from": ["<LOG_ID>"],
     "where": "\"$event.name\" = 'api_request' AND \"$user.email\" = '<USER>' AND \"$query_source\" LIKE 'agent:%' AND \"$effort\" = 'xhigh'"}]}
]}
```

Before editing an existing dashboard, clone it: editing a widget re-creates its metric, which
Bronto backfills only ~30 days. Never remove or change existing widgets (including cost
widgets) unless asked.
