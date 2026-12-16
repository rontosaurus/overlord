#!/usr/bin/env bash
# test_star.sh - star and lib/role.sh: write, token, compare-and-swap, clear, the no-session exit, the seat's own-role limit.
# Run as: env -i PATH=/usr/bin:/bin HOME=<scratch> HATCHERY_TEST=1 bash test_star.sh
# No model, no network, no sleep. The real home folder and the real CLI sessions folder are never read: HOME is replaced by a
# folder under the scratch one and the fake CLI sessions folder is the test override.
set -u
[ "${HATCHERY_TEST:-}" = 1 ] || { echo "test_star: set HATCHERY_TEST=1" >&2; exit 2; }
HERE="$(cd "$(dirname "$0")" && pwd)"
STAR="$HERE/star"; ROLE_SH="$HERE/../lib/role.sh"
[ -n "${HOME:-}" ] || { echo "test_star: HOME must be a scratch folder" >&2; exit 2; }
ROOT="$(mktemp -d "$HOME/star-test.XXXXXX")" || exit 2
trap 'rm -rf "$ROOT"' EXIT
export HOME="$ROOT/home"; mkdir -p "$HOME"
CLI="$ROOT/cli"; mkdir -p "$CLI"
export HATCHERY_SESSIONS_DIR="$CLI" HATCHERY_STATE="$ROOT/state"
pass=0; fail=0
ok() { pass=$((pass+1)); }
bad() { fail=$((fail+1)); echo "FAIL: $1"; }
eq() { [ "$2" = "$3" ] && ok || bad "$1: got [$2] want [$3]"; }
has() { case "$2" in *"$3"*) ok ;; *) bad "$1: [$2] lacks [$3]" ;; esac; }
hasnot() { case "$2" in *"$3"*) bad "$1: [$2] contains [$3]" ;; *) ok ;; esac; }
TAB=$'\t'
r() { out="$("$@" 2>&1)"; rc=$?; }
session() { printf '{"sessionId":"%s"}\n' "$1" > "$CLI/$$.json"; }

n=0
fresh() { n=$((n+1)); REPO="$ROOT/repo$n"; mkdir -p "$REPO/agents/state/sessions"; export AGENTS_REPO="$REPO"; SD="$REPO/agents/state/sessions"; rm -rf "$HATCHERY_STATE"; session adj-one; }

# --- AGENTS_REPO is required
fresh
r env -u AGENTS_REPO "$STAR" --token ADJ; eq "no repo rc" "$rc" 2; has "no repo msg" "$out" "AGENTS_REPO"
r env AGENTS_REPO=relative/path "$STAR" --token ADJ; eq "relative repo rc" "$rc" 2
r env AGENTS_REPO="$ROOT/nope" "$STAR" --token ADJ; eq "missing repo rc" "$rc" 2

# --- usage: roles, shapes, the cut options
r "$STAR"; eq "no args rc" "$rc" 2
r "$STAR" LORD x y; eq "LORD gone rc" "$rc" 2
r "$STAR" ADJ only-id; eq "missing title rc" "$rc" 2
r "$STAR" --clear-if ADJ x; eq "clear-if cut rc" "$rc" 2
r "$STAR" --token; eq "token no role rc" "$rc" 2
r "$STAR" ADJ id title extra; eq "stray arg rc" "$rc" 2
r "$STAR" ADJ id title --expect; eq "expect needs value rc" "$rc" 2
r "$STAR" ADJ id title --other x; eq "other option rc" "$rc" 2
r "$STAR" ADJ "bad id" title; eq "space in id rc" "$rc" 2
r "$STAR" ADJ "id" "$(printf 'a\tb')"; eq "tab in title rc" "$rc" 2
r "$STAR" ADJ "id" "$(printf 'a\nb')"; eq "newline in title rc" "$rc" 2
r "$STAR" ADJ id title --expect "bad token!"; eq "bad expect rc" "$rc" 2
eq "usage wrote nothing" "$(ls "$SD" | grep -c star)" 0

# --- no session resolves: exit 4 with the degrade sentence, nothing written, no invented id
fresh; rm -f "$CLI/$$.json"
r "$STAR" ADJ id-one "* ADJ - one"; eq "no session write rc" "$rc" 4
has "degrade sentence" "$out" "this stage needs the desktop app's session tools"
has "degrade names coordinate" "$out" "or use coordinate, which needs neither"
eq "no session wrote nothing" "$(ls "$SD" | grep -c '^star-')" 0
printf 'id-one\tt\tadj-one\t1\n' > "$SD/star-ADJ"
r "$STAR" --clear ADJ; eq "no session clear rc" "$rc" 4; has "clear degrade" "$out" "session tools"; [ -e "$SD/star-ADJ" ] && ok || bad "no-session clear removed the star"
r "$STAR" --token ADJ; eq "token needs no session rc" "$rc" 0; eq "token needs no session" "$out" "id-one#1"
# the override is honoured only under the test flag: without it the (empty, scratch) home is read and nothing resolves
session adj-one
r env -u HATCHERY_TEST "$STAR" ADJ id-two "* ADJ - two"; eq "override ignored without the flag rc" "$rc" 4
# a session file for an ancestor with a bad id, or a symlink, does not resolve
printf '{"sessionId":"bad id/../x"}\n' > "$CLI/$$.json"; r "$STAR" ADJ id-two t; eq "bad sessionId rc" "$rc" 4
rm -f "$CLI/$$.json"; printf '{"sessionId":"adj-one"}\n' > "$ROOT/target.json"; ln -s "$ROOT/target.json" "$CLI/$$.json"
r "$STAR" ADJ id-two t; eq "symlinked session file rc" "$rc" 4; rm -f "$CLI/$$.json"
# the id comes from the process tree, not from a typed argument or an environment value
session adj-one
r env CLAUDE_SESSION_ID=other-id AGENT_ROLE=coordinator "$STAR" ADJ id-two "* ADJ - two"; eq "env cannot supply the id rc" "$rc" 0
eq "field 3 from the tree" "$(cut -f3 "$SD/star-ADJ")" adj-one

# --- write, gen, token, absent star
fresh
r "$STAR" --token COORD; eq "token absent" "$out" "-"
r "$STAR" ADJ id-one "* ADJ - one"; eq "write rc" "$rc" 0; has "write msg" "$out" "star-ADJ written (id-one#1)"
eq "star line" "$(cat "$SD/star-ADJ")" "id-one${TAB}* ADJ - one${TAB}adj-one${TAB}1"
r "$STAR" ADJ id-two "* ADJ - two"; has "gen 2" "$out" "id-two#2"
eq "star line 2" "$(cat "$SD/star-ADJ")" "id-two${TAB}* ADJ - two${TAB}adj-one${TAB}2"
eq "token" "$("$STAR" --token ADJ)" "id-two#2"
eq "no prev file (cut)" "$(ls "$SD" | grep -c 'prev')" 0
eq "no tmp left" "$(ls "$SD" | grep -c 'tmp')" 0
for role in MIND COORD STRAT JOB; do r "$STAR" "$role" "x-$role" "title $role"; eq "role $role rc" "$rc" 0; done
# a star whose field 4 is junk reads as gen 0 and moves to 1
printf 'id-x\tt\tadj-one\tjunk\n' > "$SD/star-MIND"; r "$STAR" MIND id-y t; has "junk gen" "$out" "id-y#1"
# a long id and a symlinked star
r "$STAR" ADJ "$(printf 'a%.0s' $(seq 1 101))" t; eq "101-char id rc" "$rc" 2
rm -f "$SD/star-JOB"; printf 'x\tt\tadj-one\t1\n' > "$ROOT/elsewhere"; ln -s "$ROOT/elsewhere" "$SD/star-JOB"
r "$STAR" JOB id-z t; eq "symlinked star write rc" "$rc" 1; has "symlink msg" "$out" "symlink"
r "$STAR" --token JOB; eq "symlinked star token rc" "$rc" 1
eq "symlink target untouched" "$(cat "$ROOT/elsewhere")" "x${TAB}t${TAB}adj-one${TAB}1"
# a symlinked state dir
fresh; rm -rf "$REPO/agents/state/sessions"; mkdir "$ROOT/real-sessions"; ln -s "$ROOT/real-sessions" "$REPO/agents/state/sessions"
r "$STAR" ADJ id-one t; eq "symlinked sessions dir rc" "$rc" 1; eq "nothing written through it" "$(ls "$ROOT/real-sessions" | wc -l | tr -d ' ')" 0

# --- compare-and-swap
fresh
r "$STAR" ADJ id-one t1 --expect -; eq "expect - on absent rc" "$rc" 0; has "expect - on absent" "$out" "id-one#1"
r "$STAR" ADJ id-two t2 --expect -; eq "expect - on present rc" "$rc" 3
eq "mismatch stdout" "$(r_out="$("$STAR" ADJ id-two t2 --expect - 2>/dev/null)"; echo "$r_out")" "mismatch id-one#1"
eq "mismatch wrote nothing" "$(cut -f1,4 "$SD/star-ADJ")" "id-one${TAB}1"
r "$STAR" ADJ id-two t2 --expect id-one#1; eq "expect id#gen rc" "$rc" 0; has "expect id#gen" "$out" "id-two#2"
r "$STAR" ADJ id-three t3 --expect id-two#1; eq "stale gen rc (ABA)" "$rc" 3; has "stale gen" "$out" "mismatch id-two#2"
r "$STAR" ADJ id-three t3 --expect id-one#2; eq "wrong id rc" "$rc" 3
r "$STAR" ADJ id-three t3 --expect id-two; eq "bare id rc" "$rc" 0; has "bare id" "$out" "id-three#3"
r "$STAR" ADJ id-four t4 --expect nobody; eq "bare id mismatch rc" "$rc" 3
rm -f "$SD/star-ADJ"; r "$STAR" ADJ id-one t --expect id-one#1; eq "expect id on absent rc" "$rc" 3; has "expect id on absent" "$out" "mismatch -"
# the lock: another holder of the lock file makes star give up (HATCHERY_LOCK_WAIT is a test override), nothing written
fresh; mkdir -p "$SD"; exec 9>>"$SD/.star-ADJ.lock"
if flock -n 9; then
  r env HATCHERY_LOCK_WAIT=0 "$STAR" ADJ id-one t; eq "lock busy rc" "$rc" 1; has "lock busy msg" "$out" "lock busy"
  eq "lock busy wrote nothing" "$(ls "$SD" | grep -c '^star-')" 0
  flock -u 9
else bad "could not take the test lock"; fi
exec 9>&-
r env HATCHERY_LOCK_WAIT=0 "$STAR" ADJ id-one t; eq "lock free again rc" "$rc" 0
r env HATCHERY_LOCK_WAIT=abc "$STAR" ADJ id-two t; eq "junk lock wait ignored" "$rc" 0

# --- clear: only the starred session itself
fresh
r "$STAR" --clear ADJ; eq "clear absent rc" "$rc" 0; has "clear absent" "$out" "not present"
"$STAR" ADJ id-one t >/dev/null
session adj-two; r "$STAR" --clear ADJ; eq "clear other's rc" "$rc" 1; has "clear other's msg" "$out" "belongs to another session"
[ -e "$SD/star-ADJ" ] && ok || bad "another session cleared the star"
session adj-one; r "$STAR" --clear ADJ; eq "clear own rc" "$rc" 0; has "clear own" "$out" "star-ADJ cleared"
[ ! -e "$SD/star-ADJ" ] && ok || bad "own clear left the star"
printf 'rot-id\tt\t\t2\n' > "$SD/star-ADJ"   # rotate leaves field 3 empty: nobody's own
r "$STAR" --clear ADJ; eq "clear empty field 3 rc" "$rc" 1
r "$STAR" --clear NOPE; eq "clear bad role rc" "$rc" 2
r "$STAR" --clear ADJ extra; eq "clear stray arg rc" "$rc" 2

# --- seats: a session in a role folder may touch only its own star; an undecidable one touches none
fresh
ROLES="$ROOT/roles"; mkdir -p "$ROLES/coordinator" "$ROLES/strategist"
printf "ROLES_DIR='%s'\n" "$ROLES" > "$REPO/agents/seats.conf"
reg() { printf '{"session_id":"%s","cwd":"%s","pid":%s,"role":"interactive"}\n' "$1" "$2" "$$" > "$SD/$1.json"; }
reg adj-one "$REPO"; session adj-one
eq "adjutant is unroled" "$("$ROLE_SH" role)" unroled
r "$STAR" COORD c-1 t; eq "adjutant may star COORD rc" "$rc" 0
reg coord-one "$ROLES/coordinator"; session coord-one
eq "coordinator by folder" "$("$ROLE_SH" role)" coordinator
r "$STAR" COORD c-2 "* COORD - day"; eq "coordinator own star rc" "$rc" 0
eq "field 3 is the seat's own id" "$(cut -f3 "$SD/star-COORD")" coord-one
r "$STAR" STRAT s-1 t; eq "coordinator vs STRAT rc" "$rc" 1; has "coordinator vs STRAT" "$out" "star-COORD only"
r "$STAR" ADJ a-1 t; eq "coordinator vs ADJ rc" "$rc" 1
r "$STAR" --clear MIND; eq "coordinator clear MIND rc" "$rc" 1
r "$STAR" --clear COORD; eq "coordinator clears own rc" "$rc" 0
r "$STAR" --token ADJ; eq "a seat may read any token rc" "$rc" 0
reg strat-one "$ROLES/strategist/sub/dir"; session strat-one
eq "strategist by folder (below it)" "$("$ROLE_SH" role)" strategist
r "$STAR" STRAT s-2 t; eq "strategist own star rc" "$rc" 0
r "$STAR" COORD c-3 t; eq "strategist vs COORD rc" "$rc" 1; has "strategist vs COORD" "$out" "star-STRAT only"
# a sibling folder with the same prefix is not the role folder
reg near-one "$ROLES/coordinator-extra"; session near-one
eq "prefix sibling is unroled" "$("$ROLE_SH" role)" unroled
# registry cwd beats the process's own folder, and a symlink out of the folder does not make a seat
reg link-one "$ROOT/outside"; mkdir -p "$ROOT/outside"; session link-one
eq "outside is unroled" "$("$ROLE_SH" role)" unroled
ln -s "$ROLES/coordinator" "$ROOT/link-to-coord"; reg link-two "$ROOT/link-to-coord"; session link-two
eq "symlink into the folder is the seat" "$("$ROLE_SH" role)" coordinator
# $AGENT_ROLE never decides a seat
reg adj-one "$REPO"; session adj-one
eq "env cannot make a seat" "$(AGENT_ROLE=coordinator "$ROLE_SH" role)" unroled
reg coord-one "$ROLES/coordinator"; session coord-one
eq "env cannot unscope a seat" "$(AGENT_ROLE=worker "$ROLE_SH" role)" coordinator
# a role file seats a session with no folder, and a folder that disagrees with it is undecidable
reg role-one "$REPO"; session role-one
mkdir -p "$HATCHERY_STATE/roles"; printf 'strategist\n' > "$HATCHERY_STATE/roles/role-one"
eq "role file seats" "$("$ROLE_SH" role)" strategist
r "$STAR" COORD c-4 t; eq "role-file seat vs COORD rc" "$rc" 1
printf 'coordinator\n' > "$HATCHERY_STATE/roles/coord-one"; session coord-one
eq "folder and role file agree" "$("$ROLE_SH" role)" coordinator
printf 'strategist\n' > "$HATCHERY_STATE/roles/coord-one"
eq "folder and role file disagree" "$("$ROLE_SH" role)" unknown
r "$STAR" COORD c-5 t; eq "disagreement refuses rc" "$rc" 1; has "disagreement msg" "$out" "cannot tell which seat"
printf 'adjutant\n' > "$HATCHERY_STATE/roles/coord-one"; eq "junk role file" "$("$ROLE_SH" role)" unknown
rm -f "$HATCHERY_STATE/roles/coord-one"; ln -s "$ROOT/elsewhere" "$HATCHERY_STATE/roles/coord-one"; eq "symlinked role file" "$("$ROLE_SH" role)" unknown
rm -f "$HATCHERY_STATE/roles/coord-one"
# a broken registry entry or an invalid conf is undecidable, not silence
printf 'not json' > "$SD/coord-one.json"; eq "broken registry" "$("$ROLE_SH" role)" unknown
reg coord-one "$ROLES/coordinator"
printf "FOO='x'\n" > "$REPO/agents/seats.conf"; eq "invalid conf" "$("$ROLE_SH" role)" unknown
r "$STAR" COORD c-6 t; eq "invalid conf refuses rc" "$rc" 1
eq "invalid conf verdict" "$("$ROLE_SH" conf | cut -d' ' -f1)" invalid
# the switch off: only a role file can seat
rm -f "$REPO/agents/seats.conf"; eq "switch off verdict" "$("$ROLE_SH" conf)" off
eq "switch off, folder alone is silent" "$("$ROLE_SH" role)" unroled
printf 'coordinator\n' > "$HATCHERY_STATE/roles/coord-one"; eq "switch off, role file seats" "$("$ROLE_SH" role)" coordinator
# no registry entry: the process's own folder decides
printf "ROLES_DIR='%s'\n" "$ROLES" > "$REPO/agents/seats.conf"; rm -f "$HATCHERY_STATE/roles/coord-one" "$SD/coord-one.json"
eq "no registry, own folder" "$(cd "$ROLES/coordinator" && "$ROLE_SH" role)" coordinator
eq "no registry, elsewhere" "$(cd "$ROOT" && "$ROLE_SH" role)" unroled
# the process tree: a /proc comm with spaces and parentheses does not break the walk
session adj-one
eq "sid from tree" "$("$ROLE_SH" sid)" adj-one
eq "sid via a subshell chain" "$( ( ( "$ROLE_SH" sid ) ) )" adj-one
cp /bin/bash "$ROOT/b (x y)"
eq "sid through a comm with spaces and parentheses" "$("$ROOT/b (x y)" -c '"$0" sid; true' "$ROLE_SH")" adj-one

# --- the file never sources or evals conf, never prints a token
src="$(cat "$STAR" "$ROLE_SH")"
hasnot "no eval" "$src" "eval "
case "$src" in *'source '*|*'. "$REPO'*|*'. "$conf'*) bad "sources a conf file" ;; *) ok ;; esac

echo "test_star: $pass passed, $fail failed"
[ "$fail" = 0 ]
