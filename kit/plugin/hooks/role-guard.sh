#!/usr/bin/env bash
# role-guard.sh - the shim between Claude Code's hooks (PreToolUse and UserPromptSubmit) and role-guard.py.
# bash + jq. It decides whether the session is SEATED; only a seated session reaches Python. Neither this file nor the
# guard ever prints permissionDecision "allow" (that would skip the owner's own permission prompts): an allow for a seated
# session is exit 0 plus one marker line the guard writes to file descriptor 3, and this file relays the guard's stdout
# (a claim line, a deny) unchanged. Everything else is exit 2 with a reason on stderr.
#
#   1. AGENTS_REPO names the repository. Without one, a session is unseated (exit 0) unless a role file exists for it (exit 2).
#   2. The switch is the file agents/seats.conf. With it absent AND no $HATCHERY_STATE/roles directory the shim drains stdin and exits 0. With the directory present a seated session (a role file) is denied: the switch is off.
#   3. Session id from the payload's top-level .session_id (jq; never a nested one). It must match ^[A-Za-z0-9-]+$. With the
#      switch on and no usable id (jq missing included) EVERY session is denied; with it off the shim exits 0.
#   4. Seated = a role file for the id, or the REGISTERED folder (agents/state/sessions/<sid>.json, not the payload's cwd, so a
#      cd does not unseat) under ROLES_DIR/coordinator or ROLES_DIR/strategist, or no registry entry and the payload's cwd is.
#      Unseated: exit 0, Python never runs.
#   5. Seated: timeout -k 1 7 python3 -I role-guard.py, payload on stdin, fd 3 to a file this shim reads afterwards.
#
# seats.conf is parsed (interface 8), never sourced: blank, #comment, or ROLES_DIR='abs path' / SECRET_PATHS_EXTRA='a|b'; an
# unknown key, an unquoted value, a duplicate key or a bad ROLES_DIR is invalid. Invalid = every session is denied, because
# the shim can no longer tell which are seated (fix or remove the file).
# Test overrides (only with HATCHERY_TEST=1): HATCHERY_STATE. No other file is read or written outside the repo and the state dir.
export LC_ALL=C
MARKER='ROLE_GUARD_ALLOW 1'
here="${BASH_SOURCE[0]%/*}"; [ "$here" = "${BASH_SOURCE[0]}" ] && here=.
GUARD="$here/role-guard.py"
td=""
trap '[ -n "$td" ] && rm -rf "$td"' EXIT
die() { printf 'role-guard: %s\n' "$1" >&2; exit 2; }

STATE=""
if [ "${HATCHERY_TEST:-}" = 1 ] && [ -n "${HATCHERY_STATE:-}" ]; then STATE="$HATCHERY_STATE"
elif [ -n "${HOME:-}" ]; then STATE="$HOME/.local/state/hatchery"; fi
REPO="${AGENTS_REPO:-}"
repo_ok=0
case "$REPO" in /*) [ -d "$REPO/agents" ] && repo_ok=1 ;; esac
on=0
if [ "$repo_ok" = 1 ] && { [ -e "$REPO/agents/seats.conf" ] || [ -L "$REPO/agents/seats.conf" ]; }; then on=1; fi
roles_exist=0
if [ -n "$STATE" ] && { [ -e "$STATE/roles" ] || [ -L "$STATE/roles" ]; }; then roles_exist=1; fi
# switch off and no seat ever opened on this host: nothing to do; stdin is drained so a large payload never meets a closed pipe
if [ "$on" = 0 ] && [ "$roles_exist" = 0 ]; then cat >/dev/null; exit 0; fi

in="$(cat)"
sid=""; pcwd=""
if command -v jq >/dev/null 2>&1; then
  sid="$(printf '%s' "$in" | jq -j 'if (.session_id|type)=="string" then .session_id else "" end' 2>/dev/null)"
  pcwd="$(printf '%s' "$in" | jq -j 'if (.cwd|type)=="string" then .cwd else "" end' 2>/dev/null)"
fi
if ! [[ "$sid" =~ ^[A-Za-z0-9-]+$ ]]; then
  [ "$on" = 1 ] && die "cannot identify this session (is jq installed?)"
  exit 0
fi
has_role_file=0
if [ -n "$STATE" ] && { [ -e "$STATE/roles/$sid" ] || [ -L "$STATE/roles/$sid" ]; }; then has_role_file=1; fi

if [ "$on" = 0 ]; then
  if [ "$has_role_file" = 1 ]; then
    [ "$repo_ok" = 1 ] || die "AGENTS_REPO is not set to a repository, and this session is a seat: denied"
    die "the switch is off (agents/seats.conf is absent); close this seat"
  fi
  exit 0
fi
[ -n "$STATE" ] || die "HOME is not set, so the role state directory cannot be found"

# ---- the switch is on: parse seats.conf (interface 8)
rp() { realpath -m -- "$1" 2>/dev/null || readlink -f -- "$1" 2>/dev/null; }
within() { [ "$1" = "$2" ] || [ "$2" = / ] || case "$1" in "${2%/}"/*) return 0 ;; *) return 1 ;; esac; }   # $1 equals or sits under $2
REPO_REAL="$(rp "$REPO")"; [ -n "$REPO_REAL" ] || die "cannot resolve AGENTS_REPO"
conf="$REPO/agents/seats.conf"
[ -f "$conf" ] && [ ! -L "$conf" ] || die "agents/seats.conf is not a regular file; fix or remove it"
[ "$(wc -c < "$conf")" -le 65536 ] 2>/dev/null || die "agents/seats.conf is larger than 64 KB"
[ "$(tr -d '\0' < "$conf" | wc -c)" = "$(wc -c < "$conf")" ] || die "agents/seats.conf contains a NUL byte"
roles_val=""; have_roles=0; have_extra=0
re="^(ROLES_DIR|SECRET_PATHS_EXTRA)='([^']*)'$"
while IFS= read -r line || [ -n "$line" ]; do
  [ -z "$line" ] && continue
  case "$line" in '#'*) continue ;; esac
  [[ "$line" =~ $re ]] || die "agents/seats.conf has a line that is not KEY='value' with a known key (ROLES_DIR, SECRET_PATHS_EXTRA)"
  case "${BASH_REMATCH[1]}" in
    ROLES_DIR) [ "$have_roles" = 0 ] || die "agents/seats.conf sets ROLES_DIR twice"; have_roles=1; roles_val="${BASH_REMATCH[2]}" ;;
    SECRET_PATHS_EXTRA) [ "$have_extra" = 0 ] || die "agents/seats.conf sets SECRET_PATHS_EXTRA twice"; have_extra=1 ;;
  esac
done < "$conf"
if [ "$have_roles" = 0 ]; then roles_val="${REPO_REAL%/*}/${REPO_REAL##*/}-roles"; fi
case "$roles_val" in /*) ;; *) die "ROLES_DIR in agents/seats.conf must be an absolute path" ;; esac
ROLES="$(rp "$roles_val")"; [ -n "$ROLES" ] || die "cannot resolve ROLES_DIR"
if within "$ROLES" "$REPO_REAL" || within "$REPO_REAL" "$ROLES"; then die "ROLES_DIR must not equal, contain or sit inside the repository"; fi

# ---- seated test
seated=$has_role_file
if [ "$seated" = 0 ]; then
  regcwd=""; have_reg=0
  reg="$REPO_REAL/agents/state/sessions/$sid.json"
  if [ "$(rp "$REPO_REAL/agents/state/sessions")" = "$REPO_REAL/agents/state/sessions" ] && [ -f "$reg" ] && [ ! -L "$reg" ]; then
    rsid="$(jq -j 'if (.session_id|type)=="string" then .session_id else "" end' "$reg" 2>/dev/null)"
    rcwd="$(jq -j 'if (.cwd|type)=="string" then .cwd else "" end' "$reg" 2>/dev/null)"
    if [ "$rsid" = "$sid" ]; then case "$rcwd" in /*) regcwd="$rcwd"; have_reg=1 ;; esac; fi
  fi
  if [ "$have_reg" = 1 ]; then test_cwd="$regcwd"; else test_cwd="$pcwd"; fi
  case "$test_cwd" in
    /*) tc="$(rp "$test_cwd")"
        for r in coordinator strategist; do within "$tc" "$ROLES/$r" && seated=1; done ;;
  esac
fi
[ "$seated" = 1 ] || exit 0

# ---- seated: Python decides, this shim fails closed
command -v python3 >/dev/null 2>&1 || die "python3 not found, and this session is a seat: denied"
command -v timeout >/dev/null 2>&1 || die "timeout not found, and this session is a seat: denied"
[ -f "$GUARD" ] || die "role-guard.py is missing beside the shim, and this session is a seat: denied"
td="$(mktemp -d 2>/dev/null)" || die "cannot create a temporary directory, and this session is a seat: denied"
out="$(printf '%s' "$in" | timeout -k 1 7 python3 -I "$GUARD" 3>"$td/m" 2>"$td/e")"; rc=$?
if [ "$rc" -ne 0 ]; then
  why="$(head -c 400 "$td/e" 2>/dev/null)"
  case "$rc" in 124|137) why="the guard timed out" ;; esac
  die "${why:-the guard exited $rc}"
fi
mark="$(head -c 64 "$td/m" 2>/dev/null)"
# a deny (or block) the guard wrote: relay it, exit 0
# (decision "block" is the UserPromptSubmit shape only; a PreToolUse payload is relayed on its permissionDecision alone)
ev="$(printf '%s' "$in" | jq -j 'if (.hook_event_name|type)=="string" then .hook_event_name else "" end' 2>/dev/null)"
if [ "$ev" = UserPromptSubmit ]; then jqf='(.hookSpecificOutput.permissionDecision == "deny") or (.decision == "block")'
else jqf='(.hookSpecificOutput.permissionDecision == "deny")'; fi
if [ -n "$out" ] && printf '%s' "$out" | jq -e "$jqf" >/dev/null 2>&1; then
  printf '%s\n' "$out"
  exit 0
fi
[ "$mark" = "$MARKER" ] || die "the guard gave no allow marker, and this session is a seat: denied"
if [ -n "$out" ]; then   # an allow may carry only the claim line
  [[ "$out" =~ ^\[role-guard\]\ role=(coordinator|strategist)$ ]] || die "the guard printed something unexpected, and this session is a seat: denied"
  printf '%s\n' "$out"
fi
exit 0
