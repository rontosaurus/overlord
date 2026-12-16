#!/usr/bin/env bash
# role.sh - which session is this, and which seat (if any) is it? Expansion stage (opt-in, experimental). Executable AND sourceable.
#   role.sh sid     the caller's CLI session id (empty if it cannot be resolved)
#   role.sh role    coordinator | strategist | unroled | unknown
#   role.sh conf    off | valid <ROLES_DIR> | invalid <why>      (the agents/seats.conf verdict; always exit 0)
# Sourced: agent_sid, agent_role, seats_conf_load (sets SC_STATE off|valid|invalid, SC_WHY, SC_ROLES_DIR, SC_EXTRA), need_repo, DEGRADE_MSG.
#
# Session: walk the process tree up from this shell; the nearest ancestor pid with a file <pid>.json in the CLI's sessions directory
#   ($HOME/.claude/sessions) names the session (.sessionId). An id is used only if it matches [A-Za-z0-9-]+. No registration, no jq, no
#   /proc = empty. Nothing here ever invents an id.
# Role (a seat is established by mechanism, never by a word): the registry entry agents/state/sessions/<sid>.json (field cwd) whose
#   realpath is under ROLES_DIR/<role>, or - when no registry entry exists - the current directory; else the role file
#   $HATCHERY_STATE/roles/<sid> (one word, coordinator or strategist). The folder wins; if folder and role file disagree, or the
#   registry entry, the role file or agents/seats.conf cannot be read, the answer is `unknown` (callers refuse). $AGENT_ROLE is never
#   consulted: an environment prefix cannot unscope a seat.
# agents/seats.conf is PARSED, never sourced. A valid line is empty (not whitespace-only), starts with '#', or matches ^(ROLES_DIR|SECRET_PATHS_EXTRA)='([^'\n]*)'$ ;
#   an unknown key, an unquoted value or a duplicate key is invalid; an empty file is valid (defaults); ROLES_DIR must be absolute and must
#   not equal, contain or sit inside the repo's realpath; it defaults to <parent of the repo>/<repo name>-roles.
# Needs AGENTS_REPO (the repo root). Test overrides, honoured only with HATCHERY_TEST=1: HATCHERY_STATE, HATCHERY_SESSIONS_DIR.
# Never prints anything but the answer. Needs bash, jq (session and registry reads), coreutils.

DEGRADE_MSG="this stage needs the desktop app's session tools; or use coordinate, which needs neither"

need_repo() {   # AGENTS_REPO must name an existing directory; Expansion scripts refuse (exit 2) without it
  case "${AGENTS_REPO:-}" in
    /*) [ -d "$AGENTS_REPO" ] && return 0 ;;
  esac
  echo "${1:-seats}: AGENTS_REPO must be set to the absolute path of this repo (the kit's SETUP puts it in Claude Code's settings)" >&2
  exit 2
}

_role_repo() { printf '%s' "${AGENTS_REPO:-}"; }

_state_dir() {   # outside the repo; the override exists only under the test flag
  if [ "${HATCHERY_TEST:-}" = 1 ] && [ -n "${HATCHERY_STATE:-}" ]; then printf '%s' "$HATCHERY_STATE"
  elif [ -n "${HOME:-}" ]; then printf '%s' "$HOME/.local/state/hatchery"; fi
}

_cli_sessions_dir() {
  if [ "${HATCHERY_TEST:-}" = 1 ] && [ -n "${HATCHERY_SESSIONS_DIR:-}" ]; then printf '%s' "$HATCHERY_SESSIONS_DIR"
  elif [ -n "${HOME:-}" ]; then printf '%s' "$HOME/.claude/sessions"; fi
}

agent_sid() {
  local d p s st hops=0
  command -v jq >/dev/null 2>&1 || return 0
  d="$(_cli_sessions_dir)"; [ -n "$d" ] && [ -d "$d" ] || return 0
  p=$$
  while [ "$hops" -lt 40 ] && [ -n "$p" ] && [ "$p" -gt 1 ] 2>/dev/null; do
    if [ -f "$d/$p.json" ] && [ ! -L "$d/$p.json" ]; then
      s=$(jq -r 'if (.sessionId | type) == "string" then .sessionId else empty end' "$d/$p.json" 2>/dev/null) || s=""
      case "$s" in ''|*[!A-Za-z0-9-]*) ;; *) printf '%s' "$s"; return 0 ;; esac
    fi
    st=$(cat "/proc/$p/stat" 2>/dev/null) || return 0   # no /proc: nothing resolves
    st=${st##*) }                                        # skip "pid (comm) " - comm may hold spaces and parentheses
    # shellcheck disable=SC2086
    set -- $st; p=${2:-}                                 # field 2 after the comm is the parent pid
    hops=$((hops + 1))
  done
  return 0
}

seats_conf_load() {
  SC_STATE=off; SC_WHY=""; SC_ROLES_DIR=""; SC_EXTRA=""
  local repo conf realrepo line key val rd seen_r=0 seen_e=0 re
  repo="$(_role_repo)"
  [ -n "$repo" ] || { SC_STATE=invalid; SC_WHY="AGENTS_REPO is not set"; return 0; }
  conf="$repo/agents/seats.conf"
  [ -e "$conf" ] || [ -L "$conf" ] || return 0   # the switch is the file's existence
  SC_STATE=invalid
  [ -f "$conf" ] && [ ! -L "$conf" ] && [ -r "$conf" ] && [ "$(wc -c < "$conf")" -le 65536 ] || { SC_WHY="agents/seats.conf is not a readable file"; return 0; }
  realrepo=$(realpath -- "$repo" 2>/dev/null) || { SC_WHY="cannot resolve the repo path"; return 0; }
  [ "$realrepo" != / ] || { SC_WHY="the repo cannot be the filesystem root"; return 0; }
  if [ "$(tr -d '\000' < "$conf" | wc -c)" != "$(wc -c < "$conf")" ]; then SC_WHY="agents/seats.conf holds a NUL byte"; return 0; fi
  re="^(ROLES_DIR|SECRET_PATHS_EXTRA)='([^']*)'\$"
  while IFS= read -r line || [ -n "$line" ]; do
    [ -z "$line" ] && continue
    case "$line" in '#'*) continue ;; esac
    if ! [[ $line =~ $re ]]; then SC_WHY="agents/seats.conf: a line is not KEY='value' (keys: ROLES_DIR, SECRET_PATHS_EXTRA)"; return 0; fi
    key=${BASH_REMATCH[1]}; val=${BASH_REMATCH[2]}
    case "$key" in
      ROLES_DIR)
        [ "$seen_r" = 0 ] || { SC_WHY="agents/seats.conf: ROLES_DIR appears twice"; return 0; }
        seen_r=1
        case "$val" in /*) ;; *) SC_WHY="agents/seats.conf: ROLES_DIR must be an absolute path"; return 0 ;; esac
        rd=$(realpath -m -- "$val" 2>/dev/null) || { SC_WHY="agents/seats.conf: ROLES_DIR cannot be resolved"; return 0; }
        if [ "$rd" = "$realrepo" ] || [ "$rd" = / ]; then SC_WHY="agents/seats.conf: ROLES_DIR must not equal or contain the repo"; return 0; fi
        case "$rd" in "$realrepo"/*) SC_WHY="agents/seats.conf: ROLES_DIR must not sit inside the repo"; return 0 ;; esac
        case "$realrepo" in "$rd"/*) SC_WHY="agents/seats.conf: ROLES_DIR must not contain the repo"; return 0 ;; esac
        SC_ROLES_DIR=$rd ;;
      SECRET_PATHS_EXTRA)
        [ "$seen_e" = 0 ] || { SC_WHY="agents/seats.conf: SECRET_PATHS_EXTRA appears twice"; return 0; }
        seen_e=1; SC_EXTRA=$val ;;
    esac
  done < "$conf"
  [ -n "$SC_ROLES_DIR" ] || SC_ROLES_DIR="$(dirname "$realrepo")/$(basename "$realrepo")-roles"
  SC_STATE=valid
  return 0
}

_under() { case "$1" in "$2"|"$2"/*) return 0 ;; esac; return 1; }   # $1 equals or is below $2

_role_file_role() {   # prints coordinator|strategist, "" (no file), or bad (a symlink, or content that is neither)
  local st f c
  st="$(_state_dir)"; [ -n "$st" ] || return 0
  f="$st/roles/$1"
  if [ -L "$f" ]; then printf bad; return 0; fi
  [ -e "$f" ] || return 0
  [ -f "$f" ] || { printf bad; return 0; }
  c=$(head -c 40 "$f" 2>/dev/null | head -n1)
  case "$c" in coordinator|strategist) printf '%s' "$c" ;; *) printf bad ;; esac
}

agent_role() {
  local sid repo reg cwd rcwd role folder="" rf r
  sid="$(agent_sid)"
  [ -n "$sid" ] || { printf unroled; return 0; }
  repo="$(_role_repo)"
  seats_conf_load
  [ "$SC_STATE" != invalid ] || { printf unknown; return 0; }
  rf="$(_role_file_role "$sid")"
  [ "$rf" != bad ] || { printf unknown; return 0; }
  if [ "$SC_STATE" = valid ]; then
    reg="$repo/agents/state/sessions/$sid.json"
    if [ -L "$reg" ]; then printf unknown; return 0; fi
    if [ -e "$reg" ]; then
      cwd=$(jq -r --arg s "$sid" 'if .session_id == $s and (.cwd | type) == "string" then .cwd else empty end' "$reg" 2>/dev/null) || cwd=""
      [ -n "$cwd" ] || { printf unknown; return 0; }
    else
      cwd=$(pwd -P 2>/dev/null) || cwd=""   # no registry entry: the process's own folder is the only evidence there is
    fi
    if [ -n "$cwd" ]; then
      rcwd=$(realpath -m -- "$cwd" 2>/dev/null) || rcwd=""
      for role in coordinator strategist; do
        r=$(realpath -m -- "$SC_ROLES_DIR/$role" 2>/dev/null) || continue
        if [ -n "$rcwd" ] && _under "$rcwd" "$r"; then folder=$role; break; fi
      done
    fi
  fi
  if [ -n "$folder" ] && [ -n "$rf" ] && [ "$folder" != "$rf" ]; then printf unknown; return 0; fi
  if [ -n "$folder" ]; then printf '%s' "$folder"; return 0; fi
  if [ -n "$rf" ]; then printf '%s' "$rf"; return 0; fi
  printf unroled
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-role}" in
    sid)  agent_sid; echo ;;
    role) agent_role; echo ;;
    conf) seats_conf_load
          case "$SC_STATE" in off) echo off ;; valid) echo "valid $SC_ROLES_DIR" ;; *) echo "invalid $SC_WHY" ;; esac ;;
    *)    echo "usage: role.sh sid|role|conf" >&2; exit 2 ;;
  esac
fi
