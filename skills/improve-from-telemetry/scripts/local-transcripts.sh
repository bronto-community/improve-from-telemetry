#!/usr/bin/env bash
# No-backend fallback: approximate M3 (main-thread context) and M4b (agent calls per 1,000
# main-thread requests) from local session transcripts in ~/.claude/projects.
#   local-transcripts.sh [days=14] [projects dir]
# Only main-thread transcripts are read (subagent transcripts live under */subagents/).
# Transcripts are cleaned up after cleanupPeriodDays (default 30), so windows are short.
# Prints token counts and ratios only.
set -euo pipefail
days=${1:-14}
dir=${2:-$HOME/.claude/projects}
command -v jq >/dev/null 2>&1 || { echo "jq is required" >&2; exit 1; }
find "$dir" -name '*.jsonl' -not -path '*/subagents/*' -mtime "-$days" -print0 2>/dev/null |
  xargs -0 cat 2>/dev/null |
  jq -Rn --arg days "$days" '
    [inputs | fromjson? | select(.type == "assistant" and (.isSidechain | not) and .message.usage)]
    | (group_by(.message.id) | map(.[0])) as $req
    | ($req | map(.message.usage | (.input_tokens // 0) + (.cache_read_input_tokens // 0) + (.cache_creation_input_tokens // 0)) | sort) as $ctx
    | ([.[] | .message.content[]? | select(.type == "tool_use" and (.name == "Agent" or .name == "Task"))] | length) as $agents
    | ($ctx | length) as $n
    | def pct(p): if $n == 0 then null else $ctx[(($n - 1) * p) | floor] end;
    { window_days: ($days | tonumber), main_thread_requests: $n,
      context_p50: pct(0.5), context_p90: pct(0.9), context_p99: pct(0.99),
      agent_calls: $agents,
      agent_calls_per_1k_main_requests: (if $n == 0 then null else ($agents * 1000 / $n | . * 10 | round / 10) end) }'
