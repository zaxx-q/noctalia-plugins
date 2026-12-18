--!nonstrict
local Navigation = {}

function Navigation.new(columns, pageSize)
  local cursor = 1
  local confirmId = nil
  local offsets = {
    left = -1,
    right = 1,
    up = -columns,
    down = columns,
    page_up = -pageSize,
    page_down = pageSize,
  }
  local navigation = {}

  function navigation.cancelRemoval()
    confirmId = nil
  end

  function navigation.reset()
    cursor = 1
    navigation.cancelRemoval()
  end

  -- The second request for the same favorite confirms its removal.
  function navigation.confirmRemoval(id)
    if confirmId == id then
      navigation.cancelRemoval()
      return true
    end
    confirmId = id
    return false
  end

  function navigation.move(action, count)
    local last = math.max(1, count)
    local offset = offsets[action]
    if offset ~= nil then
      cursor = math.clamp(cursor + offset, 1, last)
    elseif action == "next_item" then
      cursor = cursor % last + 1
    elseif action == "previous_item" then
      cursor = (cursor - 2) % last + 1
    elseif action == "first_item" then
      cursor = 1
    elseif action == "last_item" then
      cursor = last
    end
    navigation.cancelRemoval()
  end

  function navigation.selected(items)
    -- A live refresh can shrink the list. An empty list still starts at page one.
    cursor = math.clamp(cursor, 1, math.max(1, #items))
    return items[cursor]
  end

  function navigation.view(items)
    local selected = navigation.selected(items)
    local page = math.floor((cursor - 1) / pageSize) + 1
    local first = (page - 1) * pageSize + 1
    local visible = {}
    for i = first, math.min(first + pageSize - 1, #items) do
      table.insert(visible, items[i])
    end
    return {
      visible = visible,
      selected = selected,
      page = page,
      pages = math.max(1, math.ceil(#items / pageSize)),
      confirmId = confirmId,
    }
  end

  return navigation
end

return Navigation
