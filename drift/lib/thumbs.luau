--!nonstrict
-- Thumbnails. The UI never draws a full-size wallpaper: every preview is a small JPEG
-- in the thumbs folder, produced by (in order):
--   1. downloading Wallhaven's own ~300x200 thumbnail (a few KB, no decoding here);
--   2. generating one locally from the wallpaper file, but only through a tool that
--      shrinks while decoding (vipsthumbnail, then ImageMagick), never by loading the
--      full image into the shell.
-- Files are named wallhaven-<id>.jpg, so a thumbnail is found from the id alone.

local Util = require("./util.luau")

local M = {}

local MAX_ACTIVE = 3
local WIDTH, HEIGHT = 300, 200
local RETRY_AFTER_MS = 5 * 60 * 1000
local STUCK_AFTER_MS = 90 * 1000

local active = 0
local queue = {}
local waiting = {} -- id -> { callbacks }
local failedAt = {} -- id -> nowMs of the last failure
local running = {} -- job -> nowMs it started, to spot a transfer that never reports back

-- Candidate thumbnail URLs for an id: the API-provided one first (when known), then
-- the CDN URLs derived from the id.
function M.urlsFor(id, apiUrl)
  local urls = {}
  if type(apiUrl) == "string" and apiUrl ~= "" then
    table.insert(urls, apiUrl)
  end
  for _, url in ipairs(Util.derivedThumbUrls(id)) do
    if url ~= apiUrl then
      table.insert(urls, url)
    end
  end
  return urls
end

function M.path(dir, id)
  return dir .. "/wallhaven-" .. id .. ".jpg"
end

function M.exists(dir, id)
  local info = noctalia.fileInfo(M.path(dir, id))
  return info ~= nil and not info.isDir and info.size > 0
end

local function finish(id, ok, path)
  local callbacks = waiting[id] or {}
  waiting[id] = nil
  if not ok then
    failedAt[id] = noctalia.nowMs()
  else
    failedAt[id] = nil
  end
  for _, cb in ipairs(callbacks) do
    cb(ok, path)
  end
end

local function localCommand(src, tmp)
  if noctalia.commandExists("vipsthumbnail") then
    return {
      "vipsthumbnail",
      src,
      "--size",
      string.format("%dx%d", WIDTH, HEIGHT),
      "--smartcrop",
      "attention",
      "-o",
      tmp .. "[Q=82,strip]",
    }
  end
  local magick = nil
  if noctalia.commandExists("magick") then
    magick = "magick"
  elseif noctalia.commandExists("convert") then
    magick = "convert"
  end
  if magick ~= nil then
    -- jpeg:size lets the JPEG decoder skip most of the work; [0] picks the first frame.
    return {
      magick,
      "-define",
      string.format("jpeg:size=%dx%d", WIDTH * 2, HEIGHT * 2),
      src .. "[0]",
      "-thumbnail",
      string.format("%dx%d^", WIDTH, HEIGHT),
      "-gravity",
      "center",
      "-extent",
      string.format("%dx%d", WIDTH, HEIGHT),
      "-quality",
      "82",
      "-strip",
      tmp,
    }
  end
  return nil
end

local function generateLocal(job, done)
  if job.source == nil or not noctalia.fileExists(job.source) then
    done(false)
    return
  end
  local dest = M.path(job.dir, job.id)
  local tmp = dest .. ".tmp.jpg"
  local argv = localCommand(job.source, tmp)
  if argv == nil then
    done(false)
    return
  end
  local started = noctalia.runAsync(argv, function(res)
    local info = noctalia.fileInfo(tmp)
    if res.exitCode == 0 and info ~= nil and info.size > 0 and noctalia.renameFile(tmp, dest) then
      done(true)
    else
      noctalia.removeFile(tmp)
      done(false)
    end
  end, 30000)
  if not started then
    done(false)
  end
end

local function tryUrls(job, index, done)
  local url = job.urls[index]
  if url == nil then
    generateLocal(job, done)
    return
  end
  local started = noctalia.download(url, M.path(job.dir, job.id), function(ok)
    if ok and M.exists(job.dir, job.id) then
      done(true)
    else
      tryUrls(job, index + 1, done)
    end
  end)
  if not started then
    tryUrls(job, index + 1, done)
  end
end

-- A transfer that never calls back would hold its slot forever and, after a few,
-- stop all thumbnails. Give up on anything running longer than STUCK_AFTER_MS.
local function reclaimStuck()
  local now = noctalia.nowMs()
  for job, startedAt in pairs(running) do
    if now - startedAt > STUCK_AFTER_MS then
      running[job] = nil
      active -= 1
      job.abandoned = true
      finish(job.id, false, nil)
    end
  end
end

local function pump()
  while active < MAX_ACTIVE and #queue > 0 do
    local job = table.remove(queue, 1)
    active += 1
    running[job] = noctalia.nowMs()
    tryUrls(job, 1, function(ok)
      if job.abandoned then
        return
      end
      running[job] = nil
      active -= 1
      finish(job.id, ok, M.path(job.dir, job.id))
      pump()
    end)
  end
end

-- job: { dir, id, urls = { string }, source = string? }
-- cb(ok, path) is optional. Safe to call repeatedly: a thumbnail that already exists
-- or is already being fetched costs nothing, and a recent failure is not retried.
function M.ensure(job, cb)
  reclaimStuck()
  pump()
  if M.exists(job.dir, job.id) then
    if cb ~= nil then
      cb(true, M.path(job.dir, job.id))
    end
    return
  end
  local failed = failedAt[job.id]
  if failed ~= nil and noctalia.nowMs() - failed < RETRY_AFTER_MS then
    if cb ~= nil then
      cb(false, nil)
    end
    return
  end
  local callbacks = waiting[job.id]
  if callbacks ~= nil then
    if cb ~= nil then
      table.insert(callbacks, cb)
    end
    return
  end
  waiting[job.id] = {}
  if cb ~= nil then
    table.insert(waiting[job.id], cb)
  end
  table.insert(queue, job)
  pump()
end

-- Deletes thumbnails whose id is not in keep (a set). Returns how many were removed.
function M.prune(dir, keep)
  local names = noctalia.listDir(dir)
  local removed = 0
  if names == nil then
    return removed
  end
  for _, name in ipairs(names) do
    local id = string.match(name, "^wallhaven%-([%w_-]+)%.jpg$")
    if id ~= nil and not keep[id] then
      if noctalia.removeFile(dir .. "/" .. name) then
        removed += 1
      end
    end
  end
  return removed
end

return M
