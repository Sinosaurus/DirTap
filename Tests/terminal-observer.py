"""Exercise the live regression's window and TTY accounting without launching Terminal."""
from contextlib import redirect_stdout
from importlib import import_module
from io import StringIO
import json
from pathlib import Path
from subprocess import CompletedProcess
import unittest
from unittest.mock import patch

harness = import_module("terminal-integration")


def frame(windows=(), visible=(), ttys=(), in_folder=(), running=True):
    return dict(pids=[100] if running else [], windows=windows, visibleWindows=visible,
                ttys=ttys, in_folder=in_folder)


class TerminalObservationTests(unittest.TestCase):
    def measure(self, frames, expected):
        remaining = iter(frames)
        current = {}

        def output(args, **kwargs):
            if args == ["observer", "--window-ids"]:
                current.update(next(remaining))
                return json.dumps(current).encode()
            self.assertEqual(args[0], "/bin/ps")
            return "".join(f"{200 + tty} 100 ttys{tty:03}\n" for tty in current["ttys"])

        def execute(args, **kwargs):
            if args[0] == "sender":
                self.assertEqual(args[1], "--open")
                return CompletedProcess(args, 0)
            self.assertEqual(args[0], "/usr/sbin/lsof")
            return CompletedProcess(args, 0, "".join(f"p{200 + tty}\n" for tty in current["in_folder"]))

        # One timestamp for the initial deadline, then one per post-click sample.
        clock = [0] * (len(frames) - 1) + [7]
        log = StringIO()
        with patch.object(harness, "build_probe", return_value=("observer", "sender")), \
             patch.object(harness.subprocess, "check_output", side_effect=output), \
             patch.object(harness.subprocess, "run", side_effect=execute), \
             patch.object(harness.time, "monotonic", side_effect=clock), \
             patch.object(harness.time, "sleep"), redirect_stdout(log):
            if expected == (1, 1, 1):
                try:
                    result = harness.run(Path.cwd())
                except SystemExit as failure:
                    self.fail(f"{failure}\n{log.getvalue()}")
                self.assertEqual(result["new_windows"], 1)
            else:
                with self.assertRaisesRegex(SystemExit, "expected one new window"):
                    harness.run(Path.cwd())
        self.assertIn("New windows: %d; new terminal sessions: %d; new sessions in requested folder: %d" % expected,
                      log.getvalue())

    def test_cold_start_ignores_nine_invisible_layer_zero_surfaces(self):
        self.measure([frame(running=False), frame(list(range(10)), [9], [1], [1])], (1, 1, 1))

    def test_existing_hidden_window_becoming_visible_is_not_new(self):
        self.measure([frame([5], [], [1]), frame([5, 6], [5, 6], [1, 2], [2])], (1, 1, 1))

    def test_two_new_visible_windows_across_different_samples_fail(self):
        self.measure([frame(), frame([7], [7], [1], [1]), frame([7, 8], [8], [1], [1])], (2, 1, 1))

    def test_two_new_ttys_in_one_window_fail(self):
        self.measure([frame(), frame([7], [7], [1, 2], [2])], (1, 2, 1))


if __name__ == "__main__":
    unittest.main()
