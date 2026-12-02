--!nonstrict
-- Browser-style wallpaper history: a list of entries plus a cursor. Going back moves
-- the cursor; recording something new drops everything ahead of it. Indexes are
-- 1-based and current = 0 means "no entry yet".

local Util = require("./util.luau")

local M = {}

function M.empty()
  return { current = 0, entries = {} }
end

-- Validates a table read from disk; anything unusable is dropped.
function M.sanitize(raw, maxKeep)
  local data = M.empty()
  if type(raw) ~= "table" or type(raw.entries) ~= "table" then
    return data
  end
  for _, e in ipairs(raw.entries) do
    if type(e) == "table" and Util.isSafeId(e.id) then
      table.insert(data.entries, {
        id = e.id,
        image_url = type(e.image_url) == "string" and e.image_url or nil,
        page_url = type(e.page_url) == "string" and e.page_url or nil,
        image_path = type(e.image_path) == "string" and e.image_path or nil,
        thumb_url = type(e.thumb_url) == "string" and e.thumb_url or nil,
        resolution = type(e.resolution) == "string" and e.resolution or nil,
        label = type(e.label) == "string" and e.label or "",
        saved_at = type(e.saved_at) == "string" and e.saved_at or "",
      })
    end
  end
  while #data.entries > maxKeep do
    table.remove(data.entries, 1)
  end
  local current = type(raw.current) == "number" and math.floor(raw.current) or #data.entries
  if current < 1 or current > #data.entries then
    current = #data.entries
  end
  data.current = current
  return data
end

function M.currentEntry(data)
  if data.current >= 1 and data.current <= #data.entries then
    return data.entries[data.current]
  end
  return nil
end

-- Records a newly applied wallpaper: drops forward history, merges a repeat of the
-- newest entry, trims to maxKeep and moves the cursor to the end.
function M.record(data, entry, maxKeep)
  local entries = data.entries
  if data.current >= 1 and data.current < #entries then
    for i = #entries, data.current + 1, -1 do
      table.remove(entries, i)
    end
  end
  if #entries > 0 and entries[#entries].id == entry.id then
    entries[#entries] = entry
  else
    table.insert(entries, entry)
  end
  while #entries > maxKeep do
    table.remove(entries, 1)
  end
  data.current = #entries
end

function M.previousIndex(data)
  if data.current > 1 and data.current <= #data.entries then
    return data.current - 1
  end
  return nil
end

function M.nextIndex(data)
  if data.current >= 1 and data.current < #data.entries then
    return data.current + 1
  end
  return nil
end

function M.setCurrent(data, index)
  if index >= 1 and index <= #data.entries then
    data.current = index
    return true
  end
  return false
end

-- Ids of the last n entries, as a set (used to avoid showing repeats).
function M.recentIds(data, n)
  local set = {}
  local first = math.max(1, #data.entries - n + 1)
  for i = first, #data.entries do
    set[data.entries[i].id] = true
  end
  return set
end

function M.allIds(data)
  local set = {}
  for _, e in ipairs(data.entries) do
    set[e.id] = true
  end
  return set
end

return M
