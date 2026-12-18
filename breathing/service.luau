--!nonstrict
local Session = require("./lib/session.luau")
local tr = noctalia.tr
local active = nil
local ready = {}
local lastCue = ""
local started = noctalia.nowMs()
local interval = 1000

for _, phase in ipairs({ "inhale", "exhale" }) do
  noctalia.sound.load(phase, "sounds/" .. phase .. ".wav", function(ok)
    ready[phase] = ok
  end)
end

local function schedule(ms)
  -- The host leaves the old deadline intact for identical intervals.
  local wait = math.max(16, ms)
  interval = if wait == interval then wait + 1 else wait
  noctalia.setUpdateInterval(interval)
end

local function refresh()
  local current = active and Session.at(active, noctalia.nowMs())
  if active and not current then
    noctalia.notify(tr("title"), tr("finished"))
    active = nil
  end
  if not active then
    lastCue = ""
    noctalia.state.set("session", { phase = "idle" })
    schedule(3600000)
    return
  end
  active.phase = current.phase
  noctalia.state.set("session", table.clone(active))
  if active.paused then
    schedule(3600000)
    return
  end
  local cue = tostring(current.cycle) .. current.phase
  if cue ~= lastCue and ready[current.phase] and noctalia.getConfig("chimes") ~= false then
    noctalia.sound.play(current.phase)
  end
  lastCue = cue
  schedule(current.phaseMs)
end

function update()
  if active and not active.paused then
    refresh()
  end
end

function onIpc(event, payload)
  local now = noctalia.nowMs()
  if event == "start" then
    if active then return end
    local id, minutes = string.match(payload or "", "^%s*([%w]*)%s*(%d*)%s*$")
    if id then
      active = Session.new(if id == "" then "deep" else id,
        tonumber(minutes) or noctalia.getConfig("minutes") or 5, now)
    end
    if not active then
      noctalia.notifyError(tr("title"), tr("usage"))
      return
    end
  elseif event == "stop" then
    active = nil
  elseif event == "toggle" or event == "pause" or event == "resume" then
    if not active then return end
    if active.paused then
      if event == "pause" then return end
      active.start += now - active.paused
      active.paused = nil
    elseif event ~= "resume" then
      active.paused = now
    else
      return
    end
  else
    noctalia.notifyError(tr("title"), tr("usage"))
    return
  end
  refresh()
end

noctalia.state.watch("command", function(command)
  if type(command) == "table" and command.time >= started then
    onIpc(command.action, command.payload)
  end
end)
refresh()
