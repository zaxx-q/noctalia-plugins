#!/bin/sh
# Checks the panel's capture_keys against Noctalia's real chord parser and matcher.
#
#   NOCTALIA_SRC=~/src/noctalia tests/host-checks/run.sh
#
# Needs a checkout of https://github.com/noctalia-dev/noctalia, g++ 13+ and libxkbcommon-dev.
# Use it whenever capture_keys changes: it shows which spellings the host accepts and which
# declared chord receives each key press (Shift+Tab, for one, is delivered as ISO_Left_Tab).
set -e
: "${NOCTALIA_SRC:?set NOCTALIA_SRC to a Noctalia source checkout}"
here="$(cd "$(dirname "$0")" && pwd)"
plugin="${1:-$here/../../drift/plugin.toml}"
chords=$(python3 - "$plugin" <<'PY'
import sys, tomllib
with open(sys.argv[1], "rb") as f:
    for panel in tomllib.load(f).get("panel", []):
        print("\n".join(panel.get("capture_keys", [])))
PY
)
out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT
( cd "$NOCTALIA_SRC/lib" && g++ -std=c++23 -I. "$here/chordtest.cpp" core/input/key_chord.cpp core/ui_strings.cpp \
    -o "$out/chordtest" -lxkbcommon )
# shellcheck disable=SC2086
"$out/chordtest" $chords
