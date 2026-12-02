--!nonstrict
-- Shared helpers: Wallhaven id/path parsing, URL builders and atomic JSON files.
-- Pure apart from the noctalia.* calls named in each function.

local M = {}

M.API_BASE = "https://wallhaven.cc/api/v1"

local IMAGE_EXTS = { jpg = true, png = true, webp = true }

-- Wallhaven ids are short alphanumeric tokens. Anything else is rejected before it
-- can reach a file path, a URL or a command argument.
function M.isSafeId(value)
  return type(value) == "string" and #value >= 3 and #value <= 32 and string.match(value, "^[%w_-]+$") ~= nil
end

-- "…/wallhaven-94x38z.jpg" -> "94x38z", "jpg". Nil for anything else.
function M.parseWallhavenFile(path)
  if type(path) ~= "string" then
    return nil
  end
  local base = string.match(path, "([^/]+)$")
  if base == nil then
    return nil
  end
  local id, ext = string.match(base, "^wallhaven%-([%w_-]+)%.(%a+)$")
  if id ~= nil and M.isSafeId(id) then
    return id, string.lower(ext)
  end
  return nil
end

-- Accepts a bare id, a wallhaven.cc/w/<id> page URL or a wallhaven-<id>.ext name.
function M.parseIdArg(text)
  if type(text) ~= "string" then
    return nil
  end
  local s = noctalia.string.trim(text)
  if s == "" then
    return nil
  end
  if M.isSafeId(s) then
    return s
  end
  local fromPage = string.match(s, "wallhaven%.cc/w/([%w_-]+)")
  if fromPage ~= nil and M.isSafeId(fromPage) then
    return fromPage
  end
  local fromFile = M.parseWallhavenFile(s)
  return fromFile
end

function M.pageUrl(id)
  return "https://wallhaven.cc/w/" .. id
end

function M.fullUrl(id, ext)
  return "https://w.wallhaven.cc/full/" .. string.sub(id, 1, 2) .. "/wallhaven-" .. id .. "." .. (ext or "jpg")
end

-- CDN thumbnails derived from the id alone, best quality first. Used when an entry
-- has no API-provided thumbnail URL (e.g. favorites saved by older tools).
function M.derivedThumbUrls(id)
  local prefix = string.sub(id, 1, 2)
  return {
    "https://th.wallhaven.cc/lg/" .. prefix .. "/" .. id .. ".jpg",
    "https://th.wallhaven.cc/small/" .. prefix .. "/" .. id .. ".jpg",
  }
end

-- Extension for a downloaded wallpaper, from the API file type or the URL.
function M.extFor(fileType, url)
  if fileType == "image/png" then
    return "png"
  end
  if fileType == "image/jpeg" then
    return "jpg"
  end
  if type(url) == "string" then
    local e = string.match(url, "%.(%a+)$")
    if e ~= nil then
      e = string.lower(e)
      if e == "jpeg" then
        return "jpg"
      end
      if IMAGE_EXTS[e] then
        return e
      end
    end
  end
  return "jpg"
end

function M.isImageExt(ext)
  return IMAGE_EXTS[ext] == true or ext == "jpeg"
end

function M.join(dir, name)
  local trimmed = string.gsub(dir, "/+$", "")
  return trimmed .. "/" .. name
end

function M.basename(path)
  return string.match(path or "", "([^/]+)$") or ""
end

function M.toSet(list)
  local set = {}
  for _, v in ipairs(list or {}) do
    set[v] = true
  end
  return set
end

function M.pick(list)
  if list == nil or #list == 0 then
    return nil
  end
  return list[math.random(#list)]
end

function M.nowIso()
  return noctalia.formatTime("%Y-%m-%dT%H:%M:%S")
end

function M.fileOk(path)
  if type(path) ~= "string" or path == "" then
    return false
  end
  local info = noctalia.fileInfo(path)
  return info ~= nil and not info.isDir and info.size > 0
end

-- Reads and decodes a JSON file. Nil when it is missing, empty or malformed.
function M.readJson(path)
  local text = noctalia.readFile(path)
  if type(text) ~= "string" or text == "" then
    return nil
  end
  local value = noctalia.json.decode(text)
  return value
end

-- Writes JSON through a temp file and a rename, so a crash never leaves a torn file.
function M.writeJson(path, value)
  local text = noctalia.json.encode(value, true)
  if type(text) ~= "string" then
    return false
  end
  local tmp = path .. ".tmp"
  local wrote = noctalia.writeFile(tmp, text)
  if not wrote then
    return false
  end
  local renamed = noctalia.renameFile(tmp, path)
  return renamed == true
end

return M
