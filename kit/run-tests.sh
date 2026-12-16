#!/usr/bin/env bash
# run-tests.sh - run every check the kit ships, from wherever the kit is cloned.
#   bash kit/run-tests.sh
# One line per suite and a total; exits non-zero if any suite fails. No model, no network, no real home folder: each suite runs with
# HATCHERY_TEST=1 and its own empty HOME and TMPDIR, under `env -i` (only PATH, LANG and GIT_CONFIG_NOSYSTEM=1 besides), so none can reach a
# real session folder or repo through the environment.
# The suites: plugin/hooks/check-gates.sh and check-seats.sh (each must end "N passed, 0 failed") and every
# template/agents/bin/test_*.py and test_*.sh (each must exit 0).
set -u
kit=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
work=$(mktemp -d) || exit 2
trap 'rm -rf "$work"' EXIT

total=0
failed=0

# <label> <must-end-with-counts: 1|0> <command...>
run_suite() {
  local label=$1 counts=$2; shift 2
  local home="$work/home-$total" out rc=0 last
  mkdir -p "$home/tmp"
  total=$((total + 1))
  # nothing from the caller's environment gets in (a GIT_DIR, GIT_WORK_TREE or GIT_INDEX_FILE would point fixture git commands at your own repository)
  out=$(cd "$work" && env -i PATH="$PATH" HOME="$home" TMPDIR="$home/tmp" LANG=C.UTF-8 HATCHERY_TEST=1 GIT_CONFIG_NOSYSTEM=1 "$@" 2>&1) || rc=$?
  last=$(printf '%s\n' "$out" | awk 'NF{l=$0} END{print l}')
  if [ "$counts" = 1 ] && ! printf '%s\n' "$last" | grep -Eq '[0-9]+ passed, 0 failed$'; then [ "$rc" -ne 0 ] || rc=1; fi
  if [ "$rc" -ne 0 ]; then
    failed=$((failed + 1))
    printf 'FAIL %s: %s\n' "$label" "$last"
    printf '%s\n' "$out" | tail -n 15 | sed 's/^/    /'
  else
    printf 'ok   %s: %s\n' "$label" "$last"
  fi
}

[ -f "$kit/plugin/hooks/check-gates.sh" ] && run_suite check-gates 1 bash "$kit/plugin/hooks/check-gates.sh" \
  || { total=$((total + 1)); failed=$((failed + 1)); echo "FAIL check-gates: plugin/hooks/check-gates.sh is missing"; }
[ -f "$kit/plugin/hooks/check-seats.sh" ] && run_suite check-seats 1 bash "$kit/plugin/hooks/check-seats.sh" \
  || { total=$((total + 1)); failed=$((failed + 1)); echo "FAIL check-seats: plugin/hooks/check-seats.sh is missing"; }

tools=0
for t in "$kit"/template/agents/bin/test_*; do
  [ -f "$t" ] || continue
  tools=$((tools + 1))
  case "$t" in
    *.py) run_suite "$(basename "$t")" 0 python3 -B "$t" ;;
    *.sh) run_suite "$(basename "$t")" 0 bash "$t" ;;
    *) total=$((total + 1)); failed=$((failed + 1)); echo "FAIL $(basename "$t"): unknown test type" ;;
  esac
done
if [ "$tools" -eq 0 ]; then total=$((total + 1)); failed=$((failed + 1)); echo "FAIL tools: no template/agents/bin/test_* found"; fi

echo "total: $((total - failed)) of $total suites passed, $failed failed"
[ "$failed" -eq 0 ]
