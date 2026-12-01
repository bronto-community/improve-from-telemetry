#!/usr/bin/env bash
# Checks the skill's files and pipe-tests the scripts and example hooks with synthetic input.
# Never touches the real ~/.claude: HOME points into a temp dir.
#   tests/run-tests.sh [workdir]
# The workdir sits under /tmp/claude-<uid>/ (Claude's scratchpad area) so the image hook
# treats test images as in scope.
set -u
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
S="$repo/skills/improve-from-telemetry"
uid=$(id -u)
base=/tmp/claude-$uid; [ -d /private/tmp ] && base=/private/tmp/claude-$uid
W=${1:-$base/improve-from-telemetry-tests}
rm -rf "$W"; mkdir -p "$W/home/.claude" "$W/proj"
export HOME="$W/home"
unset CLAUDE_PROJECT_DIR IMAGE_MAX_EDGE CONTEXT_NUDGE_THRESHOLD 2>/dev/null || true

pass=0 fail=0
ok() { pass=$((pass + 1)); printf 'PASS %s\n' "$1"; }
ko() { fail=$((fail + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2:-}"; }
check() { if eval "$2"; then ok "$1"; else ko "$1" "${3:-}"; fi; }
command -v jq >/dev/null 2>&1 || { echo "jq is required"; exit 1; }

# ---------- skill files ----------
fm=$(sed -n '2,/^---$/p' "$S/SKILL.md")
check "SKILL.md: name matches directory" 'printf "%s" "$fm" | grep -qx "name: improve-from-telemetry"'
check "SKILL.md: description mentions Bronto" 'printf "%s" "$fm" | grep -q "^description: .*Bronto"'
missing=""
for f in $(grep -oE '(references|scripts|examples)/[A-Za-z0-9_./-]+\.(md|sh)' "$S/SKILL.md" "$S"/references/*.md | cut -d: -f2 | sort -u); do
  [ -e "$S/$f" ] || missing="$missing $f"
done
check "every referenced file exists" '[ -z "$missing" ]' "missing:$missing"
# Demo-safe: cost fields may only appear in prohibitions, never in a query.
bad=$(grep -rn 'cost_usd\|cost\.usage' "$S" | grep -viE "never|don't|do not|not query|no sum" || true)
check "demo-safe: cost fields only appear in prohibitions" '[ -z "$bad" ]' "$bad"
check "demo-safe: no select * on api_request" '! grep -rnE "\"select\": *\[\"\*\"\]" "$S"'
check "no dependency on other plugins" '! grep -rniE "tuneup" "$repo/skills" "$repo/README.md" "$repo/.claude-plugin"'
for a in "$S"/examples/agents/*.md; do
  check "agent $(basename "$a"): name, description, model" 'grep -q "^name: " "$a" && grep -q "^description: " "$a" && grep -q "^model: " "$a"'
done

# ---------- local-transcripts.sh ----------
mkdir -p "$W/projects/p"
cat >"$W/projects/p/s.jsonl" <<'EOF'
{"type":"assistant","isSidechain":false,"message":{"id":"m1","usage":{"input_tokens":10,"cache_read_input_tokens":100000,"cache_creation_input_tokens":500},"content":[{"type":"tool_use","name":"Agent"}]}}
{"type":"assistant","isSidechain":false,"message":{"id":"m2","usage":{"input_tokens":10,"cache_read_input_tokens":200000,"cache_creation_input_tokens":500},"content":[]}}
EOF
lt=$(bash "$S/scripts/local-transcripts.sh" 30 "$W/projects" 2>&1)
check "local-transcripts: counts requests and agent calls" 'printf "%s" "$lt" | jq -e ".main_thread_requests == 2 and .agent_calls == 1 and .context_p50 > 100000" >/dev/null' "$lt"

# ---------- shrink-image-read.sh ----------
H="$S/examples/hooks/shrink-image-read.sh"
img="$W/proj/big.png"; small="$W/proj/small.png"; full="$W/proj/big.fullres.png"
python3 -I - "$img" 3000 2000 "$small" 800 600 <<'PY'
import sys, zlib, struct
def png(path, w, h):
    row = b"\x00" + b"".join(bytes((x * 255 // w, 128, 200)) for x in range(w))
    def chunk(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    open(path, "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(row * h, 6)) + chunk(b"IEND", b""))
a = sys.argv[1:]
png(a[0], int(a[1]), int(a[2])); png(a[3], int(a[4]), int(a[5]))
PY
cp "$img" "$full"
read_input() { jq -nc --arg f "$1" --arg cwd "$W/proj" '{tool_name:"Read",tool_input:{file_path:$f},cwd:$cwd}'; }
if command -v sips >/dev/null 2>&1 || command -v magick >/dev/null 2>&1 || command -v convert >/dev/null 2>&1; then
  out=$(read_input "$img" | bash "$H")
  check "image hook: large image rewritten to a shrunk-images copy" 'printf "%s" "$out" | jq -e ".hookSpecificOutput.updatedInput.file_path | test(\"shrunk-images\")" >/dev/null' "$out"
  newf=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.updatedInput.file_path // empty')
  check "image hook: copy exists" '[ -s "$newf" ]' "$newf"
else
  ok "image hook: skipped (no sips or ImageMagick)"
fi
check "image hook: small image untouched" '[ -z "$(read_input "$small" | bash "$H")" ]'
check "image hook: *.fullres.* untouched" '[ -z "$(read_input "$full" | bash "$H")" ]'
check "image hook: IMAGE_MAX_EDGE=0 turns it off" '[ -z "$(read_input "$img" | IMAGE_MAX_EDGE=0 bash "$H")" ]'
check "image hook: non-image untouched" '[ -z "$(read_input "$S/SKILL.md" | bash "$H")" ]'

# ---------- context-nudge.sh ----------
N="$S/examples/hooks/context-nudge.sh"
tp="$W/projects/p/s.jsonl"
nin=$(jq -nc --arg tp "$tp" '{hook_event_name:"UserPromptSubmit",transcript_path:$tp,prompt:"hi"}')
nout=$(printf '%s' "$nin" | bash "$N")
check "nudge: fires above the threshold" 'printf "%s" "$nout" | jq -e ".hookSpecificOutput.additionalContext | test(\"200k\")" >/dev/null' "$nout"
check "nudge: silent below the threshold" '[ -z "$(printf "%s" "$nin" | CONTEXT_NUDGE_THRESHOLD=500000 bash "$N")" ]'
check "nudge: silent without a transcript" '[ -z "$(echo "{}" | bash "$N")" ]'

echo "---"
echo "passed: $pass  failed: $fail  (workdir: $W)"
[ "$fail" = 0 ]
