#!/usr/bin/env python3
"""Runs tools/ai_duel.gd in parallel shards and sums the record.

    python tools/ai_duel.py [--jobs N] [--save FILE] [--compare FILE] -- <ai_duel.gd options>

Prints wins/losses/draws, the score (a win 1, a draw 1/2) with a 95% interval, and the average decision time.
--save writes each game's result; --compare reads such a file (made with the same games) and counts the games
whose result changed, which tells a real difference from noise better than two scores do.
"""
import argparse
import concurrent.futures
import json
import math
import os
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
from run_suite import find_godot, native_override  # noqa: E402

POINTS = {"win": 1.0, "draw": 0.5, "loss": 0.0}


def shard(godot: str, index: int, count: int, extra: list) -> str:
    env = dict(os.environ)
    env.update(native_override())
    command = [godot, "--headless", "--path", str(ROOT), "-s", "tools/ai_duel.gd", "--", f"--shard={index}/{count}", *extra]
    done = subprocess.run(command, capture_output=True, text=True, encoding="utf-8", errors="replace", env=env)
    if done.returncode != 0 or "RECORD" not in done.stdout:
        raise SystemExit(f"shard {index} failed:\n{done.stdout[-2000:]}\n{done.stderr[-2000:]}")
    return done.stdout


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--jobs", type=int, default=os.cpu_count() or 4)
    parser.add_argument("--save")
    parser.add_argument("--compare")
    args, extra = parser.parse_known_args()
    extra = [a for a in extra if a != "--"]
    godot = find_godot()
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
        outputs = list(pool.map(lambda i: shard(godot, i, args.jobs, extra), range(args.jobs)))
    games = {}
    decisions = 0
    decision_ms = 0.0
    for output in outputs:
        for line in output.splitlines():
            parts = line.split()
            if parts[:1] == ["GAME"]:
                game = {"scenario": parts[2], "side": parts[3], "result": parts[4]}
                for part in parts[5:]:
                    if part.startswith("t="):
                        game["seconds"] = float(part[2:])
                    elif part.startswith("bases="):
                        game["bases"] = [int(v) for v in part[6:].split("/")]
                games[int(parts[1])] = game
            elif parts[:1] == ["RECORD"]:
                fields = dict(p.split("=") for p in parts[1:])
                decisions += int(fields["decisions"])
                decision_ms += float(fields["decision_ms"])
    counts = {k: sum(1 for g in games.values() if g["result"] == k) for k in POINTS}
    n = len(games)
    score = sum(POINTS[g["result"]] for g in games.values()) / max(1, n)
    spread = math.sqrt(sum((POINTS[g["result"]] - score) ** 2 for g in games.values()) / max(1, n - 1)) if n > 1 else 0.0
    margin = 1.96 * spread / math.sqrt(max(1, n))
    timing = f", {decision_ms / decisions:.1f} ms/decision" if decisions else ""
    print(f"{' '.join(extra) or '(defaults)'}: {counts['win']}-{counts['loss']}-{counts['draw']} "
          f"score {score:.3f} +/- {margin:.3f} ({n} games{timing})")
    if args.save:
        pathlib.Path(args.save).write_text(json.dumps(games, indent=0), encoding="utf-8")
    if args.compare:
        before = {int(k): v for k, v in json.loads(pathlib.Path(args.compare).read_text(encoding="utf-8")).items()}
        better = sum(1 for i, g in games.items() if i in before and POINTS[g["result"]] > POINTS[before[i]["result"]])
        worse = sum(1 for i, g in games.items() if i in before and POINTS[g["result"]] < POINTS[before[i]["result"]])
        print(f"  against {args.compare}: {better} games better, {worse} worse")
    return 0


if __name__ == "__main__":
    sys.exit(main())
