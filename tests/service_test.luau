-- Service behaviour: rotation, history, favorites, blacklist, errors, caching, timers.

local FAV = "/home/u/.local/share/drift/favorites"
local WALLS = "/home/u/.cache/drift/wallpapers"
local THUMBS = "/home/u/.cache/drift/thumbs"
local DATA = "/data/plugin"

local function boot(config)
  for k, v in pairs(config or {}) do
    T.config[k] = v
  end
  T.load_service()
  T.flush()
end

local function standardRoutes()
  T.route("sorting=random", function()
    return T.ok(T.listing("rnd", 24, 9))
  end)
  T.route("sorting=toplist", function()
    return T.ok(T.listing("top", 24, 9))
  end)
  T.route("sorting=hot", function()
    return T.ok(T.listing("hot", 24, 9))
  end)
end

local function rotate()
  onIpc("rotate", nil)
  T.flush()
end

local function history()
  return noctalia.json.decode(T.files[DATA .. "/history.json"].data)
end

local function currentId()
  local h = history()
  return h.entries[h.current].id
end

local function count(t)
  local n = 0
  for _ in pairs(t) do
    n += 1
  end
  return n
end

local function noPlaceholderProblems()
  T.eq(#T.trProblems, 0, "translation problems: " .. table.concat(T.trProblems, "; "))
end

local function lastWallpaper()
  return T.wallpaperCalls[#T.wallpaperCalls].path
end

print("-- rotation")

T.test("rotate downloads the full file, sets it, records history and notifies", function()
  standardRoutes()
  boot()
  rotate()
  local h = history()
  T.eq(#h.entries, 1, "history entries")
  local id = currentId()
  T.eq(lastWallpaper(), WALLS .. "/wallhaven-" .. id .. ".jpg", "wallpaper path")
  T.check(T.files[WALLS .. "/wallhaven-" .. id .. ".jpg"] ~= nil, "full file cached")
  local full = 0
  for _, d in ipairs(T.downloads) do
    if string.find(d.url, "/full/", 1, true) then
      full += 1
    end
  end
  T.eq(full, 1, "full-size downloads")
  T.eq(T.notes[1].title, "Wallpaper updated", "notification")
  T.eq(T.stateVals["drift.status"].busy, false, "busy released")
  T.eq(T.stateVals["drift.status"].currentId, id, "status current id")
  noPlaceholderProblems()
end)

T.test("thumbnail comes from Wallhaven's CDN thumbnail, with no local image tool involved", function()
  standardRoutes()
  T.available["vipsthumbnail"] = true
  boot()
  rotate()
  local id = currentId()
  local thumbDownload
  for _, d in ipairs(T.downloads) do
    if string.find(d.url, "th.wallhaven.cc", 1, true) then
      thumbDownload = d
    end
  end
  T.check(thumbDownload ~= nil, "thumbnail was downloaded")
  T.eq(thumbDownload.url, "https://th.wallhaven.cc/lg/" .. string.sub(id, 1, 2) .. "/" .. id .. ".jpg", "uses the API thumbnail URL")
  T.eq(thumbDownload.dest, THUMBS .. "/wallhaven-" .. id .. ".jpg", "thumbnail destination")
  T.check(T.files[THUMBS .. "/wallhaven-" .. id .. ".jpg"] ~= nil, "thumbnail on disk")
  for _, cmd in ipairs(T.commands) do
    T.check(cmd[1] ~= "vipsthumbnail", "no local thumbnailing needed when the CDN works")
  end
end)

T.test("rotate cycles random -> top -> hot -> random with the right parameters", function()
  standardRoutes()
  boot()
  rotate()
  rotate()
  rotate()
  rotate()
  local urls = {}
  for _, r in ipairs(T.requests) do
    table.insert(urls, r.url)
  end
  T.eq(#urls, 4, "requests")
  T.check(string.find(urls[1], "sorting=random", 1, true), "1st random")
  T.check(string.find(urls[2], "sorting=toplist", 1, true) and string.find(urls[2], "topRange=1M", 1, true), "2nd top with range")
  T.check(string.find(urls[3], "sorting=hot", 1, true), "3rd hot")
  T.check(string.find(urls[4], "sorting=random", 1, true), "4th wraps to random")
  noPlaceholderProblems()
end)

T.test("rotate_modes can weight and restrict modes", function()
  standardRoutes()
  boot({ rotate_modes = { "hot", "hot", "top", "bogus" }, cache_minutes = 0 })
  for _ = 1, 3 do
    rotate()
  end
  T.check(string.find(T.requests[1].url, "sorting=hot", 1, true), "1st hot")
  T.check(string.find(T.requests[2].url, "sorting=hot", 1, true), "2nd hot")
  T.check(string.find(T.requests[3].url, "sorting=toplist", 1, true), "3rd top")
end)

T.test("explicit commands honour their arguments", function()
  standardRoutes()
  boot()
  onIpc("top", "1w")
  T.flush()
  T.check(string.find(T.requests[1].url, "topRange=1w", 1, true), "top range from argument")
  onIpc("top", "banana")
  T.flush()
  T.check(string.find(T.requests[2].url, "topRange=1M", 1, true), "invalid range falls back to the setting")
  onIpc("random", "neon city")
  T.flush()
  T.check(string.find(T.requests[3].url, "q=neon%20city", 1, true), "search term is URL encoded")
  onIpc("hot", nil)
  T.flush()
  T.check(string.find(T.requests[4].url, "sorting=hot", 1, true), "hot")
  T.eq(#history().entries, 4, "all four recorded")
end)

print("-- history")

T.test("previous / next / rotate behave like browser history", function()
  standardRoutes()
  boot()
  rotate()
  rotate()
  rotate()
  local entries = history().entries
  T.eq(#entries, 3, "three entries")
  local requestsBefore = #T.requests

  onIpc("previous", nil)
  T.flush()
  T.eq(lastWallpaper(), entries[2].image_path, "previous goes to entry 2")
  T.eq(history().current, 2, "cursor 2")
  onIpc("previous", nil)
  T.flush()
  T.eq(lastWallpaper(), entries[1].image_path, "previous goes to entry 1")
  local errorsBefore = #T.errors
  onIpc("previous", nil)
  T.flush()
  T.eq(#T.errors, errorsBefore + 1, "no previous before the first entry")
  T.eq(history().current, 1, "cursor unchanged")

  rotate()
  T.eq(history().current, 2, "rotate walks forward through history")
  rotate()
  T.eq(history().current, 3, "rotate walks forward again")
  T.eq(#T.requests, requestsBefore, "walking history makes no network requests")
  rotate()
  T.eq(#history().entries, 4, "at the end, rotate fetches something new")
  T.eq(#T.requests, requestsBefore + 1, "one new request")
  noPlaceholderProblems()
end)

T.test("fetching while stepped back drops the forward history", function()
  standardRoutes()
  boot()
  rotate()
  rotate()
  rotate()
  onIpc("previous", nil)
  T.flush()
  onIpc("hot", nil)
  T.flush()
  local h = history()
  T.eq(#h.entries, 3, "entries 1,2 + the new one")
  T.eq(h.current, 3, "cursor at the end")
end)

T.test("history is trimmed to history_keep", function()
  standardRoutes()
  boot({ history_keep = 10 })
  for _ = 1, 13 do
    rotate()
  end
  T.eq(#history().entries, 10, "trimmed")
end)

T.test("history survives a restart of the service", function()
  standardRoutes()
  boot()
  rotate()
  rotate()
  local before = currentId()
  T.watchers = {}
  T.load_service()
  T.flush()
  T.eq(T.stateVals["drift.status"].currentId, before, "restored current id")
  onIpc("previous", nil)
  T.flush()
  T.eq(history().current, 1, "history usable after restart")
end)

print("-- favorites")

T.test("favorite copies the file as a plain image (no index or metadata), and is idempotent", function()
  standardRoutes()
  boot()
  rotate()
  local id = currentId()
  onIpc("favorite", nil)
  T.flush()
  T.check(T.files[FAV .. "/wallhaven-" .. id .. ".jpg"] ~= nil, "image copied")
  T.eq(count(T.listFiles(FAV)), 1, "the image is the only file")
  T.check(not T.dirs[FAV .. "/.metadata"], "no metadata folder is created")
  T.eq(T.notes[#T.notes].title, "Saved to favorites", "notification")
  local cp = 0
  for _, cmd in ipairs(T.commands) do
    if cmd[1] == "cp" then
      cp += 1
    end
  end
  T.eq(cp, 1, "copied once")

  onIpc("favorite", nil)
  T.flush()
  T.eq(T.notes[#T.notes].title, "Already a favorite", "second favorite is a no-op")
  T.eq(count(T.listFiles(FAV)), 1, "still one file")

  onIpc("favorite-toggle", nil)
  T.flush()
  T.check(T.files[FAV .. "/wallhaven-" .. id .. ".jpg"] == nil, "toggle removed the image")
  onIpc("favorite-toggle", nil)
  T.flush()
  T.check(T.files[FAV .. "/wallhaven-" .. id .. ".jpg"] ~= nil, "toggle saved it again")
  onIpc("unfavorite", nil)
  T.flush()
  T.check(T.files[FAV .. "/wallhaven-" .. id .. ".jpg"] == nil, "unfavorite removed it")
  noPlaceholderProblems()
end)

T.test("a favorite can be saved from the history by id and re-downloaded if the cache was pruned", function()
  standardRoutes()
  boot()
  rotate()
  rotate()
  local first = history().entries[1]
  T.files[first.image_path] = nil -- pruned from the cache
  onIpc("favorite", first.id)
  T.flush()
  T.check(T.files[FAV .. "/wallhaven-" .. first.id .. ".jpg"] ~= nil, "favorite exists")
  local refetched = false
  for _, d in ipairs(T.downloads) do
    if d.dest == first.image_path then
      refetched = true
    end
  end
  T.check(refetched, "the pruned file was downloaded again first")
end)

T.test("apply-favorite uses the stored file directly with no download", function()
  standardRoutes()
  T.mkdirs(FAV)
  T.put(FAV .. "/wallhaven-fav001.png", "PNGDATA")
  boot()
  T.state = nil
  noctalia.state.set("drift.cmd", { name = "apply-favorite", arg = "fav001", nonce = "1", t = T.now })
  T.flush()
  T.eq(lastWallpaper(), FAV .. "/wallhaven-fav001.png", "favorite file applied in place")
  for _, d in ipairs(T.downloads) do
    T.check(not string.find(d.url, "/full/", 1, true), "no full-size download for a favorite")
  end
  T.eq(history().entries[1].label, "Favorite", "history label")
end)

print("-- blacklist")

T.test("blacklist bans the current wallpaper and rotates away; it is never picked again", function()
  T.route("sorting=random", function()
    return T.ok(T.listing("blk", 2, 1))
  end)
  boot({ rotate_modes = { "random" } })
  rotate()
  local banned = currentId()
  onIpc("blacklist", nil)
  T.flush()
  local list = noctalia.json.decode(T.files[DATA .. "/blacklist.json"].data)
  T.eq(list[1], banned, "banned id stored")
  T.check(currentId() ~= banned, "moved to something else")
  for _ = 1, 6 do
    rotate()
    T.check(currentId() ~= banned, "banned wallpaper never returns")
  end
  onIpc("unblacklist", banned)
  T.flush()
  local after = noctalia.json.decode(T.files[DATA .. "/blacklist.json"].data)
  T.eq(#after, 0, "unblacklist clears it")
  noPlaceholderProblems()
end)

T.test("unblacklist with no argument undoes the most recent ban, one at a time", function()
  standardRoutes()
  boot({ rotate_modes = { "random" }, auto_rotate = false })
  rotate()
  local first = currentId()
  onIpc("blacklist", "") -- bans the active wallpaper and rotates away from it
  T.flush()
  local second = currentId()
  onIpc("blacklist", "")
  T.flush()
  local list = noctalia.json.decode(T.files[DATA .. "/blacklist.json"].data)
  T.eq(#list, 2, "two bans")
  T.eq(list[1], first, "oldest first")
  T.eq(list[2], second, "newest last")

  onIpc("unblacklist", "")
  T.flush()
  list = noctalia.json.decode(T.files[DATA .. "/blacklist.json"].data)
  T.eq(#list, 1, "one ban lifted")
  T.eq(list[1], first, "the newest ban was the one undone")
  T.eq(T.notes[#T.notes].body, second, "and the notification says which")

  onIpc("unblacklist", "")
  T.flush()
  T.eq(#noctalia.json.decode(T.files[DATA .. "/blacklist.json"].data), 0, "then the older one")
  onIpc("unblacklist", "")
  T.flush()
  T.eq(T.errors[#T.errors].body, "There is nothing on the blacklist", "an empty list is reported, not an error in the code")
  onIpc("unblacklist", "not an id!")
  T.flush()
  T.eq(T.errors[#T.errors].body, "That is not a valid Wallhaven id", "a bad id is still rejected")
  T.eq(#T.trProblems, 0, table.concat(T.trProblems, ";"))
end)

T.test("blacklisting a different id by argument does not rotate", function()
  standardRoutes()
  boot()
  rotate()
  local current = currentId()
  local requests = #T.requests
  onIpc("blacklist", "https://wallhaven.cc/w/zzz999")
  T.flush()
  T.eq(#T.requests, requests, "no new fetch")
  T.eq(currentId(), current, "current unchanged")
  T.eq(noctalia.json.decode(T.files[DATA .. "/blacklist.json"].data)[1], "zzz999", "parsed from URL")
end)

print("-- external wallpaper")

T.test("a wallhaven file set outside the plugin is adopted; open and favorite work on it", function()
  standardRoutes()
  T.mkdirs("/home/u/Pictures")
  T.active = "/home/u/Pictures/wallhaven-ext123.png"
  T.put(T.active, "LOCALPNG")
  boot()
  onIpc("open", nil)
  T.flush()
  local opened = T.commands[#T.commands]
  T.eq(opened[1], "xdg-open", "xdg-open used")
  T.eq(opened[2], "https://wallhaven.cc/w/ext123", "page URL")
  onIpc("favorite", nil)
  T.flush()
  T.check(T.files[FAV .. "/wallhaven-ext123.png"] ~= nil, "saved with its own extension")
  for _, d in ipairs(T.downloads) do
    T.check(not string.find(d.url, "/full/", 1, true), "used the local file, no full download")
  end
  T.eq(history().entries[1].id, "ext123", "adopted into history")
end)

T.test("a non-wallhaven wallpaper gives a clear error and changes nothing", function()
  standardRoutes()
  T.mkdirs("/home/u/Pictures")
  T.active = "/home/u/Pictures/sunset.jpg"
  T.put(T.active)
  boot()
  onIpc("favorite", nil)
  onIpc("open", nil)
  onIpc("blacklist", nil)
  T.flush()
  T.eq(#T.errors, 3, "three errors")
  T.eq(T.errors[1].body, "The active wallpaper is not from Wallhaven", "message")
  T.eq(count(T.listFiles(FAV)), 0, "nothing saved")
  T.check(T.files[DATA .. "/blacklist.json"] == nil, "nothing blacklisted")
end)

T.test("an external change right after we set a wallpaper does not corrupt history", function()
  standardRoutes()
  boot()
  rotate()
  local id = currentId()
  T.active = "/home/u/.cache/drift/wallpapers/wallhaven-OLD001.jpg" -- host still reports the old one
  T.ms += 1000
  onIpc("favorite", nil)
  T.flush()
  T.eq(#history().entries, 1, "history not polluted")
  T.check(T.files[FAV .. "/wallhaven-" .. id .. ".jpg"] ~= nil, "favorited the wallpaper we just set")
end)

print("-- cache")

T.test("downloads are pruned to cache_keep and the current file survives", function()
  standardRoutes()
  T.mkdirs(WALLS)
  for i = 1, 200 do
    T.put(string.format("%s/wallhaven-old%03d.jpg", WALLS, i), "x", 1_000_000 + i)
  end
  boot({ cache_keep = 50 })
  rotate()
  T.eq(count(T.listFiles(WALLS)), 50, "pruned to 50")
  T.check(T.files[lastWallpaper()] ~= nil, "current wallpaper kept")
  T.check(T.files[WALLS .. "/wallhaven-old001.jpg"] == nil, "oldest removed")
  T.check(T.files[WALLS .. "/wallhaven-old200.jpg"] ~= nil, "newer old file kept")
end)

T.test("cache_keep = 0 disables pruning", function()
  standardRoutes()
  T.mkdirs(WALLS)
  for i = 1, 30 do
    T.put(string.format("%s/wallhaven-old%03d.jpg", WALLS, i), "x", 1_000_000 + i)
  end
  boot({ cache_keep = 0 })
  rotate()
  T.eq(count(T.listFiles(WALLS)), 31, "nothing deleted")
end)

T.test("orphan thumbnails are pruned at startup; referenced ones are kept", function()
  standardRoutes()
  T.mkdirs(THUMBS)
  T.mkdirs(FAV)
  T.put(FAV .. "/wallhaven-keepfav.jpg")
  T.put(THUMBS .. "/wallhaven-keepfav.jpg")
  T.put(THUMBS .. "/wallhaven-orphan1.jpg")
  T.put(THUMBS .. "/wallhaven-orphan2.jpg")
  boot()
  T.check(T.files[THUMBS .. "/wallhaven-keepfav.jpg"] ~= nil, "favorite's thumbnail kept")
  T.check(T.files[THUMBS .. "/wallhaven-orphan1.jpg"] == nil, "orphan removed")
  T.check(T.files[THUMBS .. "/wallhaven-orphan2.jpg"] == nil, "orphan removed")
end)

print("-- errors")

T.test("API errors are reported and never leave the service stuck", function()
  T.route("sorting=random", function()
    return { ok = true, status = 401, body = "{}" }
  end)
  boot({ rotate_modes = { "random" } })
  rotate()
  T.eq(T.errors[1].body, "Wallhaven rejected the API key", "401")
  T.eq(T.stateVals["drift.status"].busy, false, "not stuck")
  T.routes = {}
  T.route("sorting=random", function()
    return { ok = true, status = 429, body = "{}" }
  end)
  rotate()
  T.eq(T.errors[2].body, "Wallhaven rate limit reached, try again in a minute", "429")
  T.routes = {}
  T.route("sorting=random", function()
    return { ok = true, status = 500, body = "oops" }
  end)
  rotate()
  T.eq(T.errors[3].body, "Wallhaven returned HTTP 500", "500")
  T.routes = {}
  rotate()
  T.eq(T.errors[4].body, "Could not reach Wallhaven", "transport failure")
  T.routes = {}
  T.route("sorting=random", function()
    return T.ok(T.listing("fin", 5, 1))
  end)
  rotate()
  T.eq(#T.wallpaperCalls, 1, "works again afterwards")
  T.eq(#history().entries, 1, "only the success was recorded")
  noPlaceholderProblems()
end)

T.test("a failed full-size download keeps the old wallpaper and history intact", function()
  standardRoutes()
  boot({ rotate_modes = { "random" } })
  rotate()
  local before = lastWallpaper()
  T.failDownload["/full/"] = true
  rotate()
  T.eq(T.errors[1].body, "Could not download the wallpaper", "message")
  T.eq(#T.wallpaperCalls, 1, "wallpaper not changed")
  T.eq(lastWallpaper(), before, "still the old one")
  T.eq(#history().entries, 1, "history unchanged")
  T.failDownload = {}
  rotate()
  T.eq(#history().entries, 2, "recovers")
end)

T.test("malformed API data is rejected without crashing", function()
  T.route("sorting=random", function()
    return T.ok("this is not json")
  end)
  boot({ rotate_modes = { "random" } })
  rotate()
  T.eq(#T.errors, 1, "reported")
  T.route("sorting=random", function()
    return T.ok(noctalia.json.encode({ data = { { id = "../../etc", path = "https://x/y.jpg" }, { id = "ok1234", path = "http://insecure/x.jpg" } } }))
  end)
  rotate()
  T.eq(#T.errors, 2, "unsafe ids and non-https URLs are dropped, leaving nothing to pick")
  T.eq(#T.wallpaperCalls, 0, "nothing applied")
end)

T.test("a second rotate while one is running is ignored", function()
  standardRoutes()
  boot({ rotate_modes = { "random" } })
  onIpc("rotate", nil)
  onIpc("rotate", nil)
  onIpc("hot", nil)
  T.flush()
  T.eq(#T.requests, 1, "one request only")
  T.eq(#history().entries, 1, "one wallpaper")
end)

T.test("a stuck request is released as soon as the next command arrives", function()
  standardRoutes()
  boot({ rotate_modes = { "random" }, auto_rotate = false })
  T.stall = true
  onIpc("rotate", nil)
  T.flush()
  T.eq(T.stateVals["drift.status"].busy, true, "busy while stalled")
  T.ms += 60000
  onIpc("rotate", nil)
  T.flush()
  T.eq(T.stateVals["drift.status"].busy, true, "still waiting before the timeout; the command was ignored")
  T.eq(#T.errors, 0, "nothing reported yet")
  T.stall = false
  T.ms += 130000
  onIpc("rotate", nil)
  T.flush()
  T.check(string.find(T.errors[1].body, "too long", 1, true) ~= nil, "the user is told")
  T.eq(#T.wallpaperCalls, 1, "and the new command went through")
  T.eq(T.stateVals["drift.status"].busy, false, "usable again")
end)

T.test("the wake-up also releases a stuck request, but nothing wakes just to check", function()
  standardRoutes()
  boot({ rotate_modes = { "random" }, auto_rotate = false })
  T.stall = true
  onIpc("rotate", nil)
  T.flush()
  T.eq(T.interval, 2 * 60 * 60 * 1000, "no short watchdog timer is armed while busy")
  T.ms += 181000
  update()
  T.eq(T.stateVals["drift.status"].busy, false, "released on the next wake")
end)

print("-- caching and selection")

T.test("search results are reused for cache_minutes, then refreshed", function()
  standardRoutes()
  boot({ rotate_modes = { "random" }, search_terms = { "x" }, cache_minutes = 20 })
  rotate()
  rotate()
  rotate()
  T.eq(#T.requests, 1, "three rotations, one request")
  T.eq(#history().entries, 3, "three wallpapers")
  local seen = {}
  for _, e in ipairs(history().entries) do
    T.check(not seen[e.id], "no repeats: " .. e.id)
    seen[e.id] = true
  end
  T.now += 21 * 60
  rotate()
  T.eq(#T.requests, 2, "refreshed after expiry")
end)

T.test("cache_minutes = 0 asks every time", function()
  standardRoutes()
  boot({ rotate_modes = { "random" }, search_terms = { "x" }, cache_minutes = 0 })
  rotate()
  rotate()
  T.eq(#T.requests, 2, "no reuse")
end)

T.test("a small pool is refetched once exhausted instead of failing", function()
  T.route("sorting=random", function()
    return T.ok(T.listing("sml", 2, 1))
  end)
  boot({ rotate_modes = { "random" } })
  for _ = 1, 5 do
    rotate()
  end
  T.eq(#T.errors, 0, "no errors")
  T.eq(#history().entries, 5, "five wallpapers from a pool of two")
  local entries = history().entries
  for i = 2, #entries do
    T.check(entries[i].id ~= entries[i - 1].id, "never re-applies the wallpaper already showing (step " .. i .. ")")
  end
end)

T.test("top/hot pick a random page among the first `pages`, after learning the page count", function()
  standardRoutes()
  boot({ rotate_modes = { "hot" }, pages = 5, cache_minutes = 0 })
  for _ = 1, 12 do
    rotate()
  end
  local pages = {}
  for _, r in ipairs(T.requests) do
    pages[tonumber(string.match(r.url, "page=(%d+)"))] = true
  end
  T.eq(string.match(T.requests[1].url, "page=(%d+)"), "1", "first request is page 1 (page count unknown)")
  for p in pairs(pages) do
    T.check(p >= 1 and p <= 5, "page within range: " .. p)
  end
  T.check(count(pages) > 1, "uses more than one page")
end)

print("-- filters and settings")

T.test("settings map to API parameters", function()
  standardRoutes()
  boot({
    api_key = "KEY",
    purity_sfw = true,
    purity_sketchy = true,
    purity_nsfw = true,
    cat_general = true,
    cat_anime = false,
    cat_people = true,
    min_resolution = "2560x1440",
    ratios = "16x9, 21x9, junk",
    rotate_modes = { "random" },
  })
  rotate()
  local url = T.requests[1].url
  T.check(string.find(url, "categories=101", 1, true), "categories")
  T.check(string.find(url, "purity=111", 1, true), "purity with key")
  T.check(string.find(url, "atleast=2560x1440", 1, true), "min resolution")
  T.check(string.find(url, "ratios=16x9,21x9&", 1, true), "ratios cleaned")
  local hasKey = false
  for _, h in ipairs(T.requests[1].headers) do
    if h == "X-API-Key: KEY" then
      hasKey = true
    end
  end
  T.check(hasKey, "API key sent as a header, not in the URL")
  T.check(not string.find(url, "KEY", 1, true), "key not leaked into the URL")
end)

T.test("NSFW is masked without an API key; empty selections fall back to safe defaults", function()
  standardRoutes()
  boot({ purity_sfw = false, purity_sketchy = false, purity_nsfw = true, cat_general = false, cat_anime = false, cat_people = false, rotate_modes = { "random" } })
  rotate()
  local url = T.requests[1].url
  T.check(string.find(url, "purity=100", 1, true), "falls back to SFW")
  T.check(string.find(url, "categories=100", 1, true), "falls back to general")
end)

T.test("apply_to = focused targets only the focused output", function()
  standardRoutes()
  boot({ apply_to = "focused" })
  rotate()
  T.eq(T.wallpaperCalls[1].output, "DP-1", "focused output")
  T.reset()
  standardRoutes()
  boot({ apply_to = "all" })
  rotate()
  T.eq(T.wallpaperCalls[1].output, nil, "all outputs")
end)

T.test("notification modes", function()
  standardRoutes()
  boot({ notifications = "errors" })
  rotate()
  onIpc("previous", nil)
  T.flush()
  T.eq(#T.notes, 0, "no success notifications")
  T.eq(#T.errors, 1, "error shown")
  T.reset()
  standardRoutes()
  boot({ notifications = "off" })
  rotate()
  onIpc("previous", nil)
  T.flush()
  T.eq(#T.notes + #T.errors, 0, "silent")
end)

T.test("changing settings takes effect without a restart", function()
  standardRoutes()
  boot({ rotate_modes = { "random" } })
  rotate()
  T.config.cat_anime = false
  onConfigChanged()
  T.now += 60 * 60
  rotate()
  T.check(string.find(T.requests[#T.requests].url, "categories=100", 1, true), "new categories used")
end)

print("-- collections and ids")

T.test("collections: resolves by name, rotates through them, needs credentials", function()
  T.route("api/v1/collections", function()
    return T.ok(noctalia.json.encode({ data = { { id = 15, label = "Art", count = 3 }, { id = 22, label = "Cars", count = 9 } } }))
  end)
  T.route("collections/zaxx/15", function()
    return T.ok(T.listing("col", 6, 2))
  end)
  boot({ api_key = "KEY", username = "zaxx", rotate_collections = { "Art" } })
  onIpc("collection", nil)
  T.flush()
  T.eq(#T.errors, 0, "no errors")
  T.check(string.find(T.requests[2].url, "collections/zaxx/15?purity=100&page=1", 1, true), "collection listing URL")
  T.check(string.sub(currentId(), 1, 3) == "col", "applied from the collection")
  onIpc("collection", "cars")
  T.flush()
  T.eq(#T.errors, 1, "Cars has no route -> network error, case-insensitive name matched")
  onIpc("collection", "Nope")
  T.flush()
  T.eq(T.errors[2].body, "No collection named Nope", "unknown collection")
  noPlaceholderProblems()
end)

T.test("collection mode joins the default rotation when collections are configured", function()
  standardRoutes()
  T.route("api/v1/collections", function()
    return T.ok(noctalia.json.encode({ data = { { id = 15, label = "Art", count = 3 } } }))
  end)
  T.route("collections/zaxx/15", function()
    return T.ok(T.listing("col", 6, 1))
  end)
  boot({ api_key = "KEY", username = "zaxx", rotate_collections = { "Art" } })
  for _ = 1, 4 do
    rotate()
  end
  T.eq(#T.errors, 0, "no errors")
  T.check(string.sub(currentId(), 1, 3) == "col", "4th rotation is the collection")
end)

T.test("collections without credentials explain what is missing", function()
  boot()
  onIpc("collection", "Art")
  T.flush()
  T.eq(T.errors[1].body, "Collections need an API key and username in the settings", "message")
end)

T.test("id applies a specific wallpaper from a bare id or a page URL", function()
  T.route("api/v1/w/abc123", function()
    return T.ok(noctalia.json.encode({ data = T.wallpaper("abc123", { ext = "png" }) }))
  end)
  boot()
  onIpc("id", "https://wallhaven.cc/w/abc123")
  T.flush()
  T.eq(lastWallpaper(), WALLS .. "/wallhaven-abc123.png", "png extension honoured")
  onIpc("id", "not an id!")
  T.flush()
  T.eq(T.errors[1].body, "That is not a valid Wallhaven id", "bad id")
  onIpc("id", "zzz999")
  T.flush()
  T.eq(#T.errors, 2, "unknown id reported")
end)

print("-- panel command bus")

T.test("panel commands run once; replays and stale commands are ignored; unknown ones are logged", function()
  standardRoutes()
  boot({ rotate_modes = { "random" } })
  noctalia.state.set("drift.cmd", { name = "rotate", nonce = "n1", t = T.now })
  T.flush()
  T.eq(#T.wallpaperCalls, 1, "ran")
  noctalia.state.set("drift.cmd", { name = "rotate", nonce = "n1", t = T.now })
  T.flush()
  T.eq(#T.wallpaperCalls, 1, "same nonce ignored")
  noctalia.state.set("drift.cmd", { name = "rotate", nonce = "n2", t = T.now - 1000 })
  T.flush()
  T.eq(#T.wallpaperCalls, 1, "stale command ignored")
  noctalia.state.set("drift.cmd", { name = "rotate", nonce = "n3", t = T.now })
  T.flush()
  T.eq(#T.wallpaperCalls, 2, "fresh command runs")
  noctalia.state.set("drift.cmd", { name = "explode", nonce = "n4", t = T.now })
  T.flush()
  T.check(string.find(T.logs[#T.logs], "unknown command", 1, true) ~= nil, "logged")
end)

T.test("apply-history restores an entry, re-downloading it if the cache was pruned", function()
  standardRoutes()
  boot()
  rotate()
  rotate()
  local first = history().entries[1]
  T.files[first.image_path] = nil
  local downloadsBefore = #T.downloads
  noctalia.state.set("drift.cmd", { name = "apply-history", arg = "1", nonce = "h1", t = T.now })
  T.flush()
  T.eq(lastWallpaper(), first.image_path, "restored path")
  T.eq(history().current, 1, "cursor moved")
  T.check(T.files[first.image_path] ~= nil, "file is back")
  T.check(#T.downloads > downloadsBefore, "re-downloaded")
end)

print("-- auto rotate")

local HOUR = 3600
local function changes()
  return #T.wallpaperCalls
end
local function exact(extra)
  local c = { auto_rotate_jitter = 0 }
  for k, v in pairs(extra or {}) do
    c[k] = v
  end
  return c
end

T.test("defaults mirror a systemd timer with OnBootSec=2min, every 1h, up to 2min random delay", function()
  standardRoutes()
  boot()
  local first = T.interval
  T.check(first >= 120000 and first <= 240500, "first change 2-4 min after start, got " .. tostring(first) .. " ms")
  T.advance(119)
  T.eq(changes(), 0, "nothing in the first two minutes")
  T.advance(126)
  T.eq(changes(), 1, "first automatic change by the 4 minute mark at the latest")
  T.advance(HOUR + 125)
  T.eq(changes(), 2, "the next one an hour or so later")
  local gap = T.wallpaperCalls[2].time - T.wallpaperCalls[1].time
  T.check(gap >= HOUR and gap <= HOUR + 121, "spacing is 1h plus up to 2 min of jitter, got " .. gap .. " s")
  T.eq(#T.notes, 0, "automatic changes are silent, like --silent")
  T.eq(#T.errors, 0, "and error-free")
end)

T.test("nothing polls: simulated hours of idling wake the service about once per rotation", function()
  standardRoutes()
  boot(exact({ auto_rotate_start_delay = 2 }))
  T.advance(6 * HOUR)
  local rotations = changes()
  T.check(rotations >= 6 and rotations <= 7, "about hourly: " .. rotations)
  T.check(T.ticks <= rotations + 1, "wakes " .. T.ticks .. " vs " .. rotations .. " rotations")
  print(string.format("    6h simulated: %d rotations, %d wake-ups (a 15s polling tick would be %d)", rotations, T.ticks, 6 * HOUR / 15))
end)

T.test("with auto rotate off nothing is scheduled; the service only wakes every two hours to do nothing", function()
  standardRoutes()
  boot({ auto_rotate = false })
  T.eq(T.interval, 2 * HOUR * 1000, "longest sleep")
  T.advance(24 * HOUR)
  T.eq(changes(), 0, "never rotates")
  T.check(T.ticks <= 13, "12 idle wakes a day at most, got " .. T.ticks)
  T.eq(#T.requests, 0, "no network use at all")
end)

T.test("a wallpaper you pick yourself restarts the countdown", function()
  standardRoutes()
  boot(exact({ auto_rotate_start_delay = 0, auto_rotate_minutes = 60 }))
  T.advance(3000)
  onIpc("rotate", nil)
  T.flush()
  T.eq(changes(), 1, "manual change at 50 minutes")
  T.advance(HOUR - 5)
  T.eq(changes(), 1, "the old schedule (60 minutes) does not fire")
  T.advance(10)
  T.eq(changes(), 2, "an hour after the manual change it does")
end)

T.test("the random extra delay is applied to every change, within its bounds", function()
  standardRoutes()
  boot({ auto_rotate_minutes = 10, auto_rotate_start_delay = 0, auto_rotate_jitter = 2, cache_minutes = 0 })
  T.advance(24 * HOUR)
  local gaps, distinct, longest = {}, {}, 0
  for i = 2, #T.wallpaperCalls do
    local gap = T.wallpaperCalls[i].time - T.wallpaperCalls[i - 1].time
    T.check(gap >= 600 and gap <= 600 + 121, "gap within 10 min + 2 min: " .. gap)
    distinct[gap] = true
    longest = math.max(longest, gap)
    table.insert(gaps, gap)
  end
  T.check(#gaps > 50, "plenty of samples: " .. #gaps)
  local kinds = 0
  for _ in pairs(distinct) do
    kinds += 1
  end
  T.check(kinds > 10 and longest > 650, "the delay varies from change to change (" .. kinds .. " distinct gaps, longest " .. longest .. " s)")
  T.eq(#T.errors + #T.notes, 0, "silent throughout")
end)

T.test("an extra update() call right after loading (the host may make one) is harmless", function()
  standardRoutes()
  boot(exact({ auto_rotate_start_delay = 2 }))
  local due = T.tickDueMs
  update()
  update()
  T.flush()
  T.eq(changes(), 0, "does not rotate early")
  T.eq(#T.requests, 0, "or touch the network")
  T.check(math.abs(T.tickDueMs - due) <= 1000, "and the schedule is unchanged")
  T.advance(125)
  T.eq(changes(), 1, "the first change still arrives on time")
end)

T.test("start delay 0 skips the early first change", function()
  standardRoutes()
  boot(exact({ auto_rotate_start_delay = 0 }))
  T.advance(HOUR - 5)
  T.eq(changes(), 0, "waits a full interval")
  T.advance(10)
  T.eq(changes(), 1, "then changes")
end)

T.test("a failed automatic change is retried quietly, then reported once", function()
  boot(exact({ auto_rotate_start_delay = 1, rotate_modes = { "random" } })) -- no routes: every request fails
  T.advance(61)
  T.eq(#T.requests, 1, "first attempt")
  T.eq(#T.errors, 0, "failure is silent")
  T.check(T.interval >= 299000 and T.interval <= 301000, "retry in 5 minutes, got " .. tostring(T.interval))
  T.advance(302)
  T.eq(#T.requests, 2, "second attempt")
  T.advance(302)
  T.eq(#T.requests, 3, "third attempt")
  T.eq(#T.errors, 0, "still silent")
  T.advance(302)
  T.eq(#T.requests, 3, "no fourth attempt")
  T.eq(#T.errors, 1, "reported once")
  T.eq(T.errors[1].title, "Automatic wallpaper change failed", "title")
  T.eq(T.errors[1].body, "Could not reach Wallhaven", "with the actual reason")
  T.advance(HOUR + 130)
  T.eq(#T.requests, 4, "back on the normal schedule")
  T.eq(#T.errors, 1, "and not nagging")
end)

T.test("a retry that succeeds goes straight back to the normal interval, silently", function()
  boot(exact({ auto_rotate_start_delay = 1, rotate_modes = { "random" } }))
  T.advance(61)
  T.eq(changes(), 0, "first attempt failed")
  T.route("sorting=random", function()
    return T.ok(T.listing("rtr", 24, 1))
  end)
  T.advance(302)
  T.eq(changes(), 1, "the retry worked")
  T.eq(#T.errors + #T.notes, 0, "no notifications either way")
  T.advance(HOUR - 5)
  T.eq(changes(), 1, "full interval from the successful change")
  T.advance(10)
  T.eq(changes(), 2, "then the next one")
end)

T.test("an automatic change that comes due during another operation waits instead of colliding", function()
  standardRoutes()
  boot(exact({ auto_rotate_start_delay = 1 }))
  T.stall = true
  onIpc("rotate", nil) -- hangs, so the service stays busy
  T.flush()
  local requests = #T.requests
  T.advance(61)
  T.eq(#T.requests, requests, "no second request while busy")
  T.check(T.interval >= 29000 and T.interval <= 31000, "checks again in 30 seconds, got " .. tostring(T.interval))
end)

T.test("turning auto rotate off and on again reschedules; unrelated settings leave the countdown alone", function()
  standardRoutes()
  boot(exact({ auto_rotate_start_delay = 0 }))
  local due = T.tickDueMs
  T.advance(600) -- ten minutes into the countdown
  T.config.cat_anime = false
  onConfigChanged()
  T.eq(T.tickDueMs, due, "an unrelated setting does not restart the countdown")
  T.config.auto_rotate = false
  onConfigChanged()
  T.eq(T.interval, 2 * HOUR * 1000, "off: nothing scheduled")
  T.advance(5 * HOUR)
  T.eq(changes(), 0, "stays off")
  T.config.auto_rotate = true
  T.config.auto_rotate_minutes = 10
  onConfigChanged()
  T.advance(595)
  T.eq(changes(), 0, "new interval counts from now")
  T.advance(10)
  T.eq(changes(), 1, "and fires")
end)

T.test("`rotate silent` changes the wallpaper without notifications, even when it fails", function()
  standardRoutes()
  boot(exact({ auto_rotate = false }))
  onIpc("rotate", "silent")
  T.flush()
  T.eq(changes(), 1, "rotated")
  T.eq(#T.notes, 0, "no success notification")
  T.routes = {}
  onIpc("rotate", "silent")
  T.flush()
  T.eq(#T.errors, 0, "no error notification")
  T.check(string.find(T.logs[#T.logs], "Could not reach Wallhaven", 1, true) ~= nil, "but it is logged")
  onIpc("rotate", nil)
  T.flush()
  T.eq(#T.errors, 1, "a normal rotate still reports")
end)

T.test("the host ignores an interval it already has, so the plugin nudges it to restart the countdown", function()
  standardRoutes()
  boot(exact({ auto_rotate_start_delay = 0, auto_rotate_minutes = 60 }))
  T.advance(600)
  onIpc("rotate", "") -- a manual change asks for the same 60 minute wait again
  T.flush()
  T.eq(changes(), 1, "manual change")
  T.advance(3601)
  T.eq(changes(), 2, "the next automatic change arrives an hour after the manual one")
  T.eq(T.ticks, 1, "with exactly one wake-up for it (a stale countdown would add a useless one)")
end)

T.test("the timer starts at one second before the script runs; the first interval replaces it", function()
  standardRoutes()
  T.load_service()
  T.flush()
  T.check(T.interval > 1000, "the script set its own interval, got " .. tostring(T.interval))
  T.eq(T.ticks, 0, "no tick was needed to get there")
end)

print("-- host calling conventions")

T.test("commands accept the host's empty-string payload as 'no argument'", function()
  standardRoutes()
  boot({ auto_rotate = false })
  onIpc("rotate", "")
  T.flush()
  T.eq(changes(), 1, "rotate with an empty payload")
  onIpc("favorite", "")
  T.flush()
  T.eq(#T.listFiles(FAV), 1, "favorite saves the active wallpaper")
  onIpc("top", "")
  T.flush()
  T.check(string.find(T.requests[#T.requests].url, "topRange=1M", 1, true), "top falls back to the configured range")
  onIpc("random", "   ")
  T.flush()
  T.check(string.find(T.requests[#T.requests].url, "q=%w"), "random picks a search term instead of searching for blanks")
  T.eq(#T.errors, 0, "no errors")
end)

T.finish()
