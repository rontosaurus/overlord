#!/usr/bin/env python3
"""Tests for agents/bin/strategist: the --now git window, direction, lint --apply-check, shape lint.
Run: HATCHERY_TEST=1 python3 agents/bin/test_strategist.py   (standard library only; builds throwaway git repos; never sleeps)"""
import os, shutil, subprocess, sys, tempfile, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
STRAT = os.path.join(HERE, "strategist")
TEMPLATE = os.path.normpath(os.path.join(HERE, "..", ".."))
PAST = "1990-11-01T12:00:00+0000"          # every fixture commit is years before the real clock
GIT = ["git", "-c", "user.name=x", "-c", "user.email=x@example.invalid", "-c", "commit.gpgsign=false"]
GENV = dict(os.environ, GIT_AUTHOR_DATE=PAST, GIT_COMMITTER_DATE=PAST, GIT_CONFIG_NOSYSTEM="1")
SPEC = "# Spec\n\nStatus: building\n\n## Log\n\n- 1990-11-01 started\n"
GOALS = "| # | Goal | Signal | Where |\n|---|---|---|---|\n| G1 | **Keep things up** | s | w |\n| G2 | **Finish what is open** | s | w |\n| G3 | **Nobody serves this** | s | w |\n"
OVERLORD = ("## Open initiatives\n\n| Id | Goal | Brief | Branch | Status | Opened |\n|---|---|---|---|---|---|\n"
            "| 10-site | x | | | running | 1990-11-01 |\n| 20-docs | y | | | running | 1990-11-01 |\n")
PRIO = ("re-ranked 1990-11-01 09:00 UTC\n\n| # | slot | what | why | next (who) | since | source |\n|---|---|---|---|---|---|---|\n"
        "| 1 | tap | finish 10-site | G1 keeps it up | ship (framework) | 11-01 | a |\n| 2 | decide | other | G2 | wait (owner) | 11-01 | b |\n")
BRIEF = "# Weekly\n\nbody line\n\n## Decided\n\n(nothing)\n\n## After\n\ntail\n"


def sh(d, *args, env=None):
    r = subprocess.run(args, cwd=d, capture_output=True, text=True, env=env or GENV)
    assert r.returncode == 0, (args, r.stderr)
    return r.stdout


class Base(unittest.TestCase):
    def setUp(self):
        self.d = tempfile.mkdtemp(prefix="strategist-test-")
        self.home = tempfile.mkdtemp(prefix="strategist-home-")
        self.env = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": self.home, "HATCHERY_TEST": "1", "LC_ALL": "C.UTF-8"}
        sh(self.d, "git", "init", "-q")

    def tearDown(self):
        shutil.rmtree(self.d, ignore_errors=True)
        shutil.rmtree(self.home, ignore_errors=True)

    def put(self, rel, body):
        p = os.path.join(self.d, rel)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "w", encoding="utf-8") as fh:
            fh.write(body)

    def commit(self, msg="c"):
        sh(self.d, "git", "add", "-A")
        sh(self.d, *GIT, "commit", "-q", "-m", msg)

    def strat(self, *args):
        r = subprocess.run([sys.executable, "-B", STRAT, "--repo", self.d, *args], capture_output=True, text=True, env=self.env, cwd=self.home)
        return r.returncode, r.stdout, r.stderr


class ClockTests(Base):
    """The SPEC STALE window is --since=<now-14d> --until=<now>: three cases (design section 5)."""
    def setUp(self):
        super().setUp()
        self.put("roadmap/specs/10-site.md", SPEC)
        self.commit("spec")

    def alarms(self, *now):
        rc, out, err = self.strat(*now, "alarms")
        self.assertEqual(rc, 0, err)
        return out

    def test_inside_window_is_touched(self):
        self.assertNotIn("SPEC STALE", self.alarms("--now", "1990-11-05T10:00:00"))

    def test_after_window_is_stale(self):
        self.assertIn("SPEC STALE 1: 10", self.alarms("--now", "1990-12-10T10:00:00"))

    def test_real_clock_is_stale(self):
        self.assertIn("SPEC STALE 1: 10", self.alarms())

    def test_commit_after_now_is_not_counted(self):
        # a Status change dated after --now lies outside --until, so the spec is stale as of --now
        self.put("roadmap/specs/10-site.md", SPEC.replace("building", "done"))
        later = "1990-12-20T12:00:00+0000"
        sh(self.d, "git", "add", "-A")
        sh(self.d, *GIT, "commit", "-q", "-m", "later", env=dict(GENV, GIT_AUTHOR_DATE=later, GIT_COMMITTER_DATE=later))
        self.assertIn("SPEC STALE", self.alarms("--now", "1990-12-10T10:00:00"))
        self.assertNotIn("SPEC STALE", self.alarms("--now", "1990-12-22T10:00:00"))


class DirectionTests(Base):
    def setUp(self):
        super().setUp()
        self.put("roadmap/goals.md", GOALS)
        self.put("agents/state/overlord.md", OVERLORD)
        self.put("agents/state/priorities.md", PRIO)
        self.commit("state")

    def test_serving_idle_and_no_goal(self):
        rc, out, err = self.strat("--now", "1990-11-05T10:00:00", "direction")
        self.assertEqual(rc, 0, err)
        lines = out.splitlines()
        self.assertIn("G1 · Keep things up · serving: #1(10-site)", lines[0])
        self.assertIn("G2 · Finish what is open · serving: #2", lines[1])
        self.assertIn("G3 · Nobody serves this · serving: none", lines[2])
        self.assertEqual(lines[-1], "no goal: 20-docs")

    def test_idle_goal_last_named_follows_the_clock(self):
        # G3 was named in an old priorities commit: inside the 3-week window it reports a date, after it the goal has been idle
        self.put("agents/state/priorities.md", PRIO + "| 3 | tap | z | G3 | x (owner) | 11-01 | c |\n")
        self.commit("g3")
        self.put("agents/state/priorities.md", PRIO)
        self.commit("g3 gone")
        rc, out, _ = self.strat("--now", "1990-11-10T10:00:00", "direction")
        self.assertIn("G3 · Nobody serves this · serving: none now (last named 1990-11-01)", out)
        rc, out, _ = self.strat("--now", "1990-12-20T10:00:00", "direction")
        self.assertIn("G3 · Nobody serves this · serving: none for >=3w", out)

    def test_no_goals_file_is_quiet(self):
        os.remove(os.path.join(self.d, "roadmap/goals.md"))
        rc, out, _ = self.strat("--now", "1990-11-05T10:00:00", "direction")
        self.assertEqual(rc, 0)
        self.assertTrue(out.splitlines()[0].startswith("no goal:"))

    def test_kit_goals_file_parses(self):
        shutil.copy(os.path.join(TEMPLATE, "roadmap/goals.md"), os.path.join(self.d, "roadmap/goals.md"))
        rc, out, _ = self.strat("--now", "1990-11-05T10:00:00", "direction")
        self.assertEqual(rc, 0)
        self.assertTrue(out.startswith("G1 · Nothing stays broken for more than a day."), out)
        self.assertIn("G2 · ", out)


class ApplyCheckTests(Base):
    def setUp(self):
        super().setUp()
        self.put("agents/state/brief/1990-11-01-weekly.md", BRIEF)
        self.commit("brief")
        self.rel = "agents/state/brief/1990-11-01-weekly.md"

    def check(self, *extra):
        rc, out, _ = self.strat("lint", "--apply-check", self.rel, *extra)
        return rc, out

    def test_unchanged_and_decided_edit_pass(self):
        self.assertEqual(self.check()[0], 0)
        self.put(self.rel, BRIEF.replace("(nothing)", "approve 1\napprove 2"))
        self.assertEqual(self.check()[0], 0)

    def test_edit_outside_decided_fails(self):
        self.put(self.rel, BRIEF.replace("body line", "changed line"))
        rc, out = self.check()
        self.assertEqual(rc, 1)
        self.assertIn("changed outside `## Decided`", out)
        self.put(self.rel, BRIEF.replace("## Decided", "## Other"))
        self.assertEqual(self.check()[0], 1)

    def test_missing_file_and_unknown_base_fail(self):
        os.remove(os.path.join(self.d, self.rel))
        self.assertEqual(self.check()[0], 1)
        self.put(self.rel, BRIEF)
        self.assertEqual(self.check("--base", "nosuchrev")[0], 1)

    def test_base_rev(self):
        base = sh(self.d, "git", "rev-parse", "HEAD").strip()
        self.put(self.rel, BRIEF.replace("tail", "tail two"))
        self.commit("edit")
        self.assertEqual(self.check()[0], 0)               # HEAD already has the edit
        self.assertEqual(self.check("--base", base)[0], 1)


class ShapeLintTests(Base):
    def test_template_state_lints_clean(self):
        shutil.copytree(os.path.join(TEMPLATE, "agents"), os.path.join(self.d, "agents"), ignore=shutil.ignore_patterns("bin"))
        rc, out, err = self.strat("lint")
        self.assertEqual((rc, out), (0, ""), err)

    def test_bad_shape_still_reported(self):
        shutil.copytree(os.path.join(TEMPLATE, "agents"), os.path.join(self.d, "agents"), ignore=shutil.ignore_patterns("bin"))
        self.put("agents/state/next.md", "updated never\n- now · a\n")
        rc, out, _ = self.strat("lint")
        self.assertEqual(rc, 1)
        self.assertIn("next.md: expected 3 lines", out)


if __name__ == "__main__":
    if os.environ.get("HATCHERY_TEST") != "1":
        sys.exit("set HATCHERY_TEST=1 (and a scratch HOME) to run this test")
    unittest.main()
