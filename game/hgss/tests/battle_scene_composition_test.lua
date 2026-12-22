-- Paired battlefield composition through the production renderer: the
-- native plane order on the detail pane, strip-normalized quad sampling
-- for cell objects and bar tiles, entry-travel displacement from the
-- scene enrichment, and the declared compact bar adaptation beside the
-- full-size paired tiles. All fixtures are synthetic with recording
-- doubles; the real battle renderer carries the drawing.

local Assert = require("tests.support.Assert")
local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")
local CompositionFrameDrain = require("tests.support.CompositionFrameDrain")
local FakeGraphics = require("tests.support.FakeGraphics")
local ManifestFixture = require("tests.support.BattlePresentationManifestFixture")
local BattleScene = require("libs.hgss.src.presentation.BattleScene")

local T = {}
-- Bar patches name component-relative source tiles: the expected
-- quad origins below ride the staged component base beside icons.
local COMPONENT_BASE = ManifestFixture.manifest().hud.player.componentBase
---@param x number recorded quad horizontal origin under inspection
---@return boolean barOrigin true for the yellow partial and red bar origins of the probe vectors
local function isBarOrigin(x)
  return x == (COMPONENT_BASE + 15) * 8 or x == (COMPONENT_BASE + 19) * 8
end

local stagedDrawableCache = {}

local function stagedDrawable(key)
  if stagedDrawableCache[key] ~= nil then
    return stagedDrawableCache[key]
  end
  local hud = key:match("^hud:") ~= nil
  local image = { handle = key, width = hud and 1648 or 80, height = hud and 8 or 80 }
  function image:getWidth()
    return self.width
  end
  function image:getHeight()
    return self.height
  end
  function image:getDimensions()
    return self.width, self.height
  end
  function image:setFilter() end
  stagedDrawableCache[key] = image
  return image
end

---@param overrides table? battler fields replacing the healthy defaults
---@return table displayed battler facts for renderer draws
local function battler(overrides)
  local record = {
    combatant = 1,
    side = 1,
    hp = 30,
    maxHp = 30,
    visible = true,
    active = true,
    name = "LEAD",
    level = 9,
    portraitSelector = "LEAD/0/male/plain/back",
    -- Synthetic probe pictures carry no species geometry; the settled
    -- visual center names an explicit zero species height instead of
    -- inheriting a default. Tests that exercise height set their own.
    sourceHeight = 0,
    shakeDx = 0,
    shadowSize = 1,
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      record[key] = value
    end
  end
  return record
end

---@param overrides table? snapshot fields replacing the healthy defaults
---@return table internal semantic snapshot for renderer draws
local function snapshot(overrides)
  local manifest = ManifestFixture.manifest()
  local function sourceCell(section, y)
    section.cells = {
      {
        objs = {
          {
            x = -64,
            y = y,
            tile = 0,
            width = 64,
            height = 64,
            palette = 0,
            priority = 0,
            affine = false,
            flipH = false,
            flipV = false,
            disabled = false,
            objMode = "normal",
            mosaic = false,
            colorMode = "16-color",
          },
          {
            x = 0,
            y = y,
            tile = 64,
            width = 64,
            height = 64,
            palette = 0,
            priority = 0,
            affine = false,
            flipH = false,
            flipV = false,
            disabled = false,
            objMode = "normal",
            mosaic = false,
            colorMode = "16-color",
          },
        },
      },
    }
    section.animation = { playMode = "forward_loop", loopStartFrameIdx = 0, frames = { { cell = 0, duration = 0 } } }
    return section
  end
  local doubles = {
    playerLeft = sourceCell(manifest.hud.doubles.playerLeft, -32),
    playerRight = sourceCell(manifest.hud.doubles.playerRight, -32),
    enemyLeft = sourceCell(manifest.hud.doubles.enemyLeft, -28),
    enemyRight = sourceCell(manifest.hud.doubles.enemyRight, -28),
  }
  local view = {
    slotGeometry = manifest.battlefield.slots,
    hudSections = {
      player = sourceCell(manifest.hud.player, -32),
      enemy = sourceCell(manifest.hud.enemy, -28),
      doubles = doubles,
    },
    hudPatchSpans = manifest.hud.patchSpans,
    textPalettes = {
      narration = manifest.messages.roles.narration.palette,
      hud = manifest.messages.roles.hud.palette,
      menu = manifest.messages.roles.menu.palette,
    },
    menuText = { pp = "PP", cancel = "CANCEL", targetCancel = "CANCEL" },
    mode = "command",
    selection = "fight",
    armed = nil,
    requestId = 7,
    message = "",
    battlers = {
      battler({ combatant = 1, side = 1 }),
      battler({
        combatant = 2,
        side = 2,
        name = "FOE",
        level = 5,
        hp = 12,
        maxHp = 12,
        portraitSelector = "FOE/0/male/plain/front",
      }),
    },
    commands = {},
    moves = {},
    ownBalls = { 0, 0, 0, 0, 0, 0 },
    foeBalls = { 1, 0, 0, 0, 0, 0 },
    arrowFrame = 0,
    effectInstances = {},
    childIntent = nil,
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      view[key] = value
    end
  end
  return view
end

---@return table recording text boundary behind one draw
local function recordingText()
  local text = { draws = {} }
  function text.measure(content)
    return { width = 8 * #tostring(content), height = 16 }
  end
  function text.drawText(content, x, y)
    text.draws[#text.draws + 1] = { content = tostring(content), x = x, y = y, palette = nil }
  end
  function text.drawTextWithPalette(content, x, y, palette)
    text.draws[#text.draws + 1] = { content = tostring(content), x = x, y = y, palette = palette }
  end
  function text.drawTextForRole(_, content, x, y, palette)
    text.draws[#text.draws + 1] = { content = tostring(content), x = x, y = y, palette = palette }
  end
  return text
end

---@param graphics table fake drawing API
---@param opts table? record of the submitted composition frame
---@return fun(self: table, drawGraphics: table, frame: table): table picture-layer handle
local function pictureRenderer(graphics, opts)
  return function(_, drawGraphics, frame)
    local primitives = assert(frame.primitives, "production renders its typed composition frame")
    graphics.pictureItems = primitives
    if opts ~= nil then
      opts.pictureItems = primitives
      opts.compositionFrame = frame
    end
    CompositionFrameDrain.drain(drawGraphics, frame)
    for _, primitive in ipairs(primitives) do
      local handle = primitive.image or primitive.material
      local image = type(handle) == "table" and (handle.image or handle) or handle
      local minX, minY = nil, nil
      for _, vertex in ipairs(primitive.vertices or {}) do
        -- Clip coordinates round-trip exactly in real arithmetic; the
        -- fine grid absorbs host float dust while keeping real
        -- fractional origins intact.
        local x = math.floor((vertex.clipX / 4096 + 1) * 128 * 2 ^ 20 + 0.5) / 2 ^ 20
        local y = math.floor((1 - vertex.clipY / 4096) * 96 * 2 ^ 20 + 0.5) / 2 ^ 20
        if minX == nil or x < minX then
          minX = x
        end
        if minY == nil or y < minY then
          minY = y
        end
      end
      drawGraphics.draw(image, nil, minX or 0, minY or 0)
    end
    return { handle = "picture-depth-layer" }
  end
end

---@param view table internal semantic snapshot under drawing
---@param opts table? test image records
---@return table graphics behind one detail draw
local function drawnDetail(view, opts)
  opts = opts or {}
  opts._drawables = opts._drawables or {}
  local graphics = FakeGraphics.new({})
  local text = recordingText()
  opts.text = text
  local resources = {
    graphics = graphics,
    text = text,
    windows = {
      background = { 0, 0, 0, 1 },
      drawWindow = function() end,
      drawApplicationFrame = function() end,
    },
    doublesHud = opts.doublesHud or view.hudSections.doubles,
    assets = {
      drawable = function(_, key)
        if key == "scene:test" and opts.backgroundRaster ~= nil then
          opts.sceneFallbackRequested = true
        end
        if key == "mon:LEAD/0/male/plain/back" and opts.pictureFrames ~= nil then
          return { frames = opts.pictureFrames }
        end
        if key == "shadow" and opts.indexedShadow == true then
          return { image = stagedDrawable(key), palette = opts.shadowPalette, kind = "r8" }
        end
        if opts._drawables[key] == nil then
          opts._drawables[key] = stagedDrawable(key)
        end
        return opts._drawables[key]
      end,
      background = function(_, raster)
        opts.backgroundRasterUsed = raster
        if stagedDrawableCache["__background__"] == nil then
          stagedDrawableCache["__background__"] = { handle = "composed-bg3" }
        end
        return stagedDrawableCache["__background__"]
      end,
      shadowRegion = function(_, size)
        return { size = size, x = 0, y = size * 16, width = 64, height = 16 }
      end,
      release = function(_, _) end,
    },
    frameKey = "composition-frame",
    sceneImageKey = "scene:test",
  }
  resources.assets.renderPictures = pictureRenderer(graphics, opts)
  BattleRenderer.drawPane(resources, view, "detail", {})
  return graphics
end

-- Indexed shadows keep their staged palette and representation through
-- the renderer submission consumed by the GPU picture pass.
function T.indexed_shadow_submission_carries_its_palette()
  local palette = { handle = "shadow-palette" }
  local graphics = drawnDetail(snapshot(), { indexedShadow = true, shadowPalette = palette })
  local shadow = nil
  for _, picture in ipairs(graphics.pictureItems) do
    if picture.kind == "shadow" then
      shadow = picture
      break
    end
  end
  Assert.notNil(shadow, "the visible battler submits its shadow plane")
  Assert.equal(shadow.palette, palette, "the indexed shadow carries the exact staged palette")
  Assert.equal(shadow.imageKind, "r8", "the shadow carries its indexed representation")
end

-- Printer digit tiles one health-box strip draws on one row, as
-- "digit@x" entries left to right; the fill tile is skipped.
local function digitRow(graphics, handle, digitBase, y)
  local found = {}
  for _, entry in ipairs(graphics.draws) do
    if type(entry.image) == "table" and entry.image.handle == handle and entry.quad ~= nil and entry.y == y then
      local digit = math.floor(entry.quad.x / 8) - digitBase
      if digit >= 0 and digit <= 9 then
        found[#found + 1] = { x = entry.x, label = digit .. "@" .. entry.x }
      end
    end
  end
  table.sort(found, function(left, right)
    return left.x < right.x
  end)
  local row = {}
  for index, entry in ipairs(found) do
    row[index] = entry.label
  end
  return row
end

function T.single_player_hp_numbers_follow_the_native_character_tile_spans()
  local view = snapshot()
  view.battlers[1].hp, view.battlers[1].maxHp = 16, 64
  local graphics = drawnDetail(view, {})
  -- " 16" right-aligns across tiles 104..106; "64" left-aligns from 108.
  Assert.deepEqual(
    digitRow(graphics, "hud:player", ManifestFixture.manifest().hud.player.digitBase, 124),
    { "1@200", "6@208", "6@224", "4@232" },
    "current HP right-aligns and maximum HP left-aligns in their source tile spans"
  )
end

function T.source_gauge_task_tile_patches_override_the_static_hud_checkpoint()
  local view = snapshot({
    gaugePatchTiles = {
      [0] = {
        health = {
          { tile = 97, sourceTile = 2, fill = 8 },
          { tile = 98, sourceTile = 2, fill = 8 },
          { tile = 99, sourceTile = 2, fill = 8 },
          { tile = 100, sourceTile = 2, fill = 8 },
          { tile = 101, sourceTile = 2, fill = 8 },
          { tile = 102, sourceTile = 2, fill = 8 },
        },
      },
    },
  })
  local graphics = drawnDetail(view)
  local sourceTiles = {}
  for _, draw in ipairs(graphics.draws) do
    if type(draw.image) == "table" and draw.image.handle == "hud:player" and draw.quad ~= nil then
      if draw.quad.w == 8 and draw.quad.h == 8 and draw.quad.x == (COMPONENT_BASE + 2) * 8 then
        sourceTiles[#sourceTiles + 1] = draw.quad.x / 8 - COMPONENT_BASE
      end
    end
  end
  Assert.deepEqual(
    sourceTiles,
    { 2, 2, 2, 2, 2, 2 },
    "active health-task characters replace static HP tiles in the production HUD"
  )
end

function T.source_experience_task_tile_patches_override_the_level_snapshot()
  local view = snapshot({
    gaugePatchTiles = {
      [0] = {
        experience = {
          { tile = 51, sourceTile = 2, fill = 8 },
          { tile = 52, sourceTile = 2, fill = 8 },
          { tile = 53, sourceTile = 2, fill = 8 },
          { tile = 54, sourceTile = 2, fill = 8 },
          { tile = 55, sourceTile = 2, fill = 8 },
          { tile = 112, sourceTile = 2, fill = 8 },
          { tile = 113, sourceTile = 2, fill = 8 },
          { tile = 114, sourceTile = 2, fill = 8 },
          { tile = 115, sourceTile = 2, fill = 8 },
          { tile = 116, sourceTile = 2, fill = 8 },
          { tile = 117, sourceTile = 2, fill = 8 },
          { tile = 118, sourceTile = 2, fill = 8 },
        },
      },
    },
  })
  local graphics = drawnDetail(view)
  local taskTiles = 0
  for _, draw in ipairs(graphics.draws) do
    if type(draw.image) == "table" and draw.image.handle == "hud:player" and draw.quad ~= nil then
      if draw.quad.w == 8 and draw.quad.h == 8 and draw.quad.x == (COMPONENT_BASE + 2) * 8 then
        taskTiles = taskTiles + 1
      end
    end
  end
  Assert.equal(taskTiles, 12, "the active level task draws its source checkpoint across both native spans")
end

function T.doubles_player_hp_numbers_follow_each_native_side_type_span()
  local view = snapshot({
    battlers = {
      battler({ combatant = 1, side = 1, position = 0, hp = 17, maxHp = 64, healthBoxMode = "numbers" }),
      battler({
        combatant = 3,
        side = 1,
        position = 1,
        hp = 23,
        maxHp = 100,
        portraitSelector = "ALLY2/0/male/plain/back",
        healthBoxMode = "numbers",
      }),
      battler({
        combatant = 2,
        side = 2,
        position = 2,
        hp = 30,
        maxHp = 50,
        portraitSelector = "FOE/0/male/plain/front",
      }),
      battler({
        combatant = 4,
        side = 2,
        position = 3,
        hp = 40,
        maxHp = 50,
        portraitSelector = "FOE2/0/male/plain/front",
      }),
    },
  })
  local graphics = drawnDetail(view, {})
  local doubles = ManifestFixture.manifest().hud.doubles
  Assert.deepEqual(
    digitRow(graphics, "hud:player-left", doubles.playerLeft.digitBase, 103),
    { "1@200", "7@208", "6@224", "4@232" },
    "the left player prints its HP digits in its side-type spans"
  )
  Assert.deepEqual(
    digitRow(graphics, "hud:player-right", doubles.playerRight.digitBase, 132),
    { "2@206", "3@214", "1@230", "0@238", "0@246" },
    "the right player prints its HP digits at its own cell anchor"
  )
  for _, handle in ipairs({ "hud:enemy-left", "hud:enemy-right" }) do
    for _, entry in ipairs(graphics.draws) do
      if type(entry.image) == "table" and entry.image.handle == handle and entry.quad ~= nil then
        local digit = math.floor(entry.quad.x / 8) - doubles.enemyLeft.digitBase
        Assert.isFalse(digit == 3 or digit == 4, "enemy doubles omit current and maximum HP digits")
      end
    end
  end
end

-- The retained mutable BG3 layer is the scene actually presented. Its
-- cached raster is uploaded through the asset owner and receives the
-- source scroll, while the static PNG path stays unused.
function T.detail_draws_the_owned_bg3_raster_with_scroll()
  local raster = { marker = "patched-raster" }
  local opts = { backgroundRaster = raster }
  local graphics = drawnDetail(snapshot({ backgroundRaster = raster, bgScroll = { x = 7, y = 3 } }), opts)
  Assert.equal(opts.backgroundRasterUsed, raster, "the scene owner raster reaches the uploader")
  Assert.isTrue(not opts.sceneFallbackRequested, "the static PNG is not requested")
  local scene = 0
  for index, draw in ipairs(graphics.draws) do
    if type(draw.image) == "table" and draw.image.handle == "composed-bg3" then
      scene = index
      break
    end
  end
  Assert.isTrue(scene > 0, "the composed BG3 image draws")
  Assert.equal(graphics.draws[scene].x, -7, "BG3 horizontal scroll reaches its draw origin")
  Assert.equal(graphics.draws[scene].y, -3, "BG3 vertical scroll reaches its draw origin")
end

function T.single_hud_tiles_follow_the_published_cell_object_coordinates()
  local manifest = ManifestFixture.manifest()
  local cellObject = {
    x = 5,
    y = 7,
    tile = 97,
    width = 48,
    height = 8,
    flipH = false,
    flipV = false,
    palette = 0,
    priority = 0,
    affine = false,
    disabled = false,
    mosaic = false,
    objMode = "normal",
    colorMode = "16-color",
  }
  local hud = manifest.hud.player
  hud.cells = {
    {
      objs = {
        cellObject,
        {
          x = -64,
          y = -32,
          tile = 0,
          width = 64,
          height = 64,
          flipH = false,
          flipV = false,
          palette = 0,
          priority = 0,
          affine = false,
          disabled = false,
          mosaic = false,
          objMode = "normal",
          colorMode = "16-color",
        },
        {
          x = 0,
          y = -32,
          tile = 64,
          width = 64,
          height = 64,
          flipH = false,
          flipV = false,
          palette = 0,
          priority = 0,
          affine = false,
          disabled = false,
          mosaic = false,
          objMode = "normal",
          colorMode = "16-color",
        },
      },
    },
  }
  hud.animation = { playMode = "once", loopStartFrameIdx = 0, frames = { { cell = 0, duration = 0 } } }
  local view = snapshot()
  view.hudSections.player = hud
  view.battlers[1].level = 100
  local graphics = drawnDetail(view)
  local patchPosition
  for _, draw in ipairs(graphics.draws) do
    if type(draw.image) == "table" and draw.image.handle == "hud:player" and draw.quad ~= nil then
      if draw.quad.w == 8 and draw.quad.h == 8 and draw.quad.x == (COMPONENT_BASE + 10) * 8 then
        patchPosition = patchPosition or { x = draw.x, y = draw.y }
      end
    end
  end
  Assert.deepEqual(
    patchPosition,
    { x = 197, y = 123 },
    "the patched character tile follows its NCER object from the native HUD anchor"
  )
end

function T.doubles_hud_objects_draw_back_to_front_by_native_obj_priority()
  local manifest = ManifestFixture.manifest()
  local section = manifest.hud.doubles.playerLeft
  section.cells[1].objs = {
    {
      x = 0,
      y = 0,
      tile = 2,
      flipH = false,
      flipV = false,
      palette = 0,
      shape = 0,
      size = 0,
      width = 8,
      height = 8,
      affine = false,
      disabled = false,
      objMode = "normal",
      mosaic = false,
      colorMode = "16-color",
      priority = 0,
    },
    {
      x = 0,
      y = 0,
      tile = 1,
      flipH = false,
      flipV = false,
      palette = 0,
      shape = 0,
      size = 0,
      width = 8,
      height = 8,
      affine = false,
      disabled = false,
      objMode = "normal",
      mosaic = false,
      colorMode = "16-color",
      priority = 3,
    },
    {
      x = -64,
      y = -32,
      tile = 0,
      width = 64,
      height = 64,
      affine = false,
      disabled = false,
      flipH = false,
      flipV = false,
      palette = 0,
      priority = 0,
      shape = 1,
      size = 3,
      objMode = "normal",
      mosaic = false,
      colorMode = "16-color",
    },
    {
      x = 0,
      y = -32,
      tile = 64,
      width = 64,
      height = 64,
      affine = false,
      disabled = false,
      flipH = false,
      flipV = false,
      palette = 0,
      priority = 0,
      shape = 1,
      size = 3,
      objMode = "normal",
      mosaic = false,
      colorMode = "16-color",
    },
  }
  local view = snapshot({
    battlers = {
      battler({ combatant = 1, side = 1, position = 0 }),
      battler({ combatant = 3, side = 1, position = 1, portraitSelector = "ALLY2/0/male/plain/back" }),
      battler({ combatant = 2, side = 2, position = 2, name = "FOE", portraitSelector = "FOE/0/male/plain/front" }),
      battler({ combatant = 4, side = 2, position = 3, name = "FOE2", portraitSelector = "FOE2/0/male/plain/front" }),
    },
  })
  for _, record in ipairs(view.battlers) do
    record.hp = 0
  end
  view.hudSections.doubles.playerLeft = section
  local graphics = drawnDetail(view, { doublesHud = view.hudSections.doubles })
  local tiles = {}
  for _, draw in ipairs(graphics.draws) do
    if type(draw.image) == "table" and draw.image.handle == "hud:player-left" then
      tiles[#tiles + 1] = draw.quad.x
      if #tiles == 2 then
        break
      end
    end
  end
  Assert.deepEqual(tiles, { 8, 16 }, "lower-priority OBJ paints behind higher-priority OBJ")
end

function T.doubles_hud_cells_follow_published_native_priorities()
  local manifest = ManifestFixture.manifest()
  local slots = manifest.battlefield.slots
  for _, row in ipairs(slots) do
    if row.sideType == 2 then
      row.hudPriority = 28
    end
    if row.sideType == 4 then
      row.hudPriority = 26
    end
    if row.sideType == 3 then
      row.hudPriority = 25
    end
    if row.sideType == 5 then
      row.hudPriority = 27
    end
  end
  local view = snapshot({
    slotGeometry = slots,
    battlers = {
      battler({ combatant = 1, side = 1, position = 0 }),
      battler({ combatant = 3, side = 1, position = 1, portraitSelector = "ALLY2/0/male/plain/back" }),
      battler({ combatant = 2, side = 2, position = 2, name = "FOE", portraitSelector = "FOE/0/male/plain/front" }),
      battler({ combatant = 4, side = 2, position = 3, name = "FOE2", portraitSelector = "FOE2/0/male/plain/front" }),
    },
  })
  for _, record in ipairs(view.battlers) do
    record.hp = 0
  end
  local graphics = drawnDetail(view, { doublesHud = view.hudSections.doubles })
  local order = {}
  for _, draw in ipairs(graphics.draws) do
    local handle = type(draw.image) == "table" and draw.image.handle or nil
    if
      type(handle) == "string" and handle:match("^hud:.*%-left$")
      or type(handle) == "string" and handle:match("^hud:.*%-right$")
    then
      if #order == 0 or order[#order] ~= handle then
        order[#order + 1] = handle
      end
    end
  end
  Assert.deepEqual(order, { "hud:player-left", "hud:enemy-right", "hud:player-right", "hud:enemy-left" })
end

function T.detail_picture_centers_follow_published_slot_geometry()
  local geometry = ManifestFixture.manifest().battlefield.slots
  geometry[1].settledX, geometry[1].settledY = 70, 110
  geometry[2].settledX, geometry[2].settledY = 180, 60
  local graphics = drawnDetail(snapshot({ slotGeometry = geometry }))
  local portraitOrigins = {}
  for _, draw in ipairs(graphics.draws) do
    if type(draw.image) == "table" and type(draw.image.handle) == "string" then
      if draw.image.handle == "mon:LEAD/0/male/plain/back" or draw.image.handle == "mon:FOE/0/male/plain/front" then
        portraitOrigins[draw.image.handle] = { x = draw.x, y = draw.y }
      end
    end
  end
  Assert.deepEqual(portraitOrigins["mon:LEAD/0/male/plain/back"], { x = 30, y = 70 })
  Assert.deepEqual(portraitOrigins["mon:FOE/0/male/plain/front"], { x = 140, y = 20 })
end

function T.doubles_shadow_and_picture_passes_follow_native_pokepic_depth()
  local view = snapshot({
    battlers = {
      battler({ combatant = 1, side = 1, position = 0 }),
      battler({ combatant = 3, side = 1, position = 1, name = "ALLY2", portraitSelector = "ALLY2/0/male/plain/back" }),
      battler({ combatant = 2, side = 2, position = 2, name = "FOE", portraitSelector = "FOE/0/male/plain/front" }),
      battler({ combatant = 4, side = 2, position = 3, name = "FOE2", portraitSelector = "FOE2/0/male/plain/front" }),
    },
  })
  local graphics = drawnDetail(view, { doublesHud = view.hudSections.doubles })
  local pictureOrder = {}
  local shadows = 0
  for _, picture in ipairs(graphics.pictureItems) do
    local handle = type(picture.image) == "table" and picture.image.handle or nil
    if picture.kind == "shadow" then
      shadows = shadows + 1
      Assert.equal(picture.zCenter, BattleScene.SHADOW_DEPTH, "shadow planes carry native fixed Z")
    elseif type(handle) == "string" and handle:match("^mon:") then
      pictureOrder[#pictureOrder + 1] = handle
    end
  end
  Assert.deepEqual(pictureOrder, {
    "mon:FOE2/0/male/plain/front",
    "mon:LEAD/0/male/plain/back",
    "mon:FOE/0/male/plain/front",
    "mon:ALLY2/0/male/plain/back",
  }, "pictures draw back to front by each source slot's Pokepic depth")
  Assert.equal(shadows, 4, "every live source slot submits its own shadow plane")
end

---@param graphics table recording graphics boundary under inspection
---@param handle string artwork identity under search
---@return integer first draw index carrying that identity, 0 when absent
local function firstIndexOf(graphics, handle)
  for index, entry in ipairs(graphics.draws) do
    if type(entry.image) == "table" and entry.image.handle == handle then
      return index
    end
  end
  return 0
end

-- The detail pane layers back to front: the scene plane content draws
-- before HUD objects, while shadows precede their pictures in native
-- submission order inside the shared 3D target. Bar tiles still patch
-- after the cells they update.
function T.detail_layers_order_back_to_front()
  local opts = {}
  local graphics = drawnDetail(snapshot(), opts)
  local frame = assert(opts.compositionFrame, "detail draws through one typed composition frame")
  local scene = firstIndexOf(graphics, "scene:test")
  local enemyHud = firstIndexOf(graphics, "hud:enemy")
  local playerHud = firstIndexOf(graphics, "hud:player")
  for _, index in ipairs({ scene, enemyHud, playerHud }) do
    Assert.isTrue(index > 0, "every native 2D layer draws")
  end
  Assert.isTrue(scene < enemyHud and scene < playerHud, "the scene sits behind the health boxes")
  local kinds = {}
  for _, primitive in ipairs(frame.primitives) do
    kinds[#kinds + 1] = primitive.kind or "picture"
  end
  Assert.deepEqual(
    kinds,
    { "shadow", "picture", "shadow", "picture" },
    "each shadow precedes its picture in native submission order"
  )
  -- Each health box patches its own cells before its bar tiles: cells
  -- and tiles share one sprite whose character buffer the patch spans
  -- update in place.
  for _, handle in ipairs({ "hud:enemy", "hud:player" }) do
    local lastCell, firstTile = 0, nil
    for index, entry in ipairs(graphics.draws) do
      if type(entry.image) == "table" and entry.image.handle == handle and type(entry.quad) == "table" then
        if entry.quad.w == 8 and entry.quad.h == 8 then
          if firstTile == nil then
            firstTile = index
          end
        else
          lastCell = index
        end
      end
    end
    Assert.notNil(firstTile, "the " .. handle .. " bar tiles draw")
    Assert.isTrue(lastCell < firstTile, "the " .. handle .. " tiles patch after their cells")
  end
end

-- Cell objects sample the strip row-major from their base tile while
-- bar tiles sample the color base plus their fill level.
function T.quads_sample_the_strip_at_normalized_tile_origins()
  local graphics = drawnDetail(snapshot({
    battlers = {
      battler({ combatant = 1, side = 1, hp = 13, maxHp = 52 }),
      battler({
        combatant = 2,
        side = 2,
        name = "FOE",
        level = 5,
        hp = 13,
        maxHp = 52,
        portraitSelector = "FOE/0/male/plain/front",
      }),
    },
  }))
  local cells, tiles = {}, {}
  for _, entry in ipairs(graphics.draws) do
    if
      type(entry.image) == "table"
      and type(entry.image.handle) == "string"
      and entry.image.handle:sub(1, 4) == "hud:"
      and type(entry.quad) == "table"
    then
      if entry.quad.w == 8 and entry.quad.h == 8 and isBarOrigin(entry.quad.x) then
        tiles[#tiles + 1] = entry.quad.x
      else
        cells[#cells + 1] = entry.quad.x
      end
    end
  end
  Assert.isTrue(#cells > 0, "cell objects draw")
  for _, x in ipairs(cells) do
    Assert.equal(x % 8, 0, "cell bands start on tile bounds")
  end
  -- Thirteen of fifty-two fills twelve pixels from the yellow base: one
  -- full tile plus a four-pixel tile on each side.
  table.sort(tiles)
  Assert.deepEqual(
    tiles,
    { (COMPONENT_BASE + 15) * 8, (COMPONENT_BASE + 15) * 8, (COMPONENT_BASE + 19) * 8, (COMPONENT_BASE + 19) * 8 },
    "bar tiles sample the color base plus their fill level on both sides"
  )
end

-- Scene enrichment travels pictures and shadows together: entry
-- displacement shifts both by the same offset while settled records
-- draw at their nominal origins.
function T.entry_travel_shifts_pictures_with_their_shadows()
  local settled = drawnDetail(snapshot())
  local traveling = drawnDetail(snapshot({
    battlers = {
      battler({ combatant = 1, side = 1, entryDx = -276, entryDy = 0 }),
      battler({
        combatant = 2,
        side = 2,
        name = "FOE",
        level = 5,
        hp = 12,
        maxHp = 12,
        portraitSelector = "FOE/0/male/plain/front",
      }),
    },
  }))
  local function positions(graphics, handle)
    local found = {}
    for _, entry in ipairs(graphics.draws) do
      if type(entry.image) == "table" and entry.image.handle == handle then
        found[#found + 1] = { x = entry.x, y = entry.y }
      end
    end
    return found
  end
  local settledLead = positions(settled, "mon:LEAD/0/male/plain/back")
  local travelingLead = positions(traveling, "mon:LEAD/0/male/plain/back")
  Assert.equal(#settledLead, 1, "the settled lead draws once")
  Assert.equal(#travelingLead, 1, "the traveling lead draws once")
  Assert.equal(travelingLead[1].x, settledLead[1].x - 276, "entry travel shifts the picture by its displacement")
  Assert.equal(travelingLead[1].y, settledLead[1].y, "entry travel keeps the settled row")
  local settledShadow = positions(settled, "shadow")
  local travelingShadow = positions(traveling, "shadow")
  Assert.equal(#settledShadow, 2, "both shadows draw while settled")
  Assert.equal(#travelingShadow, 2, "both shadows draw while traveling")
  local shifted = 0
  for _, shadow in ipairs(travelingShadow) do
    for _, parked in ipairs(settledShadow) do
      if shadow.x == parked.x - 276 and shadow.y == parked.y then
        shifted = shifted + 1
      end
    end
  end
  Assert.equal(shifted, 1, "exactly the traveling shadow follows its picture")
end

function T.source_picture_height_shifts_the_nominal_origin()
  local graphics = drawnDetail(snapshot({
    battlers = {
      battler({ combatant = 1, side = 1, sourceHeight = 17 }),
      battler({
        combatant = 2,
        side = 2,
        name = "FOE",
        level = 5,
        hp = 12,
        maxHp = 12,
        portraitSelector = "FOE/0/male/plain/front",
      }),
    },
  }))
  for _, entry in ipairs(graphics.draws) do
    if type(entry.image) == "table" and entry.image.handle == "mon:LEAD/0/male/plain/back" then
      Assert.equal(entry.y, 112 - 40 + 17, "the source picture height lowers its center-based origin")
      return
    end
  end
  error("the source-height battler draws", 0)
end

function T.authored_picture_offset_moves_the_picture_and_its_shadow()
  local graphics = drawnDetail(snapshot({
    battlers = {
      battler({ combatant = 1, side = 1, pictureXOffset = -5 }),
      battler({
        combatant = 2,
        side = 2,
        name = "FOE",
        level = 5,
        hp = 12,
        maxHp = 12,
        portraitSelector = "FOE/0/male/plain/front",
      }),
    },
  }))
  local pictureX, shadowX
  for _, entry in ipairs(graphics.draws) do
    if type(entry.image) == "table" and entry.image.handle == "mon:LEAD/0/male/plain/back" then
      pictureX = entry.x
    elseif type(entry.image) == "table" and entry.image.handle == "shadow" then
      shadowX = entry.x
    end
  end
  Assert.equal(pictureX, 64 - 40 - 5, "Pokepic xOffset displaces the portrait")
  Assert.equal(shadowX, 64 - 32 - 5, "Pokepic xOffset displaces the shadow with its picture")
end

function T.authored_picture_frame_selects_its_matching_portrait_pixels()
  local graphics = drawnDetail(
    snapshot({
      battlers = {
        battler({ combatant = 1, side = 1, pictureFrame = 1 }),
        battler({
          combatant = 2,
          side = 2,
          name = "FOE",
          level = 5,
          hp = 12,
          maxHp = 12,
          portraitSelector = "FOE/0/male/plain/front",
        }),
      },
    }),
    { pictureFrames = { stagedDrawable("lead-frame-0"), stagedDrawable("lead-frame-1") } }
  )
  local selectedFrame
  for _, picture in ipairs(graphics.pictureItems) do
    if picture.kind ~= "shadow" and picture.image.handle == "lead-frame-1" then
      selectedFrame = picture.image
      break
    end
  end
  Assert.notNil(selectedFrame, "frame index one reaches the second staged portrait crop")
end

-- Compact singles sample the same tile selection as the paired view but
-- declare their adaptation: tiles shrink vertically into the compact bar
-- row instead of patching full tile rows.
function T.compact_bars_declare_their_vertical_adaptation()
  local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
  local BattleScreenInterface = require("game.hgss.src.battle.BattleScreenInterface")
  local ScreenTopology = require("libs.ui.src.ScreenTopology")
  local view = snapshot({
    battlers = {
      battler({ combatant = 1, side = 1, hp = 13, maxHp = 52 }),
      battler({
        combatant = 2,
        side = 2,
        name = "FOE",
        level = 5,
        hp = 13,
        maxHp = 52,
        portraitSelector = "FOE/0/male/plain/front",
      }),
    },
  })
  local measurement = {
    width = 256,
    height = 192,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = 256, height = 192 },
      touch = true,
      role = "world",
    }),
    pixelRatio = 1,
    signature = "composition-compact-probe",
  }
  local session = ApplicationPresentation.new(BattleScreenInterface.defaults(), nil)
  local plan = session:resolve(measurement, view)
  local graphics = FakeGraphics.new({})
  local text = recordingText()
  local resources = {
    graphics = graphics,
    text = text,
    windows = {
      background = { 0, 0, 0, 1 },
      drawWindow = function() end,
      drawApplicationFrame = function() end,
    },
    assets = {
      drawable = function(_, key)
        return stagedDrawable(key)
      end,
      shadowRegion = function(_, size)
        return { size = size, x = 0, y = size * 16, width = 64, height = 16 }
      end,
      renderPictures = pictureRenderer(graphics),
      release = function(_, _) end,
    },
    frameKey = "composition-frame",
    sceneImageKey = "scene:test",
  }
  ApplicationPresentation.draw(graphics, resources, view, plan)
  local tiles = {}
  local sourceCellScales = {}
  for _, entry in ipairs(graphics.draws) do
    if
      type(entry.image) == "table"
      and type(entry.image.handle) == "string"
      and entry.image.handle:sub(1, 4) == "hud:"
      and type(entry.quad) == "table"
      and entry.quad.w == 64
      and entry.quad.h == 8
    then
      sourceCellScales[entry.image.handle] = entry.sy
    end
    if
      type(entry.image) == "table"
      and type(entry.image.handle) == "string"
      and entry.image.handle:sub(1, 4) == "hud:"
      and type(entry.quad) == "table"
      and entry.quad.w == 8
      and entry.quad.h == 8
      and isBarOrigin(entry.quad.x)
    then
      tiles[#tiles + 1] = { x = entry.quad.x, sy = entry.sy, key = entry.image.handle }
    end
  end
  table.sort(tiles, function(a, b)
    return a.x < b.x
  end)
  local sampled = {}
  for _, tile in ipairs(tiles) do
    sampled[#sampled + 1] = tile.x
    local sourceCellScale = assert(sourceCellScales[tile.key], "each dynamic tile belongs to source cell art")
    Assert.equal(tile.sy, sourceCellScale, "each dynamic tile uses its own HUD cell's compact transform")
  end
  table.sort(sampled)
  Assert.deepEqual(
    sampled,
    { (COMPONENT_BASE + 15) * 8, (COMPONENT_BASE + 15) * 8, (COMPONENT_BASE + 19) * 8, (COMPONENT_BASE + 19) * 8 },
    "compact tiles sample the same selection per side"
  )
  local paired = drawnDetail(view)
  local pairedTiles = 0
  for _, entry in ipairs(paired.draws) do
    if
      type(entry.image) == "table"
      and type(entry.image.handle) == "string"
      and entry.image.handle:sub(1, 4) == "hud:"
      and type(entry.quad) == "table"
      and entry.quad.w == 8
      and entry.quad.h == 8
      and isBarOrigin(entry.quad.x)
    then
      pairedTiles = pairedTiles + 1
      Assert.isTrue(entry.sy == nil or entry.sy == 1, "paired tiles patch full tile rows")
    end
  end
  Assert.equal(pairedTiles, 4, "the paired view draws the same four partial tiles unscaled")
end

function T.fainted_picture_leaves_its_sliding_health_box_in_the_paired_view()
  local normal = snapshot()
  local baseline = drawnDetail(normal)
  local sliding = snapshot()
  sliding.battlers[2].visible = false
  sliding.battlers[2].hudVisible = true
  sliding.battlers[2].hudOffsetX = -24
  local result = drawnDetail(sliding)
  local function firstHudX(graphics)
    for _, draw in ipairs(graphics.draws) do
      if type(draw.image) == "table" and draw.image.handle == "hud:enemy" then
        return draw.x
      end
    end
  end
  local baseX = firstHudX(baseline)
  local shiftedX = firstHudX(result)
  Assert.notNil(shiftedX, "the enemy health box remains while its picture is hidden")
  Assert.equal(shiftedX, baseX - 24, "the paired health box follows its native leftward slide")
end

function T.fainting_picture_preserves_source_crop_in_the_paired_view()
  local view = snapshot()
  local foe = view.battlers[2]
  foe.pictureVisible = true
  foe.pictureWidth = 80
  foe.pictureHeight = 64
  foe.pictureYOffset = 8
  local graphics = drawnDetail(view)
  local picture = nil
  for _, item in ipairs(graphics.pictureItems) do
    if item.kind ~= "shadow" and item.image.handle == "mon:FOE/0/male/plain/front" then
      picture = item
      break
    end
  end
  Assert.notNil(picture, "the partially visible foe reaches the picture pass")
  Assert.isTrue(picture.pictureVisible, "the picture pass uses the native crop")
  Assert.equal(picture.height, 64, "the picture pass preserves the remaining height")
  Assert.equal(picture.yOffset, 8, "the picture pass moves the picture down")
end

---@param view table internal semantic snapshot under drawing
---@param layout string? active lower menu layout under drawing
---@return table graphics behind one interaction draw
local function drawnInteraction(view, layout, opts)
  opts = opts or {}
  local graphics = FakeGraphics.new({})
  local text = recordingText()
  local resources = {
    graphics = graphics,
    text = text,
    windows = {
      background = { 0, 0, 0, 1 },
      drawWindow = function() end,
      drawApplicationFrame = function() end,
    },
    assets = {
      drawable = function(_, key)
        if key:match("^gauges:") ~= nil then
          return nil
        end
        return stagedDrawable(key)
      end,
      background = function()
        return { handle = "composed-bg3" }
      end,
      shadowRegion = function(_, size)
        return { size = size, x = 0, y = size * 16, width = 64, height = 16 }
      end,
      release = function(_, _) end,
    },
    frameKey = "composition-frame",
    sceneImageKey = "scene:test",
  }
  resources.assets.renderPictures = pictureRenderer(graphics, opts)
  -- Minimal single-plane layers keep the blend path out of the
  -- fixture: the menu still resolves its staged tilemaps per layout.
  -- Plane 2 is the retail disabled backdrop, so it stays up while the
  -- controls wait for input.
  local onePlane = { { plane = 2 } }
  view.menuLayers = view.menuLayers or { command = onePlane, moves = onePlane, target = onePlane }
  view.gaugeFamilies = view.gaugeFamilies
    or {
      player = { cells = { { objs = {} }, { objs = {} }, { objs = {} } } },
      enemy = { cells = { { objs = {} }, { objs = {} }, { objs = {} } } },
    }
  BattleRenderer.drawPane(resources, view, "interaction", { layout = layout or "command" }, {})
  return graphics
end

---@param graphics table fake drawing API behind inspection
---@return string[] control image handles drawn to the lower pane, excluding menu tilemaps
local function controlHandles(graphics)
  local found = {}
  for _, entry in ipairs(graphics.draws) do
    local image = entry.image
    if
      type(image) == "table"
      and type(image.handle) == "string"
      and image.handle:match("^menu:")
      and not image.handle:match(":screen:")
    then
      found[#found + 1] = image.handle
    end
  end
  return found
end

---@param graphics table fake drawing API behind inspection
---@return string[] menu tilemap handles drawn to the lower pane
local function tilemapHandles(graphics)
  local found = {}
  for _, entry in ipairs(graphics.draws) do
    local image = entry.image
    if type(image) == "table" and type(image.handle) == "string" and image.handle:match(":screen:") then
      found[#found + 1] = image.handle
    end
  end
  return found
end

-- The lower tilemaps stay up behind the encounter fade (their sampled
-- palettes carry the flash, never a fullscreen wash), but the controls
-- wait for command input.
function T.encounter_keeps_the_lower_tilemaps_up_without_a_wash()
  local running = snapshot({
    mode = "intro",
    battleKind = "wild",
    commands = {
      { id = "fight", enabled = true, label = "FIGHT" },
      { id = "bag", enabled = true, label = "BAG" },
      { id = "pokemon", enabled = true, label = "POKEMON" },
      { id = "run", enabled = true, label = "RUN" },
    },
    openingPresentation = {
      playerTrainerVisible = true,
      foeTrainerVisible = false,
      playerGaugeVisible = false,
      enemyGaugeVisible = false,
      trainerSlides = {},
      terrainSlides = {},
      encounterFrame = 15,
      encounterLower = { level = 6 },
    },
  })
  local graphics = drawnInteraction(running)
  Assert.equal(#graphics.rectangles, 0, "no wash covers the palette-faded tilemaps")
  Assert.isTrue(#tilemapHandles(graphics) > 0, "the tilemaps stay up behind the encounter fade")
  Assert.deepEqual(controlHandles(graphics), {}, "no command controls paint under the transition")
  local revealed = snapshot({
    mode = "intro",
    battleKind = "wild",
    commands = {
      { id = "fight", enabled = true, label = "FIGHT" },
      { id = "bag", enabled = true, label = "BAG" },
      { id = "pokemon", enabled = true, label = "POKEMON" },
      { id = "run", enabled = true, label = "RUN" },
    },
    openingPresentation = {
      playerTrainerVisible = true,
      foeTrainerVisible = false,
      playerGaugeVisible = false,
      enemyGaugeVisible = false,
      trainerSlides = {},
      terrainSlides = {},
      encounterFrame = 35,
      encounterLower = { whiteCoefficient = 8 },
    },
  })
  local white = drawnInteraction(revealed)
  Assert.equal(#white.rectangles, 0, "no wash covers the white reveal either")
  Assert.isTrue(#tilemapHandles(white) > 0, "the tilemaps stay up through the white reveal")
  local settled = snapshot({
    mode = "command",
    battleKind = "wild",
    commands = {
      { id = "fight", enabled = true, label = "FIGHT" },
      { id = "bag", enabled = true, label = "BAG" },
      { id = "pokemon", enabled = true, label = "POKEMON" },
      { id = "run", enabled = true, label = "RUN" },
    },
    openingPresentation = {
      playerTrainerVisible = false,
      foeTrainerVisible = false,
      playerGaugeVisible = true,
      enemyGaugeVisible = false,
      trainerSlides = {},
      terrainSlides = {},
    },
  })
  local open = drawnInteraction(settled)
  Assert.equal(#open.rectangles, 0, "no wash covers the lower pane once the encounter ends")
  Assert.isTrue(#controlHandles(open) > 0, "the command controls paint once command input opens")
end

-- The lower command controls paint only for command input: narration,
-- resolution, and outcome panes show tilemaps and gauges alone, so the
-- reveal never replays over already-visible controls.
function T.command_menu_paints_only_in_command_modes()
  local layouts = { command = "command", moves = "moves", target = "target" }
  for mode, layout in pairs(layouts) do
    local view = snapshot({
      mode = mode,
      battleKind = "wild",
      commands = {
        { id = "fight", enabled = true, label = "FIGHT" },
        { id = "bag", enabled = true, label = "BAG" },
        { id = "pokemon", enabled = true, label = "POKEMON" },
        { id = "run", enabled = true, label = "RUN" },
      },
      openingPresentation = {
        playerTrainerVisible = false,
        foeTrainerVisible = false,
        playerGaugeVisible = true,
        enemyGaugeVisible = false,
        trainerSlides = {},
        terrainSlides = {},
      },
    })
    local graphics = drawnInteraction(view, layout)
    Assert.isTrue(#controlHandles(graphics) > 0, "the " .. mode .. " controls paint for input")
    Assert.isTrue(#tilemapHandles(graphics) > 0, "the " .. mode .. " tilemaps paint for input")
    Assert.equal(#graphics.rectangles, 0, "no wash covers the " .. mode .. " menu")
  end
  for _, mode in ipairs({ "intro", "narration", "awaiting_resolution", "outcome" }) do
    local view = snapshot({
      mode = mode,
      battleKind = "wild",
      commands = {
        { id = "fight", enabled = true, label = "FIGHT" },
        { id = "bag", enabled = true, label = "BAG" },
        { id = "pokemon", enabled = true, label = "POKEMON" },
        { id = "run", enabled = true, label = "RUN" },
      },
      openingPresentation = {
        playerTrainerVisible = false,
        foeTrainerVisible = false,
        playerGaugeVisible = true,
        enemyGaugeVisible = false,
        trainerSlides = {},
        terrainSlides = {},
      },
    })
    local graphics = drawnInteraction(view, "command")
    Assert.deepEqual(controlHandles(graphics), {}, "no command controls paint in " .. mode)
    Assert.isTrue(#tilemapHandles(graphics) > 0, "the tilemaps stay up in " .. mode)
    Assert.equal(#graphics.rectangles, 0, "no wash covers the gauges in " .. mode)
  end
end

-- One typed composition frame carries the detail pane: particle
-- polygons precede battler pictures in native submission order, planes
-- and OBJ fragments carry content callbacks, and the layout stays
-- native. Production no longer serves the pictures-array path.
function T.detail_draw_builds_one_typed_composition_frame()
  local opts = {}
  local graphics = drawnDetail(snapshot(), opts)
  local frame = assert(opts.compositionFrame, "detail draws through one typed composition frame")
  Assert.equal(frame.engine, "main", "the detail pane composes on the main engine")
  Assert.equal(frame.layout.scale, 1, "detail keeps the native lattice")
  Assert.equal(frame.layout.offsetX, 0, "detail keeps the native horizontal origin")
  Assert.equal(frame.layout.offsetY, 0, "detail keeps the native vertical origin")
  local kinds = {}
  for _, primitive in ipairs(assert(frame.planes ~= nil and frame.primitives, "the frame carries its polygons")) do
    kinds[#kinds + 1] = primitive.kind or "particle"
  end
  local seenPicture = false
  for _, kind in ipairs(kinds) do
    if kind ~= "particle" then
      seenPicture = true
    elseif seenPicture then
      error("particle polygons precede battler pictures in native submission order", 0)
    end
  end
  Assert.isTrue(seenPicture, "battler pictures reach the shared 3D target")
  Assert.notNil(frame.planes.battlefield, "the scene rides the battlefield role")
  Assert.isTrue(#frame.objects > 0, "HUD content rides OBJ fragments")
  Assert.notNil(frame.animation, "compositor state rides the frame")
end

-- The native menu slide reaches the sub-engine frame exactly once: the
-- outside regions become window records and the per-plane scroll rides
-- the plane content, never a second window pass.
function T.interaction_slide_windows_reach_the_sub_engine_frame()
  local opts = {}
  local view = snapshot({
    mode = "command",
    commands = {
      { id = "fight", enabled = true, label = "FIGHT" },
      { id = "bag", enabled = true, label = "BAG" },
      { id = "pokemon", enabled = true, label = "POKEMON" },
      { id = "run", enabled = true, label = "RUN" },
    },
  })
  view.menuWindows = {
    edge = 174,
    outsideTop = { x = 1, y = 0, width = 63, height = 144 },
    outsideBottom = { x = 0, y = 174, width = 256, height = 18 },
    scroll = {
      [0] = { x = 64, topY = 0, bottomY = -30 },
      [1] = { x = 64, topY = 0, bottomY = -30 },
    },
  }
  local graphics = drawnInteraction(view, "command", opts)
  local frame = assert(opts.compositionFrame, "interaction draws through one typed sub frame")
  Assert.equal(frame.engine, "sub", "the interaction pane composes on the sub engine")
  local windows = assert(frame.animation.windows, "slide regions ride compositor window state")
  Assert.deepEqual(
    windows.win0,
    { x = 1, y = 0, width = 63, height = 144 },
    "the upper outside region selects window zero"
  )
  Assert.deepEqual(
    windows.win1,
    { x = 0, y = 174, width = 256, height = 18 },
    "the lower outside region selects window one"
  )
  Assert.isTrue(graphics ~= nil, "slide content still paints")
end

function T.detail_frame_planes_and_fragments_carry_stable_content_keys()
  -- The stationary battlefield resolves its admitted background art and
  -- effective scroll once, sharing that resolved input between the painter
  -- and the retention key. Genuinely absent ball and narration content
  -- omits its fragment/plane instead of holding retained stages volatile.
  -- The detail HUD stays volatile by scope decision (live HP/EXP/patches
  -- and ordering cannot be proved equal), while the stationary
  -- battlefield keeps its narrow proven key.
  local view = snapshot()
  local first = {}
  drawnDetail(view, first)
  local frame = assert(first.compositionFrame, "detail draws through one typed composition frame")
  local battlefieldKey = assert(frame.planes.battlefield.contentKey, "the stationary battlefield retains")
  Assert.isTrue(frame.planes.window == nil, "absent narration omits the window plane")
  Assert.equal(#frame.objects, 1, "absent ball omits its fragment, leaving the HUD fragment")
  Assert.isNil(frame.objects[1].contentKey, "the dynamic HUD stays volatile instead of risking stale pixels")
  local second = {}
  drawnDetail(view, second)
  local again = assert(second.compositionFrame, "the stable view draws again")
  Assert.equal(again.planes.battlefield.contentKey, battlefieldKey, "the stable battlefield keeps its key")
  Assert.isTrue(again.planes.window == nil, "absent narration still omits the window plane")
  Assert.equal(#again.objects, 1, "absent ball still omits its fragment")
  Assert.isNil(again.objects[1].contentKey, "the stable HUD stays volatile")
end

function T.sub_menu_slide_keys_follow_offsets()
  -- Menu planes and the interaction overlay stay volatile by scope
  -- decision (live icons, PP, targets, control art and feedback cannot be
  -- proved equal), while the gauges keep their narrow proven key behind
  -- shared resolved strip art.
  local view = snapshot({
    mode = "command",
    commands = {
      { id = "fight", enabled = true, label = "FIGHT" },
      { id = "bag", enabled = true, label = "BAG" },
      { id = "pokemon", enabled = true, label = "POKEMON" },
      { id = "run", enabled = true, label = "RUN" },
    },
  })
  view.menuLayers = {
    command = { { plane = 0 }, { plane = 1 } },
    moves = { { plane = 0 }, { plane = 1 } },
    target = { { plane = 0 }, { plane = 1 } },
  }
  view.menuWindows = {
    edge = 174,
    outsideTop = { x = 1, y = 0, width = 63, height = 144 },
    outsideBottom = { x = 0, y = 174, width = 256, height = 18 },
    scroll = {
      [0] = { x = 64, topY = 0, bottomY = -30 },
      [1] = { x = 64, topY = 0, bottomY = -30 },
    },
  }
  local first = {}
  drawnInteraction(view, "command", first)
  local frame = assert(first.compositionFrame, "interaction draws through one typed sub frame")
  Assert.isNil(frame.planes.menu.contentKey, "the dynamic menu plane stays volatile instead of risking stale pixels")
  local overlay, gauges = nil, nil
  for _, fragment in ipairs(frame.objects) do
    if fragment.submissionOrder == 1 then
      overlay = fragment
    elseif fragment.submissionOrder == 2 then
      gauges = fragment
    end
  end
  Assert.notNil(overlay, "the control overlay rides its own fragment")
  Assert.isNil(overlay.contentKey, "the interaction overlay stays volatile (live icons/PP/targets)")
  Assert.notNil(gauges, "the gauges ride their own fragment")
  local gaugeKey = assert(gauges.contentKey, "the gauge fragment names its paint inputs")
  local second = {}
  drawnInteraction(view, "command", second)
  Assert.isNil(second.compositionFrame.planes.menu.contentKey, "the stable menu plane stays volatile")
  Assert.isNil(second.compositionFrame.objects[1].contentKey, "the stable overlay stays volatile")
  Assert.equal(second.compositionFrame.objects[2].contentKey, gaugeKey, "the stable gauges keep their key")
  view.menuWindows.scroll[0].x = 72
  local shifted = {}
  drawnInteraction(view, "command", shifted)
  Assert.isNil(
    shifted.compositionFrame.planes.menu.contentKey,
    "the shifted slide stays volatile (repaints with its offsets)"
  )
  view.ownBalls = { 1, 0, 0, 0, 0, 0 }
  local gauged = {}
  drawnInteraction(view, "command", gauged)
  Assert.isTrue(gauged.compositionFrame.objects[2].contentKey ~= gaugeKey, "the gauge key follows its ball states")
end

-- F01: the touch command overlay stays volatile across live icon and PP
-- changes. A hidden cursor (cursorTick 0) cannot incidentally dirty the
-- overlay, so a key omitting the icon frame/PP would freeze or hide the
-- command icon. The overlay carries no content key; every icon
-- pending-to-ready and frame advance repaints through the painter.
function T.interaction_overlay_repaints_live_icons_and_pp_without_a_key()
  local iconFrame = nil ---@type integer? nil while the icon asset is pending
  local function drawTouch(touchView, out, layout)
    out = out or {}
    out._drawables = out._drawables or {}
    local graphics = FakeGraphics.new({})
    local text = recordingText()
    out.text = text
    local resources = {
      graphics = graphics,
      text = text,
      windows = {
        background = { 0, 0, 0, 1 },
        drawWindow = function() end,
        drawApplicationFrame = function() end,
      },
      assets = {
        drawable = function(_, key)
          if key:match("^battle:icon:") ~= nil then
            if iconFrame == nil then
              return nil
            end
            if out._drawables[key] == nil then
              local icon = stagedDrawable(key)
              -- Production icons are native 32-pixel sprites; the shared
              -- staged stand-in is 80 pixels, so shrink the test handle
              -- to the asserted extent without touching production art.
              icon.width, icon.height = 32, 32
              out._drawables[key] = icon
            end
            return out._drawables[key]
          end
          if key:match("^gauges:") ~= nil then
            return nil
          end
          if out._drawables[key] == nil then
            out._drawables[key] = stagedDrawable(key)
          end
          return out._drawables[key]
        end,
        background = function()
          return { handle = "composed-bg3" }
        end,
        shadowRegion = function(_, size)
          return { size = size, x = 0, y = size * 16, width = 64, height = 16 }
        end,
        release = function(_, _) end,
      },
      frameKey = "composition-frame",
      sceneImageKey = "scene:test",
    }
    resources.assets.renderPictures = pictureRenderer(graphics, out)
    local onePlane = { { plane = 2 } }
    touchView.menuLayers = touchView.menuLayers or { command = onePlane, moves = onePlane, target = onePlane }
    touchView.gaugeFamilies = touchView.gaugeFamilies
      or {
        player = { cells = { { objs = {} }, { objs = {} }, { objs = {} } } },
        enemy = { cells = { { objs = {} }, { objs = {} }, { objs = {} } } },
      }
    BattleRenderer.drawPane(resources, touchView, "interaction", { layout = layout or "command" }, {})
    out.graphics = graphics
    return out
  end
  local function touchView(overrides)
    local base = snapshot({
      mode = "command",
      selection = "fight",
      cursorVisible = false,
      cursorTick = 0,
      commands = {
        { id = "fight", enabled = true, label = "FIGHT" },
        { id = "bag", enabled = true, label = "BAG" },
        { id = "pokemon", enabled = true, label = "POKEMON" },
        { id = "run", enabled = true, label = "RUN" },
      },
      moves = {
        { slot = 0, name = "TACKLE", pp = 35, maxPp = 35, moveType = "NORMAL", enabled = true },
      },
      commandIcon = { key = "lead", frameIndex = 1, rightOfLabel = false },
    })
    if overrides ~= nil then
      for key, value in pairs(overrides) do
        base[key] = value
      end
    end
    return base
  end
  local function iconHandles(graphics)
    local found = {}
    for _, entry in ipairs(graphics.draws) do
      local image = entry.image
      if type(image) == "table" and type(image.handle) == "string" and image.handle:match("^battle:icon:") then
        found[#found + 1] = image.handle
      end
    end
    return found
  end
  local function ppTexts(text)
    local found = {}
    for _, draw in ipairs(text.draws) do
      if draw.content == "35/35" or draw.content == "30/35" then
        found[#found + 1] = draw.content
      end
    end
    return found
  end
  -- Pending icon: no command icon paints, and the overlay stays volatile.
  local view = touchView()
  local pending = drawTouch(view, {})
  Assert.deepEqual(iconHandles(pending.graphics), {}, "a pending icon paints no command icon")
  local overlayKeyless = false
  for _, fragment in ipairs(assert(pending.compositionFrame, "interaction frames").objects) do
    if fragment.submissionOrder == 1 then
      Assert.isNil(fragment.contentKey, "the touch overlay carries no content key")
      overlayKeyless = true
    end
  end
  Assert.isTrue(overlayKeyless, "the overlay fragment rides its own volatile slot")
  -- Adopt the first frame with all other OBJ inputs unchanged: the icon
  -- appears and matches a fresh pass.
  iconFrame = 1
  local framed = drawTouch(touchView(), {})
  Assert.deepEqual(iconHandles(framed.graphics), { "battle:icon:lead:frame:1" }, "the adopted first icon frame paints")
  -- Advance to the second frame with settled labels, hidden cursor and
  -- stable gauges: the new frame must repaint, never reuse old pixels.
  iconFrame = 2
  local advanced = drawTouch(touchView({ commandIcon = { key = "lead", frameIndex = 2, rightOfLabel = false } }), {})
  Assert.deepEqual(
    iconHandles(advanced.graphics),
    { "battle:icon:lead:frame:2" },
    "the second icon frame replaces the first with identical surrounding inputs"
  )
  -- PP changes repaint through the same volatile overlay (moves layout
  -- owns the PP slots; command layout owns the icon above).
  iconFrame = 1
  local fullMoves = touchView({ mode = "moves" })
  fullMoves.menuLayers = nil
  local full = drawTouch(fullMoves, {}, "moves")
  Assert.deepEqual(ppTexts(full.text), { "35/35" }, "full PP prints its current/maximum pair")
  local spentMoves = {
    { slot = 0, name = "TACKLE", pp = 30, maxPp = 35, moveType = "NORMAL", enabled = true },
  }
  local spentView = touchView({ mode = "moves", moves = spentMoves })
  spentView.menuLayers = nil
  local spent = drawTouch(spentView, {}, "moves")
  Assert.deepEqual(ppTexts(spent.text), { "30/35" }, "spent PP repaints its current/maximum pair")
end

-- The native safari detail paints the ball-counter bar and its two
-- localized windows in place of the player health box: no ordinary
-- player composite, name, or digit tiles draw, the enemy box keeps
-- its composite, and the printer ink rides the safari palette bank.
function T.safari_detail_prints_the_counter_without_health_work()
  local manifest = ManifestFixture.manifest()
  local view = snapshot({
    battleKind = "safari",
    safariBalls = 9,
    safariLabelText = "SAFARI BALLS",
    safariRemainingText = "Left:  9",
  })
  local section = manifest.hud.safari
  section.cells = {
    {
      objs = {
        {
          x = -64,
          y = -32,
          tile = 0,
          width = 64,
          height = 64,
          palette = 0,
          priority = 0,
          affine = false,
          flipH = false,
          flipV = false,
          disabled = false,
          objMode = "normal",
          mosaic = false,
          colorMode = "16-color",
        },
        {
          x = 0,
          y = -32,
          tile = 64,
          width = 64,
          height = 64,
          palette = 0,
          priority = 0,
          affine = false,
          flipH = false,
          flipV = false,
          disabled = false,
          objMode = "normal",
          mosaic = false,
          colorMode = "16-color",
        },
      },
    },
  }
  section.animation = { playMode = "forward_loop", loopStartFrameIdx = 0, frames = { { cell = 0, duration = 0 } } }
  view.hudSections.player = section
  local opts = {}
  local graphics = drawnDetail(view, opts)
  local handles = {}
  for _, entry in ipairs(graphics.draws) do
    if type(entry.image) == "table" and type(entry.image.handle) == "string" then
      handles[entry.image.handle] = true
    end
  end
  Assert.isTrue(handles["hud:safari"] == true, "the native detail draws the ball-counter bar")
  Assert.isTrue(handles["hud:player"] ~= true, "the ordinary player composite never draws for safari")
  Assert.isTrue(handles["hud:enemy"] == true, "the enemy composite keeps drawing")
  local printed = {}
  local labelPalette = nil
  for _, draw in ipairs(opts.text.draws) do
    printed[draw.content] = true
    if draw.content == "SAFARI BALLS" and labelPalette == nil then
      labelPalette = draw.palette
    end
  end
  Assert.isTrue(printed["SAFARI BALLS"] == true, "the label window prints its localized label")
  Assert.isTrue(printed["Left:  9"] == true, "the remaining window prints the presented counter")
  Assert.isTrue(printed["LEAD"] ~= true, "the safari bar never prints the battler name")
  Assert.notNil(labelPalette, "the safari windows print through their palette bank")
  local foreground = assert(labelPalette).foreground
  Assert.equal(foreground.r, 224, "the foreground rides safari palette slot 14")
  Assert.equal(foreground.g, 112, "the foreground rides safari palette slot 14")
  Assert.equal(foreground.b, 56, "the foreground rides safari palette slot 14")
end

return { tests = T }
