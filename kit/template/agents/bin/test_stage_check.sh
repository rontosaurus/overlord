#!/usr/bin/env bash
# Tests for agents/bin/stage-check over fixture repos. Run:
#   env -i PATH=/usr/bin:/bin HOME=<scratch> HATCHERY_TEST=1 bash agents/bin/test_stage_check.sh
# Gate checks are stubs written into the fixture; every Hive run pins the clock with --now; nothing sleeps.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SC="$HERE/stage-check"
[ "${HATCHERY_TEST:-}" = 1 ] || { echo "test_stage_check: set HATCHERY_TEST=1" >&2; exit 2; }
T="$(mktemp -d "${HOME:-/tmp}/stage.XXXXXX")" || exit 2
trap 'rm -rf "$T"' EXIT
pass=0; fail=0
# dates are computed, never written as literals. day N = N days after the fixture base day; at N HH [OFFSET] = an ISO datetime
day() { python3 -c "import datetime,sys;print(datetime.date(2031,3,18)+datetime.timedelta(days=int(sys.argv[1])))" "$1"; }
at()  { printf '%sT%s:00:00%s' "$(day "$1")" "$2" "${3:-+00:00}"; }
ok()  { pass=$((pass+1)); }
bad() { fail=$((fail+1)); echo "FAIL: $1"; }
eq()  { [ "$2" = "$3" ] && ok || bad "$1 (want '$2', got '$3')"; }
has() { case "$2" in *"$3"*) ok;; *) bad "$1 (no '$3' in: $2)";; esac; }
hasnt() { case "$2" in *"$3"*) bad "$1 (found '$3' in: $2)";; *) ok;; esac; }
sc() { env -u CLAUDE_PLUGIN_ROOT AGENTS_REPO="$1" python3 "$SC" "${@:2}"; }

seed_road() { # dir [extra row]
  mkdir -p "$1/roadmap" "$1/agents/state/briefs" "$1/agents/state/reports"
  cat > "$1/roadmap/ROADMAP.md" <<R
# Roadmap

## Decision log

| # | Decision | Why | Date | LOCKED? |
|---|---|---|---|---|
| 1 | *(example)* Backups go to the drive in the hall. | one place | YYYY-MM-DD | yes |
| 2 | *(example)* Nothing is sent without my say-so. | irreversible | YYYY-MM-DD | yes |
${2:-}

## How a spec works
| 9 | not a decision row | x | x | yes |
R
  printf '## Recently closed\n\n| Id | Outcome | Attestations verified | Closed |\n|---|---|---|---|\n|  |  |  |  |\n' > "$1/agents/state/overlord.md"
}

# ---------- lair
mkdir -p "$T/l1"; seed_road "$T/l1"
out="$(sc "$T/l1" lair)"; rc=$?
eq "lair seed only: exit" 1 "$rc"; has "lair seed only: headline" "$out" "lair: missing a LOCKED decision row beyond the seed"
has "lair names roadmap" "$out" "read: roadmap/ROADMAP.md"
has "lair judgment line" "$out" "your judgment: that the decision row is yours"
hasnt "lair: a row under another heading is not a decision" "$out" "#9"

seed_road "$T/l2" "| 3 | Nothing leaves the house unencrypted. | a send is permanent | $(day -75) | yes |"
out="$(sc "$T/l2" lair)"; rc=$?
eq "lair decision but no brief: exit" 1 "$rc"
has "lair decision pass line" "$out" "pass: roadmap/ROADMAP.md has 1 LOCKED decision row(s) beyond the seed (first: #3)"
has "lair no brief" "$out" "a brief in agents/state/briefs/ with a report of the same name"

echo "brief" > "$T/l2/agents/state/briefs/init-a.md"
out="$(sc "$T/l2" lair)"; has "lair brief without report" "$out" "init-a has no report"
echo "## Outcome" > "$T/l2/agents/state/reports/init-a.md"
out="$(sc "$T/l2" lair)"; has "lair report without verify" "$out" "init-a has a report but no verify record"
printf '## Outcome\nVerified: all 3 claims re-run\n' > "$T/l2/agents/state/reports/init-a.md"
out="$(sc "$T/l2" lair)"; rc=$?
eq "lair ok exit" 0 "$rc"; has "lair ok headline" "$out" "lair: ok"
# a verify record by the Recently closed row instead of the line
printf '## Outcome\nplain\n' > "$T/l2/agents/state/reports/init-a.md"
printf '## Recently closed\n\n| Id | Outcome | Attestations verified | Closed |\n|---|---|---|---|\n| init-a | done | 3 of 3 | %s |\n' "$(day -17)" > "$T/l2/agents/state/overlord.md"
eq "lair closed row is a verify record" "lair: ok" "$(sc "$T/l2" lair | head -1)"
# a locked=no row is not counted
seed_road "$T/l3" "| 3 | Maybe later. | unsure | $(day -75) | no |"
eq "lair unlocked row ignored" 1 "$(sc "$T/l3" lair >/dev/null; echo $?)"
# no roadmap at all
mkdir -p "$T/l4"; out="$(sc "$T/l4" lair)"; rc=$?; eq "lair no roadmap" 1 "$rc"

# ---------- hive
mkdir -p "$T/h1/agents/state"
printf 'ts\tid\tmodel\tturns\tcost_usd\tduration_s\tsubtype\torigin\n' > "$T/h1/agents/state/costs.tsv"
printf '%s\ttick\topus\t20\t2.5\t60\tsuccess\tunattended\n' "$(at 0 06)" >> "$T/h1/agents/state/costs.tsv"
printf '%s\tx\topus\t20\t2.5\t60\tsuccess\tattended\n' "$(at 2 10)" >> "$T/h1/agents/state/costs.tsv"
out="$(sc "$T/h1" hive --now "$(at 0 20)")"; rc=$?
eq "hive fresh: exit" 0 "$rc"; has "hive fresh: headline" "$out" "hive: ok"
has "hive names ledger" "$out" "read: agents/state/costs.tsv"
out="$(sc "$T/h1" hive --now "$(at 1 20)")"; rc=$?
eq "hive stale: exit" 1 "$rc"; has "hive stale: headline" "$out" "hive: missing a tick run in the last day"
out="$(sc "$T/h1" hive --now "$(at 0 03)")"; rc=$?
eq "hive ledger ahead of clock" 1 "$rc"
# a date-only --now is midnight; the 06:00 row is then in the future of it
eq "hive date-only --now" 1 "$(sc "$T/h1" hive --now "$(day 0)" >/dev/null; echo $?)"
# the real clock: a 2031 row is in the future of today
eq "hive real clock sees the fixture as ahead" 1 "$(sc "$T/h1" hive >/dev/null; echo $?)"
# newest tick row decides, a later unattended non-tick row does not
printf '%s\tother\topus\t1\t0\t1\tsuccess\tunattended\n' "$(at 12 06)" >> "$T/h1/agents/state/costs.tsv"
eq "hive only tick rows count" 0 "$(sc "$T/h1" hive --now "$(at 0 20)" >/dev/null; echo $?)"
# a weekly tick row counts too
printf '%s\ttick-weekly\topus\t1\t0\t1\tsuccess\tunattended\n' "$(at 7 06)" >> "$T/h1/agents/state/costs.tsv"
eq "hive weekly row counts" 0 "$(sc "$T/h1" hive --now "$(at 7 09)" >/dev/null; echo $?)"
# no ledger
mkdir -p "$T/h2"; out="$(sc "$T/h2" hive --now "$(day 0)")"; rc=$?
eq "hive no ledger" 1 "$rc"; has "hive no ledger text" "$out" "no unattended \`tick\` row"
# offsets are honoured: 06:00+00:00 is 00:00 at -06:00
eq "hive offset-aware" 0 "$(sc "$T/h1" hive --now "$(at 7 20 -06:00)" >/dev/null; echo $?)"

# ---------- hatchery (gate check is a stub in the fixture)
mkdir -p "$T/y1/plugin/hooks" "$T/y1/agents/state/reports"
printf '#!/bin/bash\necho "338 passed, 0 failed"\n' > "$T/y1/plugin/hooks/check-gates.sh"
out="$(sc "$T/y1" hatchery)"; rc=$?
eq "hatchery no report: exit" 1 "$rc"; has "hatchery no report" "$out" "no report in agents/state/reports/"
echo "## Outcome" > "$T/y1/agents/state/reports/first.md"
out="$(sc "$T/y1" hatchery)"; rc=$?
eq "hatchery ok exit" 0 "$rc"; has "hatchery ok" "$out" "hatchery: ok"
has "hatchery gate line" "$out" "pass: check-gates.sh: 0 failed"
has "hatchery judgment line" "$out" "your judgment: that you re-ran a report's claims"
has "hatchery names the gate file" "$out" "read: plugin/hooks/check-gates.sh"
printf '#!/bin/bash\necho "338 passed, 2 failed"\n' > "$T/y1/plugin/hooks/check-gates.sh"
out="$(sc "$T/y1" hatchery)"; rc=$?
eq "hatchery failing gates" 1 "$rc"; has "hatchery failing gates text" "$out" "does not end \`0 failed\`"
rm "$T/y1/plugin/hooks/check-gates.sh"
out="$(sc "$T/y1" hatchery)"; rc=$?
eq "hatchery gates not found: judgment exit" 3 "$rc"; has "hatchery judgment headline" "$out" "hatchery: your judgment (check-gates.sh not found)"
hasnt "hatchery is not claimed ok when the gate check could not run" "$out" "hatchery: ok"

# ---------- expansion (files belong to a later piece; stubs here)
mkdir -p "$T/s1"
out="$(sc "$T/s1" expansion)"; rc=$?
eq "expansion absent: exit" 3 "$rc"; has "expansion absent text" "$out" "the Expansion files are not present"
mkdir -p "$T/s2/agents/bin" "$T/s2/agents/state/handoffs" "$T/s2/plugin/hooks"
echo "scope = x" > "$T/s2/agents/seats.conf"
printf '#!/bin/bash\necho "12 passed, 0 failed"\n' > "$T/s2/plugin/hooks/check-seats.sh"
printf '#!/bin/bash\n[ "$1" = answered ] && [ "${2##*/}" = a.md ] && echo answered || echo pending\n' > "$T/s2/agents/bin/handoff"; chmod +x "$T/s2/agents/bin/handoff"
echo h > "$T/s2/agents/state/handoffs/a.md"
out="$(sc "$T/s2" expansion)"; rc=$?
eq "expansion ok exit" 0 "$rc"; has "expansion ok" "$out" "expansion: ok"
has "expansion judgment" "$out" "your judgment: two real tabs open at once"
mv "$T/s2/agents/state/handoffs/a.md" "$T/s2/agents/state/handoffs/b.md"
eq "expansion unanswered" 1 "$(sc "$T/s2" expansion >/dev/null; echo $?)"
# the Hatchery and Lair stages never name a seats file
all="$(sc "$T/y1" hatchery; sc "$T/l2" lair)"
for w in seats.conf check-seats handoff star; do hasnt "no $w in hatchery/lair output" "$all" "$w"; done

# ---------- no argument: four stages, a line each, sources named
out="$(sc "$T/l2" )"; rc=$?
for s in hatchery lair expansion hive; do
  case "$out" in *"$s: "*) ok;; *) bad "no-arg prints $s";; esac
done
eq "no-arg: four headlines" 4 "$(printf '%s\n' "$out" | grep -cE '^(hatchery|lair|expansion|hive): ')"
eq "no-arg: four read lines" 4 "$(printf '%s\n' "$out" | grep -c '^  read: ')"
has "no-arg names roadmap" "$out" "roadmap/ROADMAP.md"
has "no-arg names costs.tsv" "$out" "agents/state/costs.tsv"
eq "no-arg: a missing stage makes the exit 1" 1 "$rc"
# bad arguments exit 2
python3 "$SC" bogus >/dev/null 2>&1; eq "bad stage" 2 $?
python3 "$SC" lair --now >/dev/null 2>&1; eq "--now needs a value" 2 $?
python3 "$SC" lair --now notadate >/dev/null 2>&1; eq "bad --now" 2 $?
# no em dash in the output
case "$out" in *$'\xe2\x80\x94'*) bad "em dash in output";; *) ok;; esac

echo "test_stage_check: $pass passed, $fail failed"
[ "$fail" = 0 ]
