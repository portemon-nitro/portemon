-- Strict source-independent manifest shape for the HGSS Pokegear family:
-- six-skin planes, anchored animation frames, and the immutable
-- contact/map/radio semantic catalogs. Custom source-neutral records
-- validate here without ROM identities; producer/audit boundaries use
-- validate, while warm runtime reads trust the published receipt.

local Contract = require("libs.assets.src.DerivedAssetContract")
local Errors = require("libs.errors.src.Errors")

local PokegearAssetSchema = { SCHEMA = Contract.pokegear.schema }

PokegearAssetSchema.ERROR = {
  SCHEMA_MISMATCH = "POKEGEAR_SCHEMA_MISMATCH",
  SHAPE_INVALID = "POKEGEAR_SHAPE_INVALID",
  DUPLICATE_KEY = "POKEGEAR_DUPLICATE_KEY",
  DANGLING_REFERENCE = "POKEGEAR_DANGLING_REFERENCE",
}

local ASSET_PREFIX = "assets/generated/pokegear/"

local ROOT_FIELDS = {
  schema = true,
  skins = true,
  shell = true,
  configure = true,
  phone = true,
  map = true,
  fly = true,
  radio = true,
  catalog = true,
  text = true,
  sequences = true,
}

local CATALOG_FIELDS = {
  contacts = true,
  contactOrder = true,
  callDefinitions = true,
  callTriggers = true,
  rematches = true,
  gifts = true,
  momPurchases = true,
  locations = true,
  flypoints = true,
  reception = true,
  shows = true,
  radioEffects = true,
  radioAudio = true,
  landmarkLabels = true,
  regionMap = true,
  outbreakMaps = true,
  outbreakOrder = true,
  talkMaps = true,
}

local PLAY_MODES = {
  forward = true,
  forward_loop = true,
  reverse = true,
  reverse_loop = true,
}

local function fail(code, message, context)
  return Errors.new(code, message, context or {})
end

local function isInteger(value)
  return type(value) == "number" and value % 1 == 0
end

local function checkAssetPath(path, label)
  if type(path) ~= "string" or path:sub(1, #ASSET_PREFIX) ~= ASSET_PREFIX then
    return fail(
      PokegearAssetSchema.ERROR.SHAPE_INVALID,
      label .. " must reference a pokegear-owned asset",
      { label = label }
    )
  end
  if path:find("\\", 1, true) then
    return fail(
      PokegearAssetSchema.ERROR.SHAPE_INVALID,
      label .. " must use canonical asset path separators",
      { label = label }
    )
  end
  for component in (path:sub(#ASSET_PREFIX + 1) .. "/"):gmatch("(.-)/") do
    if component == "" or component == "." or component == ".." or component:find("\0", 1, true) then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        label .. " must stay within the pokegear asset family",
        { label = label }
      )
    end
  end
  return nil
end

local function checkVisual(visual, label)
  if type(visual) ~= "table" then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " must be a visual record", { label = label })
  end
  for _, key in ipairs({ "image", "width", "height", "anchorX", "anchorY" }) do
    if visual[key] == nil then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " is missing " .. key, { label = label })
    end
  end
  for key in pairs(visual) do
    if key ~= "image" and key ~= "width" and key ~= "height" and key ~= "anchorX" and key ~= "anchorY" then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        label .. " has unexpected key " .. tostring(key),
        { label = label }
      )
    end
  end
  local pathError = checkAssetPath(visual.image, label .. ".image")
  if pathError then
    return pathError
  end
  for _, key in ipairs({ "width", "height" }) do
    if not isInteger(visual[key]) or visual[key] <= 0 then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        label .. "." .. key .. " must be a positive integer",
        { label = label }
      )
    end
  end
  for _, key in ipairs({ "anchorX", "anchorY" }) do
    if not isInteger(visual[key]) then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        label .. "." .. key .. " must be an integer source-local anchor",
        { label = label }
      )
    end
  end
  return nil
end

local function checkFrame(frame, label)
  if type(frame) ~= "table" then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " must be a rendered frame", { label = label })
  end
  local duration = frame.durationTicks ~= nil and frame.durationTicks or frame.duration
  local visualError = checkVisual({
    image = frame.image,
    width = frame.width,
    height = frame.height,
    anchorX = frame.anchorX,
    anchorY = frame.anchorY,
  }, label)
  if visualError then
    return visualError
  end
  if not isInteger(duration) or duration <= 0 then
    return fail(
      PokegearAssetSchema.ERROR.SHAPE_INVALID,
      label .. " must carry a positive source duration",
      { label = label }
    )
  end
  for key in pairs(frame) do
    if
      key ~= "image"
      and key ~= "width"
      and key ~= "height"
      and key ~= "anchorX"
      and key ~= "anchorY"
      and key ~= "duration"
      and key ~= "durationTicks"
    then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        label .. " has unexpected key " .. tostring(key),
        { label = label }
      )
    end
  end
  return nil
end

-- Loop behavior stays a source play mode plus a loop-start frame, never a
-- boolean flag or a frame-rate shorthand.
local function checkAnimation(record, label)
  if type(record) ~= "table" or type(record.frames) ~= "table" or #record.frames == 0 then
    return fail(
      PokegearAssetSchema.ERROR.SHAPE_INVALID,
      label .. " must carry ordered animation frames",
      { label = label }
    )
  end
  for key in pairs(record) do
    if
      key ~= "frames"
      and key ~= "playMode"
      and key ~= "loopStart"
      and key ~= "loopStartFrameIdx"
      and key ~= "loopStartFrame"
    then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        label .. " has unexpected key " .. tostring(key),
        { label = label }
      )
    end
  end
  if type(record.playMode) ~= "string" or not PLAY_MODES[record.playMode] then
    return fail(
      PokegearAssetSchema.ERROR.SHAPE_INVALID,
      label .. " must carry a source play mode, never a boolean",
      { label = label }
    )
  end
  local loopStart = record.loopStart
  if loopStart == nil then
    loopStart = record.loopStartFrameIdx
  end
  if loopStart == nil then
    loopStart = record.loopStartFrame
  end
  if not isInteger(loopStart) or loopStart < 0 or loopStart >= #record.frames then
    return fail(
      PokegearAssetSchema.ERROR.SHAPE_INVALID,
      label .. " must carry its source loop-start frame",
      { label = label }
    )
  end
  if record.fps ~= nil then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " carries no frame rate shorthand", { label = label })
  end
  for index, frame in ipairs(record.frames) do
    local frameError = checkFrame(frame, label .. ".frames[" .. index .. "]")
    if frameError then
      return frameError
    end
  end
  return nil
end

-- Sections carry nested visuals and animations under app-owned role names;
-- any table shaped like a visual or an animation is validated as one.
local function checkSectionVisuals(node, label)
  if type(node) ~= "table" then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " must be a record", { label = label })
  end
  if next(node) == nil then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " must not be empty", { label = label })
  end
  if node.image ~= nil then
    return checkVisual(node, label)
  end
  if node.frames ~= nil then
    return checkAnimation(node, label)
  end
  for key, child in pairs(node) do
    if type(child) == "table" then
      local childError = checkSectionVisuals(child, label .. "." .. tostring(key))
      if childError then
        return childError
      end
    elseif type(child) ~= "number" and type(child) ~= "string" and type(child) ~= "boolean" then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        label .. "." .. tostring(key) .. " must be a visual, animation, or scalar",
        { label = label }
      )
    end
  end
  return nil
end

local function checkSkins(value)
  if type(value) ~= "table" then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "skins must list the six source skins", {})
  end
  local count, seen = 0, {}
  local visualKeys, numericKeys = {}, {}
  for key, entry in pairs(value) do
    count = count + 1
    if type(entry) == "number" then
      if not isInteger(key) or key < 1 or key > 6 then
        return fail(
          PokegearAssetSchema.ERROR.SHAPE_INVALID,
          "skins numeric keys must be the dense 1..6 list",
          { key = key }
        )
      end
      numericKeys[key] = true
      if not isInteger(entry) or entry < 0 or entry > 5 or seen[entry] then
        return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "skins carries an invalid skin identity", { key = key })
      end
      seen[entry] = true
    elseif type(entry) == "table" and entry.image ~= nil then
      local visualError = checkVisual(entry, "skins." .. tostring(key))
      if visualError then
        return visualError
      end
      if not isInteger(key) or key < 0 or key > 5 then
        return fail(
          PokegearAssetSchema.ERROR.SHAPE_INVALID,
          "skins visual keys must be the source identities 0..5",
          { key = key }
        )
      end
      if seen[key] then
        return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "skins carries a duplicate skin", { key = key })
      end
      visualKeys[key] = true
      seen[key] = true
    else
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        "skins entries are skin identities or compiled visuals",
        { key = key }
      )
    end
  end
  if count ~= 6 then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "skins must list exactly six source skins", { count = count })
  end
  -- One branch only: dense numeric list keys 1..6, or visual keys
  -- exactly the source identities 0..5. Mixed shapes are corrupt.
  local function keySetComplete(set, first, last)
    for expected = first, last do
      if set[expected] ~= true then
        return false
      end
    end
    return true
  end
  if next(visualKeys) ~= nil then
    if next(numericKeys) ~= nil or not keySetComplete(visualKeys, 0, 5) then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "skins visual keys must be exactly 0..5", {})
    end
  elseif not keySetComplete(numericKeys, 1, 6) then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "skins numeric keys must be exactly 1..6", {})
  end
  return nil
end

local function checkNamespacedKey(key, label)
  if type(key) ~= "string" or key == "" or key:find(".", 1, true) == nil then
    return fail(
      PokegearAssetSchema.ERROR.SHAPE_INVALID,
      label .. " must carry a namespaced semantic key",
      { label = label }
    )
  end
  return nil
end

local LOCATION_FIELDS = {
  mapId = 65535,
  mapSymbol = false,
  x = 255,
  y = 255,
  width = 15,
  height = 15,
  objXOffset = 15,
  objYOffset = 15,
  flavorEntry = 255,
  previewBlock = 255,
  sectionEntry = 65535,
  overlay = false,
}
local LOCATION_OVERLAY_FIELDS = { srcX = 255, srcY = 255, width = 255, height = 255 }
local FLYPOINT_FIELDS = {
  nameMapId = 65535,
  nameSectionEntry = 65535,
  warpMapId = 65535,
  key = false,
  flypoint = 255,
  x = 255,
  y = 255,
  width = 15,
  height = 15,
  overlay = false,
}
local FLYPOINT_OVERLAY_FIELDS = { srcX = 255, srcY = 255, destX = 15, destY = 15, width = 15, height = 15 }

-- Exact-key record whose integer fields are bounded to [0, max]; a false max
-- marks a field the caller validates itself.
local function checkBoundedRecord(record, fields, label)
  if type(record) ~= "table" then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " must be a record", {})
  end
  for key in pairs(record) do
    if fields[key] == nil then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " has unexpected key " .. tostring(key), {})
    end
  end
  for key, max in pairs(fields) do
    local field = record[key]
    if field == nil then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " is missing " .. key, {})
    end
    if max and (not isInteger(field) or field < 0 or field > max) then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        label .. "." .. key .. " must be an integer in [0, " .. max .. "]",
        {}
      )
    end
  end
  return nil
end

local function checkRegionMapList(list, fields, overlayFields, label, expectedCount)
  if type(list) ~= "table" or #list == 0 then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " must be a non-empty record list", {})
  end
  if expectedCount ~= nil and #list ~= expectedCount then
    return fail(
      PokegearAssetSchema.ERROR.SHAPE_INVALID,
      label .. " must carry exactly " .. tostring(expectedCount) .. " source records",
      { count = #list }
    )
  end
  for key in pairs(list) do
    if not isInteger(key) or key < 1 or key > #list then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " must be a dense list", {})
    end
  end
  local seenFlypointKeys, seenLocationCells = {}, {}
  for index, record in ipairs(list) do
    local recordLabel = label .. "[" .. index .. "]"
    local recordError = checkBoundedRecord(record, fields, recordLabel)
    if recordError then
      return recordError
    end
    -- World-plane bounds: the map plane is 47x20 tiles and every
    -- record rect sits inside it with a positive size.
    if record.width < 1 or record.height < 1 or record.x + record.width > 47 or record.y + record.height > 20 then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, recordLabel .. " rect escapes the 47x20 world plane", {})
    end
    if fields == LOCATION_FIELDS then
      if record.previewBlock > 20 then
        return fail(
          PokegearAssetSchema.ERROR.SHAPE_INVALID,
          recordLabel .. ".previewBlock escapes the preview atlas",
          {}
        )
      end
      local cell = tostring(record.mapId) .. "@" .. tostring(record.x) .. "," .. tostring(record.y)
      if seenLocationCells[cell] == true then
        return fail(PokegearAssetSchema.ERROR.DUPLICATE_KEY, recordLabel .. " repeats a location cell", { key = cell })
      end
      seenLocationCells[cell] = true
    end
    if fields.mapSymbol == false and (type(record.mapSymbol) ~= "string" or record.mapSymbol == "") then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, recordLabel .. ".mapSymbol must be a string", {})
    end
    if fields == FLYPOINT_FIELDS then
      local keyError = checkNamespacedKey(record.key, recordLabel .. ".key")
      if keyError then
        return keyError
      end
      if seenFlypointKeys[record.key] == true then
        return fail(
          PokegearAssetSchema.ERROR.DUPLICATE_KEY,
          recordLabel .. ".key repeats a flypoint key",
          { key = record.key }
        )
      end
      seenFlypointKeys[record.key] = true
    end
    local overlayError = checkBoundedRecord(record.overlay, overlayFields, recordLabel .. ".overlay")
    if overlayError then
      return overlayError
    end
  end
  return nil
end

local function checkRegionMap(value)
  if type(value) ~= "table" then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "catalog.regionMap must be a record", {})
  end
  for key in pairs(value) do
    if key ~= "locations" and key ~= "flypoints" then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "catalog.regionMap has unexpected key " .. tostring(key), {})
    end
  end
  -- The source tables are fixed-size: 100 locations, 27 flypoints
  -- (PGMAP_NUM_LOCATIONS / PGMAP_NUM_FLYPOINTS).
  return checkRegionMapList(
    value.locations,
    LOCATION_FIELDS,
    LOCATION_OVERLAY_FIELDS,
    "catalog.regionMap.locations",
    100
  ) or checkRegionMapList(
    value.flypoints,
    FLYPOINT_FIELDS,
    FLYPOINT_OVERLAY_FIELDS,
    "catalog.regionMap.flypoints",
    27
  )
end

local REMATCH_ENTRIES = 6
-- Native rematch set sentinels: TRAINER_NONE ends a scan and 0xFFFF is the
-- source's hole. Both stay inside the native u16 trainer number domain.
local TRAINER_NONE = 0
local MAX_TRAINER_ID = 0xFFFF

-- Native rematch sets keyed by the base trainer a phonebook entry names:
-- exactly six ordered source entries per row, the first repeating the row's
-- own base trainer, all inside the native trainer number domain. A
-- source-neutral custom catalog may carry no rematch sets; a catalog that
-- carries any must carry complete rows, and the ROM producer refuses an empty
-- source table before it can reach this contract.
---@param value unknown
---@return Errors.Error|nil
local function checkRematches(value)
  if type(value) ~= "table" then
    return fail(
      PokegearAssetSchema.ERROR.SHAPE_INVALID,
      "catalog.rematches must map base trainers to their source rows",
      {}
    )
  end
  for base, entries in pairs(value) do
    local label = "catalog.rematches[" .. tostring(base) .. "]"
    if not isInteger(base) or base < 1 or base > MAX_TRAINER_ID then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " must name a native base trainer", {})
    end
    if type(entries) ~= "table" or #entries ~= REMATCH_ENTRIES then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " must carry six ordered source entries", {})
    end
    if entries[1] ~= base then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " must open with its own base trainer", {})
    end
    for position = 1, REMATCH_ENTRIES do
      local trainer = entries[position]
      if not isInteger(trainer) or trainer < TRAINER_NONE or trainer > MAX_TRAINER_ID then
        return fail(
          PokegearAssetSchema.ERROR.SHAPE_INVALID,
          label .. " entry " .. position .. " must be a native trainer or a source sentinel",
          {}
        )
      end
    end
  end
  return nil
end

local function checkOutbreakMaps(value)
  if type(value) ~= "table" then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "catalog.outbreakMaps must be a record list", {})
  end
  local count = 0
  for key in pairs(value) do
    if not isInteger(key) or key < 1 then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        "catalog.outbreakMaps must be a dense list",
        { key = tostring(key) }
      )
    end
    count = count + 1
  end
  for index = 1, count do
    if value[index] == nil then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        "catalog.outbreakMaps must be a dense list",
        { index = index }
      )
    end
  end
  local previousMapId = nil
  for index = 1, count do
    local record = value[index]
    local label = "catalog.outbreakMaps[" .. index .. "]"
    if type(record) ~= "table" then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " must be a record", {})
    end
    for key in pairs(record) do
      if key ~= "mapId" and key ~= "mapSymbol" and key ~= "memberId" and key ~= "sectionEntry" then
        return fail(
          PokegearAssetSchema.ERROR.SHAPE_INVALID,
          label .. " has unexpected key " .. tostring(key),
          { label = label }
        )
      end
    end
    for _, key in ipairs({ "mapId", "mapSymbol", "memberId", "sectionEntry" }) do
      if record[key] == nil then
        return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " is missing " .. key, { label = label })
      end
    end
    if not isInteger(record.mapId) or record.mapId < 0 then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. ".mapId must be a non-negative integer", {})
    end
    if type(record.mapSymbol) ~= "string" or record.mapSymbol == "" then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. ".mapSymbol must be a non-empty string", {})
    end
    if not isInteger(record.memberId) or record.memberId < 0 or record.memberId >= 255 then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        label .. ".memberId must name an ordinary encounter member",
        {}
      )
    end
    if not isInteger(record.sectionEntry) or record.sectionEntry < 0 then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. ".sectionEntry must be a non-negative integer", {})
    end
    if previousMapId ~= nil then
      if record.mapId == previousMapId then
        return fail(PokegearAssetSchema.ERROR.DUPLICATE_KEY, label .. " repeats map id " .. tostring(record.mapId), {})
      end
      if record.mapId < previousMapId then
        return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "catalog.outbreakMaps must be sorted by mapId", {})
      end
    end
    previousMapId = record.mapId
  end
  return nil
end

-- The talk broadcast candidate maps: ordinary encounter headers sorted
-- uniquely by map id, carrying their region, landmark section, and
-- encounter member for the runtime species projection.
local function checkTalkMaps(value)
  if type(value) ~= "table" then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "catalog.talkMaps must be a record list", {})
  end
  local count = 0
  for key in pairs(value) do
    if not isInteger(key) or key < 1 then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        "catalog.talkMaps must be a dense list",
        { key = tostring(key) }
      )
    end
    count = count + 1
  end
  for index = 1, count do
    if value[index] == nil then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "catalog.talkMaps must be a dense list", { index = index })
    end
  end
  local previousMapId = nil
  for index = 1, count do
    local record = value[index]
    local label = "catalog.talkMaps[" .. index .. "]"
    if type(record) ~= "table" then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " must be a record", {})
    end
    for key in pairs(record) do
      if key ~= "mapId" and key ~= "mapSymbol" and key ~= "region" and key ~= "sectionEntry" and key ~= "memberId" then
        return fail(
          PokegearAssetSchema.ERROR.SHAPE_INVALID,
          label .. " has unexpected key " .. tostring(key),
          { label = label }
        )
      end
    end
    for _, key in ipairs({ "mapId", "mapSymbol", "region", "sectionEntry", "memberId" }) do
      if record[key] == nil then
        return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " is missing " .. key, { label = label })
      end
    end
    if not isInteger(record.mapId) or record.mapId < 0 then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. ".mapId must be a non-negative integer", {})
    end
    if type(record.mapSymbol) ~= "string" or record.mapSymbol == "" then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. ".mapSymbol must be a non-empty string", {})
    end
    if record.region ~= "JOHTO" and record.region ~= "KANTO" then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. ".region must name a native region", {})
    end
    if not isInteger(record.memberId) or record.memberId < 0 or record.memberId >= 255 then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        label .. ".memberId must name an ordinary encounter member",
        {}
      )
    end
    if not isInteger(record.sectionEntry) or record.sectionEntry < 0 then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. ".sectionEntry must be a non-negative integer", {})
    end
    if previousMapId ~= nil then
      if record.mapId == previousMapId then
        return fail(PokegearAssetSchema.ERROR.DUPLICATE_KEY, label .. " repeats map id " .. tostring(record.mapId), {})
      end
      if record.mapId < previousMapId then
        return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "catalog.talkMaps must be sorted by mapId", {})
      end
    end
    previousMapId = record.mapId
  end
  return nil
end

local OUTBREAK_METHODS = { land = true, surf = true, fish = true }

local function checkOutbreakOrder(value, outbreakMaps)
  if type(value) ~= "table" then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "catalog.outbreakOrder must be a record list", {})
  end
  local count = 0
  for key in pairs(value) do
    if not isInteger(key) or key < 1 then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        "catalog.outbreakOrder must be a dense list",
        { key = tostring(key) }
      )
    end
    count = count + 1
  end
  for index = 1, count do
    if value[index] == nil then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "catalog.outbreakOrder must be a dense list", {
        index = index,
      })
    end
  end
  local knownMapIds = {}
  for _, binding in ipairs(outbreakMaps) do
    knownMapIds[binding.mapId] = true
  end
  local seenMapIds = {}
  for index = 1, count do
    local record = value[index]
    local label = "catalog.outbreakOrder[" .. index .. "]"
    if type(record) ~= "table" then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " must be a record", {})
    end
    for key in pairs(record) do
      if key ~= "mapId" and key ~= "method" then
        return fail(
          PokegearAssetSchema.ERROR.SHAPE_INVALID,
          label .. " has unexpected key " .. tostring(key),
          { label = label }
        )
      end
    end
    for _, key in ipairs({ "mapId", "method" }) do
      if record[key] == nil then
        return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " is missing " .. key, { label = label })
      end
    end
    if not isInteger(record.mapId) or record.mapId < 0 then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. ".mapId must be a non-negative integer", {})
    end
    if OUTBREAK_METHODS[record.method] ~= true then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        label .. ".method must name an outbreak method category",
        { label = label }
      )
    end
    if not knownMapIds[record.mapId] then
      return fail(
        PokegearAssetSchema.ERROR.DANGLING_REFERENCE,
        label .. ".mapId must reference catalog.outbreakMaps",
        { label = label, mapId = record.mapId }
      )
    end
    if seenMapIds[record.mapId] then
      return fail(
        PokegearAssetSchema.ERROR.DUPLICATE_KEY,
        label .. " repeats map id " .. tostring(record.mapId),
        { label = label }
      )
    end
    seenMapIds[record.mapId] = true
  end
  return nil
end

local function checkCatalog(value)
  if type(value) ~= "table" then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "catalog must be a record", {})
  end
  for key in pairs(value) do
    if not CATALOG_FIELDS[key] then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "catalog has unexpected key " .. tostring(key), {})
    end
  end
  for key in pairs(CATALOG_FIELDS) do
    if value[key] == nil and key ~= "landmarkLabels" then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "catalog is missing " .. key, {})
    end
  end
  if type(value.radioAudio) ~= "table" then
    return fail(
      PokegearAssetSchema.ERROR.SHAPE_INVALID,
      "catalog.radioAudio must map semantic playback roles to canonical audio symbols",
      {}
    )
  end
  for role, canonical in pairs(value.radioAudio) do
    if type(role) ~= "string" or role == "" then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        "catalog.radioAudio roles must be nonempty strings",
        { role = tostring(role) }
      )
    end
    if type(canonical) ~= "string" or canonical == "" then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        "catalog.radioAudio[" .. role .. "] must name a canonical audio symbol",
        { role = role }
      )
    end
  end
  if type(value.callDefinitions) == "table" and #value.callDefinitions > 0 then
    local labels = value.landmarkLabels
    if
      type(labels) ~= "table"
      or not isInteger(labels.bank)
      or labels.bank < 0
      or not isInteger(labels.fallbackBank)
      or labels.fallbackBank < 0
      or not isInteger(labels.fallbackEntry)
      or labels.fallbackEntry < 0
    then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "catalog.landmarkLabels must carry message references", {})
    end
  end
  local regionMapError = checkRegionMap(value.regionMap)
  if regionMapError then
    return regionMapError
  end
  local outbreakMapsError = checkOutbreakMaps(value.outbreakMaps)
  if outbreakMapsError then
    return outbreakMapsError
  end
  local outbreakOrderError = checkOutbreakOrder(value.outbreakOrder, value.outbreakMaps)
  if outbreakOrderError then
    return outbreakOrderError
  end
  local talkMapsError = checkTalkMaps(value.talkMaps)
  if talkMapsError then
    return talkMapsError
  end
  if type(value.contacts) ~= "table" then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "catalog.contacts must be a record list", {})
  end
  local contactKeys = {}
  for index, contact in ipairs(value.contacts) do
    local label = "catalog.contacts[" .. index .. "]"
    if type(contact) ~= "table" then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " must be a record", {})
    end
    local keyError = checkNamespacedKey(contact.key, label .. ".key")
    if keyError then
      return keyError
    end
    if contactKeys[contact.key] then
      return fail(
        PokegearAssetSchema.ERROR.DUPLICATE_KEY,
        "duplicate contact key " .. contact.key,
        { key = contact.key }
      )
    end
    contactKeys[contact.key] = true
    if type(value.callDefinitions) == "table" and #value.callDefinitions > 0 then
      if
        type(contact.messageBank) ~= "number"
        or type(contact.name) ~= "table"
        or contact.name.bank ~= contact.messageBank
        or contact.name.entry ~= 0
      then
        return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " must resolve its name from bank entry zero", {})
      end
      if not isInteger(contact.mapSectionNativeId) or contact.mapSectionNativeId < 0 then
        return fail(
          PokegearAssetSchema.ERROR.SHAPE_INVALID,
          label .. ".mapSectionNativeId must name its map's native section",
          {}
        )
      end
      if not isInteger(contact.wildEncounterMemberId) or contact.wildEncounterMemberId < 0 then
        return fail(
          PokegearAssetSchema.ERROR.SHAPE_INVALID,
          label .. ".wildEncounterMemberId must name its map's wild encounter member",
          {}
        )
      end
      local class = contact.class
      if type(class) ~= "table" then
        return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. ".class must carry a native class rule", {})
      end
      if class.kind == "blank" then
        if class.bank ~= nil or class.entry ~= nil then
          return fail(
            PokegearAssetSchema.ERROR.SHAPE_INVALID,
            label .. ".class blank rule has no message reference",
            {}
          )
        end
      elseif class.kind == "message" then
        if not isInteger(class.bank) or class.bank < 0 or not isInteger(class.entry) or class.entry < 0 then
          return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. ".class message reference is invalid", {})
        end
      else
        return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. ".class has an unknown rule", {})
      end
    end
    if contact.sortWeights ~= nil then
      if type(contact.sortWeights) ~= "table" or #contact.sortWeights == 0 then
        return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. ".sortWeights must list source sort weights", {})
      end
      for _, weight in ipairs(contact.sortWeights) do
        if not isInteger(weight) then
          return fail(
            PokegearAssetSchema.ERROR.SHAPE_INVALID,
            label .. ".sortWeights must carry integer source weights",
            {}
          )
        end
      end
    elseif contact.sortWeight ~= nil then
      if not isInteger(contact.sortWeight) then
        return fail(
          PokegearAssetSchema.ERROR.SHAPE_INVALID,
          label .. ".sortWeight must be an integer source weight",
          {}
        )
      end
    end
  end
  if type(value.contactOrder) ~= "table" then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "catalog.contactOrder must list contact keys", {})
  end
  local ordered = {}
  for index, key in ipairs(value.contactOrder) do
    if type(key) ~= "string" then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        "catalog.contactOrder[" .. index .. "] must be a contact key",
        {}
      )
    end
    if not contactKeys[key] then
      return fail(
        PokegearAssetSchema.ERROR.DANGLING_REFERENCE,
        "contact order references missing contact " .. key,
        { key = key }
      )
    end
    if ordered[key] then
      return fail(PokegearAssetSchema.ERROR.DUPLICATE_KEY, "contact order repeats contact " .. key, { key = key })
    end
    ordered[key] = true
  end
  for _, key in ipairs({
    "callDefinitions",
    "callTriggers",
    "gifts",
    "momPurchases",
    "locations",
    "flypoints",
    "reception",
    "radioEffects",
  }) do
    if type(value[key]) ~= "table" then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "catalog." .. key .. " must be a record list", {})
    end
  end
  local rematchError = checkRematches(value.rematches)
  if rematchError then
    return rematchError
  end
  local triggerSlots = {}
  for index, trigger in ipairs(value.callTriggers) do
    local label = "catalog.callTriggers[" .. index .. "]"
    if
      type(trigger) ~= "table"
      or not isInteger(trigger.slot)
      or trigger.slot < 0
      or type(trigger.key) ~= "string"
      or type(trigger.contact) ~= "string"
      or type(trigger.forcePickUp) ~= "boolean"
      or (trigger.callScriptID ~= nil and not isInteger(trigger.callScriptID))
    then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " must carry a source trigger record", {})
    end
    if triggerSlots[trigger.slot] then
      return fail(PokegearAssetSchema.ERROR.DUPLICATE_KEY, label .. " repeats a trigger slot", {})
    end
    if not contactKeys[trigger.contact] then
      return fail(PokegearAssetSchema.ERROR.DANGLING_REFERENCE, label .. " references a missing contact", {})
    end
    triggerSlots[trigger.slot] = true
  end
  if #value.momPurchases > 0 and #value.momPurchases ~= 26 then
    return fail(
      PokegearAssetSchema.ERROR.SHAPE_INVALID,
      "catalog.momPurchases must contain nine purchases and seventeen berries",
      {}
    )
  end
  for index, purchase in ipairs(value.momPurchases) do
    local expectedKind = index <= 9 and "purchase" or "berry"
    if
      type(purchase) ~= "table"
      or purchase.kind ~= expectedKind
      or purchase.sourceIndex ~= (index <= 9 and index - 1 or index - 10)
      or not isInteger(purchase.nativeItemId)
      or purchase.nativeItemId <= 0
      or not isInteger(purchase.threshold)
      or (index <= 9 and purchase.threshold <= 0 or index > 9 and purchase.threshold ~= 0)
      or not isInteger(purchase.cost)
      or (index <= 9 and purchase.cost < 0 or index > 9 and purchase.cost ~= 100)
    then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        "catalog.momPurchases must preserve native source order and item identities",
        {}
      )
    end
  end
  if #value.callDefinitions > 0 then
    local definitions = value.callDefinitions
    if #definitions ~= 455 then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        "catalog.callDefinitions must contain all 455 native scripts",
        {}
      )
    end
    local contactBanks = {}
    for _, contact in ipairs(value.contacts) do
      contactBanks[contact.messageBank] = true
    end
    for index, definition in ipairs(definitions) do
      local label = "catalog.callDefinitions[" .. index .. "]"
      if type(definition) ~= "table" or definition.id ~= index then
        return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " must preserve its native script index", {})
      end
      for _, gender in ipairs({ "male", "female" }) do
        local message = definition[gender]
        if
          type(message) ~= "table"
          or not isInteger(message.bank)
          or not isInteger(message.entry)
          or message.entry < 0
          or contactBanks[message.bank] ~= true
        then
          return fail(
            PokegearAssetSchema.ERROR.DANGLING_REFERENCE,
            label .. " has a message outside its contact banks",
            {}
          )
        end
      end
      if definition.male.bank ~= definition.female.bank then
        return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " gender messages must share a caller bank", {})
      end
      if
        definition.kind ~= "none"
        and definition.kind ~= "flag"
        and definition.kind ~= "rematch"
        and definition.kind ~= "item"
        and definition.kind ~= "word"
      then
        return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " has an unknown native script type", {})
      end
    end
  end
  if type(value.shows) ~= "table" then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "catalog.shows must be a record list", {})
  end
  local showKeys = {}
  for index, show in ipairs(value.shows) do
    local label = "catalog.shows[" .. index .. "]"
    if type(show) ~= "table" then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " must be a record", {})
    end
    local keyError = checkNamespacedKey(show.key, label .. ".key")
    if keyError then
      return keyError
    end
    if showKeys[show.key] then
      return fail(PokegearAssetSchema.ERROR.DUPLICATE_KEY, "duplicate show key " .. show.key, { key = show.key })
    end
    showKeys[show.key] = true
  end
  return nil
end

local function checkSequences(value, label)
  if type(value) ~= "table" then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, label .. " must be a record", { label = label })
  end
  for key, child in pairs(value) do
    if type(child) == "table" and child.frames ~= nil then
      local childError = checkAnimation(child, label .. "." .. tostring(key))
      if childError then
        return childError
      end
    elseif type(child) == "table" then
      local childError = checkSequences(child, label .. "." .. tostring(key))
      if childError then
        return childError
      end
    else
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        label .. "." .. tostring(key) .. " must be an animation or animation map",
        { label = label }
      )
    end
  end
  return nil
end

-- The required phone call-dim roles beside the bright originals: the
-- dimmed lower planes, the dimmed strip plane, the dimmed list palette,
-- and the dimmed sprite set. Each role resolves per skin (or per set)
-- exactly like its bright counterpart; a missing role or skin is a
-- malformed family, never a reason to draw the bright original.
-- The plane/sprite roles the runtime draw paths actually assert on,
-- per section: a manifest missing one is corrupt at load, not at
-- render time.
local REQUIRED_SECTION_ROLES = {
  map = {
    "foreground",
    "world",
    "markingPanel",
    "markingBackdrop",
    "upper",
    "previews",
    "sprites",
    "textPalette",
    "wordPalette",
  },
  fly = { "world", "foreground", "top", "upper", "previews", "menuTiles", "menuPalette", "textPalette" },
  configure = { "foreground", "patch", "sprites" },
  radio = { "main", "second", "upper", "sprites", "textPalette" },
}

---@param sectionName string
---@param section unknown
---@return Errors.Error? err
local function checkRequiredSectionRoles(sectionName, section)
  local roles = REQUIRED_SECTION_ROLES[sectionName]
  if roles == nil then
    return nil
  end
  if type(section) ~= "table" then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, sectionName .. " must be a record", {})
  end
  for _, role in ipairs(roles) do
    if section[role] == nil then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        sectionName .. "." .. role .. " is required by the runtime draw paths",
        {}
      )
    end
  end
  return nil
end

local function checkPhoneDimRoles(phone)
  for _, role in ipairs({ "foregroundDim", "foregroundDimChoice", "dimShellForeground" }) do
    local section = phone[role]
    if type(section) ~= "table" then
      return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "phone." .. role .. " must carry its per-skin planes", {})
    end
    for skin = 0, 5 do
      local visualError = checkVisual(section[skin], "phone." .. role .. "." .. skin)
      if visualError then
        return visualError
      end
    end
    for key in pairs(section) do
      if key ~= 0 and key ~= 1 and key ~= 2 and key ~= 3 and key ~= 4 and key ~= 5 then
        return fail(
          PokegearAssetSchema.ERROR.SHAPE_INVALID,
          "phone." .. role .. " has unexpected key " .. tostring(key),
          {}
        )
      end
    end
  end
  local dimmed = phone.listPaletteDim
  if type(dimmed) ~= "table" then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "phone.listPaletteDim must carry its per-skin palettes", {})
  end
  for skin = 0, 5 do
    local palette = dimmed[skin]
    if type(palette) ~= "table" or #palette ~= 16 then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        "phone.listPaletteDim." .. skin .. " must carry sixteen source colors",
        {}
      )
    end
    for index = 1, 16 do
      local color = palette[index]
      if
        type(color) ~= "table"
        or type(color.r) ~= "number"
        or type(color.g) ~= "number"
        or type(color.b) ~= "number"
      then
        return fail(
          PokegearAssetSchema.ERROR.SHAPE_INVALID,
          "phone.listPaletteDim." .. skin .. "[" .. index .. "] must be an RGB record",
          {}
        )
      end
    end
  end
  local spritesDim = phone.spritesDim
  if type(spritesDim) ~= "table" then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "phone.spritesDim must carry its dimmed sprite sets", {})
  end
  if next(spritesDim) == nil then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "phone.spritesDim must not be empty", {})
  end
  for setName, set in pairs(spritesDim) do
    if type(set) ~= "table" or next(set) == nil then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        "phone.spritesDim." .. tostring(setName) .. " must carry its sequences",
        {}
      )
    end
    for sequenceIndex, sequence in pairs(set) do
      local sequenceError =
        checkAnimation(sequence, "phone.spritesDim." .. tostring(setName) .. "." .. tostring(sequenceIndex))
      if sequenceError then
        return sequenceError
      end
    end
  end
  return nil
end

-- The radio text windows print through their compiled palette banks
-- (title and window, sixteen source colors each, per skin); a skin
-- without them would draw the wrong text colors, so every skin's
-- banks are required exactly like the phone dim palettes.
---@param radio table<string, unknown>
---@return Errors.Error? err
local function checkRadioTextPalette(radio)
  local textPalette = radio.textPalette
  if type(textPalette) ~= "table" then
    return fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "radio.textPalette must carry its per-skin banks", {})
  end
  -- Every skin the radio visuals carry must carry its banks; a
  -- palette record for a skin without visuals is checked too.
  local skins = {}
  for skin in pairs(type(radio.main) == "table" and radio.main or {}) do
    skins[skin] = true
  end
  for skin in pairs(textPalette) do
    skins[skin] = true
  end
  for skin in pairs(skins) do
    local record = textPalette[skin]
    if type(record) ~= "table" then
      return fail(
        PokegearAssetSchema.ERROR.SHAPE_INVALID,
        "radio.textPalette." .. skin .. " must carry its title and window banks",
        {}
      )
    end
    for _, role in ipairs({ "title", "window" }) do
      local bank = record[role]
      if type(bank) ~= "table" or #bank ~= 16 then
        return fail(
          PokegearAssetSchema.ERROR.SHAPE_INVALID,
          "radio.textPalette." .. skin .. "." .. role .. " must carry sixteen source colors",
          {}
        )
      end
      for index = 1, 16 do
        local color = bank[index]
        if
          type(color) ~= "table"
          or type(color.r) ~= "number"
          or type(color.g) ~= "number"
          or type(color.b) ~= "number"
        then
          return fail(
            PokegearAssetSchema.ERROR.SHAPE_INVALID,
            "radio.textPalette." .. skin .. "." .. role .. "[" .. index .. "] must be an RGB record",
            {}
          )
        end
      end
    end
  end
  return nil
end

---@param manifest unknown
---@return table<string, unknown>|nil record
---@return Errors.Error|nil
function PokegearAssetSchema.validate(manifest)
  if type(manifest) ~= "table" then
    return nil, fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "root must be a record", {})
  end
  ---@cast manifest table<string, unknown>
  for key in pairs(manifest) do
    if not ROOT_FIELDS[key] then
      return nil, fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "root has unexpected key " .. tostring(key), {})
    end
  end
  for key in pairs(ROOT_FIELDS) do
    if manifest[key] == nil then
      return nil, fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "root is missing " .. key, {})
    end
  end
  if manifest.schema ~= PokegearAssetSchema.SCHEMA then
    return nil,
      fail(
        PokegearAssetSchema.ERROR.SCHEMA_MISMATCH,
        "schema does not match " .. PokegearAssetSchema.SCHEMA,
        { schema = manifest.schema }
      )
  end
  local skinsError = checkSkins(manifest.skins)
  if skinsError then
    return nil, skinsError
  end
  for _, section in ipairs({ "shell", "configure", "phone", "map", "fly", "radio" }) do
    local sectionError = checkSectionVisuals(manifest[section], section)
    if sectionError then
      return nil, sectionError
    end
    local roleError = checkRequiredSectionRoles(section, manifest[section])
    if roleError then
      return nil, roleError
    end
  end
  local phone = manifest.phone --[[@as table<string, unknown>]]
  local dimError = checkPhoneDimRoles(phone)
  if dimError then
    return nil, dimError
  end
  local radioPaletteError = checkRadioTextPalette(manifest.radio --[[@as table<string, unknown>]])
  if radioPaletteError then
    return nil, radioPaletteError
  end
  local catalogError = checkCatalog(manifest.catalog)
  if catalogError then
    return nil, catalogError
  end
  if type(manifest.text) ~= "table" then
    return nil, fail(PokegearAssetSchema.ERROR.SHAPE_INVALID, "text must be a record", {})
  end
  local sequencesError = checkSequences(manifest.sequences, "sequences")
  if sequencesError then
    return nil, sequencesError
  end
  return manifest
end

---@param manifest unknown
---@return table<string, unknown> record
function PokegearAssetSchema.assertManifest(manifest)
  local record, err = PokegearAssetSchema.validate(manifest)
  if record == nil then
    error(err, 0)
  end
  return record
end

---@param manifest unknown
---@return boolean
function PokegearAssetSchema.isValidManifest(manifest)
  local record = PokegearAssetSchema.validate(manifest)
  return record ~= nil
end

return PokegearAssetSchema
