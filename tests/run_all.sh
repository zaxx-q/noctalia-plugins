#!/bin/sh
# Static analysis against Noctalia's type definitions, then every behavioural suite.
#   LUAU_DIR   folder holding the `luau` and `luau-lsp` binaries (default /tmp/luau)
# See tests/README.md for where to get them.
set -e
"$(dirname "$0")/ensure-defs.sh"
cd "$(dirname "$0")/.."
LUAU_DIR="${LUAU_DIR:-/tmp/luau}"
export LUAU_DIR
settings="$(mktemp)"; echo '{}' > "$settings"; trap 'rm -f "$settings"' EXIT
echo "== static analysis"
out=$("$LUAU_DIR/luau-lsp" analyze --definitions=noctalia.d.luau --settings="$settings" \
  drift/service.luau drift/panel.luau drift/lib/*.luau 2>&1 | grep -v '^\[INFO\]' || true)
if [ -n "$out" ]; then echo "$out"; exit 1; fi
echo "clean"
cd tests
python3 bundle.py unit_test.luau service_test.luau panel_test.luau
python3 test_catalog.py 2>&1 | tail -4
python3 test_manifest.py 2>&1 | tail -4
python3 test_docs.py 2>&1 | tail -4
