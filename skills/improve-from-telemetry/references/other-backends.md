# Other backends

The measurements only need Claude Code's log events (exported as OTLP logs) with their
attributes. What changes per backend is where the attributes live and how percentiles over
an expression are written. Check names with a sample record first: some pipelines rename
dots to underscores (`event.name` → `event_name`) or nest attributes under `attributes.` /
`LogAttributes[...]`. Numbers can arrive as strings; cast before aggregating.

Demo-safe rules apply everywhere: never touch `cost_usd` / `cost_usd_micros` or the cost
counter, never select all columns from `api_request` rows, never select raw `error`,
`prompt` or `response` text.

The measurement definitions are in SKILL.md (M1–M10); below are the shapes that differ per
backend. Discovery (Step 1) works the same way everywhere: list columns or attributes, count
by identity, a 90-day daily count for retention, counts by `app.version`.

## SQL (ClickHouse via the OTel Collector exporter, BigQuery, Postgres, DuckDB over exports)

ClickHouse `otel_logs` keeps attributes in `LogAttributes` (Map(String,String)):

```sql
-- M3: main-thread context percentiles
SELECT count() AS n,
  quantiles(0.5, 0.9, 0.99)(
    toUInt64OrZero(LogAttributes['input_tokens']) +
    toUInt64OrZero(LogAttributes['cache_read_tokens']) +
    toUInt64OrZero(LogAttributes['cache_creation_tokens'])) AS ctx
FROM otel_logs
WHERE ServiceName = 'claude-code'
  AND LogAttributes['event.name'] = 'api_request'
  AND LogAttributes['query_source'] = 'repl_main_thread'
  AND LogAttributes['user.email'] = {user:String}   -- or ResourceAttributes, depending on pipeline
  AND Timestamp >= {start:DateTime} AND Timestamp < {end:DateTime};

-- M4a: delegation share of cache reads
SELECT LogAttributes['query_source'] AS src,
  sum(toUInt64OrZero(LogAttributes['cache_read_tokens'])) AS cache_read,
  round(100 * cache_read / sum(cache_read) OVER (), 1) AS pct
FROM otel_logs WHERE ... AND LogAttributes['event.name'] = 'api_request'
GROUP BY src ORDER BY cache_read DESC;

-- M7: WebFetch failures by domain (needs OTEL_LOG_TOOL_DETAILS=1)
SELECT domain(JSONExtractString(LogAttributes['tool_input'], 'url')) AS host, count() AS failures
FROM otel_logs WHERE ... AND LogAttributes['event.name'] = 'tool_result'
  AND LogAttributes['tool_name'] = 'WebFetch' AND LogAttributes['success'] = 'false'
GROUP BY host ORDER BY failures DESC;
```

BigQuery: `APPROX_QUANTILES(expr, 100)[OFFSET(50)]`, `NET.HOST(JSON_VALUE(tool_input, '$.url'))`.
Postgres: `percentile_cont(0.5) WITHIN GROUP (ORDER BY expr)`.

## Honeycomb

Events land in a dataset named after `service.name`. Percentiles can't take an expression, so
add a derived column `context_tokens = SUM($input_tokens, $cache_read_tokens, $cache_creation_tokens)`
and query `P50(context_tokens)` WHERE `event.name = api_request` AND `query_source = repl_main_thread`.
Shares (M4a): `SUM(cache_read_tokens)` GROUP BY `query_source`, then compute the share by hand.
Domain extraction (M7): a derived column with `REG_VALUE($tool_input, "https?://([^/\"]+)")`.

## Grafana Loki (LogQL)

Attributes usually arrive as structured metadata or labels (dots become underscores):

```logql
quantile_over_time(0.5,
  {service_name="claude-code"} | event_name="api_request" | query_source="repl_main_thread"
  | user_email="<USER>" | unwrap cache_read_tokens [1d]) by ()
```
Loki can't add three unwrapped fields in one quantile; use a Grafana transformation, or
compute P50 of `cache_read_tokens` alone and say so (it dominates the sum in practice; the
source review's earliest queries used it too). Sums by `query_source`:
`sum by (query_source) (sum_over_time({...} | event_name="api_request" | unwrap cache_read_tokens [$__range]))`.

## Datadog

Logs from OTLP keep attributes as `@query_source`, `@event.name` etc. Create measures for the
token fields, then use Log Analytics: `p50(@context_tokens)` needs a calculated field
(`@input_tokens + @cache_read_tokens + @cache_creation_tokens`). Group by `@query_source` for
M4a. Monitors map 1:1 to the Bronto examples.

## Elastic (ES|QL)

```esql
FROM logs-*
| WHERE service.name == "claude-code" AND attributes.event.name == "api_request"
    AND attributes.query_source == "repl_main_thread"
| EVAL ctx = TO_LONG(attributes.input_tokens) + TO_LONG(attributes.cache_read_tokens) + TO_LONG(attributes.cache_creation_tokens)
| STATS n = COUNT(*), p50 = PERCENTILE(ctx, 50), p90 = PERCENTILE(ctx, 90), p99 = PERCENTILE(ctx, 99)
```

## No backend yet: local transcripts

`scripts/local-transcripts.sh [days]` reads `~/.claude/projects/**/*.jsonl` (main-thread
transcripts only) and prints main-thread request count, context P50/P90/P99 and agent calls
per 1,000 main-thread requests. It approximates M3 and M4b only, for the days still on disk
(transcripts are cleaned up after `cleanupPeriodDays`, default 30). Hooks, images, WebFetch and
subagent model mix need the OTel events. With only this fallback, the top recommendation is
G1 (turn telemetry on, see `telemetry-setup.md`), followed by whatever M3/M4b support; list
everything else under "Couldn't measure".
