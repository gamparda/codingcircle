#!/usr/bin/env python3
"""Learns LookaheadAI's evaluation from battle outcomes.

    python tools/ai_learn.py collect OUT.txt --seeds K [--first-seed N] [--jobs J]
        plays battles (tools/ai_records.gd) in parallel and writes their positions and outcomes
    python tools/ai_learn.py policy-collect OUT.txt --seeds K [--first-seed N] [--jobs J]
        records LookaheadAI's decisions (tools/ai_policy_records.gd)
    python tools/ai_learn.py policy TRAIN.txt --check HELD_OUT.txt [--l2 X]
        fits LearnedPlayer's policy_weights to them: a conditional logit (each decision a choice among its
        options) by Newton's method; prints the weights and how often each policy picks what LookaheadAI did
    python tools/ai_learn.py fit TRAIN.txt [TRAIN2.txt ...] --check HELD_OUT.txt [--l2 X]
        fits a logistic regression: the chance that side 0 wins from LookaheadAI.features(); prints the weights
        (FEATURES order, for LookaheadAI.weights) and how well they and the hand-made evaluation predict
        outcomes of the held-out battles

The model has no intercept and every position is also used mirrored (features negated, outcome flipped), so a
position and its mirror image get opposite scores, as an evaluation for either side must.
"""
import argparse
import concurrent.futures
import json
import os
import pathlib
import subprocess
import sys

import numpy as np

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
from run_suite import find_godot, native_override  # noqa: E402

FEATURES = ["units", "power", "health", "stacks", "front", "advance", "structures", "generators", "base", "bank", "mages", "count"]


def collect(out: str, seeds: int, first_seed: int, jobs: int, script: str = "tools/ai_records.gd", prefix: str = "ROW ", extra: list = ()) -> None:
    godot = find_godot()
    env = dict(os.environ)
    env.update(native_override())

    def shard(index: int) -> str:
        command = [godot, "--headless", "--path", str(ROOT), "-s", script, "--",
                   f"--seeds={seeds}", f"--first-seed={first_seed}", f"--shard={index}/{jobs}", *extra]
        done = subprocess.run(command, capture_output=True, text=True, encoding="utf-8", errors="replace", env=env)
        if "DONE" not in done.stdout:
            raise SystemExit(f"shard {index} failed:\n{done.stdout[-2000:]}\n{done.stderr[-2000:]}")
        return "\n".join(line for line in done.stdout.splitlines() if line.startswith(prefix))

    with concurrent.futures.ThreadPoolExecutor(jobs) as pool:
        parts = list(pool.map(shard, range(jobs)))
    text = "\n".join(p for p in parts if p) + "\n"
    pathlib.Path(out).write_text(text, encoding="utf-8")
    print(f"{text.count(prefix)} records -> {out}")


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


POLICY_FEATURES = ["score", "ready", "short", "cost", "count", "attacker", "nothing", "bank", "danger", "army"]


def load_decisions(path: str) -> list:
    """Each decision as (option features [n x F], index chosen); decisions whose choice is not an option are left out."""
    decisions = []
    for line in pathlib.Path(path).read_text(encoding="utf-8").splitlines():
        if not line.startswith("DEC "):
            continue
        record = json.loads(line[4:])
        names = [o[0] for o in record["options"]]
        if record["chosen"] in names:
            decisions.append((np.array([o[1:] for o in record["options"]], dtype=float), names.index(record["chosen"])))
    return decisions


def fit_choice(decisions: list, l2: float) -> np.ndarray:
    """Newton's method on the conditional logit's log-likelihood plus l2 * |w|^2 per decision."""
    w = np.zeros(len(POLICY_FEATURES))
    for _ in range(60):
        gradient = 2.0 * l2 * w * len(decisions)
        hessian = 2.0 * l2 * np.eye(len(w)) * len(decisions)
        for x, chosen in decisions:
            u = x @ w
            p = np.exp(u - u.max())
            p /= p.sum()
            mean = p @ x
            gradient += mean - x[chosen]
            centered = x - mean
            hessian += (centered.T * p) @ centered
        step = np.linalg.solve(hessian, gradient)
        w -= step
        if np.abs(step).max() < 1e-8:
            break
    return w


def agreement(decisions: list, pick) -> float:
    return float(np.mean([pick(x) == chosen for x, chosen in decisions]))


def policy(train: list, check: str, l2: float) -> None:
    decisions = [d for path in train for d in load_decisions(path)]
    held = load_decisions(check)
    print(f"{len(decisions)} decisions to learn from, {len(held)} held out")
    w = fit_choice(decisions, l2)
    for name, value in zip(POLICY_FEATURES, w):
        print(f"  {name:<10} {value:+.4f}")
    print("PackedFloat64Array([" + ", ".join(f"{v:.4f}" for v in w) + "])")
    nothing = POLICY_FEATURES.index("nothing")
    print("held-out decisions, share where the policy picks what LookaheadAI did:")
    print(f"  always nothing           {agreement(held, lambda x: int(np.argmax(x[:, nothing]))):.3f}")
    print(f"  best tactics score       {agreement(held, lambda x: int(np.argmax(x[:, 0] - 10 * x[:, nothing]))):.3f}")
    print(f"  learned                  {agreement(held, lambda x: int(np.argmax(x @ w))):.3f}")


def main() -> int:
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="command", required=True)
    c = sub.add_parser("collect")
    c.add_argument("out")
    c.add_argument("--seeds", type=int, default=10)
    c.add_argument("--first-seed", type=int, default=100)
    c.add_argument("--jobs", type=int, default=os.cpu_count() or 4)
    pc = sub.add_parser("policy-collect")
    pc.add_argument("out")
    pc.add_argument("--seeds", type=int, default=4)
    pc.add_argument("--first-seed", type=int, default=100)
    pc.add_argument("--jobs", type=int, default=os.cpu_count() or 4)
    pc.add_argument("--play-on-as", default="", help="LookaheadAI.play_on_as while recording (learned: a second round)")
    pf = sub.add_parser("policy")
    pf.add_argument("train", nargs="+")
    pf.add_argument("--check", required=True)
    pf.add_argument("--l2", type=float, default=1e-4)
    f = sub.add_parser("fit")
    f.add_argument("train", nargs="+")
    f.add_argument("--check", required=True)
    f.add_argument("--l2", type=float, default=1e-4)
    f.add_argument("--only", default="", help="comma-separated features to fit; the rest get weight 0")
    args = parser.parse_args()
    if args.command == "collect":
        collect(args.out, args.seeds, args.first_seed, args.jobs)
    elif args.command == "policy-collect":
        collect(args.out, args.seeds, args.first_seed, args.jobs, "tools/ai_policy_records.gd", "DEC ",
                [f"--play-on-as={args.play_on_as}"] if args.play_on_as else [])
    elif args.command == "policy":
        policy(args.train, args.check, args.l2)
    else:
        fit(args.train, args.check, args.l2, [n for n in args.only.split(",") if n])
    return 0


if __name__ == "__main__":
    sys.exit(main())
