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

Every command goes to the service:

```sh
noctalia msg plugin zaxx-q/drift:service all <command> [argument]
```

| Command | Argument | What it does |
| --- | --- | --- |
| `rotate` | `silent` (optional) | Next wallpaper. After stepping back it first walks forward through history, otherwise it fetches a new one, cycling through the rotate modes. `silent` skips notifications, for timers and scripts. |
| `previous`, `prev` | | Go back one step in history. |
| `next` | | Go forward one step in history. Does not fetch anything new. |
| `random` | search term (optional) | A random wallpaper, for the term if given, otherwise one from your search terms. |
| `hot` | | A wallpaper from the hot list. |
| `top` | range (optional) | A wallpaper from the top list. Range is one of `1d 3d 1w 1M 3M 6M 1y`, default from the settings. |
| `collection` | name (optional) | A wallpaper from one of your collections: the one named, or one of the collections to rotate. Needs an API key and username. |
| `id` | id or Wallhaven URL | Apply a specific wallpaper, for example `94x38z` or `https://wallhaven.cc/w/94x38z`. |
| `favorite` | id or URL (optional) | Save the active wallpaper (or the given one) to favorites. Does nothing if it is already saved. |
| `favorite-toggle` | id or URL (optional) | Save it, or remove it if it is already a favorite. Removing deletes the file. |
| `unfavorite` | id or URL (optional) | Remove it from favorites. |
| `open` | id or URL (optional) | Open the wallpaper's Wallhaven page in your web browser. |
| `blacklist` | id or URL (optional) | Never pick this wallpaper again. With no argument it blacklists the active one and rotates away from it. |
| `unblacklist` | id or URL (optional) | Lift a ban. With no argument it undoes the most recent one, so every press takes back one more. |
| `prune` | | Trim the download cache to the configured size now. |
| `apply-history` | index | Restore a history entry by position, oldest first. The browser uses this. |
| `apply-favorite` | id | Apply a favorite by id. The browser uses this. |

The browser is a panel, so the shell's own panel commands handle it:

```sh
noctalia msg panel-toggle zaxx-q/drift:browser     # open or close
noctalia msg panel-open zaxx-q/drift:browser       # open only
noctalia msg panel-close zaxx-q/drift:browser      # close only
```

The panel and the service also talk through two in-shell state keys, `drift.cmd` and `drift.status`. They are an internal detail, not an interface.

### Keybinds

The binds in `contrib/niri-drift-binds.kdl` (in the repository) put everything on one key as a grid. Shift always means the opposite:

| | plain | with Shift |
| --- | --- | --- |
| `Mod` | next wallpaper | previous wallpaper |
| `Mod+Ctrl` | favorite | never show again, and move on |
| `Mod+Alt` | browse favorites and history | open on Wallhaven |

Two choices behind it. The favorite key saves and never removes, so a stray press cannot delete a file (removing is in the browser, which asks first). The ban sits on the hardest chord on purpose, and it is easy to take back with `unblacklist`. `hot`, `top`, `random`, `collection` and `id` are used rarely enough that typing them beats a bind; the rotate modes already cycle through the lists.

### The browser

Two tabs: **Favorites** and **History** (newest first, the active one is marked). Click a tile to apply it. Each tile has small buttons: open on Wallhaven, favorite or unfavorite (History), blacklist (History), delete (Favorites, asks to confirm).

| Key | Action |
| --- | --- |
| Arrow keys | Move the cursor. Up and Down jump a row, and moving past the edge of a page turns it. |
| Tab, Shift+Tab | Next or previous wallpaper, wrapping around at the ends |
| Page Up, Page Down | Previous or next page |
| Home, End | First or last wallpaper |
| Ctrl+Tab | Switch between Favorites and History |
| Enter | Apply the selected wallpaper and close |
| Delete | Remove the selected favorite (press twice to confirm) |
| Typing | Filter by id or label |

The panel claims these keys, so they do not edit text in the filter box (typing and Backspace still do). On the plugin API levels this plugin supports, holding a key does not repeat, so use Page Up and Page Down or Home and End to cover a long list.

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
