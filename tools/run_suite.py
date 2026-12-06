#!/usr/bin/env python3
"""Run test suites declared in tests/suites.json.

    python tools/run_suite.py all              # every suite except the manual ones (render, production)
    python tools/run_suite.py unit network     # selected suites
    python tools/run_suite.py render           # needs a real display (xvfb/GPU)
    python tools/run_suite.py production       # talks to the live game server; its RPC set must match this build

The Godot console binary comes from $GODOT_CONSOLE, then PATH, then the winget install.
Exit code is 1 if any test failed; every failing test is listed at the end.

Tests run several at a time ($TEST_JOBS, default: the number of CPUs), except in the suites listed in SERIAL,
whose tests bind fixed network ports. Each Godot test gets its own empty user data folder, so tests neither
share saves with each other nor touch the game's real one.
"""
import glob
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor

ROOT = pathlib.Path(__file__).resolve().parents[1]
SUITES = json.loads((ROOT / "tests" / "suites.json").read_text(encoding="utf-8"))
# Not part of "all": these need a display or the live production server.
MANUAL = {"render", "production"}
DEFAULT = [name for name in SUITES if name not in MANUAL]
# Their tests bind fixed ports (local servers, LAN discovery, download servers): one at a time.
SERIAL = {"network", "security", "production"}
NATIVE: dict = {}  # filled by main(): see native_override()


def find_godot() -> str:
    explicit = os.environ.get("GODOT_CONSOLE")
    if explicit:
        return explicit
    for name in ("godot", "godot4", "Godot_v4.7.2-stable_linux.x86_64"):
        found = shutil.which(name)
        if found:
            return found
    local = os.environ.get("LOCALAPPDATA", "")
    hits = glob.glob(os.path.join(local, "Microsoft", "WinGet", "Packages", "GodotEngine*", "*console*.exe"))
    if hits:
        return hits[0]
    raise SystemExit("Godot not found: set GODOT_CONSOLE")


def ensure_imported(godot: str) -> None:
    if not (ROOT / ".godot" / "imported").exists():
        subprocess.run([godot, "--headless", "--editor", "--import", "--path", str(ROOT)],
                       cwd=ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=600)


def run_one(godot: str, test: str, timeout: int) -> tuple:
    if test.endswith(".py"):
        cmd = [sys.executable, test]
    else:
        cmd = [godot, "--headless", "--single-threaded-scene", "--path", str(ROOT), "--script", "res://" + test]
    started = time.time()
    with tempfile.TemporaryDirectory(prefix="catwar-test-") as home:
        env = {**os.environ, "PYTHONUTF8": "1"}
        if not test.endswith(".py"):
            # Godot keeps user:// under %APPDATA% (Windows) or $XDG_DATA_HOME (Linux).
            env.update({**NATIVE, "APPDATA": home, "XDG_DATA_HOME": home})
        return _run(cmd, env, timeout, started)


def native_override() -> dict:
    """Where tests find the battle engine once their user data folder is a fresh one.

    CI and source builds put the library in native/bin. Otherwise (a checkout that never built it) the game has
    downloaded it into its real user data folder, user://native/<rules hash>/, which the tests no longer see:
    hand that file over as CATWAR_NATIVE_LIB, the path BattleModel also accepts for the server."""
    if os.environ.get("CATWAR_NATIVE_LIB") or list((ROOT / "native" / "bin").glob("libbattle_native.*")):
        return {}
    rules_hash = subprocess.run([sys.executable, str(ROOT / "tools" / "update_rules_hash.py"), "--print"],
                                capture_output=True, text=True, check=True).stdout.strip()
    from ui_capture import user_data_dir
    found = sorted((user_data_dir() / "native" / rules_hash).glob("libbattle_native.*"))
    return {"CATWAR_NATIVE_LIB": str(found[0])} if found else {}


def _run(cmd: list, env: dict, timeout: int, started: float) -> tuple:
    try:
        proc = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, encoding="utf-8", errors="replace",
                              env=env, timeout=timeout)
        return proc.returncode, (proc.stdout + proc.stderr), time.time() - started
    except subprocess.TimeoutExpired as error:
        # Godot script errors can leave SceneTree running. Keep their diagnostics
        # instead of reducing the failure to an unexplained 180-second timeout.
        chunks = []
        for output in (error.stdout, error.stderr):
            if output:
                chunks.append(output.decode("utf-8", errors="replace") if isinstance(output, bytes) else output)
        chunks.append(f"timed out after {timeout}s")
        return 124, "\n".join(chunks), time.time() - started


def main(argv: list) -> int:
    # Test output is Korean; a Windows console (cp1252 on CI) must not crash while printing a failure.
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    wanted = argv[1:] or ["all"]
    names = DEFAULT if wanted == ["all"] else wanted
    unknown = [n for n in names if n not in SUITES]
    if unknown:
        print("unknown suite(s):", ", ".join(unknown), "- available:", ", ".join(SUITES))
        return 2
    godot = find_godot()
    ensure_imported(godot)
    NATIVE.update(native_override())
    failures = []
    timeout = int(os.environ.get("TEST_TIMEOUT", "180"))
    jobs = max(1, int(os.environ.get("TEST_JOBS", "0")) or os.cpu_count() or 1)
    for name in names:
        print(f"== {name} ==", flush=True)
        started = time.time()
        with ThreadPoolExecutor(max_workers=1 if name in SERIAL else jobs) as pool:
            # Results print in suite order as they arrive.
            results = pool.map(lambda test: run_one(godot, test, timeout), SUITES[name])
            for test, (code, output, seconds) in zip(SUITES[name], results):
                print(f"  {'ok  ' if code == 0 else 'FAIL'} {test} ({seconds:.1f}s)", flush=True)
                if code != 0:
                    failures.append(test)
                    print("\n".join("      " + line for line in output.strip().splitlines()[-8:]))
        print(f"  {name}: {time.time() - started:.0f}s", flush=True)
    print(f"\n{sum(len(SUITES[n]) for n in names) - len(failures)} passed, {len(failures)} failed")
    for test in failures:
        print("  failed:", test)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
