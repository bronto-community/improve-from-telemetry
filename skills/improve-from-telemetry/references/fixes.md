# Fixes, by recommendation ID

The exact change behind each catalogue row in SKILL.md. Copy the relevant part into the
recommendation's "Exact change", adapted to what the person already has. Files in
`examples/` are referred to by path; tell the person to copy them, don't install them
without asking.

Docs: settings and permissions <https://code.claude.com/docs/en/settings>, hooks
<https://code.claude.com/docs/en/hooks>, subagents <https://code.claude.com/docs/en/sub-agents>,
memory and CLAUDE.md <https://code.claude.com/docs/en/memory>, MCP
<https://code.claude.com/docs/en/mcp>, status line <https://code.claude.com/docs/en/statusline>,
telemetry <https://code.claude.com/docs/en/monitoring-usage>.

## R1. Blocking hooks

Find the hook in `~/.claude/settings.json` (or `.claude/settings.json`, or a plugin's
`hooks.json`). If it only has side effects (status light, notification, logging, metrics),
add `"async": true` to that hook entry:

```json
"Stop": [{ "hooks": [{ "type": "command", "command": "~/bin/status-light", "async": true }] }]
```

Keep synchronous any hook that returns a decision, blocks, adds context or rewrites input;
make those fast instead (no network calls, cache results, exit early when not relevant).
`/hooks` in Claude Code lists what's configured.

## R2. Large image reads

Copy `examples/hooks/shrink-image-read.sh` to e.g. `~/.claude/hooks/`, make it executable,
and register it:

```json
"PreToolUse": [{ "matcher": "Read", "hooks": [{ "type": "command", "command": "~/.claude/hooks/shrink-image-read.sh" }] }]
```

It hands Claude a cached copy at most 1280 px on the long edge (`IMAGE_MAX_EDGE` to change;
`*.fullres.*` files are left alone) through `updatedInput`, for images in the project or
Claude's scratchpad. Synchronous on purpose: it rewrites the input. Needs `jq` and `sips`
(macOS) or ImageMagick. The cache path contains `shrunk-images`, which M2 uses to count
downscaled reads.

If the large reads are frames or contact sheets Claude generates itself, also add a CLAUDE.md
line: "When extracting video frames or making contact sheets to look at, write JPEG at most
1280 px on the long edge."

## R3. Main-thread context

- Habits: `/compact` at natural breaks between phases (with a hint of what to keep), `/clear`
  between unrelated tasks, a new session per phase of a long project.
- Delegation (R4) is the structural fix.
- A nudge: `examples/hooks/context-nudge.sh` as a `UserPromptSubmit` hook. Above a threshold
  (default 150k tokens) it adds a one-line reminder to delegate and compact at a break;
  below, it prints nothing.
- A status line that shows context used (`/statusline`, or a `statusLine` command in
  settings that prints `context_window` from its JSON input).

## R4. Delegation

Copy `examples/agents/*.md` to `~/.claude/agents/` (read-only scout on Haiku; researcher and
builder on Sonnet at medium effort). Add a rule to `~/.claude/CLAUDE.md`:

```markdown
## Delegating to subagents
- Keep the main thread for talking with me, decisions and synthesis; hand legwork to subagents.
- Reading or searching across more than ~3 files → `scout`. Web research with several
  searches or fetches → `researcher`. Builds, tests, renders, log digging → `builder`.
  Independent parts of a plan → several agents in parallel.
- Do it yourself when it's a handful of tool calls or you need the details to decide.
- Brief each agent with the goal, what's ruled out, paths, and the shape of the answer.
```

## R5. Subagent model and effort

- Pin `model` and `effort` in every custom agent's frontmatter (see `examples/agents/`).
- Add to the CLAUDE.md rule: "Legwork goes to the agents above. Judgment work (design, subtle
  debugging, review) goes to a general-purpose agent on the top model at high effort. A
  subagent never inherits `xhigh` or `max` just because the session runs at it."
- If most subagent requests come from `general-purpose`, the agents above are not being
  picked: make their `description` say "Use proactively for …" and name them in CLAUDE.md.
- Blunt option: `CLAUDE_CODE_SUBAGENT_MODEL=sonnet` in settings `env` sets the default
  subagent model (an agent's own `model` and a per-call model still win).

## R6. Compactions

Same as R3: compact by hand at a break, before the automatic one hits mid-task; delegate
earlier. A context-aware status line makes the moment visible.

## R7. WebFetch failures

Add deny rules for domains that always fail, so Claude goes to another source at once:

```json
"permissions": { "deny": ["WebFetch(domain:example.com)", "WebFetch(domain:www.example.com)"] }
```

For a high overall failure rate, tell the research agent (or CLAUDE.md): "If a page fails
once (403, bot wall, timeout), use another source; don't retry it."

## R8. API errors

- 429 / 529 (rate limit, overloaded): fewer parallel agents (CLAUDE.md: "at most ~4
  background agents at once"); retry later rather than in a loop.
- 400 "prompt is too long" or image errors: R2 and R3.
- Auth errors (expired token): `/login`; for API keys, check the key helper.
- A single burst (e.g. a few 403s from a network block within minutes) is noise: note it.

## R9. MCP connection failures

Run `claude mcp list` (or `/mcp` in a session) to see which servers fail. Remove servers you no
longer use (`claude mcp remove <name>`), re-authenticate remote ones, and move servers only
one project needs from user scope to that project's `.mcp.json`.

## R10. Tool failures and permission prompts

- A command that keeps failing (wrong flag, missing tool, wrong path): add the right usage to
  the project's CLAUDE.md, or fix the tool.
- Many answered prompts for safe commands: add allow rules, e.g.
  `"permissions": { "allow": ["Bash(git status:*)", "Bash(npm test:*)"] }`. Keep anything
  that writes, deletes, pushes or deploys behind a prompt.

## G1–G8. Telemetry gaps

See `telemetry-setup.md` for the env vars and a managed-settings snippet.
