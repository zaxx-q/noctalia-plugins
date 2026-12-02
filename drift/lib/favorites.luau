--!nonstrict
-- Favorites are plain files in one folder, named wallhaven-<id>.<ext>. There is no
-- index or metadata: the id comes from the file name, the date from the file's
-- modification time, and every URL can be rebuilt from the id. That keeps saving to
-- a single copy, and means you can add or remove favorites with any file manager.

local Util = require("./util.luau")

local M = {}

local EXTS = { "jpg", "png", "webp", "jpeg" }

-- Newest first. Each entry: { id, ext, image_path, image_url, page_url, saved_at (unix) }.
function M.list(dir)
  local out = {}
  local names = noctalia.listDir(dir)
  if names == nil then
    return out
  end
  for _, name in ipairs(names) do
    local id, ext = Util.parseWallhavenFile(name)
    if id ~= nil and Util.isImageExt(ext) then
      local path = dir .. "/" .. name
      local info = noctalia.fileInfo(path)
      if info ~= nil and not info.isDir then
        table.insert(out, {
          id = id,
          ext = ext,
          image_path = path,
          image_url = Util.fullUrl(id, ext),
          page_url = Util.pageUrl(id),
          saved_at = info.mtime,
        })
      end
    end
  end
  table.sort(out, function(a, b)
    if a.saved_at ~= b.saved_at then
      return a.saved_at > b.saved_at
    end
    return a.id < b.id
  end)
  return out
end

-- Path of the stored image for an id, or nil.
function M.find(dir, id)
  for _, ext in ipairs(EXTS) do
    local path = dir .. "/wallhaven-" .. id .. "." .. ext
    if noctalia.fileExists(path) then
      return path
    end
  end
  return nil
end

-- Copies src into the favorites folder (through a temp file, so a half-copied image
-- is never listed). done(ok, pathOrError)
function M.save(dir, entry, src, done)
  local _, srcExt = Util.parseWallhavenFile(src)
  local ext = srcExt or entry.ext or "jpg"
  local name = "wallhaven-" .. entry.id .. "." .. ext
  local dest = dir .. "/" .. name
  local tmp = dir .. "/." .. name .. ".tmp"

  noctalia.mkdirAll(dir)
  local started = noctalia.runAsync({ "cp", "-f", "--", src, tmp }, function(res)
    if res.exitCode ~= 0 then
      noctalia.removeFile(tmp)
      done(false, "copy failed")
      return
    end
    if not noctalia.renameFile(tmp, dest) then
      noctalia.removeFile(tmp)
      done(false, "could not move the file into place")
      return
    end
    done(true, dest)
  end, 60000)
  if not started then
    done(false, "could not start copy")
  end
end

-- Deletes the image, whatever its extension. True if anything was removed.
function M.remove(dir, id)
  local removed = false
  for _, ext in ipairs(EXTS) do
    local path = dir .. "/wallhaven-" .. id .. "." .. ext
    if noctalia.fileExists(path) then
      local ok = noctalia.removeFile(path)
      removed = removed or ok
    end
  end
  return removed
end

return M
