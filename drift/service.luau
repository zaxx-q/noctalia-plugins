--!nonstrict
-- Drift service: owns all state and does all the work. Keybinds reach it through
--   noctalia msg plugin zaxx-q/drift:service all <command> [argument]
-- and the panel reaches it through the "drift.cmd" state key. It publishes
-- "drift.status" so the panel knows when to reload.
--
-- Nothing here polls. The host calls update() every "update interval", so instead of a
-- fixed tick the interval is set to the time until the next automatic change (see
-- armTimer): one wake per rotation, and none that do work in between.

local Util = require("./lib/util.luau")
local Config = require("./lib/config.luau")
local Wallhaven = require("./lib/wallhaven.luau")
local History = require("./lib/history.luau")
local Store = require("./lib/store.luau")
local Thumbs = require("./lib/thumbs.luau")
local Favorites = require("./lib/favorites.luau")
local Cache = require("./lib/cache.luau")

local STATUS_KEY = "drift.status"
local CMD_KEY = "drift.cmd"
local BUSY_TIMEOUT_MS = 180000
local RECENT_WINDOW = 40
local WAKE_CAP_MS = 2 * 60 * 60 * 1000 -- longest sleep; also the idle wake when nothing is scheduled
local RETRY_SECONDS = 5 * 60 -- after a failed automatic change
local AUTO_MAX_ATTEMPTS = 3 -- failed attempts in a row before the user is told
local BUSY_RECHECK_SECONDS = 30 -- when an automatic change comes due during another one

local cfg = nil
local dirs = nil
local history = History.empty()
local blacklist = {}
local rotation = { mode_index = 0 }

local busy = false
local busySince = 0
local rev = 0
local lastApplyMs = 0
local lastMessage = ""
local applyCount = 0
local nextAutoAt = 0 -- unix seconds of the next automatic change, 0 when none is scheduled
local armedMinutes = 0 -- the auto-rotate interval nextAutoAt was computed from
local lastWakeMs = 1000 -- last interval given to the host; its own default until we set one
local autoAttempts = 0 -- consecutive failed automatic changes
local startedAt = os.time()
local lastNonce = ""

local pools = {} -- "<query>|<page>" -> { t = unix, items = {...} }
local lastPages = {} -- "<query>" -> last page number reported by the API
local collectionsCache = nil -- { t = unix, list = {...} }

local function tr(key, vars)
  return noctalia.tr(key, vars)
end

-- ── Feedback ─────────────────────────────────────────────────────────────────

-- quiet is for automatic changes and `rotate silent`: no success notification, and
-- errors only go to the log.
local function say(title, body, quiet)
  lastMessage = body or title
  if cfg.notifications == "all" and not quiet then
    noctalia.notify(title, body)
  end
end

local function warn(message, quiet)
  lastMessage = message
  noctalia.log("drift: " .. message)
  if cfg.notifications ~= "off" and not quiet then
    noctalia.notifyError(tr("err.title"), message)
  end
end

local function publish()
  local current = History.currentEntry(history)
  noctalia.state.set(STATUS_KEY, {
    busy = busy,
    rev = rev,
    currentId = current ~= nil and current.id or "",
    message = lastMessage,
  })
end

-- Tells the panel that something on disk changed.
local function bump()
  rev += 1
  publish()
end

local function setBusy(value)
  busy = value
  busySince = value and noctalia.nowMs() or 0
  publish()
end

-- A request the host never answers would leave the service busy forever. Instead of a
-- watchdog tick, this is checked whenever something asks the service to do work.
local function releaseIfStuck()
  if busy and noctalia.nowMs() - busySince > BUSY_TIMEOUT_MS then
    setBusy(false)
    warn(tr("err.timeout"))
  end
end

-- ── Setup ────────────────────────────────────────────────────────────────────

-- Sets the host's update interval to the time until the next automatic change. This is
-- the only timer: there is no fixed tick, and with auto rotate off the plugin wakes at
-- most once per WAKE_CAP_MS to do nothing.
local function armTimer()
  local waitMs = WAKE_CAP_MS
  if nextAutoAt > 0 then
    -- +500 ms so the wake lands just after the (whole-second) due time, not just before.
    waitMs = math.min(WAKE_CAP_MS, math.max(1000, (nextAutoAt - os.time()) * 1000 + 500))
  end
  -- The host restarts its timer only when the interval value changes. Setting the same value
  -- again would leave the old countdown running, so nudge it by a millisecond to force a restart.
  if waitMs == lastWakeMs then
    waitMs += 1
  end
  lastWakeMs = waitMs
  noctalia.setUpdateInterval(waitMs)
end

-- delaySeconds defaults to the full interval; withJitter adds the random extra delay.
local function scheduleAuto(delaySeconds, withJitter)
  if cfg.autoRotateMinutes <= 0 then
    nextAutoAt = 0
  else
    local delay = delaySeconds or cfg.autoRotateMinutes * 60
    if withJitter and cfg.autoJitter > 0 then
      delay += math.random(0, cfg.autoJitter * 60)
    end
    nextAutoAt = os.time() + delay
  end
  armTimer()
end

local function loadSettings()
  cfg = Config.load(noctalia.getConfig)
  dirs = Config.dirs(cfg)
  noctalia.mkdirAll(dirs.data)
  noctalia.mkdirAll(dirs.wallpapers)
  noctalia.mkdirAll(dirs.thumbs)
  pools = {}
  lastPages = {}
end

-- First automatic change after the shell starts, like a timer's OnBootSec.
local function startAutoTimer()
  armedMinutes = cfg.autoRotateMinutes
  if cfg.autoStartDelay > 0 then
    scheduleAuto(cfg.autoStartDelay * 60, true)
  else
    scheduleAuto(nil, true)
  end
end

local function loadState()
  history = Store.loadHistory(dirs.data, cfg.historyKeep)
  blacklist = Store.loadBlacklist(dirs.data)
  rotation = Store.loadRotation(dirs.data)
end

-- ── Active wallpaper ─────────────────────────────────────────────────────────

local function targetOutput()
  local outputs = noctalia.outputs()
  if cfg.applyTo == "focused" then
    for _, out in ipairs(outputs) do
      if out.focused then
        return out.name
      end
    end
  end
  return nil
end

local function setWallpaperPath(path)
  local output = targetOutput()
  if output ~= nil then
    noctalia.setWallpaper(output, path)
  else
    noctalia.setWallpaper(path)
  end
end

local function activePath()
  local output = targetOutput()
  if output == nil then
    local outputs = noctalia.outputs()
    if #outputs > 0 then
      output = outputs[1].name
    end
  end
  if output == nil then
    return nil
  end
  return noctalia.wallpaperPath(output)
end

local function itemFromEntry(e)
  local _, pathExt = Util.parseWallhavenFile(e.image_path or "")
  local ext = pathExt or Util.extFor(nil, e.image_url)
  return {
    id = e.id,
    full_url = e.image_url or Util.fullUrl(e.id, ext),
    page_url = e.page_url or Util.pageUrl(e.id),
    ext = ext,
    thumb_url = e.thumb_url,
    resolution = e.resolution,
    local_path = e.image_path,
  }
end

-- The entry for whatever wallpaper is showing. If it was changed behind our back (the
-- built-in picker, another tool) and its file is named wallhaven-<id>.<ext>, it is
-- adopted into the history so favorite/open/blacklist still work on it.
local function syncCurrent()
  local current = History.currentEntry(history)
  -- Right after we set a wallpaper the host may not report it yet; trust our record.
  if current ~= nil and noctalia.nowMs() - lastApplyMs < 4000 then
    return current
  end
  local path = activePath()
  if path == nil or path == "" then
    return current
  end
  local id, ext = Util.parseWallhavenFile(path)
  if id == nil then
    return nil
  end
  if current ~= nil and current.id == id then
    return current
  end
  History.record(history, {
    id = id,
    image_url = Util.fullUrl(id, ext),
    page_url = Util.pageUrl(id),
    image_path = path,
    label = tr("label.external"),
    saved_at = Util.nowIso(),
  }, cfg.historyKeep)
  Store.saveHistory(dirs.data, history)
  bump()
  return History.currentEntry(history)
end

-- ── Files ────────────────────────────────────────────────────────────────────

local function ensureThumb(id, apiUrl, source)
  Thumbs.ensure({ dir = dirs.thumbs, id = id, urls = Thumbs.urlsFor(id, apiUrl), source = source }, function(ok)
    if ok then
      bump()
    end
  end)
end

local function pruneThumbs()
  local keep = History.allIds(history)
  for _, fav in ipairs(Favorites.list(dirs.favorites)) do
    keep[fav.id] = true
  end
  Thumbs.prune(dirs.thumbs, keep)
end

-- Resolves the full-size file for an item: reuse a local copy or download it.
-- cb(path) or cb(nil, message)
local function ensureLocal(item, cb)
  if Util.fileOk(item.local_path) then
    cb(item.local_path)
    return
  end
  local ext = item.ext or "jpg"
  local dest = dirs.wallpapers .. "/wallhaven-" .. item.id .. "." .. ext
  if Util.fileOk(dest) then
    cb(dest)
    return
  end
  local url = item.full_url or Util.fullUrl(item.id, ext)
  local started = noctalia.download(url, dest, function(ok)
    if ok and Util.fileOk(dest) then
      cb(dest)
    else
      cb(nil, tr("err.download"))
    end
  end)
  if not started then
    cb(nil, tr("err.download"))
  end
end

-- ── Applying ─────────────────────────────────────────────────────────────────

-- opts.historyIndex: restore an existing history entry instead of recording a new one.
-- done(ok, errorMessage)
local function applyItem(item, label, opts, done)
  ensureLocal(item, function(path, err)
    if path == nil then
      done(false, err)
      return
    end
    setWallpaperPath(path)
    lastApplyMs = noctalia.nowMs()

    if opts.historyIndex ~= nil then
      local entry = history.entries[opts.historyIndex]
      if entry ~= nil then
        entry.image_path = path
      end
      History.setCurrent(history, opts.historyIndex)
    else
      History.record(history, {
        id = item.id,
        image_url = item.full_url,
        page_url = item.page_url,
        image_path = path,
        thumb_url = item.thumb_url,
        resolution = item.resolution,
        label = label,
        saved_at = Util.nowIso(),
      }, cfg.historyKeep)
    end
    Store.saveHistory(dirs.data, history)
    ensureThumb(item.id, item.thumb_url, path)
    applyCount += 1
    autoAttempts = 0
    if cfg.autoRotateMinutes > 0 then
      scheduleAuto(nil, true) -- the countdown measures time since the wallpaper last changed
    end
    bump()
    done(true)

    Cache.prune(dirs.wallpapers, cfg.cacheKeep, Util.basename(path))
    if applyCount % 40 == 0 then
      pruneThumbs()
    end
  end)
end

local function restoreIndex(index, quiet)
  local entry = history.entries[index]
  if entry == nil or busy then
    return
  end
  setBusy(true)
  local label = entry.label ~= "" and entry.label or tr("label.history")
  applyItem(itemFromEntry(entry), label, { historyIndex = index }, function(ok, err)
    setBusy(false)
    if ok then
      say(tr("notify.restored"), tr("notify.updated_body", { label = label, id = entry.id }), quiet)
    else
      warn(err or tr("err.download"), quiet)
    end
  end)
end

-- ── Wallhaven requests ───────────────────────────────────────────────────────

local function wh(url, cb)
  local started = noctalia.http({ url = url, headers = Wallhaven.headers(cfg) }, function(res)
    if not res.ok then
      cb(nil, tr("err.network"))
    elseif res.status == 401 then
      cb(nil, tr("err.auth"))
    elseif res.status == 429 then
      cb(nil, tr("err.rate"))
    elseif res.status < 200 or res.status >= 300 then
      cb(nil, tr("err.http", { status = res.status }))
    else
      cb(res.body)
    end
  end)
  if not started then
    cb(nil, tr("err.network"))
  end
end

local function poolKey(spec)
  return table.concat({
    spec.kind,
    spec.sorting or "",
    spec.q or "",
    spec.topRange or "",
    tostring(spec.collection or ""),
    cfg.categories,
    cfg.purity,
    cfg.minResolution,
    cfg.ratios,
  }, "|")
end

local function dropPools(key)
  for k in pairs(pools) do
    if string.sub(k, 1, #key) == key then
      pools[k] = nil
    end
  end
end

-- Loads one page of candidates. Sorted listings (top, hot, collections) pick a random
-- page among the first `pages`, so repeated rotations do not keep returning page one.
local function fetchPool(spec, cb)
  local key = poolKey(spec)
  local page = 1
  if spec.sorting ~= "random" then
    local last = lastPages[key]
    if last ~= nil and last > 1 and cfg.pages > 1 then
      page = math.random(1, math.min(cfg.pages, last))
    end
  end
  local cacheKey = key .. "|" .. tostring(page)
  local cached = pools[cacheKey]
  if cached ~= nil and os.time() - cached.t < cfg.cacheMinutes * 60 then
    cb(cached.items)
    return
  end
  local url
  if spec.kind == "collection" then
    url = Wallhaven.collectionUrl(cfg, spec.collection, page)
  else
    url = Wallhaven.searchUrl(cfg, { sorting = spec.sorting, q = spec.q, topRange = spec.topRange, page = page })
  end
  wh(url, function(body, err)
    if body == nil then
      cb(nil, err)
      return
    end
    local items, last, parseErr = Wallhaven.parseListing(body)
    if items == nil then
      cb(nil, parseErr)
      return
    end
    lastPages[key] = last
    pools[cacheKey] = { t = os.time(), items = items }
    cb(items)
  end)
end

local function selectItem(spec, cb, attempt)
  attempt = attempt or 1
  fetchPool(spec, function(items, err)
    if items == nil then
      cb(nil, err)
      return
    end
    local current = History.currentEntry(history)
    local item = Wallhaven.pick(
      items,
      Util.toSet(blacklist),
      History.recentIds(history, RECENT_WINDOW),
      attempt > 1,
      current ~= nil and current.id or nil
    )
    if item ~= nil then
      cb(item)
      return
    end
    -- Everything here was blocked or already shown: refetch once, then relax the repeat rule.
    dropPools(poolKey(spec))
    if attempt >= 2 then
      cb(nil, tr("err.none"))
      return
    end
    selectItem(spec, cb, attempt + 1)
  end)
end

local function resolveCollection(name, cb)
  if cfg.apiKey == "" or cfg.username == "" then
    cb(nil, tr("err.collection_auth"))
    return
  end
  local function choose(list)
    local wanted = name
    if wanted == nil or wanted == "" then
      wanted = Util.pick(cfg.collections)
    end
    if wanted == nil then
      cb(nil, tr("err.no_collections"))
      return
    end
    for _, c in ipairs(list) do
      if string.lower(c.label) == string.lower(wanted) then
        cb(c)
        return
      end
    end
    cb(nil, tr("err.collection_missing", { name = wanted }))
  end
  if collectionsCache ~= nil and os.time() - collectionsCache.t < 3600 then
    choose(collectionsCache.list)
    return
  end
  wh(Wallhaven.collectionsUrl(), function(body, err)
    if body == nil then
      cb(nil, err)
      return
    end
    local list = Wallhaven.parseCollections(body)
    if list == nil then
      cb(nil, tr("err.network"))
      return
    end
    collectionsCache = { t = os.time(), list = list }
    choose(list)
  end)
end

-- ── Commands that fetch ──────────────────────────────────────────────────────

-- Caller has already taken the busy flag.
local function runFetchLocked(label, spec, quiet)
  syncCurrent()
  selectItem(spec, function(item, err)
    if item == nil then
      setBusy(false)
      warn(err or tr("err.none"), quiet)
      return
    end
    applyItem(item, label, {}, function(ok, applyErr)
      setBusy(false)
      if ok then
        say(tr("notify.updated"), tr("notify.updated_body", { label = label, id = item.id }), quiet)
      else
        warn(applyErr or tr("err.download"), quiet)
      end
    end)
  end)
end

local function startFetch(label, spec, quiet)
  if busy then
    return
  end
  setBusy(true)
  runFetchLocked(label, spec, quiet)
end

local function cmdRandom(arg, quiet)
  local term = arg
  if term == nil or term == "" then
    term = Util.pick(cfg.searchTerms)
  end
  startFetch(tr("label.random", { term = term }), { kind = "search", sorting = "random", q = term }, quiet)
end

local function cmdHot(_, quiet)
  startFetch(tr("label.hot"), { kind = "search", sorting = "hot" }, quiet)
end

local function cmdTop(arg, quiet)
  local range = cfg.topRange
  if arg ~= nil and Config.isTopRange(arg) then
    range = arg
  end
  startFetch(tr("label.top", { range = range }), { kind = "search", sorting = "toplist", topRange = range }, quiet)
end

local function cmdCollection(arg, quiet)
  if busy then
    return
  end
  setBusy(true)
  resolveCollection(arg, function(col, err)
    if col == nil then
      setBusy(false)
      warn(err or tr("err.no_collections"), quiet)
      return
    end
    runFetchLocked(tr("label.collection", { name = col.label }), { kind = "collection", collection = col.id }, quiet)
  end)
end

local function cmdId(arg)
  if busy then
    return
  end
  local id = Util.parseIdArg(arg)
  if id == nil then
    warn(tr("err.bad_id"))
    return
  end
  setBusy(true)
  syncCurrent()
  wh(Wallhaven.wallpaperUrl(id), function(body, err)
    local item = body ~= nil and Wallhaven.parseWallpaper(body) or nil
    if item == nil then
      setBusy(false)
      warn(err or tr("err.bad_id"))
      return
    end
    applyItem(item, tr("label.id"), {}, function(ok, applyErr)
      setBusy(false)
      if ok then
        say(tr("notify.updated"), tr("notify.updated_body", { label = tr("label.id"), id = item.id }))
      else
        warn(applyErr or tr("err.download"))
      end
    end)
  end)
end

local function runMode(mode, quiet)
  if mode == "top" then
    cmdTop(nil, quiet)
  elseif mode == "hot" then
    cmdHot(nil, quiet)
  elseif mode == "collection" then
    cmdCollection(nil, quiet)
  else
    cmdRandom(nil, quiet)
  end
end

local function cmdNext()
  if busy then
    return
  end
  syncCurrent()
  local index = History.nextIndex(history)
  if index == nil then
    warn(tr("err.no_next"))
    return
  end
  restoreIndex(index)
end

local function cmdPrevious()
  if busy then
    return
  end
  syncCurrent()
  local index = History.previousIndex(history)
  if index == nil then
    warn(tr("err.no_previous"))
    return
  end
  restoreIndex(index)
end

-- Like a browser: if you stepped back, rotate first walks forward through history;
-- at the newest entry it fetches something new, cycling through the rotate modes.
-- `rotate silent` does the same without notifications, for timers and scripts.
local function cmdRotate(arg)
  if busy then
    return
  end
  local quiet = arg == "silent"
  syncCurrent()
  local forward = History.nextIndex(history)
  if forward ~= nil then
    restoreIndex(forward, quiet)
    return
  end
  local modes = cfg.modes
  local index = rotation.mode_index or 0
  local mode = modes[(index % #modes) + 1]
  rotation.mode_index = (index + 1) % #modes
  Store.saveRotation(dirs.data, rotation)
  runMode(mode, quiet)
end

local function cmdApplyHistory(arg)
  local index = tonumber(arg)
  if index ~= nil then
    restoreIndex(math.floor(index))
  end
end

local function cmdApplyFavorite(arg)
  if busy or not Util.isSafeId(arg) then
    return
  end
  local path = Favorites.find(dirs.favorites, arg)
  if path == nil then
    warn(tr("err.favorite_missing"))
    return
  end
  setBusy(true)
  syncCurrent()
  local _, ext = Util.parseWallhavenFile(path)
  local item = {
    id = arg,
    full_url = Util.fullUrl(arg, ext),
    page_url = Util.pageUrl(arg),
    ext = ext,
    local_path = path,
  }
  applyItem(item, tr("label.favorite"), {}, function(ok, err)
    setBusy(false)
    if ok then
      say(tr("notify.updated"), tr("notify.updated_body", { label = tr("label.favorite"), id = arg }))
    else
      warn(err or tr("err.download"))
    end
  end)
end

-- ── Favorites, blacklist, open, prune ────────────────────────────────────────

local function entryForId(id)
  for i = #history.entries, 1, -1 do
    if history.entries[i].id == id then
      return history.entries[i]
    end
  end
  return { id = id, image_url = Util.fullUrl(id, "jpg"), page_url = Util.pageUrl(id) }
end

local function removeFavorite(id)
  if Favorites.remove(dirs.favorites, id) then
    bump()
    say(tr("notify.favorite_removed"), id)
  else
    warn(tr("err.favorite_missing"))
  end
end

-- arg: nothing (the active wallpaper) or an id/URL. mode: "save" or "toggle".
local function cmdFavorite(arg, mode)
  local entry = nil
  if arg ~= nil then
    local id = Util.parseIdArg(arg)
    if id == nil then
      warn(tr("err.bad_id"))
      return
    end
    entry = entryForId(id)
  else
    entry = syncCurrent()
    if entry == nil then
      warn(tr("err.not_wallhaven"))
      return
    end
  end
  if Favorites.find(dirs.favorites, entry.id) ~= nil then
    if mode == "toggle" then
      removeFavorite(entry.id)
    else
      say(tr("notify.favorite_exists"), entry.id)
    end
    return
  end
  local snapshot = entry
  ensureLocal(itemFromEntry(snapshot), function(path, err)
    if path == nil then
      warn(err or tr("err.download"))
      return
    end
    local item = itemFromEntry(snapshot)
    local meta = { id = item.id, ext = item.ext, image_url = item.full_url, page_url = item.page_url }
    Favorites.save(dirs.favorites, meta, path, function(ok, result)
      if ok then
        ensureThumb(snapshot.id, snapshot.thumb_url, result)
        bump()
        say(tr("notify.favorited"), snapshot.id)
      else
        warn(tr("err.favorite_failed", { reason = tostring(result) }))
      end
    end)
  end)
end

local function cmdUnfavorite(arg)
  local id = nil
  if arg ~= nil then
    id = Util.parseIdArg(arg)
  else
    local current = syncCurrent()
    id = current ~= nil and current.id or nil
  end
  if id == nil then
    warn(tr("err.not_wallhaven"))
    return
  end
  removeFavorite(id)
end

local function cmdOpen(arg)
  local id = nil
  if arg ~= nil then
    id = Util.parseIdArg(arg)
  else
    local current = syncCurrent()
    id = current ~= nil and current.id or nil
  end
  if id == nil then
    warn(tr("err.not_wallhaven"))
    return
  end
  local started = noctalia.runAsync({ "xdg-open", Util.pageUrl(id) }, nil, 10000)
  if not started then
    warn(tr("err.open_failed"))
  end
end

local function cmdBlacklist(arg)
  local id = nil
  local rotateAfter = false
  if arg ~= nil then
    id = Util.parseIdArg(arg)
    if id == nil then
      warn(tr("err.bad_id"))
      return
    end
    local current = History.currentEntry(history)
    rotateAfter = current ~= nil and current.id == id
  else
    local current = syncCurrent()
    if current == nil then
      warn(tr("err.not_wallhaven"))
      return
    end
    id = current.id
    rotateAfter = true
  end
  if not Util.toSet(blacklist)[id] then
    table.insert(blacklist, id)
    Store.saveBlacklist(dirs.data, blacklist)
  end
  say(tr("notify.blacklisted"), tr("notify.blacklisted_body", { id = id }))
  if rotateAfter then
    cmdRotate()
  end
end

-- With an id (or Wallhaven URL) it lifts that ban. With nothing it undoes the most recent
-- one, so a ban bound to a single key can be taken back with a single key.
local function cmdUnblacklist(arg)
  local id = nil
  if arg ~= nil then
    id = Util.parseIdArg(arg)
    if id == nil then
      warn(tr("err.bad_id"))
      return
    end
  else
    id = blacklist[#blacklist]
    if id == nil then
      warn(tr("err.blacklist_empty"))
      return
    end
  end
  local kept = {}
  for _, existing in ipairs(blacklist) do
    if existing ~= id then
      table.insert(kept, existing)
    end
  end
  blacklist = kept
  Store.saveBlacklist(dirs.data, blacklist)
  say(tr("notify.unblacklisted"), id)
end

local function cmdPrune()
  local current = History.currentEntry(history)
  Cache.prune(dirs.wallpapers, cfg.cacheKeep, current ~= nil and Util.basename(current.image_path or "") or "", function(ok)
    pruneThumbs()
    if ok then
      say(tr("notify.pruned"), tr("notify.pruned_body", { count = cfg.cacheKeep }))
    end
  end)
end

-- ── Dispatch ─────────────────────────────────────────────────────────────────

local COMMANDS = {
  rotate = cmdRotate,
  next = cmdNext,
  previous = cmdPrevious,
  prev = cmdPrevious,
  random = cmdRandom,
  hot = cmdHot,
  top = cmdTop,
  collection = cmdCollection,
  id = cmdId,
  favorite = function(arg)
    cmdFavorite(arg, "save")
  end,
  ["favorite-toggle"] = function(arg)
    cmdFavorite(arg, "toggle")
  end,
  unfavorite = cmdUnfavorite,
  open = cmdOpen,
  blacklist = cmdBlacklist,
  unblacklist = cmdUnblacklist,
  prune = cmdPrune,
  ["apply-history"] = cmdApplyHistory,
  ["apply-favorite"] = cmdApplyFavorite,
}

local function dispatch(name, arg)
  releaseIfStuck()
  local fn = COMMANDS[name]
  if fn == nil then
    noctalia.log("drift: unknown command '" .. tostring(name) .. "'")
    return
  end
  if type(arg) == "string" then
    arg = noctalia.string.trim(arg)
    if arg == "" then
      arg = nil
    end
  else
    arg = nil
  end
  fn(arg)
end

function onIpc(event, payload)
  dispatch(event, payload)
end

-- Commands from the panel: { name, arg, nonce, t }. The nonce makes every send a new
-- value (so identical commands still fire), and t discards one left over from before
-- this service started.
noctalia.state.watch(CMD_KEY, function(value)
  if type(value) ~= "table" or type(value.name) ~= "string" then
    return
  end
  local nonce = tostring(value.nonce)
  if nonce == lastNonce then
    return
  end
  lastNonce = nonce
  if type(value.t) == "number" and value.t < startedAt - 2 then
    return
  end
  dispatch(value.name, value.arg)
end)

-- An automatic change is due. A failed one is retried after RETRY_SECONDS (a timer that
-- was set before the attempt; a successful change replaces it in applyItem). After
-- AUTO_MAX_ATTEMPTS failures in a row the user is told once and the normal schedule resumes.
local function autoRotate()
  if busy then
    nextAutoAt = os.time() + BUSY_RECHECK_SECONDS
    armTimer()
    return
  end
  if autoAttempts >= AUTO_MAX_ATTEMPTS then
    autoAttempts = 0
    if cfg.notifications ~= "off" then
      noctalia.notifyError(tr("notify.auto_failed"), lastMessage)
    end
    scheduleAuto(nil, true)
    return
  end
  autoAttempts += 1
  scheduleAuto(RETRY_SECONDS, false)
  cmdRotate("silent")
end

function update()
  releaseIfStuck()
  if nextAutoAt > 0 and os.time() >= nextAutoAt then
    autoRotate()
  else
    armTimer()
  end
end

function onConfigChanged()
  loadSettings()
  if cfg.autoRotateMinutes ~= armedMinutes then
    armedMinutes = cfg.autoRotateMinutes
    autoAttempts = 0
    scheduleAuto(nil, true)
  end
  publish()
end

-- ── Start ────────────────────────────────────────────────────────────────────

math.randomseed(os.time() * 1000 + math.floor(noctalia.nowMs()) % 1000)
loadSettings()
loadState()
startAutoTimer()
pruneThumbs()
publish()
