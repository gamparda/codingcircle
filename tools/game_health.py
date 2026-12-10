#!/usr/bin/env python3
"""How healthy battles are, measured with the AIs on random decks (tools/ai_duel.gd --pool=random):

    python tools/game_health.py --label NAME [--matchups N] [--seeds K] [--jobs J] [-- --rule.<field>=V ...]

Plays every matchup from both sides, AutoPlayer against AutoPlayer and LookaheadAI against AutoPlayer, saves
the games to game-health/NAME_{auto,lookahead}.json and prints:
  unfinished   share of battles still undecided at 300 s (no base destroyed)
  length       median length of the battles that ended
  deck edge    how far the better deck's score is from 1/2 when two AutoPlayers play it (0: even matchups,
               0.5: one deck always wins whoever plays it)
  skill        LookaheadAI's score against AutoPlayer (1/2: playing better makes no difference)
  hopeless     share of decks LookaheadAI could not win a single game with against AutoPlayer
Rules being tried go after "--" as --rule.<field>=V (BattleModel fields), for both runs.
"""
import argparse
import json
import pathlib
import statistics
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
POINTS = {"win": 1.0, "draw": 0.5, "loss": 0.0}


def run(label: str, player: str, matchups: int, seeds: int, jobs: int, rules: list) -> dict:
    out = ROOT / "game-health" / f"{label}_{player}.json"
    out.parent.mkdir(exist_ok=True)
    command = [sys.executable, str(ROOT / "tools" / "ai_duel.py"), "--jobs", str(jobs), "--save", str(out), "--",
               f"--player={player}", "--opponent=auto", "--pool=random", f"--matchups={matchups}", f"--seeds={seeds}", *rules]
    done = subprocess.run(command, capture_output=True, text=True, encoding="utf-8", errors="replace")
    if done.returncode != 0:
        raise SystemExit(done.stdout + done.stderr)
    print(f"  {player}: {done.stdout.strip().splitlines()[-1]}")
    return json.loads(out.read_text(encoding="utf-8"))


def summary(auto: dict, smart: dict) -> dict:
    games = list(auto.values()) + list(smart.values())
    ended = [g["seconds"] for g in games if g.get("bases") and min(g["bases"]) <= 0]
    # Deck edge: per matchup, deck a's score over both seats when both sides are AutoPlayer.
    by_matchup = {}
    for g in auto.values():
        a_score = POINTS[g["result"]] if g["side"] == "side=0" else 1.0 - POINTS[g["result"]]
        by_matchup.setdefault(g["scenario"], []).append(a_score)
    edge = statistics.mean(abs(statistics.mean(v) - 0.5) for v in by_matchup.values())
    by_deck = {}
    for g in smart.values():
        by_deck.setdefault((g["scenario"], g["side"]), []).append(POINTS[g["result"]])
    return {
        "unfinished": 1.0 - len(ended) / len(games),
        "length": statistics.median(ended) if ended else 0.0,
        "deck_edge": edge,
        "skill": statistics.mean(POINTS[g["result"]] for g in smart.values()),
        "hopeless": sum(1 for v in by_deck.values() if max(v) == 0.0) / len(by_deck),
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--label", required=True)
    parser.add_argument("--matchups", type=int, default=60)
    parser.add_argument("--seeds", type=int, default=2)
    parser.add_argument("--jobs", type=int, default=11)
    args, rules = parser.parse_known_args()
    rules = [r for r in rules if r != "--"]
    print(f"[{args.label}] {' '.join(rules) or '(current rules)'}")
    auto = run(args.label, "auto", args.matchups, args.seeds, args.jobs, rules)
    smart = run(args.label, "lookahead", args.matchups, args.seeds, args.jobs, rules)
    result = summary(auto, smart)
    (ROOT / "game-health" / f"{args.label}_summary.json").write_text(json.dumps(result, indent=1), encoding="utf-8")
    print(f"  unfinished {result['unfinished']:.3f}  length {result['length']:.0f} s  deck edge {result['deck_edge']:.3f}  "
          f"skill {result['skill']:.3f}  hopeless {result['hopeless']:.3f}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
