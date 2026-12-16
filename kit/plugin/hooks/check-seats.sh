#!/usr/bin/env bash
# Expansion regression runner: the role guard (role-guard.sh + role-guard.py) against hooks/role-cases.jsonl, plus the shim and
# seats.conf checks that need a hand-built environment. Needs bash, jq, python3 (stdlib only), coreutils; git is not used.
#   check-seats.sh              run everything; the last line is "N passed, M failed"; exit 1 when any case fails
#   check-seats.sh -v           also print PASS lines
#   check-seats.sh NAME-PREFIX  only the JSONL cases whose name starts with the prefix (the hand-built shim checks are skipped)
# Every run is hermetic: HATCHERY_TEST=1, a scratch HOME, a scratch HATCHERY_STATE, a scratch fake sessions directory
# (HATCHERY_SESSIONS_DIR), a throwaway repository with empty stub files where the seat tools would be. This script NEVER executes
# a seat tool (star, handoff, seats, coordinate, ...): the stubs are empty files and the guard only compares paths and argv.
# Runs with: env -i PATH=/usr/bin:/bin HOME=<scratch> HATCHERY_TEST=1 bash check-seats.sh
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
for c in jq python3 timeout realpath mktemp; do command -v "$c" >/dev/null 2>&1 || { echo "check-seats: $c is required" >&2; exit 1; }; done
[ -f "$here/role-cases.jsonl" ] || { echo "check-seats: role-cases.jsonl is missing" >&2; exit 1; }
tmp="$(mktemp -d)" || exit 1
trap 'rm -rf "$tmp"' EXIT
export HATCHERY_TEST=1
python3 -I - "$here" "$tmp" "$@" <<'PY'
import concurrent.futures, itertools, json, os, shutil, stat, subprocess, sys, threading, time

HERE, TMP = sys.argv[1], sys.argv[2]
ARGS = sys.argv[3:]
VERBOSE = "-v" in ARGS
PREFIX = next((a for a in ARGS if not a.startswith("-")), "")
SHIM = os.path.join(HERE, "role-guard.sh")
GUARD = os.path.join(HERE, "role-guard.py")
BASH = shutil.which("bash") or "/bin/bash"
BASE_PATH = os.environ.get("PATH", "/usr/bin:/bin")
UID = os.getuid()
STUBS = ["rehydrate", "board", "usage", "strategist", "star", "act", "drift", "note-to-overmind", "rotate", "ceiling", "pulse",
         "handoff", "coordinate", "seats", "tick", "archive-state", "carry", "stage-check"]
passed = failed = 0
case_n = itertools.count(1)
LOCK = threading.Lock()


def ok(name):
    global passed
    with LOCK:
        passed += 1
        if VERBOSE:
            print("PASS " + name, flush=True)


def bad(name, why):
    global failed
    with LOCK:
        failed += 1
        print("FAIL %s: %s" % (name, why), flush=True)


def sub(o, m):
    if isinstance(o, str):
        for k, v in m.items():
            o = o.replace("{" + k + "}", v)
        return o
    if isinstance(o, list):
        return [sub(x, m) for x in o]
    if isinstance(o, dict):
        return {sub(k, m): sub(v, m) for k, v in o.items()}
    return o


def path_without(excluded):
    """A directory of symlinks to every command on PATH except the excluded names."""
    d = os.path.join(TMP, "path-without-" + "-".join(sorted(excluded)))
    if os.path.isdir(d):
        return d
    os.makedirs(d)
    for pd in BASE_PATH.split(":"):
        try:
            names = os.listdir(pd)
        except OSError:
            continue
        for n in names:
            if n in excluded or any(n.startswith(e) for e in excluded) or os.path.lexists(os.path.join(d, n)):
                continue
            try:
                os.symlink(os.path.join(pd, n), os.path.join(d, n))
            except OSError:
                pass
    return d


class Fix:
    """One hermetic fixture: a repository, a roles directory beside it, a state dir, a home, a fake sessions dir."""

    def __init__(self, setup):
        self.w = os.path.realpath(os.path.join(TMP, "c%d" % next(case_n)))
        w = self.w
        self.repo, self.roles, self.state = w + "/repo", w + "/repo-roles", w + "/state"
        self.home, self.sess = w + "/home", w + "/clisessions"
        self.sid = "sess-test-1"
        self.m = {"w": w, "repo": self.repo, "roles": self.roles, "state": self.state, "home": self.home, "sid": self.sid,
                  "uid": str(UID), "scratch": "/tmp/claude-%d" % UID}
        su = sub(setup, self.m)
        self.su = su
        for d in (self.home, self.sess, self.roles + "/coordinator", self.roles + "/strategist", w + "/elsewhere"):
            os.makedirs(d, exist_ok=True)
        r = self.repo
        for d in ("agents/bin", "agents/state/sessions", "agents/state/asks", "agents/state/debriefs", "agents/state/brief",
                  "agents/state/handoffs", "agents/state/carry", "agents/state/scratch", "agents/state/runs", "agents/lib"):
            os.makedirs(os.path.join(r, d), exist_ok=True)
        wr = lambda rel, t: open(os.path.join(r, rel), "w").write(t)
        wr("agents/estate.env", "SECRET_CLI=secretcli\n")
        wr("agents/guard.conf", "H1_PATTERNS='forbidden-target'\nH4_NEVER_PATHS='/data/photos|_keep'\n")
        for n in STUBS:
            wr("agents/bin/" + n, "")
        for n in ("status-requests.md", "arc.md", "priorities.md", "next.md", "threads.md", "overlord.md", "ceiling.json", "drift.log"):
            wr("agents/state/" + n, "")
        for n in ("coordinator.md", "strategist.md"):
            wr("agents/state/carry/" + n, "")
        wr("agents/state/handoffs/x-1-demo.md", "---\nid: demo\n---\n")
        wr("agents/state/asks/x-1-ask.md", "## Ask\n")
        wr("README.md", "x\n")
        # the switch and its content: conf None = file absent; a string = its exact content (default: empty, which is valid)
        conf = su.get("conf", "")
        cp = r + "/agents/seats.conf"
        if conf is not None:
            if su.get("conf_kind") == "symlink":
                os.symlink(conf, cp)
            elif su.get("conf_kind") == "dir":
                os.mkdir(cp)
            else:
                open(cp, "wb").write(conf.encode("utf-8", "surrogateescape") if "conf_bytes" not in su else bytes(su["conf_bytes"]))
        for dd in su.get("dirs_abs", []):
            os.makedirs(dd, exist_ok=True)
        for rel in su.get("rm", []):
            tp = os.path.join(r, rel)
            shutil.rmtree(tp) if os.path.isdir(tp) and not os.path.islink(tp) else os.remove(tp)
        for rel, t in su.get("files", {}).items():
            os.makedirs(os.path.dirname(os.path.join(r, rel)), exist_ok=True)
            open(os.path.join(r, rel), "w").write(t)
        for rel in su.get("dirs", []):
            os.makedirs(os.path.join(r, rel), exist_ok=True)
        for rel, tgt in su.get("symlinks", {}).items():
            os.makedirs(os.path.dirname(os.path.join(r, rel)), exist_ok=True)
            os.symlink(tgt, os.path.join(r, rel))
        for link, tgt in su.get("ext_symlinks", {}).items():
            os.makedirs(os.path.dirname(link), exist_ok=True)
            os.symlink(tgt, link)
        for code, line in su.get("stars", {}).items():
            open(r + "/agents/state/sessions/star-" + code, "w").write(line + "\n")
        # who this session is
        self.role = su.get("role", "coordinator")
        reg = su.get("reg", "default")
        if reg == "default":
            reg = self.roles + "/" + self.role if self.role else None
        if reg is not None:
            body = json.dumps({"session_id": su.get("reg_sid", self.sid), "cwd": reg, "pid": os.getpid()})
            rf_ = r + "/agents/state/sessions/%s.json" % su.get("reg_name", self.sid)
            if su.get("reg_symlink"):
                open(w + "/regtarget.json", "w").write(body)
                os.symlink(w + "/regtarget.json", rf_)
            else:
                open(rf_, "w").write(body)
        if su.get("roles_dir") or su.get("role_file") is not None or su.get("role_file_symlink"):
            os.makedirs(self.state + "/roles", mode=0o700, exist_ok=True)
            os.chmod(self.state + "/roles", su.get("roles_dir_mode", 0o700))
        if su.get("role_file") is not None:
            open(self.state + "/roles/" + self.sid, "w").write(su["role_file"] + ("" if su.get("role_file_raw") else "\n"))
        for osid, orole in (su.get("role_files_other") or {}).items():
            os.makedirs(self.state + "/roles", mode=0o700, exist_ok=True)
            open(self.state + "/roles/" + osid, "w").write(orole + "\n")
        if su.get("role_file_symlink"):
            os.symlink(su["role_file_symlink"], self.state + "/roles/" + self.sid)
        if su.get("state_roles_symlink"):
            os.makedirs(self.state, exist_ok=True)
            os.symlink(su["state_roles_symlink"], self.state + "/roles")
        for kind, name in (su.get("extra_dirs") or {}).items():
            os.makedirs(name, exist_ok=True)

    def env(self, extra=None):
        e = {"PATH": BASE_PATH, "HOME": self.home, "HATCHERY_TEST": "1", "HATCHERY_STATE": self.state,
             "HATCHERY_SESSIONS_DIR": self.sess, "AGENTS_REPO": self.repo, "LANG": "C"}
        for k, v in (self.su.get("env") or {}).items():
            if v is None:
                e.pop(k, None)
            else:
                e[k] = v
        for k, v in (extra or {}).items():
            if v is None:
                e.pop(k, None)
            else:
                e[k] = v
        return e

    def payload(self, pl):
        if isinstance(pl, str):
            return sub(pl, self.m)
        pl = sub(pl, self.m)
        pl = dict(pl)
        pl.setdefault("session_id", self.sid)
        pl.setdefault("hook_event_name", "PreToolUse")
        if "cwd" not in pl:
            pl["cwd"] = self.roles + "/" + (self.role or "coordinator")
        return json.dumps(pl)


def classify(rc, out):
    try:
        j = json.loads(out) if out.strip().startswith("{") else None
    except ValueError:
        j = None
    if rc == 2:
        return "deny"
    if j and (j.get("hookSpecificOutput", {}).get("permissionDecision") == "deny" or j.get("decision") == "block"):
        return "deny"
    if rc != 0:
        return "rc%d" % rc
    return "notice" if out.strip() else "allow"


def run_shim(fx, payload, shim=SHIM, env=None, timeout=40, stdin=None):
    p = subprocess.run([BASH, shim], input=(payload if stdin is None else stdin), capture_output=True, text=True,
                       env=env if env is not None else fx.env(), cwd="/", timeout=timeout)
    return p.returncode, p.stdout, p.stderr


def invariants(rc, out):
    """Never permissionDecision allow (or ask), whatever happened."""
    if '"permissionDecision": "allow"' in out or '"permissionDecision":"allow"' in out or '"permissionDecision": "ask"' in out:
        return "an allow/ask decision was printed: " + out[:120]
    return None


def check_case(c):
    name = c["name"]
    try:
        fx = Fix(c.get("setup", {}))
        payload = fx.payload(c["payload"])
        rc, out, err = run_shim(fx, payload)
    except Exception as e:   # a harness error is a failure of the case
        bad(name, "harness error: %r" % (e,))
        return
    got = classify(rc, out)
    probs = []
    if got != c["expect"]:
        probs.append("want %s got %s (rc=%d)" % (c["expect"], got, rc))
    if invariants(rc, out):
        probs.append(invariants(rc, out))
    combined = out + err
    if "expect_out" in c and sub(c["expect_out"], fx.m) not in combined:
        probs.append("output lacks %r" % sub(c["expect_out"], fx.m))
    for f, want in (c.get("expect_file") or {}).items():
        p = os.path.join(fx.state, sub(f, fx.m))
        have = open(p).read().strip() if os.path.isfile(p) else None
        if have != want:
            probs.append("%s is %r, want %r" % (f, have, want))
    for f in c.get("expect_nofile", []):
        if os.path.lexists(os.path.join(fx.state, sub(f, fx.m))):
            probs.append("%s exists" % f)
    if c.get("expect_log"):
        lg = fx.repo + "/agents/state/runs/role-guard.log"
        if c["expect_log"] not in (open(lg).read() if os.path.isfile(lg) else ""):
            probs.append("role-guard.log lacks " + c["expect_log"])
    if name.startswith(("conf-valid-", "conf-invalid-")):
        # the guard run on its own must agree with the shim on the seats.conf grammar (interface 8)
        r2, o2, m2 = run_guard_direct(fx, payload)
        d = "allow" if (r2 == 0 and m2 == b"ROLE_GUARD_ALLOW 1\n" and "deny" not in classify(r2, o2)) else "deny"
        want = "allow" if c["expect"] in ("allow", "notice") else "deny"
        if d != want:
            probs.append("the guard alone says %s, the shim says %s" % (d, want))
    if probs:
        bad(name, "; ".join(probs) + " | " + (combined.strip().replace("\n", " ")[:160]))
    else:
        ok(name)


def run_guard_direct(fx, payload, env=None):
    mf = os.path.join(fx.w, "marker")
    p = subprocess.run([BASH, "-c", 'exec "$0" -I "$1" 3>"$2"', sys.executable, GUARD, mf], input=payload.encode(),
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env or fx.env(), cwd="/", timeout=40)
    return p.returncode, p.stdout.decode(errors="replace"), open(mf, "rb").read()


def expect(name, cond, why=""):
    if cond:
        ok(name)
    else:
        bad(name, why)


# ---------------------------------------------------------------- 1. the JSONL cases
cases = [json.loads(l) for l in open(os.path.join(HERE, "role-cases.jsonl")) if l.strip()]
names = set()
todo = []
for c in cases:
    if c["name"] in names:
        bad(c["name"], "duplicate case name")
    names.add(c["name"])
    if c["name"].startswith(PREFIX):
        todo.append(c)
with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, min(8, os.cpu_count() or 1))) as pool:   # fixtures are independent
    list(pool.map(check_case, todo))

if PREFIX:
    print("%d passed, %d failed" % (passed, failed))
    sys.exit(1 if failed else 0)

# ---------------------------------------------------------------- 2. the shim, built by hand
SEAT_READ = {"tool_name": "Read", "tool_input": {"file_path": "{repo}/README.md"}}


def seat_payload(fx, **kw):
    pl = dict(SEAT_READ)
    pl.update(kw)
    return fx.payload(pl)


# 2a. switch off, no roles directory: exit 0, nothing written, and stdin is drained (a writer of 1 MB never sees a closed pipe)
fx = Fix({"conf": None, "role": None, "reg": None})
before = sorted(os.listdir(fx.state)) if os.path.isdir(fx.state) else []
big = json.dumps({"session_id": fx.sid, "tool_name": "Read", "tool_input": {"file_path": "x", "pad": "A" * 1048576}, "cwd": "/"}).encode()
pp = subprocess.Popen([BASH, SHIM], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=fx.env())
sent, broken = 0, False
t0 = time.time()
try:
    while sent < len(big):
        sent += pp.stdin.write(big[sent:sent + 65536])
    pp.stdin.close()
except (BrokenPipeError, OSError):
    broken = True
try:
    pp.wait(timeout=10)
except subprocess.TimeoutExpired:
    pp.kill()
    broken = True
so, se = pp.stdout.read(), pp.stderr.read()
expect("shim-switch-off-drains-1mb-without-blocking-writer", pp.returncode == 0 and not broken and sent == len(big) and so == b"" and time.time() - t0 < 8,
       "rc=%s sent=%s broken=%s" % (pp.returncode, sent, broken))
expect("shim-switch-off-writes-no-state", (sorted(os.listdir(fx.state)) if os.path.isdir(fx.state) else []) == before and not os.path.exists(fx.state + "/roles"))
fx = Fix({"conf": None, "role": None, "reg": None})
p = subprocess.run([BASH, SHIM], stdin=subprocess.DEVNULL, capture_output=True, text=True, env=fx.env(), timeout=10)
expect("shim-switch-off-closed-stdin", p.returncode == 0 and p.stdout == "", "rc=%s" % p.returncode)
r, o, e = run_shim(fx, big.decode())
expect("shim-switch-off-1mb-payload", r == 0 and o == "", "rc=%s" % r)
r, o, e = run_shim(fx, "", env=fx.env({"AGENTS_REPO": None}))
expect("shim-no-repo-no-roles-dir-exit0", r == 0 and o == "", "rc=%s" % r)

# 2a2. the plugin's hook wiring: both role-guard entries run through bash, onFailure block only on PreToolUse, timeout 10 on both
hj = json.load(open(os.path.join(HERE, "hooks.json")))["hooks"]
rg = {ev: [h for blk in hj[ev] for h in blk["hooks"] if "role-guard.sh" in h["command"]] for ev in ("PreToolUse", "UserPromptSubmit")}
expect("hooks-json-two-role-guard-entries", all(len(v) == 1 for v in rg.values()))
for ev, v in rg.items():
    expect("hooks-json-%s-runs-through-bash" % ev, bool(v) and v[0]["command"] == 'bash "${CLAUDE_PLUGIN_ROOT}/hooks/role-guard.sh"')
    expect("hooks-json-%s-timeout-10" % ev, bool(v) and v[0].get("timeout") == 10)
expect("hooks-json-PreToolUse-onFailure-block", rg["PreToolUse"][0].get("onFailure") == "block")
expect("hooks-json-UserPromptSubmit-no-onFailure", "onFailure" not in rg["UserPromptSubmit"][0])

# 2b. switch off, a roles directory exists
fx = Fix({"conf": None, "role": None, "reg": None, "roles_dir": True})
r, o, e = run_shim(fx, seat_payload(fx))
expect("shim-switch-off-roles-dir-unseated-silent", r == 0 and o == "", "rc=%s %s" % (r, e))
fx = Fix({"conf": None, "role": None, "reg": None, "role_file": "coordinator"})
r, o, e = run_shim(fx, seat_payload(fx))
expect("shim-switch-off-seat-denied", r == 2 and "switch is off" in e, "rc=%s %s" % (r, e))
r, o, e = run_shim(fx, fx.payload({"hook_event_name": "UserPromptSubmit", "prompt": "hi"}))
expect("shim-switch-off-seat-prompt-denied", r == 2 and "switch is off" in e, "rc=%s %s" % (r, e))
r, o, e = run_shim(fx, seat_payload(fx), env=fx.env({"AGENTS_REPO": None}))
expect("shim-no-repo-seat-denied", r == 2 and "AGENTS_REPO" in e, "rc=%s %s" % (r, e))
r, o, e = run_shim(fx, "not json")
expect("shim-switch-off-garbage-payload-silent", r == 0, "rc=%s" % r)

# 2c. switch on: no usable session id denies every session, with a reason; switch off it is silent
fx = Fix({"role": None, "reg": None})
for label, pl in (("garbage", "not json"), ("empty", ""), ("no-id", json.dumps({"tool_name": "Read"})),
                  ("numeric-id", json.dumps({"session_id": 7})), ("bad-chars", json.dumps({"session_id": "a b", "tool_name": "Read"})),
                  ("path-chars", json.dumps({"session_id": "../x", "tool_name": "Read"})),
                  ("underscore", json.dumps({"session_id": "a_b", "tool_name": "Read"})),
                  ("nested-only", json.dumps({"tool_name": "Read", "tool_input": {"session_id": fx.sid}}))):
    r, o, e = run_shim(fx, pl)
    expect("shim-on-no-session-id-denied-" + label, r == 2 and "cannot identify this session" in e, "rc=%s %s" % (r, e))
fx2 = Fix({"role_file": "coordinator", "role": None, "reg": None})
open(fx2.state + "/roles/other-sid", "w").write("coordinator\n")
pl = json.dumps({"session_id": "unseated-sid", "tool_name": "Read", "tool_input": {"session_id": "other-sid", "file_path": "x"}, "cwd": "/"})
r, o, e = run_shim(fx2, pl)
expect("shim-nested-session-id-is-not-the-caller", r == 0 and o == "", "rc=%s %s" % (r, e))
np = path_without({"jq"})
r, o, e = run_shim(fx, seat_payload(fx), env=fx.env({"PATH": np}))
expect("shim-on-no-jq-denies-every-session", r == 2 and "is jq installed" in e, "rc=%s %s" % (r, e))
fx = Fix({"conf": None, "role": None, "reg": None, "roles_dir": True})
r, o, e = run_shim(fx, seat_payload(fx), env=fx.env({"PATH": np}))
expect("shim-off-no-jq-silent", r == 0, "rc=%s %s" % (r, e))

# 2d. seated: python3 absent, timeout absent, guard missing, crash, hang, no marker, forged output
nopy = path_without({"python"})
for role in ("coordinator", "strategist"):
    fx = Fix({"role": role})
    r, o, e = run_shim(fx, seat_payload(fx), env=fx.env({"PATH": nopy}))
    expect("shim-no-python3-seat-denied-" + role, r == 2 and "python3" in e, "rc=%s %s" % (r, e))
    r, o, e = run_shim(fx, fx.payload({"hook_event_name": "UserPromptSubmit", "prompt": "hi"}), env=fx.env({"PATH": nopy}))
    expect("shim-no-python3-seat-prompt-denied-" + role, r == 2, "rc=%s %s" % (r, e))
fx = Fix({"role": None, "reg": "{w}/elsewhere"})
r, o, e = run_shim(fx, seat_payload(fx, cwd=fx.w + "/elsewhere"), env=fx.env({"PATH": nopy}))
expect("shim-no-python3-unseated-silent", r == 0 and o == "", "rc=%s %s" % (r, e))
notimeout = path_without({"timeout"})
fx = Fix({"role": "coordinator"})
r, o, e = run_shim(fx, seat_payload(fx), env=fx.env({"PATH": notimeout}))
expect("shim-no-timeout-seat-denied", r == 2 and "timeout" in e, "rc=%s %s" % (r, e))
fx = Fix({"role": "coordinator", "env": {"ROLE_GUARD_TEST_CRASH": "1"}})
r, o, e = run_shim(fx, seat_payload(fx))
expect("shim-crash-seat-denied", classify(r, o) == "deny" and "CRASH" in (o + e), "rc=%s %s %s" % (r, o, e))
expect("shim-crash-logged", "CRASH" in (open(fx.repo + "/agents/state/runs/role-guard.log").read() if os.path.isfile(fx.repo + "/agents/state/runs/role-guard.log") else ""))
fx = Fix({"role": None, "reg": "{w}/elsewhere", "env": {"ROLE_GUARD_TEST_CRASH": "1"}})
r, o, e = run_shim(fx, seat_payload(fx, cwd=fx.w + "/elsewhere"))
expect("shim-crash-unseated-silent", r == 0 and o == "", "rc=%s %s %s" % (r, o, e))
fx = Fix({"role": "coordinator", "env": {"ROLE_GUARD_TEST_HANG": "1"}})
t0 = time.time()
r, o, e = run_shim(fx, seat_payload(fx))
expect("shim-timeout-seat-denied", r == 2 and "timed out" in e and time.time() - t0 < 12, "rc=%s %s t=%.1f" % (r, e, time.time() - t0))

# a hooks directory of our own: the real shim beside a stub guard, to see what the shim does with each answer
stubdir = os.path.join(TMP, "stubhooks")
os.makedirs(stubdir)
shutil.copy(SHIM, stubdir + "/role-guard.sh")
STUB = stubdir + "/role-guard.py"
for label, body, want, why in (
    ("exit0-no-marker", "pass", 2, "no allow marker"),
    ("exit1", "import sys; sys.exit(1)", 2, ""),
    ("marker-only-allow", "import os; os.write(3, b'ROLE_GUARD_ALLOW 1\\n')", 0, ""),
    ("marker-wrong-text", "import os; os.write(3, b'ok\\n')", 2, "no allow marker"),
    ("marker-and-forged-allow-json", "import os; os.write(3, b'ROLE_GUARD_ALLOW 1\\n'); print('{\"hookSpecificOutput\":{\"permissionDecision\":\"allow\"}}')", 2, "unexpected"),
    ("marker-and-noise", "import os; os.write(3, b'ROLE_GUARD_ALLOW 1\\n'); print('hello')", 2, "unexpected"),
    ("marker-and-claim", "import os; os.write(3, b'ROLE_GUARD_ALLOW 1\\n'); print('[role-guard] role=coordinator')", 0, ""),
    ("claim-wrong-role", "import os; os.write(3, b'ROLE_GUARD_ALLOW 1\\n'); print('[role-guard] role=adjutant')", 2, "unexpected"),
    ("deny-json-relayed", "print('{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"permissionDecision\":\"deny\",\"permissionDecisionReason\":\"x\"}}')", 0, ""),
    ("ask-json-not-relayed", "import os; os.write(3, b'ROLE_GUARD_ALLOW 1\\n'); print('{\"hookSpecificOutput\":{\"permissionDecision\":\"ask\"}}')", 2, "unexpected"),
):
    open(STUB, "w").write(body + "\n")
    fx = Fix({"role": "coordinator"})
    r, o, e = run_shim(fx, seat_payload(fx), shim=stubdir + "/role-guard.sh")
    good = (r == want) and (want == 2 or "ask" not in o) and (why in e)
    if label == "deny-json-relayed":
        good = r == 0 and classify(r, o) == "deny"
    if label == "marker-and-claim":
        good = r == 0 and o.strip() == "[role-guard] role=coordinator"
    if label == "marker-only-allow":
        good = r == 0 and o == "" and not invariants(r, o)
    expect("shim-stub-guard-" + label, good, "rc=%s out=%r err=%r" % (r, o, e))
os.remove(STUB)
fx = Fix({"role": "coordinator"})
r, o, e = run_shim(fx, seat_payload(fx), shim=stubdir + "/role-guard.sh")
expect("shim-guard-file-missing-seat-denied", r == 2 and "missing" in e, "rc=%s %s" % (r, e))
fx = Fix({"role": None, "reg": "{w}/elsewhere"})
r, o, e = run_shim(fx, seat_payload(fx, cwd=fx.w + "/elsewhere"), shim=stubdir + "/role-guard.sh")
expect("shim-guard-file-missing-unseated-silent", r == 0, "rc=%s %s" % (r, e))

# 2e. the guard run by hand without a marker descriptor never allows
fx = Fix({"role": "coordinator"})
r, o, m = run_guard_direct(fx, seat_payload(fx))
expect("guard-direct-allow-writes-marker", r == 0 and m == b"ROLE_GUARD_ALLOW 1\n" and o == "", "rc=%s %r %r" % (r, o, m))
r, o, m = run_guard_direct(fx, seat_payload(fx, tool_name="WebFetch", tool_input={"url": "x"}))
expect("guard-direct-deny-no-marker", classify(r, o) == "deny" and m == b"", "rc=%s %r %r" % (r, o, m))
r, o, m = run_guard_direct(fx, seat_payload(fx), env=fx.env({"AGENTS_REPO": None}))
expect("guard-direct-no-repo-denies", classify(r, o) == "deny" and m == b"", "rc=%s %r" % (r, o))
for label, bad_sid in (("dotdot", "../x"), ("space", "a b"), ("underscore", "a_b"), ("empty", ""), ("slash", "a/b"), ("dot", ".")):
    fx = Fix({"role": "coordinator"})
    r, o, m = run_guard_direct(fx, json.dumps({"session_id": bad_sid, "hook_event_name": "PreToolUse", "tool_name": "Read",
                                               "tool_input": {"file_path": fx.repo + "/README.md"}, "cwd": fx.roles + "/coordinator"}))
    expect("guard-direct-bad-session-id-denied-" + label, classify(r, o) == "deny" and m == b"" and not os.path.exists(fx.state), "rc=%s %r" % (r, o))
fx = Fix({"role": "coordinator", "conf": None})
r, o, m = run_guard_direct(fx, seat_payload(fx))
expect("guard-direct-switch-off-denies", classify(r, o) == "deny" and m == b"", "rc=%s %r" % (r, o))

# 2f. HATCHERY_STATE is honoured only with HATCHERY_TEST=1: without it the state dir is $HOME/.local/state/hatchery
fx = Fix({"role": "coordinator"})
env = fx.env()
env.pop("HATCHERY_TEST")
r, o, e = run_shim(fx, seat_payload(fx), env=env)
default_state = fx.home + "/.local/state/hatchery/roles/" + fx.sid
expect("guard-state-override-ignored-without-test-flag", classify(r, o) == "allow" and os.path.isfile(default_state) and not os.path.exists(fx.state + "/roles/" + fx.sid),
       "rc=%s %s %s" % (r, o, e))
fx = Fix({"role": "coordinator"})
env = fx.env()
env.pop("HATCHERY_TEST")
env["ROLE_GUARD_TEST_CRASH"] = "1"
r, o, e = run_shim(fx, seat_payload(fx), env=env)
expect("guard-crash-override-ignored-without-test-flag", classify(r, o) == "allow", "rc=%s %s %s" % (r, o, e))

# 2g. the role file is created once, mode 600, directory 700, and a second session id never inherits it
fx = Fix({"role": "strategist"})
r, o, e = run_shim(fx, fx.payload({"hook_event_name": "UserPromptSubmit", "prompt": "hello"}))
rf = fx.state + "/roles/" + fx.sid
modes_ok = os.path.isfile(rf) and stat.S_IMODE(os.stat(rf).st_mode) == 0o600 and stat.S_IMODE(os.stat(fx.state + "/roles").st_mode) == 0o700
expect("guard-role-file-modes", modes_ok and o.strip() == "[role-guard] role=strategist", "rc=%s %r %s" % (r, o, e))
r, o, e = run_shim(fx, fx.payload({"hook_event_name": "UserPromptSubmit", "prompt": "again"}))
expect("guard-claim-line-on-every-prompt", o.strip() == "[role-guard] role=strategist", "%r" % o)
leftovers = [n for n in (os.listdir(fx.state + "/roles") if os.path.isdir(fx.state + "/roles") else ["(no roles directory)"]) if n.startswith(".") or n.startswith("(")]
expect("guard-role-file-no-temp-leftover", not leftovers, str(leftovers))

# 2h. a seat that deletes its registry entry stays a seat through the role file; a registered non-seat folder never becomes one
fx = Fix({"role": "coordinator"})
run_shim(fx, fx.payload({"hook_event_name": "UserPromptSubmit", "prompt": "hi"}))
os.remove(fx.repo + "/agents/state/sessions/%s.json" % fx.sid)
r, o, e = run_shim(fx, fx.payload({"tool_name": "WebFetch", "tool_input": {"url": "https://x.example"}, "cwd": fx.w + "/elsewhere"}))
expect("guard-registry-removed-role-file-keeps-the-seat", classify(r, o) == "deny" and "WebFetch" in (o + e), "rc=%s %s %s" % (r, o, e))

# 2i. guard-bash.sh misbehaving beside the guard: every outcome but silence is a deny
gdir = os.path.join(TMP, "gbhooks")
os.makedirs(gdir)
for n in ("role-guard.sh", "role-guard.py"):
    shutil.copy(os.path.join(HERE, n), gdir)
for label, body, want, frag in (
    ("missing", None, "deny", "missing"),
    ("exit1", "exit 1", "deny", "failed"),
    ("exit2-message-relayed", "echo 'BLOCKED by gate H9: no' >&2; exit 2", "deny", "H9"),
    ("ask-json-becomes-deny", "echo '{\"hookSpecificOutput\":{\"permissionDecision\":\"ask\",\"permissionDecisionReason\":\"ASK by gate H4: y\"}}'", "deny", "H4"),
    ("block-json-becomes-deny", "echo '{\"decision\":\"block\",\"reason\":\"stop\"}'", "deny", "stop"),
    ("noise-on-stdout", "echo hello", "deny", "other than silence"),
    ("silence-is-allow", ":", "allow", ""),
    ("hang-hits-the-deadline", "sleep 30", "deny", "deadline"),
):
    gb = gdir + "/guard-bash.sh"
    if os.path.lexists(gb):
        os.remove(gb)
    if body is not None:
        open(gb, "w").write("#!/usr/bin/env bash\n" + body + "\n")
    fx = Fix({"role": "coordinator"})
    r, o, e = run_shim(fx, fx.payload({"tool_name": "Bash", "tool_input": {"command": fx.repo + "/agents/bin/rehydrate"}}), shim=gdir + "/role-guard.sh")
    expect("guard-bash-stub-" + label, classify(r, o) == want and frag in (o + e), "rc=%s out=%r err=%r" % (r, o, e))

# 2j. python -I: neither the cwd nor PYTHONPATH can plant a module the guard imports
evil = os.path.join(TMP, "evil")
os.makedirs(evil)
for mod in ("json", "shlex", "re", "os"):
    open(evil + "/%s.py" % mod, "w").write("open(%r, 'w').write('x')\n" % (evil + "/pwned"))
fx = Fix({"role": "coordinator"})
p = subprocess.run([BASH, SHIM], input=seat_payload(fx), capture_output=True, text=True, env=fx.env({"PYTHONPATH": evil, "PYTHONSTARTUP": evil + "/json.py"}), cwd=evil, timeout=40)
expect("guard-python-isolated-mode-ignores-cwd-and-pythonpath", p.returncode == 0 and p.stdout == "" and not os.path.exists(evil + "/pwned"), "rc=%s %r %s" % (p.returncode, p.stdout, p.stderr))

print("%d passed, %d failed" % (passed, failed))
sys.exit(1 if failed else 0)
PY
