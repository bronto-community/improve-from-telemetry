# improve-from-telemetry

A Claude Code skill that reads your own Claude Code OpenTelemetry data and tells you what to
change. It discovers what's in your observability platform, runs ten measurements (hook wait,
large image reads, main-thread context, delegation, subagent model and effort, compactions,
WebFetch failures, API errors, MCP connections, tool failures and permission prompts), and
writes a **ranked list of recommendations**: each with the evidence, the exact settings, hook,
agent or CLAUDE.md change, the expected effect, and a query to re-run in a week or two to check
it worked. Gaps in your telemetry come out as recommendations too.

- **Bronto** is the preferred backend, read through the Bronto MCP server.
- Other OTLP backends work with the query shapes in `references/other-backends.md`:
  ClickHouse/BigQuery/Postgres SQL, Honeycomb, Grafana Loki, Datadog, Elastic.
- No backend yet: a fallback reads local session transcripts (main-thread context and
  delegation only) and tells you how to turn telemetry on.

It is demo-safe by design: it never queries cost fields, works in tokens and percentages, and
never prints your identity or prompt content.

## Install

As a plugin (from a marketplace):

```
/plugin marketplace add bronto-community/improve-from-telemetry
/plugin install improve-from-telemetry@improve-from-telemetry
```

Then run `/improve-from-telemetry:improve-from-telemetry`, or just ask Claude to "review my
Claude Code telemetry and suggest improvements".

Or copy the skill folder (no plugin needed):

```bash
git clone https://github.com/bronto-community/improve-from-telemetry
cp -R improve-from-telemetry/skills/improve-from-telemetry ~/.claude/skills/
```

Then run `/improve-from-telemetry`.

To try it from a checkout without installing: `claude --plugin-dir ./improve-from-telemetry`.

## Requirements

- Claude Code with telemetry exported to a backend you can query
  (`skills/improve-from-telemetry/references/telemetry-setup.md` has the env vars and a
  managed-settings snippet). `OTEL_LOG_TOOL_DETAILS=1` unlocks the image, WebFetch and
  per-agent measurements; content logging is not needed.
- For Bronto: the Bronto MCP server connected in Claude Code.
- `jq` for the local-transcripts fallback and the example hooks; `sips` (macOS) or
  ImageMagick for the example image hook.

## Usage

```
/improve-from-telemetry                     # last 30 days
/improve-from-telemetry 60                  # last 60 days
/improve-from-telemetry --remeasure ./claude-code-recommendations-2026-12-01.md
```

Output: `claude-code-recommendations-<date>.md` in the current directory, with a summary, the
ranked recommendations, an "already fine" list, a "couldn't measure" list, the measurements
and the exact queries. Re-measure mode compares a previous file's verification queries before
and after your changes.

## What's inside

| Path | What |
|---|---|
| `skills/improve-from-telemetry/SKILL.md` | The process: discover, measure (M1–M10), map to recommendations (R1–R10, G1–G8), output, re-measure |
| `references/bronto.md` | Bronto MCP calls for every step, with syntax quirks found on real data |
| `references/other-backends.md` | SQL, Honeycomb, Loki, Datadog, Elastic, local fallback |
| `references/fixes.md` | The exact change behind each recommendation, with links to the Claude Code docs |
| `references/telemetry-setup.md` | Env vars, headers helper, Bronto endpoints, tracing tools Claude runs |
| `references/recommendations-template.md` | Output format |
| `scripts/local-transcripts.sh` | No-backend fallback |
| `examples/hooks/` | `shrink-image-read.sh` (downscale large image reads), `context-nudge.sh` (delegate/compact reminder above 150k tokens) |
| `examples/agents/` | `scout` (Haiku, read-only), `researcher` and `builder` (Sonnet, medium effort) |

The examples are only suggestions the recommendations point to; nothing is installed into
your config unless you copy it.

## Test

`tests/run-tests.sh` checks the skill files (frontmatter, referenced paths, no cost-field
queries) and pipe-tests the scripts and example hooks with synthetic input in a temp `HOME`.
`claude plugin validate .` checks the plugin and marketplace manifests.

## License

Apache-2.0, see [LICENSE](LICENSE).
