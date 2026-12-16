#!/usr/bin/env bash
# sense: uncommitted tracked changes that have sat for more than a day. One row per repo with any.
# Repos: this one, plus every path in SENSE_REPOS (space delimited; the
# environment, or the SENSE_REPOS= line of agents/estate.env, read as text and never sourced).
# Only TRACKED files that differ from HEAD count (untracked files do not), and only when the newest such
# file was last modified more than a day ago, so work in progress today is never reported. That is also
# why an attended session's own files, which its owner commits by path at the end of each cycle, are
# not reported inside that window.
# Row format: severity<TAB>what<TAB>evidence<TAB>fix-list<TAB>runbook
# The fix-list is `hand`: finishing or discarding someone's edit is for the owner to say.
command -v git >/dev/null 2>&1 || exit 0
self="$(cd "$(dirname "$0")/../.." 2>/dev/null && pwd)"
# estate.env is never sourced (config is data, not code): read the one key as text.
extra="${SENSE_REPOS:-}"
if [ -z "$extra" ] && [ -f "$self/agents/estate.env" ]; then
  extra="$(sed -n 's/^SENSE_REPOS=//p' "$self/agents/estate.env" | tail -1 | sed -e 's/^["'"'"']//' -e 's/["'"'"']$//')"
fi
repos="$self $extra"
now="$(date +%s)"; age=86400
for r in $repos; do
  [ -d "$r" ] || continue
  top="$(git -C "$r" rev-parse --show-toplevel 2>/dev/null)" || continue
  files="$(git -C "$top" diff --name-only HEAD 2>/dev/null)" || continue
  [ -n "$files" ] || continue
  newest=0; n=0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    n=$((n + 1))
    m="$(stat -c %Y -- "$top/$f" 2>/dev/null || stat -f %m -- "$top/$f" 2>/dev/null || echo 0)"
    [ "$m" -gt "$newest" ] && newest=$m
  done <<< "$files"
  [ "$n" -gt 0 ] || continue
  # a deleted file has no mtime (0); if every changed file is a deletion there is no age to read, so report it
  if [ "$newest" -gt 0 ] && [ $((now - newest)) -le "$age" ]; then continue; fi
  first="$(printf '%s\n' "$files" | head -3 | tr '\n' ' ' | tr '\t' ' ')"
  printf 'warn\tuncommitted work: %s\t%s tracked file(s) changed, newest edit %s h ago: %s\thand\t-\n' \
    "$(basename "$top")" "$n" "$([ "$newest" -gt 0 ] && echo $(( (now - newest) / 3600 )) || echo '?')" "$first" | cut -c1-300
done
exit 0
