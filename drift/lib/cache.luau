--!nonstrict
-- Keeps the downloaded-wallpaper cache bounded. One shell pipeline does the whole
-- job (newest `keep` files stay), which is cheaper than stat-ing every file from Luau.
-- Only files named wallhaven-* are ever touched, and the active wallpaper is skipped.

local M = {}

local SCRIPT = [[cd -- "$1" 2>/dev/null || exit 0
ls -1t | tail -n +"$(($2 + 1))" | while IFS= read -r f; do
  case "$f" in
    wallhaven-*) [ "$f" = "$3" ] || rm -f -- "$f" ;;
  esac
done]]

-- keep <= 0 disables pruning. done(ok) is optional.
function M.prune(dir, keep, protectName, done)
  if keep <= 0 then
    if done ~= nil then
      done(true)
    end
    return
  end
  local started = noctalia.runAsync({ "sh", "-c", SCRIPT, "sh", dir, tostring(keep), protectName or "" }, function(res)
    if done ~= nil then
      done(res.exitCode == 0)
    end
  end, 30000)
  if not started and done ~= nil then
    done(false)
  end
end

return M
