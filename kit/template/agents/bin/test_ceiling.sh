#!/usr/bin/env bash
# Tests for agents/bin/ceiling over fixture repos. Run:
#   env -i PATH=/usr/bin:/bin HOME=<scratch> HATCHERY_TEST=1 bash agents/bin/test_ceiling.sh
# Every run pins the clock with --now; nothing sleeps; the real home folder is never read.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
CEIL="$HERE/ceiling"
[ "${HATCHERY_TEST:-}" = 1 ] || { echo "test_ceiling: set HATCHERY_TEST=1" >&2; exit 2; }
BASE="${HOME:-/tmp}"
T="$(mktemp -d "$BASE/ceiling.XXXXXX")" || exit 2
trap 'rm -rf "$T"' EXIT
pass=0; fail=0
# dates are computed, never written as literals: shift_day N = N days before the fixture "today"
shift_day() { python3 -c "import datetime,sys;print(datetime.date(2031,3,20)-datetime.timedelta(days=int(sys.argv[1])))" "$1"; }
TODAY="$(shift_day 0)"; YESTERDAY="$(shift_day 1)"; TOMORROW="$(shift_day -1)"
ok()  { pass=$((pass+1)); }
bad() { fail=$((fail+1)); echo "FAIL: $1"; }
expect() { # name want_rc got_rc
  [ "$2" = "$3" ] && ok || bad "$1 (want exit $2, got $3)"; }
has() { # name text pattern
  case "$2" in *"$3"*) ok;; *) bad "$1 (no '$3' in: $2)";; esac; }

mk() { # dir daily_usd daily_turns
  mkdir -p "$1/agents/state"
  printf '{"daily_usd": %s, "daily_turns": %s}\n' "$2" "$3" > "$1/agents/state/ceiling.json"
  printf 'ts\tid\tmodel\tturns\tcost_usd\tduration_s\tsubtype\torigin\n' > "$1/agents/state/costs.tsv"
}
row() { printf '%s\t%s\tm\t%s\t%s\t1\tsuccess\t%s\n' "$2" "$3" "$4" "$5" "$6" >> "$1/agents/state/costs.tsv"; }
run() { AGENTS_REPO="$1" python3 "$CEIL" "${@:2}" 2>"$T/err"; }

# 1 headroom: one unattended row today, one yesterday (ignored), one attended today (informational)
mk "$T/a" 10 200
row "$T/a" ${TODAY}T06:00:00+00:00 tick 20 2.50 unattended
row "$T/a" ${YESTERDAY}T06:00:00+00:00 tick 90 9.00 unattended
row "$T/a" ${TODAY}T07:00:00+00:00 hand 5 1.25 attended
out="$(run "$T/a" --now $TODAY)"; rc=$?
expect "headroom exit" 0 "$rc"
has "headroom line" "$out" "unattended ceiling $TODAY: \$2.50 of \$10, 20 of 200 turns, headroom"
has "attended line" "$out" "attended today: \$1.25, 1 runs, 5 turns (no limit)"

# 2 spent by dollars, spent by turns
row "$T/a" ${TODAY}T08:00:00+00:00 tick 10 7.50 unattended
out="$(run "$T/a" --now $TODAY)"; rc=$?
expect "spent usd exit" 1 "$rc"; has "spent word" "$out" SPENT
mk "$T/b" 10 30
row "$T/b" ${TODAY}T06:00:00+00:00 tick 30 0.10 unattended
out="$(run "$T/b" --now $TODAY)"; rc=$?
expect "spent turns exit" 1 "$rc"

# 3 the clock: the same ledger is headroom on another day; a full datetime is accepted
out="$(run "$T/a" --now ${TOMORROW}T03:00:00+00:00)"; rc=$?
expect "other day exit" 0 "$rc"; has "other day line" "$out" "$TOMORROW: \$0.00"

# 4 json
out="$(run "$T/a" --json --now $YESTERDAY)"; rc=$?
expect "json exit" 0 "$rc"
has "json usd" "$out" '"usd_used": 9.0'; has "json spent" "$out" '"spent": false'
out="$(run "$T/a" --json --now $TODAY)"
has "json spent true" "$out" '"spent": true'

# 5 fail closed: every error exits 1 and says so on stderr
rm "$T/a/agents/state/ceiling.json"
run "$T/a" --now $TODAY >/dev/null; expect "missing ceiling.json" 1 $?
mk "$T/c" 10 200; echo '{not json' > "$T/c/agents/state/ceiling.json"
run "$T/c" --now $TODAY >/dev/null; expect "corrupt ceiling.json" 1 $?
has "error on stderr" "$(cat "$T/err")" "reads as SPENT"
mk "$T/d" 0 200;   run "$T/d" --now $TODAY >/dev/null; expect "zero cap" 1 $?
mk "$T/e" '"ten"' 200; run "$T/e" --now $TODAY >/dev/null; expect "string cap" 1 $?
mk "$T/f" 10 200;  echo '{"daily_usd": 10}' > "$T/f/agents/state/ceiling.json"
run "$T/f" --now $TODAY >/dev/null; expect "missing turns cap" 1 $?
mk "$T/g" 10 200;  row "$T/g" ${TODAY}T06:00:00+00:00 tick x abc unattended
run "$T/g" --now $TODAY >/dev/null; expect "malformed row" 1 $?
mk "$T/h" 10 200
run "$T/h" --bogus >/dev/null; expect "unknown argument" 1 $?
run "$T/h" --now not-a-date >/dev/null; expect "bad --now" 1 $?
run "$T/h" --now >/dev/null; expect "--now without value" 1 $?

# 6 no ledger yet is not an error (nothing has run, nothing is spent)
mk "$T/i" 10 200; rm "$T/i/agents/state/costs.tsv"
out="$(run "$T/i" --now $TODAY)"; rc=$?
expect "no ledger" 0 "$rc"; has "no ledger line" "$out" "\$0.00 of \$10"

# 7 null cost counts as zero (the tick writes null when a run returned no result)
mk "$T/j" 10 200; row "$T/j" ${TODAY}T06:00:00+00:00 tick null null unattended
run "$T/j" --now $TODAY >/dev/null; expect "null cost" 0 $?

echo "test_ceiling: $pass passed, $fail failed"
[ "$fail" = 0 ]
