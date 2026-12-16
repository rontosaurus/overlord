#!/usr/bin/env bash
# test_rotate.sh - rotate: check, record, star file format and compare-and-swap, seat rows. No model, no network.
# Run as: env -i PATH=/usr/bin:/bin HOME=<scratch> HATCHERY_TEST=1 bash test_rotate.sh
set -u
[ "${HATCHERY_TEST:-}" = 1 ] || { echo "test_rotate: set HATCHERY_TEST=1"; exit 2; }
HERE="$(cd "$(dirname "$0")" && pwd)"; ROT="$HERE/rotate"
ROOT="$(mktemp -d "${HOME:-/tmp}/rotate-test.XXXXXX")" || exit 2
trap 'rm -rf "$ROOT"' EXIT
export HOME="$ROOT/home"; mkdir -p "$HOME"
pass=0; fail=0
ok() { pass=$((pass+1)); }
bad() { fail=$((fail+1)); echo "FAIL: $1"; }
eq() { [ "$2" = "$3" ] && ok || bad "$1: got [$2] want [$3]"; }
has() { case "$2" in *"$3"*) ok ;; *) bad "$1: [$2] lacks [$3]" ;; esac; }

fresh() { S="$ROOT/s$1"; rm -rf "$S"; mkdir -p "$S"; export ROTATE_STATE="$S"; }
rec() { "$ROT" record "$@" 2>&1; }
TAB=$'\t'

# --- check
fresh 0
c="$ROOT/carry.md"
{ echo "overlord | d | why | 0123456789abcdef"; for s in "URGENT in flight" "waiting on the owner" "done this session" "open, not urgent" "lost on clear:"; do echo "## $s"; head -c 450 /dev/zero | tr '\0' x; echo; done; } > "$c"
out="$("$ROT" check "$c" 2>&1)"; rc=$?; eq "check ok rc" "$rc" 0; has "check ok" "$out" "ok ("
echo short > "$ROOT/short.md"; out="$("$ROT" check "$ROOT/short.md" 2>&1)"; rc=$?; eq "check bad rc" "$rc" 1; has "check size" "$out" "outside 2000-5000"; has "check section" "$out" "missing section"
out="$("$ROT" check "$ROOT/none.md" 2>&1)"; eq "check missing rc" "$?" 1; has "check missing" "$out" "does not exist"
# a relative carry is repo-relative: from a cwd outside the repo it works; one that climbs out is refused
mkdir -p "$ROOT/repo/agents/state/carry" "$ROOT/outside"; cp "$c" "$ROOT/repo/agents/state/carry/x.md"
out="$(cd "$ROOT/outside" && AGENTS_REPO="$ROOT/repo" "$ROT" check agents/state/carry/x.md 2>&1)"; rc=$?; eq "check relative rc" "$rc" 0; has "check relative" "$out" "ok ("
out="$(cd "$ROOT/outside" && AGENTS_REPO="$ROOT/repo" "$ROT" check ../repo/agents/state/carry/x.md 2>&1)"; rc=$?; eq "check dotdot rc" "$rc" 1; has "check dotdot" "$out" "inside the repo"

# --- record: row, mapping, absent star written (first rotation creates it)
fresh 1
out="$(rec --role overlord --old aaaa1111 --new bbbb2222 --carry agents/state/carry/overlord.md --title "done - x" --star-title "* ADJ - x (cont.)")"
has "record msg" "$out" "star-ADJ -> bbbb2222"
eq "star line" "$(cat "$S/sessions/star-ADJ")" "bbbb2222${TAB}* ADJ - x (cont.)${TAB}${TAB}1"
eq "no old-name star" "$(ls "$S/sessions" | grep -c 'star-overlord')" 0
row="$(sed -n 2p "$S/carry/closed.tsv")"
eq "row role is the code" "$(printf '%s' "$row" | cut -f3)" ADJ
eq "row kind/session" "$(printf '%s' "$row" | cut -f2,4)" "rotate${TAB}aaaa1111"
# CAS move: field 1 is --old -> moves, gen + 1
rec --role ADJ --old bbbb2222 --new cccc3333 --carry agents/state/carry/ADJ.md --title t --star-title "* ADJ - y" >/dev/null
eq "moved, gen 2" "$(cat "$S/sessions/star-ADJ")" "cccc3333${TAB}* ADJ - y${TAB}${TAB}2"
# CAS refusal: star names another session than --old
out="$(rec --role overmind --old zzzz9999 --new dddd4444 --carry agents/state/carry/m.md --title t)"
has "mind first is created" "$out" "star-MIND -> dddd4444"
out="$(rec --role MIND --old eeee5555 --new ffff6666 --carry agents/state/carry/m.md --title t)"; rc=$?
has "refusal says NOT moved" "$out" "star-MIND NOT moved"; has "refusal names holder" "$out" "dddd4444"
eq "refusal leaves star" "$(cut -f1 "$S/sessions/star-MIND")" dddd4444; eq "refusal rc" "$rc" 0
# idempotent row per (old, kind)
rec --role ADJ --old bbbb2222 --new cccc3333 --carry agents/state/carry/ADJ.md --title t2 >/dev/null
eq "one row per old+kind" "$(awk -F'\t' '$4=="bbbb2222"' "$S/carry/closed.tsv" | wc -l | tr -d ' ')" 1
# the replacement is keyed on old sid, kind AND role: another session's row survives a record that names its sid under another role
fresh 8
rec --role COORD --old shared01 --carry agents/state/carry/c.md --title "coord row" >/dev/null
rec --role STRAT --old shared01 --carry agents/state/carry/s.md --title "strat row" >/dev/null
eq "same old+kind, two roles: both rows kept" "$(awk -F'\t' '$4=="shared01"{printf "%s,", $3}' "$S/carry/closed.tsv")" "COORD,STRAT,"
rec --role COORD --old shared01 --carry agents/state/carry/c2.md --title "coord again" >/dev/null
eq "same role again replaces its own row" "$(awk -F'\t' '$4=="shared01" && $3=="COORD"' "$S/carry/closed.tsv" | wc -l | tr -d ' ')" 1
eq "the other role's row is untouched" "$(awk -F'\t' '$4=="shared01" && $3=="STRAT"{print $6}' "$S/carry/closed.tsv")" "strat row"
# a relative carry path with ROTATE_STATE set and AGENTS_REPO unset is refused (it must not fall back to the cwd)
fresh 9; mkdir -p "$ROOT/cwdrepo/agents/state/carry"; cp "$c" "$ROOT/cwdrepo/agents/state/carry/x.md"
out="$(cd "$ROOT/cwdrepo" && env -u AGENTS_REPO ROTATE_STATE="$S" "$ROT" check agents/state/carry/x.md 2>&1)"; rc=$?
eq "relative check, ROTATE_STATE only: rc" "$rc" 1; has "relative check, ROTATE_STATE only: msg" "$out" "needs AGENTS_REPO"
out="$(cd "$ROOT/cwdrepo" && env -u AGENTS_REPO ROTATE_STATE="$S" "$ROT" check "$ROOT/cwdrepo/agents/state/carry/x.md" 2>&1)"; rc=$?
eq "absolute check, ROTATE_STATE only: still ok" "$rc" 0
# done kind: row, no star move
fresh 2
rec --kind done --role job --old 1111aaaa --carry - --title "done - j" >/dev/null
eq "done writes no star" "$(ls "$S/sessions" 2>/dev/null | wc -l | tr -d ' ')" 0
eq "done row role JOB" "$(sed -n 2p "$S/carry/closed.tsv" | cut -f2,3)" "done${TAB}JOB"

# --- seat rule: coordinator / strategist write the row only
fresh 3
out="$(rec --role coordinator --old aaaa1111 --new bbbb2222 --carry agents/state/carry/coordinator.md --title t)"
has "seat msg" "$out" "left to the successor"
eq "coord no star" "$(ls "$S/sessions" 2>/dev/null | wc -l | tr -d ' ')" 0
eq "coord row" "$(sed -n 2p "$S/carry/closed.tsv" | cut -f3)" COORD
rec --role STRAT --old aaaa1111 --new bbbb2222 --carry agents/state/carry/s.md --title t >/dev/null
eq "strat no star" "$(ls "$S/sessions" 2>/dev/null | wc -l | tr -d ' ')" 0
eq "strat row" "$(awk -F'\t' 'NR>1 && $3=="STRAT"' "$S/carry/closed.tsv" | wc -l | tr -d ' ')" 1

# --- symlink refusal (state dir, sessions dir, star file, closed.tsv)
fresh 4; mkdir -p "$ROOT/elsewhere"; ln -s "$ROOT/elsewhere" "$S/sessions"
out="$(rec --role ADJ --old a1 --new b2 --carry x --title t)"; rc=$?
has "symlink sessions" "$out" "symlink"; eq "symlink sessions rc" "$rc" 1; eq "nothing written through" "$(ls "$ROOT/elsewhere" | wc -l | tr -d ' ')" 0
fresh 5; mkdir -p "$S/sessions"; echo secret > "$ROOT/target"; ln -s "$ROOT/target" "$S/sessions/star-ADJ"
out="$(rec --role ADJ --old a1 --new b2 --carry x --title t)"; rc=$?
# the star is a symlink: the whole sessions dir check catches only directories, the star check catches this one
has "symlink star" "$out" "symlink"; eq "symlink star rc" "$rc" 1; eq "target untouched" "$(cat "$ROOT/target")" secret
fresh 6; mkdir -p "$S/carry"; ln -s "$ROOT/target" "$S/carry/closed.tsv"
out="$(rec --role ADJ --old a1 --carry x --title t)"; has "symlink closed.tsv" "$out" "symlink"; eq "target still untouched" "$(cat "$ROOT/target")" secret

# --- argument checks
fresh 7
out="$(rec --role "a/b" --old a1 --carry x --title t)"; eq "bad role rc" "$?" 2; has "bad role" "$out" "role must be"
out="$(rec --role ADJ --old a1 --carry /etc/x --title t)"; has "absolute carry" "$out" "inside the repo"
out="$(rec --role ADJ --old a1)"; has "required" "$out" "required"

# --- tabs in titles cannot split the star line
fresh 8
rec --role ADJ --old a1 --new b2 --carry x --title "t${TAB}u" --star-title "s${TAB}t" >/dev/null
eq "star has 4 fields" "$(awk -F'\t' '{print NF}' "$S/sessions/star-ADJ")" 4

# --- no flock on PATH: writes unlocked and says so on stderr
fresh 9; B="$ROOT/bin"; mkdir -p "$B"
for t in bash env date mktemp mv rm awk head tr wc grep mkdir cut sed printf cat dirname; do p="$(command -v "$t")"; [ -n "$p" ] && ln -sf "$p" "$B/$t"; done
err="$(PATH="$B" "$ROT" record --role ADJ --old a1 --new b2 --carry x --title t --star-title s 2>&1 >/dev/null)"
has "no-flock stderr" "$err" "flock not available"
eq "no-flock still wrote" "$(cut -f1,4 "$S/sessions/star-ADJ")" "b2${TAB}1"

echo "test_rotate: $pass passed, $fail failed"; [ "$fail" = 0 ]
