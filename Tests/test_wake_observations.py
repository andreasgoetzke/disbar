import datetime
from pathlib import Path
import runpy
import unittest

observer = runpy.run_path(str(Path(__file__).resolve().parents[1] / "scripts/observe-wakes.py"))


class WakeTests(unittest.TestCase):
    def test_full_wake_only(self):
        records = ["2026-12-18 01:38:44 -0700 " + event for event in (
            "DarkWake DarkWake from Deep Idle", "Wake Requests pending",
            "Wake DarkWake to FullWake from Deep Idle")]
        wakes = list(observer["system_wakes"](records))
        self.assertEqual(wakes, [datetime.datetime(2026, 12, 18, 8, 38, 44)])
        rows = list(observer["observations"]([
            "2026-12-18 08:38:44.462 Display state: On",
            "2026-12-18 08:38:45.084 showing it anyway",
            "2026-12-18 08:38:45.089 Added the menu extra",
            "2026-12-18 08:38:46.000 Display state: Off",
            "2026-12-18 08:38:46.500 Added the menu extra",
            "2026-12-18 08:38:47.000 Display state: On",
            "2026-12-18 08:38:57.001 Added the menu extra"], wakes))
        self.assertEqual([r[2] for r in rows], [0, 622, 627, 0])
        self.assertIn("full wake nearby", rows[0][1])
        self.assertIn("unconfirmed", rows[-1][1])


if __name__ == "__main__":
    unittest.main()
