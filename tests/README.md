# Drift tests

The plugin cannot be run outside Noctalia, so these tests run its real code against a fake host
(`mock.luau`): a virtual filesystem, scripted Wallhaven responses, queued async callbacks, a state
bus, UI-tree capture and a model of the host's `update()` timer. `bundle.py` assembles plugin + fake
host + one suite into a single Luau chunk, because the plain Luau CLI cannot resolve
`require("./x.luau")` or give each entry its own runtime the way Noctalia does.

## Setup

Download two release binaries into one folder and point `LUAU_DIR` at it:

- `luau` from https://github.com/luau-lang/luau/releases (the `luau-ubuntu.zip` asset, tested with 0.748)
- `luau-lsp` from https://github.com/JohnnyMorganz/luau-lsp/releases (`luau-lsp-linux-x86_64.zip`, tested with 1.70.1)

Python 3.11+ is needed for the bundler and the catalog tests. `noctalia.d.luau`, Noctalia's API
type definitions, is fetched into the repository root on first run by `ensure-defs.sh` (it is not
vendored; set `NOCTALIA_DEFS_URL` to use another copy).

## Run

    LUAU_DIR=~/luau tests/run_all.sh     # static analysis, then every suite
    LUAU_DIR=~/luau tests/mutate.sh      # breaks the plugin on purpose; every mutation must be caught

## What is covered

- `unit_test.luau`: ids and paths, config validation, URL building, history model, favorites, the
  thumbnail queue (cap, de-duplication, back-off, stuck-transfer reclaim).
- `service_test.luau`: rotation modes, browser-style history, favorites, blacklist, adopting a
  wallpaper set elsewhere, cache pruning, every error path, caching, collections, the panel command
  bus, and automatic rotation: schedule, jitter, silent mode, retries, restarts of the countdown,
  and that nothing polls (simulated hours counted in wake-ups).
- `panel_test.luau`: only thumbnails ever reach `ui.image`, lazy loading by page, both local
  fallbacks, keyboard navigation, search, confirm-to-delete, the History tab, live updates.
- `test_catalog.py`: the catalog generator, including git timestamps and drift detection.

`ui.*` calls in the fake host are checked against the prop names in `noctalia.d.luau`, because the
real host silently ignores a misspelled prop. `mutate.sh` then proves the suites would notice if each
behaviour above were broken.

## Not covered

Anything only the real host can show: actual layout and rendering, real network behaviour, how
Noctalia schedules callbacks (the fake models both a restarting and a phase-keeping timer, because
that is not documented), and whether the host accepts the manifest. Treat a first run in the shell
as the final test.
