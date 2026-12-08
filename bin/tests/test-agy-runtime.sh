#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd -P)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
PASS=0

pass() {
  PASS=$((PASS + 1))
  echo "ok $1"
}

fail() {
  echo "FAIL $1" >&2
  exit 1
}

node "$ROOT/bin/agy-render-spec.mjs" --check >/dev/null || fail "GEMINI.md is current"
pass "GEMINI.md is current"

size="$(wc -c < "$ROOT/GEMINI.md" | tr -d ' ')"
[ "$size" -le 24000 ] || fail "GEMINI.md fits the agy rule-file limit ($size bytes)"
pass "GEMINI.md fits the agy rule-file limit"

spec="$(cat "$ROOT/GEMINI.md")"
prose="$(awk '/^[[:space:]]*```/ { fenced = !fenced; next } !fenced' "$ROOT/GEMINI.md" | sed 's/`[^`]*`/CODE/g')"
for needle in "bin/agy-session-start.sh" "bin/agy-tool-guard.mjs" "bin/agy-install.sh"; do
  grep -qF "$needle" <<< "$spec" || fail "GEMINI.md names $needle"
done
if grep -qF '$save' <<< "$spec" || grep -qF "EnterWorktree" <<< "$spec"; then
  fail "GEMINI.md carries no Codex skill tokens or Claude-only tools"
fi
if grep -qF "$(printf '\342\200\224')" <<< "$prose" || grep -qF ';' <<< "$prose"; then
  fail "GEMINI.md prose carries no em dashes or semicolons"
fi
textblocks="$(awk '/^[[:space:]]*```text/ { inside = 1; next } /^[[:space:]]*```/ { inside = 0; next } inside' "$ROOT/GEMINI.md")"
if grep -qF ';' <<< "$textblocks"; then fail "GEMINI.md text blocks carry no semicolons"; fi
if grep -qE ' , |,  ' <<< "$prose" || grep -qF "has no built-in" <<< "$spec"; then
  fail "GEMINI.md has no broken punctuation or false capability claims"
fi
if grep -qF "runtime exposes it" "$ROOT/AGENTS.md" && ! grep -qF "runtime exposes it" <<< "$spec"; then
  fail "GEMINI.md keeps the conditional delegation rule"
fi
pass "GEMINI.md is adapted for agy"

head -c 24000 "$ROOT/AGENTS.md" > "$TMP/agents-head"
grep -q "Antigravity" "$TMP/agents-head" || fail "AGENTS.md routes agy to GEMINI.md within its first 24000 bytes"
grep -q "Antigravity" "$ROOT/bin/codex-render-spec.mjs" || fail "the Codex renderer keeps the Antigravity note"
pass "AGENTS.md routes agy to GEMINI.md"

cat > "$TMP/card.sh" <<'EOF'
printf '\033[1mEGREGORE TEST CARD\033[0m\nWhat are you working on?\n'
EOF
export EGREGORE_AGY_CARD_SCRIPT="$TMP/card.sh"
export EGREGORE_AGY_CACHE_DIR="$TMP/cache"

out="$(jq -n --arg dir "$TMP" '{cwd: $dir, workspacePaths: [$dir]}' | bash "$ROOT/bin/agy-session-start.sh")"
[ -z "$out" ] || fail "the session hook is silent outside this checkout"
pass "the session hook is silent outside this checkout"

hook_input="$(jq -n --arg dir "$ROOT" '{cwd: $dir, workspacePaths: [$dir], hookEventName: "SessionStart"}')"
message="$(bash "$ROOT/bin/agy-session-start.sh" <<< "$hook_input" | jq -r '.injectSteps[0].systemMessage.systemMessage')"
grep -qF "EGREGORE TEST CARD" <<< "$message" || fail "the session hook injects the card"
grep -qF "On your first reply, show this card" <<< "$message" || fail "a direct agy start asks the model to show the card"
if grep -q $'\033' <<< "$message"; then fail "the injected card carries no terminal escapes"; fi
pass "a direct agy start injects the card for the model to show"

launch="$(bash "$ROOT/bin/agy-session-start.sh" --launch)"
grep -qF "EGREGORE TEST CARD" <<< "$launch" || fail "launch mode prints the card"
message="$(bash "$ROOT/bin/agy-session-start.sh" <<< "$hook_input" | jq -r '.injectSteps[0].systemMessage.systemMessage')"
grep -qF "already showed this card" <<< "$message" || fail "after a launcher start the model does not repeat the card"
message="$(bash "$ROOT/bin/agy-session-start.sh" <<< "$hook_input" | jq -r '.injectSteps[0].systemMessage.systemMessage')"
grep -qF "On your first reply, show this card" <<< "$message" || fail "the launcher hand-off is used once"
pass "a launcher start hands its card to the session once"
unset EGREGORE_AGY_CARD_SCRIPT

FAKE="$TMP/fake"
mkdir -p "$FAKE/bin" "$FAKE/.claude/hooks" "$FAKE/work"
cp "$ROOT/bin/agy-tool-guard.mjs" "$FAKE/bin/"
cat > "$FAKE/.claude/hooks/boundary-check.sh" <<'EOF'
input="$(cat)"
printf '%s\n' "$input" >> "$CLAUDE_PROJECT_DIR/boundary.log"
if jq -e '(.tool_input.file_path // "" | contains("/blocked/")) or (.tool_input.command // "" | contains("blocked"))' <<< "$input" >/dev/null; then
  echo "Boundary test block" >&2
  exit 2
fi
exit 0
EOF
cat > "$FAKE/.claude/hooks/branch-guard.sh" <<'EOF'
cat >> "$CLAUDE_PROJECT_DIR/branch.log"
exit 0
EOF
FAKE_REAL="$(cd "$FAKE" && pwd -P)"
git -C "$FAKE" init -q
git -C "$FAKE" add .
git -C "$FAKE" -c user.name=test -c user.email=test@example.invalid commit -qm fixture
git -C "$FAKE" worktree add -q -b topic "$FAKE/.claude/worktrees/topic"
WORKTREE="$FAKE_REAL/.claude/worktrees/topic"

guard() {
  jq -n --arg cwd "$1" --arg name "$2" --argjson args "$3" \
    '{cwd: $cwd, workspacePaths: [$cwd], conversationId: "c1", hookEventName: "PreToolUse", toolCall: {id: "t1", name: $name, args: $args}}' \
    | node "$FAKE/bin/agy-tool-guard.mjs"
}

decision="$(guard "$FAKE_REAL" read_file "{\"Path\": \"$FAKE_REAL/notes.md\"}" | jq -r .decision)"
[ "$decision" = allow ] || fail "an allowed read is allowed"
jq -e --arg p "$FAKE_REAL/notes.md" 'select(.tool_name == "Read" and .tool_input.file_path == $p and .hook_event_name == "PreToolUse")' "$FAKE/boundary.log" >/dev/null \
  || fail "read_file reaches the guards as Read"
jq -e 'select(.tool_name == "Read")' "$FAKE/branch.log" >/dev/null || fail "read_file reaches the branch guard"
pass "read_file is checked as Read by both guards"

guard "$FAKE_REAL/work" write_file '{"Path": "draft.txt", "Content": "x"}' >/dev/null
jq -e --arg p "$FAKE_REAL/work/draft.txt" 'select(.tool_name == "Write" and .tool_input.file_path == $p)' "$FAKE/boundary.log" >/dev/null \
  || fail "write_file resolves relative paths against the agent directory"
guard "$FAKE_REAL" edit_file "{\"Path\": \"$FAKE_REAL/a.md\", \"Target\": \"old\", \"Replacement\": \"new\"}" >/dev/null
jq -e 'select(.tool_name == "Edit" and .tool_input.old_string == "old" and .tool_input.new_string == "new")' "$FAKE/boundary.log" >/dev/null \
  || fail "edit_file reaches the guards as Edit"
pass "write_file and edit_file are checked as Write and Edit"

result="$(guard "$FAKE_REAL" run_command '{"CommandLine": "cat blocked.txt"}')"
[ "$(jq -r .decision <<< "$result")" = deny ] || fail "a blocked command is denied"
[ "$(jq -r .reason <<< "$result")" = "Boundary test block" ] || fail "a denial carries the guard's reason"
jq -e 'select(.tool_name == "Bash" and .tool_input.command == "cat blocked.txt")' "$FAKE/boundary.log" >/dev/null \
  || fail "run_command reaches the guards as Bash"
pass "a guard block becomes an agy deny with its reason"

before="$(wc -l < "$FAKE/boundary.log")"
[ "$(guard "$FAKE_REAL" search_web '{"query": "x"}' | jq -r .decision)" = allow ] || fail "unguarded tools are allowed"
[ "$(guard "$TMP" read_file "{\"Path\": \"$FAKE_REAL/blocked/x\"}" | jq -r .decision)" = allow ] || fail "other workspaces are left to their own hooks"
[ "$(wc -l < "$FAKE/boundary.log")" = "$before" ] || fail "unguarded calls do not run the guards"
pass "tools and workspaces outside the adapter's scope pass through"

result="$(HOME="$TMP/home" guard "$FAKE_REAL" read_file '{"Path": "~/blocked/secret.txt"}')"
[ "$(jq -r .decision <<< "$result")" = deny ] || fail "a home path is checked where it points"
jq -e --arg p "$TMP/home/blocked/secret.txt" 'select(.tool_input.file_path == $p)' "$FAKE/boundary.log" >/dev/null \
  || fail "tilde paths expand to the home directory"
pass "tilde paths resolve to the home directory"

[ "$(guard "$FAKE_REAL" run_workflow '{"ScriptPath": "/tmp/blocked/flow.py"}' | jq -r .decision)" = deny ] || fail "run_workflow checks its script path"
[ "$(guard "$FAKE_REAL" run_workflow '{"Script": "open(\"blocked\")"}' | jq -r .decision)" = deny ] || fail "run_workflow checks its inline script"
[ "$(guard "$FAKE_REAL" run_workflow '{"Cwd": "/tmp/blocked/dir"}' | jq -r .decision)" = deny ] || fail "run_workflow checks its directory"
[ "$(guard "$FAKE_REAL" run_workflow '{"Script": "print(1)"}' | jq -r .decision)" = allow ] || fail "a harmless workflow is allowed"
pass "run_workflow is checked by the guards"

[ "$(guard "$WORKTREE" write_file '{"Path": "draft.txt", "Content": "x"}' | jq -r .decision)" = allow ] || fail "a task worktree is recognized"
jq -e --arg p "$WORKTREE/draft.txt" 'select(.tool_name == "Write" and .tool_input.file_path == $p)' "$WORKTREE/boundary.log" >/dev/null \
  || fail "a task worktree is guarded as its own project"
cp "$ROOT/bin/agy-session-start.sh" "$FAKE/bin/"
message="$(jq -n --arg dir "$WORKTREE" '{cwd: $dir, workspacePaths: [$dir]}' \
  | EGREGORE_AGY_CARD_SCRIPT="$TMP/card.sh" bash "$FAKE/bin/agy-session-start.sh" | jq -r '.injectSteps[0].systemMessage.systemMessage')"
grep -qF "on branch topic" <<< "$message" || fail "a session in a task worktree gets its startup context"
pass "task worktrees get startup context and guards"

cp "$FAKE/.claude/hooks/boundary-check.sh" "$TMP/boundary-check.keep"
printf 'cat >/dev/null\nexit 1\n' > "$FAKE/.claude/hooks/boundary-check.sh"
[ "$(guard "$FAKE_REAL" read_file "{\"Path\": \"$FAKE_REAL/notes.md\"}" | jq -r .decision)" = deny ] || fail "a guard error denies"
printf 'cat >/dev/null\nkill -9 $$\n' > "$FAKE/.claude/hooks/boundary-check.sh"
[ "$(guard "$FAKE_REAL" read_file "{\"Path\": \"$FAKE_REAL/notes.md\"}" | jq -r .decision)" = deny ] || fail "a killed guard denies"
printf 'cat >/dev/null\nsleep 5\nexit 0\n' > "$FAKE/.claude/hooks/boundary-check.sh"
[ "$(EGREGORE_AGY_GUARD_TIMEOUT_MS=300 guard "$FAKE_REAL" read_file "{\"Path\": \"$FAKE_REAL/notes.md\"}" | jq -r .decision)" = deny ] || fail "a guard timeout denies"
cp "$TMP/boundary-check.keep" "$FAKE/.claude/hooks/boundary-check.sh"
pass "guard errors, kills and timeouts fail closed"

[ "$(printf 'not json' | node "$FAKE/bin/agy-tool-guard.mjs" | jq -r .decision)" = deny ] || fail "unreadable input is denied"
rm "$FAKE/.claude/hooks/branch-guard.sh"
result="$(guard "$FAKE_REAL" read_file "{\"Path\": \"$FAKE_REAL/notes.md\"}")"
[ "$(jq -r .decision <<< "$result")" = deny ] || fail "a missing guard denies"
pass "unreadable input and missing guards fail closed"

HOOKS="$TMP/hooks.json"
jq -n '{"other-hook": {Stop: [{type: "command", command: "true"}]}}' > "$HOOKS"
EGREGORE_AGY_HOOKS_FILE="$HOOKS" bash "$ROOT/bin/agy-install.sh" >/dev/null
again="$(EGREGORE_AGY_HOOKS_FILE="$HOOKS" bash "$ROOT/bin/agy-install.sh")"
grep -q "already registered" <<< "$again" || fail "the installer is idempotent"
jq -e '."other-hook".Stop[0].command == "true"' "$HOOKS" >/dev/null || fail "the installer keeps other hooks"
jq -e --arg root "$ROOT" '
  to_entries | map(select(.key | startswith("egregore-"))) | length == 1
  and (.[0].value.SessionStart[0].command | contains($root + "/bin/agy-session-start.sh"))
  and (.[0].value.PreToolUse[0].hooks[0].command | contains($root + "/bin/agy-tool-guard.mjs"))
  and (.[0].value.PreToolUse[0].matcher | test("run_command"))
  and ("run_workflow" | test($matcher))' --arg matcher "$(jq -r 'to_entries[] | select(.key | startswith("egregore-")) | .value.PreToolUse[0].matcher' "$HOOKS")" "$HOOKS" >/dev/null \
  || fail "the installer registers both hooks for this checkout"
[ -L "$ROOT/.agents/skills" ] || fail "the installer links .agents/skills"
pass "the installer registers the hooks once and keeps other entries"

echo "agy runtime adapter: $PASS passed"
