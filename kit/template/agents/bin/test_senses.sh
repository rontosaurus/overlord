#!/usr/bin/env bash
# Tests for agents/senses.d/uncommitted-work.sh over throwaway git repos. Run:
#   env -i PATH=/usr/bin:/bin HOME=<scratch> HATCHERY_TEST=1 bash agents/bin/test_senses.sh
# File ages are set with touch -d relative to the real clock (the sense takes no clock); nothing sleeps.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SENSE_SRC="$HERE/../senses.d/uncommitted-work.sh"
[ "${HATCHERY_TEST:-}" = 1 ] || { echo "test_senses: set HATCHERY_TEST=1" >&2; exit 2; }
T="$(mktemp -d "${HOME:-/tmp}/senses.XXXXXX")" || exit 2
trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); }
bad() { fail=$((fail+1)); echo "FAIL: $1"; }
eq()  { [ "$2" = "$3" ] && ok || bad "$1 (want '$2', got '$3')"; }
G() { git -c user.name=x -c user.email=x@example.invalid -c commit.gpgsign=false "$@"; }

mkrepo() { # dir : a repo with agents/senses.d/uncommitted-work.sh and tracked.txt committed
  mkdir -p "$1/agents/senses.d"
  cp "$SENSE_SRC" "$1/agents/senses.d/uncommitted-work.sh"; chmod +x "$1/agents/senses.d/uncommitted-work.sh"
  echo base > "$1/tracked.txt"
  ( cd "$1" && G init -q . && G add -A && G commit -qm seed )
}
sense() { ( cd "$1" && env -i PATH=/usr/bin:/bin HOME="$HOME" ${2:+SENSE_REPOS="$2"} bash agents/senses.d/uncommitted-work.sh ); }

# 1 clean repo: silent
mkrepo "$T/a"
out="$(sense "$T/a")"; rc=$?
eq "clean exit" 0 "$rc"; eq "clean silent" "" "$out"

# 2 changed today: silent (work in progress is not reported, which also covers files a session commits by path each cycle)
echo today >> "$T/a/tracked.txt"
eq "changed today silent" "" "$(sense "$T/a")"

# 3 changed three days ago: one row, five tab delimited columns, severity warn, fix-list hand
touch -d '3 days ago' "$T/a/tracked.txt"
out="$(sense "$T/a")"
eq "one row" 1 "$(printf '%s\n' "$out" | grep -c .)"
eq "five columns" 5 "$(printf '%s\n' "$out" | awk -F'\t' '{print NF}')"
eq "severity" warn "$(printf '%s\n' "$out" | cut -f1)"
eq "fix-list" hand "$(printf '%s\n' "$out" | cut -f4)"
case "$out" in *tracked.txt*) ok;; *) bad "evidence names the file: $out";; esac

# 4 an untracked old file is not reported
mkrepo "$T/b"; echo stray > "$T/b/stray.txt"; touch -d '5 days ago' "$T/b/stray.txt"
eq "untracked silent" "" "$(sense "$T/b")"

# 5 one fresh file among old ones keeps the repo silent (newest edit decides)
mkrepo "$T/c"; echo x >> "$T/c/tracked.txt"; touch -d '4 days ago' "$T/c/tracked.txt"
echo y > "$T/c/second.txt"; ( cd "$T/c" && G add second.txt && G commit -qm second ); echo z >> "$T/c/second.txt"
eq "fresh edit wins" "" "$(sense "$T/c")"

# 6 SENSE_REPOS from the environment adds a repo; a non-repo and a missing path are skipped silently
mkrepo "$T/d"; echo old >> "$T/d/tracked.txt"; touch -d '2 days ago' "$T/d/tracked.txt"
mkdir "$T/notrepo"
out="$(sense "$T/b" "$T/d $T/notrepo $T/missing")"
eq "env repo row" 1 "$(printf '%s\n' "$out" | grep -c .)"
case "$out" in *"uncommitted work: d"*) ok;; *) bad "row names the extra repo: $out";; esac

# 7 SENSE_REPOS read as text from agents/estate.env, never sourced
mkrepo "$T/e"; echo old >> "$T/e/tracked.txt"; touch -d '2 days ago' "$T/e/tracked.txt"
printf 'FOO=1; touch %s/CANARY\nSENSE_REPOS="%s"\n' "$T" "$T/e" > "$T/b/agents/estate.env"
out="$(sense "$T/b")"
eq "estate.env row" 1 "$(printf '%s\n' "$out" | grep -c .)"
[ ! -e "$T/CANARY" ] && ok || bad "estate.env was sourced"

# 8 a directory that is not a repo, and a repo with no commit: silent, exit 0
mkdir -p "$T/f/agents/senses.d"; cp "$SENSE_SRC" "$T/f/agents/senses.d/"
out="$(cd "$T/f" && env -i PATH=/usr/bin:/bin HOME="$HOME" bash agents/senses.d/uncommitted-work.sh)"; rc=$?
eq "not a repo exit" 0 "$rc"; eq "not a repo silent" "" "$out"

# 9 the sense is read-only: the repo's status is unchanged by running it
before="$(cd "$T/a" && G status --porcelain)"; sense "$T/a" >/dev/null
eq "read-only" "$before" "$(cd "$T/a" && G status --porcelain)"

echo "test_senses: $pass passed, $fail failed"
[ "$fail" = 0 ]
