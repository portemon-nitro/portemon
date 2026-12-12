-- Companion visual preparation from an effective appearance: an authored
-- override wins when valid, a retail walker visual serves only the
-- original appearance, and any other effective icon converts to a shared
-- monochrome palette across all frames. Conversion is deterministic,
-- preserves alpha and frame timing, keeps dark outlines darkest, and
-- never mutates the source frames. Synthetic CPU frames stand in for
-- decoded icon data; no ROM assets are involved.

local Assert = require("tests.support.Assert")
local SharedImagePoolFake = require("tests.support.SharedImagePoolFake")

local OWNER_MODULE = "game.hgss.src.pokewalker.PokewalkerVisuals"

local T = {}

---@param behavior string missing companion visual behavior under test
---@return table the loaded companion visual owner
local function requirePresent(behavior)
  local ok, loaded = pcall(require, OWNER_MODULE)
  Assert.isTrue(
    ok,
    "companion visual preparation must exist so the walker scene can show the effective appearance: "
      .. behavior
      .. " ("
      .. tostring(loaded)
      .. ")"
  )
  assert(loaded ~= nil, "the companion visual owner module loads")
  return loaded --[[@as table]]
end

-- Permissive graphics stand-in: converted frames may realize an ephemeral
-- image through the injected namespace, sized from real image data when
-- the data carries its own dimensions.
---@return table graphics fake with an image census
local function stubGraphics()
  local images = {}
  local graphics = { images = images }
  function graphics.newImage(data)
    local width, height = 16, 16
    if type(data) == "userdata" and data.getWidth ~= nil then
      local okW, w = pcall(function()
        return data:getWidth()
      end)
      local okH, h = pcall(function()
        return data:getHeight()
      end)
      if okW and okH and type(w) == "number" and type(h) == "number" then
        width, height = w, h
      end
    end
    local image = { released = false, releaseCount = 0 }
    function image:getWidth()
      return width
    end
    function image:getHeight()
      return height
    end
    function image:getDimensions()
      return width, height
    end
    function image:setFilter() end
    function image:setWrap() end
    function image:release()
      self.released = true
      self.releaseCount = self.releaseCount + 1
    end
    images[#images + 1] = image
    return image
  end
  if love ~= nil and love.image ~= nil and love.image.newImageData ~= nil then
    graphics.newImageData = function(width, height, ...)
      return love.image.newImageData(width, height, ...)
    end
  end
  function graphics.newQuad(x, y, width, height, imageWidth, imageHeight)
    return { x = x, y = y, width = width, height = height, imageWidth = imageWidth, imageHeight = imageHeight }
  end
  return graphics
end

local SCENE_A = "assets/generated/pokewalker/course-0-scene.g4im"
local SCENE_B = "assets/generated/pokewalker/course-1-scene.g4im"

---@return table synthetic validated course catalog in the semantic cache shape
local function catalog()
  return {
    courses = {
      [0] = { id = 0, name = "Course Zero", description = "First course.", requiredWatts = 0, scene = SCENE_A },
      [1] = { id = 1, name = "Course One", description = "Second course.", requiredWatts = 0, scene = SCENE_B },
    },
  }
end

---@param pool table shared image pool double
---@param graphics table graphics fake
---@return table owner companion visual owner over the synthetic catalog and pool
local function newOwner(pool, graphics)
  local Owner = requirePresent("effective appearance resolution and monochrome conversion")
  return Owner.new({ imagePool = pool, graphics = graphics, catalog = catalog() })
end

---@return table pool fake backing the owner under test
local function newPool()
  return SharedImagePoolFake.new()
end

-- One RGBA color keyed by a single character in a row string.
---@param r integer red channel
---@param g integer green channel
---@param b integer blue channel
---@param a integer alpha channel
---@return table color record
local function color(r, g, b, a)
  return { r = r, g = g, b = b, a = a }
end

local COLORS = {
  ["."] = color(200, 100, 50, 0),
  O = color(0, 0, 0, 255),
  D = color(70, 70, 70, 255),
  A = color(255, 0, 0, 255),
  B = color(0, 148, 0, 255),
  L = color(240, 240, 240, 255),
  S = color(255, 0, 0, 128),
}

---@param rows string[] one character per pixel
---@return string rgba bytes row-major
local function pixelsFromRows(rows)
  local bytes = {}
  for _, row in ipairs(rows) do
    for index = 1, #row do
      local c = COLORS[row:sub(index, index)]
      assert(c ~= nil, "fixture row names a known color: " .. row)
      bytes[#bytes + 1] = string.char(c.r, c.g, c.b, c.a)
    end
  end
  return table.concat(bytes)
end

---@param rows string[]
---@param durationTicks integer
---@return table cpu frame record
local function cpuFrame(rows, durationTicks)
  return { width = #rows[1], height = #rows, pixels = pixelsFromRows(rows), durationTicks = durationTicks }
end

---@param fill table color filling every pixel
---@param width integer
---@param height integer
---@param durationTicks integer
---@return table cpu frame record of one flat color
local function flatFrame(fill, width, height, durationTicks)
  return {
    width = width,
    height = height,
    pixels = string.rep(string.char(fill.r, fill.g, fill.b, fill.a), width * height),
    durationTicks = durationTicks,
  }
end

-- The two-frame effective icon: a dark outline against transparency, a
-- dark body, two near-tied-luminance colors (red and green within 0.001
-- luminance), a light area, one semi-transparent pixel, and transparent
-- pixels carrying nonzero RGB. Frame two swaps the tied colors so a
-- per-frame palette would visibly flicker.
---@return table icon source with both frames
local function syntheticIcon()
  return {
    frames = {
      cpuFrame({
        "........",
        "OOOOOOOO",
        "ODDABLLO",
        "OSDABLLO",
      }, 3),
      cpuFrame({
        "........",
        "OOOOOOOO",
        "ODDBALLO",
        "ODDABLLO",
      }, 5),
    },
  }
end

---@param appearance table effective appearance record
---@param courseId integer?
---@return table demand one companion visual demand
local function demandFor(appearance, courseId)
  return { courseId = courseId or 0, appearance = appearance }
end

---@param owner table companion visual owner
---@param demand table
---@return table ready outcome
local function prepareReady(owner, demand)
  local outcome = owner:prepare(demand, { remaining = 64 })
  Assert.equal(outcome.kind, "ready", "the synthetic demand prepares: " .. tostring(outcome.error))
  Assert.notNil(outcome.visual, "a ready outcome carries the prepared visual")
  return outcome
end

---@param owner table companion visual owner
---@param outcome table prepared outcome
---@return table committed visual record
local function commitReady(owner, outcome)
  local committed = owner:commit(outcome)
  Assert.isTrue(committed ~= false and committed ~= nil, "committing a ready outcome publishes the visual")
  local visual = owner:visual()
  Assert.notNil(visual, "the committed visual is readable after publication")
  return visual
end

---@param pixels string rgba bytes
---@param index integer zero-based pixel index
---@return integer r, integer g, integer b, integer a
local function pixelAt(pixels, index)
  local offset = index * 4 + 1
  return string.byte(pixels, offset, offset + 3)
end

---@param pixels string rgba bytes
---@param width integer
---@param x integer zero-based column
---@param y integer zero-based row
---@return integer r, integer g, integer b, integer a
local function at(pixels, width, x, y)
  return pixelAt(pixels, y * width + x)
end

---@param visual table committed visual record
---@return table first converted frame record
local function firstFrame(visual)
  local frame = visual.frames and visual.frames[1]
  Assert.notNil(frame, "the prepared visual carries its frames")
  return frame
end

function T.converted_icon_is_monochrome_deterministic_and_alpha_preserving()
  local pool = newPool()
  local owner = newOwner(pool, stubGraphics())
  local icon = syntheticIcon()
  local appearance = {
    identity = "TESTMON/f0",
    fingerprint = "synthetic-v1",
    originalAppearance = false,
    icon = icon,
  }
  local outcome = prepareReady(owner, demandFor(appearance))
  local visual = commitReady(owner, outcome)
  Assert.equal(visual.sourceKind, "converted", "a replaced appearance converts its effective icon")
  Assert.equal(#visual.frames, 2, "both icon frames survive conversion")
  for index, frame in ipairs(icon.frames) do
    Assert.equal(visual.frames[index].width, frame.width, "conversion preserves frame width")
    Assert.equal(visual.frames[index].height, frame.height, "conversion preserves frame height")
    Assert.equal(visual.frames[index].durationTicks, frame.durationTicks, "conversion preserves frame timing")
  end
  Assert.equal(visual.clip.totalTicks, 8, "the clip spans the preserved frame durations")

  local shades = {}
  local distinct = 0
  for frameIndex, frame in ipairs(icon.frames) do
    local produced = visual.frames[frameIndex].pixels
    Assert.notNil(produced, "converted frames expose their CPU pixels")
    Assert.equal(#produced, #frame.pixels, "conversion neither drops nor invents pixels")
    for pixelIndex = 0, frame.width * frame.height - 1 do
      local _, _, _, sa = pixelAt(frame.pixels, pixelIndex)
      local r, g, b, a = pixelAt(produced, pixelIndex)
      Assert.equal(a, sa, "alpha is preserved exactly at every pixel")
      if a == 255 then
        Assert.isTrue(r == g and g == b, "opaque converted pixels are monochrome shades")
        local key = r
        if shades[key] == nil then
          shades[key] = true
          distinct = distinct + 1
        end
      end
    end
  end
  Assert.isTrue(distinct <= 4, "conversion uses at most four monochrome shades, got " .. distinct)
  Assert.isFalse(shades[0] == nil and distinct == 0, "opaque pixels keep an opaque shade")

  -- A semi-transparent pixel keeps its exact source color; only opaque
  -- pixels enter shade statistics.
  local semi = firstFrame(visual).pixels
  local sr, sg, sb, sa = at(semi, 8, 1, 3)
  Assert.deepEqual({ sr, sg, sb, sa }, { 255, 0, 0, 128 }, "a partial-alpha pixel is kept unchanged")

  -- Shade order follows source luminance order: the transparent-edged
  -- outline takes the darkest shade in use, the dark body stays below
  -- the tied pair, and the light area takes the brightest shade.
  local function shade(frameIndex, x, y)
    local r = at(visual.frames[frameIndex].pixels, 8, x, y)
    return r
  end
  local outline = shade(1, 0, 1)
  local dark = shade(1, 1, 2)
  local tied = shade(1, 3, 2)
  local light = shade(1, 5, 2)
  local darkest, brightest = math.huge, -1
  for value in pairs(shades) do
    darkest = math.min(darkest, value)
    brightest = math.max(brightest, value)
  end
  Assert.equal(outline, darkest, "the dark outline color lands in the darkest shade")
  Assert.isTrue(dark < tied, "the dark body shade stays below the tied-luminance pair")
  Assert.isTrue(tied < light, "the tied pair stays below the light area shade")
  Assert.equal(light, brightest, "the light area takes the brightest shade")

  -- One palette serves every frame: the same source color converts to
  -- the same shade wherever it appears, so animation cannot flicker.
  Assert.equal(shade(1, 3, 2), shade(2, 4, 2), "the red tied color keeps one shade across frames")
  Assert.equal(shade(1, 4, 2), shade(2, 3, 2), "the green tied color keeps one shade across frames")
  Assert.equal(shade(1, 1, 2), shade(2, 1, 2), "the dark body keeps one shade across frames")

  -- Conversion is a pure function of the source: a second owner over
  -- the same demand produces byte-identical frames.
  local secondOwner = newOwner(newPool(), stubGraphics())
  local second = commitReady(secondOwner, prepareReady(secondOwner, demandFor(appearance)))
  Assert.equal(second.frames[1].pixels, visual.frames[1].pixels, "frame one converts deterministically")
  Assert.equal(second.frames[2].pixels, visual.frames[2].pixels, "frame two converts deterministically")
  secondOwner:close()
  owner:close()
end

function T.changed_appearance_content_reconverts_and_the_source_is_not_mutated()
  local owner = newOwner(newPool(), stubGraphics())
  local icon = syntheticIcon()
  local firstPixels = { icon.frames[1].pixels, icon.frames[2].pixels }
  local appearance = {
    identity = "TESTMON/f0",
    fingerprint = "synthetic-v1",
    originalAppearance = false,
    icon = icon,
  }
  local first = commitReady(owner, prepareReady(owner, demandFor(appearance)))
  Assert.equal(icon.frames[1].pixels, firstPixels[1], "conversion does not mutate the source frame one")
  Assert.equal(icon.frames[2].pixels, firstPixels[2], "conversion does not mutate the source frame two")

  -- The same identity with changed resolved content (dark and light
  -- areas traded places) must not reuse the cached conversion.
  local changed = syntheticIcon()
  changed.frames[1] = cpuFrame({
    "........",
    "OOOOOOOO",
    "OLLBADDO",
    "OLLBADDO",
  }, 3)
  changed.frames[2] = changed.frames[1]
  local nextAppearance = {
    identity = "TESTMON/f0",
    fingerprint = "synthetic-v2",
    originalAppearance = false,
    icon = changed,
  }
  local second = commitReady(owner, prepareReady(owner, demandFor(nextAppearance)))
  Assert.isFalse(
    second.frames[1].pixels == first.frames[1].pixels,
    "changed appearance content converts instead of serving the stale cache"
  )
  local _, _, _, lightNowAlpha = at(second.frames[1].pixels, 8, 1, 2)
  Assert.equal(lightNowAlpha, 255, "the traded area stays opaque after reconversion")
  Assert.isTrue(
    at(second.frames[1].pixels, 8, 1, 2) > at(second.frames[1].pixels, 8, 3, 2),
    "the traded light area now converts brighter than the tied pair"
  )
  owner:close()
end

function T.valid_authored_override_wins_over_retail_and_icon()
  local owner = newOwner(newPool(), stubGraphics())
  local override = { frames = { flatFrame(color(255, 255, 255, 255), 4, 2, 7) } }
  local retail = { frames = { flatFrame(color(30, 30, 30, 255), 8, 4, 3) } }
  local appearance = {
    identity = "TESTMON/f0",
    fingerprint = "synthetic-v1",
    originalAppearance = true,
    override = override,
    retail = retail,
    icon = syntheticIcon(),
  }
  local visual = commitReady(owner, prepareReady(owner, demandFor(appearance)))
  Assert.equal(visual.sourceKind, "override", "a valid authored override takes precedence")
  Assert.equal(firstFrame(visual).pixels, override.frames[1].pixels, "the override frames publish unchanged")
  Assert.equal(firstFrame(visual).width, 4, "the override keeps its own width")
  Assert.equal(firstFrame(visual).durationTicks, 7, "the override keeps its own timing")
  owner:close()
end

function T.malformed_override_falls_back_with_a_diagnostic()
  local owner = newOwner(newPool(), stubGraphics())
  local malformed = { frames = { { width = 2, height = 2, pixels = "x", durationTicks = 1 } } }
  local retail = { frames = { flatFrame(color(30, 30, 30, 255), 8, 4, 3) } }
  local appearance = {
    identity = "TESTMON/f0",
    fingerprint = "synthetic-v1",
    originalAppearance = true,
    override = malformed,
    retail = retail,
    icon = syntheticIcon(),
  }
  local outcome = prepareReady(owner, demandFor(appearance))
  Assert.isTrue(
    type(outcome.diagnostics) == "table" and #outcome.diagnostics >= 1,
    "a malformed override is diagnosed instead of silently dropped"
  )
  Assert.isTrue(
    tostring(outcome.diagnostics[1]):find("override", 1, true) ~= nil,
    "the diagnostic names the override cause: " .. tostring(outcome.diagnostics[1])
  )
  local visual = commitReady(owner, outcome)
  Assert.equal(visual.sourceKind, "retail", "the compatible retail visual serves after the bad override")
  Assert.equal(firstFrame(visual).pixels, retail.frames[1].pixels, "the retail frames publish unchanged")
  owner:close()
end

function T.compatible_retail_wins_and_incompatible_retail_is_never_substituted()
  local owner = newOwner(newPool(), stubGraphics())
  local retail = { frames = { flatFrame(color(30, 30, 30, 255), 8, 4, 3) } }

  local original = {
    identity = "TESTMON/f0",
    fingerprint = "synthetic-v1",
    originalAppearance = true,
    retail = retail,
    icon = syntheticIcon(),
  }
  local retailVisual = commitReady(owner, prepareReady(owner, demandFor(original)))
  Assert.equal(retailVisual.sourceKind, "retail", "the original appearance uses its retail walker visual")
  Assert.equal(firstFrame(retailVisual).pixels, retail.frames[1].pixels, "retail frames publish unchanged")

  local replaced = {
    identity = "TESTMON/f0",
    fingerprint = "synthetic-v2",
    originalAppearance = false,
    retail = retail,
    icon = syntheticIcon(),
  }
  local converted = commitReady(owner, prepareReady(owner, demandFor(replaced)))
  Assert.equal(converted.sourceKind, "converted", "a replaced appearance converts instead of borrowing retail art")
  Assert.isFalse(
    converted.frames[1].pixels == retail.frames[1].pixels,
    "the incompatible retail visual never substitutes for the effective icon"
  )
  owner:close()
end

function T.single_color_and_fully_transparent_icons_convert_deterministically()
  local owner = newOwner(newPool(), stubGraphics())
  local single = {
    identity = "TESTMON/f0",
    fingerprint = "synthetic-single",
    originalAppearance = false,
    icon = {
      frames = {
        flatFrame(color(120, 30, 200, 255), 3, 2, 4),
        flatFrame(color(120, 30, 200, 255), 3, 2, 4),
      },
    },
  }
  local visual = commitReady(owner, prepareReady(owner, demandFor(single)))
  Assert.equal(visual.sourceKind, "converted", "a single-color icon is a valid conversion")
  local shade = pixelAt(visual.frames[1].pixels, 0)
  for index = 0, 5 do
    Assert.equal(pixelAt(visual.frames[1].pixels, index), shade, "one source color invents no second shade")
    Assert.equal(pixelAt(visual.frames[2].pixels, index), shade, "both frames share the single shade")
  end

  local transparent = {
    identity = "TESTMON/f0",
    fingerprint = "synthetic-transparent",
    originalAppearance = false,
    icon = { frames = { flatFrame(color(9, 9, 9, 0), 3, 2, 4) } },
  }
  local outcome = prepareReady(owner, demandFor(transparent))
  local empty = commitReady(owner, outcome)
  Assert.equal(empty.sourceKind, "converted", "a fully transparent frame converts without inventing pixels")
  for index = 0, 5 do
    local _, _, _, alpha = pixelAt(empty.frames[1].pixels, index)
    Assert.equal(alpha, 0, "transparent pixels stay transparent")
  end
  owner:close()
end

function T.missing_appearance_everywhere_is_an_explicit_unavailable_visual()
  local owner = newOwner(newPool(), stubGraphics())
  local appearance = {
    identity = "TESTMON/f0",
    fingerprint = "synthetic-missing",
    originalAppearance = true,
  }
  local outcome = prepareReady(owner, demandFor(appearance))
  Assert.isTrue(
    type(outcome.diagnostics) == "table" and #outcome.diagnostics >= 1,
    "a missing appearance is diagnosed"
  )
  local visual = commitReady(owner, outcome)
  Assert.equal(visual.sourceKind, "unavailable", "no usable art publishes the explicit unavailable visual")
  Assert.isTrue(#visual.frames >= 1, "the unavailable visual still has a drawable frame")
  Assert.isTrue(visual.frames[1].width >= 1, "the unavailable frame has real geometry")
  owner:close()
end

function T.compatible_retail_realizes_no_converted_icon_work()
  local graphics = stubGraphics()
  local owner = newOwner(newPool(), graphics)
  local retail = { frames = { flatFrame(color(30, 30, 30, 255), 8, 4, 3) } }
  local appearance = {
    identity = "TESTMON/f0",
    fingerprint = "synthetic-lazy",
    originalAppearance = true,
    retail = retail,
    icon = syntheticIcon(),
  }
  local visual = commitReady(owner, prepareReady(owner, demandFor(appearance)))
  Assert.equal(visual.sourceKind, "retail", "the compatible retail sprite serves")
  Assert.equal(#graphics.images, 1, "only the retail frame is realized; the unused conversion never uploads")
  owner:close()
end

function T.partially_realized_candidate_releases_its_images_on_rejection()
  local graphics = stubGraphics()
  local innerNewImage = graphics.newImage
  local calls = 0
  graphics.newImage = function(data)
    calls = calls + 1
    if calls == 2 then
      return nil
    end
    return innerNewImage(data)
  end
  local owner = newOwner(newPool(), graphics)
  local appearance = {
    identity = "TESTMON/f0",
    fingerprint = "synthetic-partial",
    originalAppearance = false,
    icon = syntheticIcon(),
  }
  local outcome = owner:prepare(demandFor(appearance), { remaining = 64 })
  Assert.equal(outcome.kind, "ready", "the rejected conversion folds into the unavailable visual")
  Assert.equal(outcome.visual.sourceKind, "unavailable", "no usable appearance publishes unavailable")
  Assert.equal(#graphics.images, 2, "one frame realized before the failure, plus the unavailable frame")
  local partial = graphics.images[1]
  Assert.equal(partial.releaseCount, 1, "the partially realized image releases exactly once at rejection")
  owner:close()
  Assert.equal(partial.releaseCount, 1, "close never re-releases the rejected image")
end

function T.repeat_prepare_of_the_same_appearance_reuses_the_cached_conversion()
  local graphics = stubGraphics()
  local owner = newOwner(newPool(), graphics)
  local appearance = {
    identity = "TESTMON/f0",
    fingerprint = "synthetic-v1",
    originalAppearance = false,
    icon = syntheticIcon(),
  }
  local first = commitReady(owner, prepareReady(owner, demandFor(appearance)))
  local imageCount = #graphics.images
  local second = commitReady(owner, prepareReady(owner, demandFor(appearance)))
  Assert.equal(second.frames[1].pixels, first.frames[1].pixels, "the cached conversion is stable")
  Assert.equal(#graphics.images, imageCount, "repeating the same appearance realizes no new texture")
  owner:close()
end

return { tests = T }
