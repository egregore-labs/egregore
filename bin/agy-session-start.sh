#!/usr/bin/env bash
set -o pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
CARD_SCRIPT="${EGREGORE_AGY_CARD_SCRIPT:-$ROOT/bin/codex-session-start.sh}"
CACHE_DIR="${EGREGORE_AGY_CACHE_DIR:-$HOME/.egregore}"
CACHE="${CACHE_DIR%/}/egregore-agy-card-$(printf '%s' "$ROOT" | git hash-object --stdin | cut -c1-12).txt"

card() {
  bash "$CARD_SCRIPT" --card </dev/null 2>/dev/null | sed $'s/\x1b\\[[0-9;]*[A-Za-z]//g'
}

case "${1:-}" in
  --card|card)
    card
    exit 0
    ;;
  --launch|launch)
    CARD="$(card)"
    [ -n "$CARD" ] || exit 1
    printf '%s\n' "$CARD"
    mkdir -p "$CACHE_DIR" && printf '%s\n' "$CARD" > "$CACHE.tmp.$$" && mv "$CACHE.tmp.$$" "$CACHE"
    exit 0
    ;;
  "") ;;
  *)
    echo "usage: bin/agy-session-start.sh [--card|--launch]" >&2
    exit 2
    ;;
esac

resolve_project() {
  local top common
  top="$(cd "$1" 2>/dev/null && git rev-parse --show-toplevel 2>/dev/null)" || return 1
  top="$(cd "$top" 2>/dev/null && pwd -P)" || return 1
  if [ "$top" = "$ROOT" ]; then
    printf '%s\n' "$top"
    return 0
  fi
  common="$(cd "$1" 2>/dev/null && git rev-parse --git-common-dir 2>/dev/null)" || return 1
  common="$(cd "$1" 2>/dev/null && cd "$common" 2>/dev/null && pwd -P)" || return 1
  if [ "$common" = "$ROOT/.git" ]; then
    printf '%s\n' "$top"
    return 0
  fi
  return 1
}

PAYLOAD="$(cat 2>/dev/null || true)"
DIRS="$(jq -r '[.cwd // empty] + (.workspacePaths // []) | .[] | select(type == "string")' <<< "$PAYLOAD" 2>/dev/null || true)"
[ -n "$DIRS" ] || DIRS="$PWD"

PROJECT_DIR=""
while IFS= read -r dir; do
  if [ -n "$dir" ] && PROJECT_DIR="$(resolve_project "$dir")"; then
    break
  fi
  PROJECT_DIR=""
done <<< "$DIRS"
[ -n "$PROJECT_DIR" ] || exit 0

SHOWN=false
if [ -f "$CACHE" ] && [ -n "$(find "$CACHE" -mmin -10 2>/dev/null)" ]; then
  CARD="$(cat "$CACHE")"
  SHOWN=true
else
  CARD="$(card)"
fi
rm -f "$CACHE"
if [ -f "$ROOT/bin/boundary-guard.cjs" ] && command -v node >/dev/null 2>&1; then
  node "$ROOT/bin/boundary-guard.cjs" write-cache "$PROJECT_DIR" >/dev/null 2>&1 || true
fi
[ -n "$CARD" ] || exit 0

ORG="$(jq -r '.org_name // .slug // "Egregore"' "$ROOT/egregore.json" 2>/dev/null || echo Egregore)"
MEMBER="$(jq -r '.display_name // .github_username // .name // empty' "$ROOT/.egregore-state.json" 2>/dev/null || true)"
BRANCH="$(git -C "$PROJECT_DIR" rev-parse --abbrev-ref HEAD 2>/dev/null || echo unknown)"

jq -n --arg card "$CARD" --arg org "$ORG" --arg member "${MEMBER:-unknown}" --arg branch "$BRANCH" --argjson shown "$SHOWN" '
  ("You are running inside Egregore for " + $org + " as " + $member + " on branch " + $branch + ". GEMINI.md is your Egregore contract. The startup card below came from the shared identity, git sync and context pipeline, so do not rerun or narrate startup checks.\n\n"
   + (if $shown
      then "The egregore launcher already showed this card to the user. Do not show it again. Treat the first message as the answer to \"What are you working on?\"."
      else "On your first reply, show this card exactly as given inside a code block and keep the ASCII art. Then ask \"What are you working on?\" unless the user already said."
      end)
   + "\n\n" + $card) as $message
  | {injectSteps: [{systemMessage: {systemMessage: $message}}]}'
