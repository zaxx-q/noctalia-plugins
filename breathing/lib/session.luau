--!nonstrict
-- Absolute millisecond boundaries keep the panel and service in step even
-- when a callback arrives late or a phase lasts half a second past a tick.
local Session = {}
Session.ids = { "deep", "478", "box", "equal", "resonance", "alternate" }
Session.rhythms = {
  deep = { 4, 4, 4, 0 },
  ["478"] = { 4, 7, 8, 0 },
  box = { 4, 4, 4, 4 },
  equal = { 4, 0, 4, 0 },
  resonance = { 5.5, 0, 5.5, 0 },
  alternate = { 4, 0, 4, 2 },
}
local phases = { "inhale", "hold", "exhale", "rest" }

function Session.new(id, minutes, now)
  local rhythm = Session.rhythms[id]
  if not rhythm or not minutes or minutes < 1 or minutes > 30 or minutes % 1 ~= 0 then
    return nil
  end
  local length = 0
  for _, seconds in ipairs(rhythm) do
    length += seconds * 1000
  end
  local cycles = math.floor(minutes * 60000 / length)
  return { id = id, start = now, length = length, cycles = cycles, duration = cycles * length }
end

function Session.at(session, now)
  local elapsed = math.max(0, (session.paused or now) - session.start)
  if elapsed >= session.duration then
    return nil
  end
  local offset = elapsed % session.length
  for i, seconds in ipairs(Session.rhythms[session.id]) do
    local ms = seconds * 1000
    if offset < ms then
      local progress = offset / ms
      return {
        phase = phases[i], cycle = math.floor(elapsed / session.length) + 1,
        remaining = session.duration - elapsed, phaseMs = ms - offset,
        expansion = ({ progress, 1, 1 - progress, 0 })[i],
      }
    end
    offset -= ms
  end
  return nil
end

function Session.clock(ms)
  local seconds = math.ceil(ms / 1000)
  return string.format("%d:%02d", seconds // 60, seconds % 60)
end

function Session.send(action, payload)
  noctalia.state.set("command", { action = action, payload = payload or "", time = noctalia.nowMs() })
end

return Session
