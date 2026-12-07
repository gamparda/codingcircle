#!/usr/bin/env python3
"""Learns LookaheadAI's evaluation from battle outcomes.

    python tools/ai_learn.py collect OUT.txt --seeds K [--first-seed N] [--jobs J]
        plays battles (tools/ai_records.gd) in parallel and writes their positions and outcomes
    python tools/ai_learn.py fit TRAIN.txt [TRAIN2.txt ...] --check HELD_OUT.txt [--l2 X]
        fits a logistic regression: the chance that side 0 wins from LookaheadAI.features(); prints the weights
        (FEATURES order, for LookaheadAI.weights) and how well they and the hand-made evaluation predict
        outcomes of the held-out battles

The model has no intercept and every position is also used mirrored (features negated, outcome flipped), so a
position and its mirror image get opposite scores, as an evaluation for either side must.
"""
import argparse
import concurrent.futures
import os
import pathlib
import subprocess
import sys

import numpy as np

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
from run_suite import find_godot, native_override  # noqa: E402

FEATURES = ["units", "power", "health", "stacks", "front", "advance", "structures", "generators", "base", "bank", "mages", "count"]


def collect(out: str, seeds: int, first_seed: int, jobs: int) -> None:
    godot = find_godot()
    env = dict(os.environ)
    env.update(native_override())

    def shard(index: int) -> str:
        command = [godot, "--headless", "--path", str(ROOT), "-s", "tools/ai_records.gd", "--",
                   f"--seeds={seeds}", f"--first-seed={first_seed}", f"--shard={index}/{jobs}"]
        done = subprocess.run(command, capture_output=True, text=True, encoding="utf-8", errors="replace", env=env)
        if "DONE" not in done.stdout:
            raise SystemExit(f"shard {index} failed:\n{done.stdout[-2000:]}\n{done.stderr[-2000:]}")
        return "\n".join(line for line in done.stdout.splitlines() if line.startswith("ROW "))

    with concurrent.futures.ThreadPoolExecutor(jobs) as pool:
        parts = list(pool.map(shard, range(jobs)))
    text = "\n".join(p for p in parts if p) + "\n"
    pathlib.Path(out).write_text(text, encoding="utf-8")
    print(f"{text.count('ROW ')} positions -> {out}")


def load(paths: list) -> tuple:
    rows = []
    for path in paths:
        for line in pathlib.Path(path).read_text(encoding="utf-8").splitlines():
            parts = line.split()
            if parts[:1] == ["ROW"] and len(parts) == 3 + len(FEATURES):
                rows.append([float(v) for v in parts[1:]])
    data = np.array(rows)
    return data[:, 2:], data[:, 0], data[:, 1]


def mirrored(x: np.ndarray, y: np.ndarray) -> tuple:
    return np.vstack([x, -x]), np.concatenate([y, 1.0 - y])


def fit_logistic(x: np.ndarray, y: np.ndarray, l2: float) -> np.ndarray:
    """Newton's method on the mean log-loss plus l2 * |w|^2."""
    w = np.zeros(x.shape[1])
    for _ in range(50):
        p = 1.0 / (1.0 + np.exp(-x @ w))
        gradient = x.T @ (p - y) / len(y) + 2.0 * l2 * w
        hessian = (x.T * (p * (1.0 - p))) @ x / len(y) + 2.0 * l2 * np.eye(len(w))
        step = np.linalg.solve(hessian, gradient)
        w -= step
        if np.abs(step).max() < 1e-9:
            break
    return w


def report(name: str, score: np.ndarray, y: np.ndarray) -> None:
    p = np.clip(1.0 / (1.0 + np.exp(-score)), 1e-6, 1 - 1e-6)
    loss = -np.mean(y * np.log(p) + (1 - y) * np.log(1 - p))
    decided = y != 0.5
    accuracy = np.mean((p[decided] > 0.5) == (y[decided] > 0.5))
    print(f"  {name:<28} log-loss {loss:.4f}   right on {accuracy:.3f} of decided battles")


def hand_made(x: np.ndarray) -> np.ndarray:
    """LookaheadAI's hand-made worth (units, structures, generators at cost 60, base x2, bank) in resources."""
    i = {name: n for n, name in enumerate(FEATURES)}
    return 100.0 * (x[:, i["units"]] + x[:, i["structures"]] + 2.0 * x[:, i["base"]] + x[:, i["bank"]]) + 60.0 * x[:, i["generators"]]


def fit(paths: list, check: str, l2: float, only: list) -> None:
    x, y, elapsed = load(paths)
    xc, yc, _ = load([check])
    if only:
        # Features left out get weight 0 (the others are fitted without them).
        keep = np.array([name in only for name in FEATURES], dtype=float)
        x = x * keep
        xc = xc * keep
    print(f"{len(y)} positions to learn from, {len(yc)} held out")
    w = fit_logistic(*mirrored(x, y), l2)
    print("weights (FEATURES order):")
    for name, value in zip(FEATURES, w):
        print(f"  {name:<12} {value:+.4f}")
    print("PackedFloat64Array([" + ", ".join(f"{v:.4f}" for v in w) + "])")
    # The hand-made worth as a predictor: one scale factor fitted the same way.
    scale = fit_logistic(*mirrored(hand_made(x)[:, None], y), 0.0)[0]
    print("held-out battles:")
    report("always 50%", np.zeros(len(yc)), yc)
    report(f"hand-made worth (x{scale:.4f})", hand_made(xc) * scale, yc)
    report("learned", xc @ w, yc)


def main() -> int:
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="command", required=True)
    c = sub.add_parser("collect")
    c.add_argument("out")
    c.add_argument("--seeds", type=int, default=10)
    c.add_argument("--first-seed", type=int, default=100)
    c.add_argument("--jobs", type=int, default=os.cpu_count() or 4)
    f = sub.add_parser("fit")
    f.add_argument("train", nargs="+")
    f.add_argument("--check", required=True)
    f.add_argument("--l2", type=float, default=1e-4)
    f.add_argument("--only", default="", help="comma-separated features to fit; the rest get weight 0")
    args = parser.parse_args()
    if args.command == "collect":
        collect(args.out, args.seeds, args.first_seed, args.jobs)
    else:
        fit(args.train, args.check, args.l2, [n for n in args.only.split(",") if n])
    return 0


if __name__ == "__main__":
    sys.exit(main())
