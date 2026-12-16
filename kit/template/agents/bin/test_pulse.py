#!/usr/bin/env python3
"""Tests for agents/bin/pulse over a fixture repo. Run: env -i PATH=/usr/bin:/bin HOME=<scratch> HATCHERY_TEST=1 python3 agents/bin/test_pulse.py
Never reads the real home folder; every run pins the clock with --now; nothing sleeps."""
import datetime, os, shutil, subprocess, sys, tempfile, unittest
from pathlib import Path

PULSE = Path(__file__).resolve().parent / "pulse"
_BASE = datetime.date(2031, 3, 20)
NOW = _BASE.isoformat()
EM = "\u2014"


def D(days_before):
    return (_BASE - datetime.timedelta(days=days_before)).isoformat()


def run(repo, *args):
    env = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": os.environ.get("HOME", "/nonexistent"), "HATCHERY_TEST": "1"}
    p = subprocess.run([sys.executable, str(PULSE), "--repo", str(repo), "--now", NOW, *args], capture_output=True, text=True, env=env)
    return p.returncode, p.stdout, p.stderr


class PulseTests(unittest.TestCase):
    def setUp(self):
        base = os.environ.get("HOME") or tempfile.gettempdir()
        self.repo = Path(tempfile.mkdtemp(prefix="pulse.", dir=base))
        (self.repo / "agents/state/debriefs").mkdir(parents=True)
        (self.repo / "agents/state/reports").mkdir(parents=True)
        d = []
        for day in (D(2), D(1), D(1)):
            d.append("%sT09:00:00+00:00 | other | init-a | tool X failed 12 times in /tmp/abc%s" % (day, day[-2:]))
        d.append(D(3) + "T09:00:00+00:00 | hook-block:H4 | - | blocked one")
        d.append(D(3) + "T10:00:00+00:00 | hook-ask:H4 | - | asked one")
        d.append(D(900) + "T09:00:00+00:00 | other | init-old | ancient noise that is out of the window")
        d.append("not a drift line")
        (self.repo / "agents/state/drift.log").write_text("# header\n" + "\n".join(d) + "\n")
        (self.repo / "agents/state/notes-to-overmind.md").write_text(
            "- %s (overlord) %s old note before the marker\n<!-- overmind review %s -->\n"
            "- %s (overlord/init-a) %s the tick wrote a brief with no verify\n"
            "- %s (overlord) - the tick wrote a brief with no verify\n" % (D(19), EM, D(15), D(2), EM, D(1)))
        (self.repo / ("agents/state/debriefs/%s-overlord-0123abcd.md" % D(1))).write_text(
            "1. Done.\n2. **Friction.** the hook asked twice for one read\n3. x\n4. Nothing.\n")
        (self.repo / "agents/state/reports/init-a.md").write_text(
            "## Outcome\nok\n## Drift / friction\n- a rule was worked around in the worker prompt\n## Needs human\nnone\n")

    def tearDown(self):
        shutil.rmtree(self.repo, ignore_errors=True)

    def test_ranks_recurring_and_excludes_noise(self):
        rc, out, err = run(self.repo, "--stdout")
        self.assertEqual(rc, 0, err)
        self.assertIn("3× drift:other", out)
        self.assertNotIn("ancient noise", out)           # outside the window
        self.assertNotIn("old note before the marker", out)  # before the last review marker
        self.assertIn("Guard activity (hook asks and blocks): 2 in 14 days", out)
        self.assertIn("- init-a: 3", out)
        self.assertIn("2× note", out)               # em dash and plain dash note lines both parse
        self.assertTrue(out.rstrip().endswith("newly-at-threshold: 1"), out[-200:])

    def test_all_ranks_guard_kinds(self):
        rc, out, _ = run(self.repo, "--stdout", "--all")
        self.assertNotIn("Guard activity", out)
        self.assertIn("hook-block:H4", out)

    def test_now_moves_the_window(self):
        rc, out, _ = run(self.repo, "--stdout", "--days", "1")
        self.assertNotIn("3× drift:other", out)

    def test_now_accepts_a_datetime(self):
        env = {"PATH": "/usr/bin:/bin", "HOME": os.environ.get("HOME", "/nonexistent"), "HATCHERY_TEST": "1"}
        p = subprocess.run([sys.executable, str(PULSE), "--repo", str(self.repo), "--stdout", "--now", NOW + "T23:59:00+00:00"],
                           capture_output=True, text=True, env=env)
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertIn("As of %s" % NOW, p.stdout)

    def test_one_write_and_suggestions_kept(self):
        rc, out, _ = run(self.repo)
        self.assertEqual(rc, 0)
        f = self.repo / "agents/state/pulse.md"
        self.assertTrue(f.is_file())
        text = f.read_text()
        f.write_text(text.replace("- (empty; the overmind writes here)", "- fix the brief wording"))
        rc, out, _ = run(self.repo)
        self.assertIn("fix the brief wording", f.read_text())
        self.assertTrue(out.rstrip().endswith("newly-at-threshold: 0"), out)  # nothing new crossed the second time
        written = sorted(str(p.relative_to(self.repo)) for p in self.repo.rglob("*") if p.is_file() and p.name.startswith("pulse"))
        self.assertEqual(written, ["agents/state/pulse.md"])

    def test_unreadable_source_is_reported_not_fatal(self):
        (self.repo / "agents/state/drift.log").unlink()
        rc, out, _ = run(self.repo, "--stdout")
        self.assertEqual(rc, 0)
        self.assertIn("Could not read", out)

    def test_bad_argument_exits_2_and_output_has_no_em_dash(self):
        rc, _, _ = run(self.repo, "--days", "x")
        self.assertEqual(rc, 2)
        rc, out, _ = run(self.repo, "--stdout")
        self.assertNotIn(EM, out)


if __name__ == "__main__":
    unittest.main()
