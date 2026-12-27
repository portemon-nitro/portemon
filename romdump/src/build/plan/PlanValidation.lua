-- Production-plan helpers: deep copy, job reference keys, and family selector
-- validation.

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

local function isId(value)
  return type(value) == "number" and value % 1 == 0 and value >= 0 and value <= U32_MAX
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
  isId = isId,
  refKey = refKey,
  parseGlobal = parseGlobal,
  requirementRef = requirementRef,
  SELECTOR_FIELDS = SELECTOR_FIELDS,
  validateSelector = validateSelector,
}
