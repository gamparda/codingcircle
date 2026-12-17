#!/usr/bin/env python3
"""Does territory pressure help the side already winning? Plays the same games under several pressure rules
and compares how often the side behind comes back (tools/ai_duel.gd --trace).

    python tools/pressure_study.py [--jobs J] [--seeds N] [--matchups M] [--players auto,strategist] [--report]

Each chunk of games (one seed, one rule, one pair of players) is saved to game-health/pressure/ as it
finishes, so a stopped run goes on where it was. --report only prints what is saved.
"""
import argparse
import concurrent.futures
import math
import os
import pathlib
import re
import statistics
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
from run_suite import find_godot, native_override  # noqa: E402

OUT = ROOT / "game-health" / "pressure"
MARKS = [30, 45, 60, 90, 120]
RULES = {
    "none": ["--mod.pressure=0"],
    # "now": v0.52-0.54, the full rate from the start. "late90" became the game's rule.
    "now": ["--mod.pressure=10"],
    "late90": ["--late-pressure=90,30,10"],
}
# The strategist as the game plays it.
STRATEGIST = ["use_stance=1", "hold_release=2", "act_delay=6"]
PLAYERS = {
    "auto": ["--player=auto", "--opponent=auto"],
    "strategist": ["--player=lookahead", "--opponent=lookahead"] + [f"--{p}.{s}" for s in STRATEGIST for p in ("ai", "opp")],
}


def play(godot, rule, players, seed, matchups, shard, shards):
    path = OUT / f"{players}_{rule}_m{matchups}_s{seed}_{shard}of{shards}.txt"
    if path.exists():
        return
    env = dict(os.environ)
    env.update(native_override())
    command = [godot, "--headless", "--path", str(ROOT), "-s", "tools/ai_duel.gd", "--", *PLAYERS[players], *RULES[rule],
               "--pool=random", f"--matchups={matchups}", "--seeds=1", f"--first-seed={seed}", f"--shard={shard}/{shards}",
               f"--trace={','.join(map(str, MARKS))}", "--max-seconds=300"]
    done = subprocess.run(command, capture_output=True, text=True, encoding="utf-8", errors="replace", env=env)
    if done.returncode != 0 or "RECORD" not in done.stdout or "ERROR" in done.stderr:
        raise SystemExit(f"{path.name} failed:\n{done.stdout[-1500:]}\n{done.stderr[-1500:]}")
    part = path.with_suffix(".part")
    part.write_text("\n".join(l for l in done.stdout.splitlines() if l.startswith("TRACE")) + "\n", encoding="utf-8")
    part.replace(path)


def load(players, rule, matchups):
    games = {}
    for path in OUT.glob(f"{players}_{rule}_m{matchups}_s*_*.txt"):
        seed = int(re.search(r"_s(\d+)_", path.name).group(1))
        for line in path.read_text(encoding="utf-8").splitlines():
            if not line.startswith("TRACE"):
                continue
            parts = line.split()
            g = dict(p.split("=", 1) for p in parts[2:])
            leads = {}
            for entry in filter(None, g["leads"].split(",")):
                t, army, base = entry.split(":")
                leads[int(t)] = (tuple(map(float, army.split("/"))), tuple(map(float, base.split("/"))))
            games[(seed, int(parts[1]))] = {
                "decided": g["decided"] == "1", "winner": int(g["winner"]), "t": float(g["t"]), "first": int(g["first"]),
                "drained": tuple(map(float, g["drained"].split("/"))), "bases": tuple(map(float, g["bases"].split("/"))), "leads": leads}
    return games


def share(hits, n):
    return f"{hits / n:.3f} +-{1.96 * math.sqrt(max(hits / n * (1 - hits / n), 1e-9) / n):.3f} ({n})" if n else "-"


def comeback(games, mark, which, gap):
    """Of the games still on at `mark` where one side led by more than `gap`, how often the other side won."""
    hits = n = 0
    for g in games:
        if mark not in g["leads"] or g["winner"] == 2:
            continue
        a, b = g["leads"][mark][which]
        if abs(a - b) <= gap:
            continue
        n += 1
        hits += g["winner"] != (0 if a > b else 1)
    return hits, n


def report(players, matchups):
    data = {rule: load(players, rule, matchups) for rule in RULES}
    common = set.intersection(*(set(d) for d in data.values())) if all(data.values()) else set()
    if not common:
        return
    print(f"\n== {players}: the same {len(common)} games under each rule")
    for rule, all_games in data.items():
        games = [all_games[k] for k in sorted(common)]
        ended = [g for g in games if g["decided"]]
        lost = sum(500.0 - b for g in games for b in g["bases"])
        print(f"[{rule}] undecided {1 - len(ended) / len(games):.3f}  median length {statistics.median(g['t'] for g in ended):.0f} s  "
              f"base damage from pressure {sum(sum(g['drained']) for g in games) / max(1.0, lost):.2f}")
        for mark in MARKS:
            print(f"   behind at {mark:>3} s, won anyway:  army+bank {share(*comeback(games, mark, 0, 30.0))}   base health {share(*comeback(games, mark, 1, 25.0))}")
        firsts = [g for g in games if g["first"] != -1 and g["winner"] != 2]
        if rule != "none":
            # The same game with and without pressure: whose win does the rule change?
            kept = turned = to_leader = to_behind = 0
            for k in sorted(common):
                before, after = data["none"][k], all_games[k]
                if 60 not in before["leads"] or 2 in (before["winner"], after["winner"]):
                    continue
                a, b = before["leads"][60][0]
                if before["winner"] == after["winner"]:
                    kept += 1
                else:
                    turned += 1
                    to_leader += after["winner"] == (0 if a > b else 1)
                    to_behind += after["winner"] != (0 if a > b else 1)
            print(f"   winner changed from no pressure: {turned} of {kept + turned} (to the side ahead in army at 60 s {to_leader}, to the one behind {to_behind})")
        print(f"   first side past the middle won {share(sum(g['first'] == g['winner'] for g in firsts), len(firsts))}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--jobs", type=int, default=11)
    parser.add_argument("--seeds", type=int, default=2)
    parser.add_argument("--first-seed", type=int, default=0)
    parser.add_argument("--matchups", type=int, default=60)
    parser.add_argument("--shards", type=int, default=12)
    parser.add_argument("--players", default="auto,strategist")
    parser.add_argument("--report", action="store_true")
    args = parser.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    names = args.players.split(",")
    if not args.report:
        godot = find_godot()
        jobs = [(godot, rule, p, seed, args.matchups, shard, args.shards) for p in names
                for seed in range(args.first_seed, args.first_seed + args.seeds) for rule in RULES for shard in range(args.shards)]
        with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
            list(pool.map(lambda job: play(*job), jobs))
    for p in names:
        report(p, args.matchups)


if __name__ == "__main__":
    main()
