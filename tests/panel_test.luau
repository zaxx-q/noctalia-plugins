-- Panel behaviour: thumbnails only, lazy loading, keyboard, search, history tab.

local FAV = "/home/u/.local/share/drift/favorites"
local WALLS = "/home/u/.cache/drift/wallpapers"
local THUMBS = "/home/u/.cache/drift/thumbs"
local DATA = "/data/plugin"
local PAGE = 12
local COLUMNS = 4

local function makeFavorites(n, withThumbs)
  T.mkdirs(FAV)
  T.mkdirs(THUMBS)
  for i = 1, n do
    local id = string.format("fav%03d", i)
    T.put(FAV .. "/wallhaven-" .. id .. ".jpg", "FULLSIZE-" .. id, 1_000_000 + i)
    if withThumbs then
      T.put(THUMBS .. "/wallhaven-" .. id .. ".jpg", "THUMB")
    end
  end
end

local function openPanel(opts)
  opts = opts or {}
  if not opts.noService then
    T.load_service()
    T.flush()
  end
  T.load_panel()
  T.flush()
  onOpen({})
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

local function cards()
  local out = {}
  T.walk(T.tree, function(n)
    if n.props.key ~= nil and string.sub(n.props.key, 1, 5) == "card:" then
      table.insert(out, n)
    end
  end)
  return out
end

local function preview(card)
  return card.children[1]
end

local function cursorCardKey()
  for _, c in ipairs(cards()) do
    if preview(c).props.borderWidth == 3 then
      return c.props.key
    end
  end
  return nil
end

local function buttonWithText(prefix)
  for _, b in ipairs(T.collect("button")) do
    if b.props.text ~= nil and string.sub(b.props.text, 1, #prefix) == prefix then
      return b
    end
  end
  return nil
end

local function buttonWithGlyph(glyph)
  for _, b in ipairs(T.collect("button")) do
    if b.props.glyph == glyph then
      return b
    end
  end
  error("button not found: " .. glyph)
end

local function buttonInCard(card, glyph)
  for _, b in ipairs(card.children[2].children) do
    if b.kind == "button" and b.props.glyph == glyph then
      return b
    end
  end
  return nil
end

-- The host calls onKey(chord, pressed, repeated) with real booleans (plugin_api.h /
-- plugin_panel.cpp). This used to pass the string "true", copying a wrong assumption from
-- the typedefs, which is how a completely dead keyboard passed every test.
local function key(chord)
  onKey(chord, true, false)
  T.flush()
end

local function lastCmd()
  return T.stateVals["drift.cmd"]
end

local function labelTexts()
  local out = {}
  for _, l in ipairs(T.collect("label")) do
    table.insert(out, l.props.text)
  end
  return table.concat(out, " | ")
end

print("-- the thumbnail guarantee")

T.test("only thumbnail files reach ui.image; full-size files are never referenced by the UI", function()
  makeFavorites(5, true)
  for i = 6, 8 do
    T.put(string.format("%s/wallhaven-fav%03d.jpg", FAV, i), "FULLSIZE", 1_000_000 + i)
  end
  T.load_service()
  T.flush()
  T.load_panel()
  T.flush()
  onOpen({}) -- deliberately not flushed: this is the very first render
  local images = T.collect("image")
  T.eq(#images, 5, "five thumbnails ready at first render")
  T.eq(#T.collect("glyph"), 3, "three placeholders for the ones still loading")
  for _, img in ipairs(images) do
    T.check(string.sub(img.props.path, 1, #THUMBS) == THUMBS, "image path is a thumbnail: " .. img.props.path)
    T.check(not string.find(img.props.path, FAV, 1, true), "not a favorite file")
    T.check(not string.find(img.props.path, WALLS, 1, true), "not a cached wallpaper")
  end
  -- Nothing else in the tree may mention a full-size file either.
  T.walk(T.tree, function(n)
    for k, v in pairs(n.props) do
      if type(v) == "string" then
        T.check(not string.find(v, FAV .. "/wallhaven", 1, true), "prop " .. k .. " leaks a full-size path")
        T.check(not string.find(v, WALLS, 1, true), "prop " .. k .. " leaks a cached wallpaper path")
      end
    end
  end)
  -- The three without a thumbnail are fetched in the background, from the CDN.
  T.flush()
  T.eq(#T.collect("image"), 8, "all eight drawn after the thumbnails arrived")
  for _, d in ipairs(T.downloads) do
    T.check(not string.find(d.url, "/full/", 1, true), "drawing thumbnails never downloads a full-size image: " .. d.url)
  end
  T.check(string.find(T.downloads[1].url, "https://th.wallhaven.cc/lg/", 1, true) ~= nil, "derived CDN URL used")
  T.eq(#T.trProblems, 0, table.concat(T.trProblems, ";"))
end)

T.test("the panel writes nothing except thumbnails", function()
  makeFavorites(6, false)
  local before = {}
  for p in pairs(T.files) do
    before[p] = true
  end
  openPanel()
  for p in pairs(T.files) do
    if not before[p] then
      T.check(string.sub(p, 1, #THUMBS) == THUMBS or string.sub(p, 1, #DATA) == DATA, "unexpected new file: " .. p)
    end
  end
  for p in pairs(before) do
    T.check(T.files[p] ~= nil, "panel deleted " .. p)
  end
end)

T.test("thumbnails are fetched lazily, only for the visible page", function()
  makeFavorites(30, false)
  openPanel()
  local n = 0
  for _, d in ipairs(T.downloads) do
    if string.find(d.url, "th.wallhaven.cc", 1, true) then
      n += 1
    end
  end
  T.eq(n, PAGE, "one page of thumbnails, not all 30")
  for _ = 1, 3 do
    key("down")
  end
  n = 0
  for _, d in ipairs(T.downloads) do
    if string.find(d.url, "th.wallhaven.cc", 1, true) then
      n += 1
    end
  end
  T.eq(n, PAGE * 2, "the next page is fetched only when it is reached")
end)

T.test("CDN failure falls back to local generation that shrinks while decoding", function()
  makeFavorites(2, false)
  T.failDownload["th.wallhaven.cc"] = true
  T.available["vipsthumbnail"] = true
  openPanel()
  local cmd
  for _, c in ipairs(T.commands) do
    if c[1] == "vipsthumbnail" then
      cmd = c
      break
    end
  end
  T.check(cmd ~= nil, "vipsthumbnail used")
  T.check(string.find(cmd[2], FAV, 1, true) == 1, "reads the favorite file")
  local joined = table.concat(cmd, " ")
  T.check(string.find(joined, "--size 300x200", 1, true) ~= nil, "bounded output size")
  T.eq(#T.collect("image"), 2, "thumbnails produced locally and shown")
  -- Both CDN sizes were tried before falling back.
  local lg, small = false, false
  for _, d in ipairs(T.downloads) do
    lg = lg or string.find(d.url, "/lg/", 1, true) ~= nil
    small = small or string.find(d.url, "/small/", 1, true) ~= nil
  end
  T.check(lg and small, "tried lg then small before generating locally")
end)

T.test("ImageMagick is used when libvips is missing; with no tool the placeholder stays and nothing loops", function()
  makeFavorites(1, false)
  T.failDownload["th.wallhaven.cc"] = true
  T.available["convert"] = true
  openPanel()
  local used
  for _, c in ipairs(T.commands) do
    if c[1] == "convert" then
      used = c
    end
  end
  T.check(used ~= nil, "convert used")
  local defineAt
  for i, a in ipairs(used) do
    if a == "-define" then
      defineAt = i
    end
  end
  T.check(defineAt ~= nil and used[defineAt + 1] == "jpeg:size=600x400", "JPEG shrink-on-load hint passed as -define jpeg:size=...")
  T.check(defineAt < 3, "given before the input file so the decoder honours it")
  T.check(used[4]:find("[0]", 1, true) ~= nil, "first frame only")

  T.reset()
  makeFavorites(1, false)
  T.failDownload["th.wallhaven.cc"] = true
  openPanel()
  T.eq(#T.collect("image"), 0, "no image without any thumbnail source")
  T.check(#T.collect("glyph") > 0, "placeholder glyph shown instead")
  local downloads = #T.downloads
  key("down")
  key("up")
  T.eq(#T.downloads, downloads, "a failed thumbnail is not retried on every render")
end)

print("-- browsing")

T.test("keyboard moves the cursor across rows and pages and reveals the selected card", function()
  makeFavorites(30, true)
  openPanel()
  T.eq(#cards(), PAGE, "one page of cards")
  local scroll = T.collect("scroll")[1]
  T.eq(cursorCardKey(), "card:f:fav030", "starts on the newest favorite")
  T.eq(scroll.props.revealKey, "card:f:fav030", "reveals it")

  key("right")
  T.eq(cursorCardKey(), "card:f:fav029", "right moves one")
  key("down")
  T.eq(cursorCardKey(), "card:f:fav025", "down moves one row")
  key("left")
  key("left")
  key("left")
  T.eq(cursorCardKey(), "card:f:fav028", "left clamps nothing here but moves back")

  T.reset()
  makeFavorites(30, true)
  openPanel()
  key("left")
  T.eq(cursorCardKey(), "card:f:fav030", "left at the start stays put")
  for _ = 1, 3 do
    key("down")
  end
  T.eq(cursorCardKey(), "card:f:fav018", "three rows down is item 13: on page 2")
  T.eq(T.collect("scroll")[1].props.revealKey, "card:f:fav018", "reveal follows the cursor")
  T.check(string.find(labelTexts(), "Page 2 of 3", 1, true) ~= nil, "footer shows page 2: " .. labelTexts())
  for _ = 1, 20 do
    key("down")
  end
  T.eq(cursorCardKey(), "card:f:fav001", "clamps at the last item")
  onKey("down", false, false)
  T.eq(cursorCardKey(), "card:f:fav001", "key release ignored")
end)

T.test("keys work with the argument types the host really passes", function()
  makeFavorites(30, true)
  openPanel()
  T.eq(cursorCardKey(), "card:f:fav030", "start")
  onKey("right", true, false)
  T.eq(cursorCardKey(), "card:f:fav029", "a press moves (boolean true)")
  onKey("right", false, false)
  T.eq(cursorCardKey(), "card:f:fav029", "the matching release does nothing")
  onKey("right", true, true)
  T.eq(cursorCardKey(), "card:f:fav028", "a held-key repeat (plugin API 57+) moves too")
  onKey("right", "true")
  T.eq(cursorCardKey(), "card:f:fav027", "the string form is tolerated")
  onKey("right", "false")
  T.eq(cursorCardKey(), "card:f:fav027", "and so is its release")
  onKey("not_a_declared_chord", true, false)
  T.eq(cursorCardKey(), "card:f:fav027", "anything else is ignored")
end)

T.test("Tab and Shift+Tab step through the wallpapers and wrap around", function()
  makeFavorites(5, true)
  openPanel()
  T.eq(cursorCardKey(), "card:f:fav005", "first")
  key("tab")
  T.eq(cursorCardKey(), "card:f:fav004", "Tab: next")
  key("shift+iso_left_tab")
  T.eq(cursorCardKey(), "card:f:fav005", "Shift+Tab: previous")
  key("shift+iso_left_tab")
  T.eq(cursorCardKey(), "card:f:fav001", "Shift+Tab from the first wraps to the last")
  key("tab")
  T.eq(cursorCardKey(), "card:f:fav005", "Tab from the last wraps to the first")
end)

T.test("Page Up/Down jump a page, Home/End the ends, and all of them clamp", function()
  makeFavorites(30, true)
  openPanel()
  key("page_down")
  T.eq(cursorCardKey(), "card:f:fav018", "a page down is 12 items")
  T.check(string.find(labelTexts(), "Page 2 of 3", 1, true) ~= nil, "now on page 2")
  key("page_down")
  key("page_down")
  T.eq(cursorCardKey(), "card:f:fav001", "clamps at the last item")
  key("page_up")
  T.eq(cursorCardKey(), "card:f:fav013", "a page up")
  key("home")
  T.eq(cursorCardKey(), "card:f:fav030", "Home: first")
  key("page_up")
  T.eq(cursorCardKey(), "card:f:fav030", "Page Up at the start stays put")
  key("end")
  T.eq(cursorCardKey(), "card:f:fav001", "End: last")
end)

T.test("Ctrl+Tab switches between Favorites and History, even when the list is empty", function()
  openPanel()
  T.check(buttonWithText("Favorites (0)").props.variant == "primary", "starts on Favorites")
  key("ctrl+tab")
  T.check(buttonWithText("History").props.variant == "primary", "now History")
  T.check(buttonWithText("Favorites").props.variant == "ghost", "and Favorites is no longer highlighted")
  key("ctrl+shift+iso_left_tab")
  T.check(buttonWithText("Favorites").props.variant == "primary", "back again with the reverse chord")
  key("ctrl+tab")
  key("ctrl+tab")
  T.check(buttonWithText("Favorites").props.variant == "primary", "it toggles")
end)

T.test("switching tabs from the keyboard resets the cursor and any pending delete", function()
  makeFavorites(5, true)
  openPanel()
  key("right")
  key("del") -- arms the confirmation on the second favorite
  T.check(buttonInCard(cards()[2], "trash").props.selected, "armed")
  key("ctrl+tab")
  key("ctrl+tab")
  T.eq(cursorCardKey(), "card:f:fav005", "cursor back at the start")
  T.check(not buttonInCard(cards()[2], "trash").props.selected, "the confirmation did not survive")
  T.check(lastCmd() == nil, "and nothing was deleted")
end)

T.test("numpad Enter applies like Enter", function()
  makeFavorites(3, true)
  openPanel()
  key("kp_enter")
  T.eq(lastCmd().name, "apply-favorite", "command sent")
  T.eq(lastCmd().arg, "fav003", "for the selected favorite")
  T.check(T.closed, "panel closed")
end)

T.test("Enter applies the selected favorite and closes the panel", function()
  makeFavorites(3, true)
  openPanel()
  key("right")
  key("return")
  T.eq(lastCmd().name, "apply-favorite", "command")
  T.eq(lastCmd().arg, "fav002", "selected item")
  T.check(T.closed, "panel closed")
  T.flush()
  T.eq(T.wallpaperCalls[1].path, FAV .. "/wallhaven-fav002.jpg", "service applied the favorite in place")
end)

T.test("clicking a tile applies it too", function()
  makeFavorites(3, true)
  openPanel()
  local card = cards()[3]
  preview(card).props.onClick()
  T.flush()
  T.eq(lastCmd().arg, "fav001", "third card is the oldest favorite")
  T.check(T.closed, "closed")
end)

T.test("search filters by id and shows a message when nothing matches", function()
  makeFavorites(30, true)
  openPanel()
  local input = T.collect("input")[1]
  input.props.onChange("fav01")
  T.eq(#cards(), 10, "fav010..fav019")
  T.eq(cursorCardKey(), "card:f:fav019", "cursor reset to the first match")
  input.props.onChange("zzzz")
  T.eq(#cards(), 0, "no cards")
  T.check(string.find(labelTexts(), "Nothing matches", 1, true) ~= nil, "message")
  input.props.onChange("")
  T.eq(#cards(), PAGE, "clearing the filter restores the list")
end)

T.test("pagination buttons move by a page", function()
  makeFavorites(30, true)
  openPanel()
  buttonWithGlyph("chevron-right").props.onClick()
  T.eq(cursorCardKey(), "card:f:fav018", "same offset on the next page")
  T.check(string.find(labelTexts(), "Page 2 of 3 · 30 items", 1, true) ~= nil, "label")
end)

print("-- removing favorites")

T.test("removing a favorite needs a second Delete, and only with an empty filter", function()
  makeFavorites(5, true)
  openPanel()
  key("del")
  T.check(lastCmd() == nil, "first Delete only arms the confirmation")
  local trash = buttonInCard(cards()[1], "trash")
  T.eq(trash.props.tooltip, "Click again to delete", "the card says so")
  T.eq(trash.props.selected, true, "and the button is highlighted")
  key("right")
  T.eq(buttonInCard(cards()[1], "trash").props.selected, false, "moving away cancels it")
  key("left")
  key("del")
  key("del")
  T.eq(lastCmd().name, "unfavorite", "second Delete confirms")
  T.eq(lastCmd().arg, "fav005", "the right favorite")
  T.check(T.files[FAV .. "/wallhaven-fav005.jpg"] == nil, "service deleted it")
  T.check(buttonWithText("Favorites (4)") ~= nil, "panel reloaded: " .. labelTexts())
end)

T.test("clicking the trash button also asks twice; Delete is inert while a filter is typed", function()
  makeFavorites(3, true)
  openPanel()
  buttonInCard(cards()[1], "trash").props.onClick()
  T.check(lastCmd() == nil, "armed")
  buttonInCard(cards()[1], "trash").props.onClick()
  T.eq(lastCmd().name, "unfavorite", "confirmed")

  T.reset()
  makeFavorites(3, true)
  openPanel()
  T.collect("input")[1].props.onChange("fav")
  key("del")
  key("del")
  T.check(lastCmd() == nil, "Delete does nothing while typing a filter")
end)

print("-- history tab")

T.test("history tab shows newest first with the current one marked, and acts through the service", function()
  standardRoutes()
  T.load_service()
  T.flush()
  for _ = 1, 3 do
    onIpc("rotate", nil)
    T.flush()
  end
  local ids = {}
  local h = noctalia.json.decode(T.files[DATA .. "/history.json"].data)
  for i, e in ipairs(h.entries) do
    ids[i] = e.id
  end
  openPanel({ noService = true })
  buttonWithText("History").props.onClick()
  local list = cards()
  T.eq(#list, 3, "three cards")
  T.eq(list[1].props.key, "card:h:3", "newest first")
  T.eq(#T.collect("image"), 3, "thumbnails already there: the service fetched them when applying")

  local marks = 0
  for _, g in ipairs(T.collect("glyph")) do
    if g.props.name == "circle-check" then
      marks += 1
    end
  end
  T.eq(marks, 1, "exactly one current marker")

  buttonInCard(list[2], "heart").props.onClick()
  T.eq(lastCmd().name, "favorite-toggle", "heart toggles through the service")
  T.eq(lastCmd().arg, ids[2], "for that wallpaper")
  buttonInCard(list[3], "ban").props.onClick()
  T.eq(lastCmd().name, "blacklist", "ban")
  T.eq(lastCmd().arg, ids[1], "the right id")
  T.flush()
  preview(list[3]).props.onClick()
  T.eq(lastCmd().name, "apply-history", "click restores")
  T.eq(lastCmd().arg, "1", "history index, not id")
  T.check(T.closed, "closed")
  T.eq(#T.trProblems, 0, table.concat(T.trProblems, ";"))
end)

T.test("the open panel updates live when the service changes something", function()
  standardRoutes()
  makeFavorites(2, true)
  openPanel()
  buttonWithText("History").props.onClick()
  T.eq(#cards(), 0, "empty history")
  local renders = T.renders
  onIpc("rotate", nil)
  T.flush()
  T.check(T.renders > renders, "re-rendered by the status change")
  T.eq(#cards(), 1, "new history entry appears")
  T.eq(#T.collect("image"), 1, "with its thumbnail")
end)

T.test("paging an empty tab keeps the first wallpaper selectable when it arrives", function()
  standardRoutes()
  openPanel()
  buttonWithText("History").props.onClick()
  buttonWithGlyph("chevron-right").props.onClick()
  T.check(string.find(labelTexts(), "Page 1 of 1 · 0 items", 1, true) ~= nil, "empty history stays on page one")

  onIpc("rotate", nil)
  T.flush()
  T.eq(cursorCardKey(), "card:h:1", "first history entry is selected")
  key("return")
  T.eq(lastCmd().name, "apply-history", "Enter restores it")
  T.eq(lastCmd().arg, "1", "the first history entry")
end)

T.test("a heart toggled from history shows up on the card after the service responds", function()
  standardRoutes()
  openPanel()
  onIpc("rotate", nil)
  T.flush()
  buttonWithText("History").props.onClick()
  local heart = buttonInCard(cards()[1], "heart")
  T.eq(heart.props.selected, false, "not a favorite yet")
  heart.props.onClick()
  T.flush()
  T.eq(buttonInCard(cards()[1], "heart").props.selected, true, "now selected")
  T.check(buttonWithText("Favorites (1)") ~= nil, "tab count updated")
end)

print("-- states")

T.test("empty favorites and a missing service are explained", function()
  openPanel()
  T.check(string.find(labelTexts(), "No favorites yet", 1, true) ~= nil, labelTexts())
  T.reset()
  openPanel({ noService = true })
  T.check(string.find(labelTexts(), "service is not running", 1, true) ~= nil, labelTexts())
end)

T.test("thumbnails that finish after the panel was closed do not trigger rendering", function()
  makeFavorites(4, false)
  T.load_service()
  T.flush()
  T.load_panel()
  T.flush()
  onOpen({}) -- thumbnails requested, none delivered yet
  onClose()
  local renders = T.renders
  T.flush()
  T.eq(T.renders, renders, "no rendering for a closed panel")
  T.check(T.files[THUMBS .. "/wallhaven-fav001.jpg"] ~= nil, "the thumbnails were still cached for next time")
  onOpen({})
  T.eq(#T.collect("image"), 4, "and are shown instantly when it reopens")
end)

T.test("a closed panel does not render", function()
  makeFavorites(3, true)
  standardRoutes()
  openPanel()
  onClose()
  local renders = T.renders
  onIpc("rotate", nil)
  T.flush()
  T.eq(T.renders, renders, "no rendering while closed")
  onOpen({})
  T.check(T.renders > renders, "renders again when reopened")
end)

T.finish()
