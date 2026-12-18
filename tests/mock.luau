-- Fake Noctalia host for tests. Everything the plugin touches is simulated: a virtual
-- filesystem, scripted Wallhaven responses, a download that records its URL, a state
-- bus, and capture of the UI tree. Callbacks run through a queue (like the real host,
-- they never fire synchronously) and T.flush() pumps it.

T = {}
local realos = os

function T.reset()
  T.now = 1_800_000_000
  T.ms = 5_000_000
  T.files = {}
  T.dirs = {}
  T.queue = {}
  T.requests = {}
  T.routes = {}
  T.downloads = {}
  T.failDownload = {}
  T.stall = false
  T.failTool = false
  T.interval = nil
  T.tickDueMs = nil
  T.ticks = 0
  T.intervalCalls = 0
  T.commands = {}
  T.available = {}
  T.notes = {}
  T.errors = {}
  T.logs = {}
  T.wallpaperCalls = {}
  T.active = nil
  T.config = {}
  T.stateVals = {}
  T.watchers = {}
  T.tree = nil
  T.renders = 0
  T.closed = false
  T.trProblems = {}
  T.outputs = { { name = "DP-1", focused = true }, { name = "HDMI-A-1", focused = false } }
  onIpc = nil
  update = nil
  onConfigChanged = nil
  onOpen = nil
  onClose = nil
  onKey = nil
  onExit = nil
  onFrameTick = nil
  T.frames = false
  T.seconds = false
  T.sounds = {}
  math.randomseed(7)
  T.dirs["/home/u"] = true
  T.dirs["/data"] = true -- plugin data dir parent
  T.dirs["/data/plugin"] = true
end

os = {
  time = function()
    return math.floor(T.now)
  end,
  date = realos.date,
  clock = realos.clock,
}

-- Moves time forward, calling update() whenever the host timer would, and letting the
-- async work each call starts finish before time moves on.
function T.advance(seconds)
  local target = T.ms + seconds * 1000
  while T.tickDueMs ~= nil and T.tickDueMs <= target do
    local due = T.tickDueMs
    if due > T.ms then
      T.now += (due - T.ms) / 1000
      T.ms = due
    end
    T.ticks += 1
    local dueBefore = T.tickDueMs
    update()
    T.flush()
    if T.tickDueMs == dueBefore then
      T.tickDueMs = due + T.interval -- the interval did not change: the timer simply repeats
    end
  end
  if target > T.ms then
    T.now += (target - T.ms) / 1000
    T.ms = target
  end
end

-- ── Assertions ───────────────────────────────────────────────────────────────

local results = { pass = 0, fail = 0, failures = {} }
T.results = results

function T.check(cond, msg)
  if not cond then
    error("check failed: " .. tostring(msg), 2)
  end
end

function T.eq(actual, expected, msg)
  if actual ~= expected then
    error(string.format("%s: expected %s, got %s", tostring(msg), tostring(expected), tostring(actual)), 2)
  end
end

function T.test(name, fn)
  T.reset()
  local ok, err = pcall(fn)
  if ok then
    results.pass += 1
    print("  PASS  " .. name)
  else
    results.fail += 1
    table.insert(results.failures, name)
    print("  FAIL  " .. name .. "\n          " .. tostring(err))
  end
end

function T.finish()
  print(string.format("\n%d passed, %d failed", results.pass, results.fail))
  if results.fail > 0 then
    error("tests failed: " .. table.concat(results.failures, ", "))
  end
end

-- ── Async queue ──────────────────────────────────────────────────────────────

local function defer(fn)
  table.insert(T.queue, fn)
end

function T.flush(limit)
  local n = 0
  while #T.queue > 0 do
    local fn = table.remove(T.queue, 1)
    fn()
    n += 1
    if n > (limit or 20000) then
      error("flush: callback loop did not settle")
    end
  end
end

-- ── Mini JSON ────────────────────────────────────────────────────────────────

local json = {}

local function isArray(t)
  if next(t) == nil then
    return true
  end
  local n = 0
  for _ in pairs(t) do
    n += 1
  end
  return n == #t
end

local escapes = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function encode(v, out)
  local tv = type(v)
  if tv == "nil" then
    table.insert(out, "null")
  elseif tv == "boolean" then
    table.insert(out, v and "true" or "false")
  elseif tv == "number" then
    table.insert(out, (v == math.floor(v)) and string.format("%d", v) or tostring(v))
  elseif tv == "string" then
    table.insert(out, '"' .. string.gsub(v, '[%c"\\]', function(c)
      return escapes[c] or string.format("\\u%04x", string.byte(c))
    end) .. '"')
  elseif tv == "table" then
    if isArray(v) then
      table.insert(out, "[")
      for i, item in ipairs(v) do
        if i > 1 then
          table.insert(out, ",")
        end
        encode(item, out)
      end
      table.insert(out, "]")
    else
      local keys = {}
      for k in pairs(v) do
        table.insert(keys, k)
      end
      table.sort(keys)
      table.insert(out, "{")
      for i, k in ipairs(keys) do
        if i > 1 then
          table.insert(out, ",")
        end
        encode(tostring(k), out)
        table.insert(out, ":")
        encode(v[k], out)
      end
      table.insert(out, "}")
    end
  else
    error("cannot encode " .. tv)
  end
end

function json.encode(value)
  local out = {}
  local ok, err = pcall(encode, value, out)
  if not ok then
    return nil, tostring(err)
  end
  return table.concat(out), nil
end

function json.decode(text)
  local pos = 1
  local function ws()
    pos = string.find(text, "[^ \n\r\t]", pos) or (#text + 1)
  end
  local value
  local function str()
    pos += 1
    local buf = {}
    while true do
      local c = string.sub(text, pos, pos)
      if c == "" then
        error("unterminated string")
      elseif c == '"' then
        pos += 1
        return table.concat(buf)
      elseif c == "\\" then
        local n = string.sub(text, pos + 1, pos + 1)
        local map = { n = "\n", t = "\t", r = "\r", b = "\b", f = "\f", ["/"] = "/", ["\\"] = "\\", ['"'] = '"' }
        if n == "u" then
          table.insert(buf, utf8.char(tonumber(string.sub(text, pos + 2, pos + 5), 16)))
          pos += 6
        else
          table.insert(buf, map[n] or n)
          pos += 2
        end
      else
        table.insert(buf, c)
        pos += 1
      end
    end
  end
  function value()
    ws()
    local c = string.sub(text, pos, pos)
    if c == "{" then
      pos += 1
      local obj = {}
      ws()
      if string.sub(text, pos, pos) == "}" then
        pos += 1
        return obj
      end
      while true do
        ws()
        local k = str()
        ws()
        pos += 1 -- colon
        obj[k] = value()
        ws()
        local d = string.sub(text, pos, pos)
        pos += 1
        if d == "}" then
          return obj
        elseif d ~= "," then
          error("expected , or }")
        end
      end
    elseif c == "[" then
      pos += 1
      local arr = {}
      ws()
      if string.sub(text, pos, pos) == "]" then
        pos += 1
        return arr
      end
      while true do
        table.insert(arr, value())
        ws()
        local d = string.sub(text, pos, pos)
        pos += 1
        if d == "]" then
          return arr
        elseif d ~= "," then
          error("expected , or ]")
        end
      end
    elseif c == '"' then
      return str()
    elseif string.sub(text, pos, pos + 3) == "true" then
      pos += 4
      return true
    elseif string.sub(text, pos, pos + 4) == "false" then
      pos += 5
      return false
    elseif string.sub(text, pos, pos + 3) == "null" then
      pos += 4
      return nil
    else
      local num = string.match(text, "^-?%d+%.?%d*[eE]?[+-]?%d*", pos)
      if num == nil or num == "" then
        error("bad json at " .. pos)
      end
      pos += #num
      return tonumber(num)
    end
  end
  local ok, result = pcall(function()
    local v = value()
    ws()
    if pos <= #text then
      error("trailing data")
    end
    return v
  end)
  if ok then
    return result, nil
  end
  return nil, tostring(result)
end

-- ── Filesystem ───────────────────────────────────────────────────────────────

local function parentOf(p)
  return string.match(p, "^(.*)/[^/]+$") or ""
end

local function nameOf(p)
  return string.match(p, "([^/]+)$") or p
end

function T.put(path, data, mtime)
  T.files[path] = { data = data or "x", mtime = mtime or T.now }
end

function T.mkdirs(path)
  local p = path
  while p ~= "" and not T.dirs[p] do
    T.dirs[p] = true
    p = parentOf(p)
  end
end

function T.listFiles(dir)
  local out = {}
  for path in pairs(T.files) do
    if parentOf(path) == dir then
      table.insert(out, nameOf(path))
    end
  end
  table.sort(out)
  return out
end

-- Emulates cache.luau's shell script (that script itself is tested against a real
-- shell separately): newest `keep` survive, wallhaven-* only, the protected file stays.
local function emulatePrune(dir, keep, protect)
  local names = T.listFiles(dir)
  table.sort(names, function(a, b)
    local ma, mb = T.files[dir .. "/" .. a].mtime, T.files[dir .. "/" .. b].mtime
    if ma ~= mb then
      return ma > mb
    end
    return a < b
  end)
  for i = keep + 1, #names do
    local name = names[i]
    if string.sub(name, 1, 9) == "wallhaven" and name ~= protect then
      T.files[dir .. "/" .. name] = nil
    end
  end
end

-- ── The host API ─────────────────────────────────────────────────────────────

noctalia = {}

noctalia.log = function(msg)
  table.insert(T.logs, msg)
end
noctalia.string = {
  trim = function(s)
    return (string.gsub(string.gsub(s, "^%s+", ""), "%s+$", ""))
  end,
  urlEncode = function(s)
    return (string.gsub(s, "[^%w%-_%.~]", function(c)
      return string.format("%%%02X", string.byte(c))
    end))
  end,
  urlDecode = function(s)
    return s
  end,
}
noctalia.json = json
noctalia.getenv = function(name)
  local env = { HOME = "/home/u", XDG_RUNTIME_DIR = "/run/user/1000" }
  return env[name]
end
noctalia.expandPath = function(p)
  return (string.gsub(p, "^~", "/home/u"))
end
noctalia.pluginDir = function() return "/plugin" end
noctalia.sound = {
  load = function(_, _, callback)
    defer(function() callback(true) end)
    return true
  end,
  play = function(name) table.insert(T.sounds, name) end,
}
barWidget = {
  setGlyph = function(value) T.glyph = value end,
  setTooltip = function(value) T.tooltip = value end,
}
noctalia.togglePanel = function(id) T.toggled = id end
noctalia.pluginDataDir = function()
  return "/data/plugin", nil
end
noctalia.formatTime = function(pattern, unix)
  return realos.date(pattern, unix or T.now)
end
noctalia.nowMs = function()
  return T.ms
end
noctalia.getConfig = function(key)
  return T.config[key]
end
-- Modelled on the host (src/scripting/plugin_service_host.cpp): a service's update timer
-- starts at 1000 ms when the service is created, before its script has run; a script that
-- asks for a different interval restarts the countdown with the new period; asking for the
-- value it already has changes nothing, so the old countdown keeps its phase.
function T.hostStartService()
  T.interval = 1000
  T.tickDueMs = T.ms + 1000
end

noctalia.setUpdateInterval = function(ms)
  T.intervalCalls += 1
  local nextMs = math.max(16, ms)
  if nextMs ~= T.interval then
    T.interval = nextMs
    T.tickDueMs = T.ms + nextMs
  end
end
noctalia.commandExists = function(name)
  return T.available[name] == true
end
noctalia.outputs = function()
  return T.outputs
end
noctalia.focusedOutputName = function()
  for _, o in ipairs(T.outputs) do
    if o.focused then
      return o.name
    end
  end
  return nil
end
noctalia.wallpaperPath = function(_connector)
  return T.active
end
noctalia.setWallpaper = function(a, b)
  local path = b or a
  table.insert(T.wallpaperCalls, { output = b and a or nil, path = path, time = T.now })
  T.active = path
end
noctalia.notify = function(title, body)
  table.insert(T.notes, { title = title, body = body })
end
noctalia.notifyError = function(title, body)
  table.insert(T.errors, { title = title, body = body })
end

noctalia.mkdirAll = function(path)
  T.mkdirs(path)
  return true
end
noctalia.fileExists = function(path)
  return T.files[path] ~= nil or T.dirs[path] == true
end
noctalia.fileInfo = function(path)
  local f = T.files[path]
  if f then
    return { size = #f.data, mtime = f.mtime, isDir = false }, nil
  end
  if T.dirs[path] then
    return { size = 0, mtime = 0, isDir = true }, nil
  end
  return nil, "not found"
end
noctalia.readFile = function(path)
  local f = T.files[path]
  if f then
    return f.data, nil
  end
  return nil, "not found"
end
noctalia.writeFile = function(path, data)
  if not T.dirs[parentOf(path)] then
    return false, "no such directory: " .. parentOf(path)
  end
  T.files[path] = { data = data, mtime = T.now }
  return true, nil
end
noctalia.removeFile = function(path)
  if T.files[path] then
    T.files[path] = nil
    return true, nil
  end
  return false, "not found"
end
noctalia.renameFile = function(from, to)
  if not T.files[from] or not T.dirs[parentOf(to)] then
    return false, "rename failed"
  end
  T.files[to] = T.files[from]
  T.files[from] = nil
  return true, nil
end
noctalia.listDir = function(path)
  if not T.dirs[path] then
    return nil, "no such directory"
  end
  local seen, out = {}, {}
  for p in pairs(T.files) do
    if parentOf(p) == path then
      seen[nameOf(p)] = true
    end
  end
  for d in pairs(T.dirs) do
    if parentOf(d) == path then
      seen[nameOf(d)] = true
    end
  end
  for name in pairs(seen) do
    table.insert(out, name)
  end
  table.sort(out)
  return out, nil
end

-- Scripted network. Routes are matched by plain-substring of the URL; first match wins.
function T.route(pattern, respond)
  table.insert(T.routes, 1, { pattern = pattern, respond = respond })
end

noctalia.http = function(req, cb)
  table.insert(T.requests, req)
  defer(function()
    for _, r in ipairs(T.routes) do
      if string.find(req.url, r.pattern, 1, true) then
        cb(r.respond(req))
        return
      end
    end
    cb({ ok = false, status = 0, body = "" })
  end)
  return true
end

noctalia.download = function(url, dest, cb)
  table.insert(T.downloads, { url = url, dest = dest })
  if T.stall then
    return true -- accepted but never completes: simulates a hung transfer
  end
  defer(function()
    for sub in pairs(T.failDownload) do
      if string.find(url, sub, 1, true) then
        cb(false)
        return
      end
    end
    if not T.dirs[parentOf(dest)] then
      cb(false)
      return
    end
    T.files[dest] = { data = "BYTES:" .. url, mtime = T.now }
    cb(true)
  end)
  return true
end

noctalia.runAsync = function(cmd, cb, _timeout)
  table.insert(T.commands, cmd)
  defer(function()
    local res = { exitCode = 0, stdout = "", stderr = "", timedOut = false, stdoutTruncated = false, stderrTruncated = false }
    local prog = type(cmd) == "table" and cmd[1] or cmd
    if prog == "cp" then
      local src, dst = cmd[4], cmd[5]
      if T.files[src] and T.dirs[parentOf(dst)] then
        T.files[dst] = { data = T.files[src].data, mtime = T.now }
      else
        res.exitCode = 1
      end
    elseif prog == "sh" then
      emulatePrune(cmd[5], tonumber(cmd[6]), cmd[7])
    elseif prog == "vipsthumbnail" or prog == "magick" or prog == "convert" then
      local out
      if prog == "vipsthumbnail" then
        for i, a in ipairs(cmd) do
          if a == "-o" then
            out = string.gsub(cmd[i + 1], "%[.*%]$", "")
          end
        end
      else
        out = cmd[#cmd]
      end
      if T.failTool then
        res.exitCode = 1
      elseif out and T.dirs[parentOf(out)] then
        T.files[out] = { data = "THUMB", mtime = T.now }
      else
        res.exitCode = 1
      end
    elseif prog == "xdg-open" then
      -- recorded in T.commands
    else
      res.exitCode = 127
    end
    if cb then
      cb(res)
    end
  end)
  return true
end

-- Real translations, so placeholders are checked against the strings that ship.
noctalia.tr = function(key, vars)
  local node = T.en
  for part in string.gmatch(key, "[^.]+") do
    node = type(node) == "table" and node[part] or nil
  end
  if type(node) ~= "string" then
    table.insert(T.trProblems, "missing key " .. key)
    return "!!" .. key
  end
  local text = string.gsub(node, "{(%w+)}", function(name)
    local v = vars and vars[name]
    if v == nil then
      table.insert(T.trProblems, key .. " missing {" .. name .. "}")
      return "{" .. name .. "}"
    end
    return tostring(v)
  end)
  return text
end

noctalia.state = {
  set = function(key, value)
    T.stateVals[key] = value
    for _, w in ipairs(T.watchers[key] or {}) do
      defer(function()
        w(value)
      end)
    end
  end,
  get = function(key)
    return T.stateVals[key]
  end,
  watch = function(key, cb)
    T.watchers[key] = T.watchers[key] or {}
    table.insert(T.watchers[key], cb)
  end,
}

-- ── UI capture ───────────────────────────────────────────────────────────────

ui = setmetatable({}, {
  __index = function(_, kind)
    return function(props, children)
      -- Luau's structural typing lets a misspelled prop through, and the real host would
      -- just ignore it. Reject anything the official type definitions don't list.
      local allowed = T.uiSchema and T.uiSchema[kind]
      if T.uiSchema ~= nil then
        if allowed == nil then
          error("ui." .. tostring(kind) .. " is not a ui function this plugin is expected to use", 2)
        end
        for k in pairs(props or {}) do
          if not allowed[k] then
            error("ui." .. kind .. ": unknown prop '" .. tostring(k) .. "'", 2)
          end
        end
      end
      return { kind = kind, props = props or {}, children = children or {} }
    end
  end,
})

panel = {
  render = function(tree)
    T.tree = tree
    T.renders += 1
  end,
  close = function()
    T.closed = true
  end,
  setWantsSecondTicks = function(on) T.seconds = on end,
  setNeedsFrameTick = function(on) T.frames = on end,
}

function T.walk(node, fn)
  if type(node) ~= "table" then
    return
  end
  if node.kind then
    fn(node)
  end
  for _, child in ipairs(node.children or {}) do
    T.walk(child, fn)
  end
end

function T.collect(kind)
  local out = {}
  T.walk(T.tree, function(n)
    if n.kind == kind then
      table.insert(out, n)
    end
  end)
  return out
end

function T.findKey(key)
  local found
  T.walk(T.tree, function(n)
    if n.props.key == key then
      found = n
    end
  end)
  return found
end

-- ── Fake Wallhaven data ──────────────────────────────────────────────────────

function T.wallpaper(id, opts)
  opts = opts or {}
  local ext = opts.ext or "jpg"
  local prefix = string.sub(id, 1, 2)
  return {
    id = id,
    url = "https://wallhaven.cc/w/" .. id,
    path = "https://w.wallhaven.cc/full/" .. prefix .. "/wallhaven-" .. id .. "." .. ext,
    file_type = ext == "png" and "image/png" or "image/jpeg",
    resolution = opts.resolution or "3840x2160",
    thumbs = {
      large = "https://th.wallhaven.cc/lg/" .. prefix .. "/" .. id .. ".jpg",
      small = "https://th.wallhaven.cc/small/" .. prefix .. "/" .. id .. ".jpg",
    },
  }
end

-- n wallpapers with ids <prefix>001.. ; returns a JSON listing body.
function T.listing(prefix, n, lastPage)
  local data = {}
  for i = 1, n do
    table.insert(data, T.wallpaper(string.format("%s%03d", prefix, i)))
  end
  return json.encode({ data = data, meta = { current_page = 1, last_page = lastPage or 1 } })
end

function T.ok(body)
  return { ok = true, status = 200, body = body }
end
