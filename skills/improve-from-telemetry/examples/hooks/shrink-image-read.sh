#!/usr/bin/env bash
# PreToolUse hook for Read: hand Claude a downscaled copy of large images (R2).
# Register in settings.json:
#   "PreToolUse": [{"matcher": "Read", "hooks": [{"type": "command", "command": "~/.claude/hooks/shrink-image-read.sh"}]}]
# Only images inside the project or Claude's scratchpad (/tmp/claude-<uid>/...) are touched.
# IMAGE_MAX_EDGE (default 1280; 0 = off). Files named *.fullres.* are left alone.
# The cache path contains "shrunk-images": the improve-from-telemetry skill counts
# downscaled reads by that string. Fails open: any problem means the original is read.
set -u
MAX_EDGE=${IMAGE_MAX_EDGE:-1280}
case "$MAX_EDGE" in '' | *[!0-9]*) MAX_EDGE=1280 ;; esac
[ "$MAX_EDGE" -gt 0 ] || exit 0
command -v jq >/dev/null 2>&1 || exit 0
CACHE_DIR=${IMAGE_CACHE_DIR:-$HOME/.claude/cache/shrunk-images}

input=$(cat)
file=$(printf '%s' "$input" | jq -r '.tool_input.file_path // empty' 2>/dev/null)
{ [ -n "$file" ] && [ -f "$file" ]; } || exit 0
ext=$(printf '%s' "${file##*.}" | tr '[:upper:]' '[:lower:]')
case "$ext" in png | jpg | jpeg | webp | gif | heic | tif | tiff) ;; *) exit 0 ;; esac
case "$file" in *.fullres.*) exit 0 ;; esac

uid=$(id -u)
proj=${CLAUDE_PROJECT_DIR:-$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null)}
in_scope=0
[ -n "$proj" ] && case "$file" in "$proj"/*) in_scope=1 ;; esac
case "$file" in /private/tmp/claude-"$uid"/* | /tmp/claude-"$uid"/*) in_scope=1 ;; esac
[ "$in_scope" = 1 ] || exit 0

if command -v sips >/dev/null 2>&1; then tool=sips
elif command -v magick >/dev/null 2>&1; then tool=magick
elif command -v identify >/dev/null 2>&1 && command -v convert >/dev/null 2>&1; then tool=im6
else exit 0
fi
case "$tool" in
  sips) w=$(sips -g pixelWidth "$file" 2>/dev/null | awk '/pixelWidth/{print $2}')
        h=$(sips -g pixelHeight "$file" 2>/dev/null | awk '/pixelHeight/{print $2}') ;;
  magick) read -r w h < <(magick identify -format '%w %h\n' "${file}[0]" 2>/dev/null | head -n 1) ;;
  im6) read -r w h < <(identify -format '%w %h\n' "${file}[0]" 2>/dev/null | head -n 1) ;;
esac
case "${w:-}${h:-}" in '' | *[!0-9]*) exit 0 ;; esac
[ "$w" -le "$MAX_EDGE" ] && [ "$h" -le "$MAX_EDGE" ] && exit 0

mkdir -p "$CACHE_DIR" 2>/dev/null || exit 0
stamp=$(stat -c '%Y-%s' "$file" 2>/dev/null || stat -f '%m-%z' "$file" 2>/dev/null)  # GNU, else BSD
key=$(printf '%s|%s|%s' "$file" "$stamp" "$MAX_EDGE" | cksum | cut -d' ' -f1)
out_ext=$ext; case "$ext" in heic | tif | tiff | webp | gif) out_ext=png ;; esac
out="$CACHE_DIR/$key.$out_ext"
if [ ! -s "$out" ]; then
  tmp="$out.tmp.$$.$out_ext"
  case "$tool" in
    sips) fmt=png; case "$out_ext" in jpg | jpeg) fmt=jpeg ;; esac
          sips -s format "$fmt" -Z "$MAX_EDGE" "$file" --out "$tmp" >/dev/null 2>&1 ;;
    magick) magick "${file}[0]" -auto-orient -resize "${MAX_EDGE}x${MAX_EDGE}>" "$tmp" >/dev/null 2>&1 ;;
    im6) convert "${file}[0]" -auto-orient -resize "${MAX_EDGE}x${MAX_EDGE}>" "$tmp" >/dev/null 2>&1 ;;
  esac
  if [ -s "$tmp" ]; then mv -f "$tmp" "$out"; else rm -f "$tmp"; exit 0; fi
  find "$CACHE_DIR" -type f -mtime +7 -delete 2>/dev/null || true
fi

printf '%s' "$input" | jq -c --arg out "$out" --arg orig "$file" --arg dims "${w}x${h}" --arg max "$MAX_EDGE" '{
  hookSpecificOutput: {
    hookEventName: "PreToolUse",
    permissionDecision: "allow",
    permissionDecisionReason: ("Image downscaled from " + $dims + " to max " + $max + " px; original: " + $orig + " (name it *.fullres.* for full resolution)"),
    updatedInput: (.tool_input + {file_path: $out})
  }
}'
