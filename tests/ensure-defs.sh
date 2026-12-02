#!/bin/sh
# Fetches Noctalia's plugin API type definitions (noctalia.d.luau) next to the repo root if
# they are missing. They are not vendored: the file belongs to the Noctalia project and
# should match the version you test against. Override the source with NOCTALIA_DEFS_URL.
root="$(cd "$(dirname "$0")/.." && pwd)"
if [ ! -f "$root/noctalia.d.luau" ]; then
  url="${NOCTALIA_DEFS_URL:-https://raw.githubusercontent.com/noctalia-dev/official-plugins/main/noctalia.d.luau}"
  echo "fetching noctalia.d.luau from $url" >&2
  curl -fsSL -o "$root/noctalia.d.luau" "$url" || { echo "could not fetch noctalia.d.luau" >&2; rm -f "$root/noctalia.d.luau"; exit 1; }
fi
