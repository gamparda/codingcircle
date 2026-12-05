#!/usr/bin/env bash
# Packs the Linux export into a .deb for Debian/Ubuntu (amd64).
#
#   tools/build_deb.sh <export-dir> <version> <out.deb>
#
# <export-dir> holds what `godot --export-release "Linux"` wrote: Keepfall.x86_64 (game data embedded) and
# libbattle_native.linux.x86_64.so next to it. Installs to /opt/keepfall with a `keepfall` command, a menu entry
# and an icon. Game data updates arrive in the game like on Windows (the PC pack, CatWarDesktop.pck, kept under
# ~/.local/share); a new executable (release.json windows_version) needs a newer .deb.
set -euo pipefail

export_dir="$1"
version="$2"
out="$3"
root="$(cd "$(dirname "$0")/.." && pwd)"

[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "version must be x.y.z: $version" >&2; exit 2; }
for file in Keepfall.x86_64 libbattle_native.linux.x86_64.so; do
  [[ -f "$export_dir/$file" ]] || { echo "missing $export_dir/$file" >&2; exit 2; }
done

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT

install -d "$stage/DEBIAN" "$stage/opt/keepfall" "$stage/usr/bin" "$stage/usr/share/applications" \
  "$stage/usr/share/pixmaps" "$stage/usr/share/doc/keepfall"
install -m 0755 "$export_dir/Keepfall.x86_64" "$stage/opt/keepfall/Keepfall.x86_64"
install -m 0644 "$export_dir/libbattle_native.linux.x86_64.so" "$stage/opt/keepfall/libbattle_native.linux.x86_64.so"

# A wrapper, not a symlink: the game finds its engine library next to the real executable.
cat > "$stage/usr/bin/keepfall" <<'SH'
#!/bin/sh
exec /opt/keepfall/Keepfall.x86_64 "$@"
SH
chmod 0755 "$stage/usr/bin/keepfall"

install -m 0644 "$root/assets/app_icon.png" "$stage/usr/share/pixmaps/keepfall.png"

cat > "$stage/usr/share/applications/keepfall.desktop" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=Keepfall
Comment=1v1 auto-battle strategy
Comment[ko]=1대1 자동 전투 전략 게임
Exec=keepfall
Icon=keepfall
Terminal=false
Categories=Game;StrategyGame;
DESKTOP

cat > "$stage/usr/share/doc/keepfall/copyright" <<'TEXT'
Keepfall (Cat War) - https://github.com/gamparda/codingcircle
Third-party asset credits: ASSET_SOURCES.md in the source repository.
TEXT

size_kb="$(du -sk --exclude=DEBIAN "$stage" | cut -f1)"
cat > "$stage/DEBIAN/control" <<CONTROL
Package: keepfall
Version: $version
Section: games
Priority: optional
Architecture: amd64
Maintainer: Coding Circle <97998420+gamparda@users.noreply.github.com>
Installed-Size: $size_kb
Depends: libc6 (>= 2.28), libgl1 | libvulkan1
Recommends: libx11-6, libxcursor1, libxinerama1, libxrandr2, libxi6, libwayland-client0, libxkbcommon0, libpulse0 | libasound2t64 | libasound2
Homepage: https://github.com/gamparda/codingcircle
Description: Keepfall - 1v1 auto-battle and battlefield strategy
 Build a deck of units and tactics, then fight online, against the AI
 campaign, or in endless defence. Game data updates itself at start-up.
CONTROL

mkdir -p "$(dirname "$out")"
dpkg-deb --root-owner-group --build "$stage" "$out"
dpkg-deb --info "$out"
dpkg-deb --contents "$out"
