#!/usr/bin/env bash
# test_coordinate.sh - coordinate: ask-path containment, --dry, the cap and argument refusals, a run against a STUB claude executable
# (HATCHERY_CLAUDE_BIN) that appends a `## View` to the ask file, the ledger row, restore-on-damage, the unattended ceiling.
# Run as: env -i PATH=/usr/bin:/bin HOME=<scratch> HATCHERY_TEST=1 bash test_coordinate.sh
# No model is ever called and nothing sleeps: the "claude" is a shell script in the scratch folder. No session resolves anywhere in this
# test (coordinate needs none).
set -u
[ "${HATCHERY_TEST:-}" = 1 ] || { echo "test_coordinate: set HATCHERY_TEST=1" >&2; exit 2; }
HERE="$(cd "$(dirname "$0")" && pwd)"
COORD="$HERE/coordinate"
[ -n "${HOME:-}" ] || { echo "test_coordinate: HOME must be a scratch folder" >&2; exit 2; }
ROOT="$(mktemp -d "$HOME/coordinate-test.XXXXXX")" || exit 2
trap 'rm -rf "$ROOT"' EXIT
export HOME="$ROOT/home"; mkdir -p "$HOME"
pass=0; fail=0
ok() { pass=$((pass+1)); }
bad() { fail=$((fail+1)); echo "FAIL: $1"; }
eq() { [ "$2" = "$3" ] && ok || bad "$1: got [$2] want [$3]"; }
has() { case "$2" in *"$3"*) ok ;; *) bad "$1: [$2] lacks [$3]" ;; esac; }
hasnot() { case "$2" in *"$3"*) bad "$1: [$2] contains [$3]" ;; *) ok ;; esac; }
r() { out="$("$@" 2>&1)"; rc=$?; }
TAB=$'\t'
DAY="$(date +%F)"
ASKNAME="$DAY-1-fixture-question.md"

# the stub (its modes swap/swapdamage/symswap/hardlink/dirswap/fifo/slowswap replace the file the way a rename-saving tool or an attacker would): records what it was given, then behaves as MODE says
STUBDIR="$ROOT/stub"; mkdir -p "$STUBDIR"
cat > "$STUBDIR/claude" <<'EOF'
#!/usr/bin/env bash
D="$(dirname "$0")/out"; mkdir -p "$D"
printf '%s\n' "$@" > "$D/argv"; pwd -P > "$D/cwd"; env | sort > "$D/env"
n=$(cat "$D/count" 2>/dev/null || echo 0); echo $((n+1)) > "$D/count"
prev=""; for a in "$@"; do [ "$prev" = --append-system-prompt-file ] && { cp "$a" "$D/sysprompt"; echo "$a" > "$D/sysfile"; }; prev=$a; done
ask="$(printf '%s\n' "$2" | sed -n 's/^Ask file: //p')"
h="$(printf '%s\n' "$2" | sed -n 's/^View first line: //p')"
mode="$(cat "$(dirname "$0")/mode" 2>/dev/null || echo ok)"
view() { printf '\n## View %s\n' "stub-time" >> "$1"; [ -z "$h" ] || echo "$h" >> "$1"; printf -- '- fact one - source: git log\nroute: adjutant\nheld back: nothing\n' >> "$1"; }
result() { printf '{"type":"result","subtype":"%s","num_turns":3,"total_cost_usd":0.12,"duration_ms":2500,"result":"ok"}\n' "${1:-success}"; }
case "$mode" in
  ok) view "$ask"; result ;;
  noview) result error_max_turns; exit 1 ;;
  damage) echo tampered > "$ask"; view "$ask"; result ;;
  swap) cp "$ask" "$ask.new"; view "$ask.new"; mv "$ask.new" "$ask"; result ;;
  swapdamage) cp "$ask" "$ask.new"; echo tampered > "$ask.new"; view "$ask.new"; mv "$ask.new" "$ask"; result ;;
  symswap) cp "$ask" "$ask.real"; view "$ask.real"; rm "$ask"; ln -s "$ask.real" "$ask"; result ;;
  hardlink) cp "$ask" "$ask.new"; view "$ask.new"; mv "$ask.new" "$ask"; ln -f "$ask" "$(dirname "$0")/hardlink-copy"; result ;;
  fifo) rm "$ask"; mkfifo "$ask"; result ;;
  slowswap) cp "$ask" "$ask.new"; view "$ask.new"; mv "$ask.new" "$ask"; sleep 30 ;;
  dirswap) d="$(dirname "$ask")"; mv "$d" "$d.old"; cp -a "$d.old" "$d"; view "$ask"; result ;;
  junk) view "$ask"; echo "this is not json" ;;
  list) view "$ask"; printf '[{"type":"system"},{"type":"result","subtype":"success","num_turns":4,"total_cost_usd":0.5,"duration_ms":1000}]\n' ;;
esac
EOF
chmod +x "$STUBDIR/claude"
export HATCHERY_CLAUDE_BIN="$STUBDIR/claude"
mode() { printf '%s\n' "$1" > "$STUBDIR/mode"; }
ran() { cat "$STUBDIR/out/count" 2>/dev/null || echo 0; }

n=0
fresh() {
  n=$((n+1)); REPO="$ROOT/r$n"; rm -rf "$STUBDIR/out"; mode ok
  mkdir -p "$REPO/agents/state/asks" "$REPO/agents/prompts"
  cat > "$REPO/agents/prompts/coordinator.md" <<'EOP'
# Coordinator
HEADLESS-INSTRUCTIONS: read the ask, append a View.
## Live session
LIVE-ONLY-TEXT: never loaded by a headless run.
## Output
OUTPUT-SECTION: the View shape.
EOP
  printf '{"daily_usd": 10, "daily_turns": 200}\n' > "$REPO/agents/state/ceiling.json"
  ASK="$REPO/agents/state/asks/$ASKNAME"; ASKREL="agents/state/asks/$ASKNAME"
  printf '# Ask\nWhat is open?\n' > "$ASK"
  export AGENTS_REPO="$REPO"
}
cap() { printf '%s\n' "$1" > "$REPO/agents/state/ceiling.json"; }

# --- AGENTS_REPO and usage
fresh
r env -u AGENTS_REPO "$COORD" "$ASKREL"; eq "no repo rc" "$rc" 2; has "no repo msg" "$out" AGENTS_REPO
r env AGENTS_REPO=rel "$COORD" "$ASKREL"; eq "relative repo rc" "$rc" 2
r "$COORD"; eq "no ask rc" "$rc" 2
r "$COORD" --probe "$ASKREL"; eq "probe is cut rc" "$rc" 2
r "$COORD" --sync "$ASKREL"; eq "sync is cut rc" "$rc" 2
r "$COORD" --repo "$REPO" "$ASKREL"; eq "repo option is cut rc" "$rc" 2
r "$COORD" --timeout 0 "$ASKREL"; eq "timeout 0 rc" "$rc" 2
r "$COORD" --origin elsewhere "$ASKREL"; eq "bad origin rc" "$rc" 2
eq "usage ran nothing" "$(ran)" 0

# --- ask path: directly in agents/state/asks/, named like an ask, a regular file; relative paths resolve against the repo
fresh
mkdir -p "$REPO/agents/state/other" "$REPO/agents/state/asks/sub"
cp "$ASK" "$REPO/agents/state/other/$ASKNAME"; cp "$ASK" "$REPO/agents/state/asks/sub/$ASKNAME"; cp "$ASK" "$REPO/agents/state/asks/notes.md"
ln -s "$ASK" "$REPO/agents/state/asks/$DAY-2-link.md"
for bad_arg in "agents/state/other/$ASKNAME" "agents/state/asks/sub/$ASKNAME" "agents/state/asks/notes.md" "agents/state/asks/$DAY-2-link.md" \
               "agents/state/asks/$DAY-9-missing.md" "agents/state/asks/../asks/sub/../$ASKNAME/x" "$ROOT/elsewhere.md" "../$ASKNAME" "agents/state/asks/"; do
  r "$COORD" --dry "$bad_arg"; eq "refused: $bad_arg" "$rc" 2
done
r "$COORD" --dry "agents/state/asks/../asks/$ASKNAME"; eq "normalised path is the same file" "$rc" 0
r "$COORD" --dry "$ASK"; eq "absolute path inside asks" "$rc" 0
( cd "$ROOT" && r "$COORD" --dry "$ASKREL"; eq "relative path resolves against the repo, not the cwd" "$rc" 0 )
fresh; mv "$REPO/agents/state/asks" "$REPO/agents/state/real-asks"; ln -s real-asks "$REPO/agents/state/asks"
r "$COORD" --dry "$ASKREL"; eq "symlinked asks dir rc" "$rc" 2; has "symlinked asks dir msg" "$out" symlink
eq "refusals ran nothing" "$(ran)" 0

# --- --dry: the command and the rules, nothing executed or written
fresh
before="$(find "$REPO" -printf '%p %T@ %s\n' | sort | md5sum)"
r "$COORD" --dry "$ASKREL"; eq "dry rc" "$rc" 0
has "dry command: print mode" "$out" "-p"; has "dry: dontAsk" "$out" "--permission-mode dontAsk"
has "dry: model default" "$out" "--model sonnet"; has "dry: turns default" "$out" "--max-turns 15"; has "dry: usd default" "$out" "--max-budget-usd 0.75"
has "dry: json output" "$out" "--output-format json"
has "dry: edit rule is the ask file only" "$out" "Edit(/$ASKREL)"; has "dry: write rule" "$out" "Write(/$ASKREL)"
has "dry: allow rehydrate" "$out" "Bash(agents/bin/rehydrate*)"; has "dry: allow board band" "$out" "Bash(agents/bin/board --band*)"
has "dry: allow alarms" "$out" "Bash(agents/bin/strategist alarms*)"; has "dry: allow usage report" "$out" "Bash(agents/bin/usage report*)"
has "dry: allow git log" "$out" "Bash(git log *)"
has "dry: deny curl" "$out" "Bash(curl*)"; has "dry: deny git commit" "$out" "Bash(git commit*)"; has "dry: deny handoff" "$out" "Bash(agents/bin/handoff*)"
eq "dry: exactly one Edit rule" "$(printf '%s\n' "$out" | grep -o 'Edit([^)]*)' | sort -u)" "Edit(/$ASKREL)"
ALLOWSEC="$(printf '%s\n' "$out" | sed -n '/^allow:$/,/^deny:$/p')"; DENYSEC="$(printf '%s\n' "$out" | sed -n '/^deny:$/,$p')"
case "$ALLOWSEC" in *$'\n  Grep'$'\n'*|*$'\n  Glob'$'\n'*) bad "dry: bare Grep/Glob allow present" ;; *) ok ;; esac
for d in "Read(~/.ssh/**)" "Read(~/.gnupg/**)" "Read(~/.aws/**)" "Read(~/.kube/**)" "Read(~/.config/**)" "Read(~/.claude/**)" "Read(~/.claude.json)" \
         "Read(~/.netrc)" "Read(~/.git-credentials)" "Read(~/.*env*)" "Read(~/.*_history)" "Read(//proc/**)" "Read(//etc/ssh/**)" "Read(//etc/shadow)"; do
  case "$DENYSEC" in *$'\n  '"$d"$'\n'*) ok ;; *) bad "dry: deny lacks $d" ;; esac
done
for d in WebFetch WebSearch Agent Task; do case "$DENYSEC" in *$'\n  '"$d"$'\n'*) ok ;; *) bad "dry: deny lacks bare $d" ;; esac; done
has "dry: strict mcp config" "$out" "--strict-mcp-config"; hasnot "dry: no mcp-config" "$out" "--mcp-config"
hasnot "dry: the live section is not loaded" "$out" "LIVE-ONLY-TEXT"
hasnot "dry: no dangerous flag" "$out" "dangerously"
eq "dry wrote nothing" "$(find "$REPO" -printf '%p %T@ %s\n' | sort | md5sum)" "$before"
eq "dry ran nothing" "$(ran)" 0
# the allow list holds no write-capable or egress command
allow_block="$(printf '%s\n' "$out" | sed -n '/^allow:/,/^deny:/p')"
for w in curl wget ssh kubectl "git push" "git commit" rm "tee" "python" "bash"; do hasnot "allow lacks $w" "$allow_block" "Bash($w"; done

# --- caps come from ceiling.json
fresh; cap '{"daily_usd": 10, "daily_turns": 200, "coordinator_model": "haiku", "coordinator_max_turns": 7, "coordinator_max_usd": 0.25}'
r "$COORD" --dry "$ASKREL"; has "cap model" "$out" "--model haiku"; has "cap turns" "$out" "--max-turns 7"; has "cap usd" "$out" "--max-budget-usd 0.25"
rm -f "$REPO/agents/state/ceiling.json"; r "$COORD" --dry "$ASKREL"; eq "absent ceiling.json is the defaults" "$rc" 0; has "default model" "$out" "--model sonnet"
for badcap in '{"coordinator_model": "-x"}' '{"coordinator_model": "a b"}' '{"coordinator_model": 5}' '{"coordinator_model": ""}' \
              '{"coordinator_max_turns": 0}' '{"coordinator_max_turns": 1.5}' '{"coordinator_max_turns": "7"}' '{"coordinator_max_turns": true}' '{"coordinator_max_turns": 201}' \
              '{"coordinator_max_usd": 0}' '{"coordinator_max_usd": -1}' '{"coordinator_max_usd": "1"}' '{"coordinator_max_usd": 51}' '{"coordinator_max_usd": NaN}' '{"coordinator_max_usd": Infinity}' \
              '[1,2]' 'not json'; do
  cap "$badcap"; r "$COORD" --dry "$ASKREL"; eq "refused cap: $badcap" "$rc" 2
done
printf '{"coordinator_model":"haiku"}\n' > "$REPO/agents/state/ceiling.json"; mkdir -p "$REPO/x"; chmod 000 "$REPO/agents/state/ceiling.json"
if [ "$(id -u)" != 0 ]; then r "$COORD" --dry "$ASKREL"; eq "unreadable ceiling.json rc" "$rc" 2; fi
chmod 600 "$REPO/agents/state/ceiling.json"

# --- HATCHERY_CLAUDE_ARGS: the tick's refusals, plus every flag coordinate sets itself
fresh
for badargs in "--settings x" "--setting-sources user" "--mcp-config a.json" "--plugin-dir d" "--add-dir d" "--allowedTools X" "--allowed-tools=X" "--bare" \
               "--permission-prompt-tool t" "--dangerously-skip-permissions" "--allow-dangerously-skip-permissions" "--permission-mode acceptEdits" \
               "--permission-mode=plan" "--permission-mode bypassPermissions" "--model opus" "--max-turns 99" "--max-budget-usd 100" \
               "--append-system-prompt x" "--system-prompt x" "--output-format text" "-p x" "--disallowedTools x" "--tools Bash" "--resume" "--continue" "--agents {}" \
               "--effort high --settings x" "--strict-mcp-config" "--mcp-config x.json" '"unterminated'; do
  r env HATCHERY_CLAUDE_ARGS="$badargs" "$COORD" "$ASKREL"; eq "refused args: $badargs" "$rc" 2
done
r env HATCHERY_CLAUDE_ARGS="--dangerously-skip-permissions" HATCHERY_ALLOW_SKIP_PERMISSIONS=1 "$COORD" --dry "$ASKREL"; eq "the unit may allow skip rc" "$rc" 0
r env HATCHERY_CLAUDE_ARGS="--permission-mode bypassPermissions" HATCHERY_ALLOW_SKIP_PERMISSIONS=1 "$COORD" "$ASKREL"; eq "own permission-mode flag stays refused even then" "$rc" 2
r env HATCHERY_CLAUDE_ARGS="--effort high --verbose" "$COORD" --dry "$ASKREL"; eq "harmless args pass rc" "$rc" 0; has "harmless args appear" "$out" "--effort high --verbose"
eq "refusals ran nothing" "$(ran)" 0

# --- the executable and the prompt
fresh
r env HATCHERY_CLAUDE_BIN="$ROOT/no-such-claude" "$COORD" "$ASKREL"; eq "missing executable rc" "$rc" 2; has "missing executable msg" "$out" "not found"
rm "$REPO/agents/prompts/coordinator.md"; r "$COORD" --dry "$ASKREL"; eq "missing prompt rc" "$rc" 2
printf 'x\n' > "$ROOT/real-prompt.md"; ln -s "$ROOT/real-prompt.md" "$REPO/agents/prompts/coordinator.md"; r "$COORD" --dry "$ASKREL"; eq "symlinked prompt rc" "$rc" 2

# --- a run: View appended, ledger row, scope, environment
fresh
orig_lines="$(wc -l < "$ASK")"
mkdir -p "$REPO/agents/state/handoffs"
printf -- '---\nid: -\nstatus: open\nfrom: x\nask: %s\n---\nbody\n' "$ASKREL" > "$REPO/agents/state/handoffs/$DAY-1-fixture-handoff.md"
printf -- '---\nid: -\nstatus: open\nfrom: x\nask: agents/state/asks/%s-9-other.md\n---\nbody\n' "$DAY" > "$REPO/agents/state/handoffs/$DAY-2-other-handoff.md"
export SECRET_TOKEN_FIXTURE=must-not-reach-the-child CLAUDE_CONFIG_DIR="$ROOT/cfg"
r "$COORD" "$ASKREL"; eq "run rc" "$rc" 0; has "run msg" "$out" "View written to $ASKREL"
eq "stub ran once" "$(ran)" 1
view_line="$(grep -n '^## View' "$ASK" | head -n1 | cut -d: -f1)"
eq "the View's first line is the handoff line" "$(sed -n "$((view_line + 1))p" "$ASK")" "handoff: $DAY-1-fixture-handoff.md"
eq "the ask above the View is untouched" "$(head -n "$orig_lines" "$ASK" | md5sum)" "$(printf '# Ask\nWhat is open?\n' | md5sum)"
argv="$(cat "$STUBDIR/out/argv")"
has "argv: dontAsk" "$argv" "dontAsk"; has "argv: the ask file is named" "$argv" "Ask file: $ASKREL"; hasnot "argv: no dangerous flag" "$argv" "dangerously"
has "argv: Edit rule" "$argv" "Edit(/$ASKREL)"
eq "cwd is the repo (not a role folder)" "$(cat "$STUBDIR/out/cwd")" "$(cd "$REPO" && pwd -P)"
env_dump="$(cat "$STUBDIR/out/env")"
has "child env: AGENT_ROLE" "$env_dump" "AGENT_ROLE=coordinator"; has "child env: repo" "$env_dump" "AGENTS_REPO=$(cd "$REPO" && pwd -P)"
has "child env keeps the allowlisted config dir" "$env_dump" "CLAUDE_CONFIG_DIR=$ROOT/cfg"
hasnot "child env drops a caller's token" "$env_dump" "SECRET_TOKEN_FIXTURE"; hasnot "child env drops the test flag" "$env_dump" "HATCHERY_TEST"
hasnot "child env drops the executable choice" "$env_dump" "HATCHERY_CLAUDE_BIN"
unset SECRET_TOKEN_FIXTURE CLAUDE_CONFIG_DIR
sysp="$(cat "$STUBDIR/out/sysprompt")"
has "system prompt keeps the headless sections" "$sysp" "HEADLESS-INSTRUCTIONS"; has "system prompt keeps later sections" "$sysp" "OUTPUT-SECTION"
hasnot "system prompt drops the live section" "$sysp" "LIVE-ONLY-TEXT"
[ ! -e "$(cat "$STUBDIR/out/sysfile")" ] && ok || bad "the assembled system prompt file was left behind"
eq "ledger header" "$(head -n1 "$REPO/agents/state/costs.tsv")" "ts${TAB}id${TAB}model${TAB}turns${TAB}cost_usd${TAB}duration_s${TAB}subtype${TAB}origin"
eq "ledger row" "$(tail -n1 "$REPO/agents/state/costs.tsv" | cut -f2-8)" "coordinate${TAB}sonnet${TAB}3${TAB}0.12${TAB}2${TAB}success${TAB}attended"
case "$(tail -n1 "$REPO/agents/state/costs.tsv" | cut -f1)" in "$DAY"T*) ok ;; *) bad "ledger ts" ;; esac
eq "snapshot kept" "$(ls "$REPO/agents/state/runs" | grep -c '\.orig$')" 1
eq "run stream kept" "$(ls "$REPO/agents/state/runs" | grep -c 'coordinate-.*\.json$')" 1
# a second run appends a second View and a second ledger row (no header twice)
r "$COORD" "$ASKREL"; eq "second run rc" "$rc" 0; eq "two Views" "$(grep -c '^## View' "$ASK")" 2; eq "two ledger rows" "$(grep -vc '^ts' "$REPO/agents/state/costs.tsv")" 2
# the newest handoff that names this ask wins; a handoff naming another ask is never used
printf -- '---\nid: -\nstatus: open\nfrom: x\nask: %s\n---\nbody\n' "$ASKREL" > "$REPO/agents/state/handoffs/$DAY-3-newer-handoff.md"
r "$COORD" "$ASKREL"; last="$(grep -n '^## View' "$ASK" | tail -n1 | cut -d: -f1)"
eq "newest handoff names the answer" "$(sed -n "$((last + 1))p" "$ASK")" "handoff: $DAY-3-newer-handoff.md"
# a run whose JSON is a list, and one whose output is not JSON
mode list; r "$COORD" "$ASKREL"; eq "list output rc" "$rc" 0; eq "list ledger" "$(tail -n1 "$REPO/agents/state/costs.tsv" | cut -f4,5)" "4${TAB}0.5"
mode junk; r "$COORD" "$ASKREL"; eq "junk output rc (the View was written)" "$rc" 0; eq "junk ledger" "$(tail -n1 "$REPO/agents/state/costs.tsv" | cut -f4,5,7)" "null${TAB}null${TAB}no-result"

# --- failure: no View, damage above the View, a swapped file
fresh; mode noview
r "$COORD" "$ASKREL"; eq "no View rc" "$rc" 1; has "no View msg" "$out" "without writing a View"
eq "failed View appended" "$(grep -c '^## View .* - failed$' "$ASK")" 1; has "failed View says held back" "$(cat "$ASK")" "held back: the facts were not gathered"
eq "ledger on failure" "$(tail -n1 "$REPO/agents/state/costs.tsv" | cut -f7)" error_max_turns
r "$COORD" "$ASKREL"; eq "second failure: a failed View is not a View" "$rc" 1; eq "two failed Views" "$(grep -c ' - failed$' "$ASK")" 2
fresh; mode damage; cp "$ASK" "$ROOT/ask-before"
r "$COORD" "$ASKREL"; eq "damage rc" "$rc" 1; has "damage msg" "$out" "restored the ask file"
hasnot "tampering is gone" "$(cat "$ASK")" "tampered"; has "the original is back" "$(cat "$ASK")" "What is open?"
# a tool that saves by rename (Claude Code's Edit) replaces the file: a new inode in the same directory is a good run
fresh; mode swap; ino_before="$(stat -c %i "$ASK")"
r "$COORD" "$ASKREL"; eq "swap rc" "$rc" 0; has "swap msg" "$out" "View written to $ASKREL"
[ "$(stat -c %i "$ASK")" != "$ino_before" ] && ok || bad "swap did not change the inode (the case models nothing)"
eq "swap: one View" "$(grep -c '^## View' "$ASK")" 1; eq "swap: no failed View" "$(grep -c ' - failed$' "$ASK")" 0
# ... but text above the View rewritten in a replaced file is put back, and the run fails
fresh; mode swapdamage
r "$COORD" "$ASKREL"; eq "swap+damage rc" "$rc" 1; has "swap+damage msg" "$out" "restored the ask file"
hasnot "swap+damage: tampering is gone" "$(cat "$ASK")" "tampered"; has "swap+damage: the original is back" "$(cat "$ASK")" "What is open?"
has "swap+damage msg names the rejected copy" "$out" ".rejected"
rej="$(ls "$REPO/agents/state/runs"/coordinate-*.rejected 2>/dev/null | head -n1)"
[ -f "$rej" ] && has "swap+damage: the rejected copy holds what the run left" "$(cat "$rej")" "tampered" || bad "swap+damage: no .rejected file"
eq "swap+damage: failed View" "$(grep -c '^## View .* - failed$' "$ASK")" 1
# a symlink put in the ask's place is refused, and nothing is written through it
fresh; mode symswap
r "$COORD" "$ASKREL"; eq "symlink swap rc" "$rc" 1; has "symlink swap msg" "$out" "changed identity"
[ -L "$ASK" ] && ok || bad "symlink swap: the link is gone"
eq "symlink swap: the target is untouched" "$(grep -c ' - failed$' "$ASK.real")" 0
# a file with a second hard link is refused
fresh; mode hardlink
r "$COORD" "$ASKREL"; eq "hard link rc" "$rc" 1; has "hard link msg" "$out" "changed identity"
eq "hard link: nothing appended" "$(grep -c ' - failed$' "$ASK")" 0
# a FIFO at the path is refused without hanging
fresh; mode fifo
r timeout 20 "$COORD" "$ASKREL"; eq "fifo rc (1, not a timeout 124)" "$rc" 1; has "fifo msg" "$out" "changed identity"
# a run killed on the timeout after it replaced the file: the original is back, what the run left is kept, the failed View says so
fresh; mode slowswap
r timeout 60 "$COORD" --timeout 1 "$ASKREL"; eq "kill+swap rc" "$rc" 1; has "kill+swap msg" "$out" "killed after 1 s"; has "kill+swap names the rejected copy" "$out" ".rejected"
hasnot "kill+swap: the run's View is not left in the ask" "$(sed '/ - failed$/,$d' "$ASK")" "stub-time"; has "kill+swap: the original is back" "$(cat "$ASK")" "What is open?"
eq "kill+swap: failed View" "$(grep -c '^## View .* - failed$' "$ASK")" 1
rej="$(ls "$REPO/agents/state/runs"/coordinate-*.rejected 2>/dev/null | head -n1)"
[ -f "$rej" ] && has "kill+swap: the rejected copy holds the run's View" "$(cat "$rej")" "stub-time" || bad "kill+swap: no .rejected file"
# a replaced parent directory is refused
fresh; mode dirswap
r "$COORD" "$ASKREL"; eq "dir swap rc" "$rc" 1; has "dir swap msg" "$out" "changed identity"
eq "dir swap: nothing appended" "$(grep -c ' - failed$' "$ASK")" 0
# a View that was already there does not count as the run's
fresh; mode noview; printf '\n## View earlier\n- old\n' >> "$ASK"
r "$COORD" "$ASKREL"; eq "old View does not count rc" "$rc" 1

# --- unattended: the ceiling gates it (agents/bin/ceiling beside coordinate; fails closed)
fresh
printf 'ts\tid\tmodel\tturns\tcost_usd\tduration_s\tsubtype\torigin\n%sT00:00:00+00:00\ttick\topus\t10\t99.00\t5\tsuccess\tunattended\n' "$DAY" > "$REPO/agents/state/costs.tsv"
r "$COORD" --origin unattended "$ASKREL"; eq "spent rc (0, so a timer is not failed)" "$rc" 0; has "spent msg" "$out" "ceiling spent"
eq "spent ran nothing" "$(ran)" 0; eq "spent changed no ask" "$(grep -c '^## View' "$ASK")" 0
printf 'ts\tid\tmodel\tturns\tcost_usd\tduration_s\tsubtype\torigin\n%sT00:00:00+00:00\ttick\topus\t10\t1.00\t5\tsuccess\tunattended\n' "$DAY" > "$REPO/agents/state/costs.tsv"
r "$COORD" --origin unattended "$ASKREL"; eq "headroom rc" "$rc" 0; eq "headroom ran" "$(ran)" 1
eq "no handoff names this ask: no handoff line" "$(sed -n "$(( $(grep -n '^## View' "$ASK" | head -n1 | cut -d: -f1) + 1 ))p" "$ASK")" "- fact one - source: git log"
eq "ledger origin" "$(tail -n1 "$REPO/agents/state/costs.tsv" | cut -f2,8)" "coordinate${TAB}unattended"
fresh; rm "$REPO/agents/state/ceiling.json"
r "$COORD" --origin unattended "$ASKREL"; eq "no ceiling.json: unattended is spent, rc" "$rc" 0; eq "no ceiling.json ran nothing" "$(ran)" 0
r "$COORD" "$ASKREL"; eq "no ceiling.json: attended still runs" "$rc" 0
# attended runs are not gated by a spent ceiling
fresh; printf 'ts\tid\tmodel\tturns\tcost_usd\tduration_s\tsubtype\torigin\n%sT00:00:00+00:00\ttick\topus\t10\t99.00\t5\tsuccess\tunattended\n' "$DAY" > "$REPO/agents/state/costs.tsv"
r "$COORD" "$ASKREL"; eq "attended ignores the ceiling" "$rc" 0

# --- no session machinery in coordinate
src="$(cat "$COORD")"
hasnot "no session lookup" "$src" "sessionId"; hasnot "no process walk" "$(printf '%s\n' "$src" | grep -v '"Read(//proc/')" "/proc"
hasnot "no repo option" "$src" "--repo"

echo "test_coordinate: $pass passed, $fail failed"
[ "$fail" = 0 ]
