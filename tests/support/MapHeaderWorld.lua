-- A generated world-manifest slice for fake field runtimes: the current-map
-- header facts runtime phone code reads (phone coverage and Mother's call
-- intro) on map records keyed like the real loader's world.

local MapHeaderWorld = {}

-- Returns a map-loader stand-in whose world holds one record per map id,
-- each with retail-permitting phone coverage and New Bark's call intro
-- unless a record override names other facts.
---@param mapIds integer[]
---@param overrides table<integer, table<string, unknown>>?
---@return { world: { maps: table[], byId: table<integer, integer> } }
function MapHeaderWorld.loader(mapIds, overrides)
  local maps, byId = {}, {}
  for index, mapId in ipairs(mapIds) do
    local record = { id = mapId, outgoingCalls = true, incomingCalls = true, momCallIntroParam = 10 }
    for key, value in pairs((overrides or {})[mapId] or {}) do
      record[key] = value
    end
    maps[index] = record
    byId[mapId] = index
  end
  return { world = { maps = maps, byId = byId } }
end

return MapHeaderWorld
