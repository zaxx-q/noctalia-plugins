# noctalia-plugins

Personal plugin source for [Noctalia](https://noctalia.dev) v5, by zaxx-q. Add the repository once, then enable any plugin it ships.

## Plugins

| Plugin | Id | What it does |
| --- | --- | --- |
| [Breathing](breathing/README.md) | `zaxx-q/breathing` | Six guided breathing rhythms, a visual timer and optional chimes. |
| [Drift](drift/README.md) | `zaxx-q/drift` | Wallhaven wallpapers on a timer, with browser-style history, favorites and a lightweight thumbnail browser. |
| [Hand Mirror](hand_mirror/README.md) | `zaxx-q/hand_mirror` | Live camera check with digital zoom and timed PNG snapshots. |

## Install

```sh
noctalia msg plugins source add zaxx-q git https://github.com/zaxx-q/noctalia-plugins
# Enable the plugins you want
noctalia msg plugins enable zaxx-q/breathing
noctalia msg plugins enable zaxx-q/drift
noctalia msg plugins enable zaxx-q/hand_mirror
```

Hand Mirror needs Python 3 with Pillow and FFmpeg. Install wl-clipboard for Copy. See the [camera setup](hand_mirror/README.md).

Noctalia refreshes git sources at startup and every 6 hours when plugin auto-update covers all sources, not just the official ones (Settings, Plugins). To pull a change immediately:

```sh
noctalia msg plugins update zaxx-q
```

Keybinds for niri are in [`contrib/niri-drift-binds.kdl`](contrib/niri-drift-binds.kdl). To schedule rotations with systemd instead of the built-in timer, see [`contrib/systemd`](contrib/systemd/README.md).

## Develop

Add a checkout as a path source so `.luau` edits reload on their own:

```sh
git clone https://github.com/zaxx-q/noctalia-plugins
noctalia msg plugins source add dev path ~/path/to/noctalia-plugins
```

The tests need two release binaries (`luau` and `luau-lsp`) and Python 3.11+. See [`tests/README.md`](tests/README.md).

```sh
LUAU_DIR=~/luau tests/run_all.sh     # static analysis and every suite
LUAU_DIR=~/luau tests/mutate.sh      # breaks the plugin on purpose; every mutation must be caught
```

## Layout

```
catalog.toml          index Noctalia reads to list this source (generated)
breathing/            guided timer, panel, bar widget and sounds
hand_mirror/          camera panel, bar widget and Python helper
drift/                wallpaper plugin
  plugin.toml         manifest: entries and settings
  service.luau        commands, history, favorites, timer
  panel.luau          the thumbnail browser
  lib/                modules shared by both
  translations/
tests/                fake Noctalia host and the test suites
scripts/              update-catalog.py
contrib/              niri keybinds and optional systemd units
```

### Releasing a change

1. Edit the plugin and bump `version` in its `plugin.toml`. Lower `plugin_api` is better: raising it drops every Noctalia below that level.
2. Run `scripts/update-catalog.py` so `catalog.toml` mirrors the manifest, and commit both.
3. Push. Noctalia picks it up on the next refresh, or immediately with `noctalia msg plugins update zaxx-q`.

CI runs the tests and checks that `catalog.toml` is in sync.

## License

MIT, see [LICENSE](LICENSE).
