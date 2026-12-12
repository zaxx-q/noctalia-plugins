#!/bin/sh
# Mutation check: each mutation breaks one guarantee; the named suite MUST fail.
# usage: mutate.sh   (prints OK when every mutation is caught)
cd "$(dirname "$0")"
./ensure-defs.sh
src=../drift
fail=0
runp() { # like run, but the mutation is a perl -0 substitution (multi-line)
  name="$1"; suite="$2"; file="$3"; expr="$4"
  rm -rf /tmp/mut && mkdir -p /tmp/mut && cp -r $src /tmp/mut/drift
  perl -0pi -e "$expr" "/tmp/mut/drift/$file"
  if cmp -s "$src/$file" "/tmp/mut/drift/$file"; then echo "  ?? mutation did not change the file: $name"; fail=1; return; fi
  if PLUGIN_DIR=/tmp/mut/drift python3 bundle.py $suite >/dev/null 2>&1; then
    echo "  SURVIVED (tests too weak): $name"; fail=1
  else
    echo "  caught: $name"
  fi
}
runpy() { # name file sed-expression: like run, for the Python manifest checks
  name="$1"; file="$2"; expr="$3"
  rm -rf /tmp/mut && mkdir -p /tmp/mut && cp -r $src /tmp/mut/drift
  sed -i "$expr" "/tmp/mut/drift/$file"
  if cmp -s "$src/$file" "/tmp/mut/drift/$file"; then echo "  ?? mutation did not change the file: $name"; fail=1; return; fi
  if PLUGIN_DIR=/tmp/mut/drift python3 test_manifest.py >/dev/null 2>&1; then
    echo "  SURVIVED (tests too weak): $name"; fail=1
  else
    echo "  caught: $name"
  fi
}
rund() { # name file-from-repo-root sed-expression: mutates the whole repo, then runs the docs checks
  name="$1"; file="$2"; expr="$3"
  rm -rf /tmp/mutrepo && mkdir -p /tmp/mutrepo && (cd .. && tar --exclude=.git --exclude=tests/out -cf - .) | (cd /tmp/mutrepo && tar xf -)
  sed -i "$expr" "/tmp/mutrepo/$file"
  if cmp -s "../$file" "/tmp/mutrepo/$file"; then echo "  ?? mutation did not change the file: $name"; fail=1; return; fi
  if python3 /tmp/mutrepo/tests/test_docs.py >/dev/null 2>&1; then
    echo "  SURVIVED (tests too weak): $name"; fail=1
  else
    echo "  caught: $name"
  fi
}
run() { # name suite file sed-expression
  rm -rf /tmp/mut && mkdir -p /tmp/mut && cp -r $src /tmp/mut/drift
  sed -i "$4" "/tmp/mut/drift/$3"
  if cmp -s "$src/$3" "/tmp/mut/drift/$3"; then echo "  ?? mutation did not change the file: $1"; fail=1; return; fi
  if PLUGIN_DIR=/tmp/mut/drift python3 bundle.py $2 >/dev/null 2>&1; then
    echo "  SURVIVED (tests too weak): $1"; fail=1
  else
    echo "  caught: $1"
  fi
}
run "panel draws the full-size file instead of the thumbnail" panel_test.luau panel.luau 's|path = Thumbs.path(dirs.thumbs, item.id),|path = item.source,|'
run "panel fetches thumbnails for every item, not just the visible page" panel_test.luau panel.luau 's|requestThumbs(visible)|requestThumbs(items)|'
run "thumbnail download falls back to the FULL image URL" panel_test.luau lib/thumbs.luau 's|local url = job.urls\[index\]|local url = job.urls[index] or (job.source and "https://w.wallhaven.cc/full/x/y.jpg")|'
run "ImageMagick fallback loses the shrink-on-load hint" panel_test.luau lib/thumbs.luau 's|"-define",|"-set",|'
run "Delete removes a favorite without confirmation" panel_test.luau panel.luau 's|if confirmId == id then|if true then|'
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
run "Tab stops at the last wallpaper instead of wrapping" panel_test.luau panel.luau 's|cursor = cursor % count + 1|cursor = math.min(count, cursor + 1)|'
run "Shift+Tab stops at the first wallpaper instead of wrapping" panel_test.luau panel.luau 's|cursor = (cursor - 2) % count + 1|cursor = math.max(1, cursor - 1)|'
run "Page Down moves a row instead of a page" panel_test.luau panel.luau 's|cursor = math.min(count, cursor + PAGE_SIZE)|cursor = math.min(count, cursor + COLUMNS)|'
run "Ctrl+Tab is ignored" panel_test.luau panel.luau 's|if chord == "ctrl+tab" or chord == "ctrl+shift+iso_left_tab" then|if false then|'
run "numpad Enter does nothing" panel_test.luau panel.luau 's|elseif chord == "return" or chord == "kp_enter" then|elseif chord == "return" then|'
run "the handler listens for Shift+Tab under a name the host never delivers" panel_test.luau panel.luau 's|chord == "shift+iso_left_tab"|chord == "shift+tab"|'
runpy "a handled chord is dropped from capture_keys" plugin.toml 's|"return", "kp_enter", "del",|"return", "del",|'
runpy "capture_keys declares a spelling the host rejects" plugin.toml 's|"page_up", "page_down"|"pageup", "page_down"|'
run "the interval is not nudged, so the host keeps a stale countdown" service_test.luau service.luau 's|if waitMs == lastWakeMs then|if false then|'
run "unblacklist with no argument lifts the oldest ban instead of the newest" service_test.luau service.luau 's|id = blacklist\[#blacklist\]|id = blacklist[1]|'
# ── docs and keybinds must match the real commands ──
rund "a keybind spawns a mistyped command" contrib/niri-drift-binds.kdl 's|"all" "blacklist"|"all" "blacklst"|'
rund "a keybind targets the wrong plugin id" contrib/niri-drift-binds.kdl '/Wallpaper: next"/s|zaxx-q/drift:service|zaxx-q/driftt:service|'
rund "the browser bind targets a panel that does not exist" contrib/niri-drift-binds.kdl 's|zaxx-q/drift:browser|zaxx-q/drift:browse|'
rund "two binds share a chord" contrib/niri-drift-binds.kdl 's|Mod+Alt+Shift+BackSlash   hotkey|Mod+Alt+BackSlash         hotkey|'
rund "the README lists a command the service does not have" drift/README.md 's|`apply-favorite`|`apply-favorites`|'
rund "the README forgets a command" drift/README.md '/^| `prune`/d'
exit $fail
