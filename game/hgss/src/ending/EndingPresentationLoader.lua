-- The one feature-local admission owner behind the League ending's generated
-- bundle: the registration, showcase and credit-roll sections plus the
-- published images the admitted phase actually draws. Both the field ending
-- and the PC showcase consume this owner so pending/terminal/ready mean the
-- same thing on both routes. GPU upload is selective to the required
-- sections, but bundle load still validates every section; a malformed
-- credits section fails the showcase load as well.
--
-- Pending stays pending with no failure; a terminal demand failure, a
-- malformed bundle, or a missing required image attributes its failure. Ready
-- publishes only after validation and the actually required draw resources
-- are admitted.

local EndingPresentationLoader = {}

-- Sections whose published images the showcase draws. The showcase
-- record pages draw windows, text and party icons; credit scenes and The End
-- are not uploaded on the showcase path, though bundle validation still
-- covers them.
EndingPresentationLoader.SHOWCASE_SECTIONS = { "showcase" }
EndingPresentationLoader.ENDING_SECTIONS = { "registration", "showcase", "credits" }

---@param cacheFs table<string, unknown>
---@param path string
---@return boolean missing
local function missingImage(cacheFs, path)
  local existsOk, exists = pcall(function()
    return cacheFs:exists(path)
  end)
  return not existsOk or not exists
end

-- The first published image record under one section whose file is absent,
-- mirroring EndingAssetCache.isReady's walk: any table carrying a string
-- `path` is an image the section draws.
---@param value unknown
---@param cacheFs table<string, unknown>
---@param seen table<table<string, unknown>, boolean>
---@return string? missing
local function findMissingImage(value, cacheFs, seen)
  if type(value) ~= "table" or seen[value] then
    return nil
  end
  seen[value] = true
  assert(type(value) == "table")
  if type(value.path) == "string" then
    if missingImage(cacheFs, value.path) then
      return value.path
    end
    return nil
  end
  for _, child in pairs(value) do
    local missing = findMissingImage(child, cacheFs, seen)
    if missing ~= nil then
      return missing
    end
  end
  return nil
end

---@param bundle table<string, unknown>
---@param cacheFs table<string, unknown>
---@param sections string[]|nil
---@return string? failure
local function checkRequiredImages(bundle, cacheFs, sections)
  local required = sections
  if required == nil then
    required = { "registration", "showcase", "credits" }
  end
  for _, name in ipairs(required) do
    local missing = findMissingImage(bundle[name], cacheFs, {})
    if missing ~= nil then
      return "League ending bundle failed: missing required " .. name .. " image " .. missing
    end
  end
  return nil
end

-- Admit one generated bundle into a presentation owner through the shared
-- pending/terminal contract.
---@param presentation table<string, unknown> the presentation owner to prepare
---@param env { cacheFs: table<string, unknown>|nil, requestEnding: (fun(urgency: string): unknown)|nil, requiredSections: string[]|nil }
---@return table<string, unknown>|nil presentation
---@return string? failure terminal preparation failure, nil while pending or ready
function EndingPresentationLoader.prepare(presentation, env)
  assert(presentation ~= nil, "the ending admission needs its presentation owner")
  assert(type(env) == "table", "the ending admission needs its environment")
  if presentation:isReady() then
    return presentation, nil
  end
  local demandReady = false
  if env.requestEnding ~= nil then
    local ready, requestFailure = env.requestEnding("required")
    if requestFailure ~= nil then
      return nil, "League ending demand failed: " .. tostring(requestFailure)
    end
    demandReady = ready == true
  end
  local cacheFs = env.cacheFs
  if cacheFs == nil then
    if demandReady then
      return nil, "League ending bundle failed: the asset demand is ready but no asset cache is composed"
    end
    return presentation, nil
  end
  local EndingAssetCache = require("libs.assets.src.ending.EndingAssetCache")
  local loadOk, bundle = pcall(EndingAssetCache.load, cacheFs)
  if not loadOk or type(bundle) ~= "table" then
    if demandReady then
      return nil, "League ending bundle failed: " .. tostring(bundle)
    end
    return presentation, nil
  end
  local imageFailure = checkRequiredImages(bundle, cacheFs, env.requiredSections)
  if imageFailure ~= nil then
    return nil, imageFailure
  end
  local prepareOk, prepareErr = pcall(presentation.prepare, presentation, bundle)
  if not prepareOk then
    return nil, "League ending bundle failed: " .. tostring(prepareErr)
  end
  return presentation, nil
end

return EndingPresentationLoader
