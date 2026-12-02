# Drift

Wallpapers from Wallhaven that drift in on a timer, with browser-style history, favorites and a lightweight thumbnail browser. Everything runs inside the shell: no external binary, no daemon, and nothing polling in the background.

## Plugin

| | |
| --- | --- |
| Plugin id | `zaxx-q/drift` |
| Service entry | `service` (does all the work, answers keybind commands, runs the timer) |
| Panel entry | `browser` (Favorites and History as a thumbnail grid) |

The service must be enabled for anything to work. The panel only draws and sends commands to the service.

## Usage

### Install

Add the repository as a plugin source, then enable the plugin:

```sh
noctalia msg plugins source add zaxx-q git https://github.com/zaxx-q/noctalia-plugins
noctalia msg plugins enable zaxx-q/drift
```

Noctalia refreshes git sources on its own (at startup and every 6 hours) when plugin auto-update covers all sources, not just the official ones. To pull an update right away:

```sh
noctalia msg plugins update zaxx-q
```

To hack on it, clone the repository and add the checkout as a path source instead. `.luau` edits then reload by themselves:

```sh
noctalia msg plugins source add dev path ~/path/to/noctalia-plugins
```

### Automatic rotation

On by default, with timing that mirrors a systemd timer of `OnBootSec=2min`, `OnUnitActiveSec=1h` and `RandomizedDelaySec=2min`:

- The first change comes 2 minutes after Noctalia starts.
- After that, a change every 60 minutes since the wallpaper last changed. A wallpaper you pick yourself restarts the countdown.
- Each change waits up to 2 extra minutes, picked at random.
- Automatic changes are silent. If one fails (offline at boot, for example) it is retried after 5 minutes, up to three attempts, and only then do you get a single error notification.

All of it is under Settings, Auto rotate. Turn it off to schedule rotations yourself.

**Nothing polls.** The host has no one-shot timer, only a repeating `update()` tick. Instead of a fixed tick, the service sets that interval to the time remaining until the next change, so with the defaults it wakes about once per rotation. With auto rotate off it wakes every two hours at most, to do nothing. A request the host never answers is cleared the next time you give a command rather than by a watchdog timer.

**Built-in timer or systemd?**

| | Built-in timer (default) | systemd timer |
| --- | --- | --- |
| Setup | none | two unit files, kept outside the plugin |
| Idle cost | one wake-up per rotation | none in the plugin; systemd starts `noctalia msg` once per rotation |
| Manual changes | restart the countdown | ignored; the schedule runs regardless |
| Offline at boot | retries after 5 minutes | waits for the next interval |
| Needs systemd | no | yes |

Both are cheap, so choose on convenience. If you prefer systemd, turn Auto rotate off and use the units in `contrib/systemd` of the repository, which call `rotate silent`.

### Commands

Every command is sent to the service:

```sh
noctalia msg plugin zaxx-q/drift:service all <command> [argument]
```

| Command | What it does |
| --- | --- |
| `rotate` | Next wallpaper. After stepping back it first walks forward through history, otherwise it fetches a new one, cycling through the rotate modes. |
| `rotate silent` | The same without notifications, for timers and scripts. |
| `previous` / `next` | Move back and forward through history. |
| `random [term]` | A random wallpaper, optionally for a search term. |
| `hot` | A wallpaper from the hot list. |
| `top [range]` | A wallpaper from the top list. Range is one of `1d 3d 1w 1M 3M 6M 1y`. |
| `collection [name]` | A wallpaper from one of your collections (needs an API key and username). |
| `id <id or URL>` | Apply a specific wallpaper, for example `94x38z` or `https://wallhaven.cc/w/94x38z`. |
| `favorite [id]` | Save the active wallpaper (or the given id) to favorites. |
| `favorite-toggle [id]` | Save it, or remove it if it is already a favorite. |
| `unfavorite [id]` | Remove it from favorites. |
| `open [id]` | Open the wallpaper's Wallhaven page in your browser. |
| `blacklist [id]` | Never pick this wallpaper again. Without an id it blacklists the active one and rotates away. |
| `unblacklist <id>` | Take an id off the blacklist. |
| `prune` | Trim the download cache to the configured size now. |

Open the browser panel with:

```sh
noctalia msg panel-toggle zaxx-q/drift:browser
```

### niri keybinds

```kdl
Mod+BackSlash             hotkey-overlay-title="Next wallpaper (rotate mode)" repeat=false cooldown-ms=300 { spawn "noctalia" "msg" "plugin" "zaxx-q/drift:service" "all" "rotate"; }
Mod+Shift+BackSlash       hotkey-overlay-title="Restore previous wallpaper" repeat=false cooldown-ms=200 { spawn "noctalia" "msg" "plugin" "zaxx-q/drift:service" "all" "previous"; }
Mod+Ctrl+BackSlash        hotkey-overlay-title="Save current wallpaper as favorite" repeat=false { spawn "noctalia" "msg" "plugin" "zaxx-q/drift:service" "all" "favorite"; }
Mod+Ctrl+Shift+BackSlash  hotkey-overlay-title="Browse favorite wallpapers" repeat=false { spawn "noctalia" "msg" "panel-toggle" "zaxx-q/drift:browser"; }
Mod+Alt+BackSlash         hotkey-overlay-title="Hot wallpaper" repeat=false cooldown-ms=500 { spawn "noctalia" "msg" "plugin" "zaxx-q/drift:service" "all" "hot"; }
Mod+Alt+Shift+BackSlash   hotkey-overlay-title="Top wallpaper" repeat=false cooldown-ms=500 { spawn "noctalia" "msg" "plugin" "zaxx-q/drift:service" "all" "top"; }
Mod+Ctrl+Alt+BackSlash    hotkey-overlay-title="Open current wallpaper on Wallhaven" repeat=false { spawn "noctalia" "msg" "plugin" "zaxx-q/drift:service" "all" "open"; }
```

### The browser

Two tabs: **Favorites** and **History** (newest first, the active one is marked). Click a tile to apply it. Each tile has small buttons: open on Wallhaven, favorite or unfavorite (History), blacklist (History), delete (Favorites, asks to confirm).

| Key | Action |
| --- | --- |
| Arrow keys | Move the cursor, across rows and pages |
| Enter | Apply the selected wallpaper and close |
| Delete | Remove the selected favorite (press twice to confirm) |
| Typing | Filter by id or label |

Arrow keys are used for navigation, so they do not move the caret in the filter box.

## Settings

Everything is configured in the plugin settings. The ones worth knowing:

| Setting | Notes |
| --- | --- |
| Auto rotate | On by default: every 60 minutes, first change 2 minutes after start, up to 2 minutes of random delay. |
| API key, username | Optional. Needed for NSFW results and for collections. The key is sent as a header, never in the URL. |
| Categories, purity | Purity NSFW is ignored without an API key. |
| Minimum resolution, aspect ratios | For example `2560x1440` and `16x9,21x9`. |
| Search terms | Random mode picks one each time. Empty uses a built-in list. |
| Rotate modes | Cycled in order: `random`, `top`, `hot`, `collection`. Repeat a mode to weight it. |
| Pages to draw from | Top, hot and collections pick a random page among the first N. |
| Apply to | All outputs or only the focused one. |
| Cache and history sizes | Newest N downloads are kept. 0 keeps everything. |
| Notifications | All, errors only, or off. |

## Thumbnails

Wallpapers are often huge, so the browser never decodes them. Every preview is a small JPEG of about 300x200 in a separate thumbnail folder, produced in this order:

1. Wallhaven's own thumbnail is downloaded (a few kilobytes). Nothing is decoded locally.
2. If that fails, one is generated locally with `vipsthumbnail` (libvips) or ImageMagick. Both shrink while decoding instead of loading the full image.

Thumbnails are fetched only for the page you are looking at, a few at a time, and kept between sessions. A tile without a thumbnail yet shows a placeholder. Orphaned thumbnails are removed on startup.

## Files

Favorites are plain image files named `wallhaven-<id>.<ext>` with no index or metadata, so you can add, move or delete them with any file manager. A file named that way is picked up automatically. A wallpaper set from somewhere else is understood too when its file follows the same naming, so favorite, open and blacklist work on it.

| What | Where |
| --- | --- |
| History, blacklist, rotation position | Noctalia plugin data folder, normally `~/.local/state/noctalia/plugins/data/zaxx-q/drift` |
| Favorites | `~/.local/share/drift/favorites` (setting) |
| Downloaded wallpapers and thumbnails | `~/.cache/drift` (setting) |

## Requirements

- Noctalia with plugin API 43 or newer.
- `xdg-open` (from xdg-utils) for the open command.
- Optional: `vipsthumbnail` (libvips) or ImageMagick, only for the thumbnail fallback.

## Development

The repository root has a `tests/` folder with a fake Noctalia host and the test suites. They run against the real plugin code with the Luau CLI and `luau-lsp`:

```sh
tests/run_all.sh      # static analysis, then every suite
tests/mutate.sh       # breaks the plugin on purpose; every mutation must be caught
```
