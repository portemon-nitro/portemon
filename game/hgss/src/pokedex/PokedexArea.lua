-- Typed habitat lists, region/time travel, and source marker placement
-- for one entry: namespace merging with only the authored route-pair
-- coalescing, region travel and refresh sequencing, and the marker pulse.
-- Pure policy over borrowed catalogs: no love, no I/O, no history writes.

local Errors = require("libs.errors.src.Errors")

---@class PokedexArea
---@field _catalog table<string, unknown> borrowed generated catalog
---@field _dex table<string, unknown> borrowed authoritative knowledge owner
---@field _species string entry species key
---@field _nationalUnlocked boolean whether kanto travel is permitted
---@field _playerX integer captured global block column
---@field _playerY integer captured global block row
---@field _time integer 0 morning, 1 day, 2 night
---@field _region string viewed map region
---@field _pendingTime integer? time applied at the refresh midpoint
---@field _pendingRegion string? region applied at the refresh midpoint
---@field _row integer zero-based list cursor
---@field _rows table[] merged typed rows
---@field _phase string rest or refresh
---@field _refreshQ integer blend coefficient while refreshing
---@field _refreshUp boolean whether the background refresh is still climbing
---@field _travelTicks integer remaining region movement updates
---@field _pulseTick integer marker pulse clock
---@field _blinkPhase integer 0 current-time markers, 1 other-time markers
local PokedexArea = {}
PokedexArea.__index = PokedexArea

PokedexArea.TIME_COUNT = 3
-- The separate background refresh value climbs by two to sixteen, then
-- falls back by two before region movement completes.
PokedexArea.REFRESH_STEP = 2
PokedexArea.REFRESH_TOP = 16
PokedexArea.REGION_TRAVEL_TICKS = 22
PokedexArea.PULSE_PERIOD = 30
PokedexArea.PULSE_TOP = 15
-- Only the authored Kanto route-pair variants coalesce into their base
-- route rows; no other neighboring areas merge.
PokedexArea.COALESCED_PAIRS = {
  ["dex-outdoor-64"] = "dex-outdoor-44",
  ["dex-outdoor-57"] = "dex-outdoor-68",
}

-- Extra fixed markers behind dungeons drawn without their own rectangle
-- (GetSpecialAreaMarkers/PlaceSpecialAreaMarkers in
-- pokedex_area_sprites.c): bit 0 selects one marker, bit 1 one marker,
-- bit 2 two markers, all shape 0 in SUB screen pixels. Only three of the
-- backed dungeon areas hit a set bit: dex-dungeon-23 (Diglett Cave,
-- map 0x6A, bit 0), dex-dungeon-11 (Ice Path, map 0x78, bit 1) and
-- dex-dungeon-13 (Dark Cave, map 0xB0, bit 2). Map ids 0x7B and
-- 0xED-0xEF name no area in the habitat lists, so no row can carry them.
PokedexArea.SPECIAL_MARKERS = {
  ["dex-dungeon-23"] = { { x = 148, y = 76 } },
  ["dex-dungeon-11"] = { { x = 236, y = 76 } },
  ["dex-dungeon-13"] = { { x = 228, y = 92 }, { x = 220, y = 124 } },
}

local function fail(message, context)
  Errors.raise("POKEDEX_INVALID", message, context)
end

---@param value unknown
---@param what string
---@return table<string, unknown>
local function checkTable(value, what)
  if type(value) ~= "table" then
    fail("area needs " .. what, {})
  end
  assert(type(value) == "table", "area reads its borrowed state")
  return value
end

---@param key string
---@return string coalesced representative map key
local function coalesceKey(key)
  return PokedexArea.COALESCED_PAIRS[key] or key
end

---@param args { catalog: table<string, unknown>, dex: table<string, unknown>, species: string, nationalUnlocked: boolean, playerPosition: table<string, unknown> }
---@return PokedexArea
function PokedexArea.new(args)
  if type(args) ~= "table" then
    fail("area needs a construction record", {})
  end
  assert(type(args) == "table", "area reads its construction record")
  local catalog = checkTable(args.catalog, "the generated catalog")
  if type(args.dex) ~= "table" then
    fail("area needs the knowledge owner", {})
  end
  if type(args.species) ~= "string" or args.species == "" then
    fail("area names its entry species", {})
  end
  local position = checkTable(args.playerPosition, "the captured player cell")
  if type(position.mapX) ~= "number" or type(position.mapY) ~= "number" then
    fail("area needs the captured global block cell", {})
  end
  local self = setmetatable({
    _catalog = catalog,
    _dex = args.dex,
    _species = args.species,
    _nationalUnlocked = args.nationalUnlocked == true,
    _playerX = position.mapX,
    _playerY = position.mapY,
    _time = 0,
    _region = "johto",
    _pendingTime = nil,
    _pendingRegion = nil,
    _row = 0,
    _rows = {},
    _phase = "rest",
    _refreshQ = 0,
    _refreshUp = true,
    _travelTicks = 0,
    _pulseTick = 0,
    _blinkPhase = 0,
  }, PokedexArea)
  self:_rebuild()
  return self
end

---@param list unknown
---@return string[] dense copy
local function copyKeys(list)
  local out = {}
  if type(list) ~= "table" then
    return out
  end
  for _, key in ipairs(list) do
    out[#out + 1] = key
  end
  return out
end

function PokedexArea:_rebuild()
  local catalog = self._catalog
  assert(type(catalog) == "table", "area reads its borrowed catalog")
  local habitats = checkTable(catalog.habitats, "habitats")
  local record = habitats[self._species]
  local rows = { { kind = "all" } }
  if type(record) == "table" then
    local times = { "morning", "day", "night" }
    local timeKey = times[self._time + 1]
    local timed = checkTable(record[timeKey], "the timed habitat set")
    local other = checkTable(record.other, "the other habitat set")
    local geometry = checkTable(catalog.areaGeometry, "area geometry")
    local order = catalog.areaOrder
    assert(type(order) == "table", "area reads the authored area order")
    local rank = {}
    for index, key in ipairs(order) do
      if rank[key] == nil then
        rank[key] = index
      end
    end
    local function rankOf(key)
      if rank[key] ~= nil then
        return rank[key]
      end
      return #order + 1
    end
    ---@param keys string[]
    ---@param kind string
    ---@param timedMember boolean
    ---@param otherMember boolean
    local function append(keys, kind, timedMember, otherMember)
      local seen = {}
      local merged = {}
      for _, key in ipairs(keys) do
        local representative = coalesceKey(key)
        if seen[representative] == nil then
          local geo = geometry[representative] or geometry[key]
          if type(geo) == "table" then
            local geoRecord = geo
            if geoRecord.region == self._region then
              seen[representative] = { mapKey = representative, timed = false, other = false }
              merged[#merged + 1] = seen[representative]
            end
          end
        end
        local entry = seen[representative]
        if entry ~= nil then
          if timedMember then
            entry.timed = true
          end
          if otherMember then
            entry.other = true
          end
        end
      end
      table.sort(merged, function(left, right)
        return rankOf(left.mapKey) < rankOf(right.mapKey)
      end)
      for _, entry in ipairs(merged) do
        rows[#rows + 1] = { kind = kind, mapKey = entry.mapKey, timed = entry.timed, other = entry.other }
      end
    end
    local timedOutdoor = copyKeys(checkTable(timed, "the timed habitat set").outdoor)
    local timedDungeon = copyKeys(checkTable(timed, "the timed habitat set").dungeon)
    local otherOutdoor = copyKeys(checkTable(other, "the other habitat set").outdoor)
    local otherDungeon = copyKeys(checkTable(other, "the other habitat set").dungeon)
    -- Every namespace follows the viewed region, timed and other alike.
    append(timedOutdoor, "outdoor", true, false)
    append(otherOutdoor, "outdoor", false, true)
    append(timedDungeon, "dungeon", true, false)
    append(otherDungeon, "dungeon", false, true)
  end
  self._rows = rows
  if self._row > #rows - 1 then
    self._row = #rows - 1
  end
  if self._row < 0 then
    self._row = 0
  end
end

---@return integer zero-based row count
function PokedexArea:rowCount()
  return #self._rows
end

---@return boolean
function PokedexArea:isRefreshing()
  return self._phase ~= "rest"
end

function PokedexArea:_beginRefresh()
  self._phase = "refresh"
  self._refreshQ = 0
  self._refreshUp = true
  self._travelTicks = PokedexArea.REGION_TRAVEL_TICKS
end

---@return string region the pan travels toward during a pending refresh
function PokedexArea:targetRegion()
  return self._pendingRegion or self._region
end

---@return integer daypart applied at or after the refresh midpoint
function PokedexArea:targetTime()
  return self._pendingTime or self._time
end

---@param time integer 0 morning, 1 day, 2 night
function PokedexArea:setTime(time)
  if time ~= 0 and time ~= 1 and time ~= 2 then
    fail("area times are morning, day, or night", { time = time })
  end
  if time == (self._pendingTime or self._time) then
    return
  end
  self._pendingTime = time
  self:_beginRefresh()
end

function PokedexArea:cycleTime()
  self:setTime((self._time + 1) % PokedexArea.TIME_COUNT)
end

---@param region string viewed map region
function PokedexArea:setRegion(region)
  if region ~= "johto" and region ~= "kanto" then
    fail("area regions are johto or kanto", { region = region })
  end
  if region == "kanto" and self._nationalUnlocked ~= true then
    return
  end
  if region == (self._pendingRegion or self._region) then
    return
  end
  self._pendingRegion = region
  self:_beginRefresh()
end

---@param row integer zero-based destination row
---@return boolean whether the destination was accepted
function PokedexArea:goRow(row)
  if type(row) ~= "number" or row % 1 ~= 0 then
    fail("area rows are zero-based indexes", {})
  end
  if self._phase ~= "rest" then
    return false
  end
  if row < 0 or row > #self._rows - 1 then
    return false
  end
  self._row = row
  return true
end

---@param delta integer -1 or 1
---@return boolean whether the move was accepted
function PokedexArea:moveRow(delta)
  if delta ~= 1 and delta ~= -1 then
    fail("area rows move one row at a time", { delta = delta })
  end
  return self:goRow(self._row + delta)
end

-- Advances refresh, map travel, and the marker pulse. Returns true when
-- habitat content or the marker sprite bank changes and the controller
-- must publish a replacement resource generation.
---@return boolean changed true when prepared page content changes
function PokedexArea:update()
  local changed = false
  if self._phase == "refresh" then
    if self._travelTicks > 0 then
      self._travelTicks = self._travelTicks - 1
    end
    if self._refreshUp == true then
      self._refreshQ = self._refreshQ + PokedexArea.REFRESH_STEP
      if self._refreshQ >= PokedexArea.REFRESH_TOP then
        self._refreshQ = PokedexArea.REFRESH_TOP
        self._refreshUp = false
        -- Rebuild the rows at the blend midpoint while the map pan keeps
        -- travelling: the source swaps content behind the darkest frame.
        if self._pendingTime ~= nil then
          self._time = self._pendingTime
          self._pendingTime = nil
        end
        if self._pendingRegion ~= nil then
          self._region = self._pendingRegion
          self._pendingRegion = nil
        end
        self._row = 0
        self:_rebuild()
        changed = true
      end
    elseif self._refreshQ > 0 then
      self._refreshQ = self._refreshQ - PokedexArea.REFRESH_STEP
      if self._refreshQ < 0 then
        self._refreshQ = 0
      end
    elseif self._travelTicks == 0 then
      self._phase = "rest"
      self._refreshQ = 0
      self._pulseTick = 0
      -- Settling restores the first marker bank: when the refresh ran
      -- on the alternate bank, that palette swap changes prepared
      -- sprite choices, so it publishes a replacement generation
      -- exactly like the midpoint rebuild.
      if self._blinkPhase ~= 0 then
        changed = true
      end
      self._blinkPhase = 0
    end
    return changed
  end
  self._pulseTick = self._pulseTick + 1
  if self._pulseTick % PokedexArea.PULSE_PERIOD == 0 then
    self._blinkPhase = self._blinkPhase == 0 and 1 or 0
    changed = true
  end
  return changed
end

---@return integer current pulse coefficient 0 through 15
function PokedexArea:alpha()
  local step = self._pulseTick % PokedexArea.PULSE_PERIOD
  if step <= PokedexArea.PULSE_TOP then
    return step
  end
  return PokedexArea.PULSE_PERIOD - step
end

---@param mapKey string
---@param row { timed: boolean?, other: boolean? } habitat row behind the marker
---@return { shape: string, palette: integer, position: { x: number, y: number }, visible: boolean } marker projection for one habitat row
function PokedexArea:_markerFor(mapKey, row)
  local catalog = self._catalog
  assert(type(catalog) == "table", "area reads its borrowed catalog")
  local geometry = checkTable(catalog.areaGeometry, "area geometry")
  local geo = checkTable(geometry[mapKey], "the habitat geometry")
  local regionOffset = 0
  if self._region == "kanto" then
    regionOffset = 22
  end
  local position
  if geo.kind == "dungeon" then
    local at = checkTable(geo.position, "the dungeon placement")
    local offset = checkTable(geo.markerOffsetPx, "the dungeon marker pixel offset")
    if type(offset.x) ~= "number" or offset.x % 1 ~= 0 then
      fail("dungeon x offset is an integer", {})
    end
    if type(offset.y) ~= "number" or offset.y % 1 ~= 0 then
      fail("dungeon y offset is an integer", {})
    end
    position = { x = 8 * (at.x - regionOffset) + 68 + offset.x, y = 8 * at.y + 44 + offset.y }
  else
    local rect = checkTable(geo.rect, "the outdoor rect")
    position = {
      x = 8 * (rect.x - regionOffset) + 4 * rect.width + 64,
      y = 8 * rect.y + 4 * rect.height + 40,
    }
  end
  local visible = self._phase ~= "refresh"
    and ((self._blinkPhase == 0 and row.timed == true) or (self._blinkPhase == 1 and row.other == true))
  return { shape = "area", palette = self._blinkPhase, position = position, visible = visible }
end

---@return { x: integer, y: integer, visible: boolean } detached player marker projection
function PokedexArea:playerView()
  local column = self._playerX
  local x = column
  if column >= 23 then
    x = column - 22
  end
  -- The source keeps the player marker visible only when the viewed
  -- region matches the player's block column, and hides it through the
  -- refresh transition until the new region settles.
  local visible
  if self._region == "kanto" then
    visible = column >= 23
  else
    visible = column < 23
  end
  if self._phase == "refresh" then
    visible = false
  end
  return { x = x, y = self._playerY, visible = visible }
end

---@return { time: integer, region: string, row: integer, scrollbar: { length: integer, position: integer, top: integer, bottom: integer }?, scroll: { offset: integer }?, rows: { kind: string, mapKey: string?, timed: boolean?, other: boolean? }[], mapOffset: integer, markers: { shape: string, palette: integer, position: { x: number, y: number }, visible: boolean }[], specialMarkers: { shape: string, palette: integer, position: { x: number, y: number }, visible: boolean, mapKey: string }[], player: { x: integer, y: integer, visible: boolean }, alpha: integer, phase: string, refresh: integer } detached area projection
function PokedexArea:view()
  local rows = {}
  for _, row in ipairs(self._rows) do
    if row.kind == "all" then
      rows[#rows + 1] = { kind = "all" }
    else
      rows[#rows + 1] = { kind = row.kind, mapKey = row.mapKey, timed = row.timed, other = row.other }
    end
  end
  local markers = {}
  for position = 2, #self._rows do
    local row = self._rows[position]
    assert(type(row.mapKey) == "string", "habitat rows carry their map key")
    local marker = self:_markerFor(row.mapKey, row)
    markers[#markers + 1] = marker
  end
  local specialMarkers = {}
  for position = 2, #self._rows do
    local row = self._rows[position]
    if row.kind == "dungeon" and type(row.mapKey) == "string" then
      local extras = PokedexArea.SPECIAL_MARKERS[row.mapKey]
      if type(extras) == "table" then
        for _, spot in ipairs(extras) do
          specialMarkers[#specialMarkers + 1] = {
            shape = "area",
            palette = self._blinkPhase,
            position = { x = spot.x, y = spot.y },
            visible = self._phase ~= "refresh"
              and ((self._blinkPhase == 0 and row.timed == true) or (self._blinkPhase == 1 and row.other == true)),
            mapKey = row.mapKey,
          }
        end
      end
    end
  end
  local mapOffset = -72
  if self._region == "kanto" then
    mapOffset = 104
  end
  return {
    time = self._time,
    region = self._region,
    row = self._row,
    rows = rows,
    mapOffset = mapOffset,
    markers = markers,
    specialMarkers = specialMarkers,
    player = self:playerView(),
    alpha = self:alpha(),
    phase = self._phase,
    refresh = self._refreshQ,
  }
end

return PokedexArea
