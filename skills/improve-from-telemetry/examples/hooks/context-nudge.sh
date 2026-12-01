#!/usr/bin/env bash
# UserPromptSubmit hook: once the main thread's context passes a threshold, add a one-line
# reminder to delegate legwork and compact at the next break (R3). Silent below it.
# Register in settings.json:
#   "UserPromptSubmit": [{"hooks": [{"type": "command", "command": "~/.claude/hooks/context-nudge.sh"}]}]
# CONTEXT_NUDGE_THRESHOLD (tokens, default 150000; 0 = off). Fails open.
set -u
T=${CONTEXT_NUDGE_THRESHOLD:-150000}
case "$T" in '' | *[!0-9]*) T=150000 ;; esac
[ "$T" -gt 0 ] || exit 0
command -v jq >/dev/null 2>&1 || exit 0
tp=$(jq -r '.transcript_path // empty' 2>/dev/null)
{ [ -n "$tp" ] && [ -r "$tp" ]; } || exit 0
# Context of the latest main-thread request = input + cache read + cache creation tokens.
used=$(tail -n 300 "$tp" | jq -Rn '[inputs | fromjson? |
    select(.type == "assistant" and (.isSidechain | not) and .message.usage)]
  | (last // {}) | (.message.usage // {})
  | (.input_tokens // 0) + (.cache_read_input_tokens // 0) + (.cache_creation_input_tokens // 0)' 2>/dev/null)
case "${used:-}" in '' | *[!0-9]*) exit 0 ;; esac
[ "$used" -ge "$T" ] || exit 0
jq -nc --arg k "$((used / 1000))" '{hookSpecificOutput: {hookEventName: "UserPromptSubmit",
  additionalContext: ("The main thread is at ~" + $k + "k tokens of context. The user prefers that multi-file reading, web research, builds and tests go to subagents from here, and that a /compact is suggested at the next natural break.")}}'
