--!nonstrict
-- Drift browser: Favorites and History as a thumbnail grid.
--
-- Only small thumbnail files are ever handed to ui.image (see lib/thumbs.luau); the
-- full-size wallpapers are never decoded by the shell. Missing thumbnails are fetched
-- in the background for the current page only, so opening the panel stays cheap.
--
-- All changes go through the service (state key "drift.cmd"); this script only
-- reads files and draws.

local Util = require("./lib/util.luau")
local Config = require("./lib/config.luau")
local History = require("./lib/history.luau")
local Store = require("./lib/store.luau")
local Thumbs = require("./lib/thumbs.luau")
local Favorites = require("./lib/favorites.luau")

local STATUS_KEY = "drift.status"
local CMD_KEY = "drift.cmd"

local PANEL_WIDTH = 920
local PANEL_PADDING = 28
local COLUMNS = 4
local ROWS = 3
local PAGE_SIZE = COLUMNS * ROWS
local COLUMN_GAP = 12
local TILE_RADIUS = 12
local BUTTON = 32

local cfg = nil
local dirs = nil
local isOpen = false

local tab = "favorites" -- "favorites" | "history"
local query = ""
local cursor = 1 -- 1-based index into the filtered list of the active tab
local confirmId = nil -- favorite id waiting for a second Delete / click

local favorites = {}
local history = History.empty()
local status = nil
local lastRev = -1
local thumbOk = {} -- id -> true once the thumbnail file exists
local sendSeq = 0

local function tr(key, vars)
  return noctalia.tr(key, vars)
end

-- ── Layout maths ─────────────────────────────────────────────────────────────

local function cardWidth()
  return math.floor(((PANEL_WIDTH - PANEL_PADDING) - COLUMN_GAP * (COLUMNS - 1)) / COLUMNS)
end

local function thumbHeight()
  return math.floor(cardWidth() * 9 / 16)
end

-- ── Commands ─────────────────────────────────────────────────────────────────

local function send(name, arg)
  sendSeq += 1
  noctalia.state.set(CMD_KEY, {
    name = name,
    arg = arg,
    nonce = tostring(noctalia.nowMs()) .. ":" .. tostring(sendSeq),
    t = os.time(),
  })
end

local function openPage(id)
  noctalia.runAsync({ "xdg-open", Util.pageUrl(id) }, nil, 10000)
end

-- ── Data ─────────────────────────────────────────────────────────────────────

local function reload()
  favorites = Favorites.list(dirs.favorites)
  history = Store.loadHistory(dirs.data, cfg.historyKeep)
end

local function favoriteSet()
  local set = {}
  for _, fav in ipairs(favorites) do
    set[fav.id] = true
  end
  return set
end

local function matches(text)
  if query == "" then
    return true
  end
  return string.find(string.lower(text), string.lower(query), 1, true) ~= nil
end

-- The active tab as a flat list of display items.
local function buildItems()
  local items = {}
  local currentId = status ~= nil and status.currentId or ""
  local favs = favoriteSet()

  if tab == "favorites" then
    for _, fav in ipairs(favorites) do
      if matches(fav.id) then
        table.insert(items, {
          key = "f:" .. fav.id,
          id = fav.id,
          title = fav.id,
          tooltip = fav.id .. " · " .. noctalia.formatTime("%Y-%m-%d", fav.saved_at),
          source = fav.image_path,
          isCurrent = fav.id == currentId,
          isFavorite = true,
        })
      end
    end
  else
    local current = History.currentEntry(history)
    for i = #history.entries, 1, -1 do
      local e = history.entries[i]
      if matches(e.id .. " " .. e.label) then
        local detail = e.label ~= "" and e.label or tr("ui.history_unlabelled")
        if e.resolution ~= nil then
          detail = detail .. " · " .. e.resolution
        end
        table.insert(items, {
          key = "h:" .. i,
          id = e.id,
          index = i,
          title = e.id,
          tooltip = e.id .. " · " .. detail,
          apiThumb = e.thumb_url,
          source = e.image_path,
          isCurrent = current ~= nil and i == history.current,
          isFavorite = favs[e.id] == true,
        })
      end
    end
  end
  return items
end

local function pageOf(index)
  return math.floor((index - 1) / PAGE_SIZE) + 1
end

-- ── Thumbnails ───────────────────────────────────────────────────────────────

local render

-- Queues a fetch for every visible tile that has no thumbnail yet.
local function requestThumbs(visible)
  for _, item in ipairs(visible) do
    if not thumbOk[item.id] then
      if Thumbs.exists(dirs.thumbs, item.id) then
        thumbOk[item.id] = true
      else
        Thumbs.ensure({
          dir = dirs.thumbs,
          id = item.id,
          urls = Thumbs.urlsFor(item.id, item.apiThumb),
          source = item.source,
        }, function(ok)
          if ok then
            thumbOk[item.id] = true
            if isOpen then
              render()
            end
          end
        end)
      end
    end
  end
end

-- ── Widgets ──────────────────────────────────────────────────────────────────

local function iconButton(glyph, tooltip, onClick, selected, destructive)
  return ui.button({
    glyph = glyph,
    glyphSize = 16,
    variant = destructive and "destructive" or "ghost",
    controlSize = "sm",
    width = BUTTON,
    height = BUTTON,
    tooltip = tooltip,
    selected = selected,
    onClick = onClick,
  })
end

local function applyItem(item)
  if item.index ~= nil then
    send("apply-history", tostring(item.index))
  else
    send("apply-favorite", item.id)
  end
  panel.close()
end

local function removeFavorite(id)
  if confirmId == id then
    confirmId = nil
    send("unfavorite", id)
  else
    confirmId = id
    render()
  end
end

local function card(item, isCursor)
  local width = cardWidth()
  local height = thumbHeight()
  local border = isCursor and "primary" or "outline_variant"
  local borderWidth = isCursor and 3 or 1
  local onApply = function()
    applyItem(item)
  end

  local preview
  if thumbOk[item.id] then
    preview = ui.image({
      width = width,
      height = height,
      path = Thumbs.path(dirs.thumbs, item.id),
      fit = "cover",
      radius = TILE_RADIUS,
      border = border,
      borderWidth = borderWidth,
      tooltip = item.tooltip,
      onClick = onApply,
    })
  else
    preview = ui.column({
      width = width,
      height = height,
      radius = TILE_RADIUS,
      fill = "surface_container",
      border = border,
      borderWidth = borderWidth,
      align = "center",
      justify = "center",
      tooltip = item.tooltip,
      onClick = onApply,
    }, {
      ui.glyph({ name = "photo", size = 28, color = "on_surface_variant" }),
    })
  end

  local title = {}
  if item.isCurrent then
    table.insert(title, ui.glyph({ name = "circle-check", size = 14, color = "primary" }))
  end
  table.insert(
    title,
    ui.label({
      text = item.title,
      fontSize = 11,
      color = item.isCurrent and "primary" or "on_surface_variant",
      maxLines = 1,
      flexGrow = 1,
    })
  )

  local id = item.id
  local actions = {
    ui.row({ gap = 4, align = "center", flexGrow = 1 }, title),
    iconButton("world", tr("ui.open_page"), function()
      openPage(id)
    end),
  }
  if item.index ~= nil then
    table.insert(
      actions,
      iconButton("heart", item.isFavorite and tr("ui.unfavorite") or tr("ui.favorite"), function()
        send("favorite-toggle", id)
      end, item.isFavorite)
    )
    table.insert(
      actions,
      iconButton("ban", tr("ui.blacklist"), function()
        send("blacklist", id)
      end)
    )
  else
    local confirming = confirmId == id
    table.insert(
      actions,
      iconButton("trash", confirming and tr("ui.confirm_remove") or tr("ui.remove"), function()
        removeFavorite(id)
      end, confirming, confirming)
    )
  end

  return ui.column({ gap = 4, key = "card:" .. item.key, flexGrow = 1, align = "center" }, {
    preview,
    ui.row({ width = width, align = "center", gap = 2 }, actions),
  })
end

local function emptyMessage()
  if status == nil then
    return tr("ui.service_missing")
  end
  if query ~= "" then
    return tr("ui.no_matches")
  end
  return tab == "favorites" and tr("ui.empty_favorites") or tr("ui.empty_history")
end

local function grid(visible, items)
  if #items == 0 then
    return ui.label({ text = emptyMessage(), color = "on_surface_variant", fontSize = 13 })
  end
  local rows = {}
  local row = {}
  for i, item in ipairs(visible) do
    table.insert(row, card(item, item.key == items[cursor].key))
    if #row == COLUMNS or i == #visible then
      -- Pad the last row so its cards keep the same width as the others.
      while #row < COLUMNS do
        table.insert(row, ui.column({ flexGrow = 1 }, {}))
      end
      table.insert(rows, ui.row({ gap = COLUMN_GAP, align = "stretch" }, row))
      row = {}
    end
  end
  return ui.column({ gap = COLUMN_GAP, align = "stretch" }, rows)
end

local function setTab(name)
  tab = name
  cursor = 1
  confirmId = nil
  render()
end

local function header()
  local busy = status ~= nil and status.busy == true
  return ui.row({ gap = 8, align = "center" }, {
    ui.button({
      text = tr("ui.tab_favorites", { count = #favorites }),
      glyph = "heart",
      variant = tab == "favorites" and "primary" or "ghost",
      controlSize = "sm",
      onClick = function()
        setTab("favorites")
      end,
    }),
    ui.button({
      text = tr("ui.tab_history", { count = #history.entries }),
      glyph = "clock",
      variant = tab == "history" and "primary" or "ghost",
      controlSize = "sm",
      onClick = function()
        setTab("history")
      end,
    }),
    ui.spacer({ flexGrow = 1 }),
    busy and ui.glyph({ name = "loader-2", size = 16, color = "primary" }) or ui.spacer({ width = 1 }),
    ui.input({
      key = "search",
      value = query,
      placeholder = tr("ui.search"),
      width = 220,
      controlSize = "sm",
      focus = true,
      onChange = function(value)
        query = value
        cursor = 1
        confirmId = nil
        render()
      end,
    }),
    iconButton("refresh", tr("ui.next_wallpaper"), function()
      send("rotate")
    end),
  })
end

local function footer(total, pages)
  local page = pageOf(cursor)
  return ui.row({ gap = 8, align = "center" }, {
    iconButton("chevron-left", tr("ui.prev_page"), function()
      cursor = math.max(1, cursor - PAGE_SIZE)
      confirmId = nil
      render()
    end),
    ui.label({ text = tr("ui.page", { page = page, pages = pages, count = total }), fontSize = 12, color = "on_surface_variant" }),
    iconButton("chevron-right", tr("ui.next_page"), function()
      cursor = math.min(total, cursor + PAGE_SIZE)
      confirmId = nil
      render()
    end),
    ui.spacer({ flexGrow = 1 }),
    ui.label({ text = tr("ui.hint"), fontSize = 11, color = "on_surface_variant" }),
  })
end

-- ── Render ───────────────────────────────────────────────────────────────────

render = function()
  if not isOpen or cfg == nil then
    return
  end
  local items = buildItems()
  if cursor > #items then
    cursor = math.max(1, #items)
  end
  local page = pageOf(cursor)
  local first = (page - 1) * PAGE_SIZE + 1
  local visible = {}
  for i = first, math.min(first + PAGE_SIZE - 1, #items) do
    table.insert(visible, items[i])
  end
  local pages = math.max(1, math.ceil(#items / PAGE_SIZE))
  requestThumbs(visible)

  local cursorKey = items[cursor] ~= nil and ("card:" .. items[cursor].key) or nil
  panel.render(ui.column({ gap = 12, padding = PANEL_PADDING / 2, align = "stretch" }, {
    header(),
    ui.scroll({ flexGrow = 1, revealKey = cursorKey }, { grid(visible, items) }),
    footer(#items, pages),
  }))
end

-- ── Lifecycle ────────────────────────────────────────────────────────────────

function onOpen(_context)
  cfg = Config.load(noctalia.getConfig)
  dirs = Config.dirs(cfg)
  isOpen = true
  confirmId = nil
  status = noctalia.state.get(STATUS_KEY)
  lastRev = status ~= nil and status.rev or -1
  reload()
  render()
end

function onClose()
  isOpen = false
  confirmId = nil
end

noctalia.state.watch(STATUS_KEY, function(value)
  status = value
  if not isOpen or type(value) ~= "table" then
    return
  end
  if value.rev ~= lastRev then
    lastRev = value.rev
    reload()
  end
  render()
end)

-- The host calls onKey(chord, pressed, repeated) with real booleans. (The string "true"
-- is what ui.* element handlers receive, not this hook, so both are accepted.) A held key
-- also arrives as a release, and on plugin API 57+ as repeats; navigation only acts on
-- presses. Only chords declared in capture_keys ever arrive, spelled as in the manifest.
local function isPress(pressed)
  return pressed == true or pressed == "true"
end

local STEPS = { left = -1, right = 1, up = -COLUMNS, down = COLUMNS }

-- Arrows move the cursor (up/down by a row, crossing pages), Tab and Shift+Tab step
-- through the wallpapers and wrap, Page Up/Down jump a page, Home/End the ends,
-- Ctrl+Tab switches between Favorites and History, Enter applies, and Delete asks to
-- remove a favorite (a second Delete confirms).
function onKey(chord, pressed, _repeated)
  if not isPress(pressed) or not isOpen then
    return
  end
  if chord == "ctrl+tab" or chord == "ctrl+shift+iso_left_tab" then
    setTab(tab == "favorites" and "history" or "favorites")
    return
  end
  local items = buildItems()
  local count = #items
  if count == 0 then
    return
  end
  local step = STEPS[chord]
  if step ~= nil then
    cursor = math.max(1, math.min(count, cursor + step))
  elseif chord == "tab" then
    cursor = cursor % count + 1
  elseif chord == "shift+iso_left_tab" then
    cursor = (cursor - 2) % count + 1
  elseif chord == "page_down" then
    cursor = math.min(count, cursor + PAGE_SIZE)
  elseif chord == "page_up" then
    cursor = math.max(1, cursor - PAGE_SIZE)
  elseif chord == "home" then
    cursor = 1
  elseif chord == "end" then
    cursor = count
  elseif chord == "return" or chord == "kp_enter" then
    applyItem(items[cursor])
    return
  elseif chord == "del" then
    if tab == "favorites" and query == "" then
      removeFavorite(items[cursor].id)
    end
    return
  else
    return
  end
  confirmId = nil
  render()
end
