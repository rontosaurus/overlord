#!/usr/bin/env bash
# test_handoff.sh - handoff (new, close, list, lint, answered) and lib/handoff.py, over throwaway git repos, including the Expansion round
# trip: `handoff new --ask`, a coordinator run (a STUB claude executable) appends a `## View` to the ask, the ask is committed,
# `handoff answered` prints `answered`.
# Run as: env -i PATH=/usr/bin:/bin HOME=<scratch> HATCHERY_TEST=1 bash test_handoff.sh
# No model, no network, no sleep. The real home folder and CLI sessions folder are never read.
set -u
[ "${HATCHERY_TEST:-}" = 1 ] || { echo "test_handoff: set HATCHERY_TEST=1" >&2; exit 2; }
HERE="$(cd "$(dirname "$0")" && pwd)"
HANDOFF="$HERE/handoff"; STAR="$HERE/star"; COORD="$HERE/coordinate"; TEMPLATE="$HERE/../seats"
[ -n "${HOME:-}" ] || { echo "test_handoff: HOME must be a scratch folder" >&2; exit 2; }
ROOT="$(mktemp -d "$HOME/handoff-test.XXXXXX")" || exit 2
trap 'rm -rf "$ROOT"' EXIT
export HOME="$ROOT/home"; mkdir -p "$HOME"
CLI="$ROOT/cli"; mkdir -p "$CLI"
export HATCHERY_SESSIONS_DIR="$CLI" HATCHERY_STATE="$ROOT/state"
export GIT_AUTHOR_NAME=x GIT_AUTHOR_EMAIL=x@example.invalid GIT_COMMITTER_NAME=x GIT_COMMITTER_EMAIL=x@example.invalid GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
pass=0; fail=0
ok() { pass=$((pass+1)); }
bad() { fail=$((fail+1)); echo "FAIL: $1"; }
eq() { [ "$2" = "$3" ] && ok || bad "$1: got [$2] want [$3]"; }
has() { case "$2" in *"$3"*) ok ;; *) bad "$1: [$2] lacks [$3]" ;; esac; }
hasnot() { case "$2" in *"$3"*) bad "$1: [$2] contains [$3]" ;; *) ok ;; esac; }
r() { out="$("$@" 2>&1)"; rc=$?; }
session() { printf '{"sessionId":"%s"}\n' "$1" > "$CLI/$$.json"; }
g() { git -C "$REPO" "$@"; }
TAB=$'\t'
DAY="$(date +%F)"
ASKNAME="$DAY-1-fixture-question.md"; ASKREL="agents/state/asks/$ASKNAME"
mkstub() {
  cat > "$ROOT/claude" <<'EOF'
#!/usr/bin/env bash
ask="$(printf '%s\n' "$2" | sed -n 's/^Ask file: //p')"; h="$(printf '%s\n' "$2" | sed -n 's/^View first line: //p')"
printf '\n## View stub-time\n%s\n- fact one - source: git log\nroute: adjutant\nheld back: nothing\n' "$h" >> "$ask"
printf '{"type":"result","subtype":"success","num_turns":2,"total_cost_usd":0.05,"duration_ms":1000}\n'
EOF
  chmod +x "$ROOT/claude"
}
mkstub; export HATCHERY_CLAUDE_BIN="$ROOT/claude"

n=0
fresh() {
  n=$((n+1)); REPO="$ROOT/r$n"; rm -rf "$HATCHERY_STATE"; mkdir -p "$REPO"
  g init -q -b main
  mkdir -p "$REPO/agents/state/asks" "$REPO/agents/state/handoffs" "$REPO/agents/state/sessions" "$REPO/agents/prompts"
  : > "$REPO/agents/state/asks/.keep"; : > "$REPO/agents/state/handoffs/.keep"
  printf 'MAIN_BRANCH=main\n' > "$REPO/agents/estate.env"
  printf "H1_PATTERNS='fixture-blocked-person|other-blocked'\n" > "$REPO/agents/guard.conf"
  printf '# Coordinator\nHEADLESS-INSTRUCTIONS\n' > "$REPO/agents/prompts/coordinator.md"
  printf '{"daily_usd": 10, "daily_turns": 200}\n' > "$REPO/agents/state/ceiling.json"
  printf 'agents/state/sessions/\nagents/state/runs/\nagents/state/costs.tsv\n' > "$REPO/.gitignore"
  echo base > "$REPO/README.txt"
  g add -A; g commit -qm init
  export AGENTS_REPO="$REPO"; session adj-one
  "$STAR" ADJ adj-id "* ADJ - day" >/dev/null
}
mkask() { printf '# Ask\nWhat is open?\n' > "$REPO/agents/state/asks/${1:-$ASKNAME}"; g add -A; g commit -qm "ask ${1:-$ASKNAME}"; }
hnew() { printf 'the owner said this\nin two lines\n' | "$HANDOFF" new --words - --what "do the thing" --oob "touch nothing else" "$@"; }

# --- AGENTS_REPO, usage
fresh
r env -u AGENTS_REPO "$HANDOFF" list; eq "no repo rc" "$rc" 2; has "no repo msg" "$out" AGENTS_REPO
r "$HANDOFF"; eq "no command rc" "$rc" 2
r "$HANDOFF" bogus; eq "unknown command rc" "$rc" 2
r "$HANDOFF" list extra; eq "list arg rc" "$rc" 2
r "$HANDOFF" answered; eq "answered no arg rc" "$rc" 2
r "$HANDOFF" new --topic x --go y slug; eq "cut options rc" "$rc" 2

# --- no session: new and close exit 4 with the sentence; list, lint, answered need none
rm -f "$CLI/$$.json"
r hnew slug-a; eq "new no session rc" "$rc" 4; has "degrade sentence" "$out" "this stage needs the desktop app's session tools"; has "degrade names coordinate" "$out" "or use coordinate, which needs neither"
eq "no handoff written" "$(ls "$REPO/agents/state/handoffs" | grep -c '\.md$')" 0
r "$HANDOFF" close "agents/state/handoffs/$DAY-1-x.md"; eq "close no session rc" "$rc" 4
r "$HANDOFF" list; eq "list needs no session" "$rc" 0
r "$HANDOFF" lint README.txt; eq "lint needs no session" "$rc" 0
r "$HANDOFF" answered "agents/state/handoffs/$DAY-1-x.md"; eq "answered needs no session (not answered, rc 1)" "$rc" 1
session adj-one
r env -u HATCHERY_TEST "$HANDOFF" new --words - --what w --oob o slug-a </dev/null; eq "override ignored without the flag rc" "$rc" 4
eq "the command line cannot supply a session" "$(CLAUDE_SESSION_ID=adj-one AGENT_ROLE=adjutant env -u HATCHERY_TEST "$HANDOFF" new --words - --what w --oob o s </dev/null >/dev/null 2>&1; echo $?)" 4

# --- new: no star-ADJ
fresh; rm -f "$REPO/agents/state/sessions/star-ADJ"
r hnew slug-a; eq "no star rc" "$rc" 1; has "no star msg" "$out" "no usable star-ADJ"
printf 'bad id!\tt\tadj-one\t1\n' > "$REPO/agents/state/sessions/star-ADJ"; r hnew slug-a; eq "junk star rc" "$rc" 1
eq "no file without a star" "$(ls "$REPO/agents/state/handoffs" | grep -c '\.md$')" 0

# --- new: the file, the front matter, one commit of one path
fresh; mkask
echo staged > "$REPO/staged.txt"; g add staged.txt; echo more >> "$REPO/README.txt"; echo loose > "$REPO/untracked.txt"
r hnew --id fix-1 --ask "$ASKREL" slug-a; eq "new rc" "$rc" 0
H1REL="agents/state/handoffs/$DAY-1-slug-a.md"
eq "prints the path" "$(printf '%s\n' "$out" | sed -n 1p)" "$H1REL"
eq "front matter and body" "$(cat "$REPO/$H1REL")" "$(printf -- "---\nid: fix-1\nstatus: open\nfrom: adj-id\nask: %s\n---\n## Owner's words\nthe owner said this\nin two lines\n\n## What\ndo the thing\n\n## Out of bounds\ntouch nothing else" "$ASKREL")"
eq "commit subject" "$(g log -1 --format=%s)" "handoff: $DAY-1-slug-a.md"
eq "the commit holds exactly that file" "$(g show --name-only --format= HEAD)" "$H1REL"
eq "on main" "$(g symbolic-ref --short HEAD)" main
eq "an unrelated staged file stays staged" "$(g diff --cached --name-only)" staged.txt
eq "a dirty tracked file stays dirty" "$(g diff --name-only)" README.txt
has "pointer: no coordinator" "$out" "no coordinator live"; has "pointer: headless hint" "$out" "agents/bin/coordinate $ASKREL"
hasnot "no push attempted" "$(g remote)" "origin"
# numbering, review key order, no ask
r hnew --review design slug-a; eq "second same slug rc" "$rc" 0; eq "second number" "$(printf '%s\n' "$out" | sed -n 1p)" "agents/state/handoffs/$DAY-2-slug-a.md"
eq "key order with review, no ask" "$(sed -n '1,6p' "$REPO/agents/state/handoffs/$DAY-2-slug-a.md" | tr '\n' ' ')" "--- id: - status: open from: adj-id review: design --- "
r hnew --id Q-2.b slug-b; eq "third number" "$(printf '%s\n' "$out" | sed -n 1p)" "agents/state/handoffs/$DAY-3-slug-b.md"
# words from a file, verbatim, incl. markdown and a '---' line inside the words
printf 'line one\n---\n## not a heading change\n' > "$ROOT/words.txt"
r "$HANDOFF" new --words "$ROOT/words.txt" --what w --oob o slug-w; eq "words file rc" "$rc" 0
has "words verbatim" "$(cat "$REPO/agents/state/handoffs/$DAY-4-slug-w.md")" "$(printf 'line one\n---\n## not a heading change')"
# pointer with a live coordinator (field 3 set) and with a non-live star (field 3 empty); control characters never printed
printf 'coord-id\t%s\tcoord-cli\t1\n' "$(printf '* COORD - \033[31mred')" > "$REPO/agents/state/sessions/star-COORD"
r hnew slug-c; has "pointer: live coordinator" "$out" "send to * COORD - [31mred (coord-id): handoff ready: agents/state/handoffs/$DAY-5-slug-c.md"; hasnot "no escape char" "$out" "$(printf '\033')"
printf 'coord-id\t* COORD - x\t\t1\n' > "$REPO/agents/state/sessions/star-COORD"
r hnew slug-d; has "pointer: empty field 3 is not live" "$out" "no coordinator live"

# --- new: refusals leave no file and no commit
fresh; mkask; head="$(g rev-parse HEAD)"
refuse() { local name=$1; shift; r hnew "$@"; eq "refused: $name rc" "$rc" 2; }
refuse "empty slug"
refuse "uppercase slug" Slug
refuse "slash slug" a/b
refuse "dotdot slug" ../x
refuse "leading hyphen slug" -x
refuse "two slugs" a b
refuse "bad id" --id "a b" s
refuse "bad review" --review other s
refuse "ask outside asks" --ask agents/state/handoffs/.keep s
refuse "ask not an ask name" --ask agents/state/asks/.keep s
refuse "ask missing" --ask "agents/state/asks/$DAY-9-nope.md" s
refuse "ask with dotdot" --ask "agents/state/asks/../asks/sub/../$ASKNAME/../x" s
refuse "ask elsewhere" --ask "$ROOT/x.md" s
ln -s "$REPO/agents/state/asks/$ASKNAME" "$REPO/agents/state/asks/$DAY-2-link.md"; refuse "ask is a symlink" --ask "agents/state/asks/$DAY-2-link.md" s
refuse "unknown option" --bogus x s
r "$HANDOFF" new --words - --what w s </dev/null; eq "missing --oob rc" "$rc" 2
r "$HANDOFF" new --words - --what "" --oob o s </dev/null; eq "empty --what rc" "$rc" 2
r "$HANDOFF" new --words - --what w --oob o s < <(printf '  \n\n'); eq "blank words rc" "$rc" 2; has "blank words msg" "$out" "words are empty"
r "$HANDOFF" new --words "$ROOT/missing.txt" --what w --oob o s; eq "missing words file rc" "$rc" 2
ln -s "$ROOT/words.txt" "$ROOT/words-link.txt"; r "$HANDOFF" new --words "$ROOT/words-link.txt" --what w --oob o s; eq "words symlink rc" "$rc" 2
r "$HANDOFF" new --words - --what "a
---
b" --oob o s </dev/null; eq "bare --- line rc" "$rc" 2
r bash -c 'printf "%s\n" "hello fixture-blocked-person here" | "$0" new --words - --what w --oob o s' "$HANDOFF"; eq "H1 hit in words rc" "$rc" 2; has "H1 hit msg" "$out" "never-send list"
r "$HANDOFF" new --words - --what "see OTHER-BLOCKED" --oob o s </dev/null; eq "H1 hit in what rc (case-insensitive)" "$rc" 2
r "$HANDOFF" new --words - --what w --oob "x other-blocked" s </dev/null; eq "H1 hit in oob rc" "$rc" 2
printf 'fine words\n' > "$ROOT/w2.txt"
eq "no file after the refusals" "$(ls "$REPO/agents/state/handoffs" | grep -c '\.md$')" 0
eq "no commit after the refusals" "$(g rev-parse HEAD)" "$head"
# H1_PATTERNS empty or absent: nothing to check (documented); an uncompilable pattern fails closed
printf "H1_PATTERNS=''\n" > "$REPO/agents/guard.conf"; r bash -c 'printf "fixture-blocked-person\n" | "$0" new --words - --what w --oob o s' "$HANDOFF"; eq "empty H1_PATTERNS checks nothing" "$rc" 0
fresh; printf "H1_PATTERNS='(unclosed'\n" > "$REPO/agents/guard.conf"; r hnew s; eq "uncompilable H1_PATTERNS rc" "$rc" 2; has "uncompilable msg" "$out" "does not compile"
eq "uncompilable wrote nothing" "$(ls "$REPO/agents/state/handoffs" | grep -c '\.md$')" 0
fresh; rm -f "$REPO/agents/guard.conf"; r hnew s; eq "no guard.conf rc" "$rc" 0
# the branch: refuse when not on MAIN_BRANCH; MAIN_BRANCH read from estate.env
fresh; g checkout -q -b side; r hnew s; eq "not on main rc" "$rc" 1; has "not on main msg" "$out" "not on main"
eq "nothing committed on the side branch" "$(ls "$REPO/agents/state/handoffs" | grep -c '\.md$')" 0
printf 'MAIN_BRANCH=side\n' > "$REPO/agents/estate.env"; r hnew s; eq "MAIN_BRANCH=side rc" "$rc" 0; eq "committed on side" "$(g log -1 --format=%s)" "handoff: $DAY-1-s.md"
printf 'MAIN_BRANCH="../x"\n' > "$REPO/agents/estate.env"; r hnew t; eq "bad MAIN_BRANCH rc" "$rc" 2
fresh; rm -rf "$REPO/agents/state/handoffs"; mkdir "$ROOT/sink"; ln -s "$ROOT/sink" "$REPO/agents/state/handoffs"; r hnew s; eq "symlinked handoffs dir rc" "$rc" 1
eq "nothing written through the link" "$(ls "$ROOT/sink" | wc -l | tr -d ' ')" 0
# a commit that fails (a pre-commit hook) is reported, not hidden
fresh; mkdir -p "$REPO/.git/hooks"; printf '#!/bin/sh\nexit 1\n' > "$REPO/.git/hooks/pre-commit"; chmod +x "$REPO/.git/hooks/pre-commit"
r hnew s; eq "failed commit rc" "$rc" 1; has "failed commit msg" "$out" "NOT committed"

# --- a seat never authors a handoff (the registry says this session sits in a role folder)
fresh; ROLES="$ROOT/roles$n"; mkdir -p "$ROLES/coordinator" "$ROLES/strategist"
printf "ROLES_DIR='%s'\n" "$ROLES" > "$REPO/agents/seats.conf"
printf '{"session_id":"coord-one","cwd":"%s","pid":%s}\n' "$ROLES/coordinator" "$$" > "$REPO/agents/state/sessions/coord-one.json"; session coord-one
r hnew s; eq "coordinator new rc" "$rc" 1; has "coordinator new msg" "$out" "coordinator may not write handoffs"
mkask; session adj-one; hnew --ask "$ASKREL" s >/dev/null; session coord-one
r "$HANDOFF" close "agents/state/handoffs/$DAY-1-s.md"; eq "coordinator close rc" "$rc" 1
r "$HANDOFF" list; eq "coordinator may list" "$rc" 0; has "list shows it" "$out" "$DAY-1-s.md"
r "$HANDOFF" lint "agents/state/handoffs/$DAY-1-s.md"; eq "coordinator may lint" "$rc" 0
r "$HANDOFF" answered "agents/state/handoffs/$DAY-1-s.md"; eq "coordinator may ask answered (not yet, rc 1)" "$rc" 1
printf "FOO='x'\n" > "$REPO/agents/seats.conf"; session adj-one; r hnew s2; eq "invalid conf: cannot tell, refuses rc" "$rc" 1; has "invalid conf msg" "$out" "unknown may not write"
rm -f "$REPO/agents/seats.conf"

# --- list and close
fresh; mkask; hnew --id one --ask "$ASKREL" slug-a >/dev/null; hnew --id two slug-b >/dev/null
eq "list" "$("$HANDOFF" list)" "$(printf 'agents/state/handoffs/%s-1-slug-a.md\tone\t%s\nagents/state/handoffs/%s-2-slug-b.md\ttwo\t' "$DAY" "$ASKREL" "$DAY")"
r "$HANDOFF" close "agents/state/handoffs/$DAY-1-slug-a.md"; eq "close rc" "$rc" 0; has "close msg" "$out" "closed agents/state/handoffs/$DAY-1-slug-a.md"
eq "close commit subject" "$(g log -1 --format=%s)" "handoff closed: $DAY-1-slug-a"
eq "close commit holds one file" "$(g show --name-only --format= HEAD)" "agents/state/handoffs/$DAY-1-slug-a.md"
eq "status closed" "$(sed -n 3p "$REPO/agents/state/handoffs/$DAY-1-slug-a.md")" "status: closed"
eq "list drops it" "$("$HANDOFF" list | cut -f2)" two
r "$HANDOFF" close "agents/state/handoffs/$DAY-1-slug-a.md"; eq "close twice rc" "$rc" 1; has "close twice msg" "$out" "not open"
r "$HANDOFF" close "agents/state/handoffs/$DAY-8-nope.md"; eq "close missing rc" "$rc" 2
r "$HANDOFF" close "agents/state/asks/$ASKNAME"; eq "close outside handoffs rc" "$rc" 2
r "$HANDOFF" close "agents/state/handoffs/../asks/$ASKNAME"; eq "close dotdot rc" "$rc" 2
r "$HANDOFF" close; eq "close no arg rc" "$rc" 2
g checkout -q -b side; r "$HANDOFF" close "agents/state/handoffs/$DAY-2-slug-b.md"; eq "close off main rc" "$rc" 1; g checkout -q main
# a symlinked handoff is not a handoff
ln -s "$REPO/agents/state/handoffs/$DAY-2-slug-b.md" "$REPO/agents/state/handoffs/$DAY-7-link.md"
r "$HANDOFF" close "agents/state/handoffs/$DAY-7-link.md"; eq "close symlink rc" "$rc" 2
eq "list skips symlinks" "$("$HANDOFF" list | grep -c link)" 0

# --- lint
fresh
printf 'clean text\n' > "$REPO/clean.txt"; printf 'text with Fixture-Blocked-Person in it\n' > "$REPO/dirty.txt"
r "$HANDOFF" lint clean.txt; eq "lint clean rc" "$rc" 0
r "$HANDOFF" lint dirty.txt; eq "lint hit rc" "$rc" 2; has "lint hit msg" "$out" "dirty.txt"
r "$HANDOFF" lint clean.txt dirty.txt; eq "lint any hit rc" "$rc" 2
r bash -c 'printf "x other-blocked y" | "$0" lint -' "$HANDOFF"; eq "lint stdin hit rc" "$rc" 2; has "lint stdin label" "$out" "stdin"
r bash -c 'printf "fine" | "$0" lint -' "$HANDOFF"; eq "lint stdin clean rc" "$rc" 0
r "$HANDOFF" lint missing.txt; eq "lint missing rc" "$rc" 2
r "$HANDOFF" lint "$ROOT/words.txt"; eq "lint outside the repo rc" "$rc" 2
ln -s "$ROOT/words.txt" "$REPO/out-link.txt"; r "$HANDOFF" lint out-link.txt; eq "lint symlink out of the repo rc" "$rc" 2
( cd "$ROOT" && r "$HANDOFF" lint dirty.txt; eq "lint resolves against the repo, not the cwd" "$rc" 2 )
r "$HANDOFF" lint; eq "lint no arg rc" "$rc" 2
printf "H1_PATTERNS=\"double-quoted-name\"\n" > "$REPO/agents/guard.conf"; printf 'double-quoted-name\n' > "$REPO/q.txt"; r "$HANDOFF" lint q.txt; eq "double-quoted conf value rc" "$rc" 2
printf "H1_PATTERNS='from-estate-env'\n" > "$REPO/agents/estate.env"; rm "$REPO/agents/guard.conf"; printf 'from-estate-env\n' > "$REPO/e.txt"; r "$HANDOFF" lint e.txt; eq "estate.env value used" "$rc" 2
printf "H1_PATTERNS='from-guard'\n" > "$REPO/agents/guard.conf"; r "$HANDOFF" lint e.txt; eq "guard.conf overrides estate.env" "$rc" 0
# the conf is parsed, not sourced: a command in it is never run
printf "H1_PATTERNS='x'\ntouch %s/ran-it\n" "$ROOT" > "$REPO/agents/guard.conf"; "$HANDOFF" lint clean.txt >/dev/null 2>&1; [ ! -e "$ROOT/ran-it" ] && ok || bad "guard.conf was executed"

# --- answered: the committed-text check
fresh; mkask; hnew --ask "$ASKREL" slug-a >/dev/null
HF="agents/state/handoffs/$DAY-1-slug-a.md"
r "$HANDOFF" answered "$HF"; eq "no View yet rc" "$rc" 1; eq "no View yet: stdout" "$("$HANDOFF" answered "$HF" 2>/dev/null)" "not answered"
addview() { printf '%s\n' "$1" >> "$REPO/$ASKREL"; }
addview "## View stamp"; addview "handoff: $DAY-1-slug-a.md"; addview "- fact"
r "$HANDOFF" answered "$HF"; eq "uncommitted View does not count rc" "$rc" 1
g add -A; g commit -qm "view"
r "$HANDOFF" answered "$HF"; eq "committed View answers rc" "$rc" 0; eq "answered output" "$out" answered
r "$HANDOFF" answered "$ROOT/../x"; eq "bad handoff path rc" "$rc" 2
r "$HANDOFF" answered "agents/state/asks/$ASKNAME"; eq "an ask is not a handoff rc" "$rc" 2
r "$HANDOFF" answered "agents/state/handoffs/$DAY-9-nope.md"; eq "unknown handoff rc" "$rc" 1
# variants of the View line
setask() { printf '%b' "$1" > "$REPO/$ASKREL"; g add -A; g commit -qm v; }
chk() { r "$HANDOFF" answered "$HF"; eq "answered: $1" "$rc" "$2"; }
setask "# Ask\n## View a\nhandoff: $DAY-1-slug-a\n"; chk "name without .md" 0
setask "# Ask\n## View a\nhandoff: $DAY-1-slug-a.md   \n"; chk "trailing spaces" 0
setask "# Ask\n## View\nhandoff: $DAY-1-slug-a.md\n"; chk "bare heading" 0
setask "# Ask\n## View a\n\nhandoff: $DAY-1-slug-a.md\n"; chk "a blank line between is not the first line" 1
setask "# Ask\n## View a\n- fact\nhandoff: $DAY-1-slug-a.md\n"; chk "not the first line" 1
setask "# Ask\n## View a\nhandoff: $DAY-2-other.md\n"; chk "another handoff's name" 1
setask "# Ask\n## View a\nhandoff: $DAY-1-slug-a.md.bak\n"; chk "name with a suffix" 1
setask "# Ask\n## View a\n handoff: $DAY-1-slug-a.md\n"; chk "indented line" 1
setask "# Ask\n## Viewer\nhandoff: $DAY-1-slug-a.md\n"; chk "a different heading" 1
setask "# Ask\n### View\nhandoff: $DAY-1-slug-a.md\n"; chk "a deeper heading" 1
setask "# Ask\n\`\`\`\n## View a\nhandoff: $DAY-1-slug-a.md\n\`\`\`\n"; chk "inside a code fence" 1
setask "# Ask\n\`\`\`\ncode\n\`\`\`\n## View a\nhandoff: $DAY-1-slug-a.md\n"; chk "after a closed fence" 0
setask "# Ask\nhandoff: $DAY-1-slug-a.md\n## View a\n- fact\n"; chk "the line is before the heading" 1
setask "# Ask\n## View a\r\nhandoff: $DAY-1-slug-a.md\r\n"; chk "CRLF line endings" 0
setask "# Ask\n## View a\n- fact\n## View b\nhandoff: $DAY-1-slug-a.md\n"; chk "a second View answers" 0
setask "# Ask\n## View a\nhandoff: $DAY-1-slug-a.md\n"
# working-tree edits never count: tamper with the ask (a View for another name) and the handoff (another ask) without committing
printf '# Ask\n' > "$REPO/$ASKREL"; chk "tampered ask in the working tree" 0
g checkout -q -- "$ASKREL"
sed -i "s|^ask: .*|ask: agents/state/asks/$DAY-9-else.md|" "$REPO/$HF"; chk "tampered handoff in the working tree" 0
g checkout -q -- "$HF"
# the committed handoff itself is what is read
git_edit_handoff() { sed -i "s|^ask: .*|ask: $1|" "$REPO/$HF"; g add -A; g commit -qm h; }
git_edit_handoff "/$REPO/$ASKREL"; chk "absolute ask: path" 1
git_edit_handoff "agents/state/asks/../asks/$ASKNAME"; chk "dotdot ask: path" 1
git_edit_handoff "README.txt"; chk "ask: outside asks" 1
git_edit_handoff "agents/state/asks/$DAY-9-missing.md"; chk "ask: not in the tree" 1
git_edit_handoff ""; chk "empty ask:" 1
git_edit_handoff "$ASKREL"; chk "restored" 0
# a symlink in the tree is not an ask
g rm -q "$ASKREL"; ln -s ../../../README.txt "$REPO/$ASKREL"; printf '## View a\nhandoff: %s-1-slug-a.md\n' "$DAY" >> "$REPO/README.txt"; g add -A; g commit -qm sym
chk "ask committed as a symlink" 1
rm -f "$REPO/$ASKREL"; printf '# Ask\n## View a\nhandoff: %s-1-slug-a.md\n' "$DAY" > "$REPO/$ASKREL"; g add -A; g commit -qm back; chk "regular again" 0
# a repeated key in the front matter is refused, not guessed
sed -i "s|^status: open|ask: agents/state/asks/$DAY-9-x.md\nstatus: open|" "$REPO/$HF"; g add -A; g commit -qm dup
r "$HANDOFF" answered "$HF"; eq "duplicate ask key rc" "$rc" 1; [ "$out" != answered ] && ok || bad "duplicate key answered"
git -C "$REPO" revert --no-edit HEAD >/dev/null 2>&1; chk "after the revert" 0
# a handoff that is only in the working tree, or only on another branch
printf -- '---\nid: -\nstatus: open\nfrom: adj-id\nask: %s\n---\nbody\n' "$ASKREL" > "$REPO/agents/state/handoffs/$DAY-6-loose.md"
r "$HANDOFF" answered "agents/state/handoffs/$DAY-6-loose.md"; eq "uncommitted handoff rc" "$rc" 1
g checkout -q -b side; g add -A; g commit -qm loose; g checkout -q main
r "$HANDOFF" answered "agents/state/handoffs/$DAY-6-loose.md"; eq "handoff only on another branch rc" "$rc" 1
# handoff without ask:
printf -- '---\nid: -\nstatus: open\nfrom: adj-id\n---\nbody\n' > "$REPO/agents/state/handoffs/$DAY-5-noask.md"; g add -A; g commit -qm noask -q
r "$HANDOFF" answered "agents/state/handoffs/$DAY-5-noask.md"; eq "handoff with no ask: rc" "$rc" 1; has "no ask msg" "$out" "names no ask"
# the check is a read: it never writes
before="$(find "$REPO" -path "$REPO/.git" -prune -o -printf '%p %T@ %s\n' | sort | md5sum)"; "$HANDOFF" answered "$HF" >/dev/null 2>&1
eq "answered writes nothing" "$(find "$REPO" -path "$REPO/.git" -prune -o -printf '%p %T@ %s\n' | sort | md5sum)" "$before"

# --- the round trip of the stage's check: new --ask, a coordinator View on the ask (stub claude), commit, answered
fresh; mkask
r hnew --id round --ask "$ASKREL" round-trip; eq "round trip: new rc" "$rc" 0
RT="$(printf '%s\n' "$out" | sed -n 1p)"; eq "round trip: handoff path" "$RT" "agents/state/handoffs/$DAY-1-round-trip.md"
r "$HANDOFF" answered "$RT"; eq "round trip: not answered before the coordinator" "$rc" 1
r "$COORD" "$ASKREL"; eq "round trip: coordinate (stub) rc" "$rc" 0; has "round trip: coordinate msg" "$out" "View written"
eq "round trip: the View's first line names the handoff" "$(grep -A1 '^## View' "$REPO/$ASKREL" | sed -n 2p)" "handoff: $DAY-1-round-trip.md"
r "$HANDOFF" answered "$RT"; eq "round trip: still not answered until committed" "$rc" 1
g add -- "$ASKREL"; g commit -qm "coordinator view"
r "$HANDOFF" answered "$RT"; eq "round trip: answered rc" "$rc" 0; eq "round trip: prints answered" "$out" answered
r "$HANDOFF" close "$RT"; eq "round trip: close rc" "$rc" 0; eq "round trip: still answered after close" "$("$HANDOFF" answered "$RT")" answered

# --- the sources never evaluate a conf or a message
src="$(cat "$HANDOFF" "$HERE/../lib/handoff.py")"
hasnot "no eval" "$src" "eval "
hasnot "no push" "$src" "git push"
hasnot "no add -A" "$src" "add -A"

echo "test_handoff: $pass passed, $fail failed"
[ "$fail" = 0 ]
