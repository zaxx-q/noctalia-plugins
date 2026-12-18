#!/bin/sh
# Static analysis against Noctalia's type definitions, then every behavioural suite.
#   LUAU_DIR   folder holding the `luau` and `luau-lsp` binaries (default /tmp/luau)
# See tests/README.md for where to get them.
set -e
"$(dirname "$0")/ensure-defs.sh"
cd "$(dirname "$0")/.."
LUAU_DIR="${LUAU_DIR:-/tmp/luau}"
export LUAU_DIR
settings="$(mktemp)"
trap 'rm -f "$settings"' EXIT
printf '{}\n' > "$settings"
echo "== static analysis"
if ! out=$("$LUAU_DIR/luau-lsp" analyze --definitions=noctalia.d.luau --settings="$settings" \
  drift/service.luau drift/panel.luau drift/lib/*.luau \
  breathing/*.luau breathing/lib/*.luau hand_mirror/*.luau 2>&1); then
  printf '%s\n' "$out" >&2
  exit 1
fi
diagnostics=$(printf '%s\n' "$out" | sed '/^\[INFO\]/d')
if [ -n "$diagnostics" ]; then
  printf '%s\n' "$diagnostics" >&2
  exit 1
fi
echo "clean"
cd tests
python3 bundle.py unit_test.luau service_test.luau panel_test.luau
PLUGIN_DIR=../breathing python3 bundle.py breathing_test.luau
PLUGIN_DIR=../hand_mirror python3 bundle.py mirror_test.luau
python3 -m unittest discover -v
