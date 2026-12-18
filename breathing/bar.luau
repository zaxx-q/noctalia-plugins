--!nonstrict
local Session = require("./lib/session.luau")
local icons = { inhale = "arrow-up", hold = "minus", exhale = "arrow-down", rest = "minus" }

local function render(s)
  local running = s and s.id
  barWidget.setGlyph(if running then (if s.paused then "player-pause" else icons[s.phase]) else "wind")
  barWidget.setTooltip(if running then noctalia.tr("bar", {
    name = noctalia.tr(s.id), phase = noctalia.tr(if s.paused then "paused" else s.phase),
  }) else noctalia.tr("title"))
end

function onClick()
  noctalia.togglePanel("zaxx-q/breathing:panel")
end

function onRightClick()
  Session.send("toggle")
end

noctalia.state.watch("session", render)
render(noctalia.state.get("session"))
