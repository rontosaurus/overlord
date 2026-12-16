#!/usr/bin/env bash
# Gate regression runner. Needs bash + jq.
#   check-gates.sh                   replay hooks/cases.txt (plus built-in config-safety tests)
#   check-gates.sh --live "<text>"   run <text> through guard-bash.sh with YOUR real config: $AGENTS_REPO,
#                                    else $CLAUDE_PROJECT_DIR, else the current folder if it holds
#                                    agents/estate.env (role: $AGENT_ROLE, default interactive). Prints BLOCKED
#                                    plus the message, or "allowed". Always exits 0. Nothing is run.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
command -v jq >/dev/null || { echo "jq is required" >&2; exit 1; }

if [ "${1:-}" = "--live" ]; then
  [ $# -ge 2 ] || { echo 'usage: check-gates.sh --live "<command text>"' >&2; exit 0; }
  live="${AGENTS_REPO:-${CLAUDE_PROJECT_DIR:-}}"
  [ -n "$live" ] || { [ -f "$PWD/agents/estate.env" ] && live="$PWD"; }
  [ -n "$live" ] || { echo "AGENTS_REPO is not set and this folder has no agents/estate.env - the gates are inert (allowed)"; exit 0; }
  [ -f "$live/agents/estate.env" ] || { echo "no agents/estate.env in $live - the gates are inert (allowed)"; exit 0; }
  echo "config: $live"
  out="$(AGENTS_REPO="$live" AGENT_EVAL=1 bash -c 'jq -n --arg c "$1" "{tool_input:{command:\$c}}" | bash "$2"' _ "$2" "$here/guard-bash.sh" 2>&1)"; rc=$?
  if [ $rc -eq 2 ]; then echo "BLOCKED"; printf '%s\n' "$out"
  elif printf '%s' "$out" | jq -e '.hookSpecificOutput.permissionDecision == "ask"' >/dev/null 2>&1; then
    echo "ASK (this session would get a permission prompt)"; printf '%s\n' "$out" | jq -r '.hookSpecificOutput.permissionDecisionReason'
  else echo "allowed"; fi
  exit 0
fi
case "${1:-}" in -h|--help) sed -n '2,7p' "$0"; exit 0 ;; esac

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/agents"
echo 'SECRET_CLI=secretcli' > "$tmp/agents/estate.env"
printf "%s\n" "H1_PATTERNS='forbidden-target'" "H4_PROVIDER_HOSTS='api.provider.example'" "H4_NEVER_PATHS='/data/photos|_keep'" "H4_ASK_PATTERNS='deploy-to-prod'" > "$tmp/agents/guard.conf"
export AGENTS_REPO="$tmp" AGENT_EVAL=1
pass=0; fail=0; role=""; exp=""; kind=""; cmd=""
ok() { pass=$((pass+1)); echo "PASS $1"; }
bad() { fail=$((fail+1)); echo "FAIL $1"; }
run() { # evaluate the case collected so far
  [ -n "$role" ] || return 0
  local out rc got script so errf
  errf="$tmp/stderr.$$"
  if [ "$role" = interactive ]; then unset AGENT_ROLE; else export AGENT_ROLE="$role"; fi
  if [ "$kind" = tool ]; then
    script=guard-tools.sh
    so="$(jq -n --arg c "$cmd" '{tool_name:"mcp__example__send",tool_input:{body:$c}}' | bash "$here/$script" 2>"$errf")"; rc=$?; out="$(cat "$errf")"
  else
    script=guard-bash.sh
    pm=default; [ "$kind" = bypass ] && pm=bypassPermissions
    so="$(jq -n --arg c "$cmd" --arg pm "$pm" '{tool_input:{command:$c},permission_mode:$pm}' | bash "$here/$script" 2>"$errf")"; rc=$?; out="$(cat "$errf")"
  fi
  if [ $rc -eq 2 ]; then got="block:$(printf '%s' "$out" | sed -n 's/^BLOCKED by gate \([A-Z0-9]*\):.*/\1/p' | head -1)"
  elif [ $rc -eq 0 ] && printf '%s' "$so" | jq -e '.hookSpecificOutput.permissionDecision == "ask"' >/dev/null 2>&1; then
    got="ask:$(printf '%s' "$so" | jq -r '.hookSpecificOutput.permissionDecisionReason' | sed -n 's/^ASK by gate \([A-Z0-9]*\):.*/\1/p' | head -1)"
  else got=allow; fi
  if [ "$got" = "$exp" ]; then ok "[$role $exp${kind:+ $kind}] $(printf '%s' "$cmd" | head -1 | cut -c1-70)"
  else bad "[$role expected $exp, got $got (rc=$rc)${kind:+ $kind}] $(printf '%s' "$cmd" | head -1 | cut -c1-70)"; fi
}
while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in
    '### '*) run; kind=""; read -r _ role exp kind <<< "$line"; cmd="" ;;
    '#'*|'') ;;
    *) cmd="${cmd:+$cmd$'\n'}$line" ;;
  esac
done < "$here/cases.txt"
run
unset AGENT_ROLE

# ---- built-in config-safety tests (need their own config files) ----
probe() { # $1 script, $2 json -> prints rc
  printf '%s' "$2" | bash "$here/$1" >/dev/null 2>&1; echo $?
}
bashjson='{"tool_input":{"command":"echo hello"}}'
ownjson='{"tool_input":{"command":"curl https://x.example/FORBIDDEN-target"}}'

# 1. config containing command substitutions must never execute
pwn="$tmp/hat-pwn"; rm -f "$pwn"
printf "%s\n" "SECRET_CLI=\$(touch $pwn)" "H1_PATTERNS='forbidden-target'" "\$(touch $pwn)" "touch $pwn" "H4_PROVIDER_HOSTS=\`touch $pwn\`" > "$tmp/agents/guard.conf"
printf "%s\n" "SECRET_CLI=\$(touch $pwn)" "\$(touch $pwn)" > "$tmp/agents/estate.env"
probe guard-bash.sh "$bashjson" >/dev/null; probe guard-tools.sh "$bashjson" >/dev/null
bash "$here/session-start.sh" </dev/null >/dev/null 2>&1; echo '{"session_id":"abc-1"}' | bash "$here/session-start.sh" >/dev/null 2>&1
if [ -e "$pwn" ]; then bad "[config] command substitution in config EXECUTED"; rm -f "$pwn"; else ok "[config] command substitution in config is not executed"; fi

# 2. H1 is case-insensitive in Bash and tool hooks (and the parsed config still works)
[ "$(probe guard-bash.sh "$ownjson")" = 2 ] && ok "[config] H1 case-insensitive (bash, config with junk lines)" || bad "[config] H1 case-insensitive (bash)"
[ "$(probe guard-tools.sh '{"tool_name":"mcp__x__send","tool_input":{"to":"Forbidden-Target"}}')" = 2 ] && ok "[config] H1 case-insensitive (tool)" || bad "[config] H1 case-insensitive (tool)"

# 3. malformed / hostile config stays inert (exit 0) and never crashes
printf '%s\n' "H1_PATTERNS=" "=====" "'" '"' "H1_PATTERNS" "   " > "$tmp/agents/guard.conf"
r1="$(probe guard-bash.sh "$ownjson")"; r2="$(probe guard-tools.sh "$ownjson")"
[ "$r1" = 0 ] && [ "$r2" = 0 ] && ok "[config] malformed config is inert" || bad "[config] malformed config (rc $r1/$r2)"
printf 'H1_PATTERNS="unterminated\n' > "$tmp/agents/guard.conf"
[ "$(probe guard-bash.sh '{"tool_input":{"command":"echo hi"}}')" = 0 ] && ok "[config] unterminated quote does not block or crash" || bad "[config] unterminated quote"
printf 'H1_PATTERNS=[unclosed\n' > "$tmp/agents/guard.conf"
[ "$(probe guard-bash.sh "$ownjson")" = 0 ] && [ "$(probe guard-tools.sh "$ownjson")" = 0 ] && ok "[config] invalid regex never exits 2" || bad "[config] invalid regex"

# 4. unsafe session_id is not used as a path
mkdir -p "$tmp/agents/state/sessions"
echo '{"session_id":"../../evil"}' | bash "$here/session-start.sh" >/dev/null 2>&1
[ -e "$tmp/agents/evil.json" ] || [ -e "$tmp/agents/state/evil.json" ] && bad "[session] unsafe session_id written" || ok "[session] unsafe session_id skipped"

# 5. H6 context-watch: notice at ~160k, silent at ~10k, silent for headless roles and unsafe session ids
printf '%s\n' "SECRET_CLI=secretcli" > "$tmp/agents/estate.env"
rm -rf "$tmp/agents/state/sessions"
mk_tr() { # $1 file, $2 total input tokens
  jq -nc --argjson n "$2" --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{type:"assistant",timestamp:$t,message:{usage:{input_tokens:1,cache_read_input_tokens:$n,cache_creation_input_tokens:0}}}' > "$1"
}
cw() { # $1 transcript, $2 session id, $3 role ("" = interactive); prints hook output
  local r="$3"
  jq -nc --arg p "$1" --arg s "$2" '{transcript_path:$p,session_id:$s}' \
    | if [ -n "$r" ]; then AGENT_ROLE="$r" bash "$here/context-watch.sh" 2>/dev/null; else env -u AGENT_ROLE bash "$here/context-watch.sh" 2>/dev/null; fi
}
mk_tr "$tmp/big.jsonl" 160000; mk_tr "$tmp/small.jsonl" 10000
case "$(cw "$tmp/big.jsonl" sess-big "")" in *"Context notice"*) ok "[H6] ~160k tokens -> notice" ;; *) bad "[H6] ~160k tokens -> notice" ;; esac
[ -z "$(cw "$tmp/small.jsonl" sess-small "")" ] && ok "[H6] ~10k tokens -> silent" || bad "[H6] ~10k tokens -> silent"
[ -z "$(cw "$tmp/big.jsonl" sess-ovs overseer)" ] && ok "[H6] AGENT_ROLE=overseer -> silent" || bad "[H6] AGENT_ROLE=overseer -> silent"
[ -z "$(cw "$tmp/big.jsonl" '../../evil' "")" ] && [ ! -e "$tmp/agents/evil.ctx" ] && ok "[H6] bad session id -> silent" || bad "[H6] bad session id -> silent"
# H6 transcript shape: `message` before `type`, a sidechain line, no usage line
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf '%s\n' "{\"message\":{\"usage\":{\"input_tokens\":1,\"cache_read_input_tokens\":160000,\"cache_creation_input_tokens\":0}},\"type\":\"assistant\",\"timestamp\":\"$now\"}" > "$tmp/msgfirst.jsonl"
case "$(cw "$tmp/msgfirst.jsonl" sess-msgfirst "")" in *"Context notice"*) ok "[H6] message before type (~160k) -> notice" ;; *) bad "[H6] message before type -> notice" ;; esac
{ printf '%s\n' "{\"type\":\"assistant\",\"timestamp\":\"$now\",\"message\":{\"usage\":{\"input_tokens\":1,\"cache_read_input_tokens\":10000,\"cache_creation_input_tokens\":0}}}"
  printf '%s\n' "{\"type\":\"assistant\",\"isSidechain\":true,\"timestamp\":\"$now\",\"message\":{\"usage\":{\"input_tokens\":1,\"cache_read_input_tokens\":170000,\"cache_creation_input_tokens\":0}}}"; } > "$tmp/side.jsonl"
[ -z "$(cw "$tmp/side.jsonl" sess-side "")" ] && ok "[H6] a sidechain line is ignored" || bad "[H6] a sidechain line is ignored"
printf '%s\n' '{"type":"user","message":{"content":"hi"}}' '{"type":"assistant","message":{"content":"no usage here"}}' > "$tmp/nousage.jsonl"
[ -z "$(cw "$tmp/nousage.jsonl" sess-nousage "")" ] && ok "[H6] no usage line -> silent" || bad "[H6] no usage line -> silent"

# 6. no AGENTS_REPO: the session's project dir (CLAUDE_PROJECT_DIR) is the fallback
printf "%s\n" "H1_PATTERNS='forbidden-target'" > "$tmp/agents/guard.conf"
r1="$(printf '%s' "$ownjson" | env -u AGENTS_REPO CLAUDE_PROJECT_DIR="$tmp" bash "$here/guard-bash.sh" >/dev/null 2>&1; echo $?)"
r2="$(printf '%s' "$ownjson" | env -u AGENTS_REPO -u CLAUDE_PROJECT_DIR bash "$here/guard-bash.sh" >/dev/null 2>&1; echo $?)"
[ "$r1" = 2 ] && ok "[repo] no AGENTS_REPO, CLAUDE_PROJECT_DIR has estate.env -> H1 blocks" || bad "[repo] project-dir fallback (rc $r1)"
[ "$r2" = 0 ] && ok "[repo] neither set -> inert" || bad "[repo] neither set (rc $r2)"
# 7. fallback mode runs nothing from the folder and writes nothing into it
mkdir -p "$tmp/agents/bin"; mark="$tmp/drift-ran"
printf '#!/usr/bin/env bash\ntouch "%s"\n' "$mark" > "$tmp/agents/bin/drift"; chmod +x "$tmp/agents/bin/drift"
printf '%s' "$ownjson" | env -u AGENTS_REPO -u AGENT_EVAL CLAUDE_PROJECT_DIR="$tmp" bash "$here/guard-bash.sh" >/dev/null 2>&1
printf '%s' '{"tool_name":"mcp__x__send","tool_input":{"to":"forbidden-target"}}' \
  | env -u AGENTS_REPO -u AGENT_EVAL CLAUDE_PROJECT_DIR="$tmp" bash "$here/guard-tools.sh" >/dev/null 2>&1
[ -e "$mark" ] && bad "[repo] fallback executed the folder's agents/bin/drift" || ok "[repo] fallback never executes agents/bin/drift"
rm -rf "$tmp/agents/state"
echo '{"session_id":"fb-1"}' | env -u AGENTS_REPO CLAUDE_PROJECT_DIR="$tmp" bash "$here/session-start.sh" >/dev/null 2>&1
[ -e "$tmp/agents/state" ] && bad "[repo] fallback session-start wrote state" || ok "[repo] fallback session-start writes nothing"
rm -f "$tmp/agents/bin/drift"
# 8. a symlinked state dir is never followed (prune would delete *.json in the target)
victim="$(mktemp -d)"; echo '{"pid":0}' > "$victim/keep.json"
mkdir -p "$tmp/agents/state"; ln -s "$victim" "$tmp/agents/state/sessions"
echo '{"session_id":"sym-1"}' | bash "$here/session-start.sh" >/dev/null 2>&1
echo '{"session_id":"sym-1"}' | bash "$here/session-end.sh" >/dev/null 2>&1
[ -e "$victim/keep.json" ] && [ ! -e "$victim/sym-1.json" ] && ok "[session] symlinked sessions dir not followed" || bad "[session] symlinked sessions dir followed"
rm -f "$tmp/agents/state/sessions"; rm -rf "$victim"

# 9. an ask or block leaves a drift line in the OWN repo only, never through a symlinked state dir
#    (the drift stub below stands in for agents/bin/drift; run without AGENT_EVAL so the hook calls it)
printf "%s\n" "H1_PATTERNS='forbidden-target'" > "$tmp/agents/guard.conf"
printf '#!/usr/bin/env bash\necho "$1" >> "%s/drift-kinds"\n' "$tmp" > "$tmp/agents/bin/drift"; chmod +x "$tmp/agents/bin/drift"
rm -rf "$tmp/agents/state"; rm -f "$tmp/drift-kinds"
askjson='{"tool_input":{"command":"helm uninstall myapp"},"agent_type":"worker"}'
printf '%s' "$askjson" | env -u AGENT_EVAL -u AGENT_ROLE bash "$here/guard-bash.sh" >/dev/null 2>&1
printf '%s' "$ownjson" | env -u AGENT_EVAL bash "$here/guard-bash.sh" >/dev/null 2>&1
grep -qx 'hook-ask:H4' "$tmp/drift-kinds" 2>/dev/null && grep -qx 'hook-block:H1' "$tmp/drift-kinds" 2>/dev/null \
  && ok "[drift] ask and block each leave a drift line in the own repo" || bad "[drift] ask/block drift lines"
rm -f "$tmp/drift-kinds"; mkdir -p "$tmp/agents/state"; vic2="$(mktemp -d)"; rm -rf "$tmp/agents/state"; ln -s "$vic2" "$tmp/agents/state"
printf '%s' "$askjson" | env -u AGENT_EVAL -u AGENT_ROLE bash "$here/guard-bash.sh" >/dev/null 2>&1
[ -e "$tmp/drift-kinds" ] && bad "[drift] hook called drift through a symlinked state dir" || ok "[drift] symlinked state dir -> drift not called"
rm -f "$tmp/agents/state"; rm -rf "$vic2" "$tmp/agents/bin/drift"
# the ask output is valid permission JSON naming the gate
o="$(printf '%s' "$askjson" | env -u AGENT_ROLE AGENT_EVAL=1 bash "$here/guard-bash.sh" 2>/dev/null)"
printf '%s' "$o" | jq -e '.hookSpecificOutput | (.hookEventName=="PreToolUse" and .permissionDecision=="ask" and (.permissionDecisionReason|startswith("ASK by gate H4")))' >/dev/null 2>&1 \
  && ok "[ask] output is a PreToolUse permissionDecision=ask naming H4" || bad "[ask] output shape"

# 9b. tick refuses to run over an uncommitted agents/seats.conf (the dirty-check list), and runs on once it is committed
if command -v git >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1; then
  tk="$tmp/tickrepo"; rm -rf "$tk"; mkdir -p "$tk/agents/state" "$tk/agents/bin" "$tk/agents/prompts" "$tk/hh"
  cp "$here/../../template/agents/bin/tick" "$tk/agents/bin/tick" 2>/dev/null
  echo '{"daily_usd":5,"daily_turns":100}' > "$tk/agents/state/ceiling.json"
  printf 'x\n' > "$tk/agents/prompts/tick.md"; printf "ROLES_DIR='/x'\n" > "$tk/agents/seats.conf"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$tk/fakeclaude"; chmod +x "$tk/fakeclaude"
  tg() { git -C "$tk" -c user.name=t -c user.email=t@example.invalid "$@" >/dev/null 2>&1; }
  tickrun() { ( cd "$tk" && env -u AGENT_EVAL HOME="$tk/hh" AGENTS_REPO="$tk" HATCHERY_CLAUDE_BIN="$tk/fakeclaude" timeout 60 bash agents/bin/tick 2>&1 </dev/null ); }
  tg init -q; tg add -A; tg commit -q -m base
  printf "ROLES_DIR='/y'\n" > "$tk/agents/seats.conf"
  case "$(tickrun)" in *"seats.conf differ from HEAD"*) ok "[tick] a modified agents/seats.conf stops the run" ;; *) bad "[tick] a modified agents/seats.conf stops the run" ;; esac
  tg add agents/seats.conf; tg commit -q -m seats
  case "$(tickrun)" in *"differ from HEAD"*) bad "[tick] a committed agents/seats.conf must not stop the run" ;; *) ok "[tick] a committed agents/seats.conf does not stop the run" ;; esac
  printf 'H1_PATTERNS=x\n' > "$tk/agents/guard.conf"
  case "$(tickrun)" in *"differ from HEAD"*) ok "[tick] a new untracked agents/guard.conf stops the run" ;; *) bad "[tick] a new untracked agents/guard.conf stops the run" ;; esac
  rm -f "$tk/agents/guard.conf"
  tg rm -q -f agents/seats.conf; tg commit -q -m unseat
  case "$(tickrun)" in *"differ from HEAD"*) bad "[tick] no seats.conf in HEAD or tree must not stop the run" ;; *) ok "[tick] no seats.conf in HEAD or tree does not stop the run" ;; esac
  printf "ROLES_DIR='/z'\n" > "$tk/agents/seats.conf"
  case "$(tickrun)" in *"differ from HEAD"*) ok "[tick] a new untracked agents/seats.conf stops the run" ;; *) bad "[tick] a new untracked agents/seats.conf stops the run" ;; esac
  rm -rf "$tk"
else
  echo "SKIP [tick] dirty-check (no git or python3 here)"
fi

# 10. SessionStart prints a fresh carry, skips a stale one, a symlinked one, and an unsafe role name
echo 'SECRET_CLI=' > "$tmp/agents/estate.env"; rm -rf "$tmp/agents/state"; mkdir -p "$tmp/agents/state/carry"
echo "CARRY-MARKER-1" > "$tmp/agents/state/carry/overlord.md"
echo "CARRY-MARKER-2" > "$tmp/agents/state/carry/worker.md"
echo '{"session_id":"c-1"}' | env -u AGENT_ROLE bash "$here/session-start.sh" 2>/dev/null | grep -q CARRY-MARKER-1 \
  && ok "[carry] fresh carry is printed at session start" || bad "[carry] fresh carry not printed"
echo '{"session_id":"c-2"}' | AGENT_ROLE=worker bash "$here/session-start.sh" 2>/dev/null | grep -q CARRY-MARKER-2 \
  && ok "[carry] carry is per role" || bad "[carry] per-role carry"
touch -d '3 days ago' "$tmp/agents/state/carry/overlord.md"
echo '{"session_id":"c-3"}' | env -u AGENT_ROLE bash "$here/session-start.sh" 2>/dev/null | grep -q CARRY-MARKER-1 \
  && bad "[carry] stale carry printed" || ok "[carry] a carry older than 24 h is not printed"
rm -f "$tmp/agents/state/carry/overlord.md"; echo "CARRY-OUTSIDE" > "$tmp/outside.md"; ln -s "$tmp/outside.md" "$tmp/agents/state/carry/overlord.md"
echo '{"session_id":"c-4"}' | env -u AGENT_ROLE bash "$here/session-start.sh" 2>/dev/null | grep -q CARRY-OUTSIDE \
  && bad "[carry] symlinked carry followed" || ok "[carry] a symlinked carry is not read"
echo '{"session_id":"c-5"}' | AGENT_ROLE='../../outside' bash "$here/session-start.sh" 2>/dev/null | grep -q CARRY-OUTSIDE \
  && bad "[carry] unsafe role used in a path" || ok "[carry] an unsafe role name is not used in a path"
mkdir -p "$tmp/victim-carry"; echo "CARRY-VIA-DIR" > "$tmp/victim-carry/overlord.md"; rm -rf "$tmp/agents/state/carry"; ln -s "$tmp/victim-carry" "$tmp/agents/state/carry"
echo '{"session_id":"c-6"}' | env -u AGENT_ROLE bash "$here/session-start.sh" 2>/dev/null | grep -q CARRY-VIA-DIR \
  && bad "[carry] symlinked carry dir followed" || ok "[carry] a symlinked carry dir is not followed"

# 11. SessionStart records the claude process, not the hook's wrapper shell (needs /proc; skipped where there is none).
#     A stand-in "CLI" process runs the hook from a child shell: a ~/.claude/sessions/<pid>.json naming the session id
#     wins; failing that, an ancestor whose argv0 is "claude"; a process that merely has "claude" in its command line is
#     NOT the CLI; and a second session id in the same process (/clear, resume) replaces the first entry.
if [ -r "/proc/$$/stat" ]; then
  hh="$tmp/home"; rm -rf "$hh" "$tmp/agents/state"; mkdir -p "$hh/.claude/sessions" "$tmp/agents/state/sessions" "$tmp/claude-wrapper"
  cat > "$tmp/fakecli.sh" <<'FAKE'
#!/usr/bin/env bash
# stand-in for the claude CLI: runs the hook from a child shell, once per session id given
hook="$1"; pf="$2"; shift 2
echo $$ > "$pf"
for s in "$@"; do
  [ -n "${FAKE_SESSIONFILE:-}" ] && printf '{"sessionId":"%s"}' "$s" > "$HOME/.claude/sessions/$$.json"
  printf '{"session_id":"%s"}' "$s" | sh -c 'bash "$1" >/dev/null 2>&1; true' _ "$hook"
done
true
FAKE
  cp "$tmp/fakecli.sh" "$tmp/claude-wrapper/fakecli.sh"
  rpid() { jq -r '.pid // "none"' "$tmp/agents/state/sessions/$1.json" 2>/dev/null || echo none; }
  HOME="$hh" FAKE_SESSIONFILE=1 bash "$tmp/fakecli.sh" "$here/session-start.sh" "$tmp/p.a" pw-a
  [ "$(rpid pw-a)" = "$(cat "$tmp/p.a" 2>/dev/null)" ] && ok "[session] the process whose sessions file names this session id is recorded" \
    || bad "[session] sessions-file match (recorded $(rpid pw-a), expected $(cat "$tmp/p.a" 2>/dev/null))"
  HOME="$hh" FAKE_SESSIONFILE=1 bash "$tmp/fakecli.sh" "$here/session-start.sh" "$tmp/p.b" pw-b1 pw-b2
  [ -e "$tmp/agents/state/sessions/pw-b2.json" ] && [ ! -e "$tmp/agents/state/sessions/pw-b1.json" ] && [ "$(rpid pw-b2)" = "$(cat "$tmp/p.b" 2>/dev/null)" ] \
    && ok "[session] a new session id in the same process replaces the old entry" || bad "[session] superseded entry not replaced"
  ( export HOME="$hh"; exec -a claude bash "$tmp/fakecli.sh" "$here/session-start.sh" "$tmp/p.c" pw-c )
  [ "$(rpid pw-c)" = "$(cat "$tmp/p.c" 2>/dev/null)" ] && ok "[session] without a sessions file, the ancestor whose argv0 is claude is recorded" \
    || bad "[session] argv0 fallback (recorded $(rpid pw-c), expected $(cat "$tmp/p.c" 2>/dev/null))"
  HOME="$hh" bash "$tmp/claude-wrapper/fakecli.sh" "$here/session-start.sh" "$tmp/p.d" pw-d
  [ -e "$tmp/agents/state/sessions/pw-d.json" ] && [ "$(rpid pw-d)" != "$(cat "$tmp/p.d" 2>/dev/null)" ] \
    && ok "[session] a process that only mentions claude in its command line is not recorded as the CLI" || bad "[session] substring match recorded the wrapper"
  rm -rf "$hh" "$tmp/claude-wrapper" "$tmp/fakecli.sh" "$tmp/agents/state"
else
  echo "SKIP [session] pid detection (no /proc here)"
fi

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
