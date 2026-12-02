-- Unit tests for the pure modules.

local Util = T.module("lib/util")
local Config = T.module("lib/config")
local Wallhaven = T.module("lib/wallhaven")
local History = T.module("lib/history")

print("-- harness self-check")

T.test("the fake UI rejects misspelled props, so a typo in the panel cannot slip through", function()
  T.check(T.uiSchema ~= nil, "schema was generated from noctalia.d.luau")
  T.check(pcall(ui.label, { text = "ok", color = "primary" }), "a valid prop passes")
  local ok, err = pcall(ui.label, { text = "x", colour = "primary" })
  T.check(not ok and string.find(tostring(err), "unknown prop 'colour'", 1, true) ~= nil, "typo rejected: " .. tostring(err))
  ok = pcall(ui.glyph, { nme = "x" })
  T.check(not ok, "glyph typo rejected")
  ok = pcall(ui.button, { glyph = "x", variant = "ghost", controlSize = "sm", selected = true, tooltip = "t" })
  T.check(ok, "every button prop the panel relies on exists")
end)

print("-- util")

T.test("ids are validated before they can reach a path, URL or command", function()
  T.check(Util.isSafeId("94x38z"), "normal id")
  T.check(Util.isSafeId("a-b_c9"), "dash and underscore")
  for _, bad in ipairs({ "", "ab", "../../etc/passwd", "a b c", "a/b/c", "x;rm -rf", "abc\n", string.rep("a", 40) }) do
    T.check(not Util.isSafeId(bad), "rejects " .. bad)
  end
  T.check(not Util.isSafeId(nil), "nil")
  T.check(not Util.isSafeId(123456), "number")
end)

T.test("wallhaven file names parse to id and extension", function()
  local id, ext = Util.parseWallhavenFile("/x/y/wallhaven-94x38z.JPG")
  T.eq(id, "94x38z", "id")
  T.eq(ext, "jpg", "ext lowercased")
  T.eq(Util.parseWallhavenFile("/x/sunset.jpg"), nil, "other names")
  T.eq(Util.parseWallhavenFile("/x/wallhaven-../x.jpg"), nil, "traversal")
  T.eq(Util.parseWallhavenFile("wallhaven-abc123.jpg.part"), nil, "partial downloads")
end)

T.test("parseIdArg accepts ids, page URLs and file names", function()
  T.eq(Util.parseIdArg("94x38z"), "94x38z", "bare")
  T.eq(Util.parseIdArg("  94x38z  "), "94x38z", "trimmed")
  T.eq(Util.parseIdArg("https://wallhaven.cc/w/94x38z"), "94x38z", "page URL")
  T.eq(Util.parseIdArg("https://wallhaven.cc/w/94x38z?x=1"), "94x38z", "with query")
  T.eq(Util.parseIdArg("wallhaven-94x38z.png"), "94x38z", "file name")
  T.eq(Util.parseIdArg("nope nope"), nil, "garbage")
  T.eq(Util.parseIdArg(nil), nil, "nil")
  T.eq(Util.parseIdArg(""), nil, "empty")
end)

T.test("URL builders", function()
  T.eq(Util.fullUrl("94x38z", "png"), "https://w.wallhaven.cc/full/94/wallhaven-94x38z.png", "full")
  T.eq(Util.pageUrl("94x38z"), "https://wallhaven.cc/w/94x38z", "page")
  local t = Util.derivedThumbUrls("94x38z")
  T.eq(t[1], "https://th.wallhaven.cc/lg/94/94x38z.jpg", "large first")
  T.eq(t[2], "https://th.wallhaven.cc/small/94/94x38z.jpg", "small second")
  T.eq(Util.extFor("image/png", "x.jpg"), "png", "type wins")
  T.eq(Util.extFor(nil, "https://h/x/a.JPEG"), "jpg", "jpeg normalised")
  T.eq(Util.extFor(nil, "https://h/x/a.webp"), "webp", "webp")
  T.eq(Util.extFor(nil, "https://h/x/a.exe"), "jpg", "unknown falls back")
  T.eq(Util.join("/a/b/", "c"), "/a/b/c", "join")
end)

T.test("JSON files are written atomically and read back; a missing directory fails cleanly", function()
  T.mkdirs("/data/plugin")
  T.check(Util.writeJson("/data/plugin/x.json", { a = 1, b = { "x", "y" } }), "write ok")
  T.check(T.files["/data/plugin/x.json.tmp"] == nil, "no temp file left behind")
  local back = Util.readJson("/data/plugin/x.json")
  T.eq(back.a, 1, "value")
  T.eq(back.b[2], "y", "nested")
  T.check(not Util.writeJson("/nowhere/x.json", {}), "failure reported")
  T.eq(Util.readJson("/data/plugin/missing.json"), nil, "missing -> nil")
  T.put("/data/plugin/bad.json", "{not json")
  T.eq(Util.readJson("/data/plugin/bad.json"), nil, "corrupt -> nil")
end)

print("-- config")

local function load(values)
  return Config.load(function(k)
    return values[k]
  end)
end

T.test("config defaults", function()
  local c = load({})
  T.eq(c.categories, "110", "general+anime")
  T.eq(c.purity, "100", "sfw")
  T.eq(#c.searchTerms, 12, "default terms")
  T.eq(table.concat(c.modes, ","), "random,top,hot", "modes")
  T.eq(c.topRange, "1M", "range")
  T.eq(c.pages, 5, "pages")
  T.eq(c.cacheKeep, 150, "cache keep")
  T.eq(c.notifications, "all", "notifications")
  T.eq(c.applyTo, "all", "apply to")
  T.eq(c.autoRotateMinutes, 60, "auto rotate every hour")
  T.eq(c.autoStartDelay, 2, "first change 2 minutes after start")
  T.eq(c.autoJitter, 2, "up to 2 minutes of random delay")
end)

T.test("auto rotate settings: off switch, clamping and bad values", function()
  T.eq(load({ auto_rotate = false }).autoRotateMinutes, 0, "off means 0, whatever the interval says")
  T.eq(load({ auto_rotate = false, auto_rotate_minutes = 30 }).autoRotateMinutes, 0, "off wins over the interval")
  T.eq(load({ auto_rotate_minutes = 30 }).autoRotateMinutes, 30, "interval used")
  T.eq(load({ auto_rotate_minutes = 0 }).autoRotateMinutes, 1, "an interval below 1 is raised to 1, not treated as off")
  T.eq(load({ auto_rotate_minutes = 99999 }).autoRotateMinutes, 1440, "capped at a day")
  T.eq(load({ auto_rotate_minutes = "soon" }).autoRotateMinutes, 60, "non-number falls back to the default")
  T.eq(load({ auto_rotate = "yes" }).autoRotateMinutes, 60, "non-boolean switch falls back to on")
  T.eq(load({ auto_rotate_start_delay = -5 }).autoStartDelay, 0, "negative delay")
  T.eq(load({ auto_rotate_start_delay = 0 }).autoStartDelay, 0, "zero is allowed: it skips the early change")
  T.eq(load({ auto_rotate_jitter = 5000 }).autoJitter, 120, "jitter capped")
end)

T.test("config clamps and sanitises hostile or malformed values", function()
  local c = load({ pages = 999, history_keep = 1, cache_keep = -5, top_range = "1y; drop", notifications = "loud", apply_to = "mars", min_resolution = "big", ratios = "16x9 ;; x9, 21x9" })
  T.eq(c.pages, 10, "pages clamped")
  T.eq(c.historyKeep, 10, "history floor")
  T.eq(c.cacheKeep, 0, "cache floor")
  T.eq(c.topRange, "1M", "invalid range")
  T.eq(c.notifications, "all", "invalid mode")
  T.eq(c.applyTo, "all", "invalid target")
  T.eq(c.minResolution, "", "invalid resolution")
  T.eq(c.ratios, "16x9,21x9", "ratios filtered")
end)

T.test("modes: validated, weighted, collection joins by default only when configured", function()
  T.eq(table.concat(load({ rotate_modes = { "HOT", "bogus", " top " } }).modes, ","), "hot,top", "case and junk")
  T.eq(table.concat(load({ rotate_modes = { "bogus" } }).modes, ","), "random,top,hot", "all invalid -> default")
  T.eq(table.concat(load({ rotate_collections = { "Art" } }).modes, ","), "random,top,hot,collection", "collection added")
  T.eq(table.concat(load({ rotate_modes = { "random" }, rotate_collections = { "Art" } }).modes, ","), "random", "explicit modes respected")
end)

T.test("purity and categories never end up empty; NSFW needs a key", function()
  local c = load({ purity_sfw = false, purity_nsfw = true })
  T.eq(c.purity, "100", "nsfw without key is dropped, sfw restored")
  c = load({ purity_sfw = false, purity_nsfw = true, api_key = "k" })
  T.eq(c.purity, "001", "nsfw with key")
  c = load({ cat_general = false, cat_anime = false, cat_people = false })
  T.eq(c.categories, "100", "general restored")
  c = load({ api_key = "  spaced  " })
  T.eq(c.apiKey, "spaced", "key trimmed")
end)

T.test("directories default to drift's own and honour overrides", function()
  local d = Config.dirs(load({}))
  T.eq(d.favorites, "/home/u/.local/share/drift/favorites", "favorites")
  T.eq(d.wallpapers, "/home/u/.cache/drift/wallpapers", "wallpapers")
  T.eq(d.thumbs, "/home/u/.cache/drift/thumbs", "thumbs")
  T.eq(d.data, "/data/plugin", "data")
  d = Config.dirs(load({ favorites_dir = "~/Pictures/favs", cache_dir = "~/walls" }))
  T.eq(d.favorites, "/home/u/Pictures/favs", "favorites override expands ~")
  T.eq(d.wallpapers, "/home/u/walls/wallpapers", "cache override")
  T.eq(d.thumbs, "/home/u/walls/thumbs", "thumbs follow the cache folder")
end)

print("-- wallhaven")

T.test("search URLs", function()
  local cfg = load({ min_resolution = "1920x1080", ratios = "16x9" })
  local url = Wallhaven.searchUrl(cfg, { sorting = "toplist", topRange = "1w", q = "neon & rain", page = 3 })
  T.eq(url, "https://wallhaven.cc/api/v1/search?categories=110&purity=100&sorting=toplist&order=desc&topRange=1w&q=neon%20%26%20rain&atleast=1920x1080&ratios=16x9&page=3", "full URL")
  url = Wallhaven.searchUrl(load({}), { sorting = "hot" })
  T.check(not string.find(url, "topRange", 1, true), "no range for non-toplist")
  T.check(not string.find(url, "q=", 1, true), "no empty query")
  T.eq(Wallhaven.collectionUrl(load({ username = "a b" }), 15, 2), "https://wallhaven.cc/api/v1/collections/a%20b/15?purity=100&page=2", "collection")
end)

T.test("normalize rejects unsafe or incomplete wallpapers", function()
  T.check(Wallhaven.normalize(T.wallpaper("abc123")) ~= nil, "good")
  T.eq(Wallhaven.normalize({ id = "../x", path = "https://a/b.jpg" }), nil, "unsafe id")
  T.eq(Wallhaven.normalize({ id = "abc123", path = "http://a/b.jpg" }), nil, "plain http")
  T.eq(Wallhaven.normalize({ id = "abc123", path = "file:///etc/passwd" }), nil, "file scheme")
  T.eq(Wallhaven.normalize({ id = "abc123" }), nil, "no path")
  T.eq(Wallhaven.normalize("x"), nil, "not a table")
  local item = Wallhaven.normalize({ id = "abc123", path = "https://w.wallhaven.cc/full/ab/wallhaven-abc123.png", thumbs = { large = "javascript:x", small = "https://th.wallhaven.cc/small/ab/abc123.jpg" } })
  T.eq(item.thumb_url, "https://th.wallhaven.cc/small/ab/abc123.jpg", "bad thumb URL skipped")
  T.eq(item.ext, "png", "ext from url")
end)

T.test("listings: items, page count and API error bodies", function()
  local items, last = Wallhaven.parseListing(T.listing("zzz", 3, 7))
  T.eq(#items, 3, "items")
  T.eq(last, 7, "last page")
  local none, _, err = Wallhaven.parseListing('{"error":"Unauthorized"}')
  T.eq(none, nil, "no items")
  T.eq(err, "Unauthorized", "error text")
  _, _, err = Wallhaven.parseListing("garbage")
  T.check(err ~= nil, "garbage reported")
  items, last = Wallhaven.parseListing('{"data":[]}')
  T.eq(#items, 0, "empty data is fine")
  T.eq(last, 1, "default last page")
end)

T.test("pick: blocked are never chosen, recent only as a last resort, current avoided when possible", function()
  local items = { { id = "a00" }, { id = "b00" }, { id = "c00" } }
  for _ = 1, 30 do
    local p = Wallhaven.pick(items, { a00 = true }, {}, false, nil)
    T.check(p.id ~= "a00", "blocked skipped")
  end
  T.eq(Wallhaven.pick(items, {}, { a00 = true, b00 = true, c00 = true }, false, nil), nil, "all recent -> nil")
  for _ = 1, 30 do
    local p = Wallhaven.pick(items, {}, { a00 = true, b00 = true, c00 = true }, true, "b00")
    T.check(p.id ~= "b00", "fallback avoids the current wallpaper")
  end
  T.eq(Wallhaven.pick({ { id = "b00" } }, {}, { b00 = true }, true, "b00").id, "b00", "only choice is still returned")
  T.eq(Wallhaven.pick(items, { a00 = true, b00 = true, c00 = true }, {}, true, nil), nil, "everything blocked -> nil")
  local seen = {}
  for _ = 1, 100 do
    seen[Wallhaven.pick(items, {}, {}, false, nil).id] = true
  end
  T.check(seen.a00 and seen.b00 and seen.c00, "selection is actually random")
end)

print("-- history")

local function entry(id)
  return { id = id, label = "", saved_at = "" }
end

T.test("record, trim, merge and truncate", function()
  local h = History.empty()
  for _, id in ipairs({ "a00", "b00", "c00", "d00" }) do
    History.record(h, entry(id), 3)
  end
  T.eq(#h.entries, 3, "trimmed")
  T.eq(h.entries[1].id, "b00", "oldest dropped")
  T.eq(h.current, 3, "cursor at end")
  History.record(h, { id = "d00", label = "updated", saved_at = "" }, 3)
  T.eq(#h.entries, 3, "same id as newest merges")
  T.eq(h.entries[3].label, "updated", "and replaces it")
  History.setCurrent(h, 1)
  History.record(h, entry("z00"), 3)
  T.eq(#h.entries, 2, "forward history dropped")
  T.eq(h.entries[2].id, "z00", "new entry follows the cursor")
end)

T.test("cursor movement boundaries", function()
  local h = History.empty()
  T.eq(History.previousIndex(h), nil, "empty: no previous")
  T.eq(History.nextIndex(h), nil, "empty: no next")
  T.eq(History.currentEntry(h), nil, "empty: no current")
  History.record(h, entry("a00"), 5)
  T.eq(History.previousIndex(h), nil, "single: no previous")
  History.record(h, entry("b00"), 5)
  T.eq(History.previousIndex(h), 1, "previous")
  T.eq(History.nextIndex(h), nil, "at the end")
  T.check(not History.setCurrent(h, 0), "0 rejected")
  T.check(not History.setCurrent(h, 3), "out of range rejected")
  T.check(History.setCurrent(h, 1), "valid")
  T.eq(History.nextIndex(h), 2, "next")
end)

T.test("sanitize survives corrupt files", function()
  T.eq(#History.sanitize(nil, 10).entries, 0, "nil")
  T.eq(#History.sanitize("junk", 10).entries, 0, "string")
  T.eq(#History.sanitize({ entries = "x" }, 10).entries, 0, "entries wrong type")
  local h = History.sanitize({ current = -4, entries = { { id = "../bad" }, { id = "good1", label = 5 }, "x", { id = "good2", label = "ok" } } }, 10)
  T.eq(#h.entries, 2, "bad entries dropped")
  T.eq(h.entries[1].label, "", "bad label replaced")
  T.eq(h.current, 2, "out-of-range cursor repaired")
  h = History.sanitize({ current = 1, entries = { entry("a00"), entry("b00"), entry("c00") } }, 2)
  T.eq(#h.entries, 2, "trimmed to the limit")
  T.eq(h.current, 1, "cursor kept when valid")
  T.eq(History.recentIds(h, 1).c00, true, "recent ids")
  T.eq(History.recentIds(h, 1).b00, nil, "only the newest")
end)

print("-- favorites")

local Favorites = T.module("lib/favorites")

T.test("favorites listing ignores junk, sorts newest first and survives a missing folder", function()
  T.eq(#Favorites.list("/nope"), 0, "missing folder")
  T.mkdirs("/fav")
  T.mkdirs("/fav/subdir")
  T.put("/fav/wallhaven-old111.jpg", "x", 100)
  T.put("/fav/wallhaven-new222.png", "x", 300)
  T.put("/fav/wallhaven-mid333.webp", "x", 200)
  T.put("/fav/notes.txt", "x", 400)
  T.put("/fav/wallhaven-bad.mp4", "x", 500)
  T.put("/fav/.wallhaven-tmp444.jpg.tmp", "x", 600)
  local list = Favorites.list("/fav")
  T.eq(#list, 3, "only wallhaven images, never a half-copied temp file")
  T.eq(list[1].id .. list[2].id .. list[3].id, "new222mid333old111", "newest first")
  T.eq(list[1].image_url, "https://w.wallhaven.cc/full/ne/wallhaven-new222.png", "derived URL")
  T.eq(Favorites.find("/fav", "mid333"), "/fav/wallhaven-mid333.webp", "find any extension")
  T.eq(Favorites.find("/fav", "zzz999"), nil, "find missing")
  T.check(Favorites.remove("/fav", "new222"), "removed")
  T.check(T.files["/fav/wallhaven-new222.png"] == nil, "gone")
  T.check(not Favorites.remove("/fav", "new222"), "removing twice reports nothing removed")
end)

T.test("saving creates the folder if needed and leaves only the image", function()
  T.mkdirs("/src")
  T.put("/src/wallhaven-sav111.png", "PNG")
  local result
  Favorites.save("/new/favs", { id = "sav111", ext = "png" }, "/src/wallhaven-sav111.png", function(ok, path)
    result = { ok = ok, path = path }
  end)
  T.flush()
  T.check(result.ok, "saved")
  T.eq(result.path, "/new/favs/wallhaven-sav111.png", "keeps the extension")
  T.eq(#T.listFiles("/new/favs"), 1, "one file, no metadata, no leftover temp file")
  result = nil
  Favorites.save("/new/favs", { id = "nof111" }, "/src/missing.jpg", function(ok)
    result = ok
  end)
  T.flush()
  T.eq(result, false, "a missing source is reported")
  T.eq(#T.listFiles("/new/favs"), 1, "and nothing partial is left behind")
end)

print("-- thumbs")


T.test("downloads are capped, de-duplicated, and each waiter is called", function()
  local Thumbs = T.module("lib/thumbs") -- fresh state per test
  T.mkdirs("/t")
  T.stall = true
  local done = {}
  for i = 1, 6 do
    local id = "id" .. i .. "xx"
    Thumbs.ensure({ dir = "/t", id = id, urls = Thumbs.urlsFor(id, nil) }, function(ok)
      done[id] = ok
    end)
  end
  T.eq(#T.downloads, 3, "at most three transfers at once")
  Thumbs.ensure({ dir = "/t", id = "id1xx", urls = Thumbs.urlsFor("id1xx", nil) }, function(ok)
    done.again = ok
  end)
  T.eq(#T.downloads, 3, "a duplicate request starts nothing")
end)

T.test("a finished thumbnail wakes every waiter; existing ones cost nothing", function()
  local Thumbs = T.module("lib/thumbs") -- fresh state per test
  T.mkdirs("/t")
  local calls = 0
  for _ = 1, 3 do
    Thumbs.ensure({ dir = "/t", id = "same123", urls = { "https://th.wallhaven.cc/lg/sa/same123.jpg" } }, function(ok)
      if ok then
        calls += 1
      end
    end)
  end
  T.flush()
  T.eq(calls, 3, "all three callbacks")
  T.eq(#T.downloads, 1, "one download")
  Thumbs.ensure({ dir = "/t", id = "same123", urls = {} }, function(ok)
    calls += 1
  end)
  T.eq(calls, 4, "already present: immediate")
  T.eq(#T.downloads, 1, "no new download")
end)

T.test("API URL is tried first, then the derived ones, and duplicates are removed", function()
  local Thumbs = T.module("lib/thumbs") -- fresh state per test
  local urls = Thumbs.urlsFor("94x38z", "https://th.wallhaven.cc/lg/94/94x38z.jpg")
  T.eq(#urls, 2, "no duplicate of the API URL")
  T.eq(urls[1], "https://th.wallhaven.cc/lg/94/94x38z.jpg", "API first")
  T.eq(urls[2], "https://th.wallhaven.cc/small/94/94x38z.jpg", "then small")
  T.eq(#Thumbs.urlsFor("94x38z", nil), 2, "derived only")
  T.eq(#Thumbs.urlsFor("94x38z", "https://elsewhere/t.jpg"), 3, "unknown API URL plus both derived")
end)

T.test("a failed thumbnail is not retried for five minutes", function()
  local Thumbs = T.module("lib/thumbs") -- fresh state per test
  T.mkdirs("/t")
  T.failDownload["th.wallhaven.cc"] = true
  local result
  Thumbs.ensure({ dir = "/t", id = "fail111", urls = Thumbs.urlsFor("fail111", nil) }, function(ok)
    result = ok
  end)
  T.flush()
  T.eq(result, false, "failed")
  local downloads = #T.downloads
  Thumbs.ensure({ dir = "/t", id = "fail111", urls = Thumbs.urlsFor("fail111", nil) }, function(ok)
    result = ok
  end)
  T.flush()
  T.eq(#T.downloads, downloads, "not retried straight away")
  T.ms += 6 * 60 * 1000
  T.failDownload = {}
  Thumbs.ensure({ dir = "/t", id = "fail111", urls = Thumbs.urlsFor("fail111", nil) }, function(ok)
    result = ok
  end)
  T.flush()
  T.eq(result, true, "retried after the back-off")
end)

T.test("a tool that fails or writes nothing leaves no partial file behind", function()
  local Thumbs = T.module("lib/thumbs") -- fresh state per test
  T.mkdirs("/t")
  T.mkdirs("/src")
  T.put("/src/wallhaven-loc111.jpg", "BIG")
  T.failDownload["th.wallhaven.cc"] = true
  T.available["vipsthumbnail"] = true
  T.failTool = true
  local result
  Thumbs.ensure({ dir = "/t", id = "loc111", urls = Thumbs.urlsFor("loc111", nil), source = "/src/wallhaven-loc111.jpg" }, function(ok)
    result = ok
  end)
  T.flush()
  T.eq(result, false, "reported failure")
  T.eq(#T.listFiles("/t"), 0, "nothing left in the thumbs folder")
end)

T.test("prune keeps referenced thumbnails and ignores other files", function()
  local Thumbs = T.module("lib/thumbs") -- fresh state per test
  T.mkdirs("/t")
  T.put("/t/wallhaven-keep111.jpg")
  T.put("/t/wallhaven-drop222.jpg")
  T.put("/t/readme.txt")
  T.eq(Thumbs.prune("/t", { keep111 = true }), 1, "one removed")
  T.check(T.files["/t/wallhaven-keep111.jpg"] ~= nil, "kept")
  T.check(T.files["/t/wallhaven-drop222.jpg"] == nil, "dropped")
  T.check(T.files["/t/readme.txt"] ~= nil, "unrelated file untouched")
  T.eq(Thumbs.prune("/missing", {}), 0, "missing folder is fine")
end)

T.test("a transfer that never reports back is reclaimed and does not block later thumbnails", function()
  local Thumbs = T.module("lib/thumbs")
  T.mkdirs("/t")
  T.stall = true
  local result = {}
  for i = 1, 3 do
    local id = "hung" .. i .. "xx"
    Thumbs.ensure({ dir = "/t", id = id, urls = { "https://th.wallhaven.cc/lg/hu/" .. id .. ".jpg" } }, function(ok)
      result[id] = ok
    end)
  end
  T.eq(#T.downloads, 3, "all three slots taken by hung transfers")
  local waiting
  Thumbs.ensure({ dir = "/t", id = "later11", urls = { "https://th.wallhaven.cc/lg/la/later11.jpg" } }, function(ok)
    waiting = ok
  end)
  T.eq(#T.downloads, 3, "a fourth has to wait while the slots are busy")
  T.stall = false
  T.ms += 91 * 1000
  Thumbs.ensure({ dir = "/t", id = "later22", urls = { "https://th.wallhaven.cc/lg/la/later22.jpg" } }, nil)
  T.flush()
  T.eq(result.hung1xx, false, "hung transfers reported as failed")
  T.eq(waiting, true, "the waiting thumbnail was fetched once the slots were reclaimed")
  T.check(T.files["/t/wallhaven-later22.jpg"] ~= nil, "and so was the new one")
end)

T.finish()
