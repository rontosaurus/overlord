#!/usr/bin/env python3
"""role-guard.py - the Expansion role guard. Python 3 standard library only, started by role-guard.sh as `python3 -I`.

The shim decides that a session is seated (a role file under $HATCHERY_STATE/roles, or a registered folder under ROLES_DIR)
and runs this file for it. This file is therefore only ever the judge of a seated session; if it finds no role it denies.
It reads one hook payload on stdin and answers in one of three ways:
  allow  exit 0, an optional claim line on stdout, and the marker line on file descriptor 3 (interface 12).
         This file never emits permissionDecision "allow": that would skip the owner's own permission prompts.
  deny   exit 0 and a JSON permissionDecision "deny" (PreToolUse) or decision "block" (UserPromptSubmit) on stdout,
         and no marker. The shim relays it.
  crash  any unexpected exception is a deny plus a line in agents/state/runs/role-guard.log.
Deadline: 5 s for everything, one budget shared with the guard-bash.sh child.

Expansion: coordinator (facts and routing, read-only plus its own files) and strategist (read-only plus its own files).
A seat is established only by mechanism: the session's REGISTERED working folder (agents/state/sessions/<sid>.json, written
by session-start.sh) under ROLES_DIR/<role>, kept in a role file outside the repo. A role is never claimed from a prompt, a
message or an environment variable. A payload that carries agent_id or agent_type (a subagent) is denied for every tool.

Rules by tool: see docs of the kit (SEATS.md). Bash is one simple command, no shell syntax at all, run through
guard-bash.sh first, then either a tool under agents/bin that matches a declared argv shape or `git` under the read rule.
Test overrides (only with HATCHERY_TEST=1): HATCHERY_STATE, ROLE_GUARD_TEST_CRASH, ROLE_GUARD_TEST_HANG.
"""
import fnmatch, json, os, re, stat, subprocess, sys, time, unicodedata
sys.dont_write_bytecode = True

DEADLINE = time.monotonic() + 5.0
MARKER = b"ROLE_GUARD_ALLOW 1\n"
SEATS = ("coordinator", "strategist")
CODE = {"coordinator": "COORD", "strategist": "STRAT"}
PEER_STAR = {"coordinator": "star-STRAT", "strategist": "star-COORD"}
HERE = os.path.dirname(os.path.realpath(__file__))
TEST = os.environ.get("HATCHERY_TEST") == "1"
SID_RE = re.compile(r"[A-Za-z0-9-]+")
CONF_LINE = re.compile(r"(ROLES_DIR|SECRET_PATHS_EXTRA)='([^'\n]*)'")
MAX_PAYLOAD = 16 * 1024 * 1024


class Deny(Exception):
    pass


def deny(why):
    raise Deny(why)


def left():
    r = DEADLINE - time.monotonic()
    if r <= 0.05:
        deny("the guard's 5 s budget is spent")
    return r


def is_in(p, pre):
    return p == pre or p.startswith(pre.rstrip("/") + "/")


def own_scratch(rp):
    """The session's own scratchpad only: <scratch root>/<project>/<own session id>/... (never another session's)."""
    if not E.scratch or not is_in(rp, E.scratch) or rp == E.scratch:
        return False
    rel = rp[len(E.scratch.rstrip("/")) + 1:].split("/")
    return len(rel) >= 2 and rel[1] == E.sid


# ---------------------------------------------------------------- environment, switch, seats.conf (interface 8)
class Env:
    pass


E = Env()


def setup():
    repo = os.environ.get("AGENTS_REPO", "")
    if not repo or not os.path.isabs(repo) or not os.path.isdir(os.path.join(repo, "agents")):
        deny("AGENTS_REPO is not set to a repository (Expansion needs it in the user settings)")
    E.repo_env = repo
    E.rp = os.path.realpath(repo)
    E.uid = os.geteuid()
    home = os.environ.get("HOME", "")
    if TEST and os.environ.get("HATCHERY_STATE"):
        E.state = os.environ["HATCHERY_STATE"]
    elif home and os.path.isabs(home):
        E.state = os.path.join(home, ".local", "state", "hatchery")
    else:
        deny("HOME is not set, so the role state directory cannot be found")
    if not os.path.isabs(E.state):
        deny("the role state directory is not an absolute path")
    E.state_real = os.path.realpath(E.state)
    E.home = os.path.realpath(home) if home and os.path.isabs(home) else None
    E.S = E.rp + "/agents/state"
    conf = parse_conf()
    if conf is None:
        deny("the switch is off (agents/seats.conf is absent); close this seat")
    E.roles, E.extra = conf
    sp = os.path.realpath("/tmp/claude-%d" % E.uid)
    E.scratch = sp if not any(is_in(sp, x) or is_in(x, sp) for x in (E.rp, E.roles, E.state_real)) else None
    E.secret_abs = built_in_secret_paths(home)


def parse_conf():
    """Interface 8. None = switch off. Raises Deny on anything unreadable or invalid. Returns (realpath ROLES_DIR, [extra paths])."""
    p = os.path.join(E.rp, "agents", "seats.conf")
    try:
        lst = os.lstat(p)
    except FileNotFoundError:
        return None
    except OSError as e:
        deny("agents/seats.conf cannot be read (%s)" % e.__class__.__name__)
    if not stat.S_ISREG(lst.st_mode):
        deny("agents/seats.conf is not a regular file (a symlink or a directory is refused)")
    if lst.st_size > 65536:
        deny("agents/seats.conf is larger than 64 KB")
    try:
        fd = os.open(p, os.O_RDONLY | os.O_NOFOLLOW)
        try:
            data = os.read(fd, 65537)
        finally:
            os.close(fd)
    except OSError as e:
        deny("agents/seats.conf cannot be read (%s)" % e.__class__.__name__)
    if b"\0" in data:
        deny("agents/seats.conf contains a NUL byte")
    seen = {}
    for line in data.decode("utf-8", "surrogateescape").split("\n"):
        if line == "" or line.startswith("#"):
            continue
        m = CONF_LINE.fullmatch(line)
        if not m:
            deny("agents/seats.conf has a line that is not KEY='value' with a known key (ROLES_DIR, SECRET_PATHS_EXTRA)")
        if m.group(1) in seen:
            deny("agents/seats.conf sets %s twice" % m.group(1))
        seen[m.group(1)] = m.group(2)
    roles = seen["ROLES_DIR"] if "ROLES_DIR" in seen else os.path.join(os.path.dirname(E.rp), os.path.basename(E.rp) + "-roles")
    if not roles.startswith("/"):
        deny("ROLES_DIR in agents/seats.conf must be an absolute path")
    rr = os.path.realpath(roles)
    if is_in(rr, E.rp) or is_in(E.rp, rr):
        deny("ROLES_DIR must not equal, contain or sit inside the repository")
    return rr, [x for x in seen.get("SECRET_PATHS_EXTRA", "").split("|") if x]


# ---------------------------------------------------------------- role state outside the repo (interface 3)
def roles_dir(create=False):
    d = os.path.join(E.state, "roles")
    try:
        st = os.lstat(d)
    except FileNotFoundError:
        if not create:
            return None
        os.makedirs(E.state, mode=0o700, exist_ok=True)
        try:
            os.mkdir(d, 0o700)
        except FileExistsError:   # a concurrent first sight made it; it is checked below like any other
            pass
        st = os.lstat(d)
    if not stat.S_ISDIR(st.st_mode) or st.st_uid != E.uid or st.st_mode & 0o022:
        deny("the role state directory is a symlink, not a directory, not ours, or writable by others")
    return d


def read_role_file(sid):
    d = roles_dir()
    if d is None:
        return None
    f = os.path.join(d, sid)
    try:
        st = os.lstat(f)
    except FileNotFoundError:
        return None
    if not stat.S_ISREG(st.st_mode) or st.st_uid != E.uid:
        deny("the role file for this session is a symlink, not a regular file, or not ours")
    fd = os.open(f, os.O_RDONLY | os.O_NOFOLLOW)
    try:
        data = os.read(fd, 64)
    finally:
        os.close(fd)
    for r in SEATS:
        if data == (r + "\n").encode():
            return r
    deny("the role file for this session holds something other than coordinator or strategist")


def write_role_file(sid, role):
    d = roles_dir(create=True)
    tmp = os.path.join(d, ".%s.%d.tmp" % (sid, os.getpid()))
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    try:
        os.write(fd, (role + "\n").encode())
    finally:
        os.close(fd)
    try:
        os.link(tmp, os.path.join(d, sid))   # atomic and never replaces: a concurrent first sight loses harmlessly
    except FileExistsError:
        pass
    finally:
        os.unlink(tmp)


def registry_cwd(sid):
    """The working folder the session registered at its start; None when there is no usable entry (then the payload's cwd decides)."""
    sdir = E.S + "/sessions"
    if os.path.realpath(sdir) != sdir:
        return None
    f = sdir + "/" + sid + ".json"
    try:
        st = os.lstat(f)
        if not stat.S_ISREG(st.st_mode) or st.st_size > 65536:
            return None
        with open(f, "rb") as fh:
            d = json.loads(fh.read().decode("utf-8"))
    except Exception:
        return None
    if not isinstance(d, dict) or d.get("session_id") != sid:
        return None
    c = d.get("cwd")
    return c if isinstance(c, str) and c.startswith("/") else None


def role_in(cwd):
    rp = os.path.realpath(cwd)
    for r in SEATS:
        if is_in(rp, E.roles + "/" + r):
            return r
    return None


def resolve_role(sid, payload_cwd):
    fr = read_role_file(sid)
    reg = registry_cwd(sid)
    dr = role_in(reg if reg is not None else payload_cwd)
    if fr and dr and fr != dr:
        deny("the registered folder says %s but the role file says %s" % (dr, fr))
    role = dr or fr
    if not role:
        deny("no role resolves for this session (the shim saw a seat, this guard does not)")
    if not fr:
        write_role_file(sid, role)
        if read_role_file(sid) != role:
            deny("the role file could not be established")
    return role


# ---------------------------------------------------------------- credential paths, scratchpad
CRED_NAMES = {".ssh", ".gnupg", ".aws", ".kube", ".config", ".claude", ".netrc", ".git-credentials", ".claude.json"}
ENV_RE = re.compile(r"\.env|\.env\..*|\..*\.env")
HIST_RE = re.compile(r"\.[A-Za-z0-9_-]*_history")
SYS_CRED = ("/etc/ssh", "/etc/shadow", "/proc")
GLOB_PROBES = sorted(CRED_NAMES - {".claude.json"}) + [".env", ".bash_history", ".zsh_history"]


def built_in_secret_paths(home):
    out = list(SYS_CRED)
    hs = {h for h in (home, E.home) if h and os.path.isabs(h)}
    for h in hs:
        out += [os.path.join(h, n) for n in sorted(CRED_NAMES) + [".env", ".bash_history", ".zsh_history"]]
    for e in E.extra:
        if e.startswith("/"):
            out += [e.rstrip("/") or "/", os.path.realpath(e)]
    return out


def cred_comp(c):
    return c in CRED_NAMES or ENV_RE.fullmatch(c) is not None or HIST_RE.fullmatch(c) is not None


def cred_path(*forms):
    """True when any of the path forms (as written, normalised, real) names a credential."""
    for p in forms:
        if any(cred_comp(c) for c in p.split("/") if c):
            return True
        if any(is_in(p, sp) for sp in SYS_CRED):
            return True
        for e in E.extra:
            if (e.startswith("/") and (is_in(p, e.rstrip("/") or "/") or is_in(p, os.path.realpath(e)))) or (not e.startswith("/") and e in p):
                return True
    return False


def glob_names_cred(text):
    """A glob or pattern whose component could match a credential name (a component of only wildcards does not count)."""
    for comp in text.split("/"):
        core = comp.lstrip("*?")
        if core and (core[0] in ".[") and any(fnmatch.fnmatchcase(n, comp) for n in GLOB_PROBES):
            return True
        if cred_comp(comp):
            return True
    return False


def dir_has_cred(d):
    """A directory that contains a credential path: the built-in absolute set, and (inside the repo, the role folders or the
    scratchpad) a bounded walk for credential-shaped names."""
    if any(is_in(sp, d) for sp in E.secret_abs):
        return True
    if not os.path.isdir(d):
        return False
    if not (is_in(d, E.rp) or is_in(d, E.roles) or (E.scratch and is_in(d, E.scratch))):
        return False
    n = 0
    for _root, dirs, files in os.walk(d, followlinks=False):
        if ".git" in dirs:
            dirs.remove(".git")
        for name in dirs + files:
            n += 1
            if n % 1000 == 0:
                left()
            if n > 50000:
                deny("too many entries under %s to check for credential files; name a smaller directory" % d)
            if cred_comp(name):
                return True
    return False


def abs_path(p, cwd, expand):
    if not isinstance(p, str) or not p or "\0" in p:
        deny("a path argument is missing or not text")
    if "$" in p or "`" in p:
        deny("cannot resolve the path %r (variables and substitutions are not followed)" % p[:80])
    if p.startswith("~"):
        if not expand:
            deny("a leading ~ is not expanded here; give an absolute path")
        p = os.path.expanduser(p)
    return p if os.path.isabs(p) else os.path.join(cwd, p)


def protected_paths():
    ps = [E.S + "/handoffs", E.S + "/ceiling.json", E.rp + "/agents/guard.conf", E.rp + "/agents/seats.conf", E.rp + "/agents/estate.env",
          E.rp + "/agents/bin", E.rp + "/agents/hooks", E.rp + "/.claude", E.rp + "/.git", E.state_real, E.roles, HERE, os.path.dirname(HERE)]
    return ps


# ---------------------------------------------------------------- Edit / Write
WRITE_TOOLS = {"Edit": "file_path", "Write": "file_path", "MultiEdit": "file_path", "NotebookEdit": "notebook_path"}


def write_scope(role, rp):
    S = E.S
    if role == "coordinator":
        if own_scratch(rp):
            return True
        return any(is_in(rp, S + "/" + d) for d in ("asks", "debriefs", "scratch")) or rp in (S + "/status-requests.md", S + "/carry/coordinator.md")
    return rp in {S + "/" + f for f in ("arc.md", "priorities.md", "next.md", "threads.md", "carry/strategist.md")} or is_in(rp, S + "/brief")


def on_write(role, tool, tin, cwd):
    if WRITE_TOOLS[tool] not in tin:
        deny("%s needs its %s" % (tool, WRITE_TOOLS[tool]))
    fields = [k for k in ("file_path", "notebook_path") if k in tin]   # every path the call carries must pass
    for k in fields:
        raw = tin[k]
        if not isinstance(raw, str) or not raw:
            deny("%s is empty or not text" % k)
        if any(c in raw for c in "{*?["):
            deny("write target %r contains a glob or brace character; name the file" % raw[:80])
        p = abs_path(raw, cwd, expand=False)
        rp = os.path.realpath(p)
        for form in (raw, p, rp):
            if any(c.startswith(".git") for c in form.split("/")):
                deny("a seat never writes a .git* path (%s)" % rp)
        for pp in protected_paths():
            if is_in(rp, pp):
                hint = " Handoffs are the adjutant's: a seat cannot author what it acts on." if pp.endswith("/handoffs") else ""
                deny("%s may not write %s (the owner's gate, state or hook files).%s" % (role, rp, hint))
        if not write_scope(role, rp):
            deny("%s may not write %s (outside its write scope)" % (role, rp))


# ---------------------------------------------------------------- Read / Grep / Glob
def read_target(tool, label, raw, cwd):
    p = abs_path(raw, cwd, expand=True)
    norm = os.path.normpath(p)
    rp = os.path.realpath(p)
    if cred_path(raw, p, norm, rp):
        deny("%s of a credential path is denied (%s)" % (tool, label))
    if is_in(rp, "/proc"):
        deny("/proc is denied (environ would put tokens in the transcript)")
    for pp in (E.state_real,):
        if is_in(rp, pp):
            deny("the role state directory is not readable by a seat")
    if E.scratch and is_in(rp, E.scratch) and not own_scratch(rp):
        deny("a seat reads only its own session's scratchpad, /tmp/claude-<uid>/<project>/<its session id>/ (%s)" % rp)
    if E.home and is_in(rp, E.home) and not (is_in(rp, E.rp) or is_in(rp, E.roles) or (E.scratch and is_in(rp, E.scratch))):
        deny("under the home folder a seat reads only the repository, its role folders and its own scratchpad (%s)" % rp)
    return rp


def on_read(role, tool, tin, cwd):
    if tool == "Read":
        read_target(tool, "file_path", tin.get("file_path"), cwd)
        return
    base = tin.get("path")
    if base is None or base == "":
        base = cwd
    rp = read_target(tool, "path", base, cwd)
    if dir_has_cred(rp):
        deny("%s over %s is denied: the directory contains a credential path (name a smaller directory)" % (tool, rp))
    pat = tin.get("glob") if tool == "Grep" else tin.get("pattern")
    if pat in (None, ""):
        return
    if not isinstance(pat, str) or "\0" in pat or ".." in pat.split("/"):
        deny("%s pattern is not usable (no .. components)" % tool)
    if glob_names_cred(pat):
        deny("%s pattern names or could match a credential path" % tool)
    if pat.startswith(("/", "~")):
        pre = []
        for comp in os.path.expanduser(pat).split("/"):
            if any(c in comp for c in "*?["):
                break
            pre.append(comp)
        d = os.path.realpath("/".join(pre) or "/")
        read_target(tool, "pattern", d, cwd)
        if dir_has_cred(d):
            deny("%s pattern is rooted at a directory that contains a credential path" % tool)


# ---------------------------------------------------------------- Bash
BAN = set(";&|<>$`(){}\\\n")


def parse_simple(cmd):
    import shlex
    for ch in cmd:
        if ch in BAN:
            deny("a seat runs one simple command: %r is shell syntax and is not allowed anywhere in the line" % ch)
        if unicodedata.category(ch) == "Cc":
            deny("a control character in the command line is denied")
    q = None
    start = True
    for ch in cmd:
        if q:
            if ch == q:
                q = None
            continue
        if ch in "'\"":
            q = ch
            start = False
        elif ch == " ":
            start = True
        else:
            if ch in "*?[~#":
                deny("an unquoted %r is denied (glob, home and comment characters are not allowed unquoted)" % ch)
            if ch == "=" and start:
                deny("an unquoted word starting with = is denied")
            start = False
    if q:
        deny("unbalanced quote in the command line")
    try:
        words = shlex.split(cmd, comments=False, posix=True)
    except ValueError as e:
        deny("the command line cannot be parsed (%s)" % e)
    if not words:
        deny("empty command")
    return words


def run_guard_bash(raw_text, role):
    gb = os.path.join(HERE, "guard-bash.sh")
    if not os.path.isfile(gb):
        deny("guard-bash.sh is missing beside the guard")
    env = dict(os.environ)
    env["AGENT_ROLE"] = role
    env["AGENTS_REPO"] = E.repo_env
    try:
        r = subprocess.run(["bash", gb], input=raw_text, capture_output=True, text=True, env=env, timeout=left())
    except subprocess.TimeoutExpired:
        deny("guard-bash.sh did not finish inside the deadline")
    except OSError as e:
        deny("guard-bash.sh could not be started (%s)" % e.__class__.__name__)
    if r.returncode == 2:
        deny((r.stderr.strip() or "blocked by guard-bash.sh")[:400])
    if r.returncode != 0:
        deny("guard-bash.sh failed (exit %d)" % r.returncode)
    out = r.stdout.strip()
    if out:
        why = "guard-bash.sh answered with something other than silence"
        try:
            j = json.loads(out)
            h = j.get("hookSpecificOutput", {}) if isinstance(j, dict) else {}
            why = str(h.get("permissionDecisionReason") or j.get("reason") or why)
        except Exception:
            pass
        deny(why[:400])


def s_text(a, role):
    return a != "" and not a.startswith("-") and len(a) <= 2000


def s_sid(a, role):
    return re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9-]{0,99}", a) is not None


def s_idd(a, role):
    return a == "-" or (re.fullmatch(r"[a-z0-9][a-z0-9._-]{0,79}", a) is not None and ".." not in a)


def s_kword(a, role):
    return re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._:-]{0,79}", a) is not None and ".." not in a


def s_own(a, role):
    return a == CODE[role]


def s_rolew(a, role):
    return a == role


def s_kind(a, role):
    return a in ("rotate", "done")


def repo_rel(a):
    return a != "" and not a.startswith(("/", "~", "-")) and ".." not in a.split("/") and not any(c in a for c in "*?[{")


def s_carry(a, role):
    """The seat's own carry file, repo-relative, resolved against the repo (never the cwd)."""
    return repo_rel(a) and os.path.realpath(os.path.join(E.rp, a)) == E.S + "/carry/" + role + ".md"


def s_carry_or_dash(a, role):
    return a == "-" or s_carry(a, role)


def s_hfile(a, role):
    if not repo_rel(a) or not a.startswith("agents/state/handoffs/"):
        return False
    name = a[len("agents/state/handoffs/"):]
    return re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]{0,120}\.md", name) is not None and ".." not in name and \
        os.path.realpath(os.path.join(E.rp, a)) == os.path.realpath(E.S + "/handoffs") + "/" + name


SLOTS = {"text": s_text, "sid": s_sid, "idd": s_idd, "kword": s_kword, "own": s_own, "role": s_rolew, "kind": s_kind,
         "carry": s_carry, "carry_or_dash": s_carry_or_dash, "hfile": s_hfile}

OPT = "opt"
# The argv shapes. A shape is the tool name plus exactly these arguments, in this order; anything else is a deny.
# ("opt", [...]) is an optional group. <slot> names a validator above. No shape takes an output file or a path outside agents/state.
COMMON = {
    "rehydrate": [[]],
    "board": [["--band"]],
    "usage": [["report"]],
    "strategist": [["alarms"], ["arc"], ["lint"], ["direction"]],
    "star": [["<own>", "<sid>", "<text>"], ["--clear", "<own>"]],
    "drift": [["<kword>", "<idd>", "<text>"]],
    "note-to-overmind": [["<text>"]],
    "rotate": [["check", "<carry>"],
               ["record", "--role", "<role>", "--old", "<sid>", "--carry", "<carry_or_dash>", "--title", "<text>",
                (OPT, ["--new", "<sid>"]), (OPT, ["--kind", "<kind>"])]],
    "ceiling": [[]],
    "pulse": [[]],
    "handoff": [["list"], ["lint", "<hfile>"], ["answered", "<hfile>"]],
}
EXTRA = {"coordinator": {"act": [["<idd>", "<text>", (OPT, ["--undo", "<text>"]), (OPT, ["--proof", "<text>"])]],
                         "usage": [["session"]]},
         "strategist": {}}


def shapes_for(role, name):
    out = list(COMMON.get(name, [])) + list(EXTRA[role].get(name, []))
    exp = []
    for sh in out:
        variants = [[]]
        for it in sh:
            if isinstance(it, tuple):
                variants = variants + [v + list(it[1]) for v in variants]
            else:
                variants = [v + [it] for v in variants]
        exp += variants
    return exp


def tool_names(role):
    return set(COMMON) | set(EXTRA[role])


def argv_ok(role, name, args):
    for sh in shapes_for(role, name):
        if len(sh) == len(args) and all((SLOTS[t[1:-1]](a, role) if t.startswith("<") else a == t) for t, a in zip(sh, args)):
            return True
    return False


FORBIDDEN_LONG = ("output", "ext-diff", "textconv", "no-index", "contents", "ignore-revs-file", "exclude-from", "exclude-per-directory",
                  "git-dir", "work-tree", "exec-path", "namespace", "super-prefix", "config-env", "attr-source", "orderfile")
GIT_SUBS = ("status", "log", "diff", "show", "ls-files", "rev-parse", "blame", "branch")
BRANCH_OK = {"-a", "-r", "-v", "-vv", "-l", "--list", "--show-current", "--contains", "--no-contains", "--merged", "--no-merged",
             "--points-at", "--all", "--remotes", "--verbose", "--no-color", "--color"}
BRANCH_LIST = {"-l", "--list", "--contains", "--no-contains", "--merged", "--no-merged", "--points-at"}


def git_rule(args, cwd):
    i, saw_c = 0, False
    while i < len(args) and args[i].startswith("-"):
        a = args[i]
        if a == "-C" and not saw_c and i + 1 < len(args) and os.path.isabs(args[i + 1]) and os.path.realpath(args[i + 1]) == E.rp:
            saw_c = True
            i += 2
        elif a in ("--no-pager", "--no-optional-locks"):
            i += 1
        else:
            deny("git option %r is denied before the subcommand (only -C <the repository>, --no-pager, --no-optional-locks)" % a[:40])
    if not saw_c:
        deny("git needs -C <the repository's real path> first, so it never reads a repository found from the cwd")
    sub, rest = (args[i] if i < len(args) else ""), args[i + 1:]
    if sub not in GIT_SUBS:
        deny("git %s is denied (allowed: %s)" % (sub or "(none)", " ".join(GIT_SUBS)))
    for a in rest:
        vals = [a]   # the value part of an option too: after "=", or the glued remainder of a short option
        if a.startswith("--"):
            if "=" in a:
                vals.append(a.split("=", 1)[1])
        elif a.startswith("-") and len(a) > 2:
            vals.append(a[2:])
            if "=" in a:
                vals.append(a.split("=", 1)[1])
        for v in vals:
            if v.startswith(("/", "~")) or ".." in v:
                deny("a git argument may not start with / or ~ or contain .. (%r)" % a[:60])
            if any(cred_comp(c) for c in re.split(r"[/:]", v) if c):
                deny("a git argument names a credential-shaped path (%r)" % a[:60])
        if a.startswith("--"):
            name = a[2:].split("=", 1)[0]
            if name and any(f.startswith(name) for f in FORBIDDEN_LONG):
                deny("git option %r is denied (it writes a file, runs a program or reads outside the repository)" % a[:40])
        elif a.startswith(("-O", "-X")) or (sub == "blame" and a.startswith("-S")):
            deny("git option %r reads a file outside the guard's view" % a[:40])
    if sub == "branch":
        flags = [a for a in rest if a.startswith("-")]
        if any(a not in BRANCH_OK and not a.startswith(("--format=", "--sort=", "--abbrev=")) for a in flags):
            deny("git branch is list-only (no create, delete, move, force or upstream flag)")
        if any(not a.startswith("-") for a in rest) and not any(a in BRANCH_LIST for a in flags):
            deny("git branch <name> would create a branch")


def on_bash(role, tin, raw_text, cwd):
    cmd = tin.get("command")
    if not isinstance(cmd, str) or not cmd.strip():
        deny("Bash needs a command")
    if len(cmd) > 20000:
        deny("the command line is longer than 20000 characters")
    run_guard_bash(raw_text, role)
    words = parse_simple(cmd)
    w0, args = words[0], words[1:]
    if "=" in w0:
        deny("an environment prefix (NAME=value) is denied; a seat cannot set variables for a command")
    if w0 == "git":
        git_rule(args, cwd)
        return
    if "/" not in w0:
        deny("%r is not allowed: a seat runs agents/bin tools by path, or git" % w0[:60])
    name = os.path.basename(w0)
    if os.path.realpath(os.path.join(cwd, w0)) != E.rp + "/agents/bin/" + name:
        deny("%r is not <repository>/agents/bin/%s by real path" % (w0[:80], name))
    if name not in tool_names(role):
        deny("agents/bin/%s is not on the %s's tool list" % (name, role))
    if not argv_ok(role, name, args):
        allowed = " | ".join(name + " " + " ".join(t if isinstance(t, str) else "[...]" for t in sh) for sh in COMMON.get(name, []) + EXTRA[role].get(name, []))
        deny("agents/bin/%s %s is not an allowed shape for the %s; allowed: %s" % (name, " ".join(args)[:100], role, allowed[:300]))


# ---------------------------------------------------------------- mcp, session send
MCP_OK = {"mcp__ccd_session_mgmt__get_session", "mcp__ccd_session_mgmt__set_session_title", "mcp__ccd_turn__update_plan", "mcp__ccd_turn__wrap_up"}
SEND_MCP = {"mcp__ccd_session_mgmt__send_message", "mcp__claude-code-remote__send_message"}
# Built-in tools that touch no file, run nothing and reach no one (the todo list, loading a tool schema, plan mode). Every other
# tool name is denied, so a tool added to Claude Code later (Monitor, PowerShell, a scheduler, a notifier) is refused until it is
# reviewed; the hook matcher in hooks.json is the catch-all that makes this list the whole story.
QUIET_BUILTINS = {"TodoWrite", "ToolSearch", "EnterPlanMode", "ExitPlanMode"}
START_MCP = {"mcp__ccd_session__start_session", "mcp__claude-code-remote__create_session"}


def star_ids(name, peer_role=None):
    """Fields 1 and 3 of a star file (session ids). Field 2 is free text any session can set and is never matched.
    With peer_role, the star is trusted only when roles/<field 3> holds that role (the peer's own first sight wrote it)."""
    f = E.S + "/sessions/" + name
    try:
        if os.path.realpath(E.S + "/sessions") != E.S + "/sessions" or not stat.S_ISREG(os.lstat(f).st_mode):
            return set()
        with open(f, "rb") as fh:
            line = fh.read(4096).decode("utf-8", "replace").split("\n")[0]
    except OSError:
        return set()
    fields = line.split("\t")
    if peer_role is not None:
        f3 = fields[2].strip() if len(fields) > 2 else ""
        if SID_RE.fullmatch(f3) is None or read_role_file(f3) != peer_role:
            return set()
    return {x.strip() for x in (fields[0:1] + fields[2:3]) if x.strip()}


def on_send(role, tin):
    known = set()
    for n in ("star-ADJ", "star-MIND"):
        known |= star_ids(n)
    known |= star_ids(PEER_STAR[role], "strategist" if role == "coordinator" else "coordinator")
    to = [str(tin.get(k)).strip() for k in ("session_id", "to", "recipient") if tin.get(k) not in (None, "")]
    if not to or str(tin.get("session_id") or "").strip() == "":
        deny("a session message needs a session_id recipient")
    for t in to:
        if t not in known:
            deny("recipient %r is not the adjutant, the overmind or the other seat (fields 1 and 3 of star-ADJ, star-MIND, %s; the peer's only when roles/<its field 3> holds its role). "
                 "Fallback: write your seat's debriefs/ file or run note-to-overmind" % (t[:40], PEER_STAR[role]))


def on_mcp(role, tool, tin):
    if tool in START_MCP:
        deny("starting sessions is the adjutant's: ask it")
    if tool in SEND_MCP:
        return on_send(role, tin)
    if tool == "mcp__ccd_turn__wrap_up" and tin.get("ask") not in (None, ""):
        deny("wrap_up with an ask is denied: no one reads this session; route it to the adjutant")
    if tool not in MCP_OK:
        deny("%s is not on a seat's MCP allowlist (connectors are send paths)" % tool)


# ---------------------------------------------------------------- dispatch
def on_tool(payload, role, raw_text):
    if "agent_id" in payload or "agent_type" in payload:
        deny("subagents are denied for a seat (agent_id / agent_type in the payload)")
    tool, tin, cwd = payload.get("tool_name"), payload.get("tool_input"), payload.get("cwd")
    if not isinstance(tool, str) or not isinstance(tin, dict):
        deny("the payload has no tool_name or tool_input")
    if not isinstance(cwd, str) or not cwd.startswith("/"):
        deny("the payload has no absolute cwd")
    if tool in WRITE_TOOLS:
        on_write(role, tool, tin, cwd)
    elif tool in ("Read", "Grep", "Glob"):
        on_read(role, tool, tin, cwd)
    elif tool == "Bash":
        on_bash(role, tin, raw_text, cwd)
    elif tool.startswith("mcp__"):
        on_mcp(role, tool, tin)
    elif tool in ("WebFetch", "WebSearch"):
        deny("%s is denied to a seat (a URL is a send path)" % tool)
    elif tool == "AskUserQuestion":
        deny("AskUserQuestion is denied: no one reads this session; route it to the adjutant as a judgment line")
    elif tool in QUIET_BUILTINS:
        pass
    elif tool in ("Agent", "Task"):
        deny("a seat spawns no subagents; ask the adjutant")
    elif tool == "SendMessage":
        deny("SendMessage is denied to a seat (use the session-message tool to the adjutant)")
    else:
        deny("%s is not a tool a seat may use" % tool)


def run(payload, raw_text):
    if TEST and os.environ.get("ROLE_GUARD_TEST_CRASH"):
        raise RuntimeError("injected crash")
    if TEST and os.environ.get("ROLE_GUARD_TEST_HANG"):
        time.sleep(60)
    if not isinstance(payload, dict):
        deny("the payload is not a JSON object")
    sid = payload.get("session_id")
    if not isinstance(sid, str) or SID_RE.fullmatch(sid) is None:
        deny("cannot identify this session")
    E.sid = sid
    setup()
    pc = payload.get("cwd")
    role = resolve_role(sid, pc if isinstance(pc, str) and pc.startswith("/") else "/")
    ev = payload.get("hook_event_name")
    if ev == "UserPromptSubmit":
        return "[role-guard] role=%s" % role
    if ev not in (None, "PreToolUse"):
        deny("unexpected hook event %r" % str(ev)[:40])
    on_tool(payload, role, raw_text)
    return ""


# ---------------------------------------------------------------- output
def emit_deny(why, event):
    msg = "[role-guard] " + why
    if event == "UserPromptSubmit":
        out = {"decision": "block", "reason": msg}
    else:
        out = {"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny", "permissionDecisionReason": msg}}
    sys.stdout.write(json.dumps(out) + "\n")
    sys.stdout.flush()


def log_crash(exc):
    try:
        rp = os.path.realpath(os.environ.get("AGENTS_REPO", ""))
        d = rp + "/agents/state/runs"
        if not rp or os.path.realpath(d) != d:
            return
        os.makedirs(d, exist_ok=True)
        fd = os.open(d + "/role-guard.log", os.O_WRONLY | os.O_APPEND | os.O_CREAT | os.O_NOFOLLOW, 0o644)
        try:
            os.write(fd, ("%s\tCRASH\t%s: %s\n" % (time.strftime("%Y-%m-%dT%H:%M:%S%z"), type(exc).__name__, str(exc)[:200].replace("\n", " "))).encode())
        finally:
            os.close(fd)
    except Exception:
        pass


def main():
    raw = sys.stdin.buffer.read(MAX_PAYLOAD + 1)
    event = "UserPromptSubmit" if b'"UserPromptSubmit"' in raw[:65536] else "PreToolUse"
    try:
        if len(raw) > MAX_PAYLOAD:
            deny("the payload is larger than 16 MB")
        text = raw.decode("utf-8")
        payload = json.loads(text)
        # the parsed field decides; the byte sniff above is only for a payload that does not parse
        event = "UserPromptSubmit" if isinstance(payload, dict) and payload.get("hook_event_name") == "UserPromptSubmit" else "PreToolUse"
        out = run(payload, text)
        if out:
            sys.stdout.write(out + "\n")
            sys.stdout.flush()
        os.write(3, MARKER)
    except Deny as d:
        emit_deny(str(d), event)
    except BaseException as e:   # a crash for a seated session is a deny; the shim only runs this file for seated sessions
        log_crash(e)
        emit_deny("CRASH in the role guard (%s); denied because this session is a seat" % type(e).__name__, event)
    sys.exit(0)


if __name__ == "__main__":
    main()
