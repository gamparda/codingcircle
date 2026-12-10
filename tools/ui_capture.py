#!/usr/bin/env python3
"""Visual regression captures for the UI.

    python tools/ui_capture.py captures/after                         # desk + phone PNGs of ~60 screens
    python tools/ui_capture.py captures/after --compare captures/before  # also before|after sheets
    python tools/ui_capture.py captures/after --only replays --desk      # just the screens you changed

Runs tools/ui_audit_screens.gd and tools/ui_audit_dialogs.gd in a real window (not headless): once as a
desktop at 1920x1080, once as a phone with the touch layout forced at 1920x886 (19.5:9, the shape of most
phones, which the "expand" stretch mode turns into a wider screen than the desktop's 16:9). The audits put throwaway progress in memory and play
a short battle, which writes replays and settings into the game's user data folder: this script copies that
folder first and puts it back afterwards, so the installed game, source runs and tests see no change.

On Windows the window opens on a separate desktop that is never shown (tools/hidden_desktop.py), so captures
neither cover the screen nor take focus or the mouse from whoever is using the machine. --visible shows it.

With --compare, every capture that exists in both folders becomes one image, before on the left and after on
the right, in <out>/compare/. Needs Pillow (tools/requirements.txt).

Godot comes from $GODOT, then $GODOT_CONSOLE, then the same search tools/run_suite.py uses.
"""
import argparse
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
AUDITS = ["res://tools/ui_audit_screens.gd", "res://tools/ui_audit_dialogs.gd"]


def find_godot() -> str:
    for name in ("GODOT", "GODOT_CONSOLE"):
        if os.environ.get(name):
            return os.environ[name]
    sys.path.insert(0, str(ROOT / "tools"))
    from run_suite import find_godot as suite_godot
    return suite_godot()


def user_data_dir() -> pathlib.Path:
    text = (ROOT / "project.godot").read_text(encoding="utf-8")
    name = re.search(r'^config/name="(.*)"', text, re.M).group(1)
    # Godot replaces characters a folder name cannot hold.
    folder = re.sub(r'[\\/:*?"<>|]', "-", name)
    if sys.platform == "win32":
        base = pathlib.Path(os.environ["APPDATA"]) / "Godot" / "app_userdata"
    elif sys.platform == "darwin":
        base = pathlib.Path.home() / "Library" / "Application Support" / "Godot" / "app_userdata"
    else:
        base = pathlib.Path(os.environ.get("XDG_DATA_HOME", pathlib.Path.home() / ".local" / "share")) / "godot" / "app_userdata"
    return base / folder


def shot_names(audit: str) -> list:
    text = (ROOT / audit.replace("res://", "")).read_text(encoding="utf-8")
    return re.findall(r'shot\("([^"]+)"', text)


def capture(godot: str, out: pathlib.Path, only: list, desk_only: bool, visible: bool = False) -> bool:
    ok = True
    audits = [audit for audit in AUDITS if not only or any(part in name for name in shot_names(audit) for part in only)]
    if not audits:
        print("no screen matches --only " + ",".join(only))
        return False
    launcher = [] if visible or sys.platform != "win32" else [sys.executable, "-I", str(ROOT / "tools" / "hidden_desktop.py")]
    desk, phone = ("desk", "1920x1080", []), ("phone", "1920x886", ["--touch"])
    variants = (desk,) if desk_only else (desk, phone)
    for variant, resolution, extra in variants:
        target = out / variant
        target.mkdir(parents=True, exist_ok=True)
        for audit in audits:
            run = subprocess.run([*launcher, godot, "--path", str(ROOT), "--resolution", resolution, "--script", audit, "--",
                                  "--out=" + target.as_posix(), "--window=" + resolution, *extra, *(["--only=" + ",".join(only)] if only else [])], capture_output=True, text=True, encoding="utf-8", errors="replace")
            log = run.stdout + run.stderr
            done = "CAPTURES_DONE" in log
            for line in log.splitlines():
                if "SCRIPT ERROR" in line or line.startswith("MISSING"):
                    print("  " + line)
            print("%-6s %-40s %s" % (variant, audit.rsplit("/", 1)[-1], "ok" if done else "FAILED"))
            ok = ok and done
    return ok


def compare(before: pathlib.Path, after: pathlib.Path) -> int:
    from PIL import Image, ImageDraw
    sheets = after / "compare"
    sheets.mkdir(exist_ok=True)
    count = 0
    for variant in ("desk", "phone"):
        for shot in sorted((after / variant).glob("*.png")):
            old = before / variant / shot.name
            if not old.exists():
                continue
            left, right = Image.open(old).convert("RGB"), Image.open(shot).convert("RGB")
            width, height = 960, 540
            sheet = Image.new("RGB", (width * 2 + 8, height + 28), (24, 18, 14))
            sheet.paste(left.resize((width, height)), (0, 28))
            sheet.paste(right.resize((width, height)), (width + 8, 28))
            draw = ImageDraw.Draw(sheet)
            draw.text((8, 8), "before · " + shot.stem, fill=(200, 180, 150))
            draw.text((width + 16, 8), "after · " + shot.stem, fill=(243, 197, 106))
            sheet.save(sheets / ("%s_%s.png" % (variant, shot.stem)))
            count += 1
    return count


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("out", type=pathlib.Path, help="folder for the captures (desk/ and phone/ inside)")
    parser.add_argument("--compare", type=pathlib.Path, help="an earlier capture folder to put side by side")
    parser.add_argument("--only", default="", help="comma-separated parts of screen names, e.g. replays,deck (see shot names in tools/ui_audit_*.gd)")
    parser.add_argument("--desk", action="store_true", help="skip the phone (touch) pass")
    parser.add_argument("--visible", action="store_true", help="on Windows, show the window instead of using a hidden desktop")
    args = parser.parse_args()
    godot = find_godot()
    data = user_data_dir()
    # The copy is kept outside the system temp folder and removed only once the user data is back in place:
    # another Godot process (a test or tool still running) can hold a file such as logs/godot.log open, so
    # the folder may not delete cleanly, and losing the copy then would lose the player's progress.
    backup = data.parent / (data.name + " (ui_capture backup)")
    if backup.exists():
        print("an earlier backup was never restored; put it back first: " + str(backup))
        return 1
    if data.exists():
        shutil.copytree(data, backup)
    try:
        ok = capture(godot, args.out.resolve(), [part for part in args.only.split(",") if part], args.desk, args.visible)
    finally:
        if backup.exists():
            shutil.rmtree(data, ignore_errors=True)
            shutil.copytree(backup, data, dirs_exist_ok=True)
            shutil.rmtree(backup)
        print("user data restored: " + str(data))
    if args.compare:
        print("%d comparison sheets in %s" % (compare(args.compare.resolve(), args.out.resolve()), args.out / "compare"))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
