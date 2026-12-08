#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
HOOKS="${EGREGORE_AGY_HOOKS_FILE:-$HOME/.gemini/config/hooks.json}"
ID="$(printf '%s' "$ROOT" | git hash-object --stdin | cut -c1-8)"
NAME="egregore-$(basename "$ROOT")-$ID"

for tool in jq node git; do
  command -v "$tool" >/dev/null 2>&1 || { echo "agy setup needs $tool on PATH" >&2; exit 1; }
done

mkdir -p "$ROOT/.agents"
if [ -L "$ROOT/.agents/skills" ]; then
  echo "skills: .agents/skills -> $(readlink "$ROOT/.agents/skills")"
elif [ -e "$ROOT/.agents/skills" ]; then
  echo "skills: .agents/skills exists and is not a link, so it was left alone" >&2
  exit 1
else
  ln -s ../.codex/skills "$ROOT/.agents/skills"
  echo "skills: linked .agents/skills -> ../.codex/skills"
fi

node "$ROOT/bin/agy-render-spec.mjs" --check

ENTRY="$(jq -n \
  --arg start "bash \"$ROOT/bin/agy-session-start.sh\"" \
  --arg guard "node \"$ROOT/bin/agy-tool-guard.mjs\"" '{
    SessionStart: [{ type: "command", command: $start, timeout: 60 }],
    PreToolUse: [{
      matcher: "^(read_file|write_file|edit_file|run_command|run_workflow)$",
      hooks: [{ type: "command", command: $guard, timeout: 45 }]
    }]
  }')"

mkdir -p "$(dirname "$HOOKS")"
CURRENT='{}'
if [ -s "$HOOKS" ]; then
  CURRENT="$(jq -e 'if type == "object" then . else error("not an object") end' "$HOOKS")" || {
    echo "hooks: $HOOKS is not a JSON object, so it was left alone" >&2
    exit 1
  }
fi

if jq -e --arg name "$NAME" --argjson entry "$ENTRY" '.[$name] == $entry' <<< "$CURRENT" >/dev/null; then
  echo "hooks: $NAME already registered in $HOOKS"
  exit 0
fi

TMP="$HOOKS.tmp.$$"
jq --arg name "$NAME" --argjson entry "$ENTRY" '.[$name] = $entry' <<< "$CURRENT" > "$TMP"
mv "$TMP" "$HOOKS"
echo "hooks: registered $NAME in $HOOKS"
