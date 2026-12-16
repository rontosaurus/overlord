#!/usr/bin/env python3
"""test_rehydrate.py - rehydrate: the NEXT line, the --now clock for the STALE window, size_caps containment. Stdlib only.

Run as: env -i PATH=/usr/bin:/bin HOME=<scratch> HATCHERY_TEST=1 python3 test_rehydrate.py
Builds throwaway git repos with commits dated in the past; nothing sleeps, nothing reads the real home.
"""
import datetime as dt, json, os, shutil, subprocess, sys, tempfile, unittest
from pathlib import Path

# fixture dates are computed (day N after an epoch base), never written as literals
BASE = dt.datetime.fromtimestamp(1577836800, dt.timezone.utc)


def D(n, h=12, fmt="%Y-%m-%dT%H:%M:%S"):
    """Day N after the base at hour h, as an ISO string (no zone)."""
    return (BASE + dt.timedelta(days=n, hours=h - 0)).strftime(fmt)


def DZ(n, h=12):
    return D(n, h) + "+0000"


HERE = Path(__file__).resolve().parent
REHYDRATE = HERE / "rehydrate"

HEAD = """# Overlord state

## Open initiatives

| Id | Goal | Brief | Branch | Status | Opened |
|---|---|---|---|---|---|
"""
TAIL = f"""
## Ask the owner

| # | Action staged | Why | Staged where | Go | Opened |
|---|---|---|---|---|---|
| | | | | | |

## Watching

- first thing to watch

## Last wake

`{D(0, 10, "%Y-%m-%d %H:%M")}` - fixture
"""


def git(repo, *args, date=None):
    env = dict(os.environ)
    if date:
        env["GIT_AUTHOR_DATE"] = env["GIT_COMMITTER_DATE"] = date
    r = subprocess.run(["git", "-c", "user.name=x", "-c", "user.email=x@example.invalid", "-C", str(repo), *args],
                       env=env, capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    return r.stdout


def rows(*items):
    return "".join(f"| {i} | g | b | br | {s} | {D(0, 0, "%Y-%m-%d")} |\n" for i, s in items)


class Fixture:
    def __init__(self, base):
        self.repo = Path(tempfile.mkdtemp(dir=base))
        self.state = self.repo / "agents/state"
        self.state.mkdir(parents=True)
        git(self.repo, "init", "-q")

    def write(self, rel, text):
        p = self.repo / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text, encoding="utf-8")
        return p

    def commit(self, msg, date):
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-q", "-m", msg, date=date)

    def run(self, *args, state_arg=False):
        env = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": os.environ.get("HOME", "/nonexistent"),
               "AGENTS_REPO": str(self.repo), "HATCHERY_TEST": "1"}
        a = [sys.executable, "-I", str(REHYDRATE), *args]
        r = subprocess.run(a, env=env, capture_output=True, text=True, cwd=str(self.repo))
        return r.returncode, r.stdout, r.stderr


class T(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        assert os.environ.get("HATCHERY_TEST") == "1", "set HATCHERY_TEST=1"
        cls.base = tempfile.mkdtemp(prefix="rehydrate-test-", dir=os.environ.get("HOME") or None)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.base, ignore_errors=True)

    # -- NEXT line
    def test_next_line(self):
        f = Fixture(self.base)
        f.write("agents/state/overlord.md", HEAD + rows(("alpha", "next: check it")) + TAIL)
        long = "z" * 200
        f.write("agents/state/next.md", f"updated {D(0, 0, "%Y-%m-%d")}\n- now · ship the thing\n- on deck · {long}\n- week · plan\n- hold · extra\n")
        rc, out, _ = f.run()
        self.assertEqual(rc, 0)
        line = next(l for l in out.splitlines() if l.startswith("NEXT"))
        self.assertIn("now · ship the thing", line)
        self.assertIn("week · plan", line)
        self.assertNotIn("extra", line)                      # three bullets only
        self.assertEqual(line.count(" | "), 2)
        self.assertTrue(all(len(p) <= 92 for p in line[len("NEXT  "):].split(" | ")))   # 90 chars each (+ the ellipsis)
        self.assertLess(out.index("OPEN INITIATIVES"), out.index("NEXT"))
        self.assertLess(out.index("NEXT"), out.index("OPEN ASKS"))

    def test_next_absent_is_silent(self):
        f = Fixture(self.base)
        f.write("agents/state/overlord.md", HEAD + rows(("alpha", "next: check it")) + TAIL)
        rc, out, _ = f.run()
        self.assertEqual(rc, 0)
        self.assertNotIn("NEXT", out)

    # -- the clock
    def stale_fixture(self):
        f = Fixture(self.base)
        f.write("agents/state/overlord.md", HEAD + rows(("alpha", "next: a"), ("beta", "next: b")) + TAIL)
        f.commit("both", DZ(0))
        f.write("agents/state/overlord.md", HEAD + rows(("alpha", "next: a"), ("beta", "next: b2")) + TAIL)
        f.commit("beta moves", DZ(60))
        return f

    def stale(self, out):
        l = next((l.strip() for l in out.splitlines() if l.strip().startswith("STALE ")), "")
        return set(x.strip() for x in l[len("STALE "):].split(",")) if l else set()

    def test_now_inside_window_reports_row_touched(self):
        f = self.stale_fixture()
        rc, out, _ = f.run("--now", D(64, 9))          # window day 50..64: only beta's change (day 60)
        self.assertEqual(rc, 0)
        self.assertEqual(self.stale(out), {"alpha"})
        rc, out, _ = f.run("--now", D(9, 0)[:10])                # window before day 9: the first commit (day 0)
        self.assertEqual(self.stale(out), set())

    def test_now_after_window_reports_stale(self):
        f = self.stale_fixture()
        rc, out, _ = f.run("--now", D(120, 0) + "+00:00")
        self.assertEqual(rc, 0)
        self.assertEqual(self.stale(out), {"alpha", "beta"})

    def test_now_excludes_later_commits(self):
        f = self.stale_fixture()
        rc, out, _ = f.run("--now", D(19, 0))                          # beta's change is after --until (day 60)
        self.assertEqual(self.stale(out), {"alpha", "beta"})

    def test_no_now_uses_real_clock(self):
        f = self.stale_fixture()                                    # commits are months before any real run
        rc, out, _ = f.run()
        self.assertEqual(rc, 0)
        self.assertEqual(self.stale(out), {"alpha", "beta"})

    def test_naive_now_uses_strategist_timezone(self):
        f = self.stale_fixture()
        f.write("agents/state/strategist.json", json.dumps({"timezone": "Pacific/Auckland"}))
        # naive 14:00 on day 14 in Auckland (UTC+13 in January) is 01:00Z: the window starts day 0 01:00Z,
        # so the commit at day 0 12:00Z is inside it
        rc, out, _ = f.run("--now", D(14, 14))
        self.assertEqual(self.stale(out), set())
        # one day later the first commit has aged out of the window
        rc, out, _ = f.run("--now", D(15, 14))
        self.assertEqual(self.stale(out), {"alpha", "beta"})
        # the same two values read as UTC (no strategist.json zone) fall differently at the edge:
        # naive day 14 at 00:00 UTC: window starts day 0 00:00Z, the commit is inside
        (f.repo / "agents/state/strategist.json").unlink()
        rc, out, _ = f.run("--now", D(14, 0))
        self.assertEqual(self.stale(out), set())

    def test_now_is_passed_to_strategist_alarms(self):
        f = self.stale_fixture()
        stub = f.write("agents/bin/strategist", '#!/bin/sh\necho "STUBALARM $*"\n')
        stub.chmod(0o755)
        rc, out, _ = f.run("--now", D(64, 9))
        self.assertIn("STUBALARM --repo", out)
        self.assertIn("--now " + D(64, 9) + " alarms", out)
        rc, out, _ = f.run()
        self.assertIn("--repo", out)
        self.assertNotIn("--now", out.split("STUBALARM", 1)[1].splitlines()[0])

    def test_bad_now_fails_loudly(self):
        f = self.stale_fixture()
        rc, out, err = f.run("--now", "notadate")
        self.assertNotEqual(rc, 0)

    # -- size_caps containment
    def test_caps_containment(self):
        f = Fixture(self.base)
        f.write("agents/state/overlord.md", HEAD + rows(("alpha", "next: a")) + TAIL)
        outside = Path(self.base) / "outside-big.txt"
        outside.write_text("x" * 5000)
        f.write("big.txt", "y" * 3000)
        os.symlink(outside, f.repo / "link.txt")                    # inside the repo by name, outside by realpath
        f.write("agents/state/ceiling.json", json.dumps({"size_caps": {
            "big.txt": 100,                                          # inside, over: reported
            "../outside-big.txt": 100,                               # climbs out: ignored with a notice
            str(outside): 100,                                       # absolute: ignored with a notice
            "link.txt": 100,                                         # symlink out: skipped silently
            "~/x": 100,
        }}))
        rc, out, _ = f.run()
        self.assertEqual(rc, 0)
        self.assertIn("OVER CAP big.txt 3000 (cap 100)", out)
        self.assertEqual(out.count("IGNORED size_caps entry"), 3)
        self.assertNotIn("OVER CAP link.txt", out)
        self.assertNotIn("outside-big", out.replace("'../outside-big.txt'", "").replace(repr(str(outside)), ""))

    def test_budget_wins(self):
        f = Fixture(self.base)
        f.write("agents/state/overlord.md", HEAD + rows(*[(f"i{n}", "next: " + "w" * 400) for n in range(9)]) + TAIL)
        rc, out, _ = f.run("--budget", "1500")
        self.assertLessEqual(len(out.encode()), 1500)


if __name__ == "__main__":
    unittest.main(verbosity=1)
