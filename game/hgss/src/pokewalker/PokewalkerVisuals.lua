-- Prepared companion visuals for the walker screen: resolves the effective
-- appearance to an authored override, a compatible retail walker visual, or
-- a deterministic monochrome conversion of the effective icon, readies its
-- path-backed frames through the shared menu image scope, and commits the
-- chosen candidate's walk clip. The LCD draws the course motif and the
-- walking frames as native rasters decoded on the CPU (below). Pending or
-- failed candidates never disturb the committed generation, and close
-- releases every borrow exactly once.

local MenuImageScope = require("libs.hgss.src.presentation.MenuImageScope")
local MenuVisual = require("libs.assets.src.MenuVisual")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")

---@class PokewalkerVisualFrame
---@field width integer
---@field height integer
---@field durationTicks integer
---@field pixels string?
---@field image string?

---@class PokewalkerVisualSource
---@field frames PokewalkerVisualFrame[]

---@class PokewalkerAppearance
---@field identity string
---@field fingerprint string
---@field originalAppearance boolean
---@field override PokewalkerVisualSource?
---@field retail PokewalkerVisualSource?
---@field icon PokewalkerVisualSource?

---@class PokewalkerVisualDemand
---@field courseId integer
---@field appearance PokewalkerAppearance

---@class PokewalkerPreparedFrame
---@field width integer
---@field height integer
---@field durationTicks integer
---@field pixels string?
---@field visual MenuVisualRecord

---@class PokewalkerPreparedVisual
---@field sourceKind string "override"|"retail"|"converted"|"unavailable"
---@field degradedRetry boolean? a higher-priority candidate's art failed and fell through; re-preparation on the fallback cadence may still adopt it
---@field diagnostics string[]
---@field courseId integer
---@field frames PokewalkerPreparedFrame[]
---@field clip MenuVisualPreparedClip

---@class PokewalkerVisualOutcome
---@field kind string "pending"|"failed"|"ready"
---@field error string?
---@field diagnostics string[]
---@field visual PokewalkerPreparedVisual?
---@field _generation integer? generation of a ready candidate, checked on commit
---@field _scopeCandidate MenuImageScopeCandidate? adopted image scope candidate of a ready outcome

---@class PokewalkerVisualCatalog
---@field courses table<integer, table<string, unknown>>

---@class PokewalkerVisualPrepState sequential candidate preparation owned by one demand
---@field key string demand identity (appearance, course)
---@field index integer current candidate position (1-based); advances only on terminal rejection
---@field diagnostics string[] rejection causes accumulated by this attempt
---@field resourceFailed boolean a higher-priority candidate's resource preparation failed terminally in this attempt (validation failures are permanent for the demand and never set it); a later candidate's adoption is marked for the bounded re-preparation cadence

---@class PokewalkerVisuals
---@field _catalog PokewalkerVisualCatalog?
---@field _cacheFs table<string, unknown>? selected generated view for CPU raster decoding
---@field _lcdRasterCache table<string, { width: integer, height: integer, rgba: string }> decoded native LCD rasters by path
---@field _scope MenuImageScope
---@field _closed boolean
---@field _committed PokewalkerPreparedVisual?
---@field _candidate PokewalkerVisualOutcome?
---@field _prep PokewalkerVisualPrepState? in-flight sequential candidate preparation for the current demand
---@field _generation integer
---@field _committedGeneration integer increments on every commit; the screen keys its published plan on it
---@field _cache table<string, PokewalkerPreparedFrame[]> prepared CPU frames (and conversions) by candidate and appearance
---@field _ephemeralCounter integer
local PokewalkerVisuals = {}
PokewalkerVisuals.__index = PokewalkerVisuals

local MAX_REPRESENTATIVES = 32
local MAX_SHADES = 4
local ADJACENCY_WEIGHT = 0.25
local OUTLINE_LUMINANCE_MAX = 0.08
local COST_EPSILON = 1e-12

---@param value unknown
---@return boolean
local function isInteger(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge and value % 1 == 0
end

---@param value unknown
---@return boolean
local function isPositiveInteger(value)
  return isInteger(value) and value >= 1
end

-- Linear-light luminance of one sRGB byte triple: piecewise transfer then
-- the Rec. 709 weights the walker palette conversion is defined over.
---@param r integer
---@param g integer
---@param b integer
---@return number
local function luminanceOf(r, g, b)
  local function linear(channel)
    local u = channel / 255
    if u <= 0.04045 then
      return u / 12.92
    end
    return ((u + 0.055) / 1.055) ^ 2.4
  end
  return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
end

-- Inverse of the sRGB transfer for a linear luminance, as a gray byte.
---@param lum number linear luminance in [0, 1]
---@return integer byte in [0, 255]
local function grayByteOf(lum)
  local clamped = math.max(0, math.min(1, lum))
  local encoded
  if clamped <= 0.0031308 then
    encoded = clamped * 12.92
  else
    encoded = 1.055 * (clamped ^ (1 / 2.4)) - 0.055
  end
  return math.floor(math.max(0, math.min(1, encoded)) * 255 + 0.5)
end

---@param source unknown
---@param label string
---@return PokewalkerVisualFrame[]? normalized frames
---@return string? reason when the source is malformed
local function validateSource(source, label)
  if type(source) ~= "table" then
    return nil, label .. " source is missing"
  end
  local frames = source.frames
  if type(frames) ~= "table" or #frames < 1 then
    return nil, label .. " source carries no frames"
  end
  local out = {}
  for index = 1, #frames do
    local frame = frames[index]
    if type(frame) ~= "table" then
      return nil, label .. " frame " .. index .. " is malformed"
    end
    if not isPositiveInteger(frame.width) or not isPositiveInteger(frame.height) then
      return nil, label .. " frame " .. index .. " has invalid geometry"
    end
    if not isPositiveInteger(frame.durationTicks) then
      return nil, label .. " frame " .. index .. " has invalid timing"
    end
    local hasPixels = frame.pixels ~= nil
    local hasImage = frame.image ~= nil
    if hasPixels == hasImage then
      return nil, label .. " frame " .. index .. " must carry exactly one of pixels or image"
    end
    if hasPixels then
      if type(frame.pixels) ~= "string" or #frame.pixels ~= frame.width * frame.height * 4 then
        return nil, label .. " frame " .. index .. " pixel length does not match its geometry"
      end
      out[index] = {
        width = frame.width,
        height = frame.height,
        durationTicks = frame.durationTicks,
        pixels = frame.pixels,
      }
    else
      if type(frame.image) ~= "string" or frame.image == "" then
        return nil, label .. " frame " .. index .. " image path is invalid"
      end
      out[index] = {
        width = frame.width,
        height = frame.height,
        durationTicks = frame.durationTicks,
        image = frame.image,
      }
    end
  end
  return out, nil
end

---@param frames PokewalkerVisualFrame[] CPU frames with row-major RGBA pixels
---@return string[] converted pixel strings, one per frame
local function convertFrames(frames)
  -- Census over opaque pixels only; partial alpha and transparency never
  -- enter shade statistics and are copied through exactly.
  local colors = {} ---@type table<integer, table>
  local totalFreq = 0
  for _, frame in ipairs(frames) do
    local pixels = assert(frame.pixels)
    for index = 0, frame.width * frame.height - 1 do
      local offset = index * 4 + 1
      local r, g, b, a = string.byte(pixels, offset, offset + 3)
      if a == 255 then
        local key = r * 65536 + g * 256 + b
        local entry = colors[key]
        if entry == nil then
          entry = { key = key, r = r, g = g, b = b, freq = 0, lum = luminanceOf(r, g, b), outline = false }
          colors[key] = entry
        end
        entry.freq = entry.freq + 1
        totalFreq = totalFreq + 1
      end
    end
  end
  if totalFreq == 0 then
    local unchanged = {}
    for index, frame in ipairs(frames) do
      unchanged[index] = assert(frame.pixels)
    end
    return unchanged
  end

  local reps = {}
  for _, entry in pairs(colors) do
    entry.members = { entry.key }
    reps[#reps + 1] = entry
  end

  -- Adjacency: unordered distinct-color 4-neighbor pairs plus the
  -- transparent-edge flag per color, across every frame at once.
  local function repIndexOfKey()
    local map = {}
    for index, rep in ipairs(reps) do
      for _, key in ipairs(rep.members) do
        map[key] = index
      end
    end
    return map
  end
  local function buildAdjacency()
    local byKey = repIndexOfKey()
    local adj = {}
    local total = 0
    for i = 1, #reps do
      adj[i] = {}
    end
    local function noteEdge(first, second)
      if first == second then
        return
      end
      local lo, hi = math.min(first, second), math.max(first, second)
      adj[lo][hi] = (adj[lo][hi] or 0) + 1
      total = total + 1
    end
    local function keyAt(frame, x, y)
      local offset = ((y * frame.width + x) * 4) + 1
      local r, g, b, a = string.byte(assert(frame.pixels), offset, offset + 3)
      return r * 65536 + g * 256 + b, a
    end
    for _, frame in ipairs(frames) do
      for y = 0, frame.height - 1 do
        for x = 0, frame.width - 1 do
          local key, alpha = keyAt(frame, x, y)
          if alpha == 255 then
            local rep = reps[assert(byKey[key])]
            local transparentNeighbor = false
            local neighbors = { { x + 1, y }, { x - 1, y }, { x, y + 1 }, { x, y - 1 } }
            for _, pair in ipairs(neighbors) do
              local nx, ny = pair[1], pair[2]
              if nx >= 0 and nx < frame.width and ny >= 0 and ny < frame.height then
                local nKey, nAlpha = keyAt(frame, nx, ny)
                if nAlpha == 0 then
                  transparentNeighbor = true
                elseif nAlpha == 255 then
                  noteEdge(assert(byKey[key]), assert(byKey[nKey]))
                end
              end
            end
            if transparentNeighbor and rep.lum <= OUTLINE_LUMINANCE_MAX then
              rep.outline = true
            end
          end
        end
      end
    end
    return adj, total
  end
  local adj, totalAdj = buildAdjacency()

  -- Bound true-color inputs: repeatedly merge the closest-luminance pair
  -- (ties by RGB) into its frequency-weighted representative until the
  -- palette fits the representative bound.
  local function sortReps()
    table.sort(reps, function(left, right)
      if left.lum ~= right.lum then
        return left.lum < right.lum
      end
      if left.key ~= right.key then
        return left.key < right.key
      end
      return table.concat(left.members, ",") < table.concat(right.members, ",")
    end)
  end
  local function recomputeAdjacency()
    adj, totalAdj = buildAdjacency()
  end
  while #reps > MAX_REPRESENTATIVES do
    sortReps()
    local bestI, bestJ, bestDiff, bestKeyI, bestKeyJ = nil, nil, nil, nil, nil
    for i = 1, #reps do
      for j = i + 1, #reps do
        local diff = math.abs(reps[i].lum - reps[j].lum)
        local ki, kj = reps[i].key, reps[j].key
        if
          bestDiff == nil
          or diff < bestDiff - COST_EPSILON
          or (math.abs(diff - bestDiff) <= COST_EPSILON and (ki < bestKeyI or (ki == bestKeyI and kj < bestKeyJ)))
        then
          bestI, bestJ, bestDiff, bestKeyI, bestKeyJ = i, j, diff, ki, kj
        end
      end
    end
    assert(bestI ~= nil and bestJ ~= nil)
    local left, right = reps[bestI], reps[bestJ]
    local freq = left.freq + right.freq
    local r = math.floor((left.r * left.freq + right.r * right.freq) / freq + 0.5)
    local g = math.floor((left.g * left.freq + right.g * right.freq) / freq + 0.5)
    local b = math.floor((left.b * left.freq + right.b * right.freq) / freq + 0.5)
    local merged = {
      key = r * 65536 + g * 256 + b,
      r = r,
      g = g,
      b = b,
      freq = freq,
      lum = luminanceOf(r, g, b),
      outline = left.outline or right.outline,
      members = {},
    }
    for _, key in ipairs(left.members) do
      merged.members[#merged.members + 1] = key
    end
    for _, key in ipairs(right.members) do
      merged.members[#merged.members + 1] = key
    end
    table.remove(reps, bestJ)
    table.remove(reps, bestI)
    reps[#reps + 1] = merged
    recomputeAdjacency()
  end
  sortReps()
  recomputeAdjacency()

  local count = #reps
  -- Prefix sums for weighted squared-luminance error of any segment.
  local prefixF, prefixL, prefixL2 = { 0 }, { 0 }, { 0 }
  for i = 1, count do
    prefixF[i + 1] = prefixF[i] + reps[i].freq
    prefixL[i + 1] = prefixL[i] + reps[i].freq * reps[i].lum
    prefixL2[i + 1] = prefixL2[i] + reps[i].freq * reps[i].lum * reps[i].lum
  end
  local function segmentError(first, last)
    local f = prefixF[last + 1] - prefixF[first]
    local l = prefixL[last + 1] - prefixL[first]
    local l2 = prefixL2[last + 1] - prefixL2[first]
    return l2 - (l * l) / f
  end
  local lastOutline = 0
  for i = 1, count do
    if reps[i].outline then
      lastOutline = i
    end
  end

  local bestCost, bestAssignment = nil, nil
  local function consider(assignment, groups)
    local errorSum = 0
    local first = 1
    for group = 1, groups do
      local last = group == groups and count or nil
      if last == nil then
        for i = first, count do
          if assignment[i] ~= group then
            last = i - 1
            break
          end
        end
      end
      assert(last ~= nil)
      errorSum = errorSum + segmentError(first, last)
      first = last + 1
    end
    local mergedAdj = 0
    for i = 1, count do
      for j = i + 1, count do
        if assignment[i] == assignment[j] then
          mergedAdj = mergedAdj + (adj[i][j] or 0)
        end
      end
    end
    local cost = errorSum / totalFreq
    if totalAdj > 0 then
      cost = cost + ADJACENCY_WEIGHT * (mergedAdj / totalAdj)
    end
    if bestCost == nil or cost < bestCost - COST_EPSILON then
      bestCost = cost
      local copy = {}
      for i = 1, count do
        copy[i] = assignment[i]
      end
      bestAssignment = copy
      return
    end
    if math.abs(cost - bestCost) <= COST_EPSILON and bestAssignment ~= nil then
      for i = 1, count do
        if assignment[i] ~= bestAssignment[i] then
          if assignment[i] < bestAssignment[i] then
            local copy = {}
            for k = 1, count do
              copy[k] = assignment[k]
            end
            bestAssignment = copy
          end
          break
        end
      end
    end
  end

  local function walk(position, group, assignment)
    if position > count then
      consider(assignment, group - 1)
      return
    end
    if group > MAX_SHADES then
      return
    end
    -- A shade may stay empty only by closing the palette early; segments
    -- here are nonempty, and fewer-segment assignments arise from ending
    -- the walk at the last representative.
    for last = position, count do
      if group == 1 and last < lastOutline then
        -- skip segments too short to hold every forced outline color
      else
        for i = position, last do
          assignment[i] = group
        end
        if last == count then
          consider(assignment, group)
        else
          walk(last + 1, group + 1, assignment)
        end
        for i = position, last do
          assignment[i] = nil
        end
      end
    end
  end
  walk(1, 1, {})
  assert(bestAssignment ~= nil, "a monochrome partition exists")

  -- One shade byte per group from its frequency-weighted mean luminance.
  local shadeOfRep = {}
  local group = bestAssignment[1]
  local first = 1
  local function shadeSegment(segFirst, segLast)
    local f = prefixF[segLast + 1] - prefixF[segFirst]
    local l = prefixL[segLast + 1] - prefixL[segFirst]
    local gray = grayByteOf(l / f)
    for i = segFirst, segLast do
      shadeOfRep[i] = gray
    end
  end
  for i = 2, count do
    if bestAssignment[i] ~= group then
      shadeSegment(first, i - 1)
      first = i
      group = bestAssignment[i]
    end
  end
  shadeSegment(first, count)

  local shadeOfKey = {}
  for repIndex, rep in ipairs(reps) do
    for _, key in ipairs(rep.members) do
      shadeOfKey[key] = shadeOfRep[repIndex]
    end
  end

  local converted = {}
  for frameIndex, frame in ipairs(frames) do
    local pixels = assert(frame.pixels)
    local out = {}
    for pixel = 0, frame.width * frame.height - 1 do
      local offset = pixel * 4 + 1
      local r, g, b, a = string.byte(pixels, offset, offset + 3)
      if a == 255 then
        local gray = assert(shadeOfKey[r * 65536 + g * 256 + b])
        out[#out + 1] = string.char(gray, gray, gray, 255)
      else
        out[#out + 1] = string.char(r, g, b, a)
      end
    end
    converted[frameIndex] = table.concat(out)
  end
  return converted
end

---@param opts { imagePool: MenuImageScopePool, catalog: PokewalkerVisualCatalog?, cacheFs: table<string, unknown>? }
---@return PokewalkerVisuals
function PokewalkerVisuals.new(opts)
  assert(type(opts) == "table", "companion visual preparation requires options")
  assert(type(opts.imagePool) == "table", "companion visual preparation requires the shared image pool")
  local self = setmetatable({
    _catalog = opts.catalog,
    _cacheFs = opts.cacheFs,
    _lcdRasterCache = {},
    _scope = MenuImageScope.new(opts.imagePool),
    _closed = false,
    _committed = nil,
    _candidate = nil,
    _prep = nil,
    _generation = 0,
    _committedGeneration = 0,
    _cache = {},
    _ephemeralCounter = 0,
  }, PokewalkerVisuals)
  return self
end

-- Adopts a later-arriving course catalog (a recovery-only opening
-- composed before the semantic catalog landed). Committed visuals are
-- untouched; the LCD motif resolves from the new catalog.
---@param catalog PokewalkerVisualCatalog?
function PokewalkerVisuals:setCatalog(catalog)
  self._catalog = catalog
end

---@param self PokewalkerVisuals
---@param cacheKey string
---@param frames PokewalkerVisualFrame[]
---@return PokewalkerPreparedFrame[] cached prepared frames
local function resolveCpuFrames(self, cacheKey, frames)
  local cached = self._cache[cacheKey]
  if cached ~= nil then
    return cached
  end
  local prepared = {}
  for index, frame in ipairs(frames) do
    self._ephemeralCounter = self._ephemeralCounter + 1
    prepared[index] = {
      width = frame.width,
      height = frame.height,
      durationTicks = frame.durationTicks,
      pixels = frame.pixels,
      visual = MenuVisual.visual({
        image = "assets/generated/pokewalker/converted-" .. self._ephemeralCounter .. ".g4im",
        width = frame.width,
        height = frame.height,
        offsetX = 0,
        offsetY = 0,
      }),
    }
  end
  self._cache[cacheKey] = prepared
  return prepared
end

---@param frames PokewalkerVisualFrame[]
---@return PokewalkerPreparedFrame[]
local function pathFrames(frames)
  local prepared = {}
  for index, frame in ipairs(frames) do
    prepared[index] = {
      width = frame.width,
      height = frame.height,
      durationTicks = frame.durationTicks,
      pixels = frame.pixels,
      visual = MenuVisual.visual({
        image = assert(frame.image),
        width = frame.width,
        height = frame.height,
        offsetX = 0,
        offsetY = 0,
      }),
    }
  end
  return prepared
end

---@param frames PokewalkerPreparedFrame[]
---@return MenuVisualPreparedClip
local function loopClip(frames)
  local clipFrames = {}
  for index, frame in ipairs(frames) do
    clipFrames[index] = { visual = frame.visual, durationTicks = frame.durationTicks }
  end
  return MenuVisual.prepareClip({ frames = clipFrames, direction = "forward", playback = "loop", loopFrom = 1 })
end

-- Resolves the demand to an ordered candidate chain (authored override,
-- compatible retail, converted effective icon) and prepares through the
-- shared scope one candidate at a time. Preparation state is owned by
-- this demand: a scope-pending candidate keeps its index (and its
-- scope path set) across ticks until it readies, fails terminally, or
-- the demand changes, so a pending fallback is never cancelled by
-- restarting a failed higher-priority candidate. Conversion happens
-- only once every higher-priority candidate has been rejected. Only
-- when no candidate prepares does the deliberate unavailable visual
-- commit.
---@param demand PokewalkerVisualDemand
---@param allowance { remaining: integer }
---@return PokewalkerVisualOutcome
function PokewalkerVisuals:prepare(demand, allowance)
  if self._closed then
    return { kind = "failed", error = "companion visual preparation is closed", diagnostics = {} }
  end
  assert(type(demand) == "table", "a companion visual demand is required")
  assert(isPositiveInteger(demand.courseId + 1), "a companion visual demand names its course")
  local appearance = demand.appearance
  if type(appearance) ~= "table" then
    return { kind = "failed", error = "companion visual demand carries no appearance", diagnostics = {} }
  end
  self._generation = self._generation + 1
  local generation = self._generation
  self._candidate = nil

  local key = tostring(appearance.identity)
    .. "|"
    .. tostring(appearance.fingerprint)
    .. "|"
    .. tostring(demand.courseId)
  local state = self._prep
  if state == nil or state.key ~= key then
    state = { key = key, index = 1, diagnostics = {}, resourceFailed = false }
    self._prep = state
  end
  local diagnostics = state.diagnostics

  local budget = allowance
  if type(budget) ~= "table" or not isInteger(budget.remaining) then
    budget = { remaining = 64 }
  end
  local function copyDiagnostics()
    local copy = {}
    for i, message in ipairs(diagnostics) do
      copy[i] = message
    end
    return copy
  end
  local function diagnose(message)
    diagnostics[#diagnostics + 1] = message
  end

  local kinds = {}
  if appearance.override ~= nil then
    kinds[#kinds + 1] = "override"
  end
  if appearance.originalAppearance == true and appearance.retail ~= nil then
    kinds[#kinds + 1] = "retail"
  end
  if appearance.icon ~= nil then
    kinds[#kinds + 1] = "converted"
  end

  local lastFailure = nil
  ---@param kind string
  ---@param frames PokewalkerPreparedFrame[]
  ---@param scopeCandidate MenuImageScopeCandidate
  ---@param degraded boolean?
  ---@return PokewalkerVisualOutcome
  local function finishReady(kind, frames, scopeCandidate, degraded)
    local visual = {
      sourceKind = kind,
      degradedRetry = degraded or nil,
      diagnostics = copyDiagnostics(),
      courseId = demand.courseId,
      frames = frames,
      clip = loopClip(frames),
    }
    local outcome = {
      kind = "ready",
      diagnostics = visual.diagnostics,
      visual = visual,
      _generation = generation,
      _scopeCandidate = scopeCandidate,
    }
    self._candidate = outcome
    -- A terminal outcome ends this attempt: the next attempt for the
    -- same demand (the screen's bounded fallback cadence, never a
    -- per-tick retry) starts again at the highest-priority candidate,
    -- which is how a transiently unavailable higher-priority
    -- candidate is re-adopted.
    self._prep = nil
    return outcome
  end

  while state.index <= #kinds do
    local kind = kinds[state.index]
    -- Resolve this candidate only: validation is pure metadata work,
    -- and conversion stays behind this candidate's turn.
    local frames = nil
    local convert = false
    if kind == "converted" then
      local iconFrames, iconReason = validateSource(appearance.icon, "icon")
      if iconFrames == nil then
        diagnose("icon rejected: " .. assert(iconReason))
      else
        for _, frame in ipairs(iconFrames) do
          if frame.pixels == nil then
            diagnose("icon rejected: decoded pixels are required for conversion")
            iconFrames = nil
            break
          end
        end
        frames, convert = iconFrames, true
      end
    else
      local declaredSource = kind == "override" and appearance.override or appearance.retail
      local sourceFrames, sourceReason = validateSource(assert(declaredSource), kind)
      if sourceFrames == nil then
        diagnose(kind .. " rejected: " .. assert(sourceReason))
      else
        frames = sourceFrames
      end
    end

    if frames == nil then
      -- A validation rejection is permanent for this demand and never
      -- schedules re-preparation.
      state.index = state.index + 1
    else
      local paths = {}
      for _, frame in ipairs(frames) do
        if frame.pixels == nil then
          paths[#paths + 1] = frame.image
        end
      end
      local scopeOutcome = self._scope:prepare(paths, budget)
      if scopeOutcome.kind == "pending" then
        return { kind = "pending", diagnostics = copyDiagnostics() }
      end
      if scopeOutcome.kind == "failed" then
        lastFailure = scopeOutcome.error
        diagnose("optional companion art unavailable: " .. tostring(lastFailure))
        -- A higher-priority candidate whose resource scope failed
        -- terminally marks a later candidate's adoption for the
        -- bounded cadence, so temporarily failed compatible art is
        -- re-adopted under the same demand instead of being
        -- suppressed for the screen.
        if kind ~= "converted" then
          state.resourceFailed = true
        end
        state.index = state.index + 1
      else
        local cacheKey = kind .. "|" .. tostring(appearance.identity) .. "|" .. tostring(appearance.fingerprint)
        local prepared
        if convert then
          prepared = self._cache[cacheKey]
          if prepared == nil then
            local converted = convertFrames(frames)
            local convertedFrames = {}
            for index, frame in ipairs(frames) do
              convertedFrames[index] = {
                width = frame.width,
                height = frame.height,
                durationTicks = frame.durationTicks,
                pixels = converted[index],
              }
            end
            prepared = resolveCpuFrames(self, cacheKey, convertedFrames)
          end
        elseif #paths == 0 then
          prepared = resolveCpuFrames(self, cacheKey, frames)
        else
          prepared = pathFrames(frames)
        end
        return finishReady(kind, prepared, assert(scopeOutcome.candidate), state.resourceFailed)
      end
    end
  end

  -- No candidate prepared: publish the deliberate unavailable visual
  -- instead of stranding the session behind a failed leaf. Structural
  -- failures (a closed owner) still fail below. This terminal outcome
  -- also ends the attempt (see finishReady).
  local note = "no usable companion appearance; an unavailable visual is shown"
  if diagnostics[#diagnostics] ~= note then
    diagnose(note)
  end
  local emptyOutcome = self._scope:prepare({}, budget)
  if emptyOutcome.kind ~= "ready" then
    self._prep = nil
    return { kind = "failed", error = lastFailure, diagnostics = copyDiagnostics() }
  end
  local frames = resolveCpuFrames(self, "unavailable", {
    { width = 1, height = 1, durationTicks = 1, pixels = string.char(0, 0, 0, 0) },
  })
  return finishReady("unavailable", frames, assert(emptyOutcome.candidate))
end

---@param outcome PokewalkerVisualOutcome?
---@return boolean true when the ready candidate published
function PokewalkerVisuals:commit(outcome)
  if self._closed or type(outcome) ~= "table" or outcome.kind ~= "ready" then
    return false
  end
  if outcome ~= self._candidate or outcome._generation ~= self._generation then
    return false
  end
  local retire = self._scope:adopt(assert(outcome._scopeCandidate))
  self._committedGeneration = self._committedGeneration + 1
  self._committed = outcome.visual
  self._candidate = nil
  retire()
  return true
end

---@return PokewalkerPreparedVisual?
function PokewalkerVisuals:visual()
  return self._committed
end

---@return integer commit counter, incremented on every publication
function PokewalkerVisuals:generation()
  return self._committedGeneration
end

function PokewalkerVisuals:close()
  if self._closed then
    return
  end
  self._closed = true
  self._candidate = nil
  self._prep = nil
  pcall(function()
    self._scope:release()
  end)
  self._committed = nil
  self._cache = {}
  self._lcdRasterCache = {}
end

-- Native LCD preparation: detached four-index rasters decoded from
-- the selected generated view on the CPU (never GPU readback). The
-- course motif comes from the course's scene image; sprite frames
-- follow the same effective selection as the prepared visual
-- (authored override, fingerprint-compatible retail, then the
-- converted effective icon) and convert RGBA shades to LCD indices,
-- preserving the lightest shade as background index 0.

local LCD_SHADES = { 255, 190, 118, 36 }
local LCD_FRAME_WIDTH = 32
local LCD_FRAME_HEIGHT = 24

---@param span string|table<string, unknown>
---@return string
local function spanString(span)
  if type(span) == "string" then
    return span
  end
  assert(type(span) == "table" and type(span.toString) == "function", "a raster span materializes to bytes")
  return span:toString() --[[@as string]]
end

---@param cacheFs table<string, unknown>?
---@param path string
---@return { width: integer, height: integer, rgba: string }?
local function decodeRasterPath(cacheFs, path)
  if type(cacheFs) ~= "table" or type(cacheFs.read) ~= "function" then
    return nil
  end
  local okBytes, bytes = pcall(function()
    return cacheFs:read(path)
  end)
  if not okBytes or type(bytes) ~= "string" then
    return nil
  end
  local okView, viewed = pcall(RasterImageFormat.view, bytes)
  if not okView or type(viewed) ~= "table" then
    return nil
  end
  local width, height = viewed.width, viewed.height
  if not isPositiveInteger(width) or not isPositiveInteger(height) then
    return nil
  end
  local indexData = spanString(viewed.indexData)
  if viewed.representation == "rgba8" then
    if #indexData ~= width * height * 4 then
      return nil
    end
    return { width = width, height = height, rgba = indexData }
  end
  if viewed.paletteData == nil then
    return nil
  end
  local palette = spanString(viewed.paletteData)
  local out = {}
  for pixel = 1, width * height do
    local slot = string.byte(indexData, pixel)
    if slot == nil then
      return nil
    end
    out[#out + 1] = string.sub(palette, slot * 4 + 1, slot * 4 + 4)
  end
  return { width = width, height = height, rgba = table.concat(out) }
end

---@param width integer
---@param height integer
---@param rgba string
---@return string LCD index pixels, row-major values 0..3
local function rgbaToIndices(width, height, rgba)
  local out = {}
  for pixel = 0, width * height - 1 do
    local offset = pixel * 4 + 1
    local r, g, b, a = string.byte(rgba, offset, offset + 3)
    if a ~= nil and a < 128 then
      out[#out + 1] = string.char(0)
    else
      local gray = grayByteOf(luminanceOf(r or 0, g or 0, b or 0))
      local best, bestDistance = 0, math.huge
      for index, shade in ipairs(LCD_SHADES) do
        local distance = math.abs(gray - shade)
        if distance < bestDistance then
          best, bestDistance = index - 1, distance
        end
      end
      out[#out + 1] = string.char(best)
    end
  end
  return table.concat(out)
end

---@param raster { width: integer, height: integer, pixels: string }
---@param targetWidth integer
---@param targetHeight integer
---@return { width: integer, height: integer, pixels: string }
local function scaledIndices(raster, targetWidth, targetHeight)
  if raster.width == targetWidth and raster.height == targetHeight then
    return raster
  end
  local out = {}
  for y = 0, targetHeight - 1 do
    local srcY = math.floor(y * raster.height / targetHeight)
    for x = 0, targetWidth - 1 do
      local srcX = math.floor(x * raster.width / targetWidth)
      out[#out + 1] = string.char(string.byte(raster.pixels, srcY * raster.width + srcX + 1))
    end
  end
  return { width = targetWidth, height = targetHeight, pixels = table.concat(out) }
end

---@param cache table<string, { width: integer, height: integer, rgba: string }>
---@param cacheFs table<string, unknown>?
---@param path string
---@return { width: integer, height: integer, rgba: string }?
local function decodeCached(cache, cacheFs, path)
  local cached = cache[path]
  if cached ~= nil then
    return cached
  end
  local decoded = decodeRasterPath(cacheFs, path)
  if decoded ~= nil then
    cache[path] = decoded
  end
  return decoded
end

---@param cacheFs table<string, unknown>? selected generated view
---@param courses table<integer, table<string, unknown>>? semantic course catalog
---@param courseId integer
---@return { width: integer, height: integer, pixels: string }? 32x24 motif raster
function PokewalkerVisuals.lcdMotifFrom(cacheFs, courses, courseId)
  if type(courses) ~= "table" then
    return nil
  end
  local course = courses[courseId]
  if type(course) ~= "table" then
    return nil
  end
  local path = type(course.scene) == "string" and course.scene
    or (type(course.scene) == "table" and type(course.scene.image) == "string" and course.scene.image or nil)
  if path == nil then
    return nil
  end
  local decoded = decodeRasterPath(cacheFs, path)
  if decoded == nil then
    return nil
  end
  local indices = rgbaToIndices(decoded.width, decoded.height, decoded.rgba)
  return scaledIndices(
    { width = decoded.width, height = decoded.height, pixels = indices },
    LCD_FRAME_WIDTH,
    LCD_FRAME_HEIGHT
  )
end

---@param courseId integer
---@return { width: integer, height: integer, pixels: string }? 32x24 motif raster
function PokewalkerVisuals:lcdMotif(courseId)
  if self._closed then
    return nil
  end
  if type(self._catalog) ~= "table" or type(self._catalog.courses) ~= "table" then
    return nil
  end
  return PokewalkerVisuals.lcdMotifFrom(self._cacheFs, self._catalog.courses, courseId)
end

-- Effective sprite frames as detached 32x24 LCD index rasters,
-- following the host candidate order. Returns nil when no candidate
-- can decode; callers that only need names and the motif do not gate
-- on sprites. The decode is pure CPU work over the generated view,
-- so it is shared by the instance method (cached across calls) and
-- the pool-free static entry below.
---@param cacheFs table<string, unknown>?
---@param rasterCache table<string, { width: integer, height: integer, rgba: string }>
---@param appearance PokewalkerAppearance
---@return { width: integer, height: integer, pixels: string }[]?
local function lcdFramesFromCache(cacheFs, rasterCache, appearance)
  if type(appearance) ~= "table" then
    return nil
  end
  local function convertFramesList(frames)
    local out = {}
    for index, frame in ipairs(frames) do
      local rgba = frame.pixels
      if rgba == nil and type(frame.image) == "string" then
        local decoded = decodeCached(rasterCache, cacheFs, frame.image)
        if decoded ~= nil then
          rgba = decoded.rgba
          frame = { width = decoded.width, height = decoded.height }
        end
      end
      if rgba == nil then
        return nil
      end
      local indices = rgbaToIndices(frame.width, frame.height, rgba)
      out[index] = scaledIndices(
        { width = frame.width, height = frame.height, pixels = indices },
        LCD_FRAME_WIDTH,
        LCD_FRAME_HEIGHT
      )
    end
    return out
  end
  local function fromSource(source, convert)
    if type(source) ~= "table" then
      return nil
    end
    local frames = validateSource(source, "lcd")
    if frames == nil then
      return nil
    end
    if convert then
      local converted = convertFrames(frames)
      local convertedFrames = {}
      for index, pixels in ipairs(converted) do
        convertedFrames[index] = { width = frames[index].width, height = frames[index].height, pixels = pixels }
      end
      return convertFramesList(convertedFrames)
    end
    return convertFramesList(frames)
  end
  if appearance.override ~= nil then
    local frames = fromSource(appearance.override, false)
    if frames ~= nil then
      return frames
    end
  end
  if appearance.originalAppearance == true and appearance.retail ~= nil then
    local frames = fromSource(appearance.retail, false)
    if frames ~= nil then
      return frames
    end
  end
  if appearance.icon ~= nil then
    return fromSource(appearance.icon, true)
  end
  return nil
end

---@param appearance PokewalkerAppearance
---@return { width: integer, height: integer, pixels: string }[]?
function PokewalkerVisuals:lcdFramesFor(appearance)
  if self._closed then
    return nil
  end
  return lcdFramesFromCache(self._cacheFs, self._lcdRasterCache, appearance)
end

-- Pool-free LCD frames for owners that hold only the generated view
-- (a companion child whose presentation pool has not been adopted
-- yet): the same candidate order and conversion, with a fresh
-- per-call raster cache.
---@param cacheFs table<string, unknown>?
---@param appearance PokewalkerAppearance
---@return { width: integer, height: integer, pixels: string }[]?
function PokewalkerVisuals.lcdFramesFrom(cacheFs, appearance)
  return lcdFramesFromCache(cacheFs, {}, appearance)
end

return PokewalkerVisuals
