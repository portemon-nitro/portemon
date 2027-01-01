-- Grouped plane compositing: the category and list planes each composite
-- as one unit through the single owned scratch surface, so mutating a
-- projected coefficient changes the committed draws, a missing required
-- handle fails loudly, the surface allocates once and releases once, and
-- a plane failure restores the caller graphics state. Synthetic manifest
-- and recording doubles; no ROM data, no love, no GPU.

local Assert = require("tests.support.Assert")
local FakeGraphics = require("tests.support.FakeGraphics")
local EasyChatRenderer = require("libs.hgss.src.ui.EasyChatRenderer")

local T = {
  metadata = {
    tags = { "easychat" },
  },
  tests = {},
}

local BLINK_ROLES = {
  "wordSlotCursorActive",
  "mainButtonCursorActive",
  "categoryCursorActive",
  "initialCursorActive",
  "listWordCursorActive",
  "sentenceCursorActive",
  "backCursor",
}

local STATIC_ROLES = {
  "wordSlotCursorInactive",
  "sliderThumb",
  "templateArrowLeft",
  "templateArrowRight",
  "sliderBar",
  "listArrowUp",
  "listArrowDown",
}

---@param records table draw record sink
---@param key string tally slot for this owner
---@return table recording text double
local function recordingText(records, key)
  return {
    drawLineWithPalette = function(_, tokens, x, y, _)
      if type(tokens) == "table" and #tokens > 0 then
        records[#records + 1] = { key = key, tokens = tokens, x = x, y = y }
      end
    end,
    lineWidth = function()
      return 11
    end,
  }
end

---@return table v2 manifest double with the roles the planes draw
local function manifestDouble()
  local layers = {}
  for _, role in ipairs({
    "controlsBackdrop",
    "categoryPlane",
    "controlsSentence",
    "informationPage",
    "informationSentence",
  }) do
    layers[role] = { image = "assets/generated/easy-chat/test-" .. role .. ".g4im", width = 256, height = 192 }
  end
  local patches = {}
  for _, role in ipairs({
    "mainButtons",
    "listButton",
    "groupSelected",
    "groupNormal",
    "abcSelected",
    "abcNormal",
  }) do
    patches[role] =
      { image = "assets/generated/easy-chat/test-" .. role .. ".g4im", width = 8, height = 8, x = 0, y = 0 }
  end
  local sequences = {}
  local function frameFor(role)
    return {
      image = "assets/generated/easy-chat/test-" .. role .. ".g4im",
      width = 8,
      height = 8,
      offsetX = 0,
      offsetY = 0,
      durationTicks = 4,
    }
  end
  for _, role in ipairs(BLINK_ROLES) do
    sequences[role] = { direction = "forward", playback = "loop", loopFrom = 1, frames = { frameFor(role) } }
  end
  for _, role in ipairs(STATIC_ROLES) do
    sequences[role] = { direction = "forward", playback = "once", loopFrom = 1, frames = { frameFor(role) } }
  end
  sequences.mainButtonCursorInactive = sequences.wordSlotCursorInactive
  sequences.sentenceCursorInactive = sequences.wordSlotCursorInactive
  local function rgb()
    return { r = 255, g = 255, b = 255 }
  end
  local function triple()
    return { foreground = rgb(), shadow = rgb(), background = { r = 0, g = 0, b = 0, a = 1 } }
  end
  local colors = {
    controlsBackdrop = rgb(),
    informationBackdrop = rgb(),
    sentenceFill = rgb(),
    slotFill = rgb(),
    literal = triple(),
    word = triple(),
    instruction = triple(),
    buttons = triple(),
    categoryEnabled = triple(),
    categoryDisabled = triple(),
    listWord = triple(),
    tab = triple(),
  }
  local variants = {}
  for _ = 1, 6 do
    variants[#variants + 1] = { layers = layers, patches = patches, colors = colors }
  end
  return { schema = "hgss-easy-chat-ui-v4", variants = variants, sequences = sequences }
end

---@param manifest table staged manifest double
---@param graphics table FakeGraphics namespace owning the scratch surface
---@return table<string, table> handle per referenced image path
local function handlesFor(manifest, graphics)
  local images = {}
  local function collect(node)
    if type(node) ~= "table" then
      return
    end
    if type(node.image) == "string" then
      if images[node.image] == nil then
        images[node.image] = { image = graphics.newImage() }
      end
      return
    end
    for key, value in pairs(node) do
      if key ~= "image" then
        collect(value)
      end
    end
  end
  collect(manifest)
  return images
end

---@return table native placement covering one display
local function placement()
  local rect = { x = 0, y = 0, width = 256, height = 192 }
  return { frame = rect, origin = { x = 0, y = 0 }, clipRect = rect, scale = 1 }
end

---@param sentence table<string, unknown> sentence facts
---@param category table<string, unknown> category facts
---@param list table<string, unknown> list facts
---@param chrome table<string, unknown> chrome facts
---@return table panels projection
local function panels(sentence, category, list, chrome)
  return { sentence = sentence, category = category, list = list, chrome = chrome }
end

---@return table hidden-plane facts
local function hiddenCategory()
  return {
    visible = false,
    offsetX = -4,
    offsetY = 16,
    brightness = 0,
    alpha = 16,
    cursorVisible = false,
    tab = "groups",
    selection = 0,
  }
end

---@return table hidden-plane facts
local function hiddenList()
  return {
    visible = false,
    alpha = 16,
    topRow = 0,
    scrollOffsetY = 0,
    firstRow = 0,
    lastRow = 0,
    cursorVisible = false,
    arrowsVisible = { up = false, down = false },
    row = 0,
    col = 0,
    onCancel = false,
    tab = "groups",
    selection = 0,
  }
end

---@param overrides table<string, unknown>? per-field overrides
---@return table category facts settled on the groups tab
local function groupsCategory(overrides)
  local facts = {
    visible = true,
    offsetX = -4,
    offsetY = 16,
    brightness = 0,
    alpha = 16,
    cursorVisible = false,
    tab = "groups",
    selection = 0,
  }
  if type(overrides) == "table" then
    for name, value in pairs(overrides) do
      facts[name] = value
    end
  end
  return facts
end

---@param overrides table<string, unknown>? per-field overrides
---@return table list facts settled on the first page
local function firstPageList(overrides)
  local facts = {
    visible = true,
    alpha = 16,
    topRow = 0,
    scrollOffsetY = 0,
    firstRow = 0,
    lastRow = 4,
    cursorVisible = false,
    arrowsVisible = { up = false, down = true },
    row = 0,
    col = 0,
    onCancel = false,
    tab = "groups",
    selection = 0,
  }
  if type(overrides) == "table" then
    for name, value in pairs(overrides) do
      facts[name] = value
    end
  end
  return facts
end

---@param overrides table<string, unknown>? per-field overrides
---@return table sentence facts settled in composition
local function homeSentence(overrides)
  local facts = {
    mainOffsetY = 0,
    subOffsetY = -192,
    windowMask = "none",
    words = {},
    cursorVisible = false,
    cursorActive = true,
    sliderVisible = false,
  }
  if type(overrides) == "table" then
    for name, value in pairs(overrides) do
      facts[name] = value
    end
  end
  return facts
end

---@return table composition chrome facts
local function compositionChrome()
  return { tab = "groups", mainButtons = true, listButton = false, messageWindow = "full" }
end

---@return table menu double with twelve labeled groups
local function menuDouble()
  local groups = {}
  for index = 1, 12 do
    groups[index] = { labelTokens = { { kind = "glyph", code = index } }, wordIds = { 7 } }
  end
  return { groups = groups, initials = {}, grid = {} }
end

---@param records table text record sink
---@param catalog table catalog double
---@param viewPanels table panels projection
---@return table status with the composition chrome
local function statusFor(records, catalog, viewPanels)
  return {
    view = {
      mode = 0,
      menuFocus = "edit",
      time = 0,
      spriteTicks = {
        wordSlotCursorActive = 0,
        mainButtonCursorActive = 0,
        categoryCursorActive = 0,
        initialCursorActive = 0,
        listWordCursorActive = 0,
        sentenceCursorActive = 0,
        backCursor = 0,
      },
      sentenceLayout = {
        window = { x = 24, y = 8, width = 216, height = 32 },
        runs = {},
        slots = {},
      },
      slot = 1,
      words = {},
      panels = viewPanels,
    },
    catalog = setmetatable({ interface = {
        tabs = {},
        buttons = { { { kind = "glyph", code = 1 } }, { { kind = "glyph", code = 2 } } },
        ordinary = { { kind = "glyph", code = 3 } },
      } }, { __index = catalog }),
    menu = menuDouble(),
    assets = {},
    brightness = 0,
  }
end

---@param manifest table staged manifest double
---@param graphics table FakeGraphics namespace owning the scratch surface
---@param records table text record sink
---@return table renderer drawing through the recording text owners
local function rendererFor(manifest, graphics, records)
  return EasyChatRenderer.new({
    manifest = manifest,
    images = handlesFor(manifest, graphics),
    graphics = graphics,
    text0 = recordingText(records, "text0"),
    text1 = recordingText(records, "text1"),
    text4 = recordingText(records, "text4"),
    window = {
      drawWindow = function() end,
    },
    prompt = { draw = function() end },
  })
end

---@param draws table FakeGraphics draw records
---@return table composite draws targeting the scratch surface
local function compositeDraws(draws)
  local matching = {}
  for _, draw in ipairs(draws) do
    local image = draw.image
    if type(image) == "table" and image.width == 256 and image.height == 192 then
      matching[#matching + 1] = draw
    end
  end
  return matching
end

---@param renderer table
---@param graphics table draw namespace
---@param status table
local function drawPair(renderer, graphics, status)
  renderer:drawPair(graphics, status, { panes = {
    { id = "information", placement = placement() },
    { id = "controls", placement = placement() },
  } })
end

function T.tests.category_alpha_projects_to_the_composited_plane()
  local manifest = manifestDouble()
  for _, alpha in ipairs({ 16, 8 }) do
    local graphics = FakeGraphics.new()
    local records = {}
    local renderer = rendererFor(manifest, graphics, records)
    local status = statusFor(
      records,
      {},
      panels(homeSentence(), groupsCategory({ alpha = alpha }), hiddenList(), compositionChrome())
    )
    -- The composition chrome draws the full instruction through the
    -- sentence owner; the category plane carries no words here.
    status.catalog.interface.ordinary = { { kind = "glyph", code = 3 } }
    drawPair(renderer, graphics, status)
    local composited = compositeDraws(graphics.draws)
    Assert.equal(#composited, 1, "the visible category plane composites exactly once")
    Assert.equal(composited[1].color[4], alpha / 16, "the plane alpha reaches the composite draw")
    renderer:dispose()
  end
end

function T.tests.category_brightness_dims_the_composited_plane()
  local manifest = manifestDouble()
  local graphics = FakeGraphics.new()
  local records = {}
  local renderer = rendererFor(manifest, graphics, records)
  local status = statusFor(
    records,
    {},
    panels(homeSentence(), groupsCategory({ brightness = -8 }), hiddenList(), compositionChrome())
  )
  drawPair(renderer, graphics, status)
  local composited = compositeDraws(graphics.draws)
  Assert.equal(#composited, 1, "the visible category plane composites exactly once")
  Assert.equal(composited[1].color[1], 0.5, "the signed brightness dims the composite red channel")
  Assert.equal(composited[1].color[2], 0.5, "the signed brightness dims the composite green channel")
  Assert.equal(composited[1].color[3], 0.5, "the signed brightness dims the composite blue channel")
  Assert.equal(composited[1].color[4], 1, "the brightness leaves the composite alpha alone")
  renderer:dispose()
end

function T.tests.category_offset_moves_the_sampled_plane()
  local manifest = manifestDouble()
  local seen = {}
  for _, offsetX in ipairs({ -4, 100 }) do
    local graphics = FakeGraphics.new()
    local records = {}
    local renderer = rendererFor(manifest, graphics, records)
    local status = statusFor(
      records,
      {},
      panels(homeSentence(), groupsCategory({ offsetX = offsetX }), hiddenList(), compositionChrome())
    )
    drawPair(renderer, graphics, status)
    local xs = {}
    for _, record in ipairs(records) do
      if record.key == "text0" then
        xs[#xs + 1] = record.x
      end
    end
    Assert.isTrue(#xs > 0, "the category plane draws its labels")
    seen[#seen + 1] = xs
    renderer:dispose()
  end
  Assert.equal(#seen[1], #seen[2], "the offset moves labels without adding any")
  Assert.isTrue(#seen[1] % 2 == 0, "every label draws its main and wrapped copies")
  local half = math.floor(#seen[1] / 2)
  for index = 1, half do
    -- Screen translation is the negated bg scroll, so main labels slide
    -- the opposite way from the raw offset delta (-4 to 100 steps -104).
    Assert.equal(seen[2][index] - seen[1][index], -104, "every main label rides the sampling offset")
  end
  for index = half + 1, #seen[1] do
    -- The 512-wrapped copies sample the opposite edge (508..511 for the
    -- -4 origin), so they step the complementary +920 while still
    -- covering the wrapped screen columns.
    Assert.equal(seen[2][index] - seen[1][index], 920, "every wrapped label covers the wrapped edge")
  end
end

function T.tests.list_alpha_and_scroll_offset_project_to_the_list_plane()
  local manifest = manifestDouble()
  local alphas = {}
  local heights = {}
  for _, facts in ipairs({
    firstPageList({ alpha = 16, scrollOffsetY = 0 }),
    firstPageList({ alpha = 4, scrollOffsetY = 12 }),
  }) do
    local graphics = FakeGraphics.new()
    local records = {}
    local renderer = rendererFor(manifest, graphics, records)
    local catalog = {
      wordTokens = function()
        return { { kind = "glyph", code = 1 } }
      end,
    }
    local status = statusFor(records, catalog, panels(homeSentence(), hiddenCategory(), facts, compositionChrome()))
    drawPair(renderer, graphics, status)
    local composited = compositeDraws(graphics.draws)
    Assert.equal(#composited, 1, "the visible list plane composites exactly once")
    alphas[#alphas + 1] = composited[1].color[4]
    local ys = {}
    for _, record in ipairs(records) do
      if record.key == "text0" then
        ys[#ys + 1] = record.y
      end
    end
    Assert.isTrue(#ys > 0, "the list plane draws its rows")
    heights[#heights + 1] = ys
    renderer:dispose()
  end
  Assert.equal(alphas[1], 1, "the settled list composites opaque")
  Assert.equal(alphas[2], 0.25, "the faded list composites its projected alpha")
  Assert.equal(#heights[1], #heights[2], "the scroll keeps every visible row")
  for index, y in ipairs(heights[1]) do
    Assert.equal(heights[2][index] - y, 12, "every row rides the scroll offset")
  end
end

function T.tests.sentence_window_mask_clips_the_top_strip()
  local manifest = manifestDouble()
  local intersections = {}
  for _, mask in ipairs({ "none", "browse" }) do
    local graphics = FakeGraphics.new()
    local records = {}
    local renderer = rendererFor(manifest, graphics, records)
    local status = statusFor(
      records,
      {},
      panels(homeSentence({ mainOffsetY = 24, windowMask = mask }), hiddenCategory(), hiddenList(), compositionChrome())
    )
    drawPair(renderer, graphics, status)
    local clipped = false
    for _, entry in ipairs(graphics.scissorIntersections) do
      local requested = entry.requested
      if requested[1] == 0 and requested[2] == 48 and requested[3] == 256 and requested[4] == 144 then
        clipped = true
      end
    end
    intersections[#intersections + 1] = clipped
    renderer:dispose()
  end
  Assert.isFalse(intersections[1], "the home mask draws the strip unclipped")
  Assert.isTrue(intersections[2], "the browse mask clips the strip below the top strip")
  -- Settled browse excludes BG0 from the top band (the settled hardware
  -- mask 0x1A keeps BG1/BG3/OBJ only): only the unscrolled lower band
  -- draws. Any in-flight transfer ("closing", covering both the opening
  -- and closing scrolls) samples the top band scrolled and the lower
  -- band at Y=0.
  do
    local graphics = FakeGraphics.new()
    local records = {}
    local renderer = rendererFor(manifest, graphics, records)
    local status = statusFor(
      records,
      {},
      panels(homeSentence({ mainOffsetY = 24, windowMask = "browse" }), hiddenCategory(), hiddenList(), compositionChrome())
    )
    drawPair(renderer, graphics, status)
    local top, bottom = false, false
    for _, entry in ipairs(graphics.scissorIntersections) do
      local requested = entry.requested
      if requested[1] == 0 and requested[2] == 0 and requested[3] == 256 and requested[4] == 48 then
        top = true
      end
      if requested[1] == 0 and requested[2] == 48 and requested[3] == 256 and requested[4] == 144 then
        bottom = true
      end
    end
    Assert.isFalse(top, "settled browse draws no sentence pixels in the excluded top band")
    Assert.isTrue(bottom, "settled browse draws the unscrolled lower band")
    renderer:dispose()
  end
  do
    local graphics = FakeGraphics.new()
    local records = {}
    local renderer = rendererFor(manifest, graphics, records)
    local status = statusFor(
      records,
      {},
      panels(homeSentence({ mainOffsetY = 24, windowMask = "closing" }), hiddenCategory(), hiddenList(), compositionChrome())
    )
    drawPair(renderer, graphics, status)
    local top, bottom = false, false
    for _, entry in ipairs(graphics.scissorIntersections) do
      local requested = entry.requested
      if requested[1] == 0 and requested[2] == 0 and requested[3] == 256 and requested[4] == 48 then
        top = true
      end
      if requested[1] == 0 and requested[2] == 48 and requested[3] == 256 and requested[4] == 144 then
        bottom = true
      end
    end
    Assert.isTrue(top, "an in-flight transfer scrolls the top band")
    Assert.isTrue(bottom, "an in-flight transfer holds the lower band at Y=0")
    renderer:dispose()
  end
end

function T.tests.sentence_words_select_the_displayed_pair()
  local manifest = manifestDouble()
  local seen = {}
  for _, wordId in ipairs({ 7, 9 }) do
    local graphics = FakeGraphics.new()
    local records = {}
    local renderer = rendererFor(manifest, graphics, records)
    local requested = {}
    local catalog = {
      wordTokens = function(_, id)
        requested[#requested + 1] = id
        return { { kind = "glyph", code = id } }
      end,
    }
    local status = statusFor(
      records,
      catalog,
      panels(
        homeSentence({ words = { wordId }, cursorVisible = true }),
        hiddenCategory(),
        hiddenList(),
        compositionChrome()
      )
    )
    status.view.sentenceLayout.slots = {
      { rect = { x = 32, y = 8, width = 64, height = 16 }, cursor = { x = 32, y = 8 } },
    }
    status.view.menuFocus = "edit"
    drawPair(renderer, graphics, status)
    Assert.equal(#requested, 2, "both panes draw the displayed pair")
    seen[#seen + 1] = requested
    renderer:dispose()
  end
  for _, id in ipairs(seen[1]) do
    Assert.equal(id, 7, "the first run displays the first word pair")
  end
  for _, id in ipairs(seen[2]) do
    Assert.equal(id, 9, "the second run displays the second word pair")
  end
end

function T.tests.missing_plane_handle_fails_its_named_role()
  local manifest = manifestDouble()
  local graphics = FakeGraphics.new()
  local records = {}
  local images = handlesFor(manifest, graphics)
  images["assets/generated/easy-chat/test-categoryPlane.g4im"] = nil
  local renderer = EasyChatRenderer.new({
    manifest = manifest,
    images = images,
    graphics = graphics,
    text0 = recordingText(records, "text0"),
    text1 = recordingText(records, "text1"),
    text4 = recordingText(records, "text4"),
    window = {
      drawWindow = function() end,
    },
    prompt = { draw = function() end },
  })
  local status = statusFor(records, {}, panels(homeSentence(), groupsCategory(), hiddenList(), compositionChrome()))
  local err = Assert.throws(function()
    drawPair(renderer, graphics, status)
  end, "a missing category plane handle fails")
  Assert.isTrue(
    tostring(err):find("categoryPlane", 1, true) ~= nil,
    "the failure names the missing categoryPlane role: " .. tostring(err)
  )
  renderer:dispose()
end

function T.tests.scratch_surface_allocates_once_and_releases_once()
  local manifest = manifestDouble()
  local graphics = FakeGraphics.new()
  local records = {}
  local renderer = rendererFor(manifest, graphics, records)
  Assert.equal(#graphics.canvases, 1, "construction allocates the single scratch surface")
  local status = statusFor(records, {}, panels(homeSentence(), groupsCategory(), hiddenList(), compositionChrome()))
  drawPair(renderer, graphics, status)
  drawPair(renderer, graphics, status)
  drawPair(renderer, graphics, status)
  Assert.equal(#graphics.canvases, 1, "steady draws allocate no surface")
  renderer:dispose()
  Assert.equal(graphics.canvases[1].releaseCount, 1, "dispose releases the surface exactly once")
  renderer:release()
  Assert.equal(graphics.canvases[1].releaseCount, 1, "repeated release never releases twice")
  local err = Assert.throws(function()
    drawPair(renderer, graphics, status)
  end, "drawing after release fails")
  Assert.isTrue(
    tostring(err):find("after release", 1, true) ~= nil,
    "the failure names the release violation: " .. tostring(err)
  )
end

function T.tests.renderer_construction_failure_allocates_nothing()
  local manifest = manifestDouble()
  local graphics = FakeGraphics.new({ failOnCanvasCall = 1 })
  local err = Assert.throws(function()
    EasyChatRenderer.new({
      manifest = manifest,
      images = {},
      graphics = graphics,
      text0 = recordingText({}, "text0"),
      text1 = recordingText({}, "text1"),
      text4 = recordingText({}, "text4"),
      window = {
        drawWindow = function() end,
      },
      prompt = { draw = function() end },
    })
  end, "a scratch allocation failure fails construction")
  Assert.isTrue(
    tostring(err):find("injected newCanvas failure", 1, true) ~= nil,
    "the original allocation cause propagates: " .. tostring(err)
  )
  Assert.equal(#graphics.canvases, 0, "the failed construction owns no surface")
end

function T.tests.plane_failure_restores_caller_graphics_state()
  local graphics = FakeGraphics.new({
    color = { 0.1, 0.2, 0.3, 0.4 },
    blendMode = "add",
    blendAlpha = "premultiplied",
    shader = { sentinel = true },
    scissor = { 1, 2, 3, 4 },
    failOnDrawCall = 1,
  })
  local manifest = manifestDouble()
  local renderer = rendererFor(manifest, graphics, {})
  local variant = manifest.variants[1]
  local backdrop = assert(variant.layers, "the test double carries its layer planes").controlsBackdrop
  local ok = pcall(function()
    renderer:_compositePlane(graphics, 16, 0, function()
      renderer:_drawImage(graphics, "controlsBackdrop", assert(backdrop).image, 0, 0)
    end)
  end)
  Assert.isFalse(ok, "the plane failure propagates")
  Assert.isNil(graphics.getCanvas(), "the caller canvas returns")
  local r, g, b, a = graphics.getColor()
  Assert.equal(r, 0.1, "the caller red returns")
  Assert.equal(g, 0.2, "the caller green returns")
  Assert.equal(b, 0.3, "the caller blue returns")
  Assert.equal(a, 0.4, "the caller alpha returns")
  local blend, blendAlpha = graphics.getBlendMode()
  Assert.equal(blend, "add", "the caller blend mode returns")
  Assert.equal(blendAlpha, "premultiplied", "the caller blend alpha returns")
  Assert.isTrue(graphics.getShader().sentinel == true, "the caller shader returns")
  local sx, sy, sw, sh = graphics.getScissor()
  Assert.equal(sx, 1, "the caller scissor x returns")
  Assert.equal(sy, 2, "the caller scissor y returns")
  Assert.equal(sw, 3, "the caller scissor width returns")
  Assert.equal(sh, 4, "the caller scissor height returns")
  Assert.equal(graphics.pushDepth(), 0, "the composite scope pops on failure")
  renderer:dispose()
end

-- The incomplete notice selects exactly one instruction stream: the
-- notice tokens draw once through the message window and the ordinary
-- instruction never paints over them, while the persistent button rows
-- stay drawn below.
function T.tests.notice_draws_its_message_exactly_once()
  local manifest = manifestDouble()
  local graphics = FakeGraphics.new()
  local records = {}
  local renderer = rendererFor(manifest, graphics, records)
  local ordinary = { { kind = "glyph", code = 3 } }
  local incomplete = { { kind = "glyph", code = 9 } }
  local status = statusFor(
    records,
    {},
    panels(homeSentence(), hiddenCategory(), hiddenList(), compositionChrome())
  )
  status.catalog.interface.ordinary = ordinary
  status.catalog.interface.prompts = { incomplete = incomplete }
  status.view.prompt = { kind = "incomplete", selected = "yes" }
  drawPair(renderer, graphics, status)
  local ordinaryDraws, noticeDraws, buttonDraws = 0, 0, 0
  for _, record in ipairs(records) do
    if record.key == "text1" then
      if record.tokens == ordinary then
        ordinaryDraws = ordinaryDraws + 1
      elseif record.tokens == incomplete then
        noticeDraws = noticeDraws + 1
      end
    elseif record.key == "text4" then
      buttonDraws = buttonDraws + 1
    end
  end
  Assert.equal(noticeDraws, 1, "the notice message draws exactly once")
  Assert.equal(ordinaryDraws, 0, "the ordinary instruction never overwrites the notice")
  Assert.isTrue(buttonDraws > 0, "the notice keeps the persistent button rows")
  renderer:dispose()
end

-- A live choice draws its own prompt tokens once and hides every button
-- row; the prompt renderer draws last over the preserved background.
function T.tests.choice_draws_its_prompt_once_and_hides_button_rows()
  local manifest = manifestDouble()
  local graphics = FakeGraphics.new()
  local records = {}
  local renderer = rendererFor(manifest, graphics, records)
  local prompted = 0
  renderer._prompt = {
    draw = function()
      prompted = prompted + 1
    end,
  }
  local ordinary = { { kind = "glyph", code = 3 } }
  local answer = { { kind = "glyph", code = 7 } }
  local status = statusFor(
    records,
    {},
    panels(
      homeSentence({ cursorVisible = true, sliderVisible = true }),
      hiddenCategory(),
      hiddenList(),
      compositionChrome()
    )
  )
  status.catalog.interface.ordinary = ordinary
  status.catalog.interface.prompts = { answer = answer }
  status.view.prompt = { kind = "answer", selected = "yes", status = { active = true } }
  status.view.template = { bank = 0, number = 1 }
  drawPair(renderer, graphics, status)
  local function drawsAt(x, y)
    local count = 0
    for _, draw in ipairs(graphics.draws) do
      if draw.x == x and draw.y == y then
        count = count + 1
      end
    end
    return count
  end
  Assert.isTrue(drawsAt(128, 24) >= 1, "the deactivated MAIN empty cursor stays visible under the prompt")
  Assert.isTrue(drawsAt(128, 216) >= 1, "the SUB empty cursor stays visible under the prompt")
  Assert.isTrue(drawsAt(8, 64) >= 1, "the left slider arrow stays visible under the prompt")
  Assert.isTrue(drawsAt(248, 64) >= 1, "the right slider arrow stays visible under the prompt")
  Assert.isTrue(drawsAt(128, 64) >= 1, "the slider bar stays visible under the prompt")
  Assert.isTrue(drawsAt(30, 64) >= 1, "the slider thumb stays visible under the prompt")
  local ordinaryDraws, answerDraws = 0, 0
  for _, record in ipairs(records) do
    if record.key == "text1" then
      if record.tokens == ordinary then
        ordinaryDraws = ordinaryDraws + 1
      elseif record.tokens == answer then
        answerDraws = answerDraws + 1
      end
    end
    Assert.isFalse(
      record.key == "text4",
      "a live choice hides every button row while the prompt owns the surface"
    )
  end
  Assert.equal(answerDraws, 1, "the choice message draws exactly once")
  Assert.equal(ordinaryDraws, 0, "the ordinary instruction never paints under a live choice")
  Assert.equal(prompted, 1, "the prompt renderer draws last over the preserved background")
  renderer:dispose()
end

-- Centered text starts on integer pixels like the source center
-- alignment (truncated division, clamped at the box edge): with an
-- odd text width no draw lands on a half pixel.
function T.tests.centered_text_starts_on_integer_pixels()
  local manifest = manifestDouble()
  local graphics = FakeGraphics.new()
  local records = {}
  local renderer = rendererFor(manifest, graphics, records)
  local status = statusFor(records, {}, panels(homeSentence(), hiddenCategory(), hiddenList(), compositionChrome()))
  status.catalog.interface.ordinary = { { kind = "glyph", code = 3 } }
  drawPair(renderer, graphics, status)
  Assert.isTrue(#records > 0, "the composition draws its centered labels")
  for _, record in ipairs(records) do
    Assert.equal(record.x % 1, 0, "every centered line starts on an integer x")
    Assert.equal(record.y % 1, 0, "every centered line starts on an integer y")
  end
  renderer:dispose()
end

-- Source DrawMainButtons/DrawListButton copy the patch art first, then fill
-- only the actual 56x16 / 48x16 text windows: transparent patch texels
-- outside the windows stay transparent instead of gaining an opaque patch
-- sized backdrop.
function T.tests.button_backgrounds_fill_only_their_text_windows()
  local manifest = manifestDouble()
  local graphics = FakeGraphics.new()
  local records = {}
  local renderer = rendererFor(manifest, graphics, records)
  local status = statusFor(records, {}, panels(homeSentence(), hiddenCategory(), hiddenList(), compositionChrome()))
  status.catalog.interface.ordinary = { { kind = "glyph", code = 3 } }
  drawPair(renderer, graphics, status)
  local function hasRect(x, y, w, h)
    for _, rect in ipairs(graphics.rectangles) do
      if rect.x == x and rect.y == y and rect.w == w and rect.h == h then
        return true
      end
    end
    return false
  end
  Assert.isTrue(hasRect(192, 112, 56, 16), "the confirm window fills its 56x16 text box")
  Assert.isTrue(hasRect(192, 136, 56, 16), "the cancel window fills its 56x16 text box")
  Assert.isFalse(hasRect(184, 104, 72, 56), "no opaque fill covers the full main patch bounds")
  renderer:dispose()
  local listGraphics = FakeGraphics.new()
  local listRecords = {}
  local listRenderer = rendererFor(manifest, listGraphics, listRecords)
  local listStatus = statusFor(
    listRecords,
    {},
    panels(homeSentence(), hiddenCategory(), hiddenList(), { tab = "groups", mainButtons = false, listButton = true, messageWindow = "narrow" })
  )
  listStatus.catalog.interface.buttons[3] = { { kind = "glyph", code = 3 } }
  listStatus.catalog.interface.ordinary = { { kind = "glyph", code = 3 } }
  drawPair(listRenderer, listGraphics, listStatus)
  local function hasListRect(x, y, w, h)
    for _, rect in ipairs(listGraphics.rectangles) do
      if rect.x == x and rect.y == y and rect.w == w and rect.h == h then
        return true
      end
    end
    return false
  end
  Assert.isTrue(hasListRect(200, 168, 48, 16), "the Back window fills its 48x16 text box")
  Assert.isFalse(hasListRect(192, 160, 64, 32), "no opaque fill covers the full list patch bounds")
  listRenderer:dispose()
end

return T
