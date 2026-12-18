# Plugin tests

The Luau suites run each plugin’s real code against a fake host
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

Install Pillow 9.1+ for the Hand Mirror Python tests. They use a local Unix socket and synthetic frames without opening a camera. CI installs Pillow.

## Run

    LUAU_DIR=~/luau tests/run_all.sh     # static analysis, then every suite
    LUAU_DIR=~/luau tests/mutate.sh      # breaks the plugin on purpose; every mutation must be caught

## What is covered

- `breathing_test.luau` checks phase timing, complete cycles, IPC, cues and panel/bar controls.
- `mirror_test.luau` checks camera selection, countdown, review, failures and cleanup.
- `test_mirror.py` checks the Python helper’s shared memory, snapshot and disconnect behavior.

### Drift

- `unit_test.luau`: ids and paths, config validation, URL building, history model, favorites, the
  thumbnail queue (cap, de-duplication, back-off, stuck-transfer reclaim).
- `service_test.luau`: rotation modes, browser-style history, favorites, blacklist, adopting a
  wallpaper set elsewhere, cache pruning, every error path, caching, collections, the panel command
  bus, and automatic rotation: schedule, jitter, silent mode, retries, restarts of the countdown,
  and that nothing polls (simulated hours counted in wake-ups).
- `panel_test.luau`: only thumbnails ever reach `ui.image`, lazy loading by page, both local
  fallbacks, keyboard navigation, search, confirm-to-delete, the History tab, live updates.
- `test_catalog.py`: the catalog generator, including git timestamps and drift detection.
- `test_manifest.py`: declared and handled key chords agree, and use spellings the host accepts.
- `test_docs.py`: the README and the niri keybinds describe the commands the service really has.

`ui.*` calls in the fake host are checked against the prop names in `noctalia.d.luau`, because the
real host silently ignores a misspelled prop. `mutate.sh` then proves the suites would notice if each
behaviour above were broken.

### Keep the fake host honest

A fake host can only be as right as its author's reading of the real one. The first version passed
`onKey` the string `"true"`, copied from a typedef comment about a different kind of handler; the
real host passes a boolean, so the keyboard was dead while every test passed. The fake now follows
the host's source, and the places where that matters are marked in `mock.luau`:

- hooks are called with the real argument types (`onKey(chord, pressed, repeated)`, `onIpc(event, payload)`
  with `""` for no payload);
- a service's update timer starts at 1000 ms and restarts only when the interval value changes;
- `test_manifest.py` checks that the chords declared in `plugin.toml` are exactly the ones `onKey` handles;
- `host-checks/run.sh` compiles Noctalia's own chord parser and runs the declared chords through it
  (needs a Noctalia source checkout). Run it whenever `capture_keys` changes. Pass `breathing/plugin.toml` for Breathing. The default is Drift.

## Not covered

Anything only the real host can show: actual layout and rendering, real network behaviour, how
Noctalia schedules callbacks (the fake models both a restarting and a phase-keeping timer, because
that is not documented), and whether the host accepts the manifest. Treat a first run in the shell
as the final test.
