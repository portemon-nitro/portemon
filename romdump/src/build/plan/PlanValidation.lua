-- Production-plan validation helpers: deep copy/equality, source-plan and
-- mon-layout validation, and family selector validation.

local U32_MAX = 4294967295

local function copy(value, trail)
  if type(value) ~= "table" then
    return value
  end
  trail = trail or {}
  assert(not trail[value], "production data cannot contain cycles")
  trail[value] = true
  local result = {}
  for key, item in pairs(value) do
    result[copy(key, trail)] = copy(item, trail)
  end
  trail[value] = nil
  return result
end

local function equal(left, right)
  if type(left) ~= type(right) then
    return false
  end
  if type(left) ~= "table" then
    return left == right
  end
  for key, value in pairs(left) do
    if not equal(value, right[key]) then
      return false
    end
  end
  for key in pairs(right) do
    if left[key] == nil then
      return false
    end
  end
  return true
end

local function isId(value)
  return type(value) == "number" and value % 1 == 0 and value >= 0 and value <= U32_MAX
end

local function assertData(value, trail)
  local kind = type(value)
  if kind == "nil" or kind == "boolean" or kind == "string" then
    return
  end
  if kind == "number" then
    assert(
      value == value and value ~= math.huge and value ~= -math.huge,
      "production metadata contains a non-finite number"
    )
    return
  end
  assert(kind == "table", "production metadata contains a non-data value")
  trail = trail or {}
  assert(not trail[value], "production metadata contains a cycle")
  trail[value] = true
  for key, item in pairs(value) do
    local keyKind = type(key)
    assert(
      keyKind == "string" or keyKind == "number" or keyKind == "boolean",
      "production metadata contains a non-data key"
    )
    assertData(item, trail)
  end
  trail[value] = nil
end

local function dense(value, role)
  assert(type(value) == "table", role .. " must be a dense sequence")
  local count, maximum = 0, 0
  for index in pairs(value) do
    assert(type(index) == "number" and index % 1 == 0 and index >= 1, role .. " must be a dense sequence")
    count, maximum = count + 1, math.max(maximum, index)
  end
  assert(count == maximum, role .. " must be a dense sequence")
  return count
end

local function sortedIds(values, role)
  local count = dense(values, role)
  local previous
  for index = 1, count do
    local value = values[index]
    assert(isId(value), role .. " contains an out-of-range ID")
    assert(previous == nil or previous < value, role .. " must be sorted and unique")
    previous = value
  end
end

local function validateSourcePlan(metadata)
  assertData(metadata)
  local allowed = {
    mapIds = true,
    cellIndex = true,
    cells = true,
    mapCells = true,
    messageBankIds = true,
    scriptMemberIds = true,
    scriptGenerationKey = true,
    scriptMarker = true,
    audioBankIds = true,
    audioSequences = true,
    excludedMaps = true,
  }
  for key in pairs(metadata) do
    assert(allowed[key], "source-plan has unknown field " .. tostring(key))
  end
  for key in pairs(allowed) do
    assert(metadata[key] ~= nil, "source-plan is missing " .. key)
  end
  sortedIds(metadata.mapIds, "map IDs")
  sortedIds(metadata.messageBankIds, "message bank IDs")
  sortedIds(metadata.scriptMemberIds, "script member IDs")
  assert(
    type(metadata.scriptGenerationKey) == "string"
      and #metadata.scriptGenerationKey == 40
      and metadata.scriptGenerationKey:match("^[0-9a-f]+$"),
    "script generation key is invalid"
  )
  local markerFormat, romSha1, markerGeneration
  if type(metadata.scriptMarker) == "string" then
    markerFormat, romSha1, markerGeneration =
      metadata.scriptMarker:match("^(script%-cache%-v8):([0-9a-f]+):([0-9a-f]+)$")
  end
  assert(
    markerFormat == "script-cache-v8" and #romSha1 == 40 and markerGeneration == metadata.scriptGenerationKey,
    "script cache marker does not match the source generation"
  )
  sortedIds(metadata.audioBankIds, "audio bank IDs")
  dense(metadata.cells, "cells")
  dense(metadata.mapCells, "map cell groups")
  dense(metadata.audioSequences, "audio sequences")
  dense(metadata.excludedMaps, "excluded maps")
  local cells, previous = {}, nil
  for _, cell in ipairs(metadata.cells) do
    assert(type(cell) == "table" and isId(cell.matrixMemberId) and isId(cell.index), "cell selector is invalid")
    for field in pairs(cell) do
      assert(field == "matrixMemberId" or field == "index", "cell selector has unknown field")
    end
    local ordered = previous == nil
      or previous.matrixMemberId < cell.matrixMemberId
      or (previous.matrixMemberId == cell.matrixMemberId and previous.index < cell.index)
    assert(ordered, "cell selectors must be sorted and unique")
    previous = cell
    cells[tostring(cell.matrixMemberId) .. ":" .. tostring(cell.index)] = true
  end
  local priorMap
  for _, group in ipairs(metadata.mapCells) do
    assert(type(group) == "table" and isId(group.mapId), "map cell group is invalid")
    for field in pairs(group) do
      assert(field == "mapId" or field == "cells", "map cell group has unknown field")
    end
    assert(priorMap == nil or priorMap < group.mapId, "map cell groups must be sorted and unique")
    local mapKnown = false
    for _, mapId in ipairs(metadata.mapIds) do
      if mapId == group.mapId then
        mapKnown = true
      end
    end
    assert(mapKnown, "map cell group references an undeclared map")
    priorMap = group.mapId
    assert(type(group.cells) == "table", "map cell group requires cells")
    dense(group.cells, "map cells")
    local previousCell
    for _, cell in ipairs(group.cells) do
      assert(type(cell) == "table" and isId(cell.matrixMemberId) and isId(cell.index), "map cell selector is invalid")
      for field in pairs(cell) do
        assert(field == "matrixMemberId" or field == "index", "map cell selector has unknown field")
      end
      local ordered = previousCell == nil
        or previousCell.matrixMemberId < cell.matrixMemberId
        or (previousCell.matrixMemberId == cell.matrixMemberId and previousCell.index < cell.index)
      assert(ordered, "map cell selectors must be sorted and unique")
      previousCell = cell
      local key = tostring(cell.matrixMemberId) .. ":" .. tostring(cell.index)
      assert(cells[key], "map references an undeclared cell")
    end
  end
  local priorSequence, priorSymbol, bankBySequence = nil, nil, {}
  for _, record in ipairs(metadata.audioSequences) do
    assert(
      type(record) == "table" and isId(record.sequenceId) and isId(record.bankId),
      "audio sequence binding is invalid"
    )
    for field in pairs(record) do
      assert(
        field == "sequenceId" or field == "symbol" or field == "bankId",
        "audio sequence binding has unknown field"
      )
    end
    assert(
      record.symbol == nil or (type(record.symbol) == "string" and record.symbol ~= ""),
      "audio sequence symbol is invalid"
    )
    assert(
      priorSequence == nil
        or priorSequence < record.sequenceId
        or (priorSequence == record.sequenceId and priorSymbol < (record.symbol or "")),
      "audio sequence bindings must be sorted and unique"
    )
    assert(
      bankBySequence[record.sequenceId] == nil or bankBySequence[record.sequenceId] == record.bankId,
      "audio sequence aliases disagree about their bank"
    )
    bankBySequence[record.sequenceId] = record.bankId
    priorSequence, priorSymbol = record.sequenceId, record.symbol or ""
  end
  local priorExcluded
  for _, record in ipairs(metadata.excludedMaps) do
    assert(
      type(record) == "table" and isId(record.mapId) and type(record.reason) == "string" and record.reason ~= "",
      "excluded map record is invalid"
    )
    for field in pairs(record) do
      assert(field == "mapId" or field == "reason", "excluded map has unknown field")
    end
    assert(priorExcluded == nil or priorExcluded < record.mapId, "excluded maps must be sorted and unique")
    for _, mapId in ipairs(metadata.mapIds) do
      assert(mapId ~= record.mapId, "map is both loadable and excluded")
    end
    priorExcluded = record.mapId
  end
end

local function validateMonLayout(metadata)
  assert(type(metadata) == "table", "mon-layout metadata is required")
  assertData(metadata)
  local allowed = {
    iconPageIds = true,
    portraitPageIds = true,
    iconPageMarkers = true,
    portraitPageMarkers = true,
    iconPageCombos = true,
    portraitPageCombos = true,
  }
  for key in pairs(metadata) do
    assert(allowed[key], "mon-layout has unknown field " .. tostring(key))
  end
  assert(metadata.iconPageIds ~= nil and metadata.portraitPageIds ~= nil, "mon-layout requires both page lists")
  sortedIds(metadata.iconPageIds, "icon page IDs")
  sortedIds(metadata.portraitPageIds, "portrait page IDs")
  local function validateMarkers(markers, pageIds, role)
    if markers == nil then
      return
    end
    assert(#markers == #pageIds, role .. " markers must cover every page")
    dense(markers, role .. " markers")
    for _, marker in ipairs(markers) do
      assert(type(marker) == "string" and marker ~= "", role .. " marker must be a string")
    end
  end
  validateMarkers(metadata.iconPageMarkers, metadata.iconPageIds, "icon page")
  validateMarkers(metadata.portraitPageMarkers, metadata.portraitPageIds, "portrait page")
  local function validateCombos(pages, pageIds, fields, role)
    if pages == nil then
      return
    end
    assert(#pages == #pageIds, role .. " combos must cover every page")
    dense(pages, role .. " page combos")
    for _, combos in ipairs(pages) do
      assert(type(combos) == "table" and #combos >= 1 and #combos <= 16, role .. " page combos are out of range")
      dense(combos, role .. " combos")
      for _, combo in ipairs(combos) do
        assert(type(combo) == "table", role .. " combo must be a record")
        for key in pairs(combo) do
          assert(fields[key], role .. " combo has unknown field " .. tostring(key))
        end
        for field in pairs(fields) do
          if field ~= "selectors" then
            assert(isId(combo[field]), role .. " combo field " .. field .. " is outside u32")
          end
        end
        if combo.selectors ~= nil then
          dense(combo.selectors, role .. " combo selectors")
          for _, selector in ipairs(combo.selectors) do
            assert(type(selector) == "string" and selector ~= "", role .. " combo selector must be a string")
          end
        end
      end
    end
  end
  validateCombos(
    metadata.iconPageCombos,
    metadata.iconPageIds,
    { naix = true, palette = true, selectors = true },
    "icon"
  )
  validateCombos(
    metadata.portraitPageCombos,
    metadata.portraitPageIds,
    { archiveId = true, characterMemberId = true, paletteMemberId = true, selectors = true },
    "portrait"
  )
end

local function refKey(ref)
  local selector = ref.selector
  local keys = {}
  for key in pairs(selector) do
    keys[#keys + 1] = key
  end
  table.sort(keys)
  local parts = { ref.family }
  for _, key in ipairs(keys) do
    parts[#parts + 1] = tostring(key) .. "=" .. tostring(selector[key])
  end
  return table.concat(parts, "|")
end

-- Canonical numeric selector keys only: tonumber alone would accept
-- whitespace, signs, and exponent forms the requirement grammar rejects.
local function strictId(key)
  local value = tonumber(key)
  if value == nil or tostring(value) ~= key then
    return nil
  end
  return value
end

local function parseGlobal(entry)
  local family, key = entry:match("^([^:]+):?(.*)$")
  if key == "" then
    return { family = family, selector = {} }
  end
  if family == "message-bank" or family == "audio-bank" then
    return { family = family, selector = { bankId = assert(strictId(key)) } }
  end
  if family == "opening-scene" then
    return { family = family, selector = { sceneNumber = assert(strictId(key)) } }
  end
  if family == "map" or family == "map-data" then
    return { family = family, selector = { mapId = assert(strictId(key)) } }
  end
  if family == "script-member" then
    return { family = family, selector = { memberId = assert(strictId(key)) } }
  end
  if family == "mon-icon-page" or family == "mon-portrait-page" then
    return { family = family, selector = { pageId = assert(strictId(key)) } }
  end
  if family == "battle-ball" then
    return { family = family, selector = { itemKey = key } }
  end
  if family == "battle-scene" then
    return { family = family, selector = { sceneKey = key } }
  end
  if family == "battle-effect" then
    return { family = family, selector = { effectKey = key } }
  end
  if family == "battle-trainer-picture" then
    local side, classKey = key:match("^(%a+)%-(.+)$")
    return { family = family, selector = { side = side, classKey = classKey } }
  end
  if family == "field-cell" then
    local matrixMemberId, index = key:match("^(%d+)%-(%d+)$")
    return {
      family = family,
      selector = { matrixMemberId = assert(tonumber(matrixMemberId)), index = assert(tonumber(index)) },
    }
  end
  return nil
end

local SELECTOR_FIELDS = {
  ["map"] = { mapId = true },
  ["map-data"] = { mapId = true },
  ["field-cell"] = { matrixMemberId = true, index = true },
  ["script-member"] = { memberId = true },
  ["audio-bank"] = { bankId = true },
  ["message-bank"] = { bankId = true },
  ["mon-icon-page"] = { pageId = true },
  ["mon-icon-page.pack"] = { pageId = true },
  ["mon-icon-visual"] = { naix = true, palette = true },
  ["pokewalker.icon-fingerprint"] = { naix = true, palette = true },
  ["mon-portrait-visual"] = { archiveId = true, characterMemberId = true, paletteMemberId = true },
  ["pokedex.spinda-female-normal"] = { archiveId = true, characterMemberId = true, paletteMemberId = true },
  ["pokedex.spinda-female-shiny"] = { archiveId = true, characterMemberId = true, paletteMemberId = true },
  ["pokedex.spinda-male-normal"] = { archiveId = true, characterMemberId = true, paletteMemberId = true },
  ["pokedex.spinda-male-shiny"] = { archiveId = true, characterMemberId = true, paletteMemberId = true },
  ["mon-portrait-page"] = { pageId = true },
  ["mon-portrait-page.pack"] = { pageId = true },
  ["battle-ball"] = { itemKey = true },
  ["battle-scene"] = { sceneKey = true },
  ["battle-scene.program"] = { sceneKey = true },
  ["battle-effect"] = { effectKey = true },
  ["battle-effect.program"] = { effectKey = true },
  ["battle-trainer-picture"] = { side = true, classKey = true },
  ["opening-scene"] = { sceneNumber = true },
}

local function validateSelector(kind, selector)
  local fields = SELECTOR_FIELDS[kind]
  if fields == nil then
    assert(next(selector) == nil, kind .. " does not take a selector")
    return
  end
  for field in pairs(selector) do
    assert(fields[field], kind .. " selector has unknown field " .. tostring(field))
  end
  for field in pairs(fields) do
    assert(selector[field] ~= nil, kind .. " selector is missing " .. field)
  end
  if
    kind == "battle-ball"
    or kind == "battle-scene"
    or kind == "battle-scene.program"
    or kind == "battle-effect"
    or kind == "battle-effect.program"
  then
    local field = kind == "battle-ball" and "itemKey"
      or (kind:sub(1, 12) == "battle-scene" and "sceneKey" or "effectKey")
    assert(type(selector[field]) == "string" and selector[field] ~= "", kind .. " selector value must be nonempty")
  elseif kind == "battle-trainer-picture" then
    assert(
      (selector.side == "front" or selector.side == "back")
        and type(selector.classKey) == "string"
        and selector.classKey ~= "",
      "trainer-picture selector is invalid"
    )
  elseif kind == "opening-scene" then
    assert(
      isId(selector.sceneNumber) and selector.sceneNumber >= 1 and selector.sceneNumber <= 5,
      "opening-scene selector must be between 1 and 5"
    )
  else
    for field in pairs(fields) do
      assert(isId(selector[field]), kind .. " selector ID is outside u32")
    end
  end
end

-- Canonical kind:key requirement reference: the global-key form, the
-- parseGlobal numeric/keyed forms, and the battle-effect flat key,
-- validated against the family registry and selector rules. Returns nil
-- for unknown families or malformed selectors.
local function requirementRef(kind, key)
  local PlanRegistries = require("romdump.src.build.plan.PlanRegistries")
  if not PlanRegistries.FAMILIES[kind] then
    return nil
  end
  local ref
  if key == "global" then
    ref = { family = kind, selector = {} }
  else
    ref = parseGlobal(kind .. ":" .. key)
    if ref == nil and kind == "battle-effect" then
      ref = { family = kind, selector = { effectKey = key } }
    end
  end
  if ref == nil then
    return nil
  end
  local ok = pcall(validateSelector, kind, ref.selector)
  if not ok then
    return nil
  end
  return ref
end

return {
  copy = copy,
  equal = equal,
  isId = isId,
  assertData = assertData,
  validateSourcePlan = validateSourcePlan,
  validateMonLayout = validateMonLayout,
  refKey = refKey,
  parseGlobal = parseGlobal,
  requirementRef = requirementRef,
  SELECTOR_FIELDS = SELECTOR_FIELDS,
  validateSelector = validateSelector,
}
