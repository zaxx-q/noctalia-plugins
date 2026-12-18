--!nonstrict
local tr = noctalia.tr
local devices, names = {}, {}
local selected = 1
local base = nil
local state, problem = "closed", nil
local controls = {}
local drag = nil
local delay, deadline, seconds = 0, nil, 0
local nextPoll, started = 0, 0
local render, discover, start

local function stop()
  panel.setNeedsFrameTick(false)
  panel.setWantsSecondTicks(false)
  if base then
    -- The control file doubles as the lifetime of this session. The helper
    -- also watches for a disconnected pixel stream if the shell crashes.
    noctalia.removeFile(base .. ".json")
    noctalia.removeFile(base .. ".status")
    base = nil
  end
  drag, deadline = nil, nil
end

local function fail(reason)
  stop()
  state, problem = "error", reason
  render()
end

local function send(action)
  if not base then return false end
  controls.serial += 1
  controls.action = action
  local data = noctalia.json.encode(controls)
  if not data or not noctalia.writeFile(base .. ".new", data)
      or not noctalia.renameFile(base .. ".new", base .. ".json") then
    noctalia.removeFile(base .. ".new")
    fail("runtime")
    return false
  end
  return true
end

local function frame(x, y, zoom)
  if state ~= "live" then return end
  controls.zoom = math.clamp(zoom, 1, 3)
  local edge = 0.5 / controls.zoom
  controls.x = math.clamp(x, edge, 1 - edge)
  controls.y = math.clamp(y, edge, 1 - edge)
  send()
end

local function move(x, y)
  if drag then
    frame(drag.x - (tonumber(x) - drag.left) / controls.zoom,
      drag.y - (tonumber(y) - drag.top) / controls.zoom, controls.zoom)
  end
end

local function stream()
  return ui.pixelStream({
    key = base, path = base .. ".sock", width = 400, height = 300, radius = 14,
    onScroll = function(_, dy)
      frame(controls.x, controls.y, math.round(controls.zoom * 10 - tonumber(dy)) / 10)
      render()
    end,
    onPointerDown = function(x, y)
      drag = { left = tonumber(x), top = tonumber(y), x = controls.x, y = controls.y }
    end,
    onPointerMove = move,
    onPointerUp = function(x, y)
      move(x, y)
      drag = nil
    end,
    onPointerCancel = function() drag = nil end,
  })
end

local function act(action)
  if action == "capture" and state ~= "live" then return end
  if send(action) then
    state, problem = "waiting", nil
    started = noctalia.nowMs()
    render()
  end
end

local function shutter()
  if deadline then
    deadline = nil
  elseif delay == 0 then
    act("capture")
    return
  else
    deadline = noctalia.nowMs() + delay * 1000
    seconds = delay
  end
  render()
end

local function buttons()
  if state == "review" then
    local canCopy = noctalia.commandExists("wl-copy")
    return ui.row({ gap = 8 }, {
      ui.button({ key = "discard", flexGrow = 1, text = tr("discard"), onClick = function() act("discard") end }),
      ui.button({ key = "copy", flexGrow = 1, text = tr("copy"), enabled = canCopy,
        tooltip = if not canCopy then tr("error.clipboard") else nil, onClick = function() act("copy") end }),
      ui.button({ key = "save", flexGrow = 1, text = tr("save"), variant = "primary", onClick = function() act("save") end }),
    })
  end
  local delays = { 0, 3, 5, 10 }
  local live = state == "live"
  return ui.row({ gap = 8 }, {
    ui.button({ key = "flip", glyph = "flip-horizontal", selected = controls.mirror, tooltip = tr("mirror"),
      enabled = live, onClick = function()
        controls.mirror = not controls.mirror
        send()
        render()
      end }),
    ui.button({ key = "zoom", text = string.format("%.1f×", controls.zoom), tooltip = tr("reset"), enabled = live,
      onClick = function()
        frame(0.5, 0.5, 1)
        render()
      end }),
    ui.select({ key = "delay", options = { tr("instant"), "3s", "5s", "10s" }, width = 94,
      selectedIndex = (table.find(delays, delay) or 1) - 1, enabled = live and not deadline,
      onChange = function(index)
        delay = delays[(tonumber(index) or 0) + 1]
        render()
      end }),
    ui.button({ key = "capture", flexGrow = 1, variant = "primary", enabled = live, onClick = shutter,
      text = if deadline then tr("cancel", { seconds = seconds }) else tr("capture") }),
  })
end

render = function()
  if state == "closed" then return end
  -- The pixel stream repaints on its own. Only startup, capture and countdown
  -- need subsecond feedback. Watch for device loss once per second otherwise.
  local fast = state == "starting" or state == "waiting" or deadline ~= nil
  panel.setNeedsFrameTick(fast)
  panel.setWantsSecondTicks(not fast and base ~= nil)
  local title = ui.label({ text = tr("title"), fontSize = 17, fontWeight = "semibold" })
  if #devices > 0 then
    title = ui.select({ key = "devices", options = names, selectedIndex = selected - 1, width = 400,
      enabled = state ~= "review" and state ~= "waiting",
      onChange = function(index) start((tonumber(index) or 0) + 1) end })
  end
  if state == "error" then
    panel.render(ui.column({ padding = 16, gap = 16, align = "center" }, {
      title,
      ui.glyph({ name = "camera-off", size = 42, color = "on_surface_variant" }),
      ui.label({ text = tr("error." .. problem), maxWidth = 380, maxLines = 3, textAlign = "center" }),
      ui.button({ key = "retry", text = tr("retry"), onClick = discover }),
    }))
    return
  end
  local hint = if problem then "error." .. problem
    elseif state == "review" then "review" elseif state == "live" then "zoom" else "starting"
  panel.render(ui.column({ paddingH = 16, paddingV = 10, gap = 6 }, {
    title, stream(), buttons(),
    ui.label({ text = tr(hint), textAlign = "center", fontSize = 12,
      color = if problem then "error" else "on_surface_variant" }),
  }))
end

local function preference()
  local directory = noctalia.pluginDataDir()
  return directory and directory .. "/device"
end

start = function(index)
  stop()
  selected = index
  if not devices[index] or devices[index] == "" then
    fail("choose")
    return
  end
  if devices[1] == "" then
    table.remove(devices, 1)
    table.remove(names, 1)
    selected -= 1
  end
  local runtime = noctalia.getenv("XDG_RUNTIME_DIR")
  local root = noctalia.pluginDir()
  if not runtime or runtime:sub(1, 1) ~= "/" or not root then
    fail("runtime")
    return
  end
  started, nextPoll = noctalia.nowMs(), 0
  base = runtime .. "/mirror-" .. tostring(started) .. "-" .. math.random(100000, 999999)
  controls = { serial = 0, mirror = noctalia.getConfig("mirror") ~= false, zoom = 1, x = 0.5, y = 0.5 }
  if not send() then return end
  state, problem = "starting", nil
  -- Detached so the host's short command timeout cannot kill a long preview.
  if not noctalia.runAsync({ "python3", root .. "/mirror.py", base, devices[selected],
      noctalia.getConfig("directory") or "~/Pictures/Snaps" }) then
    fail("dependencies")
    return
  end
  render()
end

discover = function()
  devices, names = {}, {}
  selected = 1
  if not noctalia.commandExists("python3") or not noctalia.commandExists("ffmpeg") then
    fail("dependencies")
    return
  end
  for _, name in ipairs(noctalia.listDir("/dev") or {}) do
    if name:match("^video%d+$") then
      table.insert(devices, "/dev/" .. name)
    end
  end
  if #devices == 0 then
    fail("missing")
    return
  end
  table.sort(devices, function(a, b)
    return tonumber(a:match("%d+$")) < tonumber(b:match("%d+$"))
  end)
  for _, device in ipairs(devices) do
    local name = noctalia.readFile("/sys/class/video4linux/" .. device:sub(6) .. "/name")
    table.insert(names, if name then noctalia.string.trim(name) .. " · " .. device else device)
  end
  local path = preference()
  local last = path and noctalia.readFile(path)
  if last and not table.find(devices, last) then
    table.insert(names, 1, tr("title"))
    table.insert(devices, 1, "")
    selected = 1
    fail("choose")
    return
  end
  start(table.find(devices, last) or 1)
end

local function poll()
  if not base then return end
  local now = noctalia.nowMs()
  if now < nextPoll then return end
  nextPoll = now + 100
  if deadline then
    local left = math.ceil((deadline - now) / 1000)
    if left <= 0 then
      deadline = nil
      act("capture")
      return
    elseif left ~= seconds then
      seconds = left
      render()
    end
  end
  local data = noctalia.readFile(base .. ".status")
  local status = data and noctalia.json.decode(data)
  if status and status.state == "error" then
    fail(status.error)
    return
  end
  if state == "waiting" and (not status or status.serial ~= controls.serial) then
    if now - started > 8000 then fail("camera") end
    return
  end
  if not status or status.state == "starting" then
    if now - started > 8000 then fail("camera") end
    return
  end
  if not noctalia.fileExists(base .. ".sock") then
    fail("camera")
    return
  end
  if status.state == state then return end
  state = status.state
  problem = if status.error ~= "" then status.error else nil
  if state == "live" then
    local path = preference()
    if path then noctalia.writeFile(path, devices[selected]) end
  end
  render()
end

function onFrameTick()
  poll()
end

function update()
  poll()
end

function onOpen()
  discover()
end

function onClose()
  stop()
  state = "closed"
  panel.render(ui.column({}, {}))
end

function onExit()
  stop()
end
