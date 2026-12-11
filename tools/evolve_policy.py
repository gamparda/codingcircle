#!/usr/bin/env python3
"""Evolves AutoPlayer's unit weights by playing (tools/evolve_policy.gd): a win scores, a loss does not.

    python tools/evolve_policy.py [--generations N] [--population P] [--sigma S] [--pairs K] [--self-play]
                                  [--jobs J] [--out FILE]

Evolution strategy on log-weights (one per unit kind): each generation tries P/2 random nudges of the current
weights and their opposites, each on the same K fresh deck pairs (played from both sides), and moves the weights
toward the nudges that won more. The opponent is the plain AutoPlayer (seeded random weights), or with
--self-play the current weights themselves. Every few generations the current weights are scored on a fixed
held-out set against the plain AutoPlayer. The weights are written to --out (JSON) as they go.
"""
import argparse
import concurrent.futures
import json
import math
import os
import pathlib
import random
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
from run_suite import find_godot, native_override  # noqa: E402

KINDS = ["shield", "swordsman", "archer", "healer", "berserker", "warlock", "necromancer", "zombie", "paladin", "sniper",
         "demon_lord", "general", "bomber", "joker", "king", "hero", "raider", "preacher", "psychic", "shaman"]


def text(weights: dict) -> str:
    return ",".join(f"{kind}:{value:.4f}" for kind, value in weights.items())


def play(godot: str, weights: dict, pairs: int, first: int, opponent: dict | None) -> float:
    env = dict(os.environ)
    env.update(native_override())
    command = [godot, "--headless", "--path", str(ROOT), "-s", "tools/evolve_policy.gd", "--",
               f"--weights={text(weights)}", f"--pairs={pairs}", f"--first={first}"]
    if opponent is not None:
        command.append(f"--opponent-weights={text(opponent)}")
    for attempt in range(3):
        # A Godot process now and then exits without a word; the same games are played again.
        done = subprocess.run(command, capture_output=True, text=True, encoding="utf-8", errors="replace", env=env)
        found = re.search(r"RESULT score=([0-9.]+)", done.stdout)
        if found:
            return float(found.group(1))
    raise RuntimeError(f"exit {done.returncode}: " + done.stdout[-2000:] + done.stderr[-2000:])


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--generations", type=int, default=60)
    parser.add_argument("--population", type=int, default=20)
    parser.add_argument("--sigma", type=float, default=0.25)
    parser.add_argument("--rate", type=float, default=0.15)
    parser.add_argument("--pairs", type=int, default=60)
    parser.add_argument("--held-out", type=int, default=150)
    parser.add_argument("--check-every", type=int, default=5)
    parser.add_argument("--self-play", action="store_true")
    parser.add_argument("--mix", action="store_true", help="half the games against the plain AutoPlayer, half against the current weights")
    parser.add_argument("--init", help="start from the weights in this JSON file (as --out writes)")
    parser.add_argument("--jobs", type=int, default=11)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--out", default="evolved_weights.json")
    options = parser.parse_args()
    godot = find_godot()
    rng = random.Random(options.seed)
    mean = {kind: 0.0 for kind in KINDS}
    if options.init:
        start = json.loads(pathlib.Path(options.init).read_text())["weights"]
        mean = {kind: math.log(float(start.get(kind, 1.0))) for kind in KINDS}
    weights = lambda logs: {kind: math.exp(value) for kind, value in logs.items()}
    initial = weights(mean)
    pool = concurrent.futures.ThreadPoolExecutor(options.jobs)

    def held_out(logs: dict, opponent: dict | None = None) -> float:
        # Shards of the held-out pairs (seeds from 100000), against the plain AutoPlayer (or `opponent`).
        size = math.ceil(options.held_out / options.jobs)
        futures = [pool.submit(play, godot, weights(logs), min(size, options.held_out - start), 100000 + start, opponent)
                   for start in range(0, options.held_out, size)]
        scores = [future.result() for future in futures]
        return sum(scores) / len(scores)

    history = [{"generation": -1, "held_out": held_out(mean)}]
    print(json.dumps(history[0]), flush=True)
    for generation in range(options.generations):
        first = 1000 + generation * options.pairs
        nudges = []
        for _ in range(options.population // 2):
            nudge = {kind: rng.gauss(0.0, 1.0) for kind in KINDS}
            nudges.append(nudge)
            nudges.append({kind: -value for kind, value in nudge.items()})
        opponent = weights(mean) if options.self_play else None
        if options.mix:
            half = options.pairs // 2
            plain = [pool.submit(play, godot, weights({kind: mean[kind] + options.sigma * nudge[kind] for kind in KINDS}),
                                 half, first, None) for nudge in nudges]
            itself = [pool.submit(play, godot, weights({kind: mean[kind] + options.sigma * nudge[kind] for kind in KINDS}),
                                  options.pairs - half, first + half, weights(mean)) for nudge in nudges]
            scores = [(a.result() + b.result()) / 2.0 for a, b in zip(plain, itself)]
        else:
            futures = [pool.submit(play, godot, weights({kind: mean[kind] + options.sigma * nudge[kind] for kind in KINDS}),
                                   options.pairs, first, opponent) for nudge in nudges]
            scores = [future.result() for future in futures]
        # Ranks, centred: the best nudge pulls most, the worst pushes most.
        order = sorted(range(len(scores)), key=lambda index: scores[index])
        utility = [0.0] * len(scores)
        for rank, index in enumerate(order):
            utility[index] = rank / (len(scores) - 1) - 0.5
        for kind in KINDS:
            step = sum(utility[i] * nudges[i][kind] for i in range(len(nudges))) / len(nudges)
            mean[kind] += options.rate * 4.0 * step
        entry = {"generation": generation, "best": max(scores), "average": sum(scores) / len(scores)}
        if (generation + 1) % options.check_every == 0 or generation == options.generations - 1:
            entry["held_out"] = held_out(mean)
            if options.init:
                entry["vs_start"] = held_out(mean, initial)
        history.append(entry)
        print(json.dumps(entry), flush=True)
        pathlib.Path(options.out).write_text(json.dumps({"weights": weights(mean), "history": history}, indent=1))
    print("WEIGHTS " + text(weights(mean)))


if __name__ == "__main__":
    main()
