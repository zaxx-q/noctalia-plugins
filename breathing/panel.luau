--!nonstrict
local Session = require("./lib/session.luau")
local tr = noctalia.tr
local selected = nil
local minutes = noctalia.getConfig("minutes") or 5
local opened = false
local active = nil
local lastFrame = 0
local render

local function start()
  Session.send("start", (selected or "deep") .. " " .. tostring(minutes))
end

local function label(text, size, color)
  return ui.label({ text = text, fontSize = size, color = color or "on_surface" })
end

local function picker()
  local rows = {
    label(tr("title"), 20),
    label(tr("order"), 12, "on_surface_variant"),
  }
  for i = 1, #Session.ids, 2 do
    local tiles = {}
    for j = i, i + 1 do
      local id = Session.ids[j]
      local chosen = selected == id
      table.insert(tiles, ui.column({
        key = id, width = 180, height = 64, radius = 14, gap = 4, align = "center", justify = "center",
        fill = if chosen then "primary" else "surface_container",
        onClick = function()
          if selected == id then
            start()
          else
            selected = id
            render()
          end
        end,
      }, {
        label(tr(id), 14, if chosen then "on_primary" else "on_surface"),
        label(table.concat(Session.rhythms[id], "  ·  "), 12, if chosen then "on_primary" else "on_surface_variant"),
      }))
    end
    table.insert(rows, ui.row({ gap = 10 }, tiles))
  end
  table.insert(rows, label(tr("duration"), 12, "on_surface_variant"))
  local buttons = {}
  for _, n in ipairs({ 1, 2, 3, 5, 10, 15, 20, 30 }) do
    table.insert(buttons, ui.button({
      key = "minutes-" .. n, text = tostring(n), selected = minutes == n, width = 41, controlSize = "sm",
      onClick = function()
        minutes = n
        render()
      end,
    }))
  end
  table.insert(rows, ui.row({ gap = 6 }, buttons))
  local session = Session.new(selected or "deep", minutes, 0)
  table.insert(rows, ui.row({ gap = 8, align = "center" }, {
    label(tr("summary", { count = session.cycles, time = Session.clock(session.duration) }), 14),
    ui.spacer({ flexGrow = 1 }),
    ui.button({ key = "start", glyph = "player-play", text = tr("start"), variant = "primary", onClick = start }),
  }))
  return ui.column({ padding = 18, gap = 10 }, rows)
end

local function guide(current)
  local paused = active.paused ~= nil
  local phase = current.phase
  local size = math.round(128 + 44 * (1 - math.cos(math.pi * current.expansion)))
  local side = ""
  if active.id == "alternate" and (phase == "inhale" or phase == "exhale") then
    side = tr(if (current.cycle % 2 == 1) == (phase == "inhale") then "left" else "right")
  end
  local function toggle()
    Session.send("toggle")
  end
  return ui.column({ padding = 18, align = "center", gap = 10 }, {
    ui.row({ width = 370, align = "center" }, {
      label(tr(active.id), 18),
      ui.spacer({ flexGrow = 1 }),
      label(Session.clock(current.remaining), 16, "primary"),
    }),
    ui.progress({ width = 370, height = 4, progress = 1 - current.remaining / active.duration }),
    label(tr("cycle", { current = current.cycle, total = active.cycles }), 13, "on_surface_variant"),
    ui.column({ height = 220, width = 370, align = "center", justify = "center", onClick = toggle }, {
      ui.column({ key = "pulse", width = size, height = size, radius = size / 2, align = "center",
        justify = "center", gap = 5, fill = "surface_container", border = "primary", borderWidth = 2 }, {
        label(tr(if paused then "paused" else phase), 15),
        label(tostring(math.ceil(current.phaseMs / 1000)), 30, "primary"),
        label(side, 12, "on_surface_variant"),
      }),
    }),
    ui.row({ gap = 12 }, {
      ui.button({ key = "toggle", text = tr(if paused then "resume" else "pause"),
        variant = "primary", width = 150, onClick = toggle }),
      ui.button({ key = "stop", text = tr("stop"), width = 150, onClick = function() Session.send("stop") end }),
    }),
    label(tr("hint"), 12, "on_surface_variant"),
  })
end

render = function()
  if not opened then return end
  local current = active and Session.at(active, noctalia.nowMs())
  panel.render(if current then guide(current) else picker())
end

local function sync(value)
  active = if value and value.id then value else nil
  if opened then
    panel.setNeedsFrameTick(active ~= nil and not active.paused)
    render()
  end
end

function onOpen()
  opened = true
  sync(noctalia.state.get("session"))
end

function onClose()
  opened = false
  panel.setNeedsFrameTick(false)
end

function onFrameTick(deltaMs)
  lastFrame += tonumber(deltaMs) or 0
  if lastFrame >= 33 then
    lastFrame = 0
    render()
  end
end

function onKey(chord, pressed, repeated)
  if pressed ~= true or repeated then return end
  if chord == "space" then
    if active then Session.send("toggle") else start() end
  elseif chord == "r" then
    Session.send("stop")
  end
end

noctalia.state.watch("session", sync)
