--!nonstrict
-- Turns the raw manifest settings into one validated table, so nothing else in the
-- plugin has to defend against a missing or malformed value.

local M = {}

M.DEFAULT_TERMS = {
  "landscape",
  "nature mountains",
  "cyberpunk city",
  "anime scenery",
  "dark abstract",
  "space nebula",
  "forest",
  "ocean sunset",
  "minimalist",
  "architecture",
  "anime",
  "video game",
}

M.DEFAULT_MODES = { "random", "top", "hot" }

local VALID_MODES = { random = true, top = true, hot = true, collection = true }
local VALID_RANGES = { ["1d"] = true, ["3d"] = true, ["1w"] = true, ["1M"] = true, ["3M"] = true, ["6M"] = true, ["1y"] = true }

function M.isTopRange(value)
  return VALID_RANGES[value] == true
end

local function str(get, key, default)
  local v = get(key)
  if type(v) == "string" then
    return noctalia.string.trim(v)
  end
  return default
end

local function int(get, key, default, lo, hi)
  local v = get(key)
  if type(v) ~= "number" then
    v = default
  end
  v = math.floor(v)
  if v < lo then
    return lo
  end
  if v > hi then
    return hi
  end
  return v
end

local function bool(get, key, default)
  local v = get(key)
  if type(v) == "boolean" then
    return v
  end
  return default
end

local function list(get, key)
  local v = get(key)
  local out = {}
  if type(v) == "table" then
    for _, item in ipairs(v) do
      if type(item) == "string" then
        local t = noctalia.string.trim(item)
        if t ~= "" then
          table.insert(out, t)
        end
      end
    end
  end
  return out
end

local function bits(a, b, c)
  return (a and "1" or "0") .. (b and "1" or "0") .. (c and "1" or "0")
end

-- "16x9, 21x9" -> "16x9,21x9"; tokens that are not WxH are dropped.
local function ratios(text)
  local out = {}
  for token in string.gmatch(text, "[^,%s]+") do
    if string.match(token, "^%d+x%d+$") then
      table.insert(out, token)
    end
  end
  return table.concat(out, ",")
end

-- get: function(key) -> raw setting value (noctalia.getConfig in the plugin).
function M.load(get)
  local cfg = {}
  cfg.apiKey = str(get, "api_key", "")
  cfg.username = str(get, "username", "")

  local general = bool(get, "cat_general", true)
  local anime = bool(get, "cat_anime", true)
  local people = bool(get, "cat_people", false)
  if not (general or anime or people) then
    general = true
  end
  cfg.categories = bits(general, anime, people)

  local sfw = bool(get, "purity_sfw", true)
  local sketchy = bool(get, "purity_sketchy", false)
  -- NSFW results need an API key; without one the request would just be rejected.
  local nsfw = bool(get, "purity_nsfw", false) and cfg.apiKey ~= ""
  if not (sfw or sketchy or nsfw) then
    sfw = true
  end
  cfg.purity = bits(sfw, sketchy, nsfw)

  local minRes = str(get, "min_resolution", "")
  cfg.minResolution = string.match(minRes, "^%d+x%d+$") and minRes or ""
  cfg.ratios = ratios(str(get, "ratios", ""))

  cfg.searchTerms = list(get, "search_terms")
  if #cfg.searchTerms == 0 then
    cfg.searchTerms = M.DEFAULT_TERMS
  end

  cfg.collections = list(get, "rotate_collections")

  cfg.modes = {}
  for _, mode in ipairs(list(get, "rotate_modes")) do
    local m = string.lower(mode)
    if VALID_MODES[m] then
      table.insert(cfg.modes, m)
    end
  end
  if #cfg.modes == 0 then
    for _, m in ipairs(M.DEFAULT_MODES) do
      table.insert(cfg.modes, m)
    end
    if #cfg.collections > 0 then
      table.insert(cfg.modes, "collection")
    end
  end

  local range = str(get, "top_range", "1M")
  cfg.topRange = M.isTopRange(range) and range or "1M"

  cfg.pages = int(get, "pages", 5, 1, 10)
  cfg.cacheMinutes = int(get, "cache_minutes", 20, 0, 240)
  cfg.cacheKeep = int(get, "cache_keep", 150, 0, 2000)
  cfg.historyKeep = int(get, "history_keep", 150, 10, 2000)
  -- 0 means off; the rest of the plugin only ever looks at this one number.
  local autoMinutes = int(get, "auto_rotate_minutes", 60, 1, 1440)
  cfg.autoRotateMinutes = bool(get, "auto_rotate", true) and autoMinutes or 0
  cfg.autoStartDelay = int(get, "auto_rotate_start_delay", 2, 0, 120)
  cfg.autoJitter = int(get, "auto_rotate_jitter", 2, 0, 120)

  local applyTo = str(get, "apply_to", "all")
  cfg.applyTo = (applyTo == "focused") and "focused" or "all"

  local notifications = str(get, "notifications", "all")
  if notifications ~= "errors" and notifications ~= "off" then
    notifications = "all"
  end
  cfg.notifications = notifications

  cfg.favoritesDirSetting = str(get, "favorites_dir", "")
  cfg.cacheDirSetting = str(get, "cache_dir", "")
  return cfg
end

-- Resolves every directory the plugin touches. Favorites are user data and live under
-- the XDG data home; downloads and thumbnails are disposable and live under the cache.
function M.dirs(cfg)
  local home = noctalia.getenv("HOME") or ""
  local cacheHome = noctalia.getenv("XDG_CACHE_HOME")
  if cacheHome == nil or cacheHome == "" then
    cacheHome = home .. "/.cache"
  end
  local dataHome = noctalia.getenv("XDG_DATA_HOME")
  if dataHome == nil or dataHome == "" then
    dataHome = home .. "/.local/share"
  end

  local cacheRoot = cfg.cacheDirSetting ~= "" and noctalia.expandPath(cfg.cacheDirSetting) or (cacheHome .. "/drift")
  local favorites = cfg.favoritesDirSetting ~= "" and noctalia.expandPath(cfg.favoritesDirSetting) or (dataHome .. "/drift/favorites")
  local data = noctalia.pluginDataDir()
  if data == nil or data == "" then
    data = cacheRoot .. "/state"
  end

  local dataDir = string.gsub(data, "/+$", "")

  return {
    data = dataDir,
    cacheRoot = cacheRoot,
    wallpapers = cacheRoot .. "/wallpapers",
    thumbs = cacheRoot .. "/thumbs",
    favorites = favorites,
  }
end

return M
