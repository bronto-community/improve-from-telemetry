# Telemetry setup for this skill

Claude Code exports OpenTelemetry metrics, log events and (beta) traces. This skill reads the
log events; metrics and traces help with G3/G4. Reference:
<https://code.claude.com/docs/en/monitoring-usage>.

## Env vars

Put these in `env` of `~/.claude/settings.json` (one person) or in managed settings (everyone
on a machine or fleet; `/Library/Application Support/ClaudeCode/managed-settings.json` on
macOS, `/etc/claude-code/managed-settings.json` on Linux; see
<https://code.claude.com/docs/en/settings>). Managed settings win over user settings, so a
fleet-wide endpoint there can't be overridden by accident.

```json
{
  "env": {
    "CLAUDE_CODE_ENABLE_TELEMETRY": "1",
    "OTEL_LOGS_EXPORTER": "otlp",
    "OTEL_METRICS_EXPORTER": "otlp",
    "OTEL_EXPORTER_OTLP_PROTOCOL": "http/protobuf",
    "OTEL_EXPORTER_OTLP_ENDPOINT": "https://<your OTLP endpoint>",
    "OTEL_LOG_TOOL_DETAILS": "1",
    "OTEL_LOG_USER_PROMPTS": "0",
    "OTEL_LOG_ASSISTANT_RESPONSES": "0",
    "CLAUDE_CODE_ENHANCED_TELEMETRY_BETA": "1",
    "OTEL_TRACES_EXPORTER": "otlp",
    "OTEL_RESOURCE_ATTRIBUTES": "service.namespace=dev-tooling"
  }
}
```

What each does for this skill:
- `CLAUDE_CODE_ENABLE_TELEMETRY`, `OTEL_LOGS_EXPORTER`: the events every measurement uses (G1).
- `OTEL_LOG_TOOL_DETAILS=1`: `tool_input` on tool events (Bash commands, file paths, URLs,
  agent names; no file contents). Needed for M2, M7 and per-agent detail (G2). Leave it off
  if commands or paths are sensitive, and accept those gaps.
- `OTEL_LOG_USER_PROMPTS=0`, `OTEL_LOG_ASSISTANT_RESPONSES=0`: keep content redacted (G7).
  This skill never needs content.
- `CLAUDE_CODE_ENHANCED_TELEMETRY_BETA=1` + `OTEL_TRACES_EXPORTER=otlp`: spans, and a
  `TRACEPARENT` in the Bash tool's environment, so tools Claude runs can join the trace (G3).
- `OTEL_METRICS_EXPORTER=otlp`: `claude_code.*` metrics (G4). Export interval:
  `OTEL_METRIC_EXPORT_INTERVAL` (default 60000 ms); events: `OTEL_LOGS_EXPORT_INTERVAL`
  (default 5000 ms).
- `OTEL_RESOURCE_ATTRIBUTES`: tags on everything, e.g. a team, or a user tag when people
  authenticate with API keys and `user.email` is missing (G5). No spaces.

## Auth headers without putting keys in settings

Use the `otelHeadersHelper` setting: a script that prints a JSON object of headers, read from
the OS keychain or a 0600 file. Claude Code runs it at startup and periodically.

```json
{ "otelHeadersHelper": "~/.claude/otlp-headers.sh" }
```

```bash
#!/bin/sh
# ~/.claude/otlp-headers.sh (chmod 700). Store the key yourself, outside Claude Code:
#   security add-generic-password -U -a "$USER" -s claude-otlp-api-key -w
key=$(security find-generic-password -s claude-otlp-api-key -w 2>/dev/null || cat ~/.claude/otlp-api-key 2>/dev/null)
printf '{"x-bronto-api-key":"%s"}\n' "$key"
```

Never paste the key into the conversation or settings files.

## Bronto

- Endpoint: `https://ingestion.eu.bronto.io` or `https://ingestion.us.bronto.io`,
  `http/protobuf`, header `x-bronto-api-key`.
- Data lands in collection = `service.namespace`, dataset = `service.name` (default
  `claude-code`). With `service.namespace=dev-tooling` that's `dev-tooling/claude-code`.
- Read it back with the Bronto MCP server (`references/bronto.md`).

## Other backends

Any OTLP endpoint works: a local OpenTelemetry Collector or Grafana Alloy on
`http://127.0.0.1:4318` forwarding to your backend (keeps credentials out of Claude Code),
Honeycomb (`https://api.honeycomb.io`, header `x-honeycomb-team`), Grafana Cloud's OTLP
gateway, Datadog, Elastic, ClickHouse via the Collector. Query shapes:
`references/other-backends.md`.

## Tools Claude runs (G3)

With traces on, the Bash tool gets `TRACEPARENT`. Wrap builds, tests and deploys with
`otel-cli` so they appear as child spans:

```bash
otel-cli exec --service my-build --name "run tests" -- npm test
```

`otel-cli` reads `OTEL_EXPORTER_OTLP_ENDPOINT` from the environment; point it at a local
collector so no key reaches the agent's shell. A resource attribute such as
`launched_by=claude-code` makes these spans easy to find.

Restart Claude Code after changing settings; check events arrive within a minute.
