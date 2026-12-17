-- The walker's companion and course art as native LCD rasters, decoded
-- on the CPU from the selected generated view. The effective appearance
-- resolves to an authored override, a compatible retail walker visual,
-- or a deterministic monochrome conversion of the effective icon.

local MonCache = require("libs.assets.src.MonCache")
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

-- One 32x24 LCD walk frame.
---@class PokewalkerLcdFrame
---@field width integer
---@field height integer
---@field pixels string row-major LCD indices 0..3

local PokewalkerVisuals = {}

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

-- Native LCD preparation: detached four-index rasters decoded from
-- the selected generated view on the CPU (never GPU readback). RGBA
-- shades convert to LCD indices, preserving the lightest shade as
-- background index 0.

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

-- Effective walk frames as detached 32x24 LCD index rasters carrying
-- their source timing, in candidate order: a valid authored override,
-- then the retail visual when the appearance is the original one, then
-- the converted effective icon. Returns nil when no candidate decodes.
---@param cacheFs table<string, unknown>? selected generated view
---@param appearance PokewalkerAppearance
---@return PokewalkerLcdFrame[]?
function PokewalkerVisuals.lcdFramesFrom(cacheFs, appearance)
  if type(appearance) ~= "table" then
    return nil
  end
  local rasterCache = {}
  ---@param frames PokewalkerVisualFrame[]
  ---@return PokewalkerLcdFrame[]?
  local function lcdFrames(frames)
    local out = {}
    for index, frame in ipairs(frames) do
      local width, height, rgba = frame.width, frame.height, frame.pixels
      if rgba == nil and type(frame.image) == "string" then
        local decoded = decodeCached(rasterCache, cacheFs, frame.image)
        if decoded ~= nil then
          width, height, rgba = decoded.width, decoded.height, decoded.rgba
        end
      end
      if rgba == nil then
        return nil
      end
      local scaled = scaledIndices(
        { width = width, height = height, pixels = rgbaToIndices(width, height, rgba) },
        LCD_FRAME_WIDTH,
        LCD_FRAME_HEIGHT
      )
      out[index] = {
        width = scaled.width,
        height = scaled.height,
        pixels = scaled.pixels,
      }
    end
    return out
  end
  ---@param source PokewalkerVisualSource?
  ---@param convert boolean
  ---@return PokewalkerLcdFrame[]?
  local function fromSource(source, convert)
    local frames = source ~= nil and validateSource(source, "lcd") or nil
    if frames == nil then
      return nil
    end
    if not convert then
      return lcdFrames(frames)
    end
    for _, frame in ipairs(frames) do
      if frame.pixels == nil then
        return nil
      end
    end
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
    return lcdFrames(convertedFrames)
  end
  local frames = fromSource(appearance.override, false)
  if frames == nil and appearance.originalAppearance == true then
    frames = fromSource(appearance.retail, false)
  end
  return frames or fromSource(appearance.icon, true)
end

-- DJB2 over a byte string: the demand content discriminator, so a
-- content change under one species/form re-resolves the visual.
---@param text string
---@return string
function PokewalkerVisuals.contentHash(text)
  local hash = 5381
  for index = 1, #text do
    hash = (hash * 33 + string.byte(text, index)) % 4294967296
  end
  return string.format("%08x:%d", hash, #text)
end

-- Retail frames from one catalog walker icon record; nil when the record
-- carries no compatible path-backed frames.
---@param entry table<string, unknown>? catalog walker icon record
---@return PokewalkerVisualSource? retail source with path-backed frames
---@return string content discriminator over the retail frame records
function PokewalkerVisuals.retailSource(entry)
  if entry == nil or type(entry.frames) ~= "table" or #entry.frames < 1 then
    return nil, ""
  end
  local frames = {}
  local parts = {}
  for index, frame in
    ipairs(entry.frames --[[@as table[] ]])
  do
    if type(frame) ~= "table" or type(frame.image) ~= "string" then
      return nil, ""
    end
    frames[index] = {
      image = frame.image,
      width = frame.width,
      height = frame.height,
      durationTicks = frame.durationTicks,
    }
    parts[#parts + 1] = table.concat({
      tostring(frame.image),
      tostring(frame.width),
      tostring(frame.height),
      tostring(frame.durationTicks),
    }, ":")
  end
  return { frames = frames }, PokewalkerVisuals.contentHash(table.concat(parts, "|"))
end

-- The effective icon for one selector decoded through a mon icon
-- provider, plus its content discriminator: pixel frames hash through the
-- canonical MonCache appearance hash (the representation the producer
-- stamps as the retail baseline), so effective and baseline compare
-- directly. Nil while the icon page has not arrived.
---@param provider table<string, unknown>? a provider with decodedFrames(selector)
---@param selector string
---@return PokewalkerVisualSource? icon source
---@return string content discriminator over the decoded frame bytes
function PokewalkerVisuals.iconSource(provider, selector)
  if provider == nil or type(provider.decodedFrames) ~= "function" then
    return nil, ""
  end
  local ok, decoded = pcall(function()
    return provider:decodedFrames(selector)
  end)
  if not ok or type(decoded) ~= "table" or type(decoded.frames) ~= "table" then
    return nil, ""
  end
  local parts = {}
  local pixelFrames = {}
  local allPixels = true
  for _, frame in ipairs(decoded.frames) do
    if type(frame) == "table" and type(frame.pixels) == "string" then
      parts[#parts + 1] = PokewalkerVisuals.contentHash(frame.pixels)
      pixelFrames[#pixelFrames + 1] = frame.pixels
    else
      allPixels = false
      parts[#parts + 1] = "path:" .. tostring(type(frame) == "table" and frame.image or "?")
    end
  end
  local hash = allPixels and MonCache.iconAppearanceHash(pixelFrames)
    or PokewalkerVisuals.contentHash(table.concat(parts, "|"))
  return decoded, --[[@as PokewalkerVisualSource]]
    hash
end

-- The one effective-appearance resolution for a canonical icon
-- selector: an authored override record wins outright; otherwise the
-- retail walker sprite stands only when the effective icon still
-- hashes to the producer baseline stamped beside it, and any other
-- case converts the effective icon. Unknown compatibility is
-- conservative (retail is never assumed original without a baseline
-- or an arrived effective page).
---@param selector string canonical icon selector
---@param identity string demand identity for the selector
---@param retailEntry table<string, unknown>? the selector's catalog walker icon record
---@param iconSource fun(): PokewalkerVisualSource?, string the selector's effective icon and its discriminator
---@return PokewalkerAppearance
function PokewalkerVisuals.appearanceFor(selector, identity, retailEntry, iconSource)
  if type(retailEntry) == "table" and retailEntry.override == true then
    -- One lookup serves the declared record: prepared, it is the
    -- override; unprepared (malformed frames), the raw record rides
    -- along so the visuals owner retains the rejection diagnostic.
    -- It is never also a separate retail candidate -- the same paths
    -- are not an independent fallback. When it fails, the effective
    -- icon conversion is the fallback.
    local override, overrideHash = PokewalkerVisuals.retailSource(retailEntry)
    local icon, iconHash = iconSource()
    return {
      identity = identity,
      fingerprint = selector .. "|override:" .. overrideHash .. "|icon:" .. iconHash,
      originalAppearance = false,
      override = (override ~= nil and override or retailEntry) --[[@as PokewalkerVisualSource?]],
      icon = icon,
    }
  end
  local retail, retailHash = PokewalkerVisuals.retailSource(retailEntry)
  local expectedFingerprint = type(retailEntry) == "table" and retailEntry.iconFingerprint or nil
  local icon, iconHash = nil, ""
  if retail == nil or type(expectedFingerprint) ~= "string" or expectedFingerprint ~= "" then
    icon, iconHash = iconSource()
  end
  local original = false
  if retail ~= nil and type(expectedFingerprint) == "string" and expectedFingerprint ~= "" then
    original = icon ~= nil and iconHash == expectedFingerprint
  end
  return {
    identity = identity,
    fingerprint = selector .. "|" .. retailHash .. "|" .. iconHash,
    originalAppearance = original,
    retail = retail,
    icon = icon,
  }
end

return PokewalkerVisuals
