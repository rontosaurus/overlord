#!/usr/bin/env bash
# test_seats.sh - seats status / seats init, and the agents/seats.conf grammar (interface 8) as seen by BOTH parsers: seats (python) and
# lib/role.sh (bash). Fixture repo, fixture registry, fake CLI sessions folder, fake role state. No model, no network, no sleep.
# Run as: env -i PATH=/usr/bin:/bin HOME=<scratch> HATCHERY_TEST=1 bash test_seats.sh
set -u
[ "${HATCHERY_TEST:-}" = 1 ] || { echo "test_seats: set HATCHERY_TEST=1" >&2; exit 2; }
HERE="$(cd "$(dirname "$0")" && pwd)"
SEATS="$HERE/seats"; ROLE_SH="$HERE/../lib/role.sh"; TEMPLATE="$HERE/../seats"
[ -n "${HOME:-}" ] || { echo "test_seats: HOME must be a scratch folder" >&2; exit 2; }
ROOT="$(mktemp -d "$HOME/seats-test.XXXXXX")" || exit 2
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
r() { out="$("$@" 2>&1)"; rc=$?; }
session() { printf '{"sessionId":"%s"}\n' "$1" > "$CLI/$$.json"; }
DAY="$(date +%F)"
deadpid=4000000; while [ -e "/proc/$deadpid" ]; do deadpid=$((deadpid+1)); done

n=0
fresh() {
  n=$((n+1)); REPO="$ROOT/work$n/repo"; ROLES="$ROOT/work$n/roles"; SD="$REPO/agents/state/sessions"
  mkdir -p "$SD" "$REPO/agents/seats" "$ROLES"; cp -R "$TEMPLATE/roles" "$REPO/agents/seats/"
  export AGENTS_REPO="$REPO"; rm -rf "$HATCHERY_STATE"; mkdir -p "$HATCHERY_STATE/roles"
  printf "ROLES_DIR='%s'\n" "$ROLES" > "$REPO/agents/seats.conf"; session adj-one
}
reg() { printf '{"session_id":"%s","cwd":"%s","pid":%s,"role":"interactive"}\n' "$1" "$2" "${3:-$$}" > "$SD/$1.json"; }
star() { printf '%s\t%s\t%s\t%s\n' "$2" "$3" "$4" "${5:-1}" > "$SD/star-$1"; }
rolef() { printf '%s\n' "$2" > "$HATCHERY_STATE/roles/$1"; }
snap() { find "$REPO" "$HATCHERY_STATE" -printf '%p %T@ %s\n' | sort | md5sum; }

# --- AGENTS_REPO, usage, the session
fresh
r env -u AGENTS_REPO "$SEATS" status; eq "no repo rc" "$rc" 2; has "no repo msg" "$out" AGENTS_REPO
r env -u AGENTS_REPO "$SEATS" init; eq "init no repo rc" "$rc" 2
r env AGENTS_REPO=rel "$SEATS" status; eq "relative repo rc" "$rc" 2
r "$SEATS"; eq "no args rc" "$rc" 2
r "$SEATS" status --bogus; eq "bad option rc" "$rc" 2
r "$SEATS" status --json --json; eq "doubled option rc" "$rc" 2
r "$SEATS" init extra; eq "init arg rc" "$rc" 2
rm -f "$CLI/$$.json"
r "$SEATS" status; eq "no session rc" "$rc" 4; has "degrade sentence" "$out" "this stage needs the desktop app's session tools"
has "degrade names coordinate" "$out" "or use coordinate, which needs neither"
session adj-one
r env -u HATCHERY_TEST "$SEATS" status; eq "override ignored without the flag rc" "$rc" 4
rm -f "$CLI/$$.json"; r "$SEATS" status; eq "no session before the switch (off conf)" "$rc" 4
rm -f "$REPO/agents/seats.conf"; r "$SEATS" status; eq "no session, switch off, still 4" "$rc" 4
session adj-one

# --- the switch
fresh; rm -f "$REPO/agents/seats.conf"
r "$SEATS" status; eq "switch off rc" "$rc" 5; has "switch off msg" "$out" "seats: off"
eq "role.sh agrees: off" "$("$ROLE_SH" conf)" off
fresh
printf "FOO='x'\n" > "$REPO/agents/seats.conf"; r "$SEATS" status; eq "invalid conf rc" "$rc" 5; has "invalid conf msg" "$out" "not KEY='value'"
# jq missing with the switch on: every session would be denied, status says why (PATH has python3 only)
fresh; mkdir -p "$ROOT/nojq"; ln -s /usr/bin/python3 "$ROOT/nojq/python3"
r env PATH="$ROOT/nojq" /usr/bin/python3 "$SEATS" status; eq "no jq rc" "$rc" 5; has "no jq msg" "$out" "jq is not installed"

# --- the conf grammar, one verdict from each parser (interface 8). Content is printf-formatted; V = valid, I = invalid.
fresh
GROLES="$ROOT/groles"; PARENT="$(dirname "$REPO")"
gcase() {   # name expected content
  printf "$3" > "$REPO/agents/seats.conf"
  r "$SEATS" status; local sv=valid; [ "$rc" = 5 ] && sv=invalid
  local rv; rv="$("$ROLE_SH" conf | cut -d' ' -f1)"
  [ "$sv" = "$2" ] && ok || bad "grammar $1: seats says $sv, want $2 ($out)"
  [ "$rv" = "$2" ] && ok || bad "grammar $1: role.sh says $rv, want $2"
}
gcase "empty file" valid ''
gcase "blank and comment lines" valid '\n# a comment\n\n\n'
gcase "ROLES_DIR only" valid "ROLES_DIR='$GROLES'\n"
gcase "SECRET_PATHS_EXTRA only" valid "SECRET_PATHS_EXTRA='/a/b|/c/d'\n"
gcase "both keys" valid "ROLES_DIR='$GROLES'\nSECRET_PATHS_EXTRA=''\n"
gcase "empty extra" valid "SECRET_PATHS_EXTRA=''\n"
gcase "no trailing newline" valid "ROLES_DIR='$GROLES'"
gcase "comment between keys" valid "ROLES_DIR='$GROLES'\n# why\nSECRET_PATHS_EXTRA='/x'\n"
gcase "dotdot that leaves the repo" valid "ROLES_DIR='$REPO/../elsewhere'\n"
gcase "value with spaces and a pipe" valid "SECRET_PATHS_EXTRA='/a b|/c;d \$x'\n"
gcase "unknown key" invalid "FOO='x'\n"
gcase "lowercase key" invalid "roles_dir='$GROLES'\n"
gcase "unquoted value" invalid "ROLES_DIR=$GROLES\n"
gcase "double quotes" invalid "ROLES_DIR=\"$GROLES\"\n"
gcase "no value" invalid "ROLES_DIR=\n"
gcase "trailing text after the quote" invalid "ROLES_DIR='$GROLES' # c\n"
gcase "a quote inside the value" invalid "ROLES_DIR='/a'b'\n"
gcase "leading space" invalid " ROLES_DIR='$GROLES'\n"
gcase "indented comment" invalid "  # not at column zero\n"
gcase "space around =" invalid "ROLES_DIR = '$GROLES'\n"
gcase "export prefix" invalid "export ROLES_DIR='$GROLES'\n"
gcase "command substitution unquoted" invalid 'ROLES_DIR=$(id)\n'
gcase "duplicate ROLES_DIR" invalid "ROLES_DIR='$GROLES'\nROLES_DIR='$GROLES'\n"
gcase "duplicate extra" invalid "SECRET_PATHS_EXTRA='a'\nSECRET_PATHS_EXTRA='b'\n"
gcase "relative ROLES_DIR" invalid "ROLES_DIR='roles'\n"
gcase "empty ROLES_DIR" invalid "ROLES_DIR=''\n"
gcase "ROLES_DIR equals the repo" invalid "ROLES_DIR='$REPO'\n"
gcase "ROLES_DIR inside the repo" invalid "ROLES_DIR='$REPO/roles'\n"
gcase "ROLES_DIR contains the repo" invalid "ROLES_DIR='$PARENT'\n"
gcase "ROLES_DIR is the root" invalid "ROLES_DIR='/'\n"
gcase "dotdot back into the repo" invalid "ROLES_DIR='$REPO/../repo/x'\n"
gcase "whitespace-only line" invalid "\n   \n"
gcase "tab-only line" invalid "\t\n"
gcase "empty line among keys" valid "ROLES_DIR='$GROLES'\n\nSECRET_PATHS_EXTRA=''\n"
gcase "CRLF blank line" invalid "\r\n"
gcase "CRLF line ending" invalid "ROLES_DIR='$GROLES'\r\n"
gcase "NUL byte" invalid "ROLES_DIR='$GROLES'\n\\0\n"
ln -s "$REPO" "$ROOT/link-into-repo"
gcase "symlink into the repo" invalid "ROLES_DIR='$ROOT/link-into-repo/sub'\n"
# the conf as a directory, and unreadable
rm -f "$REPO/agents/seats.conf"; mkdir "$REPO/agents/seats.conf"
r "$SEATS" status; eq "conf is a directory: seats" "$rc" 5; eq "conf is a directory: role.sh" "$("$ROLE_SH" conf | cut -d' ' -f1)" invalid
rmdir "$REPO/agents/seats.conf"
if [ "$(id -u)" != 0 ]; then
  printf "ROLES_DIR='%s'\n" "$GROLES" > "$REPO/agents/seats.conf"; chmod 000 "$REPO/agents/seats.conf"
  r "$SEATS" status; eq "unreadable conf: seats" "$rc" 5; eq "unreadable conf: role.sh" "$("$ROLE_SH" conf | cut -d' ' -f1)" invalid
  chmod 600 "$REPO/agents/seats.conf"
fi
# ROLES_DIR default: <parent of the repo>/<repo name>-roles; the resolved value is what role.sh reports
: > "$REPO/agents/seats.conf"
eq "default ROLES_DIR" "$("$ROLE_SH" conf)" "valid $(cd "$REPO" && pwd -P | xargs dirname)/repo-roles"
printf "ROLES_DIR='%s'\n" "$GROLES" > "$REPO/agents/seats.conf"; eq "explicit ROLES_DIR" "$("$ROLE_SH" conf)" "valid $GROLES"
# a trailing slash and a dotted path normalise to the same folder
printf "ROLES_DIR='%s/./sub/'\n" "$GROLES" > "$REPO/agents/seats.conf"; eq "normalised ROLES_DIR" "$("$ROLE_SH" conf)" "valid $GROLES/sub"

# --- status: ABSENT
fresh
r "$SEATS" status; eq "both absent rc" "$rc" 1
has "coordinator absent" "$out" "coordinator: ABSENT - open it: create_session(cwd=$ROLES/coordinator, title=\"* COORD - $DAY\""
has "strategist absent" "$out" "strategist: ABSENT - open it: create_session(cwd=$ROLES/strategist, title=\"* STRAT - $DAY\""
has "prompt names the repo prompt" "$out" "$REPO/agents/prompts/coordinator.md"
has "no working folder, no seat" "$out" "must accept a working folder"
hasnot "no model id printed" "$out" "claude-opus"; hasnot "no model name printed" "$out" "claude-sonnet"
# --- DEAD: empty field 3, junk field 3, no registry entry, dead pid, started elsewhere
fresh; star COORD c-1 "* COORD - x" ""
r "$SEATS" status; has "empty field 3" "$out" "coordinator: DEAD - star-COORD has no CLI session id"; eq "dead rc" "$rc" 1
star COORD c-1 t "../../etc/x"; r "$SEATS" status; has "junk field 3" "$out" "field 3 is not a session id"
star COORD c-1 t coord-one; r "$SEATS" status; has "no registry" "$out" "no registry entry carries that session"
reg coord-one "$ROLES/coordinator" "$deadpid"; r "$SEATS" status; has "dead pid" "$out" "its process is gone"
reg coord-one "$ROOT/elsewhere"; r "$SEATS" status; has "started elsewhere" "$out" "was not started in the coordinator folder"
printf '{"session_id":"someone-else","cwd":"%s","pid":%s}\n' "$ROLES/coordinator" "$$" > "$SD/coord-one.json"
r "$SEATS" status; has "registry entry that names another session" "$out" "no registry entry carries that session"
printf '{"session_id":"coord-one","cwd":"%s","pid":"%s"}\n' "$ROLES/coordinator" "$$" > "$SD/coord-one.json"
r "$SEATS" status; has "pid as a string is not a pid" "$out" "its process is gone"
# star/registry text is untrusted: an escape sequence in a cwd or title is never printed
reg coord-one "$(printf '/x\033[31m')"; star COORD c-1 "$(printf 'evil\033[31m')" coord-one; r "$SEATS" status; hasnot "no escape char" "$out" "$(printf '\033')"
# --- PENDING: a live session up in the folder that nothing claims yet
fresh; reg coord-one "$ROLES/coordinator"
r "$SEATS" status; has "pending, no star" "$out" "coordinator: PENDING (coor"; has "pending says wait" "$out" "do not open a second one"; eq "pending + absent rc" "$rc" 1
reg strat-one "$ROLES/strategist/sub"
r "$SEATS" status; eq "both pending rc" "$rc" 2; hasnot "pending prints no create args" "$out" "create_session"
rolef coord-one coordinator; r "$SEATS" status; has "claimed, not starred is still pending" "$out" "coordinator: PENDING"
star COORD c-1 "* COORD - x" coord-one; rolef coord-one strategist
r "$SEATS" status; has "starred but wrong role file is pending" "$out" "coordinator: PENDING (coor"
printf 'strategist\n' > "$HATCHERY_STATE/roles/coord-one"; : > "$HATCHERY_STATE/roles/strat-one"
r "$SEATS" status; has "empty role file is not a claim" "$out" "strategist: PENDING"
# --- open
fresh; reg coord-one "$ROLES/coordinator"; reg strat-one "$ROLES/strategist"
star ADJ a-1 "* ADJ - x" adj-cli; star COORD c-1 "* COORD - x" coord-one; star STRAT s-1 "* STRAT - x" strat-one; rolef coord-one coordinator; rolef strat-one strategist
r "$SEATS" status; eq "both open rc" "$rc" 0
has "coordinator open" "$out" "coordinator: open - sid coord-on - claimed "; has "strategist open" "$out" "strategist: open - sid strat-on - claimed "
r "$SEATS" status --json; eq "json rc" "$rc" 0
eq "json states" "$(printf '%s' "$out" | python3 -c 'import json,sys;print(",".join(x["role"]+"="+x["state"] for x in json.load(sys.stdin)))')" "coordinator=open,strategist=open"
# one open, one DEAD: rc 1 and the open one is not reopened
printf 'strat-one\n' > /dev/null; reg strat-one "$ROLES/strategist" "$deadpid"
r "$SEATS" status; eq "one dead rc" "$rc" 1; has "still open" "$out" "coordinator: open"; has "dead one" "$out" "strategist: DEAD"
# --- the adjutant star: missing or empty field 3 warns (stderr; status text and exit code unchanged), a live one does not
fresh; reg coord-one "$ROLES/coordinator"; reg strat-one "$ROLES/strategist"
star COORD c-1 "* COORD - x" coord-one; star STRAT s-1 "* STRAT - x" strat-one; rolef coord-one coordinator; rolef strat-one strategist
rm -f "$SD/star-ADJ"; r "$SEATS" status; eq "no star-ADJ: rc unchanged" "$rc" 0; has "no star-ADJ warns" "$out" "warning - star-ADJ is missing"
star ADJ a-1 "* ADJ - x" ""; r "$SEATS" status; has "star-ADJ with empty field 3 warns" "$out" "star-ADJ is present but has an empty field 3"
star ADJ a-1 "* ADJ - x" adj-cli; r "$SEATS" status; hasnot "live star-ADJ: no warning" "$out" "warning"
rm -f "$SD/star-ADJ"; r "$SEATS" status --json; has "json mode still warns" "$out" "warning - star-ADJ"
# --- read-only
fresh; reg coord-one "$ROLES/coordinator"; star COORD c-1 t coord-one
before="$(snap)"; r "$SEATS" status; "$SEATS" status --json >/dev/null 2>&1; after="$(snap)"; eq "status writes nothing" "$after" "$before"

# --- init
fresh; rm -f "$CLI/$$.json"
r "$SEATS" init; eq "init rc" "$rc" 0; has "init says created" "$out" "created $ROLES/coordinator/CLAUDE.md"
for role in coordinator strategist; do
  eq "init copied $role" "$(cmp "$ROLES/$role/CLAUDE.md" "$TEMPLATE/roles/$role/CLAUDE.md" && echo same)" same
done
echo "owner edit" >> "$ROLES/coordinator/CLAUDE.md"; before="$(cat "$ROLES/coordinator/CLAUDE.md")"
r "$SEATS" init; eq "init twice rc" "$rc" 0; has "init leaves an existing file" "$out" "exists - left as it is"; eq "owner's edit kept" "$(cat "$ROLES/coordinator/CLAUDE.md")" "$before"
fresh; rm -rf "$ROLES"; ln -s "$ROOT/sink" "$ROLES"; mkdir -p "$ROOT/sink"
r "$SEATS" init; eq "ROLES_DIR itself a symlink is followed only by the conf's realpath" "$rc" 0
fresh; mkdir -p "$ROOT/sink2"; ln -s "$ROOT/sink2" "$ROLES/coordinator"
r "$SEATS" init; eq "role folder symlink refused rc" "$rc" 1; has "role folder symlink msg" "$out" "symlink"
eq "nothing written through the link" "$(ls "$ROOT/sink2" | wc -l | tr -d ' ')" 0
fresh; rm -rf "$REPO/agents/seats/roles/strategist"
r "$SEATS" init; eq "missing template rc" "$rc" 1; has "missing template msg" "$out" "is missing"
fresh; rm -f "$REPO/agents/seats.conf"; r "$SEATS" init; eq "init, switch off rc" "$rc" 5
fresh; printf "ROLES_DIR='%s/in'\n" "$REPO" > "$REPO/agents/seats.conf"; r "$SEATS" init; eq "init, ROLES_DIR in the repo rc" "$rc" 5
eq "init created nothing in the repo" "$(ls "$REPO" | grep -c '^in$')" 0
fresh; : > "$REPO/agents/seats.conf"; r "$SEATS" init; eq "init, default ROLES_DIR rc" "$rc" 0; [ -f "$(dirname "$REPO")/repo-roles/coordinator/CLAUDE.md" ] && ok || bad "default ROLES_DIR not created"
# the role files carry the instructions the design names
has "coordinator file" "$(cat "$TEMPLATE/roles/coordinator/CLAUDE.md")" "Live session"
has "strategist file" "$(cat "$TEMPLATE/roles/strategist/CLAUDE.md")" "Live session"

# --- the source never evaluates the conf
hasnot "no eval/exec in seats" "$(cat "$SEATS")" "eval("
hasnot "no subprocess in seats" "$(cat "$SEATS")" "subprocess"

echo "test_seats: $pass passed, $fail failed"
[ "$fail" = 0 ]
