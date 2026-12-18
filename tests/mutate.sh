#!/bin/sh
# Mutation check: each mutation breaks one guarantee; the named suite must report a failure.
set -e
cd "$(dirname "$0")"
./ensure-defs.sh
src="$PWD/../drift"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir "$work/tests" "$work/contrib"
cp bundle.py mock.luau test_docs.py "$work/tests/"
cp ../noctalia.d.luau "$work/"

echo "== unmodified mutation baseline"
if ! (
  export PLUGIN_DIR="$src"
  python3 "$work/tests/bundle.py" unit_test.luau service_test.luau panel_test.luau &&
    python3 -m unittest -q test_manifest test_docs
) > "$work/result" 2>&1; then
  cat "$work/result" >&2
  echo "The unmodified mutation baseline must pass." >&2
  exit 1
fi

fail=0
reset_plugin() {
  rm -rf "$work/drift"
  cp -R "$src" "$work/drift"
}

check_mutation() {
  name="$1"
  file="$2"
  shift 2
  if cmp -s "../$file" "$work/$file"; then
    echo "  mutation did not change the file: $name" >&2
    fail=1
  elif PLUGIN_DIR="$work/drift" "$@" > "$work/result" 2>&1; then
    echo "  SURVIVED: $name"
    fail=1
  elif grep -Eq '^([0-9]+ passed, [1-9][0-9]* failed|FAILED \(failures=[1-9][0-9]*\))$' "$work/result"; then
    echo "  caught: $name"
  else
    echo "  no test result for mutation: $name" >&2
    cat "$work/result" >&2
    fail=1
  fi
}

runp() { # name suite file perl-expression
  reset_plugin
  perl -0pi -e "$4" "$work/drift/$3"
  check_mutation "$1" "drift/$3" python3 "$work/tests/bundle.py" "$2"
}

runpy() { # name file sed-expression, for the Python manifest checks
  reset_plugin
  sed -i "$3" "$work/drift/$2"
  check_mutation "$1" "drift/$2" python3 test_manifest.py
}

rund() { # name file-from-repo-root sed-expression, for the docs checks
  reset_plugin
  cp ../contrib/niri-drift-binds.kdl "$work/contrib/"
  sed -i "$3" "$work/$2"
  check_mutation "$1" "$2" python3 "$work/tests/test_docs.py"
}

run() { # name suite file sed-expression
  reset_plugin
  sed -i "$4" "$work/drift/$3"
  check_mutation "$1" "drift/$3" python3 "$work/tests/bundle.py" "$2"
}
run "panel draws the full-size file instead of the thumbnail" panel_test.luau panel.luau 's|path = Thumbs.path(dirs.thumbs, item.id),|path = item.source,|'
runp "opening the panel eagerly fetches thumbnails for every item" panel_test.luau panel.luau 's/  reload\(\)\n  render\(\)\nend\n\nfunction onClose/  reload()\n  requestThumbs(buildItems())\n  render()\nend\n\nfunction onClose/'
run "thumbnail download falls back to the FULL image URL" panel_test.luau lib/thumbs.luau 's|local url = job.urls\[index\]|local url = job.urls[index] or (job.source and "https://w.wallhaven.cc/full/x/y.jpg")|'
run "ImageMagick fallback loses the shrink-on-load hint" panel_test.luau lib/thumbs.luau 's|"-define",|"-set",|'
run "Delete removes a favorite without confirmation" panel_test.luau lib/browser_navigation.luau 's|if confirmId == id then|if true then|'
run "Delete works while typing a filter" panel_test.luau panel.luau 's|if tab == "favorites" and query == "" then|if tab == "favorites" then|'
# The three isOpen guards are redundant on purpose, so only removing all of them is observable.
run "a closed panel renders (all isOpen guards removed)" panel_test.luau panel.luau 's|if not isOpen or cfg == nil then|if cfg == nil then|;s|if not isOpen or type(value) ~= "table" then|if type(value) ~= "table" then|;s|            if isOpen then|            if true then|'
run "rotate stops walking forward through history" service_test.luau service.luau 's|local forward = History.nextIndex(history)|local forward = nil|'
run "rotate may re-apply the wallpaper already showing" service_test.luau lib/wallhaven.luau 's|if item.id ~= currentId then|if true then|'
run "blacklist is ignored when picking" service_test.luau lib/wallhaven.luau 's|if not blocked\[item.id\] then|if true then|'
runp "the busy flag is never released after an API error" service_test.luau service.luau 's/    if item == nil then\n      setBusy\(false\)\n      warn\(err or tr\("err.none"\), quiet\)/    if item == nil then\n      warn(err or tr("err.none"), quiet)/'
run "favorite saves again instead of reporting already-a-favorite" service_test.luau service.luau 's|if Favorites.find(dirs.favorites, entry.id) ~= nil then|if false then|'
run "cache pruning never runs" service_test.luau lib/cache.luau 's|if keep <= 0 then|if true then|'
run "stale panel commands are replayed after a restart" service_test.luau service.luau 's|value.t < startedAt - 2|false|'
run "an unsafe id is accepted" unit_test.luau lib/util.luau 's|string.match(value, "^\[%w_-\]+\$") ~= nil|true|'
run "non-https image URLs are accepted" unit_test.luau lib/wallhaven.luau 's|string.sub(value, 1, 8) == "https://"|true|'
run "stuck thumbnail transfers are never reclaimed" unit_test.luau lib/thumbs.luau 's|if now - startedAt > STUCK_AFTER_MS then|if false then|'
# ── auto rotate, scheduling and quiet mode ──
run "the service polls on a fixed tick instead of sleeping until due" service_test.luau service.luau 's|noctalia.setUpdateInterval(waitMs)|noctalia.setUpdateInterval(15000)|'
run "a wallpaper you pick yourself does not restart the countdown" service_test.luau service.luau 's|      scheduleAuto(nil, true) -- the countdown measures|      -- the countdown measures|'
run "automatic changes notify on success" service_test.luau service.luau 's|if cfg.notifications == "all" and not quiet then|if cfg.notifications == "all" then|'
run "automatic failures notify immediately" service_test.luau service.luau 's|if cfg.notifications ~= "off" and not quiet then|if cfg.notifications ~= "off" then|'
run "a failing automatic change retries forever and never reports" service_test.luau service.luau 's|if autoAttempts >= AUTO_MAX_ATTEMPTS then|if false then|'
run "the start delay is ignored" service_test.luau service.luau 's|if cfg.autoStartDelay > 0 then|if false then|'
run "the random extra delay is ignored" service_test.luau service.luau 's|if withJitter and cfg.autoJitter > 0 then|if false then|'
run "any settings change restarts the countdown" service_test.luau service.luau 's|if cfg.autoRotateMinutes ~= armedMinutes then|if true then|'
runp "an automatic change collides with a running one" service_test.luau service.luau 's/  if busy then\n    nextAutoAt = os.time\(\) \+ BUSY_RECHECK_SECONDS/  if false then\n    nextAutoAt = os.time() + BUSY_RECHECK_SECONDS/'
runp "a stuck request is not released by an incoming command" service_test.luau service.luau 's/function dispatch\(name, arg\)\n  releaseIfStuck\(\)\n/function dispatch(name, arg)\n/; s/local function dispatch\(name, arg\)\n  releaseIfStuck\(\)\n/local function dispatch(name, arg)\n/'
run "saving a favorite creates a metadata folder" service_test.luau lib/favorites.luau 's|noctalia.mkdirAll(dir)|noctalia.mkdirAll(dir .. "/.metadata")|'
run "an interval of 0 minutes turns auto rotate off instead of being raised to 1" unit_test.luau lib/config.luau 's|int(get, "auto_rotate_minutes", 60, 1, 1440)|int(get, "auto_rotate_minutes", 60, 0, 1440)|'
# ── keyboard (the host passes booleans; Tab and friends) ──
run "onKey only understands the string \"true\" (the original bug: a dead keyboard)" panel_test.luau panel.luau 's|return pressed == true or pressed == "true"|return pressed == "true"|'
run "key releases move the cursor too" panel_test.luau panel.luau 's|return pressed == true or pressed == "true"|return pressed ~= nil|'
run "Tab stops at the last wallpaper instead of wrapping" panel_test.luau lib/browser_navigation.luau 's|cursor = cursor % last + 1|cursor = math.min(last, cursor + 1)|'
run "Shift+Tab stops at the first wallpaper instead of wrapping" panel_test.luau lib/browser_navigation.luau 's|cursor = (cursor - 2) % last + 1|cursor = math.max(1, cursor - 1)|'
run "Page Down moves a row instead of a page" panel_test.luau lib/browser_navigation.luau 's|page_down = pageSize,|page_down = columns,|'
run "Ctrl+Tab is ignored" panel_test.luau panel.luau '/\["ctrl+tab"\] = "switch_tab",/d'
run "numpad Enter does nothing" panel_test.luau panel.luau '/kp_enter = "apply",/d'
run "the handler listens for Shift+Tab under a name the host never delivers" panel_test.luau panel.luau 's|"shift+iso_left_tab"|"shift+tab"|'
runpy "a handled chord is dropped from capture_keys" plugin.toml 's|"return", "kp_enter", "del",|"return", "del",|'
runpy "capture_keys declares a spelling the host rejects" plugin.toml 's|"page_up", "page_down"|"pageup", "page_down"|'
run "the interval is not nudged, so the host keeps a stale countdown" service_test.luau service.luau 's|if waitMs == lastWakeMs then|if false then|'
run "unblacklist with no argument lifts the oldest ban instead of the newest" service_test.luau service.luau 's|id = blacklist\[#blacklist\]|id = blacklist[1]|'
# ── docs and keybinds must match the real commands ──
rund "a keybind spawns a mistyped command" contrib/niri-drift-binds.kdl 's|"all" "blacklist"|"all" "blacklst"|'
rund "a keybind targets the wrong plugin id" contrib/niri-drift-binds.kdl '/Wallpaper: next"/s|zaxx-q/drift:service|zaxx-q/driftt:service|'
rund "the browser bind targets a panel that does not exist" contrib/niri-drift-binds.kdl 's|zaxx-q/drift:browser|zaxx-q/drift:browse|'
rund "two binds share a chord" contrib/niri-drift-binds.kdl 's|Mod+Alt+Shift+BackSlash   hotkey|Mod+Alt+BackSlash         hotkey|'
# Markdown backticks are literal in these expressions.
# shellcheck disable=SC2016
rund "the README lists a command the service does not have" drift/README.md 's|`apply-favorite`|`apply-favorites`|'
# shellcheck disable=SC2016
rund "the README forgets a command" drift/README.md '/^| `prune`/d'
exit $fail
