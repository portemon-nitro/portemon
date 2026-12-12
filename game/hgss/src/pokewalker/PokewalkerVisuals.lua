-- Prepared companion visuals for the walker screen: resolves the effective
-- appearance to an authored override, a compatible retail walker visual, or
-- a deterministic monochrome conversion of the effective icon, then prepares
-- the course scene and sprite through the shared menu image scope. Only
-- committed visuals are drawn; pending or failed candidates never disturb
-- the committed generation, and close releases every borrow exactly once.

local MenuImageScope = require("libs.hgss.src.presentation.MenuImageScope")
local MenuVisual = require("libs.assets.src.MenuVisual")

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
---@field diagnostics string[]
---@field courseId integer
---@field frames PokewalkerPreparedFrame[]
---@field clip MenuVisualPreparedClip
---@field images table<string, love.Image> every scope-prepared path (course scene included) to its lease image; pool-owned, released by the scope
---@field frameImages (love.Image?)[] frame-aligned realized images for CPU frames; nil where a frame has no realized image

---@class PokewalkerVisualOutcome
---@field kind string "pending"|"failed"|"ready"
---@field error string?
---@field diagnostics string[]
---@field visual PokewalkerPreparedVisual?
---@field _generation integer? generation of a ready candidate, checked on commit
---@field _scopeCandidate MenuImageScopeCandidate? adopted image scope candidate of a ready outcome
---@field _frameImages (love.Image?)[] frame-aligned ephemeral realized images owned by a ready outcome

---@class PokewalkerVisualCatalog
---@field courses table<integer, table<string, unknown>>

---@class PokewalkerGraphics
---@field newImage fun(dataOrPixels: unknown): love.Image?
---@field newImageData fun(width: integer, height: integer, format: string, pixels: string): unknown

---@class PokewalkerCpuResolution
---@field frames PokewalkerPreparedFrame[]
---@field frameImages (love.Image?)[] frame-aligned realized images; nil where a frame realized none

---@class PokewalkerVisuals
---@field _pool MenuImageScopePool
---@field _graphics PokewalkerGraphics?
---@field _catalog PokewalkerVisualCatalog?
---@field _scope MenuImageScope
---@field _closed boolean
---@field _committed PokewalkerPreparedVisual?
---@field _committedFrameImages (love.Image?)[]
---@field _candidate PokewalkerVisualOutcome?
---@field _generation integer
---@field _cache table<string, PokewalkerCpuResolution>
---@field _cacheOrder string[]
---@field _releasedFrameImages table<love.Image, boolean> ephemeral images already released once, across supersede and close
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

---@param graphics PokewalkerGraphics?
---@param width integer
---@param height integer
---@param pixels string
---@return love.Image? realized image
local function realizeImage(graphics, width, height, pixels)
  if type(graphics) ~= "table" or type(graphics.newImage) ~= "function" then
    return nil
  end
  local data = nil
  if type(graphics.newImageData) == "function" then
    local ok, created = pcall(graphics.newImageData, width, height, "rgba8", pixels)
    if ok then
      data = created
    end
  end
  if data == nil and type(_G.love) == "table" and type(_G.love.image) == "table" then
    local ok, created = pcall(_G.love.image.newImageData, width, height, "rgba8", pixels)
    if ok then
      data = created
    end
  end
  local ok, image = pcall(graphics.newImage, data or pixels)
  if ok and type(image) == "table" then
    return image
  end
  return nil
end

---@param image love.Image?
local function releaseImage(image)
  if type(image) == "table" and type(image.release) == "function" then
    pcall(image.release, image)
  end
end

---@param opts { imagePool: MenuImageScopePool, graphics: PokewalkerGraphics?, catalog: PokewalkerVisualCatalog? }
---@return PokewalkerVisuals
function PokewalkerVisuals.new(opts)
  assert(type(opts) == "table", "companion visual preparation requires options")
  assert(type(opts.imagePool) == "table", "companion visual preparation requires the shared image pool")
  local self = setmetatable({
    _pool = opts.imagePool,
    _graphics = opts.graphics,
    _catalog = opts.catalog,
    _scope = MenuImageScope.new(opts.imagePool),
    _closed = false,
    _committed = nil,
    _committedFrameImages = {},
    _candidate = nil,
    _generation = 0,
    _cache = {},
    _cacheOrder = {},
    _releasedFrameImages = {},
    _ephemeralCounter = 0,
  }, PokewalkerVisuals)
  return self
end

---@param self PokewalkerVisuals
---@param courseId integer
---@return string? scene logical image path
local function scenePathFor(self, courseId)
  if type(self._catalog) ~= "table" or type(self._catalog.courses) ~= "table" then
    return nil
  end
  local course = self._catalog.courses[courseId]
  if type(course) ~= "table" then
    return nil
  end
  if type(course.scene) == "string" then
    return course.scene
  end
  if type(course.scene) == "table" and type(course.scene.image) == "string" then
    return course.scene.image
  end
  return nil
end

---@param self PokewalkerVisuals
---@param cacheKey string
---@param frames PokewalkerVisualFrame[]
---@return PokewalkerCpuResolution cached resolution
local function resolveCpuFrames(self, cacheKey, frames)
  local cached = self._cache[cacheKey]
  if cached ~= nil then
    return cached
  end
  local frameImages = {}
  local prepared = {}
  for index, frame in ipairs(frames) do
    self._ephemeralCounter = self._ephemeralCounter + 1
    local path = "assets/generated/pokewalker/converted-" .. self._ephemeralCounter .. ".g4im"
    local visual = MenuVisual.visual({
      image = path,
      width = frame.width,
      height = frame.height,
      offsetX = 0,
      offsetY = 0,
    })
    if frame.pixels ~= nil then
      frameImages[index] = realizeImage(self._graphics, frame.width, frame.height, frame.pixels)
    end
    prepared[index] = {
      width = frame.width,
      height = frame.height,
      durationTicks = frame.durationTicks,
      pixels = frame.pixels,
      visual = visual,
    }
  end
  local resolution = { frames = prepared, frameImages = frameImages }
  self._cache[cacheKey] = resolution
  self._cacheOrder[#self._cacheOrder + 1] = cacheKey
  return resolution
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

  local diagnostics = {}
  local sourceKind, frames, resolutionFrames, resolutionFrameImages

  local overrideFrames, overrideReason = nil, nil
  if appearance.override ~= nil then
    overrideFrames, overrideReason = validateSource(appearance.override, "override")
  end
  if overrideFrames ~= nil then
    local allCpu = true
    for _, frame in ipairs(overrideFrames) do
      if frame.image ~= nil then
        allCpu = false
      end
    end
    sourceKind = "override"
    if allCpu then
      local resolution = resolveCpuFrames(
        self,
        "override|" .. tostring(appearance.identity) .. "|" .. tostring(appearance.fingerprint),
        overrideFrames
      )
      frames, resolutionFrameImages = resolution.frames, resolution.frameImages
    else
      frames = pathFrames(overrideFrames)
    end
  else
    if appearance.override ~= nil then
      diagnostics[#diagnostics + 1] = "override rejected: " .. assert(overrideReason)
    end
    local retailFrames, retailReason = nil, nil
    if appearance.originalAppearance == true and appearance.retail ~= nil then
      retailFrames, retailReason = validateSource(appearance.retail, "retail")
    end
    if retailFrames ~= nil then
      local allCpu = true
      for _, frame in ipairs(retailFrames) do
        if frame.image ~= nil then
          allCpu = false
        end
      end
      sourceKind = "retail"
      if allCpu then
        local resolution = resolveCpuFrames(
          self,
          "retail|" .. tostring(appearance.identity) .. "|" .. tostring(appearance.fingerprint),
          retailFrames
        )
        frames, resolutionFrameImages = resolution.frames, resolution.frameImages
      else
        frames = pathFrames(retailFrames)
      end
    else
      if appearance.originalAppearance == true and appearance.retail ~= nil then
        diagnostics[#diagnostics + 1] = "retail rejected: " .. assert(retailReason)
      end
      local iconFrames, iconReason = validateSource(appearance.icon, "icon")
      if iconFrames ~= nil then
        local allCpu = true
        for _, frame in ipairs(iconFrames) do
          if frame.pixels == nil then
            allCpu = false
          end
        end
        if allCpu then
          local cacheKey = "converted|" .. tostring(appearance.identity) .. "|" .. tostring(appearance.fingerprint)
          local cached = self._cache[cacheKey]
          if cached ~= nil then
            frames, resolutionFrameImages = cached.frames, cached.frameImages
          else
            local converted = convertFrames(iconFrames)
            local convertedFrames = {}
            for index, frame in ipairs(iconFrames) do
              convertedFrames[index] = {
                width = frame.width,
                height = frame.height,
                durationTicks = frame.durationTicks,
                pixels = converted[index],
              }
            end
            local resolution = resolveCpuFrames(self, cacheKey, convertedFrames)
            frames, resolutionFrameImages = resolution.frames, resolution.frameImages
          end
          sourceKind = "converted"
        else
          diagnostics[#diagnostics + 1] = "icon rejected: decoded pixels are required for conversion"
        end
      elseif appearance.icon ~= nil then
        diagnostics[#diagnostics + 1] = "icon rejected: " .. assert(iconReason)
      end
    end
  end

  if sourceKind == nil then
    diagnostics[#diagnostics + 1] = "no usable companion appearance; an unavailable visual is shown"
    sourceKind = "unavailable"
    local resolution = resolveCpuFrames(self, "unavailable", {
      { width = 1, height = 1, durationTicks = 1, pixels = string.char(0, 0, 0, 0) },
    })
    frames, resolutionFrameImages = resolution.frames, resolution.frameImages
  end
  assert(frames ~= nil and sourceKind ~= nil)
  resolutionFrames = frames

  local paths = {}
  local seen = {}
  local function addPath(path)
    if type(path) == "string" and path ~= "" and seen[path] ~= true then
      seen[path] = true
      paths[#paths + 1] = path
    end
  end
  addPath(scenePathFor(self, demand.courseId))
  for _, frame in ipairs(resolutionFrames) do
    if frame.pixels == nil then
      addPath(frame.visual.image)
    end
  end

  local budget = allowance
  if type(budget) ~= "table" or not isInteger(budget.remaining) then
    budget = { remaining = 64 }
  end
  local scopeOutcome = self._scope:prepare(paths, budget)
  local diagCopy = {}
  for i, message in ipairs(diagnostics) do
    diagCopy[i] = message
  end
  if scopeOutcome.kind == "pending" then
    return { kind = "pending", diagnostics = diagCopy }
  end
  if scopeOutcome.kind == "failed" then
    return { kind = "failed", error = scopeOutcome.error, diagnostics = diagCopy }
  end

  local clipFrames = {}
  for index, frame in ipairs(resolutionFrames) do
    clipFrames[index] = { visual = frame.visual, durationTicks = frame.durationTicks }
  end
  -- The paint surface rides on the visual itself: every scope-prepared
  -- path (course scene included) maps to its lease image, and CPU frames
  -- keep their realized images frame-aligned. Lease images stay
  -- pool-owned through the scope; only frameImages are released here.
  local leaseImages = {}
  for path, lease in pairs(assert(scopeOutcome.candidate).images) do
    local image = lease.image
    assert(image ~= nil, "scope lease for " .. path .. " carries its image")
    leaseImages[path] = image --[[@as love.Image]]
  end
  local visual = {
    sourceKind = sourceKind,
    diagnostics = diagCopy,
    courseId = demand.courseId,
    frames = resolutionFrames,
    clip = MenuVisual.prepareClip({
      frames = clipFrames,
      direction = "forward",
      playback = "loop",
      loopFrom = 1,
    }),
    images = leaseImages,
    frameImages = resolutionFrameImages or {},
  }
  local outcome = {
    kind = "ready",
    diagnostics = diagCopy,
    visual = visual,
    _generation = generation,
    _scopeCandidate = scopeOutcome.candidate,
    _frameImages = resolutionFrameImages or {},
  }
  self._candidate = outcome
  return outcome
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
  local previousFrameImages = self._committedFrameImages
  self._committed = outcome.visual
  self._committedFrameImages = outcome._frameImages or {}
  self._candidate = nil
  retire()
  local kept = {}
  for _, image in pairs(self._committedFrameImages) do
    kept[image] = true
  end
  local releasedNow = {}
  for _, image in pairs(previousFrameImages) do
    if image ~= nil and kept[image] ~= true and self._releasedFrameImages[image] ~= true then
      self._releasedFrameImages[image] = true
      releasedNow[image] = true
      releaseImage(image)
    end
  end
  if next(releasedNow) ~= nil then
    -- A released image must never serve a later prepare from the cache.
    local order = {}
    for _, key in ipairs(self._cacheOrder) do
      local resolution = self._cache[key]
      local dead = false
      if resolution ~= nil then
        for _, image in pairs(resolution.frameImages) do
          if image ~= nil and releasedNow[image] == true then
            dead = true
            break
          end
        end
      end
      if resolution ~= nil and not dead then
        order[#order + 1] = key
      else
        self._cache[key] = nil
      end
    end
    self._cacheOrder = order
  end
  return true
end

---@return PokewalkerPreparedVisual?
function PokewalkerVisuals:visual()
  return self._committed
end

function PokewalkerVisuals:close()
  if self._closed then
    return
  end
  self._closed = true
  self._candidate = nil
  if type(self._scope) == "table" and type(self._scope.release) == "function" then
    pcall(function()
      self._scope:release()
    end)
  end
  local function releaseAll(frameImages)
    for _, image in pairs(frameImages or {}) do
      if image ~= nil and self._releasedFrameImages[image] ~= true then
        self._releasedFrameImages[image] = true
        releaseImage(image)
      end
    end
  end
  releaseAll(self._committedFrameImages)
  for _, key in ipairs(self._cacheOrder) do
    local resolution = self._cache[key]
    if resolution ~= nil then
      releaseAll(resolution.frameImages)
    end
  end
  self._committed = nil
  self._committedFrameImages = {}
  self._cache = {}
  self._cacheOrder = {}
end

return PokewalkerVisuals
