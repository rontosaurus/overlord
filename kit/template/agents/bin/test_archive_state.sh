#!/usr/bin/env bash
# test_archive_state.sh - archive-state accepts a full ISO --now (date = first 10 characters). No model, no network.
# Run as: env -i PATH=/usr/bin:/bin HOME=<scratch> HATCHERY_TEST=1 bash test_archive_state.sh
set -u
[ "${HATCHERY_TEST:-}" = 1 ] || { echo "test_archive_state: set HATCHERY_TEST=1"; exit 2; }
HERE="$(cd "$(dirname "$0")" && pwd)"; AS="$HERE/archive-state"
ROOT="$(mktemp -d "${HOME:-/tmp}/archive-test.XXXXXX")" || exit 2
trap 'rm -rf "$ROOT"' EXIT
pass=0; fail=0
ok() { pass=$((pass+1)); }
bad() { fail=$((fail+1)); echo "FAIL: $1"; }
eq() { [ "$2" = "$3" ] && ok || bad "$1: got [$2] want [$3]"; }
has() { case "$2" in *"$3"*) ok ;; *) bad "$1: [$2] lacks [$3]" ;; esac; }

# fixture dates are computed (day N after an epoch base), never written as literals
day() { date -u -d "@$((1577836800 + $1 * 86400))" +%F; }
OLD="$(day 10)"; NEW="$(day 100)"; NOW="$(day 108)"; EARLY="$(day 12)"

mk() {   # fresh state dir with one old closed row and one recent one
  rm -rf "$ROOT/st"; mkdir -p "$ROOT/st"
  cat > "$ROOT/st/overlord.md" <<MD
# Overlord state

## Open initiatives

| Id | Goal | Brief | Branch | Status | Opened |
|---|---|---|---|---|---|
| | | | | | |

## Recently closed

| Id | Outcome | Attestations verified | Closed |
|---|---|---|---|
| old-one | merged | yes | $OLD |
| new-one | merged | yes | $NEW |

## Watching

*(none yet)*

## Last wake

\`$NEW 10:00\` - (none yet)
MD
}

mk
d="$("$AS" --state "$ROOT/st" --now "$NOW" 2>&1)"; rc=$?
eq "date-only rc" "$rc" 0; has "date-only moves the old row" "$d" "closed-${OLD%-*}.md"
i="$("$AS" --state "$ROOT/st" --now "${NOW}T09:30:00+00:00" 2>&1)"; eq "ISO rc" "$?" 0
eq "full ISO equals date-only" "$i" "$d"
z="$("$AS" --state "$ROOT/st" --now "$NOW 23:59:59" 2>&1)"; eq "space-style ISO equals date-only" "$z" "$d"
# the day matters: an earlier clock leaves the row put (the 14-day cutoff has not reached it)
e="$("$AS" --state "$ROOT/st" --now "${EARLY}T00:00:00Z" 2>&1)"; has "early clock: nothing to move" "$e" "nothing to move"
# a bad value is refused, nothing is written
"$AS" --state "$ROOT/st" --now notadate >/dev/null 2>&1; [ $? -ne 0 ] && ok || bad "bad --now accepted"
# apply with an ISO clock, then idempotent
a="$("$AS" --state "$ROOT/st" --now "${NOW}T09:30:00+00:00" --apply 2>&1)"; has "apply" "$a" "applied"
[ -f "$ROOT/st/archive/closed-${OLD%-*}.md" ] && ok || bad "archive file missing"
has "old row archived" "$(cat "$ROOT/st/archive/closed-${OLD%-*}.md")" "old-one"
case "$(cat "$ROOT/st/overlord.md")" in *old-one*) bad "old row still in state" ;; *) ok ;; esac
has "recent row kept" "$(cat "$ROOT/st/overlord.md")" "new-one"
b="$("$AS" --state "$ROOT/st" --now "${NOW}T09:30:00+00:00" --apply 2>&1)"; has "second apply" "$b" "nothing to move"

echo "test_archive_state: $pass passed, $fail failed"; [ "$fail" = 0 ]
