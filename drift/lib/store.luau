--!nonstrict
-- Durable plugin state: history, blacklist and the rotation-mode cursor. Only the
-- service writes these files; the panel reads them.

local Util = require("./util.luau")
local History = require("./history.luau")

local M = {}

local function file(dir, name)
  return dir .. "/" .. name
end

function M.loadHistory(dir, maxKeep)
  return History.sanitize(Util.readJson(file(dir, "history.json")), maxKeep)
end

function M.saveHistory(dir, data)
  return Util.writeJson(file(dir, "history.json"), data)
end

-- Blacklist: a plain list of wallpaper ids, newest last.
function M.loadBlacklist(dir)
  local raw = Util.readJson(file(dir, "blacklist.json"))
  local out = {}
  if type(raw) == "table" then
    for _, id in ipairs(raw) do
      if Util.isSafeId(id) then
        table.insert(out, id)
      end
    end
  end
  return out
end

function M.saveBlacklist(dir, list)
  return Util.writeJson(file(dir, "blacklist.json"), list)
end

function M.loadRotation(dir)
  local raw = Util.readJson(file(dir, "rotation.json"))
  local index = 0
  if type(raw) == "table" and type(raw.mode_index) == "number" and raw.mode_index >= 0 then
    index = math.floor(raw.mode_index)
  end
  return { mode_index = index }
end

function M.saveRotation(dir, rotation)
  return Util.writeJson(file(dir, "rotation.json"), rotation)
end

return M
