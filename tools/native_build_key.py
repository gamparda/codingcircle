#!/usr/bin/env python3
"""Skip compiling the native battle engine when the published one was built from the same inputs.

    python tools/native_build_key.py                          # print the build key
    python tools/native_build_key.py reuse <target> <dest>    # fetch the published library if its key matches

The build key covers everything that goes into the library: the engine source (native/src), its CMake file and godot-cpp build profile, the
rules-hash script compiled into it, the godot-cpp branch (GODOT_CPP_BRANCH) and this file. The publish job writes
it into update.json as native_build_key. A cold CI cache otherwise means compiling all of godot-cpp, several
minutes per platform, for a library that comes out the same.

`reuse` downloads the library named in update.json for <target> (e.g. windows.x86_64) into <dest>, checks its
SHA-256 against the manifest and, when it can, writes reused=true to $GITHUB_OUTPUT. Any mismatch or network error
is not a failure: it prints why and leaves the build to compile as before.
"""
import hashlib
import json
import os
import pathlib
import sys
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parents[1]
MANIFEST_URL = "https://gamparda.github.io/codingcircle/update.json"
INPUTS = [*sorted((ROOT / "native" / "src").glob("*")), ROOT / "native" / "CMakeLists.txt",
          ROOT / "native" / "build_profile.json", ROOT / "tools" / "update_rules_hash.py", pathlib.Path(__file__).resolve()]


def build_key() -> str:
    digest = hashlib.sha256()
    digest.update(os.environ.get("GODOT_CPP_BRANCH", "").encode("utf-8") + b"\n")
    for path in INPUTS:
        digest.update(path.relative_to(ROOT).as_posix().encode("utf-8") + b"\n")
        # Line endings do not count, as in the rules hash: a Windows checkout gives the same key.
        digest.update(path.read_bytes().replace(b"\r\n", b"\n"))
    return digest.hexdigest()


def reuse(target: str, dest: pathlib.Path) -> bool:
    key = build_key()
    try:
        with urllib.request.urlopen(MANIFEST_URL, timeout=30) as response:
            manifest = json.loads(response.read().decode("utf-8"))
    except Exception as error:  # noqa: BLE001 - any failure means "build it"
        print(f"no published manifest ({error}); building")
        return False
    if manifest.get("native_build_key") != key:
        print(f"published engine was built from other inputs ({manifest.get('native_build_key', 'no key')}); building")
        return False
    field = "native_" + target.replace(".", "_")
    url, expected = manifest.get(field + "_url", ""), manifest.get(field + "_sha256", "")
    if not url or not expected:
        print(f"update.json has no {field}_url/_sha256; building")
        return False
    try:
        with urllib.request.urlopen(url, timeout=120) as response:
            data = response.read()
    except Exception as error:  # noqa: BLE001
        print(f"download of {url} failed ({error}); building")
        return False
    if hashlib.sha256(data).hexdigest() != expected:
        print(f"{url} does not match its SHA-256 in update.json; building")
        return False
    dest.mkdir(parents=True, exist_ok=True)
    (dest / url.rsplit("/", 1)[-1]).write_bytes(data)
    print(f"reused the published {target} engine (build key {key[:12]})")
    return True


def main() -> int:
    if len(sys.argv) >= 2 and sys.argv[1] == "reuse":
        if len(sys.argv) != 4:
            print(__doc__)
            return 2
        reused = reuse(sys.argv[2], pathlib.Path(sys.argv[3]))
        output = os.environ.get("GITHUB_OUTPUT")
        if output:
            with open(output, "a", encoding="utf-8") as handle:
                handle.write(f"reused={'true' if reused else 'false'}\n")
        return 0
    print(build_key())
    return 0


if __name__ == "__main__":
    sys.exit(main())
