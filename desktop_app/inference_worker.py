"""Line-delimited JSON worker for the native macOS app. Never imports Tk."""
from __future__ import annotations
import json
import os
import queue
import sys
import threading
import time
from pathlib import Path

for name in ("OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS", "VECLIB_MAXIMUM_THREADS", "MKL_NUM_THREADS"):
    os.environ[name] = "1"
sys.dont_write_bytecode = True
ROOT = Path(sys._MEIPASS) if getattr(sys, "frozen", False) else Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from ai_player import AIPlayer
from board import Connect4Board

MODELS = {"cnn": "connect4_cnn.pt", "linear": "connect4_linear.joblib", "logistic": "connect4_logistic.joblib"}


class Cancelled(Exception):
    pass


class FinishSearch(Exception):
    pass


def main():
    requests = queue.Queue()
    latest = [-1]
    finish_revision = [None]

    def read_requests():
        try:
            for line in sys.stdin:
                try:
                    request = json.loads(line)
                    revision = int(request["revision"])
                    if request.get("action") == "moveNow":
                        if latest[0] == revision:
                            finish_revision[0] = revision
                        continue
                    latest[0] = revision
                    requests.put(request)
                except (ValueError, KeyError, TypeError):
                    continue
        finally:
            latest[0] = -1
            requests.put(None)

    class InterruptibleAI(AIPlayer):
        revision = -1
        deadline = float("inf")
        interruptible = False

        def check(self):
            if latest[0] != self.revision:
                raise Cancelled
            if self.interruptible and (finish_revision[0] == self.revision or time.monotonic() >= self.deadline):
                raise FinishSearch

        def _evaluate_positions(self, *args, **kwargs):
            self.check()
            return super()._evaluate_positions(*args, **kwargs)

        def _predict_scores(self, *args, **kwargs):
            self.check()
            return super()._predict_scores(*args, **kwargs)

    threading.Thread(target=read_requests, daemon=True).start()
    cache = {}
    torch_ready = False
    while True:
        request = requests.get()
        while request is not None:
            try:
                request = requests.get_nowait()
            except queue.Empty:
                break
        if request is None:
            return
        revision = int(request["revision"])
        if revision != latest[0]:
            continue
        started = time.perf_counter()
        result = {"revision": revision}
        try:
            model = request["model"]
            if model not in MODELS:
                raise ValueError("Unsupported opponent")
            if model == "cnn" and not torch_ready:
                import torch
                torch.set_num_threads(1)
                torch.set_num_interop_threads(1)
                torch_ready = True
            if model not in cache:
                cache[model] = InterruptibleAI(ROOT / "models" / MODELS[model])
            ai = cache[model]
            ai.revision = revision
            depth = request["depth"]
            if type(depth) is not int or not 1 <= depth <= 42:
                raise ValueError("Enter a whole number from 1 to 42.")
            ai.interruptible = False
            ai.check()
            board = Connect4Board()
            for col in request.get("moves", []):
                if board.is_terminal() or type(col) is not int or not board.drop(col, board.current_player()):
                    raise ValueError("Invalid move history")
            if request.get("play") and not board.is_terminal():
                target = min(depth, 42 - len(request.get("moves", [])))
                ai.deadline = time.monotonic() + 30
                for level in range(1, target + 1):
                    ai.depth = level
                    ai.interruptible = level > 1
                    try:
                        col, analysis = ai.choose_move_with_analysis(board)
                    except FinishSearch:
                        break
                    result.update(col=col, reason=analysis[0].reason, completed=level, target=target)
                    if request.get("progress") and level < target:
                        print(json.dumps(dict(revision=revision, progress=level, target=target)), flush=True)
            result["elapsed"] = time.perf_counter() - started
        except Cancelled:
            continue
        except ModuleNotFoundError as exc:
            result["error"] = "CNN needs PyTorch. Choose Linear or Logistic." if exc.name == "torch" else f"Missing dependency: {exc.name}"
        except Exception as exc:
            result["error"] = str(exc)
        if revision == latest[0]:
            print(json.dumps(result), flush=True)


if __name__ == "__main__":
    main()
