"""Integration tests for the headless Python service used by the native app."""
import json
import os
import queue
import subprocess
import sys
import threading
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))


class NativeWorkerTests(unittest.TestCase):
    def setUp(self):
        self.process = subprocess.Popen(
            [os.environ["CONNECT_FOUR_TEST_WORKER"]] if "CONNECT_FOUR_TEST_WORKER" in os.environ else
            [sys.executable, "-u", "-B", str(ROOT / "desktop_app/inference_worker.py")],
            cwd="/private/tmp",
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True,
        )
        self.results = queue.Queue()

        def reader():
            for line in self.process.stdout:
                self.results.put(json.loads(line))

        self.reader = threading.Thread(target=reader, daemon=True)
        self.reader.start()

    def tearDown(self):
        self.process.stdin.close()
        try:
            self.process.wait(timeout=4)
        except subprocess.TimeoutExpired:
            self.process.terminate()
            self.process.wait(timeout=4)
        self.reader.join(timeout=1)
        stderr = self.process.stderr.read()
        self.process.stdout.close()
        self.process.stderr.close()
        self.assertEqual(self.process.returncode, 0, stderr)

    def send(self, revision, model="cnn", moves=None, play=True, depth=2):
        self.process.stdin.write(json.dumps(dict(revision=revision, model=model, moves=moves or [3], play=play, depth=depth))+"\n")
        self.process.stdin.flush()

    def result(self, revision):
        end = time.monotonic()+20
        while True:
            result = self.results.get(timeout=max(.1, end-time.monotonic()))
            if result["revision"] == revision:
                return result

    def test_all_opponents_match_original_ai(self):
        from board import Connect4Board
        from ai_player import AIPlayer
        board = Connect4Board()
        for col in [3, 2, 4]:
            board.drop(col, board.current_player())
        for revision, (model, filename) in enumerate([
            ("cnn", "connect4_cnn.pt"), ("linear", "connect4_linear.joblib"),
            ("logistic", "connect4_logistic.joblib"),
        ]):
            self.send(revision, model, [3,2,4])
            actual = self.result(revision)
            self.assertNotIn("error", actual)
            expected = AIPlayer(ROOT/"models"/filename, depth=2).choose_move(board.copy())
            self.assertEqual(actual["col"], expected)

    def test_rapid_model_switch_and_cached_cnn(self):
        self.send(0, play=False)
        self.assertNotIn("error", self.result(0))
        start = time.perf_counter()
        for revision in range(1, 31):
            self.send(revision, ["cnn", "linear", "logistic"][revision % 3], play=False)
        self.send(31, "cnn", play=True)
        result = self.result(31)
        self.assertNotIn("error", result)
        self.assertIn(result["col"], range(7))
        elapsed = time.perf_counter()-start
        self.assertLess(elapsed, 3)
        print(f"\n30 rapid switches + cached CNN reply: {elapsed:.3f}s", flush=True)

    def test_mlp_unavailable_and_recovery(self):
        self.send(1, "nn")
        self.assertIn("error", self.result(1))
        self.send(2, "linear")
        self.assertIn("col", self.result(2))

    def test_custom_depth_and_move_now(self):
        self.send(1, "linear", depth=4)
        self.assertEqual(self.result(1)["completed"], 4)
        request = dict(revision=2, model="cnn", moves=[3], play=True, depth=42, progress=True)
        self.process.stdin.write(json.dumps(request) + "\n")
        self.process.stdin.flush()
        self.assertEqual(self.result(2)["progress"], 1)
        self.process.stdin.write(json.dumps(dict(revision=2, action="moveNow")) + "\n")
        self.process.stdin.flush()
        while True:
            answer = self.result(2)
            if "progress" not in answer:
                break
        self.assertIn(answer["col"], range(7))
        self.assertEqual(answer["target"], 41)
        self.assertLess(answer["completed"], answer["target"])

    def test_invalid_history_is_rejected(self):
        self.send(1, "linear", [8])
        self.assertIn("error", self.result(1))


if __name__ == "__main__":
    unittest.main()
