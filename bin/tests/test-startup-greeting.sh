#!/usr/bin/env bash
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMPD=$(mktemp -d -t startup-greeting-test.XXXXXX)
trap 'rm -rf "$TMPD"' EXIT
PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); echo "  ✓ $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1" >&2; }

QDIR="$TMPD/project/memory/knowledge/questions"
mkdir -p "$QDIR"

cat > "$QDIR/01-author.md" <<'EOF'
---
to: "OCTRALEX"
status: "pending"
from: "bob"
topic: "Launch plan"
harvest_id: "harvest-1"
---
EOF

cat > "$QDIR/02-first-name.md" <<'EOF'
---
to: alex
status: pending
from: cem
topic: "Pricing"
harvest_id: harvest-2
---
EOF

cat > "$QDIR/03-people-name with spaces.md" <<'EOF'
---
to: ally
status: pending
from: dana
topic: "Research ✓"
harvest_id: harvest-3
---
EOF

cat > "$QDIR/04-closed.md" <<'EOF'
---
to: alex
status: answered
from: ignored
topic: ignored
---
EOF

cat > "$QDIR/05-other-recipient.md" <<'EOF'
---
to: someone-else
status: pending
from: ignored
topic: ignored
---
EOF

cat > "$QDIR/06-case-sensitive-status.md" <<'EOF'
---
to: alex
status: Pending
from: ignored
topic: ignored
---
EOF

expected='[{"from":"bob","topic":"Launch plan","harvest_id":"harvest-1","file":"memory/knowledge/questions/01-author.md"},{"from":"cem","topic":"Pricing","harvest_id":"harvest-2","file":"memory/knowledge/questions/02-first-name.md"},{"from":"dana","topic":"Research ✓","harvest_id":"harvest-3","file":"memory/knowledge/questions/03-people-name with spaces.md"}]'
actual=$(python3 "$ROOT/bin/lib/pending_questions.py" \
  "$QDIR" "$TMPD/project" octralex "Alex Example" alex ally 2>/dev/null)
if printf '%s\n' "$actual" | jq -e --argjson expected "$expected" '. == $expected' >/dev/null 2>&1; then
  pass "pending questions preserve identity matching, fields, paths, and order"
else
  fail "pending questions collector returned unexpected output: $actual"
fi

mkdir "$TMPD/empty"
actual=$(python3 "$ROOT/bin/lib/pending_questions.py" "$TMPD/empty" "$TMPD/project" octralex "" "" "" 2>/dev/null)
[ "$actual" = "[]" ] && pass "an empty question directory returns an empty list" || fail "empty question directory"

render_function=$(awk '/^render_card\(\) \{$/{copy=1} copy{print} copy && /^\}$/{exit}' "$ROOT/bin/codex-session-start.sh")
eval "$render_function"
banner() { :; }
_render_momentum_board() { :; }
render_pending_line() { :; }
_render_health_footer() { :; }
_notice() { :; }
_notice_flush() { :; }
_notice_pinned_links() { :; }
ORG_NAME=fixture
GITHUB_ORG=fixture
REPO_NAME=egregore
MODE_BADGE=local
DISPLAY_NAME=tester
BRANCH=test
MEMORY_SYNCED=false
STATE_FILE="$TMPD/state.json"
CONFIG="$TMPD/config.json"
SLUG=""
printf '%s\n' '{"autosave_enabled":false}' > "$STATE_FILE"
printf '%s\n' '{"pinned_links":[]}' > "$CONFIG"

for scenario in empty unmerged; do
  autosave_log="$TMPD/$scenario.log"
  : > "$autosave_log"
  [ "$scenario" = unmerged ] && printf '%s\n' 'date|autosave|path|topic|pr|open|1' > "$autosave_log"
  EGREGORE_AUTOSAVE_LOG="$autosave_log" render_card >/dev/null 2>"$TMPD/$scenario.err"
  if grep -q 'integer expected' "$TMPD/$scenario.err"; then
    fail "$scenario autosave log triggers an integer comparison error"
  else
    pass "$scenario autosave log renders without integer errors"
  fi
done

printf '%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
