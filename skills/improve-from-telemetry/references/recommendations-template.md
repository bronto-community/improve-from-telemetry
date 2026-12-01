# Claude Code recommendations (<YYYY-MM-DD>)

Tokens and percentages only; no spend figures. Identity filtered on, not shown.

## Summary

<3–5 sentences: how Claude Code is used (requests, sessions, main model), the one or two
changes that matter most and why, and what's already in good shape.>

## Recommendations (ranked by impact × effort)

### 1. <Short imperative title> (impact: High, effort: Low, ID: R1)

- **Finding:** <what the data shows, with value, window and sample size, e.g. "Stop hooks
  block 0.25 s per turn (1,066 turns, Nov 7 – Dec 1)">.
- **Recommendation:** <what to do, in one or two sentences>.
- **Exact change:** <settings key / file path / snippet / CLAUDE.md text; link to the docs>.
- **Expected effect:** <which measurement moves, which direction, rough size>.
- **Verify in 1–2 weeks:**
  ```
  <the exact query, with the window to use>
  ```
  Success looks like: <value or range>.

### 2. …

### Also worth a look
- <lower-ranked items, one line each with the key number>

## Already fine
| Area | Value | Threshold |
|---|---|---|
| e.g. WebFetch failures | 0.6% of 712 calls | > 10% |

## Couldn't measure
| Area | Why | What would fix it |
|---|---|---|
| e.g. which hook command is slow | hook events are aggregated per event | read `~/.claude/settings.json` hooks |

## Data
- Backend / dataset: <…>; identity attribute: <name> (value not shown)
- Window: <first day with data> → <last day> (<n> days); gaps: <…>
- Claude Code versions: <…>
- Tool details: <on/off (share of tool_result with tool_input)>; traces: <…>; metrics: <…>;
  content logging: <redacted / on>
- Volume: <api_request>, <tool_result>, <user_prompt>, <subagent runs>

## Measurements
| # | Measurement | Value | n |
|---|---|---|---|
| M1 | Hook wait per tool call / per prompt | | |
| M2 | Large image reads (> 500 KB, not downscaled) | | |
| M3 | Main-thread context P50 / P90 / P99 | | |
| M4a | Main-thread share of cache reads | | |
| M4b | Agent calls per 1,000 main-thread requests | | |
| M5 | Subagent top-model share; `xhigh` share | | |
| M6 | Compactions auto / manual; P50 `pre_tokens` | | |
| M7 | WebFetch failure rate; failing domains | | |
| M8 | API errors per 1,000 requests | | |
| M9 | MCP connection failure rate | | |
| M10 | Tool failure rate; permission prompts per day | | |

## Caveats
- One window; the work done in it shapes the numbers.
- Percentiles of per-request context move with a few long sessions.
- Quality of the work isn't measured: fewer tokens is not better work.
- <version changes, low sample sizes, proxies used (e.g. cache reads for context)>

## Queries
<exact query text per measurement, so a re-measure repeats them unchanged>
