#!/usr/bin/env python3
"""handoff.py - the checks behind agents/bin/handoff (Expansion stage, opt-in, experimental). Stdlib only. Run with `python3 -I`.

  handoff.py ask-check <ask>         print the repo-relative path of an ask file, or exit 2: it must sit DIRECTLY under agents/state/asks/,
                                     be named YYYY-MM-DD-<n>-<slug>.md, and be a regular file that is not a symlink
  handoff.py path-check <handoff>    the same for a handoff file under agents/state/handoffs/
  handoff.py branch                  print MAIN_BRANCH from agents/estate.env (default main); exit 2 if it is not a plain branch name
  handoff.py lint <file|->...        exit 2 when the text names a target on the never-send list (H1_PATTERNS, parsed from estate.env and
                                     guard.conf the way guard-bash.sh does; an empty list checks nothing). Files are repo-relative.
  handoff.py answered <handoff>      print `answered` and exit 0, else print `not answered` (reason on stderr) and exit 1

`answered` is a plain check of committed text, nothing more: the COMMITTED handoff blob on MAIN_BRANCH names an ask in its front matter
(`ask:`, a path directly under agents/state/asks/); the COMMITTED blob of that ask (a regular file in the tree, never a symlink) has a
`## View` heading whose very next line is `handoff: <handoff file name>` (with or without `.md`). A working-tree copy never counts; no
timestamp is compared and no liveness check is made. A handoff authorises nothing mechanically in the kit, so nothing here is a gate.

Paths are repo-relative and resolve against AGENTS_REPO, never the current directory. Exit 2 = a refusal or a usage error.
"""
import os
import re
import subprocess
import sys
from pathlib import Path

ASK_RE = re.compile(r"^\d{4}-\d{2}-\d{2}-\d+-[a-z0-9][a-z0-9-]*\.md$")
BRANCH_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._/-]{0,99}$")
H1_ADVICE = "describe the person or channel without naming it (the owner's never-send list is agents/guard.conf)"


class Refuse(Exception):
    pass


def repo():
    r = os.environ.get("AGENTS_REPO", "")
    if not r.startswith("/") or not os.path.isdir(r):
        raise Refuse("AGENTS_REPO must be set to the absolute path of this repo")
    return Path(os.path.realpath(r))


def _direct(rt, arg, sub, name_ok):
    """arg -> repo-relative path of a regular, non-symlink file directly under agents/state/<sub>/ (it need not exist when must_exist is False)."""
    if not arg or "\0" in arg or "\n" in arg:
        raise Refuse("empty or malformed path")
    p = Path(arg)
    if ".." in p.parts:
        raise Refuse(f"{arg}: a path with .. in it is refused")
    if not p.is_absolute():
        p = rt / p
    p = Path(os.path.normpath(str(p)))   # lexical: a symlinked component is caught by the realpath comparison below
    base = rt / "agents" / "state" / sub
    if p.parent != base:
        raise Refuse(f"{arg}: not directly inside agents/state/{sub}/")
    if not name_ok(p.name):
        raise Refuse(f"{p.name}: not a valid {sub[:-1]} file name")
    if os.path.realpath(str(base)) != str(base):
        raise Refuse(f"agents/state/{sub} (or a folder above it) is a symlink")
    return p


def ask_rel(rt, arg, must_exist=True):
    p = _direct(rt, arg, "asks", lambda n: bool(ASK_RE.match(n)))
    if must_exist and (p.is_symlink() or not p.is_file()):
        raise Refuse(f"{p.name}: not a regular file (missing, or a symlink)")
    return f"agents/state/asks/{p.name}"


def handoff_rel(rt, arg, must_exist=True):
    p = _direct(rt, arg, "handoffs", lambda n: bool(ASK_RE.match(n)))
    if must_exist and (p.is_symlink() or not p.is_file()):
        raise Refuse(f"{p.name}: not a regular file (missing, or a symlink)")
    return f"agents/state/handoffs/{p.name}"


def _conf_values(path, key):
    """Last value of KEY in a KEY=VALUE file, parsed as text the way guard-bash.sh does (never sourced); None if absent."""
    val = None
    try:
        text = path.read_text(errors="surrogateescape")
    except FileNotFoundError:
        return None
    except OSError as e:
        raise Refuse(f"{path.name}: unreadable ({e.strerror})")
    for line in text.split("\n"):
        k, sep, v = line.partition("=")
        if not sep or k.strip() != key:
            continue
        v = v.strip().rstrip("\r").strip()
        if len(v) >= 2 and v[0] == v[-1] and v[0] in "'\"":
            v = v[1:-1]
        val = v
    return val


def main_branch(rt):
    v = _conf_values(rt / "agents" / "estate.env", "MAIN_BRANCH") or "main"
    if not BRANCH_RE.match(v) or ".." in v or v.endswith((".lock", "/")):
        raise Refuse("MAIN_BRANCH in agents/estate.env is not a plain branch name")
    return v


def h1_patterns(rt):
    pat = None
    for name in ("estate.env", "guard.conf"):
        v = _conf_values(rt / "agents" / name, "H1_PATTERNS")
        if v is not None:
            pat = v
    return pat or ""


def lint_text(rt, text):
    """None when clean, else the refusal sentence. grep itself judges the pattern, so the answer is the guard's answer."""
    pat = h1_patterns(rt)
    if not pat:
        return None
    r = subprocess.run(["grep", "-Eiq", "--", pat], input=text.encode("utf-8", "surrogateescape"), capture_output=True, timeout=10)
    if r.returncode == 0:
        return f"refused: the text names a target on the never-send list; {H1_ADVICE}"
    if r.returncode == 1:
        return None
    raise Refuse("H1_PATTERNS does not compile as an extended regular expression")


def _git(rt, *args):
    return subprocess.run(["git", "--no-optional-locks", "-C", str(rt), *args], capture_output=True, timeout=15)


def _blob(rt, branch, rel):
    """(text, None) of the committed blob, or (None, reason). A symlink or other non-regular tree entry is refused."""
    ls = _git(rt, "ls-tree", f"refs/heads/{branch}", "--", rel)
    if ls.returncode != 0 or not ls.stdout.strip():
        return None, f"{rel}: not committed on {branch}"
    mode = ls.stdout.split(None, 1)[0].decode()
    if mode not in ("100644", "100755"):
        return None, f"{rel}: not a regular file in the tree (mode {mode})"
    r = _git(rt, "show", f"refs/heads/{branch}:{rel}")
    if r.returncode != 0:
        return None, f"{rel}: cannot read the committed blob"
    return r.stdout.decode("utf-8", "replace"), None


def front(text):
    m = re.match(r"---\n(.*?)\n---(\n|$)", text, re.S)
    fm = {}
    if m:
        for line in m.group(1).split("\n"):
            k, sep, v = line.partition(":")
            if not sep:
                continue
            k = k.strip()
            if k in fm:
                raise Refuse(f"front matter repeats the key {k}")
            fm[k] = v.strip()
    return fm


def has_answer(text, name):
    """A `## View` heading (outside code fences) whose very next line is `handoff: <name>` or `handoff: <name without .md>`."""
    want = {f"handoff: {name}", f"handoff: {name[:-3]}" if name.endswith(".md") else f"handoff: {name}"}
    lines = text.split("\n")
    fence = False
    for i, line in enumerate(lines):
        s = line.lstrip()
        if s.startswith("```") or s.startswith("~~~"):
            fence = not fence
            continue
        if fence or not re.match(r"## View(\s|$)", line):
            continue
        if i + 1 < len(lines) and lines[i + 1].rstrip() in want:
            return True
    return False


def answered(rt, arg):
    rel = handoff_rel(rt, arg, must_exist=False)
    branch = main_branch(rt)
    htext, why = _blob(rt, branch, rel)
    if htext is None:
        return False, why
    try:
        fm = front(htext)
        if not fm.get("ask"):
            return False, f"{rel}: the handoff names no ask"
        if fm["ask"].startswith("/"):
            return False, f"{rel}: ask: must be a repo-relative path"
        arel = ask_rel(rt, fm["ask"], must_exist=False)
    except Refuse as e:
        return False, f"{rel}: {e}"
    atext, why = _blob(rt, branch, arel)
    if atext is None:
        return False, why
    name = Path(rel).name
    if not has_answer(atext, name):
        return False, f"{arel}: no `## View` whose first line is `handoff: {name}`"
    return True, ""


def contained_file(rt, arg):
    p = Path(arg)
    if not p.is_absolute():
        p = rt / p
    real = Path(os.path.realpath(str(p)))
    if real != rt and rt not in real.parents:
        raise Refuse(f"{arg}: outside the repo")
    if not real.is_file():
        raise Refuse(f"{arg}: not a readable file")
    return real


def main(argv):
    try:
        rt = repo()
        if len(argv) == 2 and argv[0] == "ask-check":
            print(ask_rel(rt, argv[1]))
            return 0
        if len(argv) == 2 and argv[0] == "path-check":
            print(handoff_rel(rt, argv[1]))
            return 0
        if len(argv) == 1 and argv[0] == "branch":
            print(main_branch(rt))
            return 0
        if len(argv) >= 2 and argv[0] == "lint":
            bad = 0
            for a in argv[1:]:
                if a == "-":
                    text, label = sys.stdin.buffer.read().decode("utf-8", "surrogateescape"), "stdin"
                else:
                    text, label = contained_file(rt, a).read_text(errors="surrogateescape"), a
                why = lint_text(rt, text)
                if why:
                    print(f"handoff: {label}: {why}", file=sys.stderr)
                    bad = 2
            return bad
        if len(argv) == 2 and argv[0] == "answered":
            ok, why = answered(rt, argv[1])
            if ok:
                print("answered")
                return 0
            print("not answered")
            print(f"handoff: {why}", file=sys.stderr)
            return 1
    except Refuse as e:
        print(f"handoff: {e}", file=sys.stderr)
        return 2
    except (OSError, subprocess.SubprocessError) as e:
        print(f"handoff: {type(e).__name__}: {e}", file=sys.stderr)
        return 2
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
