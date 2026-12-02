--!nonstrict
-- Wallhaven API v1: request URLs, response parsing and candidate selection.
-- No I/O in here, so all of it is unit-testable without a network.

local Util = require("./util.luau")

local M = {}

local API = Util.API_BASE

function M.headers(cfg)
  local headers = { "Accept: application/json" }
  if cfg.apiKey ~= "" then
    table.insert(headers, "X-API-Key: " .. cfg.apiKey)
  end
  return headers
end

-- spec: { sorting = "random" | "toplist" | "hot", q = string?, topRange = string?, page = number? }
function M.searchUrl(cfg, spec)
  local params = {
    "categories=" .. cfg.categories,
    "purity=" .. cfg.purity,
    "sorting=" .. spec.sorting,
    "order=desc",
  }
  if spec.sorting == "toplist" then
    table.insert(params, "topRange=" .. (spec.topRange or cfg.topRange))
  end
  if spec.q ~= nil and spec.q ~= "" then
    table.insert(params, "q=" .. noctalia.string.urlEncode(spec.q))
  end
  if cfg.minResolution ~= "" then
    table.insert(params, "atleast=" .. cfg.minResolution)
  end
  if cfg.ratios ~= "" then
    table.insert(params, "ratios=" .. cfg.ratios)
  end
  table.insert(params, "page=" .. tostring(spec.page or 1))
  return API .. "/search?" .. table.concat(params, "&")
end

function M.collectionsUrl()
  return API .. "/collections"
end

function M.collectionUrl(cfg, collectionId, page)
  return string.format(
    "%s/collections/%s/%s?purity=%s&page=%d",
    API,
    noctalia.string.urlEncode(cfg.username),
    tostring(collectionId),
    cfg.purity,
    page or 1
  )
end

function M.wallpaperUrl(id)
  return API .. "/w/" .. id
end

local function httpsUrl(value)
  if type(value) == "string" and string.sub(value, 1, 8) == "https://" then
    return value
  end
  return nil
end

-- One API wallpaper object -> the flat item shape the plugin passes around.
-- Nil when the id or the image URL is missing or unsafe.
function M.normalize(w)
  if type(w) ~= "table" or not Util.isSafeId(w.id) then
    return nil
  end
  local fullUrl = httpsUrl(w.path)
  if fullUrl == nil then
    return nil
  end
  local thumbs = type(w.thumbs) == "table" and w.thumbs or {}
  return {
    id = w.id,
    full_url = fullUrl,
    page_url = httpsUrl(w.url) or Util.pageUrl(w.id),
    ext = Util.extFor(w.file_type, fullUrl),
    thumb_url = httpsUrl(thumbs.large) or httpsUrl(thumbs.small),
    resolution = type(w.resolution) == "string" and w.resolution or nil,
  }
end

-- Search and collection listings share one shape: { data = {...}, meta = {...} }.
-- Returns items, lastPage, nil on success and nil, nil, message on failure.
function M.parseListing(body)
  local decoded = noctalia.json.decode(body)
  if type(decoded) ~= "table" then
    return nil, nil, "Unexpected response from Wallhaven"
  end
  if type(decoded.data) ~= "table" then
    return nil, nil, tostring(decoded.error or "Unexpected response from Wallhaven")
  end
  local items = {}
  for _, w in ipairs(decoded.data) do
    local item = M.normalize(w)
    if item ~= nil then
      table.insert(items, item)
    end
  end
  local lastPage = 1
  if type(decoded.meta) == "table" and type(decoded.meta.last_page) == "number" then
    lastPage = math.max(1, math.floor(decoded.meta.last_page))
  end
  return items, lastPage, nil
end

-- GET /w/<id> wraps one wallpaper object in { data = {...} }.
function M.parseWallpaper(body)
  local decoded = noctalia.json.decode(body)
  if type(decoded) ~= "table" or type(decoded.data) ~= "table" then
    return nil
  end
  return M.normalize(decoded.data)
end

-- GET /collections -> { { id, label, count }, ... }
function M.parseCollections(body)
  local decoded = noctalia.json.decode(body)
  if type(decoded) ~= "table" or type(decoded.data) ~= "table" then
    return nil
  end
  local out = {}
  for _, c in ipairs(decoded.data) do
    if type(c) == "table" and c.id ~= nil and type(c.label) == "string" then
      table.insert(out, { id = c.id, label = c.label, count = c.count })
    end
  end
  return out
end

-- Picks a random item that is neither blocked nor recently shown. With allowRecent
-- it falls back to recently shown ones rather than giving up, but still avoids
-- currentId (the wallpaper on screen) whenever there is any other choice, so a
-- rotation never "changes" to what is already showing.
function M.pick(items, blocked, recent, allowRecent, currentId)
  local fresh, fallback, others = {}, {}, {}
  for _, item in ipairs(items) do
    if not blocked[item.id] then
      table.insert(fallback, item)
      if item.id ~= currentId then
        table.insert(others, item)
      end
      if not recent[item.id] then
        table.insert(fresh, item)
      end
    end
  end
  if #fresh > 0 then
    return Util.pick(fresh)
  end
  if allowRecent then
    if #others > 0 then
      return Util.pick(others)
    end
    return Util.pick(fallback)
  end
  return nil
end

return M
