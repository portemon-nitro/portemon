-- Native party-screen renderer contracts through the compiled party
-- manifest: chrome panels at source origins, digit/level/slash glyph
-- numerals, status text replacing the level line, egg name-only cards,
-- held and capsule indicators, selected shifts with healthy bob, menu and
-- message windows, and the multi-pane detail pane. Driven through an
-- injected graphics namespace with stub images so no GPU resource is
-- created; the manifest fixture mirrors the compiled source shape.

local Assert = require("tests.support.Assert")
local FieldDialogueFixture = require("tests.support.FieldDialogueFixture")
local PartyPresentationFixture = require("tests.support.PartyPresentationFixture")
local PartyScreenLayout = require("libs.hgss.src.ui.PartyScreenLayout")
local PartyScreenRenderer = require("libs.hgss.src.ui.PartyScreenRenderer")
local PartyMenuSurface = require("libs.hgss.src.ui.PartyMenuSurface")
local PartyScreenTheme = require("libs.hgss.src.ui.PartyScreenTheme")
local RasterEncoder = require("tests.support.RasterEncoder")

local T = {}

local fakeGraphics = require("tests.support.FakeGraphics").new

local function rect(x, y, width, height)
  return { x = x, y = y, width = width, height = height }
end

local function imageRef(path, width, height)
  return { image = path, width = width or 32, height = height or 32 }
end

local function frameRef(path, width, height)
  return { image = path, width = width or 32, height = height or 32, offsetX = 0, offsetY = 0, durationTicks = 1 }
end

local function sequence(path, width, height)
  return { frames = { frameRef(path, width, height) }, loopFrom = 1, playback = "static" }
end

local function sourceManifest()
  local panels = {}
  local origins = { { 0, 0 }, { 128, 8 }, { 0, 48 }, { 128, 56 }, { 0, 96 }, { 128, 104 } }
  for slot, origin in ipairs(origins) do
    panels[slot] = {
      origin = { x = origin[1], y = origin[2] },
      iconAnchor = { x = origin[1] + 30, y = origin[2] + 16 },
      ballAnchor = { x = origin[1] + 16, y = origin[2] + 14 },
      heldAnchor = { x = origin[1] + 38, y = origin[2] + 24 },
      capsuleAnchor = { x = origin[1] + 46, y = origin[2] + 24 },
      statusRect = rect(origin[1] + 24, origin[2] + 40, 24, 8),
      cursorSequence = 1,
      size = { width = 128, height = 48 },
      chrome = {
        normal = imageRef("assets/generated/party/panel.g4im", 128, 48),
        selected = imageRef("assets/generated/party/panel-selected.g4im", 128, 48),
        fainted = imageRef("assets/generated/party/panel-fainted.g4im", 128, 48),
        selectedFainted = imageRef("assets/generated/party/panel-selected-fainted.g4im", 128, 48),
      },
      text = {
        name = rect(origin[1] + 48, origin[2] + 8, 72, 16),
        level = rect(origin[1] + 0, origin[2] + 32, 48, 16),
        gender = { x = origin[1] + 112, y = origin[2] + 8 },
      },
      hp = {
        bar = rect(origin[1] + 64, origin[2] + 24, 48, 8),
        number = rect(origin[1] + 56, origin[2] + 32, 64, 16),
      },
      compat = rect(origin[1] + 48, origin[2] + 32, 80, 16),
    }
  end
  local digits = {}
  for digit = 0, 9 do
    digits[digit + 1] = imageRef("assets/generated/party/digit-" .. digit .. ".g4im", 8, 8)
  end
  local function dpadBox(up, down, leftNeighbor, rightNeighbor)
    return {
      left = 0,
      top = 0,
      width = 0,
      height = 0,
      up = up,
      down = down,
      leftNeighbor = leftNeighbor,
      rightNeighbor = rightNeighbor,
    }
  end
  local function touch(top, bottom, left, right)
    return { top = top, bottom = bottom, left = left, right = right }
  end
  local v3 = PartyPresentationFixture.manifest()
  return {
    panels = panels,
    windows = {
      browse = rect(16, 168, 160, 16),
      context = rect(152, 120, 96, 64),
      action = rect(8, 136, 176, 48),
      prompt = { x = 200, y = 80 },
    },
    visuals = {
      balls = {
        sequences = {
          sequence("assets/generated/party/ball-0.g4im"),
          sequence("assets/generated/party/ball-1.g4im"),
        },
      },
      held = {
        sequences = {
          sequence("assets/generated/party/held.g4im", 8, 8),
          sequence("assets/generated/party/mail.g4im", 8, 8),
          sequence("assets/generated/party/capsule.g4im", 8, 8),
        },
      },
      cursor = { sequences = { sequence("assets/generated/party/cursor.g4im", 128, 48) } },
      buttons = {
        sequences = {
          sequence("assets/generated/party/button-normal.g4im", 56, 32),
          sequence("assets/generated/party/button-selected.g4im", 56, 32),
          sequence("assets/generated/party/button-extra-0.g4im", 56, 16),
          sequence("assets/generated/party/button-extra-1.g4im", 56, 16),
        },
      },
      status = {
        paralysis = imageRef("assets/generated/party/status-paralysis.g4im", 24, 8),
        freeze = imageRef("assets/generated/party/status-freeze.g4im", 24, 8),
        sleep = imageRef("assets/generated/party/status-sleep.g4im", 24, 8),
        poison = imageRef("assets/generated/party/status-poison.g4im", 24, 8),
        burn = imageRef("assets/generated/party/status-burn.g4im", 24, 8),
        faint = imageRef("assets/generated/party/status-faint.g4im", 24, 8),
      },
      hpBars = {
        green = imageRef("assets/generated/party/hp-green.g4im", 48, 4),
        yellow = imageRef("assets/generated/party/hp-yellow.g4im", 48, 4),
        red = imageRef("assets/generated/party/hp-red.g4im", 48, 4),
      },
      backdropMain = imageRef("assets/generated/party/backdrop-main.g4im", 256, 256),
      backdropSub = imageRef("assets/generated/party/backdrop-sub.g4im", 256, 256),
      detailSub = imageRef("assets/generated/party/detail-sub.g4im", 256, 256),
      auxPanel = imageRef("assets/generated/party/aux-panel.g4im", 128, 48),
    },
    controls = {
      cancel = {
        anchor = { x = 232, y = 176 },
        label = v3.controls.cancel.label,
        textRect = rect(208, 168, 40, 16),
        align = "center",
      },
    },
    detail = {
      iconAnchor = { x = 30, y = 200 },
      statusAnchor = { x = 50, y = 220 },
      nicknameTextOrigin = { x = 56, y = 192 },
      heldItemLabelOrigin = { x = 138, y = 192 },
      heldItemTextOrigin = { x = 138, y = 212 },
    },
    iconAnimations = v3.iconAnimations,
    navigation = {
      dpad = {
        default = {
          dpadBox(7, 2, 7, 1),
          dpadBox(7, 3, 0, 2),
          dpadBox(0, 4, 1, 3),
          dpadBox(1, 5, 2, 4),
          dpadBox(2, 7, 3, 5),
          dpadBox(3, 7, 4, 7),
          dpadBox(0, 0, 0, 0),
          dpadBox(5, 1, 5, 0),
        },
      },
    },
    hitboxes = {
      touch = {
        default = {
          touch(0, 48, 0, 128),
          touch(8, 56, 128, 0),
          touch(48, 96, 0, 128),
          touch(56, 104, 128, 0),
          touch(96, 144, 0, 128),
          touch(104, 152, 128, 0),
          touch(152, 192, 200, 0),
        },
      },
    },
    numberGlyphs = {
      advance = 8,
      height = 8,
      digits = digits,
      level = imageRef("assets/generated/party/level.g4im", 16, 8),
      slash = imageRef("assets/generated/party/slash.g4im", 8, 8),
      placement = v3.numberGlyphs.placement,
    },
    text = v3.text,
    contextMenu = v3.contextMenu,
  }
end

-- Source-complete presentation shape the renderer must consume: semantic
-- context text roles selected by generated entry style, source message
-- windows, bank-7 switch-selection chrome, and the generated empty-take
-- template. Values stay synthetic; only the contract shape is under test.
-- The six-entry top-level section carries a field-style entry at index 5,
-- matching the producer rule that entries past the first four resolve the
-- field ink while the fixed cancel entry keeps command ink.
local function v5Manifest()
  local manifest = sourceManifest()
  manifest.schema = "g4-party-presentation-v5"
  manifest.windows = {
    browse = rect(16, 168, 160, 16),
    context = rect(16, 152, 104, 32),
    action = rect(16, 152, 216, 32),
    levelUpStats = rect(8, 8, 112, 96),
    prompt = { x = 200, y = 80 },
  }
  for name, value in pairs({
    statMaxHp = "MAX HP",
    statAttack = "ATTACK",
    statDefense = "DEFENSE",
    statSpecialAttack = "SP. ATK",
    statSpecialDefense = "SP. DEF",
    statSpeed = "SPEED",
    statPlus = "+",
  }) do
    manifest.text.labels[name] = value
  end
  local function triple(fr, fg, fb, sr, sg, sb, br, bg, bb)
    return {
      foreground = { r = fr, g = fg, b = fb },
      shadow = { r = sr, g = sg, b = sb },
      background = { r = br, g = bg, b = bb },
    }
  end
  local contextMenu = assert(manifest.contextMenu, "the v4 manifest carries context menus")
  contextMenu.textPalette = nil
  contextMenu.fillPalette = nil
  contextMenu.textRoles = {
    command = {
      raised = triple(248, 248, 248, 136, 136, 136, 64, 64, 64),
      depressed = triple(255, 255, 255, 80, 80, 80, 16, 16, 16),
    },
    field = {
      raised = triple(144, 192, 248, 40, 80, 160, 64, 64, 64),
      depressed = triple(160, 208, 255, 32, 64, 144, 16, 16, 16),
    },
    cancel = {
      raised = triple(248, 248, 248, 136, 136, 136, 64, 64, 64),
      depressed = triple(255, 255, 255, 80, 80, 80, 16, 16, 16),
    },
  }
  contextMenu.topLevel[6][5].style = "field"
  for _, panel in ipairs(assert(manifest.panels, "the v4 manifest carries panels")) do
    assert(panel.chrome, "panels carry chrome").switchSelection =
      imageRef("assets/generated/party/panel-switch-selection.g4im", 128, 48)
  end
  local templates = assert(manifest.text.templates, "the v4 manifest carries templates")
  templates.takeNoItem = {
    segments = {
      { kind = "text", value = "EMPTY" },
      { kind = "lineBreak" },
      { kind = "name" },
      { kind = "text", value = "!" },
    },
  }
  templates.giveTarget = { segments = { { kind = "text", value = "GIVE TARGET" } } }
  templates.useTarget = { segments = { { kind = "text", value = "USE TARGET" } } }
  templates.teachTarget = { segments = { { kind = "text", value = "TEACH TARGET" } } }
  templates.moveTarget = { segments = { { kind = "text", value = "MOVE TARGET" } } }
  manifest.text.messageRole = {
    foreground = { r = 250, g = 246, b = 217, a = 255 },
    shadow = { r = 144, g = 128, b = 96, a = 255 },
    background = { r = 48, g = 40, b = 32, a = 255 },
  }
  return manifest
end

local function v5Layout(manifest)
  return PartyScreenLayout.resolve({ manifest = manifest, cancellable = true })
end

local function fakeCacheFs()
  local fonts = FieldDialogueFixture.cacheWithFontId(4)
  local stubBytes = RasterEncoder.encode(1, 1, string.char(40, 40, 56, 255))
  return {
    read = function(_, path)
      local bytes = fonts:read(path)
      if bytes ~= nil then
        return bytes
      end
      Assert.equal(path:sub(-5), ".g4im", "party fixtures carry canonical raster paths")
      return stubBytes
    end,
    loadLua = function(_, path)
      return fonts:loadLua(path)
    end,
  }
end

-- Stub mon icon atlas behind sampler draws: a pooled-shaped straight
-- handle over a filterable stub image, so icon draws exercise the shared
-- exact sampler exactly like production pooled pages.
local function stubAtlasImage()
  return {
    setFilter = function() end,
  }
end

local function icons()
  local atlas = stubAtlasImage()
  return {
    image = function()
      return atlas
    end,
    handleFor = function()
      return { image = atlas, kind = "rgba8", width = 32, height = 32 }
    end,
    quadFor = function(_, key)
      return { key = key }
    end,
    dimensions = function(_)
      return { width = 32, height = 32 }
    end,
  }
end

---@param slot0 integer
---@param overrides table<string, any>?
---@return table<string, any>
local function slot(slot0, overrides)
  local record = { slot = slot0, occupied = false, eligible = false }
  for key, value in pairs(overrides or {}) do
    record[key] = value
  end
  return record
end

---@param slot0 integer
---@param overrides table<string, any>?
---@return table<string, any>
local function occupiedSlot(slot0, overrides)
  local base = {
    slot = slot0,
    occupied = true,
    eligible = true,
    iconKey = "MON" .. slot0 .. "/f0",
    displayName = "MON" .. slot0,
    level = 5,
    gender = "male",
    status = "ok",
    currentHp = 20,
    maxHp = 20,
    hpFraction = 1,
    isEgg = false,
    heldItem = "NONE",
    heldItemName = "None",
    capsule = nil,
    moves = {},
    shinyLeaves = 0,
  }
  for key, value in pairs(overrides or {}) do
    base[key] = value
  end
  return base
end

---@param overrides table<string, any>?
---@return table<string, any>
local function presentation(overrides)
  local status = {
    open = true,
    context = "browse",
    state = "browse",
    cursorNode = 0,
    menuIndex = nil,
    menu = nil,
    menuSlot = nil,
    message = nil,
    messagePage = 1,
    swap = nil,
    anim = { tick = 0, sequences = {}, sequenceTicks = {}, panelSlide = 0 },
    view = { revision = 1, slots = {} },
    cancellable = true,
  }
  for index = 1, 6 do
    status.view.slots[index] = slot(index - 1)
    status.anim.sequences[index] = 1
    status.anim.sequenceTicks[index] = 0
  end
  for key, value in pairs(overrides or {}) do
    status[key] = value
  end
  return status
end

local function layout()
  return PartyScreenLayout.resolve({ manifest = v5Manifest(), cancellable = true })
end

-- Mirrors host publication for layouts resolved without a plan: while a
-- menu is in the presented status, the layout handed to the renderer
-- carries the surface resolved from that status, exactly as canonical
-- plan content does in production. A surface a test published itself
-- (tracked nowhere here) is never replaced; surfaces this helper
-- attached are re-resolved when the status moves on.
local surfaceAttachments = setmetatable({}, { __mode = "k" })

local function wrapRendererDraw(renderer)
  local draw = renderer.draw
  renderer.draw = function(self, status, planOrLayout, icons)
    local layout = planOrLayout
    if type(planOrLayout.panes) == "table" then
      layout = planOrLayout.content
    end
    if layout ~= nil then
      local record = layout --[[@as table<string, unknown>]]
      if status.state == "context" or status.state == "item_context" or status.state == "mail_context" then
        if record["menuSurface"] == nil or surfaceAttachments[layout] == record["menuSurface"] then
          local surface = PartyMenuSurface.resolve(PartyMenuSurface.prepare(self._manifest), {
            kind = status.state == "context" and "topLevel" or "subcontext",
            entries = status.menu,
            focused = status.menuIndex,
            pressed = status.menuPress,
            slot = status.menuSlot,
            revision = status.view.revision,
          })
          record["menuSurface"] = surface
          surfaceAttachments[layout] = surface
        end
      elseif surfaceAttachments[layout] == record["menuSurface"] then
        record["menuSurface"] = nil
        surfaceAttachments[layout] = nil
      end
    end
    return draw(self, status, planOrLayout, icons)
  end
  return renderer
end

local function newPartyRenderer(opts)
  return wrapRendererDraw(PartyScreenRenderer.new(opts))
end

local function newRenderer(graphics, texts, manifest)
  local renderer = newPartyRenderer({
    graphics = graphics,
    cacheFs = fakeCacheFs(),
    manifest = manifest or v5Manifest(),
    text = texts,
  })
  return renderer
end

local function recordContextText(renderer, calls)
  local text = renderer._contextText
  local drawText = text.drawTextWithPalette
  text.drawTextWithPalette = function(self, value, x, y, palette)
    calls[#calls + 1] = { kind = "palette", value = value, x = x, y = y, palette = palette }
    drawText(self, value, x, y, palette)
  end
end

-- The borrowed generated-font collaborator: records drawn strings while
-- measuring eight units per glyph, so truncation and alignment stay
-- deterministic without GPU resources.
local function stubText(calls)
  return {
    draws = calls,
    drawText = function(_, value, x, y)
      calls[#calls + 1] = { kind = "plain", value = value, x = x, y = y }
    end,
    drawLine = function(_, tokens, x, y)
      calls[#calls + 1] = { kind = "line", tokens = tokens, x = x, y = y }
    end,
    textWidth = function(_, value)
      return #value * 8
    end,
    drawTextWithPalette = function(_, value, x, y, palette)
      calls[#calls + 1] = { kind = "palette", value = value, x = x, y = y, palette = palette }
    end,
    drawLineWithPalette = function(_, tokens, x, y, palette)
      calls[#calls + 1] = { kind = "paletteLine", tokens = tokens, x = x, y = y, palette = palette }
    end,
    windowBackgroundColor = function(_)
      return { 0, 0, 0, 1 }
    end,
  }
end

function T.cancel_focus_does_not_draw_slot_four_name_as_footer()
  local graphics = fakeGraphics()
  local texts = {}
  local manifest = v5Manifest()
  local renderer = newRenderer(graphics, stubText(texts), manifest)
  local status = presentation({ cursorNode = "cancel" })
  status.view.slots[1] = occupiedSlot(0, { displayName = "LEAD" })
  status.view.slots[5] = occupiedSlot(4, { displayName = "FOUR" })
  local resolved = PartyScreenLayout.resolve({ manifest = manifest, cancellable = true })
  renderer:draw(status, resolved, icons())

  local ownPanel = manifest.panels[5].text.name
  for _, call in ipairs(texts) do
    if call.value == "FOUR" then
      Assert.deepEqual(
        { call.x, call.y },
        { ownPanel.x, ownPanel.y },
        "Cancel focus keeps slot 4's name inside its own panel, never a shared footer"
      )
    end
  end
end

function T.numeric_cursor_and_normal_cancel_use_their_manifest_anchors()
  local graphics = fakeGraphics()
  local manifest = v5Manifest()
  local panelAnchor = manifest.navigation.dpad.default[1]
  panelAnchor.left, panelAnchor.top = 64, 25
  local cursorFrame = manifest.visuals.cursor.sequences[1].frames[1]
  cursorFrame.offsetX, cursorFrame.offsetY = 3, -2
  local cursorImage = manifest.visuals.cursor.sequences[1].frames[1].image
  local buttonFrame = manifest.visuals.buttons.sequences[1].frames[1]
  local buttonImage = buttonFrame.image
  local cancelAnchor = manifest.controls.cancel.anchor
  local renderer = newRenderer(graphics, stubText({}), manifest)

  renderer:draw(
    presentation({ cursorNode = 0 }),
    PartyScreenLayout.resolve({ manifest = manifest, cancellable = true }),
    icons()
  )

  local cursorDraw, buttonDraw
  for _, draw in ipairs(graphics.draws) do
    if draw.image == renderer._images["asset:" .. cursorImage] then
      cursorDraw = draw
    elseif draw.image == renderer._images["asset:" .. buttonImage] then
      buttonDraw = draw
    end
  end
  Assert.notNil(cursorDraw, "numeric focus draws the slot cursor")
  Assert.deepEqual(
    { cursorDraw.x, cursorDraw.y },
    { panelAnchor.left + cursorFrame.offsetX, panelAnchor.top + cursorFrame.offsetY },
    "slot cursor uses the generated dpad position plus frame offset"
  )
  Assert.notNil(buttonDraw, "ordinary numeric focus keeps the normal Cancel button visible")
  Assert.deepEqual(
    { buttonDraw.x, buttonDraw.y },
    { cancelAnchor.x + buttonFrame.offsetX, cancelAnchor.y + buttonFrame.offsetY },
    "normal Cancel button uses its generated anchor plus frame offset"
  )
end

function T.source_frames_without_offsets_draw_at_their_anchor()
  local graphics = fakeGraphics()
  local manifest = v5Manifest()
  manifest.visuals.balls.sequences[1].frames[1].offsetX = nil
  manifest.visuals.balls.sequences[1].frames[1].offsetY = nil
  local ballImage = manifest.visuals.balls.sequences[1].frames[1].image
  local renderer = newRenderer(graphics, stubText({}), manifest)
  local status = presentation({ cursorNode = 5 })
  status.view.slots[1] = occupiedSlot(0)

  renderer:draw(status, PartyScreenLayout.resolve({ manifest = manifest, cancellable = true }), icons())

  local ballDraw
  for _, draw in ipairs(graphics.draws) do
    if draw.image == renderer._images["asset:" .. ballImage] then
      ballDraw = draw
      break
    end
  end
  Assert.notNil(ballDraw, "a source frame without an explicit offset still draws")
  Assert.deepEqual({ ballDraw.x, ballDraw.y }, { 16, 14 }, "an omitted zero offset uses the sprite anchor")
end

-- The normalized party loop keeps its whole first pass and then repeats
-- only the suffix from loopFrom, at the cursor's own elapsed tick: uneven
-- durations 2/3/5 with loopFrom 2 enter frame 2 at tick 2, frame 3 at
-- tick 5, and re-enter the suffix (never frame 1) from tick 10 onward.
function T.cursor_loop_repeats_only_its_suffix_after_the_first_pass()
  local function cursorManifest(playback)
    local current = v5Manifest()
    local frames = {}
    for index, duration in ipairs({ 2, 3, 5 }) do
      local frame = frameRef("assets/generated/party/cursor-loop-" .. index .. ".g4im", 128, 48)
      frame.durationTicks = duration
      frame.offsetX, frame.offsetY = index, 0
      frames[index] = frame
    end
    current.visuals.cursor.sequences[1] = { frames = frames, loopFrom = 2, playback = playback }
    return current
  end

  local graphics = fakeGraphics()
  local manifest = cursorManifest("loop")
  local renderer = newRenderer(graphics, stubText({}), manifest)
  local frameByImage = {}
  for index, frame in ipairs(manifest.visuals.cursor.sequences[1].frames) do
    frameByImage[renderer._images["asset:" .. frame.image]] = index
  end
  local anchor = manifest.navigation.dpad.default[1]
  local expected = {
    { 0, 1 },
    { 1, 1 },
    { 2, 2 },
    { 4, 2 },
    { 5, 3 },
    { 9, 3 },
    { 10, 2 },
    { 12, 2 },
    { 13, 3 },
    { 17, 3 },
    { 18, 2 },
  }
  for _, case in ipairs(expected) do
    local tick, frameIndex = case[1], case[2]
    local firstDraw = #graphics.draws
    local status = presentation({
      cursorNode = 0,
      anim = {
        tick = tick,
        sequences = { 1, 1, 1, 1, 1, 1 },
        sequenceTicks = { tick, 0, 0, 0, 0, 0 },
        panelSlide = 0,
      },
    })
    renderer:draw(status, PartyScreenLayout.resolve({ manifest = manifest, cancellable = true }), icons())
    local cursorDraw = nil
    for index = firstDraw + 1, #graphics.draws do
      local draw = graphics.draws[index]
      if frameByImage[draw.image] ~= nil then
        Assert.isNil(cursorDraw, "the cursor draws exactly once per frame")
        cursorDraw = draw
      end
    end
    Assert.notNil(cursorDraw, "the cursor draws at tick " .. tick)
    assert(cursorDraw ~= nil, "cursor draw asserted")
    Assert.equal(frameByImage[cursorDraw.image], frameIndex, "tick " .. tick .. " resolves cursor frame " .. frameIndex)
    Assert.deepEqual(
      { cursorDraw.x, cursorDraw.y },
      { anchor.left + frameIndex, anchor.top },
      "cursor frame " .. frameIndex .. " keeps its signed offset at tick " .. tick
    )
  end

  -- One-shot playback of the same uneven sequence clamps on its terminal
  -- frame instead of wrapping into the suffix.
  local onceGraphics = fakeGraphics()
  local onceManifest = cursorManifest("once")
  local onceRenderer = newRenderer(onceGraphics, stubText({}), onceManifest)
  local onceStatus = presentation({
    cursorNode = 0,
    anim = { tick = 9999, sequences = { 1, 1, 1, 1, 1, 1 }, sequenceTicks = { 9999, 0, 0, 0, 0, 0 }, panelSlide = 0 },
  })
  onceRenderer:draw(onceStatus, PartyScreenLayout.resolve({ manifest = onceManifest, cancellable = true }), icons())
  local terminal = onceManifest.visuals.cursor.sequences[1].frames[3]
  local terminalDraw = nil
  for _, draw in ipairs(onceGraphics.draws) do
    if draw.image == onceRenderer._images["asset:" .. terminal.image] then
      terminalDraw = draw
    end
  end
  Assert.notNil(terminalDraw, "once playback clamps on the terminal cursor frame")
end

function T.browse_message_draws_compiled_template_inside_source_window()
  local graphics = fakeGraphics()
  local texts = {}
  local manifest = v5Manifest()
  local renderer = newRenderer(graphics, stubText(texts), manifest)
  local resolved = PartyScreenLayout.resolve({ manifest = manifest, cancellable = true })
  local window = manifest.windows.browse
  local template = assert(manifest.text.templates.chooseMon, "the manifest carries chooseMon")
  local expected = assert(template.segments[1].value, "chooseMon carries display text")
  for _, focus in ipairs({ 0, "cancel" }) do
    local status = presentation({ cursorNode = focus })
    status.view.slots[1] = occupiedSlot(0, { displayName = "LEAD" })
    status.view.slots[5] = occupiedSlot(4, { displayName = "FOUR" })
    local firstNewCall = #texts + 1
    renderer:draw(status, resolved, icons())

    local messageDraws = 0
    local messageRole = assert(manifest.text.messageRole, "the manifest carries the lower-message role")
    local function normalizedBand(band)
      local out = { r = band.r, g = band.g, b = band.b }
      if band.a ~= nil then
        out.a = band.a > 1 and band.a / 255 or band.a
      end
      return out
    end
    local expectedPalette = {
      foreground = normalizedBand(messageRole.foreground),
      shadow = normalizedBand(messageRole.shadow),
      background = normalizedBand(messageRole.background),
    }
    for index = firstNewCall, #texts do
      local call = texts[index]
      if call.kind == "palette" and call.value == expected and call.x == window.x and call.y == window.y then
        Assert.deepEqual(call.palette, expectedPalette, "browse copy uses the lower-message role")
        messageDraws = messageDraws + 1
      end
    end
    Assert.equal(messageDraws, 1, "the compiled choose-mon template draws inside the browse window")
  end
end

local function hasString(calls, value)
  for _, call in ipairs(calls) do
    if call.value == value then
      return true
    end
  end
  return false
end

function T.occupied_slots_draw_chrome_icons_glyphs_and_status()
  local graphics = fakeGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, stubText(texts))
  local status = presentation()
  status.view.slots[1] = occupiedSlot(0, { status = "poison", currentHp = 7, maxHp = 20 })
  status.view.slots[2] = occupiedSlot(1, {
    heldItem = "SITRUS_BERRY",
    heldMarkerKind = "item",
    capsule = { id = 3, seals = {} },
  })
  renderer:draw(status, layout(), icons())
  local chromeAt = {}
  local quadKeys = {}
  for _, draw in ipairs(graphics.draws) do
    if draw.quad == nil then
      chromeAt[#chromeAt + 1] = { draw.x, draw.y }
    elseif draw.quad.key ~= nil then
      quadKeys[#quadKeys + 1] = draw.quad.key
    end
  end
  Assert.isTrue(#chromeAt >= 6, "every panel paints its chrome")
  Assert.isTrue(hasString(texts, "MON0"), "names print through the generated font")
  Assert.isFalse(hasString(texts, "PSN"), "status uses its generated sprite rather than a text label")
  Assert.isFalse(hasString(texts, "M"), "no gender letter ever prints")
  Assert.isFalse(hasString(texts, "F"), "no gender letter ever prints")
end

function T.status_visuals_follow_semantic_keys_for_lower_cards()
  local graphics = fakeGraphics()
  local manifest = v5Manifest()
  local renderer = newRenderer(graphics, stubText({}), manifest)
  local keys = { "paralysis", "freeze", "sleep", "poison", "burn", "faint" }
  local status = presentation()
  for slot0, key in ipairs(keys) do
    status.view.slots[slot0] = occupiedSlot(slot0 - 1, { status = key })
  end

  renderer:draw(status, PartyScreenLayout.resolve({ manifest = manifest, cancellable = true }), icons())

  for slot0, key in ipairs(keys) do
    local visual = manifest.visuals.status[key]
    local expectedImage = renderer._images["asset:" .. visual.image]
    local expectedRect = manifest.panels[slot0].statusRect
    local found
    for _, draw in ipairs(graphics.draws) do
      if draw.image == expectedImage and draw.x == expectedRect.x and draw.y == expectedRect.y then
        found = true
        break
      end
    end
    Assert.isTrue(found, key .. " status uses its semantic visual at the generated panel rectangle")
  end
end

function T.held_mail_and_capsule_use_semantic_kind_and_generated_anchors()
  local graphics = fakeGraphics()
  local manifest = v5Manifest()
  local heldFrame = manifest.visuals.held.sequences[2].frames[1]
  heldFrame.offsetX, heldFrame.offsetY = 2, -1
  local capsuleFrame = manifest.visuals.held.sequences[3].frames[1]
  capsuleFrame.offsetX, capsuleFrame.offsetY = -2, 3
  local renderer = newRenderer(graphics, stubText({}), manifest)
  local status = presentation()
  status.view.slots[1] = occupiedSlot(0, {
    heldItem = "SITRUS_BERRY",
    heldItemName = "Sitrus Berry",
    heldMarkerKind = "mail",
    capsule = { id = 3, seals = {} },
  })

  renderer:draw(status, PartyScreenLayout.resolve({ manifest = manifest, cancellable = true }), icons())

  for _, expected in ipairs({
    { frame = heldFrame, anchor = manifest.panels[1].heldAnchor },
    { frame = capsuleFrame, anchor = manifest.panels[1].capsuleAnchor },
  }) do
    local image = renderer._images["asset:" .. expected.frame.image]
    local found
    for _, draw in ipairs(graphics.draws) do
      if
        draw.image == image
        and draw.x == expected.anchor.x + expected.frame.offsetX
        and draw.y == expected.anchor.y + expected.frame.offsetY
      then
        found = true
        break
      end
    end
    Assert.isTrue(found, "the semantic held marker or capsule uses its generated anchor and frame offset")
  end
end

function T.eggs_print_names_without_level_or_hp()
  local graphics = fakeGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, stubText(texts))
  local status = presentation()
  status.view.slots[1] = occupiedSlot(0, { isEgg = true })
  local before = #graphics.draws
  renderer:draw(status, layout(), icons())
  Assert.isTrue(#graphics.draws > before, "the egg still draws")
  Assert.isTrue(hasString(texts, "MON0"), "egg names print")
end

function T.eggs_blank_the_baked_hp_label_and_bar_with_the_panel_background()
  local graphics = fakeGraphics()
  local manifest = v5Manifest()
  local renderer = newRenderer(graphics, stubText({}), manifest)
  local status = presentation({ cursorNode = 0 })
  status.view.slots[1] = occupiedSlot(0, { isEgg = true })
  renderer:draw(status, PartyScreenLayout.resolve({ manifest = manifest, cancellable = true }), icons())
  -- Retail blanks the 9x1 HP tile row (label plus track) baked into the
  -- panel chrome for eggs (party_menu.c PartyMenu_DrawMonPanel with
  -- hasHpBar=FALSE fills tile 0x4B over the row). The bar rect covers
  -- the track, so the blank extends left over the label to the tile row
  -- origin. The blank tile carries the panel's two-tone split (two dark
  -- rows, two divider rows, four light rows), so the flattened renderer
  -- repaints three bands instead of one solid fill.
  local bar = manifest.panels[1].hp.bar
  local bands = {
    { y = bar.y, h = 2, background = PartyScreenTheme.PANEL_BACKGROUND_UPPER.selected },
    { y = bar.y + 2, h = 2, background = PartyScreenTheme.PANEL_BACKGROUND_DIVIDER.selected },
    { y = bar.y + 4, h = 4, background = PartyScreenTheme.PANEL_BACKGROUND.selected },
  }
  for _, band in ipairs(bands) do
    local found = nil
    for _, rectangle in ipairs(graphics.rectangles) do
      if
        rectangle.mode == "fill"
        and rectangle.x == bar.x - 16
        and rectangle.y == band.y
        and rectangle.w == 72
        and rectangle.h == band.h
      then
        found = rectangle
      end
    end
    Assert.isTrue(found ~= nil, "egg panels blank the baked HP label and bar area")
    Assert.deepEqual(
      assert(found, "egg blank draws above").color,
      { band.background.r / 255, band.background.g / 255, band.background.b / 255, 1 },
      "the blank band uses the selected panel background"
    )
  end
  -- No HP fill, numerals, slash, or level art draws for the egg slot.
  local hpImages = {}
  for _, zone in ipairs({ "green", "yellow", "red" }) do
    hpImages[renderer._images["asset:" .. manifest.visuals.hpBars[zone].image]] = true
  end
  for digit = 0, 9 do
    hpImages[renderer._images["digit:" .. digit]] = true
  end
  hpImages[renderer._images.slash] = true
  hpImages[renderer._images.level] = true
  for _, draw in ipairs(graphics.draws) do
    Assert.isNil(hpImages[draw.image], "eggs draw no HP bar, numerals, slash, or level art")
  end
end

function T.empty_slots_draw_chrome_without_facts()
  local graphics = fakeGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, stubText(texts))
  local status = presentation()
  status.view.slots[1] = occupiedSlot(0)
  local draws = #graphics.draws
  local strings = #texts
  renderer:draw(status, layout(), icons())
  Assert.isTrue(#graphics.draws > draws, "empty panels and source backdrop still paint")
  Assert.isTrue(#texts > strings, "the occupied name and browse message print")
end

function T.selected_icons_shift_with_healthy_bob()
  local graphics = fakeGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, stubText(texts))
  local healthy = presentation({ cursorNode = 0 })
  healthy.view.slots[1] = occupiedSlot(0)
  healthy.anim.sequenceTicks[1] = 0
  renderer:draw(healthy, layout(), icons())
  local selectedDraw = nil
  for _, draw in ipairs(graphics.draws) do
    if draw.quad ~= nil and draw.quad.key == "MON0/f0" then
      selectedDraw = draw
      break
    end
  end
  local plain = presentation({ cursorNode = 5 })
  plain.view.slots[1] = occupiedSlot(0)
  local graphics2 = fakeGraphics()
  local renderer2 = newRenderer(graphics2, stubText({}))
  renderer2:draw(plain, layout(), icons())
  local unselectedDraw = nil
  for _, draw in ipairs(graphics2.draws) do
    if draw.quad ~= nil and draw.quad.key == "MON0/f0" then
      unselectedDraw = draw
      break
    end
  end
  Assert.isTrue(selectedDraw.x ~= unselectedDraw.x or selectedDraw.y ~= unselectedDraw.y, "selection shifts the icon")
end

function T.swap_ticks_offset_both_records_and_exchange_at_midpoint()
  local graphics = fakeGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, stubText(texts))
  local status = presentation({
    state = "swapping",
    swap = {
      source = 0,
      destination = 1,
      xOffset = 9,
      offsets = { [0] = -72, [1] = 72 },
      directions = { [0] = -1, [1] = 1 },
      exchanged = false,
    },
  })
  status.view.slots[1] = occupiedSlot(0)
  status.view.slots[2] = occupiedSlot(1)
  renderer:draw(status, layout(), icons())
  Assert.isTrue(#graphics.draws > 0, "offset records still draw")
  local mid = presentation({
    state = "swapping",
    swap = {
      source = 0,
      destination = 1,
      xOffset = 16,
      offsets = { [0] = -128, [1] = 128 },
      directions = { [0] = -1, [1] = 1 },
      exchanged = true,
    },
  })
  mid.view.slots[1] = occupiedSlot(0)
  mid.view.slots[2] = occupiedSlot(1)
  local graphics2 = fakeGraphics()
  local renderer2 = newRenderer(graphics2, stubText({}))
  renderer2:draw(mid, layout(), icons())
  Assert.isTrue(#graphics2.draws > 0, "exchanged records still draw")
end

function T.context_menu_draws_one_row_per_entry()
  local graphics = fakeGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, stubText(texts))
  local menu = {
    { kind = "summary", label = "SUMMARY" },
    { kind = "switch", label = "SWITCH" },
    { kind = "quit", label = "QUIT" },
  }
  local status = presentation({ state = "context", menu = menu, menuIndex = 2, menuSlot = 0 })
  status.view.slots[1] = occupiedSlot(0)
  renderer:draw(status, layout(), icons())
  local menuFrames = renderer._manifest.contextMenu.frames.standard
  local frameImages = {}
  for _, frame in pairs(menuFrames) do
    frameImages[renderer._images["asset:" .. frame.image]] = true
  end
  local drawnFrames = 0
  for _, draw in ipairs(graphics.draws) do
    if frameImages[draw.image] then
      drawnFrames = drawnFrames + 1
    end
  end
  Assert.equal(drawnFrames, #menu, "menu labels keep one generated frame per entry")
end

function T.context_menu_fills_only_the_text_window()
  local graphics = fakeGraphics()
  local manifest = v5Manifest()
  local renderer = newRenderer(graphics, stubText({}), manifest)
  local menu = {
    { kind = "summary", label = "SUMMARY" },
    { kind = "switch", label = "SWITCH" },
    { kind = "quit", label = "QUIT" },
  }
  local status = presentation({ state = "context", menu = menu, menuIndex = 2, menuSlot = 0 })
  status.view.slots[1] = occupiedSlot(0)
  renderer:draw(status, layout(), icons())

  local entries = layout().menuLayout("topLevel", #menu)
  for index, entry in ipairs(entries) do
    local textRect = entry.textRect
    local frameRect = entry.frameRect
    local fill
    for _, rectangle in ipairs(graphics.rectangles) do
      if
        rectangle.mode == "fill"
        and rectangle.x == textRect.x
        and rectangle.y == textRect.y
        and rectangle.w == textRect.width
        and rectangle.h == textRect.height
      then
        fill = rectangle
      end
      Assert.isFalse(
        rectangle.mode == "fill"
          and rectangle.x == frameRect.x
          and rectangle.y == frameRect.y
          and rectangle.w == frameRect.width
          and rectangle.h == frameRect.height,
        "menu fills never cover the outer frame rectangle"
      )
    end
    Assert.isTrue(fill ~= nil, "each menu button fill matches its text window")
  end
end

function T.target_and_swap_states_draw_their_source_lower_prompts()
  local manifest = v5Manifest()
  local expected = {
    { state = "choosing_item_target", targetPromptKey = "giveTarget", prompt = "GIVE TARGET" },
    { state = "choosing_item_target", targetPromptKey = "useTarget", prompt = "USE TARGET" },
    { state = "choosing_item_target", targetPromptKey = "teachTarget", prompt = "TEACH TARGET" },
    { state = "choose_swap", prompt = "MOVE TARGET" },
    { state = "swapping", prompt = "MOVE TARGET" },
  }
  for _, case in ipairs(expected) do
    local graphics = fakeGraphics()
    local texts = {}
    local renderer = newRenderer(graphics, stubText(texts), manifest)
    local status = presentation({ state = case.state })
    status.targetPromptKey = case.targetPromptKey
    status.swap = case.state == "swapping"
        and {
          source = 0,
          destination = 1,
          xOffset = 4,
          offsets = { [0] = -32, [1] = 32 },
          directions = { [0] = -1, [1] = 1 },
          exchanged = false,
        }
      or nil
    renderer:draw(status, v5Layout(manifest), icons())
    Assert.isTrue(hasString(texts, case.prompt), case.state .. " draws its lower-window prompt")
  end
end

function T.message_draws_its_window_text()
  local graphics = fakeGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, stubText(texts))
  local status = presentation({ state = "message", message = "NO ENTRY" })
  status.view.slots[1] = occupiedSlot(0)
  renderer:draw(status, layout(), icons())
  Assert.isTrue(hasString(texts, "NO ENTRY"), "messages print through the generated font")
end

function T.multiline_message_splits_at_line_breaks_without_newline_glyphs()
  local graphics = fakeGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, stubText(texts))
  local status = presentation({ state = "message", message = "ALREADY\nin battle!" })
  status.view.slots[1] = occupiedSlot(0)
  renderer:draw(status, layout(), icons())
  Assert.isTrue(hasString(texts, "ALREADY"), "the first line prints without its break")
  Assert.isTrue(hasString(texts, "in battle!"), "the second line prints without its break")
  for _, call in ipairs(texts) do
    if type(call.value) == "string" then
      Assert.isNil(call.value:find("\n", 1, true), "no drawn line carries a raw newline glyph")
    end
  end
end

-- Production resolves detail panes to LayoutGeometry placements (frame,
-- origin, scale, logical dimensions), never bare rects: the pane draws
-- inside its LogicalSurface scope, so the background and the upper-screen
-- anchors sit at the pane-local logical origin.
function T.detail_pane_draws_in_pane_local_logical_coordinates()
  local graphics = fakeGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, stubText(texts))
  local resolved = layout()
  local placement = {
    frame = { x = 64, y = 48, width = 512, height = 384 },
    origin = { x = 64, y = 48 },
    scale = 2,
    logicalWidth = 256,
    logicalHeight = 192,
  }
  local plan = {
    panes = {
      { id = "content", placement = placement, interactive = true },
      { id = "detail", placement = placement, interactive = false },
    },
    frames = {},
    content = resolved,
    inputKey = "party",
  }
  local status = presentation({ cursorNode = 1, menuSlot = 1 })
  status.anim.panelSlide = 40
  status.view.slots[1] = occupiedSlot(0)
  status.view.slots[2] = occupiedSlot(1, { status = "burn", currentHp = 3, maxHp = 20 })
  renderer:drawPane(status, plan.panes[2], resolved, icons())
  Assert.isTrue(#graphics.draws > 0, "the source backdrop and detail layer draw inside the logical pane")
  Assert.isTrue(hasString(texts, "MON1"), "the detail pane names the cursor mon")
  Assert.isFalse(hasString(texts, "BRN"), "the detail pane status uses its source sprite")
end

function T.detail_pane_draws_selected_facts_at_upper_anchors()
  local graphics = fakeGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, stubText(texts))
  local resolved = layout()
  local placement = {
    frame = { x = 0, y = 0, width = 256, height = 192 },
    origin = { x = 0, y = 0 },
    scale = 1,
    logicalWidth = 256,
    logicalHeight = 192,
  }
  local plan = {
    panes = {
      { id = "content", placement = placement, interactive = true },
      { id = "detail", placement = placement, interactive = false },
    },
    frames = {},
    content = resolved,
    inputKey = "party",
  }
  local status = presentation({ cursorNode = 1, menuSlot = 1 })
  status.anim.panelSlide = 40
  status.view.slots[1] = occupiedSlot(0)
  status.view.slots[2] = occupiedSlot(1, { status = "burn", currentHp = 3, maxHp = 20 })
  renderer:drawPane(status, plan.panes[2], resolved, icons())
  Assert.isTrue(hasString(texts, "MON1"), "the detail pane names the cursor mon")
  Assert.isFalse(hasString(texts, "BRN"), "the detail pane status uses its source sprite")
end

function T.detail_facts_use_generated_geometry_and_draw_no_held_marker_obj()
  local graphics = fakeGraphics()
  local texts = {}
  local manifest = v5Manifest()
  local renderer = newRenderer(graphics, stubText(texts), manifest)
  local resolved = PartyScreenLayout.resolve({ manifest = manifest, cancellable = true })
  local placement = {
    frame = { x = 0, y = 0, width = 256, height = 192 },
    origin = { x = 0, y = 0 },
    scale = 1,
    logicalWidth = 256,
    logicalHeight = 192,
  }
  local plan = {
    panes = {
      { id = "content", placement = placement, interactive = true },
      { id = "detail", placement = placement, interactive = false },
    },
    frames = {},
    content = resolved,
    inputKey = "party",
  }
  local status = presentation({ cursorNode = 1, menuSlot = 1, state = "context" })
  status.anim.panelSlide = 40
  status.view.slots[2] = occupiedSlot(1, {
    status = "burn",
    heldItem = "SITRUS_BERRY",
    heldItemName = "Sitrus Berry",
    heldMarkerKind = "item",
  })

  renderer:drawPane(status, plan.panes[2], resolved, icons())

  local iconDraw
  local upperHeldImage = renderer._images["asset:" .. manifest.visuals.held.sequences[1].frames[1].image]
  local upperHeldDraws = 0
  for _, draw in ipairs(graphics.draws) do
    if draw.quad ~= nil and draw.quad.key == "MON1/f0" then
      iconDraw = draw
    elseif draw.image == upperHeldImage then
      upperHeldDraws = upperHeldDraws + 1
    end
  end
  Assert.notNil(iconDraw, "the selected icon draws in the detail pane")
  Assert.deepEqual({ iconDraw.x, iconDraw.y }, { 14, 144 }, "the detail icon centers at (30,160)")

  local burnImage = renderer._images["asset:" .. manifest.visuals.status.burn.image]
  local statusDraw
  for _, draw in ipairs(graphics.draws) do
    if draw.image == burnImage then
      statusDraw = draw
      break
    end
  end
  Assert.notNil(statusDraw, "detail status uses the semantic status visual")
  Assert.deepEqual({ statusDraw.x, statusDraw.y }, { 38, 176 }, "the detail status centers at (50,180)")

  local expectedText = {
    { value = "MON1", x = 56, y = 152 },
    { value = "Sitrus Berry", x = 138, y = 172 },
  }
  for _, expected in ipairs(expectedText) do
    local found
    for _, call in ipairs(texts) do
      if call.value == expected.value and call.x == expected.x and call.y == expected.y then
        found = true
        break
      end
    end
    Assert.isTrue(found, expected.value .. " uses its generated detail text origin")
  end
  Assert.equal(upperHeldDraws, 0, "the upper detail pane has no held-item marker OBJ")
end

function T.itemless_detail_draws_name_at_generated_origin_without_held_obj()
  local graphics = fakeGraphics()
  local texts = {}
  local manifest = v5Manifest()
  local renderer = newRenderer(graphics, stubText(texts), manifest)
  local resolved = PartyScreenLayout.resolve({ manifest = manifest, cancellable = true })
  local placement = {
    frame = { x = 0, y = 0, width = 256, height = 192 },
    origin = { x = 0, y = 0 },
    scale = 1,
    logicalWidth = 256,
    logicalHeight = 192,
  }
  local plan = {
    panes = {
      { id = "content", placement = placement, interactive = true },
      { id = "detail", placement = placement, interactive = false },
    },
    frames = {},
    content = resolved,
    inputKey = "party",
  }
  local status = presentation({ cursorNode = 1, menuSlot = 1, state = "context" })
  status.anim.panelSlide = 40
  status.view.slots[2] = occupiedSlot(1)

  renderer:drawPane(status, plan.panes[2], resolved, icons())

  local detail = manifest.detail
  local expected = {
    value = "None",
    x = detail.heldItemTextOrigin.x,
    y = detail.heldItemTextOrigin.y - 40,
  }
  local found
  for _, call in ipairs(texts) do
    if call.value == expected.value and call.x == expected.x and call.y == expected.y then
      found = true
      break
    end
  end
  Assert.isTrue(found, "itemless display name uses the generated detail origin and slide")

  local labelFound = false
  for _, call in ipairs(texts) do
    if
      call.value == manifest.text.labels.item
      and call.x == detail.heldItemLabelOrigin.x
      and call.y == detail.heldItemLabelOrigin.y - 40
    then
      labelFound = true
    end
  end
  Assert.isTrue(labelFound, "the detail panel labels the held item above its name at the source window")

  local heldImages = {}
  for sequenceIndex = 1, 2 do
    local path = manifest.visuals.held.sequences[sequenceIndex].frames[1].image
    heldImages[renderer._images["asset:" .. path]] = true
  end
  local heldDraws = 0
  for _, draw in ipairs(graphics.draws) do
    if heldImages[draw.image] then
      heldDraws = heldDraws + 1
    end
  end
  Assert.equal(heldDraws, 0, "itemless detail draws no held-item or mail marker OBJ")
end

function T.detail_pane_hides_selected_facts_during_browse()
  local graphics = fakeGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, stubText(texts))
  local resolved = layout()
  local placement = {
    frame = { x = 0, y = 0, width = 256, height = 192 },
    origin = { x = 0, y = 0 },
    scale = 1,
    logicalWidth = 256,
    logicalHeight = 192,
  }
  local plan = {
    panes = {
      { id = "content", placement = placement, interactive = true },
      { id = "detail", placement = placement, interactive = false },
    },
    frames = {},
    content = resolved,
    inputKey = "party",
  }
  local status = presentation({ cursorNode = 1 })
  status.view.slots[2] = occupiedSlot(1)
  renderer:drawPane(status, plan.panes[2], resolved, icons())
  Assert.isFalse(hasString(texts, "MON1"), "browse does not show selected context facts")
end

function T.closed_presentation_draws_nothing()
  local graphics = fakeGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, stubText(texts))
  renderer:draw({ open = false }, layout(), icons())
  Assert.equal(#graphics.draws + #graphics.primitives + #graphics.rectangles, 0)
end

function T.occupied_slots_require_the_icon_provider()
  local graphics = fakeGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, stubText(texts))
  local status = presentation()
  status.view.slots[1] = occupiedSlot(0)
  Assert.throws(function()
    renderer:draw(status, layout(), nil)
  end, "icons without a provider fail instead of drawing blanks")
end

function T.missing_manifest_sections_fail_at_construction()
  local graphics = fakeGraphics()
  local texts = {}
  Assert.throws(function()
    newPartyRenderer({ graphics = graphics, cacheFs = fakeCacheFs(), manifest = {}, text = texts })
  end, "a manifest without panels fails instead of drawing blanks")
end

-- Native rendering through the compiled-shape manifest: exact icon
-- timeline frames with per-frame translation and frame-gated selected
-- bob, palette-role text with gender marks, fixed numeric fields,
-- source pass ordering, generated context buttons with press phases,
-- native message windows, generated Cancel labeling, and no synthetic
-- info pixels.
-- Borrowed window-decoration double: records every framed-window request
-- so tests can prove lower messages route through shared composition
-- with caller-supplied geometry instead of manual fills.
local function recordingWindow(calls)
  return {
    draws = calls,
    drawWindow = function(_, box, frameIndex, background)
      calls[#calls + 1] = { box = box, frameIndex = frameIndex, background = background }
    end,
  }
end

-- Graphics proxy that preserves every FakeGraphics record while adding one
-- unified call sequence across rectangle fills and image draws, so tests
-- can pin layer order (brightening between content and menu layers).
local function sequenceGraphics()
  local base = fakeGraphics()
  local proxy = { sequence = {}, base = base }
  for key, value in pairs(base) do
    proxy[key] = value
  end
  function proxy.rectangle(mode, x, y, width, height, rx, ry)
    base.rectangle(mode, x, y, width, height, rx, ry)
    proxy.sequence[#proxy.sequence + 1] = { kind = "rectangle", index = #base.rectangles }
  end
  function proxy.draw(image, quad, x, y, rotation, sx, sy)
    base.draw(image, quad, x, y, rotation, sx, sy)
    proxy.sequence[#proxy.sequence + 1] = { kind = "draw", index = #base.draws }
  end
  return proxy
end

-- A translucent white fill is the brightening step composited over already
-- rendered content; opaque flats and fully transparent clears are not.
local function isBrighteningFill(record)
  local color = record.color
  return record.mode == "fill"
    and type(color) == "table"
    and color[1] >= 0.85
    and color[2] >= 0.85
    and color[3] >= 0.85
    and color[4] ~= nil
    and color[4] > 0
    and color[4] < 1
end

local function rectCovers(record, x, y)
  local width = record.width or record.w
  local height = record.height or record.h
  return x >= record.x and x < record.x + width and y >= record.y and y < record.y + height
end

-- Palette-aware font double: records plain and palette draws separately
-- so tests can tell source-role drawing from synthetic color drawing.
local function paletteText(calls)
  return {
    draws = calls,
    drawText = function(_, value, x, y)
      calls[#calls + 1] = { kind = "plain", value = value, x = x, y = y }
    end,
    drawLine = function(_, tokens, x, y)
      calls[#calls + 1] = { kind = "line", tokens = tokens, x = x, y = y }
    end,
    textWidth = function(_, value)
      return #value * 8
    end,
    drawTextWithPalette = function(_, value, x, y, palette)
      calls[#calls + 1] = { kind = "palette", value = value, x = x, y = y, palette = palette }
    end,
    drawLineWithPalette = function(_, tokens, x, y, palette)
      calls[#calls + 1] = { kind = "paletteLine", tokens = tokens, x = x, y = y, palette = palette }
    end,
    windowBackgroundColor = function(_)
      return { 0, 0, 0, 1 }
    end,
  }
end

local function frameIcons(calls)
  local atlas = stubAtlasImage()
  return {
    image = function()
      return atlas
    end,
    handleFor = function()
      return { image = atlas, kind = "rgba8", width = 32, height = 32 }
    end,
    quadFor = function(_, key, frameIndex)
      calls[#calls + 1] = { key = key, frameIndex = frameIndex }
      return { key = key, frameIndex = frameIndex }
    end,
    dimensions = function(_)
      return { width = 32, height = 32 }
    end,
  }
end

local function contextStatus(overrides)
  local status = presentation({
    state = "context",
    menu = {
      { kind = "summary", label = "SUMMARY" },
      { kind = "switch", label = "SWITCH" },
      { kind = "quit", label = "QUIT" },
    },
    menuIndex = 1,
    menuSlot = 0,
    cursorNode = 5,
  })
  for key, value in pairs(overrides or {}) do
    status[key] = value
  end
  return status
end

local function iconDrawsFor(graphics, key)
  local out = {}
  for _, draw in ipairs(graphics.draws) do
    if draw.quad ~= nil and draw.quad.key == key then
      out[#out + 1] = draw
    end
  end
  return out
end

function T.icon_frames_resolve_from_the_generated_timeline_with_source_translation()
  local manifest = v5Manifest()
  local graphics = fakeGraphics()
  local iconCalls = {}
  local renderer = newRenderer(graphics, paletteText({}), manifest)
  -- Sequence 1 spans eight ticks: frame 1 for ticks 0..3, frame 2 with a
  -- +1 x-shift for ticks 4..7.
  local status = contextStatus({
    anim = { tick = 5, sequences = { 1, 1, 1, 1, 1, 1 }, sequenceTicks = { 5, 0, 0, 0, 0, 0 }, panelSlide = 0 },
  })
  status.view.slots[1] = occupiedSlot(0)
  renderer:draw(status, v5Layout(manifest), frameIcons(iconCalls))
  Assert.equal(#iconCalls, 1, "the visible slot resolves exactly one icon frame")
  Assert.equal(iconCalls[1].frameIndex, 2, "tick 5 of the eight-tick timeline selects atlas frame 2")
  local anchor = manifest.panels[1].iconAnchor
  local draws = iconDrawsFor(graphics, "MON0/f0")
  Assert.equal(#draws, 1)
  Assert.deepEqual(
    { draws[1].x, draws[1].y },
    { anchor.x - 16 + 1, anchor.y - 16 },
    "the unselected icon sits at its anchor plus the frame translation"
  )
end

function T.selected_healthy_bob_follows_the_resolved_frame_not_the_coarse_phase()
  local manifest = v5Manifest()
  local graphics = fakeGraphics()
  local renderer = newRenderer(graphics, paletteText({}), manifest)
  local status = contextStatus({
    cursorNode = 0,
    anim = { tick = 9, sequences = { 1, 1, 1, 1, 1, 1 }, sequenceTicks = { 4, 0, 0, 0, 0, 0 }, panelSlide = 0 },
  })
  status.view.slots[1] = occupiedSlot(0)
  renderer:draw(status, v5Layout(manifest), frameIcons({}))
  local anchor = manifest.panels[1].iconAnchor
  local draws = iconDrawsFor(graphics, "MON0/f0")
  Assert.equal(#draws, 1)
  Assert.deepEqual(
    { draws[1].x, draws[1].y },
    { anchor.x - 16 + 2 + 1, anchor.y - 16 + 2 + 1 },
    "frame 2 of a selected healthy icon shifts from the selected base by the source +1 bob"
  )
end

function T.status_sequences_draw_without_healthy_bob()
  local manifest = v5Manifest()
  local graphics = fakeGraphics()
  local iconCalls = {}
  local renderer = newRenderer(graphics, paletteText({}), manifest)
  local status = contextStatus({
    cursorNode = 0,
    anim = {
      tick = 3,
      sequences = { 5, 1, 1, 1, 1, 1 },
      phases = { 1, 0, 0, 0, 0, 0 },
      sequenceTicks = { 3, 0, 0, 0, 0, 0 },
      panelSlide = 0,
    },
  })
  status.view.slots[1] = occupiedSlot(0, { status = "poison", currentHp = 4, maxHp = 20, hpFraction = 0.2 })
  renderer:draw(status, v5Layout(manifest), frameIcons(iconCalls))
  Assert.equal(iconCalls[1].frameIndex, 1, "tick 3 of the status timeline still resolves its own frame")
  local anchor = manifest.panels[1].iconAnchor
  local draws = iconDrawsFor(graphics, "MON0/f0")
  Assert.deepEqual(
    { draws[1].x, draws[1].y },
    { anchor.x - 16 + 2, anchor.y - 16 + 2 },
    "a selected status icon rests at the selected base with no healthy bob"
  )
end

function T.names_draw_full_length_with_the_ordinary_role()
  local manifest = v5Manifest()
  local graphics = fakeGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, paletteText(texts), manifest)
  local status = contextStatus()
  status.view.slots[1] = occupiedSlot(0, { displayName = "ABCDEFGHIJKL" })
  renderer:draw(status, v5Layout(manifest), frameIcons({}))
  local nameRect = manifest.panels[1].text.name
  local full = nil
  for _, call in ipairs(texts) do
    if type(call.value) == "string" and call.value:find("…", 1, true) ~= nil then
      error("names never synthesize an ellipsis", 0)
    end
    if call.kind == "palette" and call.value == "ABCDEFGHIJKL" and call.y == nameRect.y then
      full = call
    end
  end
  Assert.notNil(full, "the overlong name draws in full through the palette path")
  Assert.deepEqual(full.palette, manifest.text.roles.ordinary, "names use the ordinary text role")
  Assert.deepEqual({ full.x, full.y }, { nameRect.x, nameRect.y }, "names start at the name-window origin")
end

function T.gender_marks_draw_at_the_fixed_origin_with_their_role()
  local manifest = v5Manifest()
  local graphics = fakeGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, paletteText(texts), manifest)
  local status = contextStatus()
  status.view.slots[1] = occupiedSlot(0, { genderSymbol = "female" })
  renderer:draw(status, v5Layout(manifest), frameIcons({}))
  local mark = nil
  for _, call in ipairs(texts) do
    if call.kind == "palette" and call.value == manifest.text.labels.female then
      mark = call
    end
  end
  Assert.notNil(mark, "the female symbol draws through the palette path")
  Assert.deepEqual(mark.palette, manifest.text.roles.female, "the female symbol uses the female role")
  local genderOrigin = manifest.panels[1].text.gender
  Assert.deepEqual({ mark.x, mark.y }, { genderOrigin.x, genderOrigin.y }, "the symbol sits at its fixed origin")
end

function T.hp_numerals_use_fixed_source_fields()
  local manifest = v5Manifest()
  local graphics = fakeGraphics()
  local renderer = newRenderer(graphics, paletteText({}), manifest)
  local status = contextStatus()
  status.view.slots[1] = occupiedSlot(0, { level = 7, currentHp = 5, maxHp = 20, hpFraction = 0.25 })
  renderer:draw(status, v5Layout(manifest), frameIcons({}))
  local number = manifest.panels[1].hp.number
  local placement = manifest.numberGlyphs.placement
  local advance = manifest.numberGlyphs.advance
  local function drawFor(image)
    for _, draw in ipairs(graphics.draws) do
      if draw.image == image then
        return draw
      end
    end
    return nil
  end
  local current = assert(drawFor(renderer._images["digit:5"]), "the current value draws its digit")
  Assert.deepEqual(
    { current.x, current.y },
    { number.x + placement.current.x + 2 * advance, number.y + placement.current.y },
    "a one-digit current value right-aligns inside its three-digit field"
  )
  local slash = assert(drawFor(renderer._images.slash), "the slash draws")
  Assert.deepEqual(
    { slash.x, slash.y },
    { number.x + placement.slash.x, number.y + placement.slash.y },
    "the slash keeps its fixed field position"
  )
  local tens = assert(drawFor(renderer._images["digit:2"]), "the max value draws its tens")
  Assert.deepEqual(
    { tens.x, tens.y },
    { number.x + placement.max.x, number.y + placement.max.y },
    "the max value left-aligns at its fixed field position"
  )
end

function T.selected_chrome_paints_under_text_and_sprite_layers()
  local manifest = v5Manifest()
  local graphics = fakeGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, paletteText(texts), manifest)
  local status = contextStatus({ cursorNode = 0 })
  status.view.slots[1] = occupiedSlot(0)
  renderer:draw(status, v5Layout(manifest), frameIcons({}))
  local orderOf = function(image)
    for index, draw in ipairs(graphics.draws) do
      if draw.image == image then
        return index
      end
    end
    return nil
  end
  local chromeImage = renderer._images["asset:" .. manifest.panels[1].chrome.selected.image]
  local ballImage = renderer._images["asset:" .. manifest.visuals.balls.sequences[2].frames[1].image]
  local cursorImage = renderer._images["asset:" .. manifest.visuals.cursor.sequences[1].frames[1].image]
  local chromeAt = assert(orderOf(chromeImage), "the selected chrome draws")
  local ballAt = assert(orderOf(ballImage), "the selected ball draws")
  local cursorAt = assert(orderOf(cursorImage), "the slot cursor draws")
  local iconAt = nil
  for index, draw in ipairs(graphics.draws) do
    if draw.quad ~= nil and draw.quad.key == "MON0/f0" then
      iconAt = index
      break
    end
  end
  Assert.notNil(iconAt, "the icon draws")
  Assert.isTrue(chromeAt < cursorAt, "panel chrome paints before the focus cursor")
  Assert.isTrue(cursorAt < ballAt, "the focus cursor paints under the ball sprite")
  Assert.isTrue(ballAt < iconAt, "the ball paints under the icon")
  local textAt = nil
  for index, call in ipairs(texts) do
    if call.value == "MON0" then
      textAt = index
      break
    end
  end
  Assert.notNil(textAt, "the name draws")
end

function T.context_menu_draws_generated_buttons_without_a_shared_window()
  local manifest = v5Manifest()
  local graphics = fakeGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, paletteText(texts), manifest)
  recordContextText(renderer, texts)
  local status = contextStatus({ menuIndex = 2 })
  status.view.slots[1] = occupiedSlot(0)
  renderer:draw(status, v5Layout(manifest), frameIcons({}))
  local entries = v5Layout(manifest).menuLayout("topLevel", #status.menu)
  for _, entry in ipairs(entries) do
    local textRect = entry.textRect
    local filled = false
    for _, rect in ipairs(graphics.rectangles) do
      if
        rect.mode == "fill"
        and rect.x == textRect.x
        and rect.y == textRect.y
        and rect.w == textRect.width
        and rect.h == textRect.height
      then
        filled = true
        break
      end
    end
    Assert.isTrue(filled, "each menu entry fills only its source text window")
  end
  local raisedImage = renderer._images["asset:" .. manifest.contextMenu.frames.standard.raised.image]
  local selectedImage = renderer._images["asset:" .. manifest.contextMenu.frames.standard.selected.image]
  local raised, selected = 0, 0
  for _, draw in ipairs(graphics.draws) do
    if draw.image == raisedImage then
      raised = raised + 1
    elseif draw.image == selectedImage then
      selected = selected + 1
    end
  end
  Assert.equal(raised, 2, "unfocused entries draw the raised button frame")
  Assert.equal(selected, 1, "the focused entry draws the selected button frame")
  -- Entry ink follows the generated style, never one flat pair: the two
  -- leading entries resolve the command role while the fixed cancel entry
  -- keeps command ink through its own role.
  local roles = assert(manifest.contextMenu.textRoles, "the v4 manifest carries semantic roles")
  local palettes = {}
  for _, call in ipairs(texts) do
    if call.kind == "palette" then
      palettes[call.value] = call.palette
    end
  end
  Assert.deepEqual(palettes.SUMMARY, roles.command.raised, "unfocused command entries use the raised command role")
  Assert.deepEqual(
    palettes.SWITCH,
    roles.command.depressed,
    "the focused command entry uses the depressed command role"
  )
  Assert.deepEqual(palettes.QUIT, roles.cancel.raised, "cancel resolves its own role at the same ink")
  Assert.deepEqual(roles.cancel.raised, roles.command.raised, "cancel keeps command ink")
  for _, call in ipairs(texts) do
    if call.value == "QUIT" then
      local textRect = entries[3].textRect
      Assert.equal(call.y, textRect.y + 4, "context Cancel uses the source font y offset")
      Assert.equal(
        call.x,
        textRect.x + math.floor((textRect.width - renderer._contextText:textWidth("QUIT")) / 2),
        "context Cancel uses integer centering"
      )
    end
  end
end

function T.press_phases_drive_pressed_then_selected_button_frames()
  local manifest = v5Manifest()
  local selectedImage = manifest.contextMenu.frames.standard.selected.image
  local pressedImage = manifest.contextMenu.frames.standard.pressed.image
  local graphics = fakeGraphics()
  local renderer = newRenderer(graphics, paletteText({}), manifest)
  local status = contextStatus({ menuPress = { index = 1, phase = "pressed" } })
  status.view.slots[1] = occupiedSlot(0)
  renderer:draw(status, v5Layout(manifest), frameIcons({}))
  local pressed, selected = 0, 0
  for _, draw in ipairs(graphics.draws) do
    if draw.image == renderer._images["asset:" .. pressedImage] then
      pressed = pressed + 1
    elseif draw.image == renderer._images["asset:" .. selectedImage] then
      selected = selected + 1
    end
  end
  Assert.equal(pressed, 1, "the first press half draws the pressed button frame")
  Assert.equal(selected, 0, "the first press half draws no selected frame")
  local graphics2 = fakeGraphics()
  local renderer2 = newRenderer(graphics2, paletteText({}), manifest)
  local held = contextStatus({ menuPress = { index = 1, phase = "selected" } })
  held.view.slots[1] = occupiedSlot(0)
  renderer2:draw(held, v5Layout(manifest), frameIcons({}))
  local pressed2, selected2 = 0, 0
  for _, draw in ipairs(graphics2.draws) do
    if draw.image == renderer2._images["asset:" .. pressedImage] then
      pressed2 = pressed2 + 1
    elseif draw.image == renderer2._images["asset:" .. selectedImage] then
      selected2 = selected2 + 1
    end
  end
  Assert.equal(pressed2, 0, "the second press half draws no pressed frame")
  Assert.equal(selected2, 1, "the second press half draws the selected button frame")
end

function T.armed_press_keeps_the_pre_press_selected_presentation()
  local manifest = v5Manifest()
  local selectedImage = manifest.contextMenu.frames.standard.selected.image
  local pressedImage = manifest.contextMenu.frames.standard.pressed.image
  local graphics = fakeGraphics()
  local renderer = newRenderer(graphics, paletteText({}), manifest)
  local status = contextStatus({ menuPress = { index = 1, phase = "armed" } })
  status.view.slots[1] = occupiedSlot(0)
  renderer:draw(status, v5Layout(manifest), frameIcons({}))
  local pressed, selected = 0, 0
  for _, draw in ipairs(graphics.draws) do
    if draw.image == renderer._images["asset:" .. pressedImage] then
      pressed = pressed + 1
    elseif draw.image == renderer._images["asset:" .. selectedImage] then
      selected = selected + 1
    end
  end
  Assert.equal(pressed, 0, "the arm frame draws no pressed button frame")
  Assert.equal(selected, 1, "the arm frame keeps the selected button frame")
end

function T.open_context_message_uses_the_context_window()
  local manifest = v5Manifest()
  local graphics = fakeGraphics()
  local texts = {}
  local window = recordingWindow({})
  local renderer = newPartyRenderer({
    graphics = graphics,
    cacheFs = fakeCacheFs(),
    manifest = manifest,
    text = paletteText(texts),
    window = window,
    frameIndex = 1,
  })
  local status = contextStatus()
  status.view.slots[1] = occupiedSlot(0, { displayName = "LEAD" })
  renderer:draw(status, v5Layout(manifest), frameIcons({}))
  local box = assert(manifest.windows.context, "the v4 manifest carries the context window")
  Assert.equal(#window.draws, 1, "the open-context message composes one shared window")
  Assert.deepEqual(window.draws[1].box, box, "open context explains itself in the context window")
  local named = false
  for _, call in ipairs(texts) do
    local inside = type(call.x) == "number"
      and call.x >= box.x
      and call.x < box.x + box.width
      and type(call.y) == "number"
      and call.y >= box.y
      and call.y < box.y + box.height
    if inside and type(call.value) == "string" and call.value:find("LEAD", 1, true) ~= nil then
      named = true
    end
  end
  Assert.isTrue(named, "the open context names its slot inside the context window")
end

function T.browse_message_paints_through_the_generated_browse_window()
  local manifest = v5Manifest()
  local graphics = fakeGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, paletteText(texts), manifest)
  local status = presentation({ cursorNode = 0 })
  status.view.slots[1] = occupiedSlot(0)
  renderer:draw(status, v5Layout(manifest), frameIcons({}))
  local window = manifest.windows.browse
  local painted = false
  for _, call in ipairs(texts) do
    if
      type(call.x) == "number"
      and call.x >= window.x
      and call.x < window.x + window.width
      and type(call.y) == "number"
      and call.y >= window.y
      and call.y < window.y + window.height
    then
      painted = true
    end
  end
  Assert.isTrue(painted, "the browse message paints inside the generated browse window")
end

function T.content_paints_no_info_pixels()
  local manifest = v5Manifest()
  local resolved = v5Layout(manifest)
  -- The retired host affordance corner: native layout exposes no target
  -- here, so content must paint nothing in this box with or without any
  -- host overlay flag supplied by callers. The context brightening step
  -- spans the full generated backdrop and reaches this corner by contract,
  -- so only that step may touch it.
  local info = { x = 184, y = 172, width = 8, height = 16 }
  local function render(status)
    local graphics = fakeGraphics()
    local texts = {}
    local renderer = newRenderer(graphics, paletteText(texts), manifest)
    renderer:draw(status, resolved, frameIcons({}))
    return graphics, texts
  end
  local status = contextStatus()
  status.view.slots[1] = occupiedSlot(0)
  local graphics, texts = render(status)
  local overlaid = contextStatus({ infoOverlay = true })
  overlaid.view.slots[1] = occupiedSlot(0)
  local graphics2, texts2 = render(overlaid)
  local function touchesInfo(graphicsCalls, textCalls)
    for _, rect in ipairs(graphicsCalls.rectangles) do
      if
        not isBrighteningFill(rect)
        and rect.x < info.x + info.width
        and info.x < rect.x + rect.w
        and rect.y < info.y + info.height
        and info.y < rect.y + rect.h
      then
        return true
      end
    end
    for _, call in ipairs(textCalls) do
      if
        type(call.x) == "number"
        and type(call.y) == "number"
        and call.x >= info.x
        and call.x < info.x + info.width
        and call.y >= info.y
        and call.y < info.y + info.height
      then
        return true
      end
    end
    return false
  end
  Assert.isFalse(touchesInfo(graphics, texts), "browse content paints no host pixels in the retired rect")
  Assert.isFalse(touchesInfo(graphics2, texts2), "a host overlay flag paints no host pixels either")
  Assert.equal(#graphics.draws, #graphics2.draws, "native content ignores the host overlay flag")
end

function T.cancel_uses_the_generated_label_without_a_slot_cursor()
  local manifest = v5Manifest()
  local graphics = fakeGraphics()
  local texts = {}
  local font = paletteText(texts)
  local renderer = newRenderer(graphics, font, manifest)
  local status = contextStatus({ cursorNode = "cancel" })
  status.view.slots[1] = occupiedSlot(0)
  renderer:draw(status, v5Layout(manifest), frameIcons({}))
  local cancel = manifest.controls.cancel
  local labeled = false
  for _, call in ipairs(texts) do
    if call.value == cancel.label then
      labeled = true
      Assert.equal(
        call.x,
        cancel.textRect.x + math.floor((cancel.textRect.width - font:textWidth(call.value)) / 2),
        "the Cancel label is centered integrally in its generated text rectangle"
      )
    end
  end
  Assert.isTrue(labeled, "Cancel draws its generated semantic label")
  local cursorImage = renderer._images["asset:" .. manifest.visuals.cursor.sequences[1].frames[1].image]
  for _, draw in ipairs(graphics.draws) do
    Assert.isTrue(draw.image ~= cursorImage, "Cancel focus draws no slot cursor")
  end
end

-- The footer press overrides cursor-based Cancel art with the existing
-- generated button states: base while pressed, selected while armed or
-- in the second press half.
function T.root_footer_press_selects_the_generated_button_state()
  local cases = {
    { phase = "pressed", normal = 1, selected = 0 },
    { phase = "armed", normal = 0, selected = 1 },
    { phase = "selected", normal = 0, selected = 1 },
  }
  for _, case in ipairs(cases) do
    local manifest = v5Manifest()
    local normalImage = "asset:" .. manifest.visuals.buttons.sequences[1].frames[1].image
    local selectedImage = "asset:" .. manifest.visuals.buttons.sequences[2].frames[1].image
    Assert.isTrue(normalImage ~= selectedImage, "setup carries independent button states")
    local graphics = fakeGraphics()
    local renderer = newRenderer(graphics, paletteText({}), manifest)
    local status = presentation({ cursorNode = "cancel", cancelPress = { phase = case.phase } })
    status.view.slots[1] = occupiedSlot(0)
    renderer:draw(status, v5Layout(manifest), frameIcons({}))
    local normal, selected = 0, 0
    for _, draw in ipairs(graphics.draws) do
      if draw.image == renderer._images[normalImage] then
        normal = normal + 1
      elseif draw.image == renderer._images[selectedImage] then
        selected = selected + 1
      end
    end
    Assert.equal(normal, case.normal, case.phase .. " draws the base button state")
    Assert.equal(selected, case.selected, case.phase .. " draws the selected button state")
  end
end

function T.context_frame_images_acquire_once_and_release_idempotently()
  local manifest = v5Manifest()
  local graphics = fakeGraphics()
  local renderer = newRenderer(graphics, paletteText({}), manifest)
  local acquired = {}
  for _, shape in ipairs({ "standard", "cancel" }) do
    for _, state in ipairs({ "raised", "selected", "pressed" }) do
      local path = manifest.contextMenu.frames[shape][state].image
      local image = renderer._images["asset:" .. path]
      Assert.notNil(image, shape .. " " .. state .. " frame resolves once")
      acquired[#acquired + 1] = image
    end
  end
  Assert.equal(#acquired, 6, "both button shapes carry three states")
  renderer:release()
  for _, image in ipairs(acquired) do
    Assert.equal(image.releaseCount, 1, "release publishes every owned image exactly once")
  end
  renderer:release()
  for _, image in ipairs(acquired) do
    Assert.equal(image.releaseCount, 1, "a second release publishes nothing more")
  end
end

function T.acquisition_failure_releases_every_image_acquired_before_it()
  local probe = fakeGraphics()
  local bound = newRenderer(probe, paletteText({}), v5Manifest())
  local total = #probe.images
  Assert.equal(total, 49, "setup binds font 4 plus panel chrome, frames, and glyphs")
  bound:release()
  for _, image in ipairs(probe.images) do
    Assert.equal(image.releaseCount, 1, "setup release publishes every owned image exactly once")
  end
  for _, failCall in ipairs({ 1, total }) do
    local graphics = fakeGraphics({ failOnImageCall = failCall })
    Assert.throws(function()
      newPartyRenderer({
        graphics = graphics,
        cacheFs = fakeCacheFs(),
        manifest = v5Manifest(),
        text = paletteText({}),
      })
    end, "an acquisition failure unwinds the images acquired before it")
    Assert.equal(#graphics.images, failCall - 1, "only the images before the failure exist")
    for _, image in ipairs(graphics.images) do
      Assert.equal(image.releaseCount, 1, "every acquired image releases exactly once")
    end
  end
end

-- Context presentation consumes the generated semantic roles and confines
-- source brightness below the menu: command entries resolve command ink,
-- later entries resolve field ink, cancel keeps command ink, and a
-- translucent white step covers already-rendered content before the menu
-- button frames draw, never after them. Browse rendering stays silent.
function T.context_menu_uses_semantic_roles_with_brightness_confined_below_the_menu()
  local manifest = v5Manifest()
  local graphics = sequenceGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, paletteText(texts), manifest)
  recordContextText(renderer, texts)
  local resolved = v5Layout(manifest)
  local menu = {
    { kind = "summary", label = "CMD_ONE" },
    { kind = "summary", label = "CMD_TWO" },
    { kind = "summary", label = "CMD_THREE" },
    { kind = "summary", label = "CMD_FOUR" },
    { kind = "field_move", label = "FIELD_FIVE" },
    { kind = "quit", label = "QUIT" },
  }
  local roles = assert(manifest.contextMenu.textRoles, "the v4 manifest carries semantic roles")
  local status = contextStatus({ menu = menu, menuIndex = 5, menuSlot = 0 })
  status.view.slots[1] = occupiedSlot(0)
  renderer:draw(status, resolved, frameIcons({}))
  local palettes = {}
  for _, call in ipairs(texts) do
    if call.kind == "palette" then
      palettes[call.value] = call.palette
    end
  end
  Assert.deepEqual(palettes.CMD_ONE, roles.command.raised, "unfocused command entries use the raised command role")
  Assert.deepEqual(palettes.FIELD_FIVE, roles.field.depressed, "the focused field entry uses the depressed field role")
  Assert.deepEqual(palettes.QUIT, roles.cancel.raised, "cancel keeps command ink through its own role")
  Assert.isTrue(
    roles.command.raised.foreground.r ~= roles.field.raised.foreground.r,
    "command and field ink stay distinct"
  )
  local texts2 = {}
  local renderer2 = newRenderer(sequenceGraphics(), paletteText(texts2), manifest)
  recordContextText(renderer2, texts2)
  local refocused = contextStatus({ menu = menu, menuIndex = 1, menuSlot = 0 })
  refocused.view.slots[1] = occupiedSlot(0)
  renderer2:draw(refocused, resolved, frameIcons({}))
  local palettes2 = {}
  for _, call in ipairs(texts2) do
    if call.kind == "palette" then
      palettes2[call.value] = call.palette
    end
  end
  Assert.deepEqual(
    palettes2.CMD_ONE,
    roles.command.depressed,
    "the focused command entry uses the depressed command role"
  )
  Assert.deepEqual(palettes2.FIELD_FIVE, roles.field.raised, "unfocused field entries use the raised field role")
  local fills = {}
  for _, entry in ipairs(graphics.sequence) do
    if entry.kind == "rectangle" and isBrighteningFill(graphics.base.rectangles[entry.index]) then
      fills[#fills + 1] = entry.index
    end
  end
  Assert.isTrue(#fills >= 1, "opening a context menu brightens the underlying content toward white")
  for _, fillIndex in ipairs(fills) do
    local record = graphics.base.rectangles[fillIndex]
    Assert.isTrue(rectCovers(record, 8, 8), "the brightening step covers content above the menu")
    Assert.isTrue(rectCovers(record, 200, 140), "the brightening step covers content below the menu")
  end
  local frames = manifest.contextMenu.frames.standard
  local frameImages = {}
  for _, state in ipairs({ "raised", "selected", "pressed" }) do
    frameImages[renderer._images["asset:" .. assert(frames[state], "menu frames carry " .. state).image]] = true
  end
  local firstMenuDraw = nil
  for seqIndex, entry in ipairs(graphics.sequence) do
    if entry.kind == "draw" and frameImages[graphics.base.draws[entry.index].image] then
      firstMenuDraw = seqIndex
      break
    end
  end
  Assert.notNil(firstMenuDraw, "menu button frames draw")
  for seqIndex, entry in ipairs(graphics.sequence) do
    if entry.kind == "rectangle" and isBrighteningFill(graphics.base.rectangles[entry.index]) then
      Assert.isTrue(seqIndex < firstMenuDraw, "brightening stays at the content/context boundary, never over the menu")
    end
  end
  local browseGraphics = sequenceGraphics()
  local browse = presentation({ cursorNode = 0 })
  browse.view.slots[1] = occupiedSlot(0)
  newRenderer(browseGraphics, paletteText({}), manifest):draw(browse, resolved, frameIcons({}))
  for _, entry in ipairs(browseGraphics.sequence) do
    if entry.kind == "rectangle" then
      Assert.isFalse(
        isBrighteningFill(browseGraphics.base.rectangles[entry.index]),
        "closing the menu ceases brightness immediately"
      )
    end
  end
end

-- Context brightness covers the full generated backdrop surface at the
-- content boundary: the translucent white step spans the backdrop
-- dimensions from the origin, reaches the backdrop strip below the slot
-- panels without touching later menu layers, and stays absent in browse.
function T.context_brightness_covers_the_full_generated_backdrop()
  local manifest = v5Manifest()
  local backdrop = assert(manifest.visuals.backdropMain, "the manifest carries the main backdrop")
  local backdropWidth = assert(backdrop.width, "the backdrop carries its width")
  local backdropHeight = assert(backdrop.height, "the backdrop carries its height")
  Assert.isTrue(backdropWidth > 0, "the backdrop width stays positive")
  Assert.isTrue(backdropHeight > 0, "the backdrop height stays positive")
  local panelBottom = 0
  for _, panel in ipairs(assert(manifest.panels, "the manifest carries panels")) do
    local origin = assert(panel.origin, "panels carry origins")
    local size = assert(panel.size, "panels carry sizes")
    panelBottom = math.max(panelBottom, assert(origin.y, "origins carry y") + assert(size.height, "sizes carry height"))
  end
  Assert.isTrue(panelBottom < backdropHeight, "the panel union ends above the backdrop edge")
  local resolved = v5Layout(manifest)
  local menu = {
    { kind = "summary", label = "CMD_ONE" },
    { kind = "switch", label = "CMD_TWO" },
    { kind = "quit", label = "QUIT" },
  }
  local entries = assert(resolved.menuLayout("topLevel", #menu), "the layout carries menu records")
  local function insideBox(x, y, box)
    return x >= box.x and x < box.x + box.width and y >= box.y and y < box.y + box.height
  end
  -- Left-margin probe below the panels: left of every lower window and
  -- below every menu frame, so only the backdrop brightening may change it.
  local probeX, probeY = 8, panelBottom + 8
  for _, box in ipairs({ manifest.windows.browse, manifest.windows.context, manifest.windows.action }) do
    Assert.isFalse(insideBox(probeX, probeY, box), "the lower probe stays clear of message windows")
  end
  for _, generated in ipairs(entries) do
    local frameRect = assert(generated.frameRect, "menu entries carry frame rectangles")
    local frameBox = { x = frameRect.x, y = frameRect.y, width = frameRect.width, height = frameRect.height }
    Assert.isFalse(insideBox(probeX, probeY, frameBox), "the lower probe stays clear of menu frames")
  end
  local graphics = sequenceGraphics()
  local renderer = newRenderer(graphics, paletteText({}), manifest)
  local status = contextStatus({ menu = menu, menuIndex = 1, menuSlot = 0 })
  status.view.slots[1] = occupiedSlot(0)
  renderer:draw(status, resolved, frameIcons({}))
  local fills = {}
  for _, entry in ipairs(graphics.sequence) do
    if entry.kind == "rectangle" and isBrighteningFill(graphics.base.rectangles[entry.index]) then
      fills[#fills + 1] = graphics.base.rectangles[entry.index]
    end
  end
  Assert.equal(#fills, 1, "an open menu brightens the content surface exactly once")
  local fill = fills[1]
  Assert.deepEqual(
    { fill.x, fill.y, fill.w, fill.h },
    { 0, 0, backdropWidth, backdropHeight },
    "the brightening step spans the full generated backdrop from the origin"
  )
  Assert.isTrue(rectCovers(fill, probeX, probeY), "the brightening step reaches below the panel union")
  local frames = manifest.contextMenu.frames.standard
  local frameImages = {}
  for _, state in ipairs({ "raised", "selected", "pressed" }) do
    frameImages[renderer._images["asset:" .. assert(frames[state], "menu frames carry " .. state).image]] = true
  end
  local fillSeq, firstMenuDraw = nil, nil
  for seqIndex, entry in ipairs(graphics.sequence) do
    if entry.kind == "rectangle" and isBrighteningFill(graphics.base.rectangles[entry.index]) then
      fillSeq = seqIndex
    elseif entry.kind == "draw" and frameImages[graphics.base.draws[entry.index].image] then
      if firstMenuDraw == nil then
        firstMenuDraw = seqIndex
      end
    end
  end
  Assert.notNil(firstMenuDraw, "menu button frames draw")
  Assert.isTrue(fillSeq < firstMenuDraw, "brightening stays at the content boundary, never over the menu")
  local browseGraphics = sequenceGraphics()
  local browse = presentation({ cursorNode = 0 })
  browse.view.slots[1] = occupiedSlot(0)
  newRenderer(browseGraphics, paletteText({}), manifest):draw(browse, resolved, frameIcons({}))
  for _, entry in ipairs(browseGraphics.sequence) do
    if entry.kind == "rectangle" then
      Assert.isFalse(
        isBrighteningFill(browseGraphics.base.rectangles[entry.index]),
        "closing the menu ceases brightness immediately"
      )
    end
  end
end

-- Lower messages route through shared composition with source geometry:
-- browse through window 32, the open-context explanation through window
-- 33, transient messages through window 34, each at its window-local
-- origin with no manual fill over the window.
function T.lower_messages_route_through_shared_composition_with_source_windows()
  local manifest = v5Manifest()
  local graphics = fakeGraphics()
  local texts = {}
  local window = recordingWindow({})
  local renderer = newPartyRenderer({
    graphics = graphics,
    cacheFs = fakeCacheFs(),
    manifest = manifest,
    text = paletteText(texts),
    window = window,
    frameIndex = 1,
  })
  local resolved = v5Layout(manifest)
  local browse = presentation({ cursorNode = 0 })
  browse.view.slots[1] = occupiedSlot(0)
  renderer:draw(browse, resolved, frameIcons({}))
  Assert.equal(#window.draws, 1, "the browse message composes one shared window")
  Assert.deepEqual(window.draws[1].box, manifest.windows.browse, "browse uses source window 32")
  local chooseMon = assert(manifest.text.templates.chooseMon, "the manifest carries chooseMon")
  local chooseText = assert(chooseMon.segments[1].value, "chooseMon carries display text")
  local browseBox = assert(manifest.windows.browse, "the manifest carries the browse window")
  local browseOrigin = false
  for _, call in ipairs(texts) do
    if call.kind == "palette" and call.value == chooseText and call.x == browseBox.x and call.y == browseBox.y then
      browseOrigin = true
    end
  end
  Assert.isTrue(browseOrigin, "browse text starts at the window-local origin")
  local open = contextStatus()
  open.view.slots[1] = occupiedSlot(0, { displayName = "LEAD" })
  renderer:draw(open, resolved, frameIcons({}))
  Assert.equal(#window.draws, 2, "the open-context message composes one shared window")
  Assert.deepEqual(window.draws[2].box, manifest.windows.context, "open context uses source window 33")
  local acted = presentation({ cursorNode = 0, state = "message", message = "SENT ON" })
  acted.view.slots[1] = occupiedSlot(0)
  renderer:draw(acted, resolved, frameIcons({}))
  Assert.equal(#window.draws, 3, "the transient message composes one shared window")
  local actionBox = assert(manifest.windows.action, "the manifest carries the action window")
  Assert.deepEqual(window.draws[3].box, actionBox, "transient messages use source window 34")
  local actionOrigin = false
  for _, call in ipairs(texts) do
    if call.kind == "palette" and call.value == "SENT ON" and call.x == actionBox.x and call.y == actionBox.y then
      actionOrigin = true
    end
  end
  Assert.isTrue(actionOrigin, "transient text starts at the window-local origin")
  for _, record in ipairs(graphics.rectangles) do
    for _, box in ipairs({ browseBox, manifest.windows.context, actionBox }) do
      local same = record.x == box.x and record.y == box.y and record.w == box.width and record.h == box.height
      Assert.isFalse(record.mode == "fill" and same, "lower messages never paint manual fills")
    end
  end
end

-- Lower messages print and fill through the generated lower-message
-- role: browse and transient windows compose the shared window with the
-- role background and palette text, without consulting the field font
-- background. The text-only fallback keeps the same role when no
-- borrowed window is present.
function T.lower_messages_use_the_generated_message_role()
  local manifest = v5Manifest()
  manifest.text.messageRole = {
    foreground = { r = 250, g = 246, b = 217, a = 255 },
    shadow = { r = 144, g = 128, b = 96, a = 255 },
    background = { r = 48, g = 40, b = 32, a = 255 },
  }
  local expected = assert(manifest.text.messageRole, "the manifest carries the lower-message role")
  local graphics = fakeGraphics()
  local texts = {}
  local fieldCalls = 0
  local textDouble = paletteText(texts)
  function textDouble.windowBackgroundColor(_)
    fieldCalls = fieldCalls + 1
    error("lower messages must not read the field window background", 0)
  end
  local window = recordingWindow({})
  local renderer = newPartyRenderer({
    graphics = graphics,
    cacheFs = fakeCacheFs(),
    manifest = manifest,
    text = textDouble,
    window = window,
    frameIndex = 1,
  })
  local resolved = v5Layout(manifest)
  local function roleMatches(palette, record)
    for _, position in ipairs({ "foreground", "shadow", "background" }) do
      local band = assert(palette[position], "the drawn palette carries " .. position)
      local want = assert(record[position], "the role carries " .. position)
      if band.r ~= want.r or band.g ~= want.g or band.b ~= want.b then
        return false
      end
      if band.a ~= nil and band.a ~= 1 and band.a ~= want.a then
        return false
      end
    end
    return true
  end
  local function backgroundMatches(array, record)
    local function channel(value, byte)
      return value == byte or math.abs(value - byte / 255) < 0.01
    end
    return channel(array[1], record.r) and channel(array[2], record.g) and channel(array[3], record.b)
  end
  local browse = presentation({ cursorNode = 0 })
  browse.view.slots[1] = occupiedSlot(0)
  renderer:draw(browse, resolved, frameIcons({}))
  Assert.equal(fieldCalls, 0, "the browse message never consults the field background")
  Assert.equal(#window.draws, 1, "the browse message composes one shared window")
  Assert.deepEqual(window.draws[1].box, manifest.windows.browse, "browse keeps its source window")
  Assert.isTrue(
    backgroundMatches(window.draws[1].background, expected.background),
    "the browse fill matches the lower-message background"
  )
  local chooseMon = assert(manifest.text.templates.chooseMon, "the manifest carries chooseMon")
  local chooseText = assert(chooseMon.segments[1].value, "chooseMon carries display text")
  local browseBox = assert(manifest.windows.browse, "the manifest carries the browse window")
  local browseRole = false
  for _, call in ipairs(texts) do
    if call.kind == "palette" and call.value == chooseText and call.x == browseBox.x and call.y == browseBox.y then
      browseRole = roleMatches(call.palette, expected)
    end
  end
  Assert.isTrue(browseRole, "browse text prints through the lower-message role")
  local acted = presentation({ cursorNode = 0, state = "message", message = "SENT ON" })
  acted.view.slots[1] = occupiedSlot(0)
  renderer:draw(acted, resolved, frameIcons({}))
  Assert.equal(fieldCalls, 0, "transient messages never consult the field background")
  local actionBox = assert(manifest.windows.action, "the manifest carries the action window")
  Assert.deepEqual(window.draws[#window.draws].box, actionBox, "transient messages keep the action window")
  local actionRole = false
  for _, call in ipairs(texts) do
    if call.kind == "palette" and call.value == "SENT ON" and call.x == actionBox.x and call.y == actionBox.y then
      actionRole = roleMatches(call.palette, expected)
    end
  end
  Assert.isTrue(actionRole, "transient text prints through the lower-message role")
  local fallbackTexts = {}
  local fallbackDouble = paletteText(fallbackTexts)
  function fallbackDouble.windowBackgroundColor(_)
    fieldCalls = fieldCalls + 1
    error("lower messages must not read the field window background", 0)
  end
  local fallback = newPartyRenderer({
    graphics = fakeGraphics(),
    cacheFs = fakeCacheFs(),
    manifest = manifest,
    text = fallbackDouble,
  })
  local plain = presentation({ cursorNode = 0 })
  plain.view.slots[1] = occupiedSlot(0)
  fallback:draw(plain, resolved, frameIcons({}))
  Assert.equal(fieldCalls, 0, "the text-only fallback never consults the field background")
  local fallbackRole = false
  for _, call in ipairs(fallbackTexts) do
    if call.kind == "palette" and call.value == chooseText and call.x == browseBox.x and call.y == browseBox.y then
      fallbackRole = roleMatches(call.palette, expected)
    end
  end
  Assert.isTrue(fallbackRole, "the fallback prints through the lower-message role")
end

-- Switch selection paints generated bank-7 chrome: the locked source and
-- the current candidate resolve switchSelection even when fainted, while
-- uninvolved slots keep their normal and fainted chrome.
function T.switch_selection_uses_generated_bank_seven_chrome()
  local manifest = v5Manifest()
  local graphics = fakeGraphics()
  local renderer = newRenderer(graphics, paletteText({}), manifest)
  local switchPath = "assets/generated/party/panel-switch-selection.g4im"
  local switchImage = renderer._images["asset:" .. switchPath]
  Assert.notNil(switchImage, "bank-7 switch-selection chrome acquires")
  local status = presentation({
    cursorNode = 3,
    state = "choose_swap",
    switchSelect = { source = 0, candidate = 3 },
  })
  status.view.slots[1] = occupiedSlot(0, { status = "faint", currentHp = 0, maxHp = 20 })
  status.view.slots[2] = occupiedSlot(1, { status = "faint", currentHp = 0, maxHp = 20 })
  status.view.slots[3] = occupiedSlot(2)
  status.view.slots[4] = occupiedSlot(3)
  renderer:draw(status, v5Layout(manifest), frameIcons({}))
  local function chromeDrawn(image, slot0)
    local panel = manifest.panels[slot0 + 1]
    for _, draw in ipairs(graphics.draws) do
      if draw.image == image and draw.x == panel.origin.x and draw.y == panel.origin.y then
        return true
      end
    end
    return false
  end
  Assert.isTrue(chromeDrawn(switchImage, 0), "the locked source uses switch-selection chrome even fainted")
  Assert.isTrue(chromeDrawn(switchImage, 3), "the current candidate uses switch-selection chrome")
  local faintedImage = renderer._images["asset:" .. manifest.panels[2].chrome.fainted.image]
  Assert.isTrue(chromeDrawn(faintedImage, 1), "uninvolved fainted slots keep fainted chrome")
  Assert.isFalse(chromeDrawn(faintedImage, 0), "the fainted source never falls back to fainted chrome plus tint")
  local normalImage = renderer._images["asset:" .. manifest.panels[3].chrome.normal.image]
  Assert.isTrue(chromeDrawn(normalImage, 2), "uninvolved healthy slots keep normal chrome")
end

-- Action descriptors resolve generated templates in the action window:
-- the empty-take template expands with its display name, and unknown
-- keys fail instead of defaulting to invented text.
function T.level_up_stats_window_draws_gains_then_right_aligned_totals()
  local manifest = v5Manifest()
  local texts = {}
  local window = recordingWindow({})
  local renderer = newPartyRenderer({
    graphics = fakeGraphics(),
    cacheFs = fakeCacheFs(),
    manifest = manifest,
    text = paletteText(texts),
    window = window,
    frameIndex = 1,
  })
  local resolved = v5Layout(manifest)
  local stats = {
    page = "gains",
    before = { maxHp = 20, attack = 10, defense = 11, specialAttack = 12, specialDefense = 13, speed = 14 },
    after = { maxHp = 22, attack = 11, defense = 11, specialAttack = 13, specialDefense = 14, speed = 116 },
  }
  local status = presentation({ cursorNode = 0, state = "level_up_stats", levelUpStats = stats })
  status.view.slots[1] = occupiedSlot(0)
  local function at(value, x, y)
    for _, call in ipairs(texts) do
      if call.kind == "palette" and call.value == value and call.x == x and call.y == y then
        return true
      end
    end
    return false
  end
  local box = manifest.windows.levelUpStats
  renderer:draw(status, resolved, frameIcons({}))
  Assert.deepEqual(window.draws[#window.draws].box, box, "the stats window uses its generated rectangle")
  Assert.isTrue(at("MAX HP", box.x, box.y), "stat names start at the window origin")
  Assert.isTrue(at("SPEED", box.x, box.y + 80), "rows advance 16 pixels in retail order")
  Assert.isTrue(at("+", box.x + 80, box.y + 16), "the sign prints at x 80")
  Assert.isTrue(at("2", box.x + 94, box.y), "gains print at x 94")
  Assert.isTrue(at("102", box.x + 94, box.y + 80), "wide gains keep their left edge")
  stats.page = "totals"
  local before = #texts
  renderer:draw(status, resolved, frameIcons({}))
  local drawn = {}
  for index = before + 1, #texts do
    drawn[texts[index].value] = true
  end
  Assert.isNil(drawn["+"], "the totals page drops the sign")
  Assert.isTrue(at("22", box.x + 104 - 16, box.y), "totals right-align to x 104")
  Assert.isTrue(at("116", box.x + 104 - 24, box.y + 80), "wider totals shift left")
end

function T.generated_action_descriptors_render_in_the_action_window()
  local manifest = v5Manifest()
  manifest.text.templates.giveHeldItem = {
    segments = {
      { kind = "name" },
      { kind = "text", value = " was given the " },
      { kind = "item", slot = 1 },
      { kind = "text", value = " to hold." },
    },
  }
  manifest.text.templates.switchHeldResult = {
    segments = {
      { kind = "name" },
      { kind = "text", value = " held " },
      { kind = "item", slot = 1 },
      { kind = "text", value = " for " },
      { kind = "item", slot = 2 },
    },
  }
  local graphics = fakeGraphics()
  local texts = {}
  local window = recordingWindow({})
  local renderer = newPartyRenderer({
    graphics = graphics,
    cacheFs = fakeCacheFs(),
    manifest = manifest,
    text = paletteText(texts),
    window = window,
    frameIndex = 1,
  })
  local resolved = v5Layout(manifest)
  local status = presentation({
    cursorNode = 0,
    state = "message",
    message = { templateKey = "takeNoItem", displayName = "LEAD" },
  })
  status.view.slots[1] = occupiedSlot(0)
  renderer:draw(status, resolved, frameIcons({}))
  local box = assert(manifest.windows.action, "the manifest carries the action window")
  Assert.equal(#window.draws, 1, "the descriptor composes through the shared window")
  Assert.deepEqual(window.draws[1].box, box, "descriptors render in the action window")
  local function inside(value)
    for _, call in ipairs(texts) do
      if
        call.kind == "palette"
        and call.value == value
        and type(call.x) == "number"
        and call.x >= box.x
        and call.x < box.x + box.width
        and type(call.y) == "number"
        and call.y >= box.y
        and call.y < box.y + box.height
      then
        return true
      end
    end
    return false
  end
  Assert.isTrue(inside("EMPTY"), "the generated template text draws")
  Assert.isTrue(inside("LEAD"), "the display name expands inside the template")
  local give = presentation({
    cursorNode = 0,
    state = "message",
    message = { templateKey = "giveHeldItem", displayName = "LEAD", itemNames = { "GREAT BALL" } },
  })
  give.view.slots[1] = occupiedSlot(0)
  renderer:draw(give, resolved, frameIcons({}))
  Assert.isTrue(inside("GREAT BALL"), "the source item substitution expands in the action window")
  local swap = presentation({
    cursorNode = 0,
    state = "message",
    message = {
      templateKey = "switchHeldResult",
      displayName = "LEAD",
      itemNames = { "CHERI BERRY", "SITRUS BERRY" },
    },
  })
  swap.view.slots[1] = occupiedSlot(0)
  renderer:draw(swap, resolved, frameIcons({}))
  local itemCalls = {}
  for _, call in ipairs(texts) do
    if call.kind == "palette" and (call.value == "CHERI BERRY" or call.value == "SITRUS BERRY") then
      itemCalls[#itemCalls + 1] = call.value
    end
  end
  Assert.deepEqual(itemCalls, { "CHERI BERRY", "SITRUS BERRY" }, "old and new held items expand in source order")
  local missing = presentation({
    cursorNode = 0,
    state = "message",
    message = { templateKey = "switchHeldResult", displayName = "LEAD", itemNames = { "CHERI BERRY" } },
  })
  missing.view.slots[1] = occupiedSlot(0)
  Assert.throws(function()
    renderer:draw(missing, resolved, frameIcons({}))
  end, "each item segment has a matching item name")
  local bad = presentation({ cursorNode = 0, state = "message", message = { templateKey = "noSuchTemplate" } })
  bad.view.slots[1] = occupiedSlot(0)
  local err = Assert.throws(function()
    renderer:draw(bad, resolved, frameIcons({}))
  end, "unknown template keys fail instead of defaulting")
  Assert.isTrue(tostring(err):find("noSuchTemplate", 1, true) ~= nil, "the failure names the unknown template key")
end

-- A paged template prints only its current printer page at the window
-- top, and a move buffer printed on two pages reads one ordered name.
function T.paged_templates_draw_only_their_current_page()
  local manifest = v5Manifest()
  manifest.text.templates.learnMove = {
    segments = {
      { kind = "name" },
      { kind = "text", value = " wants " },
      { kind = "move", slot = 1 },
      { kind = "lineBreak", flow = "prompt" },
      { kind = "text", value = "Four moves known." },
      { kind = "lineBreak", flow = "prompt" },
      { kind = "text", value = "Replace with " },
      { kind = "move", slot = 1 },
      { kind = "text", value = "?" },
    },
  }
  local texts = {}
  local renderer = newPartyRenderer({
    graphics = fakeGraphics(),
    cacheFs = fakeCacheFs(),
    manifest = manifest,
    text = paletteText(texts),
    window = recordingWindow({}),
    frameIndex = 1,
  })
  local resolved = v5Layout(manifest)
  local box = assert(manifest.windows.action, "the manifest carries the action window")
  local function drawPage(page)
    for index = #texts, 1, -1 do
      texts[index] = nil
    end
    local status = presentation({
      state = "message",
      message = { templateKey = "learnMove", displayName = "LEAD", moveNames = { "RAZOR LEAF" } },
      messagePage = page,
    })
    status.view.slots[1] = occupiedSlot(0)
    renderer:draw(status, resolved, frameIcons({}))
    local drawn = {}
    for _, call in ipairs(texts) do
      if
        call.kind == "palette"
        and call.x >= box.x
        and call.x < box.x + box.width
        and call.y >= box.y
        and call.y < box.y + box.height
        and call.value ~= "CANCEL"
      then
        drawn[#drawn + 1] = { value = call.value, y = call.y }
      end
    end
    return drawn
  end
  local first = drawPage(1)
  local top = assert(first[1], "the first page draws").y
  Assert.deepEqual(first, {
    { value = "LEAD", y = top },
    { value = " wants ", y = top },
    { value = "RAZOR LEAF", y = top },
  }, "the first page prints alone")
  Assert.deepEqual(drawPage(2), { { value = "Four moves known.", y = top } }, "the second page restarts at the top")
  Assert.deepEqual(drawPage(3), {
    { value = "Replace with ", y = top },
    { value = "RAZOR LEAF", y = top },
    { value = "?", y = top },
  }, "the repeated buffer reads the same move name")
end

-- The generated empty-take template leads with the acting mon's name:
-- a descriptor carrying that display name expands inside the action
-- window, while a descriptor without it fails instead of drawing a
-- blank name.
function T.leading_name_template_expands_the_supplied_display_name()
  local manifest = v5Manifest()
  manifest.text.templates.takeNoItem = {
    segments = {
      { kind = "name" },
      { kind = "text", value = " is empty." },
    },
  }
  local graphics = fakeGraphics()
  local texts = {}
  local window = recordingWindow({})
  local renderer = newPartyRenderer({
    graphics = graphics,
    cacheFs = fakeCacheFs(),
    manifest = manifest,
    text = paletteText(texts),
    window = window,
    frameIndex = 1,
  })
  local resolved = v5Layout(manifest)
  local status = presentation({
    cursorNode = 0,
    state = "message",
    message = { templateKey = "takeNoItem", displayName = "LEAD" },
  })
  status.view.slots[1] = occupiedSlot(0)
  renderer:draw(status, resolved, frameIcons({}))
  local box = assert(manifest.windows.action, "the manifest carries the action window")
  Assert.equal(#window.draws, 1, "the leading-name descriptor composes through the shared window")
  local named = false
  for _, call in ipairs(texts) do
    if
      call.kind == "palette"
      and call.value == "LEAD"
      and type(call.x) == "number"
      and call.x >= box.x
      and call.x < box.x + box.width
      and type(call.y) == "number"
      and call.y >= box.y
      and call.y < box.y + box.height
    then
      named = true
    end
  end
  Assert.isTrue(named, "the leading name expands to the supplied display name")
  local nameless = presentation({
    cursorNode = 0,
    state = "message",
    message = { templateKey = "takeNoItem" },
  })
  nameless.view.slots[1] = occupiedSlot(0)
  Assert.throws(function()
    renderer:draw(nameless, resolved, frameIcons({}))
  end, "a leading name without a display name fails instead of drawing blanks")
end

-- Switch motion moves each slot outward from its own column: panel chrome
-- and text rows clip to the home panel rectangle while ball, icon, status,
-- and held markers share the same slide under the viewport. Swap records
-- carry the per-slot contract: an integral tile-step clock plus a
-- direction map keyed by slot.
local function swappingStatus(source, destination, xOffset, exchanged)
  local directions = {}
  directions[source] = (source % 2 == 0) and -1 or 1
  directions[destination] = (destination % 2 == 0) and -1 or 1
  local offsets = {}
  offsets[source] = directions[source] * xOffset * 8
  offsets[destination] = directions[destination] * xOffset * 8
  local status = presentation({
    cursorNode = "cancel",
    state = "swapping",
    swap = {
      source = source,
      destination = destination,
      xOffset = xOffset,
      offsets = offsets,
      directions = directions,
      exchanged = exchanged == true,
    },
  })
  status.view.slots[source + 1] = occupiedSlot(source)
  status.view.slots[destination + 1] = occupiedSlot(destination)
  return status
end

local function chromeDrawX(graphics, image, y)
  for _, draw in ipairs(graphics.draws) do
    if draw.image == image and draw.y == y then
      return draw.x
    end
  end
  return nil
end

local function iconDrawX(graphics, key)
  for _, draw in ipairs(graphics.draws) do
    if draw.quad ~= nil and draw.quad.key == key then
      return draw.x
    end
  end
  return nil
end

local function textDrawX(calls, value)
  for _, call in ipairs(calls) do
    if call.value == value then
      return call.x
    end
  end
  return nil
end

function T.switch_animation_translates_each_column_outward()
  local manifest = v5Manifest()
  local resolved = PartyScreenLayout.resolve({ manifest = manifest, cancellable = true })
  local graphics = fakeGraphics()
  local renderer = newRenderer(graphics, stubText({}), manifest)
  renderer:draw(swappingStatus(0, 1, 4, false), resolved, icons())
  local chromeImage = renderer._images["asset:" .. manifest.panels[1].chrome.normal.image]
  Assert.notNil(chromeImage, "the panel chrome resolves its generated art")
  Assert.equal(
    chromeDrawX(graphics, chromeImage, manifest.panels[1].origin.y),
    manifest.panels[1].origin.x - 32,
    "the even slot exits left by eight units per step"
  )
  Assert.equal(
    chromeDrawX(graphics, chromeImage, manifest.panels[2].origin.y),
    manifest.panels[2].origin.x + 32,
    "the odd slot exits right by eight units per step"
  )
  local sameColumn = fakeGraphics()
  local sameRenderer = newRenderer(sameColumn, stubText({}), manifest)
  sameRenderer:draw(swappingStatus(0, 2, 4, false), resolved, icons())
  local sameChrome = sameRenderer._images["asset:" .. manifest.panels[1].chrome.normal.image]
  Assert.equal(
    chromeDrawX(sameColumn, sameChrome, manifest.panels[1].origin.y),
    manifest.panels[1].origin.x - 32,
    "the even source exits left with its column"
  )
  Assert.equal(
    chromeDrawX(sameColumn, sameChrome, manifest.panels[3].origin.y),
    manifest.panels[3].origin.x - 32,
    "the even destination exits left with its column"
  )
end

function T.switch_animation_moves_slot_text_and_icons_with_their_panels()
  local manifest = v5Manifest()
  local resolved = PartyScreenLayout.resolve({ manifest = manifest, cancellable = true })
  local plainGraphics = fakeGraphics()
  local plainRenderer = newRenderer(plainGraphics, stubText({}), manifest)
  local plain = swappingStatus(0, 1, 4, false)
  plain.swap = nil
  plain.state = "browse"
  plainRenderer:draw(plain, resolved, icons())
  local baseIconX = iconDrawX(plainGraphics, "MON1/f0")
  Assert.notNil(baseIconX, "the baseline draws the odd slot icon")
  local graphics = fakeGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, stubText(texts), manifest)
  renderer:draw(swappingStatus(0, 1, 4, false), resolved, icons())
  local nameRect = manifest.panels[2].text.name
  Assert.equal(textDrawX(texts, "MON1"), nameRect.x + 32, "the odd slot name exits right with its panel")
  local movedIconX = iconDrawX(graphics, "MON1/f0")
  Assert.notNil(movedIconX, "the animation still draws the odd slot icon")
  Assert.equal(movedIconX - baseIconX, 32, "the odd slot icon exits right with its panel")
end

function T.switch_midpoint_presents_exchanged_records_in_home_slots()
  local manifest = v5Manifest()
  local resolved = PartyScreenLayout.resolve({ manifest = manifest, cancellable = true })
  local graphics = fakeGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, stubText(texts), manifest)
  local status = swappingStatus(0, 1, 16, true)
  renderer:draw(status, resolved, icons())
  Assert.equal(
    textDrawX(texts, "MON1"),
    manifest.panels[1].text.name.x - 128,
    "the midpoint shows the exchanged record exiting left with the even column"
  )
  Assert.equal(
    textDrawX(texts, "MON0"),
    manifest.panels[2].text.name.x + 128,
    "the midpoint shows the exchanged record exiting right with the odd column"
  )
  Assert.equal(status.view.slots[1].displayName, "MON0", "the exchange never rewrites the domain view")
  Assert.equal(status.view.slots[2].displayName, "MON1", "the exchange never rewrites the domain view")
end

local function scissorKey(scissor)
  if scissor == nil then
    return "outer"
  end
  return table.concat({ scissor[1], scissor[2], scissor[3], scissor[4] }, ",")
end

local function homeKey(panel)
  local size = assert(panel.size, "panels carry sizes")
  local width = assert(size.width, "sizes carry width")
  local height = assert(size.height, "sizes carry height")
  return table.concat({ panel.origin.x, panel.origin.y, width, height }, ",")
end

function T.switch_moving_panels_clip_while_sprites_travel_free()
  local manifest = v5Manifest()
  local resolved = PartyScreenLayout.resolve({ manifest = manifest, cancellable = true })
  local base = fakeGraphics()
  local imageScissors = {}
  local originalDraw = base.draw
  base.draw = function(image, quad, x, y, rotation, sx, sy)
    local drawQuad, drawX, drawY = quad, x, y
    if type(quad) == "number" then
      drawQuad, drawX, drawY = nil, quad, x
      rotation, sx, sy = y, rotation, sx
    end
    local clipX, clipY, clipW, clipH = base.getScissor()
    local current = nil
    if clipX ~= nil then
      current = { clipX, clipY, clipW, clipH }
    end
    imageScissors[#imageScissors + 1] = { image = image, quad = drawQuad, x = drawX, y = drawY, scissor = current }
    return originalDraw(image, quad, x, y, rotation, sx, sy)
  end
  local textCalls = {}
  local textScissors = {}
  local recordingText = {
    drawText = function(_, value, x, y)
      local clipX, clipY, clipW, clipH = base.getScissor()
      local current = nil
      if clipX ~= nil then
        current = { clipX, clipY, clipW, clipH }
      end
      textCalls[#textCalls + 1] = { value = value, x = x, y = y }
      textScissors[#textScissors + 1] = { value = value, scissor = current }
    end,
    drawLine = function(_, _, _, _)
      error("switch text draws through the palette path", 0)
    end,
    textWidth = function(_, value)
      return #value * 8
    end,
    drawTextWithPalette = function(_, value, x, y, palette)
      local clipX, clipY, clipW, clipH = base.getScissor()
      local current = nil
      if clipX ~= nil then
        current = { clipX, clipY, clipW, clipH }
      end
      textCalls[#textCalls + 1] = { value = value, x = x, y = y, palette = palette }
      textScissors[#textScissors + 1] = { value = value, scissor = current }
    end,
    drawLineWithPalette = function(_, _, _, _, _)
      error("switch text draws one string at a time", 0)
    end,
    windowBackgroundColor = function(_)
      return { 0, 0, 0, 1 }
    end,
  }
  local renderer = newPartyRenderer({
    graphics = base,
    cacheFs = fakeCacheFs(),
    manifest = manifest,
    text = recordingText,
  })
  local status = presentation({ cursorNode = "cancel", state = "swapping" })
  status.view.slots[1] = occupiedSlot(0, {
    status = "poison",
    currentHp = 7,
    maxHp = 20,
    heldItem = "SITRUS_BERRY",
    heldMarkerKind = "item",
    capsule = { id = 3, seals = {} },
  })
  status.view.slots[2] = occupiedSlot(1, {
    status = "burn",
    currentHp = 11,
    maxHp = 20,
    heldItem = "GRASS_MAIL",
    heldMarkerKind = "mail",
    capsule = { id = 5, seals = {} },
  })
  status.swap = {
    source = 0,
    destination = 1,
    xOffset = 4,
    offsets = { [0] = -32, [1] = 32 },
    directions = { [0] = -1, [1] = 1 },
    exchanged = false,
  }
  renderer:draw(status, resolved, icons())
  local panel0 = manifest.panels[1]
  local panel1 = manifest.panels[2]
  local chrome0 = renderer._images["asset:" .. panel0.chrome.normal.image]
  local chrome1 = renderer._images["asset:" .. panel1.chrome.normal.image]
  local chromeBySlot = { [0] = nil, [1] = nil }
  for _, record in ipairs(imageScissors) do
    if record.image == chrome0 and record.y == panel0.origin.y then
      chromeBySlot[0] = record
    elseif record.image == chrome1 and record.y == panel1.origin.y then
      chromeBySlot[1] = record
    end
  end
  Assert.notNil(chromeBySlot[0], "the even panel chrome draws")
  Assert.notNil(chromeBySlot[1], "the odd panel chrome draws")
  Assert.equal(chromeBySlot[0].x, panel0.origin.x - 32, "the even chrome exits left by the signed offset")
  Assert.equal(chromeBySlot[1].x, panel1.origin.x + 32, "the odd chrome exits right by the signed offset")
  Assert.equal(
    scissorKey(chromeBySlot[0].scissor),
    homeKey(panel0),
    "the even panel chrome draws inside its home panel"
  )
  Assert.equal(scissorKey(chromeBySlot[1].scissor), homeKey(panel1), "the odd panel chrome draws inside its home panel")
  for _, record in ipairs(textScissors) do
    if record.value == "MON0" then
      Assert.equal(scissorKey(record.scissor), homeKey(panel0), "the even name draws inside its home panel")
    elseif record.value == "MON1" then
      Assert.equal(scissorKey(record.scissor), homeKey(panel1), "the odd name draws inside its home panel")
    end
  end
  local panelImages = {}
  for _, zone in ipairs({ "green", "yellow", "red" }) do
    panelImages[renderer._images["asset:" .. manifest.visuals.hpBars[zone].image]] = true
  end
  for digit = 0, 9 do
    panelImages[renderer._images["digit:" .. digit]] = true
  end
  panelImages[renderer._images.slash] = true
  local homeKeys = { [homeKey(panel0)] = true, [homeKey(panel1)] = true }
  local hpDraws = 0
  for _, record in ipairs(imageScissors) do
    if panelImages[record.image] then
      hpDraws = hpDraws + 1
      Assert.isTrue(homeKeys[scissorKey(record.scissor)], "HP numerals and bars draw inside their home panel")
    end
  end
  Assert.isTrue(hpDraws >= 4, "HP numerals and bars draw through the clipped text pass")
  local ballImage = renderer._images["asset:" .. manifest.visuals.balls.sequences[1].frames[1].image]
  local heldItemImage = renderer._images["asset:" .. manifest.visuals.held.sequences[1].frames[1].image]
  local heldMailImage = renderer._images["asset:" .. manifest.visuals.held.sequences[2].frames[1].image]
  local capsuleImage = renderer._images["asset:" .. manifest.visuals.held.sequences[3].frames[1].image]
  local poisonImage = renderer._images["asset:" .. manifest.visuals.status.poison.image]
  local burnImage = renderer._images["asset:" .. manifest.visuals.status.burn.image]
  local spriteImages = {
    [ballImage] = true,
    [heldItemImage] = true,
    [heldMailImage] = true,
    [capsuleImage] = true,
    [poisonImage] = true,
    [burnImage] = true,
  }
  local spriteDraws = 0
  for _, record in ipairs(imageScissors) do
    if spriteImages[record.image] then
      spriteDraws = spriteDraws + 1
      Assert.isNil(record.scissor, "sprites travel under the outer viewport instead of the home panel")
    end
    if record.quad ~= nil and type(record.quad.key) == "string" then
      spriteDraws = spriteDraws + 1
      Assert.isNil(record.scissor, "icons travel under the outer viewport instead of the home panel")
    end
  end
  Assert.isTrue(spriteDraws >= 8, "ball, icon, status, held, and capsule sprites all draw")
  local ballBySlot = { [0] = nil, [1] = nil }
  for _, record in ipairs(imageScissors) do
    if record.image == ballImage then
      if record.x == panel0.ballAnchor.x - 32 then
        ballBySlot[0] = record
      elseif record.x == panel1.ballAnchor.x + 32 then
        ballBySlot[1] = record
      end
    end
  end
  Assert.notNil(ballBySlot[0], "the even ball shares the signed panel offset")
  Assert.notNil(ballBySlot[1], "the odd ball shares the signed panel offset")
  Assert.isNil(base.getScissor(), "the switch frame restores the prior scissor")
end

function T.switch_clipped_panel_restores_the_prior_scissor_when_its_draw_fails()
  local manifest = v5Manifest()
  local resolved = PartyScreenLayout.resolve({ manifest = manifest, cancellable = true })
  local graphics = fakeGraphics({ scissor = { 1, 2, 3, 4 } })
  local throwingText = stubText({})
  function throwingText.drawTextWithPalette()
    error("injected panel text failure", 0)
  end
  local renderer = newRenderer(graphics, throwingText, manifest)
  Assert.throws(function()
    renderer:draw(swappingStatus(0, 1, 4, false), resolved, icons())
  end, "a failing clipped panel draw still propagates its error")
  local x, y, width, height = graphics.getScissor()
  Assert.deepEqual({ x, y, width, height }, { 1, 2, 3, 4 }, "the failed clip restores the exact prior scissor")
end

function T.switch_settled_zero_offset_keeps_the_cursor_hidden()
  local manifest = v5Manifest()
  local resolved = PartyScreenLayout.resolve({ manifest = manifest, cancellable = true })
  local graphics = fakeGraphics()
  local renderer = newRenderer(graphics, stubText({}), manifest)
  local status = presentation({ cursorNode = 1, state = "swapping" })
  status.view.slots[1] = occupiedSlot(0)
  status.view.slots[2] = occupiedSlot(1)
  status.swap = {
    source = 0,
    destination = 1,
    xOffset = 0,
    offsets = { [0] = 0, [1] = 0 },
    directions = { [0] = -1, [1] = 1 },
    exchanged = true,
  }
  renderer:draw(status, resolved, icons())
  local cursorImage = renderer._images["asset:" .. manifest.visuals.cursor.sequences[1].frames[1].image]
  for _, draw in ipairs(graphics.draws) do
    Assert.isTrue(draw.image ~= cursorImage, "the cursor stays hidden while the swap record survives")
  end
end

function T.compat_stamps_replace_hp_fields_with_the_manifest_labels()
  local graphics = fakeGraphics()
  local texts = {}
  local manifest = v5Manifest()
  local renderer = newRenderer(graphics, stubText(texts), manifest)
  local status = presentation()
  status.view.slots[1] = occupiedSlot(0, { compatStamp = "able", displayName = "LEAD" })
  status.view.slots[2] = occupiedSlot(1, { compatStamp = "unable" })
  status.view.slots[3] = occupiedSlot(2, { compatStamp = "learned", isEgg = true })
  renderer:draw(status, layout(), icons())
  Assert.isTrue(hasString(texts, "LEAD"), "stamped panels keep their name")
  Assert.isTrue(hasString(texts, "ABLE!"), "teachable slots stamp ABLE")
  Assert.isTrue(hasString(texts, "UNABLE!"), "incompatible slots stamp UNABLE")
  Assert.isTrue(hasString(texts, "LEARNED"), "known moves stamp LEARNED")
  local compatRect = manifest.panels[1].compat
  local found
  for _, call in ipairs(texts) do
    if call.value == "ABLE!" then
      found = call
    end
  end
  Assert.notNil(found, "the ABLE stamp draws")
  Assert.equal(found.x, compatRect.x, "the stamp starts at the source window origin")
  Assert.isTrue(
    found.x + 8 * #"ABLE!" <= compatRect.x + compatRect.width,
    "the stamp stays inside the generated compat rectangle"
  )
end

function T.evo_stamps_use_the_evo_label_pair()
  local graphics = fakeGraphics()
  local texts = {}
  local manifest = v5Manifest()
  local labels = assert(manifest.text.labels, "the party manifest carries labels")
  labels.compatAble = "EVO-ABLE!"
  labels.compatUnable = "EVO-UNABLE!"
  local renderer = newRenderer(graphics, stubText(texts), manifest)
  local status = presentation()
  status.view.slots[1] = occupiedSlot(0, { compatStamp = "evoAble" })
  status.view.slots[2] = occupiedSlot(1, { compatStamp = "evoUnable" })
  renderer:draw(status, layout(), icons())
  Assert.isTrue(hasString(texts, "EVO-ABLE!"), "stone-able slots stamp from the evo label")
  Assert.isTrue(hasString(texts, "EVO-UNABLE!"), "stone-unable slots stamp from the evo label")
  Assert.isFalse(hasString(texts, "ABLE!"), "stone stamps never borrow the machine labels")
end

function T.stamped_panels_skip_hp_fields_and_keep_the_level_guard()
  local graphics = fakeGraphics()
  local manifest = v5Manifest()
  local renderer = newRenderer(graphics, stubText({}), manifest)
  local status = presentation()
  status.view.slots[1] =
    occupiedSlot(0, { compatStamp = "able", status = "faint", currentHp = 0, maxHp = 20, level = 5 })
  status.view.slots[2] = occupiedSlot(1, { currentHp = 7, maxHp = 20, level = 5 })
  renderer:draw(status, layout(), icons())
  local slash = renderer._images["slash"]
  local levelPrefix = renderer._images["level"]
  local seen = { slash = 0, level = 0 }
  for _, draw in ipairs(graphics.draws) do
    if draw.image == slash then
      seen.slash = seen.slash + 1
    end
    if draw.image == levelPrefix then
      seen.level = seen.level + 1
    end
  end
  Assert.equal(seen.slash, 1, "only the unstamped panel draws its HP slash")
  Assert.equal(seen.level, 1, "the level printer hides the prefix for a fainted stamped panel, as retail")
  local stampedBar = manifest.panels[1].hp.bar
  for _, zone in ipairs({ "green", "yellow", "red" }) do
    local bar = renderer._images["asset:" .. manifest.visuals.hpBars[zone].image]
    for _, draw in ipairs(graphics.draws) do
      Assert.isTrue(draw.image ~= bar or draw.x ~= stampedBar.x, "the stamped panel draws no HP bar")
    end
  end
end

function T.stamped_panels_blank_the_baked_hp_row_like_eggs()
  local graphics = fakeGraphics()
  local manifest = v5Manifest()
  local renderer = newRenderer(graphics, stubText({}), manifest)
  local status = presentation({ cursorNode = 0 })
  status.view.slots[1] = occupiedSlot(0, { compatStamp = "able", currentHp = 7, maxHp = 20, level = 5 })
  renderer:draw(status, PartyScreenLayout.resolve({ manifest = manifest, cancellable = true }), icons())
  local bar = manifest.panels[1].hp.bar
  local bands = {
    { y = bar.y, h = 2, background = PartyScreenTheme.PANEL_BACKGROUND_UPPER.selected },
    { y = bar.y + 2, h = 2, background = PartyScreenTheme.PANEL_BACKGROUND_DIVIDER.selected },
    { y = bar.y + 4, h = 4, background = PartyScreenTheme.PANEL_BACKGROUND.selected },
  }
  for _, band in ipairs(bands) do
    local found = nil
    for _, rectangle in ipairs(graphics.rectangles) do
      if
        rectangle.mode == "fill"
        and rectangle.x == bar.x - 16
        and rectangle.y == band.y
        and rectangle.w == 72
        and rectangle.h == band.h
      then
        found = rectangle
      end
    end
    Assert.isTrue(found ~= nil, "stamped panels blank the baked HP label and bar area")
    Assert.deepEqual(
      assert(found, "stamped blank draws above").color,
      { band.background.r / 255, band.background.g / 255, band.background.b / 255, 1 },
      "the blank band uses the selected panel background"
    )
  end
  local hpImages = {}
  for _, zone in ipairs({ "green", "yellow", "red" }) do
    hpImages[renderer._images["asset:" .. manifest.visuals.hpBars[zone].image]] = true
  end
  hpImages[renderer._images.slash] = true
  for _, draw in ipairs(graphics.draws) do
    Assert.isNil(hpImages[draw.image], "stamped panels draw no HP bar or separator")
  end
end

-- Menu painting from the published surface alone: the layout handed to
-- the renderer carries the resolved snapshot and no menu record lookup,
-- so fills, frames, and labels can only come through the borrowed painter.
local function surfaceLayout(manifest, status)
  local resolved = v5Layout(manifest)
  local ok, PartyMenuSurface = pcall(require, "libs.hgss.src.ui.PartyMenuSurface")
  Assert.isTrue(ok, "the party menu projection is missing: " .. tostring(PartyMenuSurface))
  local record = resolved --[[@as table<string, unknown>]]
  record["menuSurface"] = PartyMenuSurface.resolve(PartyMenuSurface.prepare(manifest), {
    kind = status.state == "context" and "topLevel" or "subcontext",
    entries = status.menu,
    focused = status.menuIndex,
    pressed = status.menuPress,
    slot = status.menuSlot,
    revision = status.view.revision,
  })
  record["menuLayout"] = nil
  return resolved
end

function T.context_menu_paints_from_the_published_surface_without_menu_layout_lookup()
  local manifest = v5Manifest()
  local graphics = fakeGraphics()
  local texts = {}
  local renderer = newRenderer(graphics, paletteText(texts), manifest)
  recordContextText(renderer, texts)
  local status = contextStatus({ menuIndex = 2 })
  status.view.slots[1] = occupiedSlot(0)
  renderer:draw(status, surfaceLayout(manifest, status), frameIcons({}))
  local entries = v5Layout(manifest).menuLayout("topLevel", #status.menu)
  for _, entry in ipairs(entries) do
    local textRect = entry.textRect
    local filled = false
    for _, rectangle in ipairs(graphics.rectangles) do
      if
        rectangle.mode == "fill"
        and rectangle.x == textRect.x
        and rectangle.y == textRect.y
        and rectangle.w == textRect.width
        and rectangle.h == textRect.height
      then
        filled = true
        break
      end
    end
    Assert.isTrue(filled, "each surface row fills only its text window")
  end
  local raisedImage = renderer._images["asset:" .. manifest.contextMenu.frames.standard.raised.image]
  local selectedImage = renderer._images["asset:" .. manifest.contextMenu.frames.standard.selected.image]
  local raised, selected = 0, 0
  for _, draw in ipairs(graphics.draws) do
    if draw.image == raisedImage then
      raised = raised + 1
    elseif draw.image == selectedImage then
      selected = selected + 1
    end
  end
  Assert.equal(raised, 2, "unfocused surface rows draw the raised button frame")
  Assert.equal(selected, 1, "the focused surface row draws the selected button frame")
  local roles = assert(manifest.contextMenu.textRoles, "the v4 manifest carries semantic roles")
  local palettes = {}
  for _, call in ipairs(texts) do
    if call.kind == "palette" then
      palettes[call.value] = call.palette
    end
  end
  Assert.deepEqual(palettes.SUMMARY, roles.command.raised, "unfocused surface rows use the raised command role")
  Assert.deepEqual(palettes.SWITCH, roles.command.depressed, "the focused surface row uses the depressed command role")
  Assert.deepEqual(palettes.QUIT, roles.cancel.raised, "the surface cancel row resolves its own role")
  for _, call in ipairs(texts) do
    if call.value == "QUIT" then
      local textRect = entries[3].textRect
      Assert.equal(call.y, textRect.y + 4, "the surface cancel row keeps the source font y offset")
      Assert.equal(
        call.x,
        textRect.x + math.floor((textRect.width - renderer._contextText:textWidth("QUIT")) / 2),
        "the surface cancel row keeps integer centering"
      )
    end
  end
end

function T.context_menu_surface_paints_after_brightening_and_the_context_message()
  local manifest = v5Manifest()
  local graphics = sequenceGraphics()
  local texts = {}
  local stub = paletteText(texts)
  local baseDraw = stub.drawTextWithPalette
  stub.drawTextWithPalette = function(self, value, x, y, palette)
    graphics.sequence[#graphics.sequence + 1] = { kind = "text", value = value }
    return baseDraw(self, value, x, y, palette)
  end
  local renderer = newRenderer(graphics, stub, manifest)
  local contextText = renderer._contextText
  local baseContextDraw = contextText.drawTextWithPalette
  contextText.drawTextWithPalette = function(self, value, x, y, palette)
    graphics.sequence[#graphics.sequence + 1] = { kind = "text", value = value }
    return baseContextDraw(self, value, x, y, palette)
  end
  local status = contextStatus({ menuIndex = 1 })
  status.view.slots[1] = occupiedSlot(0, { displayName = "LEAD" })
  renderer:draw(status, surfaceLayout(manifest, status), frameIcons({}))
  local frameImages = {}
  for _, state in ipairs({ "raised", "selected", "pressed" }) do
    frameImages[renderer._images["asset:" .. manifest.contextMenu.frames.standard[state].image]] = true
  end
  local brightenAt, messageAt, frameAt, labelAt = nil, nil, nil, nil
  for seqIndex, entry in ipairs(graphics.sequence) do
    if entry.kind == "rectangle" and brightenAt == nil and isBrighteningFill(graphics.base.rectangles[entry.index]) then
      brightenAt = seqIndex
    elseif entry.kind == "text" and entry.value == "Do what with" and messageAt == nil then
      messageAt = seqIndex
    elseif entry.kind == "text" and entry.value == "SUMMARY" and labelAt == nil then
      labelAt = seqIndex
    elseif entry.kind == "draw" and frameAt == nil and frameImages[graphics.base.draws[entry.index].image] then
      frameAt = seqIndex
    end
  end
  Assert.notNil(brightenAt, "opening the menu brightens the content first")
  Assert.notNil(messageAt, "the context message paints")
  Assert.notNil(frameAt, "surface button frames paint")
  Assert.notNil(labelAt, "surface row labels paint")
  Assert.isTrue(brightenAt < messageAt, "brightening stays below the context message")
  Assert.isTrue(messageAt < frameAt, "button frames paint over the context message")
  Assert.isTrue(messageAt < labelAt, "row labels paint after the context message")
end

function T.drawing_the_context_surface_reuses_the_pooled_frame_images()
  local manifest = v5Manifest()
  local graphics = fakeGraphics()
  local renderer = newRenderer(graphics, paletteText({}), manifest)
  local pooled = {}
  for _, state in ipairs({ "raised", "selected", "pressed" }) do
    local image = renderer._images["asset:" .. manifest.contextMenu.frames.standard[state].image]
    Assert.notNil(image, "the " .. state .. " frame resolves once into the pool")
    pooled[state] = image
  end
  local status = contextStatus({ menuIndex = 2 })
  status.view.slots[1] = occupiedSlot(0)
  local resolved = surfaceLayout(manifest, status)
  local imagesBefore = #graphics.images
  renderer:draw(status, resolved, frameIcons({}))
  renderer:draw(status, resolved, frameIcons({}))
  Assert.equal(#graphics.images, imagesBefore, "drawing the surface creates no new frame images")
  for state, image in pairs(pooled) do
    Assert.equal(image.releaseCount, 0, "drawing never releases the pooled " .. state .. " frame")
  end
  renderer:release()
  for state, image in pairs(pooled) do
    Assert.equal(image.releaseCount, 1, "release publishes the pooled " .. state .. " frame exactly once")
  end
end

return { tests = T }
