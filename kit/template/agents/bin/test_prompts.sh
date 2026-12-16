#!/usr/bin/env bash
# test_prompts.sh - lint of the kit's prompts and top docs (Expansion stage prompts included). No model, no network, read-only.
# Run as: env -i PATH=/usr/bin:/bin HOME=<scratch> HATCHERY_TEST=1 bash test_prompts.sh
# Checks: every agents/bin/<x> a file names exists in the template; no em dash in the seat prompts; the leak list has no hit
# (only the estate.env file name is allowed; skipped when docs/hatchery.md is absent, as in an exported kit); Hatchery and Lair files
# never name the Expansion tools; every seat prompt carries the degrade sentence; job.md carries the contract string.
set -u
[ "${HATCHERY_TEST:-}" = 1 ] || { echo "test_prompts: set HATCHERY_TEST=1" >&2; exit 2; }
HERE="$(cd "$(dirname "$0")" && pwd)"
A="$(cd "$HERE/.." && pwd)"            # template/agents
T="$(cd "$A/.." && pwd)"               # template
PR="$A/prompts"
pass=0; fail=0
ok()  { pass=$((pass+1)); }
bad() { fail=$((fail+1)); echo "FAIL: $1"; }

ALL=("$PR"/*.md "$T/CLAUDE.md" "$A/ROUTING.md" "$A/README.md")
SEATP=(adjutant coordinator job session-title strategist)
DEGRADE="this stage needs the desktop app's session tools"
CONTRACT="Read agents/prompts/job.md and follow it"

for f in "${ALL[@]}"; do [ -f "$f" ] && ok || bad "missing file: $f"; done

# 1. every agents/bin/<x> named exists in the template
# Tools the kit names on purpose as optional or not shipped (the tick's "if it exists" and "if the repo has one", ROUTING.md's
# "v2" overseer row and its "none of it ships" evaluation line). Only these three names; any other missing tool still fails.
NOT_SHIPPED=" dispatch sessions eval "
for f in "${ALL[@]}"; do
  [ -f "$f" ] || continue
  for n in $(grep -oE 'agents/bin/[A-Za-z0-9_][A-Za-z0-9_-]*' "$f" | sed 's|agents/bin/||' | sort -u); do
    if [ -f "$A/bin/$n" ]; then ok
    elif [ ! -e "$A/bin/$n" ] && [[ "$NOT_SHIPPED" == *" $n "* ]]; then ok
    else bad "${f#"$T"/}: names agents/bin/$n, which is not in the template"; fi
  done
done
# the allowlist is only honest while the kit says so: ROUTING.md says dispatch and eval do not ship, and neither is in bin/
for n in dispatch sessions eval; do [ ! -e "$A/bin/$n" ] && ok || bad "agents/bin/$n is allowlisted as not shipped but exists in the template"; done
grep -E 'agents/bin/dispatch' "$A/ROUTING.md" | grep -qi 'not shipped' && ok || bad "ROUTING.md: the agents/bin/dispatch row does not say it is not shipped"
grep -E 'agents/bin/eval' "$A/ROUTING.md" | grep -qi 'ships\|not shipped' && ok || bad "ROUTING.md: the agents/bin/eval line does not say it is not shipped"

# 2. no em dash in the seat prompts
for n in "${SEATP[@]}"; do
  f="$PR/$n.md"
  if grep -q $'\xe2\x80\x94' "$f"; then bad "$n.md: contains an em dash"; else ok; fi
done

# 3. leak list (docs/hatchery.md, extracted the way the scan command extracts it); only the estate.env file name may match
DOC="$(cd "$T/../../../.." 2>/dev/null && pwd)/docs/hatchery.md"
if [ -f "$DOC" ]; then
  pat="$(awk '/^## Leak list/{s=1;next} s&&/^```/{n++; if(n==2) exit; next} s&&n==1{print; exit}' "$DOC")"
  if [ -z "$pat" ]; then bad "leak list: could not extract the pattern from docs/hatchery.md"
  else
    for f in "${ALL[@]}"; do
      [ -f "$f" ] || continue
      hit="$(sed 's/estate\.env//g' "$f" | grep -niE -e "$pat" || true)"
      if [ -z "$hit" ]; then ok; else bad "${f#"$T"/}: leak-list hit: $(printf '%s' "$hit" | head -3 | cut -c1-160 | tr '\n' '|')"; fi
    done
  fi
else
  echo "SKIP: leak list (docs/hatchery.md is not present, as in an exported kit)"
fi

# 4. Hatchery and Lair files never name the Expansion tools (rotation.md: outside paragraphs marked "Expansion stage only")
SEATRE='agents/bin/(star|handoff|seats|coordinate)'
for f in "$T/CLAUDE.md" "$A/ROUTING.md" "$A/README.md" "$PR/tick.md" "$PR/debrief.md"; do
  [ -f "$f" ] || continue
  if grep -qE "$SEATRE" "$f"; then bad "${f#"$T"/}: names an Expansion tool ($(grep -oE "$SEATRE" "$f" | sort -u | tr '\n' ' '))"; else ok; fi
done
if [ -f "$PR/rotation.md" ]; then
  rest="$(awk 'BEGIN{RS="";ORS="\n\n"} !/^\*\*Expansion stage only/' "$PR/rotation.md")"
  if printf '%s\n' "$rest" | grep -qE "$SEATRE"; then bad "prompts/rotation.md: names an Expansion tool outside its Expansion-stage-only paragraphs"; else ok; fi
fi

# 5. every seat prompt carries the degrade sentence, and says experimental
for n in "${SEATP[@]}"; do
  f="$PR/$n.md"
  grep -qF "$DEGRADE" "$f" && ok || bad "$n.md: lacks the degrade sentence"
  grep -qi 'experimental' "$f" && ok || bad "$n.md: not labelled experimental"
done

# 6. job.md carries the contract string
grep -qF "$CONTRACT" "$PR/job.md" && ok || bad "job.md: lacks the contract string"

# 7. the live seats' turn one names the claim line, and the coordinator's View rule is present
for r in coordinator strategist; do
  grep -qF "[role-guard] role=$r" "$PR/$r.md" && ok || bad "$r.md: lacks the claim line [role-guard] role=$r"
done
grep -qF 'handoff: <name>' "$PR/coordinator.md" && ok || bad "coordinator.md: lacks the View first-line rule"
grep -qF 'never route to a live seat' "$PR/strategist.md" && ok || bad "strategist.md: lacks the daily/weekly routing rule"
grep -q 'lint --apply-check' "$PR/strategist.md" && grep -q 'strategist direction' "$PR/strategist.md" && ok || bad "strategist.md: lacks direction or lint --apply-check"

echo "test_prompts: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
