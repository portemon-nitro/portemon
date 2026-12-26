-- Controller coverage for the battle screen through the real runtime:
-- mode walking with reentrant edges, source identity maps, empty and
-- unusable slots with their reasons, narration acknowledgement
-- consumption, input-key rules, per-case overrides, the selection arrow
-- cycle, screen-level draw restoration, and sealed projected fragments.
-- Synthetic fixtures only.

local Assert = require("tests.support.Assert")
local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local BattleScreenInterface = require("game.hgss.src.battle.BattleScreenInterface")
local CompositionFrameDrain = require("tests.support.CompositionFrameDrain")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local FakeGraphics = require("tests.support.FakeGraphics")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local ItemFixture = require("libs.items.tests.item_fixture")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MonCache = require("libs.assets.src.MonCache")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")
local PartyPresentationFixture = require("tests.support.PartyPresentationFixture")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local SourceTick = require("libs.hgss.src.field.SourceTick")

local T = {}

local function completeSourceParticipantRoster(port)
  local present = port.present
  port.present = function(packet)
    for _, view in ipairs({ packet.before, packet.after }) do
      if type(view) == "table" and view.participants == nil then
        view.participants = {}
      end
    end
    return present(packet)
  end
end

function T.trainer_slide_renderer_uses_the_staged_picture_and_source_position()
  local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")
  local graphics = FakeGraphics.new({})
  local requested = {}
  local function picture(handle)
    return {
      handle = handle,
      getWidth = function()
        return 80
      end,
      getHeight = function()
        return 80
      end,
    }
  end
  local firstFrame = picture("trainer-frame-0")
  local secondFrame = picture("trainer-frame-1")
  local resources = {
    graphics = graphics,
    text = {
      measure = function()
        return { width = 0, height = 0 }
      end,
      drawText = function() end,
    },
    windows = { drawWindow = function() end },
    assets = {
      drawable = function(_, key)
        requested[#requested + 1] = key
        if key == "trainer:back:ethan" then
          return firstFrame
        elseif key == "trainer:back:ethan:frame:1" then
          return secondFrame
        elseif key == "trainer:front:YOUNGSTER" then
          return firstFrame
        end
        return nil
      end,
      renderPictures = function(_, _, frame)
        CompositionFrameDrain.drain(graphics, frame)
        return { handle = "picture-pass" }
      end,
    },
    sceneImageKey = "unused",
    frameKey = "frame",
  }
  local view = {
    battlers = {},
    effectInstances = {},
    openingPresentation = {
      playerTrainerVisible = false,
      foeTrainerVisible = false,
      trainerSlides = {
        {
          role = "player",
          selector = "back:ethan",
          drawableKey = "trainer:back:ethan",
          x = 42,
          y = 18,
          frame = 0,
          phase = "intro-slide",
          visible = true,
        },
        {
          role = "foe",
          selector = "front:YOUNGSTER",
          drawableKey = "trainer:front:YOUNGSTER",
          x = 82,
          y = 18,
          frame = 0,
          phase = "intro-slide",
          visible = true,
        },
      },
    },
  }
  BattleRenderer.drawPane(resources, view, "detail", {}, {})
  Assert.equal(requested[2], "trainer:back:ethan", "the player slide resolves its exact backpic key first")
  Assert.equal(graphics.draws[1].x, 42, "the player trainer uses its source-pixel x")
  Assert.equal(graphics.draws[1].y, 18, "the player trainer uses its source-pixel y")
  Assert.equal(requested[3], "trainer:front:YOUNGSTER", "the foe slide resolves after the player slide")
  Assert.equal(graphics.draws[2].x, 82, "the foe trainer uses its source-pixel x")
  Assert.equal(graphics.draws[2].y, 18, "the foe trainer uses its source-pixel y")
  view.openingPresentation.trainerSlides[1].frame = 1
  view.openingPresentation.trainerSlides[1].drawableKey = "trainer:back:ethan:frame:1"
  requested = {}
  for index = #graphics.draws, 1, -1 do
    table.remove(graphics.draws, index)
  end
  BattleRenderer.drawPane(resources, view, "detail", {}, {})
  Assert.equal(
    graphics.draws[1].image.handle,
    "trainer-frame-1",
    "the rendered trainer bitmap changes with its source animation frame"
  )
  Assert.equal(requested[2], "trainer:back:ethan:frame:1", "the selected frame resolves its staged source image")
  view.openingPresentation.trainerSlides[1].visible = false
  view.openingPresentation.trainerSlides[2].visible = false
  requested = {}
  for index = #graphics.draws, 1, -1 do
    table.remove(graphics.draws, index)
  end
  BattleRenderer.drawPane(resources, view, "detail", {}, {})
  Assert.equal(#requested, 1, "hidden slides do not resolve their pictures")
  for _, entry in ipairs(graphics.draws) do
    local handle = type(entry.image) == "table" and entry.image.handle or nil
    Assert.isFalse(handle == "trainer-frame-0" or handle == "trainer-frame-1", "a hidden trainer slide draws no sprite")
  end
  -- A trainer slid back in mid-battle must draw: its missing frame fails
  -- loudly instead of leaving an invisible trainer on screen.
  view.openingPresentation.trainerSlides[2].visible = true
  view.openingPresentation.trainerSlides[2].drawRequired = true
  view.openingPresentation.trainerSlides[2].drawableKey = "trainer:front:YOUNGSTER:frame:3"
  local ok, err = pcall(BattleRenderer.drawPane, resources, view, "detail", {}, {})
  Assert.isFalse(ok, "a required trainer frame that does not resolve fails the draw")
  Assert.isTrue(
    tostring(err):find("trainer:front:YOUNGSTER:frame:3", 1, true) ~= nil,
    "the failure names the missing trainer frame"
  )
end

function T.opening_terrain_sprites_draw_over_the_unbaked_intro_scene()
  local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")
  local graphics = FakeGraphics.new({})
  local function image(handle)
    return {
      handle = handle,
      getWidth = function()
        return 256
      end,
      getHeight = function()
        return 192
      end,
    }
  end
  local resources = {
    graphics = graphics,
    text = {
      measure = function()
        return { width = 0, height = 0 }
      end,
      drawText = function() end,
    },
    windows = { drawWindow = function() end },
    assets = {
      drawable = function()
        return image("final-scene")
      end,
      renderPictures = function(_, _, frame)
        CompositionFrameDrain.drain(graphics, frame)
        return { handle = "picture-pass" }
      end,
    },
    sceneImageKey = "final-scene",
    frameKey = "frame",
  }
  local view = {
    battlers = {},
    effectInstances = {},
    introScene = image("intro-scene"),
    terrainSprites = {
      player = { drawable = image("player-terrain"), origin = { x = -32, y = -16 } },
      foe = { drawable = image("foe-terrain"), origin = { x = -32, y = -16 } },
    },
    openingPresentation = {
      playerTrainerVisible = false,
      foeTrainerVisible = false,
      terrainSlides = {
        { role = "player", x = 336, y = 136, visible = true },
        { role = "foe", x = -80, y = 88, visible = true },
      },
    },
  }
  BattleRenderer.drawPane(resources, view, "detail", {}, {})
  local order, byHandle = {}, {}
  for _, draw in ipairs(graphics.draws) do
    local handle = type(draw.image) == "table" and draw.image.handle or nil
    if handle ~= nil and handle ~= "picture-pass" then
      order[#order + 1] = handle
      byHandle[handle] = draw
    end
  end
  Assert.deepEqual(order, { "intro-scene", "player-terrain", "foe-terrain" }, "unbaked BG3 draws below both bases")
  Assert.deepEqual(
    { byHandle["player-terrain"].x, byHandle["player-terrain"].y },
    { 336 - 32, 136 - 16 },
    "the player base raster includes its cell origin"
  )
  Assert.deepEqual(
    { byHandle["foe-terrain"].x, byHandle["foe-terrain"].y },
    { -80 - 32, 88 - 16 },
    "the foe base raster includes its cell origin"
  )
end

function T.ball_throw_renderer_uses_the_staged_frame_and_source_position()
  local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")
  local graphics = FakeGraphics.new({})
  local requested = {}
  local image = {
    getWidth = function()
      return 16
    end,
    getHeight = function()
      return 16
    end,
  }
  local burst = {
    getDimensions = function()
      return 32, 32
    end,
  }
  local drawables = { ["battle-ball:ULTRA_BALL:3"] = image, ["battle-ball-open:ULTRA_BALL:2"] = burst }
  local resources = {
    graphics = graphics,
    text = {
      measure = function()
        return { width = 0, height = 0 }
      end,
      drawText = function() end,
    },
    windows = { drawWindow = function() end },
    assets = {
      drawable = function(_, key)
        requested[#requested + 1] = key
        return drawables[key]
      end,
      renderPictures = function(_, _, frame)
        CompositionFrameDrain.drain(graphics, frame)
        return { handle = "picture-pass" }
      end,
    },
    sceneImageKey = "unused",
    frameKey = "frame",
  }
  local view = {
    battlers = {},
    effectInstances = {},
    openingPresentation = {
      playerTrainerVisible = false,
      foeTrainerVisible = false,
      ballThrow = {
        selector = "ball:ULTRA_BALL",
        x = 74,
        y = 103,
        drawableKey = "battle-ball:ULTRA_BALL:3",
        rotation = 0,
        visible = true,
      },
    },
  }
  BattleRenderer.drawPane(resources, view, "detail", {}, {})
  Assert.equal(requested[2], "battle-ball:ULTRA_BALL:3", "the source frame resolves its exact staged image")
  local drawn = assert(graphics.draws[1], "the staged ball bitmap reaches the renderer")
  Assert.equal(drawn.image, image, "the selected staged ball bitmap reaches the renderer")
  Assert.equal(drawn.x, 74, "the ball uses the cue's source-pixel x")
  Assert.equal(drawn.y, 103, "the ball uses the cue's source-pixel y")
  Assert.equal(drawn.ox, 8, "a throw cell centers on its own width")
  Assert.equal(drawn.oy, 8, "a throw cell centers on its own height")
  -- The opening animation's burst cell is 32x32: it anchors at its own
  -- center rather than the throw cells' eight-pixel origin.
  requested = {}
  view.openingPresentation.ballThrow.drawableKey = "battle-ball-open:ULTRA_BALL:2"
  local openingDraw = #graphics.draws + 1
  BattleRenderer.drawPane(resources, view, "detail", {}, {})
  Assert.equal(requested[2], "battle-ball-open:ULTRA_BALL:2", "the opening cell resolves its staged image")
  local opened = assert(graphics.draws[openingDraw], "the ball opening cell draws")
  Assert.equal(opened.image, burst, "the opening cell reaches the renderer")
  Assert.equal(opened.ox, 16, "the burst cell centers on its own width")
  Assert.equal(opened.oy, 16, "the burst cell centers on its own height")
  view.openingPresentation.ballThrow.visible = false
  requested = {}
  for index = #graphics.draws, 1, -1 do
    table.remove(graphics.draws, index)
  end
  BattleRenderer.drawPane(resources, view, "detail", {}, {})
  Assert.isFalse(requested[2] == "battle-ball-open:ULTRA_BALL:2", "a hidden ball does not resolve its frame")
  for _, entry in ipairs(graphics.draws) do
    Assert.isFalse(entry.image == image or entry.image == burst, "a hidden ball draws no sprite")
  end
  -- Concurrent mode-5 recalls each draw their own ball actor in battler
  -- order beside the thrown ball.
  view.openingPresentation.recallBalls = {
    [4] = {
      selector = "ball:ULTRA_BALL",
      x = 200,
      y = 40,
      drawableKey = "battle-ball:ULTRA_BALL:3",
      rotation = 0,
      visible = true,
    },
    [3] = {
      selector = "ball:ULTRA_BALL",
      x = 160,
      y = 50,
      drawableKey = "battle-ball:ULTRA_BALL:3",
      rotation = 0,
      visible = true,
    },
  }
  for index = #graphics.draws, 1, -1 do
    table.remove(graphics.draws, index)
  end
  BattleRenderer.drawPane(resources, view, "detail", {}, {})
  local recallDraws = {}
  for _, entry in ipairs(graphics.draws) do
    if entry.image == image then
      recallDraws[#recallDraws + 1] = { entry.x, entry.y }
    end
  end
  Assert.deepEqual(recallDraws, { { 160, 50 }, { 200, 40 } }, "each recall ball draws once in battler order")
end

-- The source send-out ball blends its palette toward white while the
-- flash runs. The renderer draws the staged cell through the battle-owned
-- palette-fade shader with the source coefficient and returns the neutral
-- shader afterwards; a ball without a flash draws unshaded.
function T.ball_palette_flash_draws_through_the_source_blend_shader()
  local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")
  local graphics = FakeGraphics.new({})
  local ball = {
    getWidth = function()
      return 16
    end,
    getHeight = function()
      return 16
    end,
  }
  local resources = {
    graphics = graphics,
    text = {
      measure = function()
        return { width = 0, height = 0 }
      end,
      drawText = function() end,
    },
    windows = { drawWindow = function() end },
    assets = {
      drawable = function()
        return ball
      end,
      renderPictures = function(_, _, frame)
        CompositionFrameDrain.drain(graphics, frame)
        return { handle = "picture-pass" }
      end,
    },
    sceneImageKey = "unused",
    frameKey = "frame",
  }
  local view = {
    battlers = {},
    effectInstances = {},
    openingPresentation = {
      playerTrainerVisible = false,
      foeTrainerVisible = false,
      ballThrow = {
        selector = "ball:POKE_BALL",
        x = 64,
        y = 144,
        drawableKey = "battle-ball:POKE_BALL:0",
        rotation = 0,
        visible = true,
        paletteFlash = 8,
      },
    },
  }
  BattleRenderer.drawPane(resources, view, "detail", {}, {})
  local shader = assert(graphics.shaders[1], "the ball flash compiles its source blend shader")
  local sent = {}
  for _, entry in ipairs(shader.sends) do
    sent[entry.name] = entry.value
  end
  Assert.deepEqual(sent.u_fadeTarget, { 1, 1, 1 }, "the blend targets source white")
  Assert.equal(sent.u_fadeCoefficient, 8, "the blend carries the source coefficient")
  Assert.equal(sent.u_usePalette, false, "a straight ball cell samples its texels directly")
  Assert.equal(graphics.getShader(), nil, "the neutral shader returns after the ball draw")
  local drawn = assert(graphics.draws[1], "the flashing ball still draws its staged cell")
  Assert.equal(drawn.image, ball, "the staged ball reaches the shaded draw")
  -- A pooled borrow draws its staged pixels under the same shader while
  -- keeping the shared exact-sampling rule.
  local filters = {}
  local raw = {
    getWidth = function()
      return 16
    end,
    getHeight = function()
      return 16
    end,
    setFilter = function(_, min, mag)
      filters[#filters + 1] = { min, mag }
    end,
  }
  resources.assets.drawable = function()
    return {
      kind = "rgba8",
      width = 16,
      height = 16,
      image = raw,
      drawQuad = function() end,
      draw = function() end,
    }
  end
  view.openingPresentation.ballThrow.paletteFlash = 10
  BattleRenderer.drawPane(resources, view, "detail", {}, {})
  local borrowed = false
  for _, entry in ipairs(graphics.draws) do
    borrowed = borrowed or entry.image == raw
  end
  Assert.isTrue(borrowed, "a borrowed ball draws its staged pixels under the flash")
  Assert.deepEqual(filters[1], { "nearest", "nearest" }, "the borrowed ball keeps exact sampling")
  Assert.equal(graphics.shaders[2], nil, "the cached shader serves the borrowed cell")
  -- An indexed borrow resolves its index bytes through its exact palette
  -- before the blend, so the flash never shows raw palette slots.
  local paletteFilters = {}
  local palette = {
    getWidth = function()
      return 16
    end,
    setFilter = function(_, min, mag)
      paletteFilters[#paletteFilters + 1] = { min, mag }
    end,
  }
  resources.assets.drawable = function()
    return {
      kind = "r8",
      width = 16,
      height = 16,
      image = raw,
      palette = palette,
      drawQuad = function() end,
      draw = function() end,
    }
  end
  shader.sends = {}
  view.openingPresentation.ballThrow.paletteFlash = 12
  BattleRenderer.drawPane(resources, view, "detail", {}, {})
  sent = {}
  for _, entry in ipairs(shader.sends) do
    sent[entry.name] = entry.value
  end
  Assert.equal(sent.u_coverageSource, false, "an ordinary indexed texture keeps palette alpha")
  Assert.equal(sent.u_usePalette, true, "an indexed ball cell samples through its palette")
  Assert.equal(sent.u_palette, palette, "the indexed ball binds its exact palette")
  Assert.equal(sent.u_paletteCount, 16, "the indexed ball binds its palette width")
  Assert.equal(sent.u_paletteOffset, 0, "the indexed ball selects its whole palette")
  Assert.equal(sent.u_fadeCoefficient, 12, "the indexed ball keeps the source coefficient")
  Assert.deepEqual(paletteFilters[1], { "nearest", "nearest" }, "the indexed palette keeps exact sampling")
  Assert.equal(graphics.getShader(), nil, "the neutral shader returns after the indexed ball draw")
  -- A coverage-bearing indexed source asks the shared blend for its own
  -- alpha instead of the palette alpha.
  resources.assets.drawable = function()
    return {
      kind = "r8",
      coverage = true,
      width = 16,
      height = 16,
      image = raw,
      palette = palette,
      drawQuad = function() end,
      draw = function() end,
    }
  end
  shader.sends = {}
  BattleRenderer.drawPane(resources, view, "detail", {}, {})
  sent = {}
  for _, entry in ipairs(shader.sends) do
    sent[entry.name] = entry.value
  end
  Assert.equal(sent.u_coverageSource, true, "a coverage-bearing indexed ball keeps its source alpha")
  view.openingPresentation.ballThrow.paletteFlash = nil
  BattleRenderer.drawPane(resources, view, "detail", {}, {})
  Assert.equal(graphics.shaders[2], nil, "an unflashed ball compiles no shader")
end

local TICK = SourceTick.DT

local STATE_MODULE = "game.hgss.src.battle.BattleScreenState"
local MODEL_MODULE = "game.hgss.src.battle.BattlePresentationModel"
local RUNTIME_MODULE = "game.hgss.src.battle.BattleRuntime"
local SCENARIO_FACTORY_MODULE = "libs.hgss.src.battle.HgssBattleScenarioFactory"
local BattlePresentationManifestFixture = require("tests.support.BattlePresentationManifestFixture")

local function battleManifest()
  -- Screens bind one launch view, never the global inventory: the exact
  -- backpic, foe front, and ball behind these rigs stage as launch
  -- entries while every other core section stays borrowed.
  return BattlePresentationManifestFixture.launchView(
    { "back:PKMN_TRAINER_ETHAN", "front:YOUNGSTER" },
    { "ball:POKE_BALL", "ball:SPORT_BALL" }
  )
end
-- Bar patches name component-relative source tiles: recorded bar tiles
-- below subtract the staged component base beside the icon tiles.
local COMPONENT_BASE = battleManifest().hud.player.componentBase

local function fakeImageWidth(image)
  return image.width
end

local function fakeImageHeight(image)
  return image.height
end

local function fakeImageDimensions(image)
  return image.width, image.height
end

local function fakeImageSetFilter() end

local function fakeDrawable(key, width, height)
  local hudImage = key:match("^hud:") ~= nil
  return {
    handle = key,
    width = width or (hudImage and 1648 or 80),
    height = height or (hudImage and 8 or 80),
    getWidth = fakeImageWidth,
    getHeight = fakeImageHeight,
    getDimensions = fakeImageDimensions,
    setFilter = fakeImageSetFilter,
  }
end

---@param species string
---@param level integer
---@param seed integer
---@return table full mon-domain record with a single known move
local function foeRecord(species, level, seed)
  local catalog = CatalogFixture.makeCatalog()
  local factory = CatalogFixture.makeFactory(seed, catalog)
  local record = factory:createNormal(CatalogFixture.normalRequest({ species = species, level = level }))
  record.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  return record
end

---@return table live party owner holding the described pair
local function makeParty(leadSpec, reserveSpec, leadPp, extraLeadMove)
  local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
  local catalog = CatalogFixture.makeCatalog()
  local owner = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0x22222222):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
    mapSection = 7,
    date = CatalogFixture.metDate(),
  })
  for index, member in ipairs({ leadSpec, reserveSpec }) do
    local factory = CatalogFixture.makeFactory(member.seed, catalog)
    local req = { species = member.species, level = member.level }
    if member.ability ~= nil then
      req.ability = member.ability
    end
    local record = factory:createNormal(CatalogFixture.normalRequest(req))
    local pp = 35
    if index == 1 and leadPp ~= nil then
      pp = leadPp
    end
    record.moves = { { move = "TACKLE", pp = pp, ppUps = 0 } }
    if index == 1 and extraLeadMove ~= nil then
      record.moves[2] = extraLeadMove
    end
    Assert.isTrue(owner:addMon(record), "the command path needs its live party member")
  end
  return owner
end

---@return table dual-surface display facts
local function dualMeasurement()
  return {
    width = 256,
    height = 384,
    topology = ScreenTopology.dualDisplay(
      { id = "main", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
      { id = "lower", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" },
      "battle-screen-command-test:dual"
    ),
    pixelRatio = 1,
    signature = "battle-screen-command-test:dual",
  }
end

---@return table caller-owned single-surface display facts for compact layout checks
local function compactMeasurement()
  return {
    width = 256,
    height = 192,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = 256, height = 192 },
      touch = true,
      role = "world",
    }),
    pixelRatio = 1,
    signature = "battle-screen-command-test:compact",
  }
end

---@return table recording text boundary with drawn content
local function recordingText()
  local text = { draws = {} }
  function text.measure(content)
    return { width = 8 * #tostring(content), height = 16 }
  end
  function text.drawText(content, x, y)
    text.draws[#text.draws + 1] = { content = tostring(content), x = x, y = y }
  end
  function text.drawTextForRole(role, content, x, y, colors)
    text.draws[#text.draws + 1] = { role = role, content = tostring(content), x = x, y = y, colors = colors }
  end
  function text.measureForRole(_, content)
    return { width = 8 * #tostring(content), height = 16 }
  end
  return text
end

-- Composition frames and their primitives are valid only for their own
-- render, so the recording keeps a detached copy of each submitted
-- primitive (vertices and color included) for later assertions.
---@param frame table<string, unknown> typed composition frame under rendering
---@return table<string, unknown> detached frame record
local function detachedFrame(frame)
  local copy = {}
  for key, value in pairs(frame) do
    copy[key] = value
  end
  local primitives = {}
  for index, primitive in ipairs(frame.primitives or {}) do
    local record = {}
    for key, value in pairs(primitive) do
      record[key] = value
    end
    if type(primitive.vertices) == "table" then
      record.vertices = {}
      for vertexIndex, vertex in ipairs(primitive.vertices) do
        local vertexCopy = {}
        for key, value in pairs(vertex) do
          vertexCopy[key] = value
        end
        record.vertices[vertexIndex] = vertexCopy
      end
    end
    if type(primitive.color5) == "table" then
      record.color5 = { r = primitive.color5.r, g = primitive.color5.g, b = primitive.color5.b }
    end
    primitives[index] = record
  end
  copy.primitives = primitives
  return copy
end

---@param opts table? rig options: leadPp, overrides, seed
---@return table live rig with the runtime, screen, and submit log
-- Headless composition runs without GPU targets: the seeded pass drains
-- plane and OBJ content through the recording boundary and records each
-- typed frame, so content assertions observe the same draws production
-- composes. Real pixels stay in the graphics layer.
---@param rig table live screen rig under test driving
local function seedHeadlessPass(rig)
  local screen = assert(rig.screen, "the rig carries its battle screen")
  rig.frames = {}
  screen._assets._picturePass = {
    render = function(_, graphics, frame)
      rig.frames[#rig.frames + 1] = detachedFrame(frame)
      CompositionFrameDrain.drain(graphics, frame)
      for _, primitive in ipairs(frame.primitives or {}) do
        local handle = primitive.image or primitive.material
        local image = type(handle) == "table" and (handle.image or handle) or handle
        local minX, minY = nil, nil
        for _, vertex in ipairs(primitive.vertices or {}) do
          local x = math.floor((vertex.clipX / 4096 + 1) * 128 * 2 ^ 20 + 0.5) / 2 ^ 20
          local y = math.floor((1 - vertex.clipY / 4096) * 96 * 2 ^ 20 + 0.5) / 2 ^ 20
          if minX == nil or x < minX then
            minX = x
          end
          if minY == nil or y < minY then
            minY = y
          end
        end
        graphics.draw(image, nil, minX or 0, minY or 0)
      end
      return { handle = "rig-picture-pass" }
    end,
    release = function() end,
  }
end

local function openRig(opts)
  opts = opts or {}
  local BattleRuntime = require(RUNTIME_MODULE)
  local BattleScreenState = require(STATE_MODULE)
  local Model = require(MODEL_MODULE)
  local holder = {}
  local rig = { submits = {}, measurement = opts.measurement or dualMeasurement(), text = recordingText() }
  rig.windows = { calls = {} }
  function rig.windows.drawWindow(box, frameKey, background)
    rig.windows.calls[#rig.windows.calls + 1] = { box = box, frame = frameKey, background = background }
  end
  rig.audio = { plays = {} }
  function rig.audio.play(_, name)
    rig.audio.plays[#rig.audio.plays + 1] = name
    return true
  end
  function rig.audio.setEffectPan(_, _pan)
    return true
  end
  function rig.audio.playPanned(_, symbol, pan)
    rig.audio.plays[#rig.audio.plays + 1] = symbol
    rig.audio.pans = rig.audio.pans or {}
    rig.audio.pans[#rig.audio.pans + 1] = pan
    return true
  end
  function rig.audio.playFanfare(_, symbol)
    rig.audio.plays[#rig.audio.plays + 1] = symbol
    return true
  end
  function rig.audio.stop(_, _)
    return true
  end
  rig.assets = { hold = {}, images = {}, prepared = {}, released = {} }
  function rig.assets.prepare(demand)
    rig.assets.prepared[#rig.assets.prepared + 1] = demand
    return true
  end
  function rig.assets.drawable(key)
    if rig.assets.images[key] == nil then
      local isTypeIcon = key:match("^battle:move%-type%-icon:") ~= nil
      local width = isTypeIcon and 32 or key == "shadow" and 64 or 80
      local height = isTypeIcon and 16 or key == "shadow" and 64 or 80
      rig.assets.images[key] = {
        handle = key,
        width = width,
        height = height,
        getWidth = fakeImageWidth,
        getHeight = fakeImageHeight,
        getDimensions = function()
          return width, height
        end,
        offset = isTypeIcon and { x = -16, y = -8 } or nil,
        setFilter = fakeImageSetFilter,
      }
    end
    return rig.assets.images[key]
  end
  function rig.assets.release(key)
    rig.assets.released[key] = (rig.assets.released[key] or 0) + 1
  end
  -- An optional staged-effect double routes native effects through the
  -- production service contract: its leases and sound banks stay exact.
  if opts.staging ~= nil then
    for _, name in ipairs({
      "requestEffect",
      "loadEffect",
      "resolveEffectResource",
      "releaseEffectResource",
      "effectSoundBanks",
      "requireEffectBank",
      "releaseEffectBank",
    }) do
      rig.assets[name] = opts.staging.services[name]
    end
  end
  local party = makeParty(
    { species = "EEVEE", level = 20, seed = 0x33333333 },
    opts.reserve or { species = "EEVEE", level = 5, seed = 0x44444444, ability = "RUN_AWAY" },
    opts.leadPp,
    opts.extraLeadMove
  )
  local bag = HgssBagService.new({ catalog = ItemFixture.makeCatalog() })
  local launchId = opts.launchId or "launch-screen-command"
  local launch = {
    id = launchId,
    kind = "wild",
    payload = {
      attemptId = launchId .. "-attempt",
      species = "EEVEE",
      form = 0,
      level = 4,
      personality = 1,
      ability = "RUN_AWAY",
      captureContext = opts.captureContext,
      contestHeldMon = opts.contestHeldMon,
    },
  }
  local ScenarioFactory = require(SCENARIO_FACTORY_MODULE)
  local scenario = ScenarioFactory.fromEncounter(
    { attemptId = launchId .. "-attempt", mon = foeRecord("EEVEE", 20, 0x5EED0002) },
    {
      party = party,
      bag = bag,
      player = {
        trainerId = 99,
        trainerName = "MINT",
        trainerClassKey = "PKMN_TRAINER_ETHAN",
        language = "french",
      },
    }
  )
  local manifest = opts.manifest or battleManifest()
  if opts.captureContext ~= nil and opts.captureContext.mode == "safari" then
    -- A safari throw reads its release from the backpic throw sequence
    -- advancing to source frame 3, so this rig stages the full source
    -- sequence (the BattleTimelineFixture durations) instead of the
    -- shared fixture's single held cell, which ordinary throws ride
    -- through their degenerate exit holds but a safari throw cannot.
    local entry = assert(manifest.trainerPictures.entries["back:PKMN_TRAINER_ETHAN"], "safari rig stages its backpic")
    local durations = { 8, 16, 6, 2, 4, 2, 2, 52, 2 }
    local frames = {}
    for index, duration in ipairs(durations) do
      frames[index] = {
        drawableKey = "trainer:back:PKMN_TRAINER_ETHAN:sequence:1:frame:" .. (index - 1),
        durationTicks = duration,
        sourceFrame = index - 1,
        userAttr = 0,
        rasterOffset = { x = index - 1, y = 0 },
      }
    end
    entry.animation.sequences[2].frames = frames
  end
  local screen = BattleScreenState.new({
    launchId = launchId,
    splRandomState = { state = 0 },
    manifest = manifest,
    model = Model,
    submit = function(reply)
      rig.submits[#rig.submits + 1] = reply
      return holder.battle:submit(reply)
    end,
    measureDisplay = function()
      return rig.measurement
    end,
    assets = rig.assets,
    text = rig.text,
    windows = rig.windows,
    audio = rig.audio,
    overrides = opts.overrides,
    itemCatalog = opts.itemCatalog,
    monCatalog = opts.monCatalog,
    monIconProvider = opts.monIconProvider,
    battleMenus = opts.battleMenus,
  })
  rig.screen = screen
  seedHeadlessPass(rig)
  rig.port = screen:presentationPort()
  completeSourceParticipantRoster(rig.port)
  holder.battle = BattleRuntime.new({
    request = launch,
    scenario = scenario,
    party = party,
    bag = bag,
    presentation = rig.port,
    seed = opts.seed or 0x12345678,
  })
  rig.battle = holder.battle
  rig.party = party
  function rig.pump(ticks, dt)
    for _ = 1, ticks or 1 do
      rig.battle:update()
      rig.screen:updateFixed(dt or TICK)
    end
  end
  return rig
end

---@param rig table live screen rig under test driving
---@param mode string awaited controller mode under test driving
---@return table the screen status once the mode is reached

local function driveToMode(rig, mode, keepCursorHidden)
  for _ = 1, 600 do
    rig.pump(1)
    local status = rig.screen:status()
    if status.mode == "failed" then
      error("the battle screen failed while driving to " .. mode .. ": " .. tostring(status.error), 0)
    end
    if status.mode == mode and (mode ~= "command" and mode ~= "moves" or rig.screen:view().menuInputEnabled) then
      if
        keepCursorHidden ~= true
        and (mode == "command" or mode == "moves")
        and rig.screen:view().cursorVisible ~= true
      then
        rig.screen:input({ { type = "navigate", direction = "left" } })
        rig.pump(1)
      end
      return status
    end
  end
  error("the battle screen never reached " .. mode, 0)
end

function T.screen_exposes_health_task_progress_and_completion_to_controller_owners()
  local rig = openRig()
  local key = "health:activation-1:hit-1"
  rig.screen:startHealthGaugeTask(key, { maximum = 64, current = 48, delta = 32, amount = 1, sideType = 0 })
  Assert.isTrue(rig.screen:gaugeTaskActive(key), "the controller can observe its native gauge task as active")
  Assert.equal(rig.screen:gaugeTaskValue(key), 48, "the first frame begins at the event-time checkpoint")
  local initial = rig.screen:gaugeTaskPatchTiles(key, 0)
  Assert.equal(#initial, 6, "the task exports all source health tile writes")
  Assert.deepEqual(
    { initial[1].tile, initial[1].sourceTile },
    { 97, 10 },
    "initial health patches use the source side span"
  )
  Assert.deepEqual(
    rig.screen:_snapshot().gaugePatchTiles[0].health[1],
    initial[1],
    "the screen snapshot sends task character writes to the production renderer"
  )
  rig.screen:updateFixed(TICK)

  Assert.equal(rig.screen:gaugeTaskValue(key), 47, "one accepted source tick advances the health task once")
  for _ = 1, 31 do
    rig.screen:updateFixed(TICK)
  end
  Assert.equal(rig.screen:gaugeTaskValue(key), 16, "the task reaches its supplied hit checkpoint")
  Assert.isFalse(rig.screen:gaugeTaskActive(key), "the task exposes its source completion gate")
  rig.screen:completeGaugeTask(key)
  Assert.isNil(
    rig.screen:_snapshot().gaugePatchTiles[0],
    "completion removes the task override after its endpoint was observed"
  )
  rig.screen:dispose()
end

function T.transient_effect_picture_flows_through_screen_snapshot_and_picture_pass()
  local rig = openRig()
  local effect = rig.screen:allocateEffect("animation-picture")
  local applied = rig.screen:setEffectPicture(effect.id, {
    assetKey = "effect:staged-overlay",
    selector = "PIKACHU/0/male/plain/front",
    centerX = 128,
    centerY = 92,
    zCenter = -120,
    width = 32,
    height = 24,
    alpha = 0.75,
  })
  Assert.isTrue(applied, "the staged selector is available before the effect becomes visible")

  local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")
  local function draw()
    local graphics = FakeGraphics.new({})
    BattleRenderer.drawPane({
      graphics = graphics,
      text = rig.text,
      windows = rig.windows,
      assets = rig.screen._assets,
      doublesHud = rig.screen._manifest.hud.doubles,
      frameKey = rig.screen._assets:frameKey(),
      sceneImageKey = rig.screen._assets:sceneImage(),
    }, rig.screen:_snapshot(), "detail")
    return graphics
  end

  local first = draw()
  local _ = first
  Assert.equal(
    rig.screen:_snapshot().effectInstances[1].sourceKey,
    "animation-picture",
    "the immutable screen view retains the source route key"
  )
  local frame = assert(rig.frames[#rig.frames], "the typed frame reaches the production pass")
  local effectDraw = nil
  for _, primitive in ipairs(frame.primitives) do
    local material = primitive.image or primitive.material
    local image = type(material) == "table" and (material.image or material) or material
    if type(image) == "table" and image.handle == "effect:staged-overlay" then
      effectDraw = primitive
    end
  end
  Assert.isTrue(effectDraw ~= nil, "an allocated staged effect reaches the native picture pass")
  Assert.equal(effectDraw.kind, "effect", "transient pictures keep their effect submission")
  Assert.equal(effectDraw.alpha5, 23, "the transient effect alpha reaches the shared target")

  rig.screen:updateFixed(TICK)
  Assert.equal(rig.screen:_snapshot().effectInstances[1].age, 1, "the screen snapshot exposes source-ticked effect age")
  local demandedSelector = false
  for _, selector in ipairs(rig.assets.prepared[#rig.assets.prepared].pages) do
    demandedSelector = demandedSelector or selector == "PIKACHU/0/male/plain/front"
  end
  Assert.isTrue(demandedSelector, "the changed effect selector enters the launch resource demand before rendering")
  local movedApplied = rig.screen:setEffectPicture(effect.id, {
    assetKey = "effect:staged-overlay",
    selector = "PIKACHU/0/male/plain/front",
    centerX = 136,
    centerY = 92,
    zCenter = -120,
    width = 32,
    height = 24,
    alpha = 0.75,
  })
  Assert.isTrue(movedApplied, "source-ticked effect updates retain their ready staged resource")
  local moved = draw()
  local _ = moved
  local movedFrame = assert(rig.frames[#rig.frames], "the moved frame reaches the production pass")
  local movedDraw = nil
  for _, primitive in ipairs(movedFrame.primitives) do
    local material = primitive.image or primitive.material
    local image = type(material) == "table" and (material.image or material) or material
    if type(image) == "table" and image.handle == "effect:staged-overlay" then
      movedDraw = primitive
    end
  end
  Assert.isTrue(movedDraw ~= nil, "the moved effect still reaches the shared target")
  Assert.equal(movedDraw.centerX - effectDraw.centerX, 8, "source updates move the staged effect picture")
  local resolveDrawable = rig.assets.drawable
  rig.assets.drawable = function(key)
    if key == "effect:pending-replacement" then
      return nil
    end
    return resolveDrawable(key)
  end
  local replaced = rig.screen:setEffectPicture(effect.id, {
    assetKey = "effect:pending-replacement",
    selector = "PIKACHU/0/male/plain/front",
    centerX = 180,
    centerY = 92,
    zCenter = -100,
    width = 32,
    height = 24,
    alpha = 1,
  })
  Assert.isFalse(replaced, "an unavailable replacement remains pending")
  Assert.equal(
    rig.screen:_snapshot().effectInstances[1].picture.assetKey,
    "effect:staged-overlay",
    "a pending replacement preserves the last-good staged picture"
  )
  rig.assets.drawable = resolveDrawable
  rig.screen:releaseEffect(effect.id)
  local released = draw()
  local _ = released
  local releasedFrame = assert(rig.frames[#rig.frames], "the released frame reaches the production pass")
  for _, primitive in ipairs(releasedFrame.primitives) do
    local material = primitive.image or primitive.material
    local image = type(material) == "table" and (material.image or material) or material
    Assert.isFalse(
      type(image) == "table" and image.handle == "effect:staged-overlay",
      "released effects leave the production picture pass"
    )
  end
  rig.screen:dispose()
  rig.screen:dispose()
  Assert.equal(
    rig.assets.released["effect:staged-overlay"],
    1,
    "screen teardown releases the staged effect drawable exactly once"
  )
end

function T.form_picture_state_expands_the_owned_portrait_asset_demand()
  local rig = openRig()
  local battler = {
    combatant = 1,
    activation = "transform-1",
    side = 1,
    position = 0,
    visible = true,
    portraitSelector = "LEAD/0/male/plain/back",
  }
  rig.screen:startPictureEntry(battler, 8)
  rig.screen:applyPictureState(battler, {
    portraitSelector = "EEVEE/f0/male/plain/front",
    substitute = true,
  })
  rig.screen:updateFixed(TICK)
  local pages = rig.assets.prepared[#rig.assets.prepared].pages
  local found = false
  for _, selector in ipairs(pages) do
    if selector == "EEVEE/f0/male/plain/front" then
      found = true
    end
  end
  Assert.isTrue(found, "form visual changes add their exact portrait selector to the owned demand")
  Assert.deepEqual(
    rig.screen:restorePictureState(battler),
    { portraitSelector = "LEAD/0/male/plain/back" },
    "form restoration returns the original activation selector"
  )
  rig.screen:dispose()
end

---@param rig table live screen rig under test driving
---@param request table open request under projection
---@return table the enabled kernel struggle option for the acting lead
local function struggleOptionFor(rig, request)
  local options, optionsErr = rig.battle:decisionOptions(request.requestId)
  Assert.notNil(options, "the runtime projects options for the open request: " .. tostring(optionsErr))
  local addressed = assert(request.actors[1], "the open request addresses its lead")
  local entries = assert(options.actors, "the projection addresses its actors")
  for _, entry in ipairs(entries) do
    if
      type(entry) == "table"
      and entry.combatant == addressed.combatant
      and entry.activation == addressed.activation
    then
      local struggle = nil
      for _, choice in ipairs(entry.choices) do
        if type(choice) == "table" and choice.role == "move" and type(choice.id) == "string" then
          if choice.id == "move:struggle" then
            struggle = choice
          else
            Assert.isFalse(choice.enabled == true, "no ordinary move stays usable beside the struggle")
          end
        end
      end
      Assert.notNil(struggle, "the kernel projects its struggle option")
      Assert.isTrue(struggle.enabled == true, "the projected struggle stays enabled")
      return struggle --[[@as table<string, unknown>]]
    end
  end
  error("the open request has no projected actor entry", 0)
end

---@param struggle table enabled kernel struggle option under projection
---@return table the exact native fragment a direct struggle seals without a picker
local function expectedDirectFragment(struggle)
  local enabled = {}
  if type(struggle.targets) == "table" then
    for _, variant in ipairs(struggle.targets) do
      if type(variant) == "table" and variant.enabled == true then
        enabled[#enabled + 1] = variant
      end
    end
  end
  Assert.isTrue(#enabled <= 1, "the spent single holds at most one struggle recipient")
  if #enabled == 1 then
    return enabled[1].choice
  end
  return struggle.choice
end

-- Command confirm edges gate exactly one seal: a second confirmation in
-- the same input batch cannot cross the native transition into the move
-- menu, and reentrant confirms while waiting seal nothing more.
function T.command_confirm_edges_gate_unseen_and_reentrant_submits()
  local rig = openRig({})
  driveToMode(rig, "command")
  assert(rig.screen:status().request ~= nil, "the prompt mirrors its request")
  rig.screen:input({ { type = "confirm" }, { type = "confirm" } })
  rig.pump(1)
  Assert.notNil(rig.screen:status().request, "the same input batch keeps the decision open")
  Assert.equal(#rig.submits, 0, "the same input batch cannot seal an unseen move")
  Assert.equal(rig.screen:status().mode, "moves", "the first confirm still opens move selection")
  rig.screen:input({ { type = "confirm" } })
  rig.pump(1)
  Assert.equal(rig.screen:status().mode, "awaiting_resolution", "confirming the known slot submits")
  Assert.equal(#rig.submits, 1, "exactly one reply reaches the runtime")
  rig.screen:input({ { type = "confirm" } })
  rig.screen:input({ { type = "confirm" } })
  rig.pump(2)
  Assert.equal(#rig.submits, 1, "reentrant confirms while waiting seal nothing more")
  Assert.isNil(rig.screen:status().request, "the answered request is no longer mirrored as open")
  rig.screen:dispose()
  rig.battle:dispose()
end

function T.picture_form_apply_and_restore_reaches_the_production_compositor()
  local manifest = battleManifest()
  local rig = openRig({ manifest = manifest, launchId = "launch-picture-form-composition" })
  driveToMode(rig, "command")
  local initial = rig.screen:_snapshot()
  local changedBattler = nil
  local unrelatedBattler = nil
  for _, battler in ipairs(initial.battlers) do
    if battler.visible ~= false and battler.active ~= false and type(battler.activation) == "number" then
      if battler.side == 1 then
        changedBattler = battler
      elseif battler.side == 2 then
        unrelatedBattler = battler
      end
    end
  end
  Assert.isTrue(
    changedBattler ~= nil and unrelatedBattler ~= nil,
    "the composed scene has independent live activations"
  )

  local function installPortrait(selector, sourceHeight, firstFrame, xOffset)
    local species, form, gender, variant, facing = selector:match("^([A-Z0-9_]+)/f(%d+)/([a-z]+)/([a-z]+)/([a-z]+)$")
    if species == nil then
      species, form, gender, variant = selector:match("^([A-Z0-9_]+)/f(%d+)/([a-z]+)/([a-z]+)$")
      facing = "front"
    end
    Assert.isTrue(
      species ~= nil and (facing == "front" or facing == "back"),
      "test portrait uses a canonical source selector: " .. tostring(selector)
    )
    local key = "pokemon/" .. species .. "/form-" .. form .. "/" .. gender .. "/" .. facing
    local steps = {}
    steps[1] = { next = firstFrame, duration = 4, xOffset = xOffset, auxiliary = 0 }
    steps[2] = { next = -1, duration = 0, xOffset = 0, auxiliary = 0 }
    for index = 3, 10 do
      steps[index] = { next = 0, duration = 0, xOffset = 0, auxiliary = 0 }
    end
    manifest.pictures.selectors[key] = {
      species = species,
      form = tonumber(form),
      gender = gender,
      facing = facing,
      attributes = key,
    }
    manifest.pictures.attributes[key] = { height = sourceHeight, animation = { steps = steps } }
    local function frame(handle)
      return {
        handle = handle,
        getDimensions = function()
          return 80, 80
        end,
      }
    end
    rig.assets.images["mon:" .. selector] = {
      frames = { frame(selector .. "/frame-0"), frame(selector .. "/frame-1") },
    }
  end

  installPortrait(changedBattler.portraitSelector, 2, 0, 0)
  installPortrait(unrelatedBattler.portraitSelector, 4, 0, 0)
  local changedSelector = "EEVEE/f1/male/plain/front"
  installPortrait(changedSelector, 9, 1, 5)
  local before = rig.screen:_snapshot()
  initial = before
  changedBattler = nil
  unrelatedBattler = nil
  for _, battler in ipairs(before.battlers) do
    if battler.visible ~= false and battler.active ~= false and type(battler.activation) == "number" then
      if battler.side == 1 then
        changedBattler = battler
      elseif battler.side == 2 then
        unrelatedBattler = battler
      end
    end
  end
  local originalSelector = assert(changedBattler).portraitSelector
  local unrelatedSelector = assert(unrelatedBattler).portraitSelector
  changedBattler.shadowSize = 1
  changedBattler.shadowVisible = true
  changedBattler.shadowAffine = false
  changedBattler.shadowHeight = 0
  local originalPictureFrame = changedBattler.pictureFrame

  local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")
  local function drawSnapshot(snapshot, graphics)
    local seen = #rig.frames
    BattleRenderer.drawPane({
      graphics = graphics,
      text = rig.text,
      windows = rig.windows,
      assets = rig.screen._assets,
      doublesHud = manifest.hud.doubles,
      frameKey = rig.screen._assets:frameKey(),
      sceneImageKey = rig.screen._assets:sceneImage(),
    }, snapshot, "detail")
    return assert(rig.frames[seen + 1], "the typed frame reaches the production pass")
  end
  local function pictureDraw(frame, handle)
    for _, primitive in ipairs(frame.primitives) do
      local material = primitive.image or primitive.material
      local image = type(material) == "table" and (material.image or material) or material
      if type(image) == "table" and image.handle == handle then
        return primitive
      end
    end
    error("the production picture pass draws " .. handle, 0)
  end

  local beforeGraphics = FakeGraphics.new({})
  local beforeFrame = drawSnapshot(initial, beforeGraphics)
  local originalFrame = rig.assets.images["mon:" .. originalSelector].frames[originalPictureFrame + 1]
  local unrelatedFrame = rig.assets.images["mon:" .. unrelatedSelector].frames[1]
  local beforeChangedDraw = pictureDraw(beforeFrame, originalFrame.handle)
  local beforeUnrelatedDraw = pictureDraw(beforeFrame, unrelatedFrame.handle)

  rig.screen:applyPictureState(changedBattler, {
    portraitSelector = changedSelector,
    rotationX = 0x1000,
    rotationY = 0x2000,
    rotationZ = 0x3000,
    affineMode = true,
    affineWidth = 0x180,
    affineHeight = 0x80,
    pictureTint = { r = 0.5, g = 1, b = 0.25, a = 0.75 },
    polygonAlpha = 15,
    shadowSize = 2,
    shadowAffine = true,
    shadowHeight = 3,
    shadowTint = { r = 1, g = 0.5, b = 0.25, a = 1 },
  })
  local transformed = rig.screen:_snapshot()
  local transformedBattler = nil
  for _, battler in ipairs(transformed.battlers) do
    if battler.combatant == changedBattler.combatant and battler.activation == changedBattler.activation then
      transformedBattler = battler
    end
  end
  Assert.isTrue(transformedBattler ~= nil, "the transformed activation remains in the screen snapshot")
  Assert.equal(
    transformedBattler.pictureFrame,
    1,
    "the form selector executes its authored frame: "
      .. tostring(transformedBattler.pictureFrame)
      .. ", height "
      .. tostring(transformedBattler.sourceHeight)
  )
  Assert.equal(transformedBattler.sourceHeight, 9, "the form selector loads its own source height")
  Assert.equal(transformedBattler.portraitSelector, changedSelector, "the scene snapshot carries the applied selector")
  local transformedGraphics = FakeGraphics.new({})
  local transformedFrameRecord = drawSnapshot(transformed, transformedGraphics)
  local transformedFrame = rig.assets.images["mon:" .. changedSelector].frames[2]
  local transformedDraw = pictureDraw(transformedFrameRecord, transformedFrame.handle)
  local unchangedDraw = pictureDraw(transformedFrameRecord, unrelatedFrame.handle)
  local firstBefore, firstAfter = beforeChangedDraw.vertices[1], transformedDraw.vertices[1]
  Assert.isTrue(
    firstBefore.clipX ~= firstAfter.clipX or firstBefore.clipY ~= firstAfter.clipY,
    "authored affine changes alter the production picture vertices"
  )
  Assert.deepEqual(transformedDraw.color5, { r = 16, g = 31, b = 8 }, "picture palette tint reaches the shared target")
  Assert.equal(transformedDraw.alpha5, 11, "native polygon alpha reaches the shared target")
  local transformedUnrelated = nil
  for _, battler in ipairs(transformed.battlers) do
    if battler.combatant == unrelatedBattler.combatant and battler.activation == unrelatedBattler.activation then
      transformedUnrelated = battler
    end
  end
  Assert.equal(
    transformedUnrelated.portraitSelector,
    unrelatedBattler.portraitSelector,
    "the unrelated activation keeps its source selector"
  )
  Assert.equal(
    transformedUnrelated.pictureFrame,
    unrelatedBattler.pictureFrame,
    "the unrelated source frame is unchanged"
  )
  Assert.deepEqual(unchangedDraw.color5, beforeUnrelatedDraw.color5, "the unrelated picture palette is unchanged")
  Assert.equal(unchangedDraw.alpha5, beforeUnrelatedDraw.alpha5, "the unrelated picture alpha is unchanged")
  local shadowDraw = pictureDraw(transformedFrameRecord, "shadow")
  Assert.equal(shadowDraw.kind, "shadow", "the transformed native shadow reaches the same picture pass")
  Assert.deepEqual(shadowDraw.color5, { r = 31, g = 16, b = 8 }, "the native shadow palette reaches its polygon")
  Assert.equal(shadowDraw.alpha5, 15, "the native shadow polygon alpha reaches its polygon")

  local restoredPictureState = rig.screen:restorePictureState(changedBattler)
  Assert.equal(restoredPictureState.shadowSize, 1, "the activation snapshot includes its native shadow size")
  local restored = rig.screen:_snapshot()
  local restoredBattler = nil
  for _, battler in ipairs(restored.battlers) do
    if battler.combatant == changedBattler.combatant and battler.activation == changedBattler.activation then
      restoredBattler = battler
    end
  end
  Assert.equal(
    restoredBattler.portraitSelector,
    originalSelector,
    "restore reinstates the activation's original selector"
  )
  Assert.equal(restoredBattler.pictureFrame, originalPictureFrame, "restore resumes its source frame")
  Assert.equal(restoredBattler.sourceHeight, 2, "restore reinstates the original selector height")
  Assert.equal(restoredBattler.shadowSize, 1, "restore reinstates the source shadow size")
  Assert.equal(restoredBattler.shadowVisible, true, "restore reinstates source shadow visibility")
  local restoredGraphics = FakeGraphics.new({})
  local restoredFrameRecord = drawSnapshot(restored, restoredGraphics)
  local restoredFrame = rig.assets.images["mon:" .. originalSelector].frames[restoredBattler.pictureFrame + 1]
  local restoredDraw = pictureDraw(restoredFrameRecord, restoredFrame.handle)
  Assert.equal(restoredDraw.centerX, beforeChangedDraw.centerX, "restored picture keeps its column")
  Assert.equal(restoredDraw.width, beforeChangedDraw.width, "restored picture keeps its width")
  Assert.equal(restoredDraw.height, beforeChangedDraw.height, "restored picture keeps its height")
  for index, vertex in ipairs(restoredDraw.vertices) do
    local before = beforeChangedDraw.vertices[index]
    Assert.equal(vertex.clipX, before.clipX, "restored picture keeps its horizontal geometry")
    Assert.equal(vertex.u, before.u, "restored picture keeps its horizontal crop")
    Assert.equal(vertex.v, before.v, "restored picture keeps its vertical crop")
    -- Clip Y round-trips through host floats; the integer source row
    -- carries the exact slide instead.
    local slide = beforeChangedDraw.centerY - restoredDraw.centerY
    Assert.isTrue(
      math.abs(vertex.clipY + slide * 4096 / 96 - before.clipY) < 1e-6,
      "restored picture geometry matches the original up to its source slide"
    )
  end
  Assert.equal(
    rig.screen:_snapshot().battlers[1].portraitSelector,
    restored.battlers[1].portraitSelector,
    "restoring one activation leaves the unrelated snapshot unchanged"
  )
  local restoredShadow = pictureDraw(restoredFrameRecord, "shadow")
  Assert.equal(restoredShadow.kind, "shadow", "restoring the mon retains its source shadow resource")
  local beforeFrameShadow = pictureDraw(beforeFrame, "shadow")
  Assert.isTrue(beforeFrameShadow ~= nil, "the original appearance carries its source shadow")
  Assert.deepEqual(restoredShadow.color5, beforeFrameShadow.color5, "restoring the mon restores its shadow palette")
  Assert.equal(restoredShadow.alpha5, beforeFrameShadow.alpha5, "restoring the mon restores its shadow alpha")
  rig.screen:dispose()
  rig.battle:dispose()
end

-- Keyboard navigation follows the native touch topology across
-- commands and the two-by-two move table into cancel and back.
function T.navigation_follows_the_native_topology()
  local rig = openRig({})
  driveToMode(rig, "command")
  Assert.equal(rig.screen:view().selection, "fight", "the prompt rests on the first command")
  rig.screen:input({ { type = "navigate", direction = "right" } })
  rig.pump(1)
  Assert.equal(rig.screen:view().selection, "pokemon", "right from Fight reaches the lower-right command")
  rig.screen:input({ { type = "navigate", direction = "down" } })
  rig.pump(1)
  Assert.equal(rig.screen:view().selection, "pokemon", "down clamps at the lower-right command")
  rig.screen:input({ { type = "navigate", direction = "left" } })
  rig.pump(1)
  Assert.equal(rig.screen:view().selection, "run", "left from the lower-right reaches Run")
  rig.screen:input({ { type = "navigate", direction = "up" } })
  rig.pump(1)
  Assert.equal(rig.screen:view().selection, "run", "up from Run stays put like the native cursor")
  rig.screen:input({ { type = "navigate", direction = "left" } })
  rig.pump(1)
  Assert.equal(rig.screen:view().selection, "bag", "left from Run reaches Bag")
  rig.screen:input({ { type = "navigate", direction = "up" } })
  rig.pump(1)
  Assert.equal(rig.screen:view().selection, "fight", "up from Bag returns to the top command")
  rig.screen:input({ { type = "navigate", direction = "down" } })
  rig.pump(1)
  Assert.equal(rig.screen:view().selection, "bag", "down from Fight keeps its left column")
  rig.screen:input({ { type = "navigate", direction = "up" } })
  rig.pump(1)
  Assert.equal(rig.screen:view().selection, "fight", "up from the lower row returns to Fight")
  -- The Fight row is one wide button: dropping from it keeps the entry
  -- column instead of always landing on Run.
  rig.screen:input({ { type = "navigate", direction = "right" } })
  rig.pump(1)
  Assert.equal(rig.screen:view().selection, "pokemon", "right from Fight reaches Pokemon")
  rig.screen:input({ { type = "navigate", direction = "up" } })
  rig.pump(1)
  Assert.equal(rig.screen:view().selection, "fight", "up from Pokemon returns to Fight")
  rig.screen:input({ { type = "navigate", direction = "down" } })
  rig.pump(1)
  Assert.equal(
    rig.screen:view().selection,
    "pokemon",
    "down from Fight keeps the right column instead of landing on Run"
  )
  rig.screen:input({ { type = "navigate", direction = "up" } })
  rig.pump(1)
  Assert.equal(rig.screen:view().selection, "fight", "up from Pokemon returns to command")
  rig.screen:input({ { type = "confirm" } })
  rig.pump(1)
  rig.screen:input({ { type = "navigate", direction = "down" } })
  rig.pump(1)
  rig.screen:input({ { type = "navigate", direction = "down" } })
  rig.pump(1)
  Assert.equal(rig.screen:view().selection, "cancel", "down through the table reaches cancel")
  rig.screen:input({ { type = "confirm" } })
  rig.pump(1)
  Assert.equal(rig.screen:status().mode, "command", "confirming cancel returns to command")
  rig.screen:dispose()
  rig.battle:dispose()
end

-- The first keyboard edge reveals the native cursor without moving it
-- (BattleDpadCursor_TryActivate), and every later edge that changes the
-- focus voices SELECT while a clamped edge stays silent.
function T.keyboard_edges_reveal_move_and_select_from_the_first_command()
  local rig = openRig({ launchId = "launch-screen-native-cursor-reveal" })
  driveToMode(rig, "command", true)
  local initial = rig.screen:view()
  rig.audio.plays = {}

  rig.screen:input({ { type = "navigate", direction = "left" } })
  rig.pump(1)
  local revealed = rig.screen:view()

  rig.screen:input({ { type = "navigate", direction = "left" } })
  rig.pump(1)
  local left = rig.screen:view().selection
  rig.screen:input({ { type = "navigate", direction = "up" } })
  rig.pump(1)
  local up = rig.screen:view().selection
  rig.screen:input({ { type = "navigate", direction = "right" } })
  rig.pump(1)
  local right = rig.screen:view().selection
  local voices = {}
  for index, symbol in ipairs(rig.audio.plays) do
    voices[index] = symbol
  end
  -- Right clamps on the lower-right command: the focus keeps its cell
  -- and the cursor stays silent like the native cursor.
  rig.screen:input({ { type = "navigate", direction = "right" } })
  rig.pump(1)
  local clamped = rig.screen:view().selection
  local voicedAfterClamp = #rig.audio.plays

  rig.screen:input({ { type = "cancel" } })
  local modeAfterCancel = rig.screen:status().mode
  local requestAfterCancel = rig.screen:status().request
  local submissionsAfterCancel = #rig.submits
  rig.screen:dispose()
  rig.battle:dispose()

  Assert.isFalse(initial.cursorVisible, "command selection begins without a keyboard cursor")
  Assert.equal(initial.selection, "fight", "the first command is initially selected")
  Assert.isTrue(revealed.cursorVisible, "the first direction reveals the native cursor")
  Assert.equal(revealed.selection, "fight", "cursor reveal consumes the first direction")
  Assert.equal(left, "bag", "left from Fight selects Bag")
  Assert.equal(up, "fight", "up from Bag returns to Fight")
  Assert.equal(right, "pokemon", "right from Fight selects Pokémon")
  Assert.deepEqual(
    voices,
    { "SEQ_SE_DP_SELECT", "SEQ_SE_DP_SELECT", "SEQ_SE_DP_SELECT", "SEQ_SE_DP_SELECT" },
    "the reveal and each focus change voice select once"
  )
  Assert.equal(clamped, "pokemon", "right clamps on the lower-right command")
  Assert.equal(voicedAfterClamp, #voices, "a clamped edge with no focus change stays silent")
  Assert.equal(modeAfterCancel, "command", "cancel on the first command does not flee")
  Assert.notNil(requestAfterCancel, "the command request stays open after cancel")
  Assert.equal(submissionsAfterCancel, 0, "cancel does not seal or flee the first command")
end

function T.touch_release_waits_for_native_button_feedback_before_sealing_once()
  local manifest = battleManifest()
  manifest.menus.moves.screens[1].moveButtons = {
    { x = 0, y = 24 },
    { x = 128, y = 24 },
    { x = 0, y = 88 },
    { x = 128, y = 88 },
  }
  local rig = openRig({ launchId = "launch-screen-native-button-feedback", manifest = manifest })
  driveToMode(rig, "command")
  -- The command menu pins the same two-pixel pressed offset the move
  -- menu checks below cover, so one journey proves both surfaces.
  rig.screen:input({ { type = "pointer_down", pointerId = "touch:feedback", x = 128, y = 275 } })
  rig.screen:updateFixed(TICK)
  rig.text.draws = {}
  rig.screen:draw({ graphics = FakeGraphics.new({}) })
  local fight = nil
  for _, entry in ipairs(rig.text.draws) do
    if entry.content == "FIGHT" then
      fight = entry
      break
    end
  end
  Assert.notNil(fight, "the pressed command keeps its native label visible")
  Assert.equal(fight.y, 73, "the source pressed task moves the command label up two pixels")
  Assert.equal(fight.x, 128 - 20, "the label stays centered on its anchor")
  rig.screen:input({ { type = "pointer_up", pointerId = "touch:feedback", x = 128, y = 275 } })
  rig.pump(1)
  rig.screen:input({ { type = "confirm" } })
  driveToMode(rig, "moves")

  rig.screen:input({ { type = "pointer_down", pointerId = "touch:exit", x = 64, y = 237 } })
  rig.screen:input({ { type = "pointer_move", pointerId = "touch:exit", x = 240, y = 370 } })
  rig.screen:input({ { type = "pointer_up", pointerId = "touch:exit", x = 240, y = 370 } })
  local submissionsAfterExit = #rig.submits

  rig.screen:input({ { type = "pointer_down", pointerId = "touch:empty", x = 192, y = 237 } })
  rig.screen:input({ { type = "pointer_up", pointerId = "touch:empty", x = 192, y = 237 } })
  local submissionsAfterEmptyMove = #rig.submits

  local moveName = assert(rig.screen:view().moves[1].name, "the opened move list has a source name")
  local moveType = assert(rig.screen:view().moves[1].moveType, "the opened move list has a source type")
  local function drawMoveState()
    local graphics = FakeGraphics.new({})
    rig.text.draws = {}
    rig.screen:draw({ graphics = graphics })
    local labelY = nil
    for _, entry in ipairs(rig.text.draws) do
      if entry.content == moveName then
        labelY = entry.y
        break
      end
    end
    return labelY, graphics
  end
  local idleLabelY, normalGraphics = drawMoveState()
  local idleButtonState = nil
  for _, entry in ipairs(normalGraphics.draws) do
    local image = entry.image
    if type(image) == "table" and image.handle == "menu:moves:move-button:0:" .. moveType:lower() .. ":normal" then
      idleButtonState = entry
    end
  end
  local idleTypeIcon = nil
  for _, entry in ipairs(normalGraphics.draws) do
    local image = entry.image
    if type(image) == "table" and image.handle == "battle:move-type-icon:" .. moveType:lower() then
      idleTypeIcon = entry
    end
  end
  rig.screen:input({ { type = "pointer_down", pointerId = "touch:valid", x = 64, y = 237 } })
  rig.pump(1)
  local pressedLabelY, pressedGraphics = drawMoveState()
  local pressedButtonState = nil
  for _, entry in ipairs(pressedGraphics.draws) do
    local image = entry.image
    if image ~= nil and image.handle == "menu:moves:move-button:0:" .. moveType:lower() .. ":pressed" then
      pressedButtonState = entry
    end
  end
  local pressedTypeIcon = nil
  for _, entry in ipairs(pressedGraphics.draws) do
    local image = entry.image
    if type(image) == "table" and image.handle == "battle:move-type-icon:" .. moveType:lower() then
      pressedTypeIcon = entry
    end
  end
  rig.screen:input({ { type = "pointer_up", pointerId = "touch:valid", x = 64, y = 237 } })
  local submissionsAtRelease = #rig.submits
  rig.pump(1)
  local submissionsAfterOneTick = #rig.submits
  local recoveryLabelY = drawMoveState()
  for _ = 1, 20 do
    if #rig.submits > 0 then
      break
    end
    rig.pump(1)
  end
  local finalSubmissions = #rig.submits
  rig.screen:dispose()
  rig.battle:dispose()

  Assert.equal(submissionsAfterExit, 0, "pointer exit cancels the captured move")
  Assert.equal(submissionsAfterEmptyMove, 0, "an empty move slot cannot submit a choice")
  Assert.notNil(idleLabelY, "the idle move label is drawn")
  Assert.notNil(pressedLabelY, "the pressed move label remains visible")
  Assert.equal(pressedLabelY, idleLabelY - 2, "the held label uses the native two-pixel press offset")
  Assert.notNil(idleButtonState, "the source normal button tile is drawn")
  Assert.notNil(pressedButtonState, "the source pressed button tile is drawn while held")
  Assert.notNil(idleTypeIcon, "the selected move type icon is drawn")
  Assert.notNil(pressedTypeIcon, "the pressed move type icon stays visible")
  Assert.equal(recoveryLabelY, idleLabelY - 1, "the first release tick advances the label by one source pixel")
  Assert.equal(pressedTypeIcon.x, idleTypeIcon.x, "the pressed type icon keeps its source x")
  Assert.equal(pressedTypeIcon.y, idleTypeIcon.y - 2, "the pressed type icon follows the label offset")
  Assert.equal(submissionsAtRelease, 0, "matched release starts feedback without sealing early")
  Assert.equal(submissionsAfterOneTick, 0, "feedback holds the choice through its next source tick")
  Assert.equal(finalSubmissions, 1, "completed feedback seals the legal move exactly once")
end

-- Tapping the surface advances the stat window while the turn resolves:
-- the pointer path acknowledges exactly like the keypad confirm, so
-- touch-only players leave the level-up pages without a gamepad.
function T.taps_advance_the_stat_window_while_resolving()
  local rig = openRig({ launchId = "launch-screen-tap-stats-local", monCatalog = CatalogFixture.makeCatalog() })
  driveToMode(rig, "command")
  -- The injected experience plays while the turn resolves, matching the
  -- production resolution mode that owns narration input.
  rig.screen._mode = "awaiting_resolution"
  local statsBefore = { hp = 45, attack = 30, defense = 25, specialAttack = 30, specialDefense = 27, speed = 20 }
  local statsAfter = { hp = 48, attack = 32, defense = 26, specialAttack = 31, specialDefense = 27, speed = 22 }
  rig.screen._timeline:present({
    launchId = "launch-screen-tap-stats-local",
    packetId = rig.screen._timeline._lastPacketId + 1,
    events = {
      {
        kind = "exp",
        payload = {
          combatant = 1,
          gained = 1261,
          experienceBefore = 8000,
          experienceAfter = 9261,
          expSegments = { { level = 20, startExp = 8000, targetExp = 9261, fromPixels = 0, toPixels = 96 } },
          levelUps = { { level = 21, statsBefore = statsBefore, statsAfter = statsAfter } },
        },
        after = { hp = { [1] = 52 } },
      },
    },
    before = { own = {}, foes = {} },
    after = { own = { { combatant = 1, experience = 9261, level = 21 } }, foes = {} },
  })
  local stats = nil
  for _ = 1, 900 do
    rig.pump(1)
    stats = rig.screen._timeline:levelUpStats()
    if stats ~= nil then
      break
    end
    if rig.screen._timeline:messageActive() then
      rig.screen._timeline:ack()
    end
  end
  Assert.notNil(stats, "the injected experience reaches its stat window")
  Assert.equal(stats.page, "delta", "the window opens on the gain page")
  -- RefreshHealthbar printed the new level without redrawing the gauge.
  local lead = nil
  for _, battler in ipairs(rig.screen:_publishedView().battlers) do
    if battler.combatant == 1 then
      lead = battler
    end
  end
  lead = assert(lead, "the published view carries the lead")
  Assert.equal(lead.level, 21, "the stat window shows over the refreshed level")
  Assert.notNil(lead.expSpan, "the lead box resolves its experience span")
  Assert.equal(lead.expInto, lead.expSpan, "the refreshed box keeps its full experience bar")
  rig.screen:input({ { type = "pointer_down", pointerId = "touch:stats", x = 128, y = 288 } })
  rig.screen:input({ { type = "pointer_up", pointerId = "touch:stats", x = 128, y = 288 } })
  rig.pump(1)
  local advanced = rig.screen._timeline:levelUpStats()
  Assert.notNil(advanced, "the tap keeps the window open on its next page")
  Assert.equal(advanced.page, "total", "the tap advances the gain page to the totals")
  rig.screen:input({ { type = "pointer_down", pointerId = "touch:stats", x = 128, y = 288 } })
  rig.screen:input({ { type = "pointer_up", pointerId = "touch:stats", x = 128, y = 288 } })
  rig.pump(1)
  Assert.isNil(rig.screen._timeline:levelUpStats(), "the second tap releases the totals page")
  rig.screen:dispose()
  rig.battle:dispose()
end

-- A genuinely spent move set keeps its slot with the kernel reason and
-- refuses without spending the turn, while the kernel struggle entry
-- stays reachable beside the native slots.
function T.spent_slots_refuse_with_their_reason()
  local rig = openRig({ leadPp = 0, launchId = "launch-screen-spent-local" })
  driveToMode(rig, "command")
  local request = assert(rig.screen:status().request, "the prompt mirrors its request")
  local struggle = struggleOptionFor(rig, request)
  local expected = expectedDirectFragment(struggle)
  rig.screen:input({ { type = "confirm" } })
  rig.pump(1)
  Assert.equal(
    rig.screen:status().mode,
    "awaiting_resolution",
    "Fight completes the spent turn through the projected struggle"
  )
  Assert.equal(#rig.submits, 1, "the completed turn submits exactly one reply")
  local sealed = assert(rig.submits[1], "the spent reply is recorded")
  Assert.deepEqual(sealed.choices[1], expected, "the sealed fragment keeps the projected struggle")
  Assert.isNil(rig.screen:status().request, "the answered request is no longer mirrored as open")
  rig.screen:dispose()
  rig.battle:dispose()
end

local openSealingScreen ---@type fun(launchId: string, specs: table[], requestId: integer): table

-- One paired tap on an unfocused move seals it once, like the retail
-- fight-menu touch: the matched press seals the exact projected fragment,
-- and a later orphan release seals nothing more.
function T.paired_tap_seals_an_unfocused_move_once()
  local rig = openSealingScreen("launch-paired-confirm-local", {
    {
      id = "move:0",
      slot = 0,
      move = "TACKLE",
      name = "Tackle",
      pp = 35,
      maxPp = 35,
      target = { kind = "position", position = 2 },
    },
    {
      id = "move:1",
      slot = 1,
      move = "GROWL",
      name = "Growl",
      pp = 40,
      maxPp = 40,
      target = { kind = "position", position = 2 },
    },
  }, 9010)
  rig.screen:input({ { type = "confirm" } })
  driveToMode(rig, "moves")
  Assert.equal(rig.screen:status().mode, "moves", "Fight opens move selection")
  Assert.equal(rig.screen:view().selection, "move:0", "move selection rests on the first slot")
  local x, y = 192, 236
  local request = assert(rig.screen:status().request, "the prompt mirrors its request")
  local projected = rig.expectedById["move:1"]
  Assert.notNil(projected, "the tapped slot carries its projected fragment")
  rig.screen:input({ { type = "pointer_down", pointerId = "touch:seal", x = x, y = y } })
  rig.screen:input({ { type = "pointer_up", pointerId = "touch:seal", x = x, y = y } })
  rig.pump(3)
  Assert.equal(#rig.submits, 1, "one matched tap on the unfocused slot seals once")
  Assert.equal(rig.screen:status().mode, "awaiting_resolution", "the sealed move waits for resolution")
  local sealed = assert(rig.submits[1], "the sealed reply is recorded")
  Assert.equal(sealed.requestId, request.requestId, "the reply answers the open request")
  Assert.equal(sealed.epoch, request.epoch, "the reply carries the open epoch")
  Assert.equal(sealed.controller, request.controller, "the reply carries the open controller")
  Assert.deepEqual(sealed.choices[1], projected, "the sealed fragment keeps its actor and target")
  rig.screen:input({ { type = "pointer_up", pointerId = "touch:orphan", x = x, y = y } })
  rig.pump(1)
  Assert.equal(#rig.submits, 1, "an orphan release seals nothing more")
  rig.screen:dispose()
end

---@param launchId string owning launch identity under test driving
---@param specs table[] projected move specs with id, move, name, pp, maxPp, and target under test driving
---@param requestId integer synthetic request identity under test driving
---@return table live screen-only rig with an accepting submit boundary
function openSealingScreen(launchId, specs, requestId)
  local BattleScreenState = require(STATE_MODULE)
  local Model = require(MODEL_MODULE)
  local rig = { submits = {}, measurement = dualMeasurement(), text = recordingText() }
  rig.windows = { calls = {} }
  function rig.windows.drawWindow(box, frameKey, background)
    rig.windows.calls[#rig.windows.calls + 1] = { box = box, frame = frameKey, background = background }
  end
  rig.audio = { plays = {} }
  function rig.audio.play(_, name)
    rig.audio.plays[#rig.audio.plays + 1] = name
    return true
  end
  function rig.audio.setEffectPan(_, _pan)
    return true
  end
  function rig.audio.playPanned(_, symbol, pan)
    rig.audio.plays[#rig.audio.plays + 1] = symbol
    rig.audio.pans = rig.audio.pans or {}
    rig.audio.pans[#rig.audio.pans + 1] = pan
    return true
  end
  function rig.audio.playFanfare(_, symbol)
    rig.audio.plays[#rig.audio.plays + 1] = symbol
    return true
  end
  function rig.audio.stop(_, _)
    return true
  end
  rig.assets = { hold = {}, images = {}, prepared = {}, released = {} }
  function rig.assets.prepare(demand)
    rig.assets.prepared[#rig.assets.prepared + 1] = demand
    return true
  end
  function rig.assets.drawable(key)
    if rig.assets.images[key] == nil then
      rig.assets.images[key] = fakeDrawable(key)
    end
    return rig.assets.images[key]
  end
  function rig.assets.release(key)
    rig.assets.released[key] = (rig.assets.released[key] or 0) + 1
  end
  local screen = BattleScreenState.new({
    splRandomState = { state = 0 },
    launchId = launchId,
    manifest = battleManifest(),
    model = Model,
    submit = function(reply)
      rig.submits[#rig.submits + 1] = reply
      return true
    end,
    measureDisplay = function()
      return rig.measurement
    end,
    assets = rig.assets,
    text = rig.text,
    windows = rig.windows,
    audio = rig.audio,
  })
  rig.screen = screen
  seedHeadlessPass(rig)
  rig.port = screen:presentationPort()
  completeSourceParticipantRoster(rig.port)
  function rig.pump(ticks, dt)
    for _ = 1, ticks or 1 do
      rig.screen:updateFixed(dt or TICK)
    end
  end
  local BattleProtocol = require("libs.battle.src.BattleProtocol")
  local offered = {}
  rig.expectedById = {}
  for _, spec in ipairs(specs) do
    local choice = {
      actor = { combatant = 1, activation = 1 },
      kind = "attack",
      payload = { moveSlot = spec.slot, target = spec.target },
    }
    BattleProtocol.validateTarget(spec.target)
    BattleProtocol.validateChoice(choice, "action")
    local offeredChoice = {
      id = spec.id,
      role = "move",
      display = { move = spec.move, name = spec.name, pp = spec.pp, maxPp = spec.maxPp },
      enabled = spec.enabled ~= false,
      choice = choice,
    } --[[@as table<string, unknown>]]
    if spec.reason ~= nil then
      offeredChoice.reason = spec.reason
    end
    offered[#offered + 1] = offeredChoice
    rig.expectedById[spec.id] = choice
  end
  local actors = {
    {
      combatant = 1,
      activation = 1,
      kind = "action",
      choices = offered,
    },
  }
  local decision = {
    requestId = requestId,
    epoch = 1,
    controller = "player",
    kind = "action",
    actors = actors,
  }
  decision.options = {
    requestId = requestId,
    epoch = 1,
    controller = "player",
    kind = "action",
    actors = actors,
  }
  local function ownRecord()
    return {
      combatant = 1,
      position = 1,
      participant = 1,
      side = 1,
      controller = "player",
      active = true,
      hp = 52,
      maxHp = 52,
      species = "EEVEE",
      form = 0,
      name = "LEAD",
      level = 20,
      selector = "back",
      ballKey = "POKE_BALL",
      moves = { { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 } },
    }
  end
  local function foeRecordEntry()
    return {
      combatant = 3,
      position = 2,
      participant = 3,
      side = 2,
      controller = "wild",
      active = true,
      hp = 57,
      maxHp = 57,
      species = "EEVEE",
      form = 0,
      name = "FOE",
      level = 20,
      selector = "front",
      ballKey = "POKE_BALL",
    }
  end
  rig.expectedChoice = rig.expectedById[specs[1].id]
  rig.port.present({
    launchId = launchId,
    packetId = 4242,
    events = {},
    before = { playerTrainer = { classKey = "PKMN_TRAINER_ETHAN" }, own = { ownRecord() }, foes = { foeRecordEntry() } },
    after = { playerTrainer = { classKey = "PKMN_TRAINER_ETHAN" }, own = { ownRecord() }, foes = { foeRecordEntry() } },
    request = decision,
    result = nil,
  })
  for _ = 1, 600 do
    rig.pump(1)
    local status = rig.screen:status()
    if status.mode == "failed" then
      error("the sealing screen failed while driving to command: " .. tostring(status.error), 0)
    end
    if
      status.mode == "command"
      and rig.screen:view().menuInputEnabled
      and status.request ~= nil
      and status.request.requestId == requestId
    then
      if rig.screen:view().cursorVisible ~= true then
        rig.screen:input({ { type = "navigate", direction = "left" } })
        rig.pump(1)
      end
      return rig
    end
  end
  error("the sealing screen never reached its command decision", 0)
  return rig
end

-- The main menu slides in with SLIDEIN only the first time a battler's
-- command menu opens (opponent->mainMenuShown); later prompts for the
-- same battler open the menu in place.
function T.command_menu_slides_in_once_per_battler_with_its_cue()
  local rig = openSealingScreen("launch-screen-slide-once", {
    {
      id = "move:0",
      slot = 0,
      move = "TACKLE",
      name = "Tackle",
      pp = 35,
      maxPp = 35,
      target = { kind = "position", position = 2 },
    },
  }, 4320)
  local function slides()
    local count = 0
    for _, symbol in ipairs(rig.audio.plays) do
      if symbol == "SEQ_SE_DP_SLIDEIN" then
        count = count + 1
      end
    end
    return count
  end
  Assert.equal(slides(), 1, "the first command prompt slides in with SLIDEIN")
  rig.screen:_enterActorPrompt()
  Assert.equal(rig.screen._menuRevealStep, 4, "a later prompt for the same battler opens without the slide")
  rig.pump(2)
  Assert.equal(slides(), 1, "the later prompt voices no SLIDEIN")
  Assert.isTrue(rig.screen:view().menuInputEnabled == true, "the in-place menu accepts input")
  rig.screen:dispose()
end

function T.target_navigation_uses_native_slots_and_remembers_the_target_beneath_cancel()
  local rig = openSealingScreen("launch-screen-target-grid", {
    {
      id = "move:0",
      slot = 0,
      move = "TACKLE",
      name = "Tackle",
      pp = 35,
      maxPp = 35,
      target = { kind = "position", position = 2 },
    },
  }, 4311)
  local screen = rig.screen
  screen._mode = "target"
  screen._selection = "target:0"
  screen._targetCandidates = {
    { id = "target:0", controlId = "target:0", enabled = true },
    { id = "target:1", controlId = "target:2", enabled = true },
  }

  screen:_navigateTargets("right")
  Assert.equal(
    screen._selection,
    "target:2",
    "right follows the native lower-row neighbor despite target-choice ordinals"
  )
  screen:_navigateTargets("down")
  Assert.equal(screen._selection, "cancel", "down from a lower target reaches the cancel row")
  screen:_navigateTargets("up")
  Assert.equal(screen._selection, "target:2", "up from cancel restores the previous target slot")
  rig.screen:dispose()
end

function T.double_ally_targets_keep_both_native_slots()
  local rig = openSealingScreen("launch-screen-double-ally-targets", {
    {
      id = "move:0",
      slot = 0,
      move = "HELPING_HAND",
      name = "Helping Hand",
      pp = 20,
      maxPp = 20,
      target = { kind = "position", position = 1 },
    },
  }, 4312)
  local screen = rig.screen
  local lead = assert(screen._timeline._battlers[1], "the opening retains its lead battler")
  lead.position = 1
  screen._timeline._battlers[2] = {
    combatant = 2,
    activation = 2,
    side = 1,
    position = 2,
    active = true,
    visible = true,
    hp = 30,
    maxHp = 30,
  }
  screen._timeline._order[#screen._timeline._order + 1] = 2

  screen:_submitMove({
    id = "move:0",
    display = { move = "HELPING_HAND" },
    targets = {
      { id = "ally-left", combatant = 1, enabled = true, choice = { target = 1 } },
      { id = "ally-right", combatant = 2, enabled = true, choice = { target = 2 } },
    },
  })

  local view = screen:view()
  Assert.equal(screen:status().mode, "target", "a double ally move opens the native target menu")
  Assert.equal(view.selection, "target:0", "the left ally keeps its native lower-left slot")
  Assert.equal(view.targets[1].id, "target:0", "side type 2 maps to the lower-left control")
  Assert.equal(view.targets[2].id, "target:2", "side type 4 maps to the lower-right control")
  screen:dispose()
end

---@param screen table live battle screen under target setup
local function doubleAllyBattlers(screen)
  local lead = assert(screen._timeline._battlers[1], "the opening retains its lead battler")
  lead.position = 1
  screen._timeline._battlers[2] = {
    combatant = 2,
    activation = 2,
    side = 1,
    position = 2,
    active = true,
    visible = true,
    hp = 30,
    maxHp = 30,
  }
  screen._timeline._order[#screen._timeline._order + 1] = 2
end

-- The target menu opens on the native priority cell, not on the first
-- kernel candidate: the lower-left ally outranks a kernel-first
-- lower-right ally.
function T.target_focus_prefers_the_native_priority_over_kernel_order()
  local rig = openSealingScreen("launch-screen-target-priority", {
    {
      id = "move:0",
      slot = 0,
      move = "HELPING_HAND",
      name = "Helping Hand",
      pp = 20,
      maxPp = 20,
      target = { kind = "position", position = 1 },
    },
  }, 4313)
  local screen = rig.screen
  doubleAllyBattlers(screen)
  screen:_submitMove({
    id = "move:0",
    display = { move = "HELPING_HAND" },
    targets = {
      { id = "ally-right", combatant = 2, enabled = true, choice = { target = 2 } },
      { id = "ally-left", combatant = 1, enabled = true, choice = { target = 1 } },
    },
  })
  Assert.equal(screen:status().mode, "target", "a double ally move opens the native target menu")
  Assert.equal(
    screen:view().selection,
    "target:0",
    "the lower-left cell wins over the kernel-first lower-right candidate"
  )
  screen:dispose()
end

-- Reopening the same move range reselects the remembered target cell
-- while it stays enabled; a changed range falls back to the native
-- priority order.
function T.target_focus_returns_to_the_remembered_cell_for_the_same_range()
  local rig = openSealingScreen("launch-screen-target-recall", {
    {
      id = "move:0",
      slot = 0,
      move = "HELPING_HAND",
      name = "Helping Hand",
      pp = 20,
      maxPp = 20,
      target = { kind = "position", position = 1 },
    },
  }, 4314)
  local screen = rig.screen
  doubleAllyBattlers(screen)
  local entry = {
    id = "move:0",
    display = { move = "HELPING_HAND" },
    targets = {
      { id = "ally-left", combatant = 1, enabled = true, choice = { target = 1 } },
      { id = "ally-right", combatant = 2, enabled = true, choice = { target = 2 } },
    },
  }
  screen:_submitMove(entry)
  Assert.equal(screen:view().selection, "target:0", "the first opening follows the native priority")
  local combatant = assert(screen:_actingCombatant(), "the target choice answers the acting entry")
  local rangeKey = assert(screen._targetRangeKey, "the open target choice names its move range")
  screen._savedTargetCursor[combatant] = { id = "target:2", range = rangeKey }
  screen:_submitMove(entry)
  Assert.equal(screen:view().selection, "target:2", "the same range reopens on the remembered cell")
  screen._savedTargetCursor[combatant] = { id = "target:2", range = "range:changed" }
  screen:_submitMove(entry)
  Assert.equal(screen:view().selection, "target:0", "a changed range falls back to the native priority")
  screen:dispose()
end

-- Pressing an illegal target cell arms nothing: the native touch
-- callback answers it with no input and no button feedback.
function T.disabled_target_presses_arm_nothing()
  local rig = openSealingScreen("launch-screen-target-press-gate", {
    {
      id = "move:0",
      slot = 0,
      move = "TACKLE",
      name = "Tackle",
      pp = 35,
      maxPp = 35,
      target = { kind = "position", position = 2 },
    },
  }, 4315)
  local screen = rig.screen
  screen._mode = "target"
  screen._menuGateTicks = 0
  screen._selection = "target:3"
  screen._targetCandidates = {
    { id = "upper-left", controlId = "target:3", enabled = true },
    { id = "upper-right", controlId = "target:1", enabled = false, reason = "no target" },
  }
  screen:_consume({
    type = "battle_press",
    control = { scope = "target", id = "target:1" },
    pointerId = "touch:illegal",
  })
  Assert.isNil(screen._armed, "an illegal target press arms no capture")
  Assert.equal(screen._selection, "target:3", "an illegal target press moves no focus")
  screen:_consume({
    type = "battle_press",
    control = { scope = "target", id = "target:3" },
    pointerId = "touch:legal",
  })
  Assert.notNil(screen._armed, "an admitted target press still arms its capture")
  screen:dispose()
end

-- Special kinds keep the native four-slot touch topology under new
-- labels: pressing the Fight band in safari focuses the ball command
-- instead of being ignored.
function T.safari_presses_follow_the_relabelled_command_topology()
  local rig = openRig({ launchId = "launch-screen-safari-topology" })
  driveToMode(rig, "command")
  rig.screen._kind = "safari"
  rig.screen:_restoreCommandSelection()
  Assert.equal(rig.screen:view().selection, "safari-ball", "safari opens on its ball command")
  rig.screen:_consume({
    type = "battle_press",
    control = { scope = "command", id = "fight" },
    pointerId = "touch:ball",
  })
  Assert.equal(rig.screen:view().selection, "safari-ball", "the Fight band press selects the relabelled ball slot")
  Assert.notNil(rig.screen._armed, "the relabelled press arms its capture")
  rig.screen:dispose()
  rig.battle:dispose()
end

-- A production safari launch (kind wild plus the safari capture
-- context) presents the safari command surface, and each safari
-- command seals the kernel fragment the session actually offers:
-- bait and mud as the confirm actions, the ball as the stocked
-- SAFARI_BALL item fragment (battle_controller_player.c buffers
-- 1=Ball, 2=Bait, 3=Mud, 4=Run).
function T.safari_commands_seal_through_the_real_kind_and_kernel_roles()
  local rig = openRig({
    launchId = "launch-screen-safari-commands",
    captureContext = { mode = "safari", sessionId = "safari-screen-test", ballsRemainingBefore = 5 },
    seed = 0x5AF411,
  })
  driveToMode(rig, "command")
  Assert.equal(rig.screen._kind, "safari", "the safari capture context presents the safari kind")
  Assert.equal(rig.screen:view().selection, "safari-ball", "safari opens on its ball command")
  Assert.equal(
    rig.screen:view().message,
    "What will MINT throw?",
    "the safari command prompt uses the native trainer throw wording"
  )
  rig.screen:_activateCommand("safari-bait")
  Assert.equal(#rig.submits, 1, "the bait command seals one reply")
  local bait = assert(rig.submits[1].choices[1], "the bait reply carries its fragment")
  Assert.equal(bait.kind, "confirm", "bait seals as a confirm fragment")
  Assert.equal(bait.payload.action, "throw_bait", "bait seals the kernel bait action")
  driveToMode(rig, "command")
  rig.screen:_activateCommand("safari-mud")
  Assert.equal(#rig.submits, 2, "the mud command seals one reply")
  local mud = assert(rig.submits[2].choices[1], "the mud reply carries its fragment")
  Assert.equal(mud.kind, "confirm", "mud seals as a confirm fragment")
  Assert.equal(mud.payload.action, "throw_rock", "mud seals the kernel rock action")
  driveToMode(rig, "command")
  rig.screen:_activateCommand("safari-ball")
  Assert.equal(#rig.submits, 3, "the ball command seals one reply")
  local ball = assert(rig.submits[3].choices[1], "the ball reply carries its fragment")
  Assert.equal(ball.kind, "item", "the ball seals as an item fragment")
  Assert.equal(ball.payload.item, "SAFARI_BALL", "the ball seals the stocked safari ball")
  Assert.deepEqual(ball.payload.target, { kind = "combatant", combatant = 3 }, "the ball aims at the opposing foe")
  rig.screen:dispose()
  rig.battle:dispose()
end

-- A production contest launch presents the frozen held facts and the
-- event-time ball counter on its command view: the ball command seals
-- the stocked SPORT_BALL item fragment, the counter drops when the
-- throw spends, and the party command seals no switch reply.
function T.contest_launch_presents_held_facts_and_seals_the_sport_ball()
  local heldMon = foeRecord("TOTODILE", 7, 0x5EED0017)
  local rig = openRig({
    launchId = "launch-screen-contest-held",
    captureContext = { mode = "contest", sessionId = "contest-screen-test", ballsRemainingBefore = 20 },
    contestHeldMon = heldMon,
    itemCatalog = ItemFixture.makeCatalog(),
    seed = 0x5AF411,
  })
  driveToMode(rig, "command")
  Assert.equal(rig.screen._kind, "bug-contest", "the contest capture context presents the contest kind")
  local view = rig.screen:view()
  Assert.equal(view.sportBalls, 20, "the command view presents the opening sport-ball counter")
  Assert.isTrue(type(view.contestHeld) == "table", "the command view presents the frozen held facts")
  Assert.equal(view.contestHeld.species, "TOTODILE", "the held facts name the held species")
  Assert.equal(view.contestHeld.form, 0, "the held facts name the held form")
  Assert.equal(view.contestHeld.level, 7, "the held facts name the held level")
  Assert.isTrue(
    type(view.contestHeld.gender) == "string" and view.contestHeld.gender ~= "",
    "the held facts name the held gender"
  )
  Assert.equal(view.contestHeld.iconKey, "TOTODILE/f0", "the held facts name the held icon")

  rig.screen:_activateCommand("pokemon")
  Assert.equal(#rig.submits, 0, "the party command seals no switch reply in the contest")
  rig.screen:_activateCommand("bug-contest-ball")
  Assert.equal(#rig.submits, 1, "the sport-ball command seals one reply")
  local ball = assert(rig.submits[1].choices[1], "the ball reply carries its fragment")
  Assert.equal(ball.kind, "item", "the ball seals as an item fragment")
  Assert.equal(ball.payload.item, "SPORT_BALL", "the ball seals the stocked sport ball")
  for _ = 1, 900 do
    rig.pump(1)
    if rig.screen:view().sportBalls == 19 then
      break
    end
    if rig.battle:status().phase == "complete" then
      break
    end
  end
  Assert.equal(rig.screen:view().sportBalls, 19, "the spent sport ball drops the presented counter")
  rig.screen:dispose()
  rig.battle:dispose()
end

function T.move_cursor_returns_to_the_last_selected_slot()
  local rig = openSealingScreen("launch-screen-move-cursor-memory", {
    {
      id = "move:0",
      slot = 0,
      move = "TACKLE",
      name = "Tackle",
      pp = 35,
      maxPp = 35,
      target = { kind = "position", position = 2 },
    },
    {
      id = "move:1",
      slot = 1,
      move = "GROWL",
      name = "Growl",
      pp = 40,
      maxPp = 40,
      target = { kind = "position", position = 2 },
    },
  }, 4320)
  local screen = rig.screen
  local combatant = assert(screen:_actingCombatant(), "the move choice answers the acting entry")
  screen:input({ { type = "confirm" } })
  rig.pump(2)
  Assert.equal(screen:status().mode, "moves", "confirming Fight opens move selection")
  Assert.equal(screen:view().selection, "move:0", "the move menu opens on the first slot")
  screen:input({ { type = "navigate", direction = "right" } })
  rig.pump(1)
  Assert.equal(screen:view().selection, "move:1", "right steps to the second slot")
  -- A previous turn's confirm left its cell behind: reopening reselects
  -- it while the slot stays enabled and falls back otherwise.
  screen._savedMoveCursor[combatant] = { x = 1, y = 0 }
  Assert.equal(screen:_restoreMoveSelection(), "move:1", "reopening reselects the remembered slot")
  screen._savedMoveCursor[combatant] = { x = 0, y = 1 }
  Assert.equal(
    screen:_restoreMoveSelection(),
    "move:0",
    "a disabled remembered slot falls back to the first enabled move"
  )
  screen._savedMoveCursor[combatant] = nil
  screen:input({ { type = "navigate", direction = "right" } })
  rig.pump(1)
  Assert.equal(screen:view().selection, "move:1", "right steps back to the second slot")
  screen:input({ { type = "confirm" } })
  rig.pump(1)
  Assert.equal(#rig.submits, 1, "confirming the second slot seals exactly once")
  Assert.deepEqual(
    screen._savedMoveCursor[combatant],
    { x = 1, y = 0 },
    "confirming a move remembers its fight-menu cell"
  )
  screen:dispose()
end

-- A Fight with no usable move refuses with the kernel reason instead
-- of opening a dead move list: the decision stays open, nothing
-- seals, and repeating Fight still seals nothing.
function T.fight_with_no_usable_move_refuses_without_spending()
  local rig = openSealingScreen("launch-screen-spent-fight-local", {
    {
      id = "move:0",
      slot = 0,
      move = "TACKLE",
      name = "Tackle",
      pp = 0,
      maxPp = 35,
      enabled = false,
      reason = "no_pp",
      target = { kind = "position", position = 2 },
    },
    {
      id = "move:1",
      slot = 1,
      move = "GROWL",
      name = "Growl",
      pp = 0,
      maxPp = 40,
      enabled = false,
      reason = "no_pp",
      target = { kind = "position", position = 2 },
    },
  }, 9021)
  local request = assert(rig.screen:status().request, "the prompt mirrors its request")
  rig.screen:input({ { type = "confirm" } })
  rig.pump(1)
  Assert.equal(rig.screen:status().mode, "command", "Fight with no usable move stays on the command decision")
  Assert.equal(#rig.submits, 0, "the refusal spends no turn")
  Assert.equal(rig.screen:status().request.requestId, request.requestId, "the refusal keeps the same request open")
  Assert.equal(rig.screen:view().message, "no_pp", "the refusal repeats the kernel reason")
  rig.screen:input({ { type = "confirm" } })
  rig.pump(1)
  Assert.equal(rig.screen:status().mode, "command", "a repeated Fight still stays on the command decision")
  Assert.equal(#rig.submits, 0, "a repeated Fight still seals nothing")
  Assert.equal(rig.screen:status().request.requestId, request.requestId, "a repeated Fight keeps the same request open")
  rig.screen:dispose()
end

-- The settled command root keeps its framed select prompt: the
-- top-screen narration names the acting lead while the command menu
-- stays open over it, so the view never goes chrome-only mid-decision.
function T.command_root_keeps_the_framed_select_prompt()
  local rig = openRig({})
  driveToMode(rig, "command")
  local prompt = rig.screen:view().message
  Assert.isTrue(prompt ~= "", "the settled command root keeps the staged prompt")
  Assert.isTrue(string.find(prompt, "EEVEE", 1, true) ~= nil, "the staged prompt substitutes the acting battler")
  Assert.isTrue(string.find(prompt, "YESNO", 1, true) == nil, "the command child draws its own choice controls")
  rig.screen:dispose()
  rig.battle:dispose()
end

-- A command actor with no displayed battler still fails loudly: the
-- resolver never invents a fallback actor, so a genuinely dangling
-- entry trips the integer-slot binding instead of painting over
-- corrupt display facts.
function T.dangling_command_actor_still_trips_the_slot_assert()
  local rig = openRig({})
  driveToMode(rig, "command")
  rig.screen._request.actors[1].combatant = 999
  rig.screen._menuGateTicks = 1
  local ok, err = pcall(function()
    return rig.screen:_snapshot()
  end)
  Assert.isFalse(ok, "the dangling actor never resolves into a snapshot")
  Assert.isTrue(
    tostring(err):find("integer source battle slot", 1, true) ~= nil,
    "the failure names the slot binding: " .. tostring(err)
  )
  rig.screen:dispose()
  rig.battle:dispose()
end

-- Complete projected intents seal unchanged: side-wide and field-wide
-- fragments never open a picker and never rewrite their target.
function T.projected_side_and_field_targets_seal_unchanged()
  local side = openSealingScreen("launch-sealed-side-local", {
    {
      id = "move:0",
      slot = 0,
      move = "TACKLE",
      name = "Tackle",
      pp = 35,
      maxPp = 35,
      target = { kind = "side", side = 2 },
    },
  }, 9001)
  side.screen:input({ { type = "confirm" } })
  driveToMode(side, "moves")
  Assert.equal(side.screen:status().mode, "moves", "Fight opens move selection for the side intent")
  side.screen:input({ { type = "confirm" } })
  side.pump(1)
  Assert.equal(#side.submits, 1, "the side intent seals without a picker")
  Assert.isTrue(side.screen:status().mode ~= "target", "the side intent never opens target selection")
  local sideSealed = assert(side.submits[1], "the side reply is recorded")
  Assert.deepEqual(sideSealed.choices[1], side.expectedChoice, "the side fragment keeps its target")
  side.screen:dispose()
  local field = openSealingScreen("launch-sealed-field-local", {
    { id = "move:0", slot = 0, move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35, target = { kind = "field" } },
  }, 9002)
  field.screen:input({ { type = "confirm" } })
  driveToMode(field, "moves")
  Assert.equal(field.screen:status().mode, "moves", "Fight opens move selection for the field intent")
  field.screen:input({ { type = "pointer_down", pointerId = "touch:field", x = 64, y = 237 } })
  field.screen:input({ { type = "pointer_up", pointerId = "touch:field", x = 64, y = 237 } })
  field.pump(3)
  Assert.equal(#field.submits, 1, "touch on the focused slot seals the field intent")
  Assert.isTrue(field.screen:status().mode ~= "target", "the field intent never opens target selection")
  local fieldSealed = assert(field.submits[1], "the field reply is recorded")
  Assert.deepEqual(fieldSealed.choices[1], field.expectedChoice, "the field fragment keeps its target")
  field.screen:dispose()
end

-- Overlong labels never escape their regions: narration and menu text
-- truncate through the borrowed measure service.
function T.long_labels_truncate_inside_their_regions()
  local rig = openRig({})
  driveToMode(rig, "command")
  rig.screen:input({ { type = "confirm" } })
  rig.pump(1)
  local graphics = FakeGraphics.new({})
  rig.screen:draw({ graphics = graphics })
  for _, drawn in ipairs(rig.text.draws) do
    Assert.isTrue(#drawn.content <= 30, "drawn labels stay inside their regions: " .. drawn.content)
  end
  rig.screen:dispose()
  rig.battle:dispose()
end

-- Narration consumes its acknowledgement edges: confirming during the
-- opening never submits and never exposes the prompt early.
function T.opening_narration_consumes_its_edges()
  local rig = openRig({ launchId = "launch-screen-narration-local" })
  local opened = false
  for _ = 1, 60 do
    rig.pump(1)
    local mode = rig.screen:status().mode
    if mode == "intro" or mode == "narration" then
      opened = true
      break
    end
  end
  Assert.isTrue(opened, "the opening plays its cues first")
  rig.screen:input({ { type = "confirm" } })
  rig.screen:input({ { type = "confirm" } })
  rig.pump(2)
  Assert.equal(#rig.submits, 0, "narration edges never submit")
  driveToMode(rig, "command")
  rig.screen:dispose()
  rig.battle:dispose()
end

-- Outside presses change nothing and dismiss nothing; the input key
-- stays stable across redraws and turns on semantic changes.
function T.outside_presses_change_nothing_and_keys_track_semantics()
  local rig = openRig({})
  driveToMode(rig, "command")
  local key = assert(rig.screen:status().presentation, "the prompt carries its plan").inputKey
  rig.screen:input({ { type = "pointer_down", pointerId = "touch:9", x = 10, y = 10 } })
  rig.screen:input({ { type = "pointer_up", pointerId = "touch:9", x = 10, y = 10 } })
  rig.pump(1)
  Assert.equal(rig.screen:status().mode, "command", "outside presses keep the decision")
  Assert.equal(#rig.submits, 0, "outside presses seal nothing")
  Assert.equal(rig.screen:status().presentation.inputKey, key, "redraws keep the input identity")
  rig.screen:input({ { type = "confirm" } })
  rig.pump(1)
  Assert.isTrue(rig.screen:status().presentation.inputKey ~= key, "semantic changes turn the input key")
  rig.screen:dispose()
  rig.battle:dispose()
end

-- A per-case resolver override replaces the whole paired plan and an
-- unknown override key fails the screen explicitly instead of half
-- resolving.
function T.case_overrides_replace_plans_and_bad_keys_fail()
  local defaults = BattleScreenInterface.defaults()
  local seen = {}
  local custom = {}
  for key, resolver in pairs(defaults) do
    custom[key] = function(context, view)
      seen[#seen + 1] = key
      local plan = resolver(context, view)
      plan.content.overrideTag = "local-probe"
      return plan
    end
  end
  local rig = openRig({ overrides = { cases = custom }, launchId = "launch-screen-override-local" })
  driveToMode(rig, "command")
  Assert.isTrue(#seen > 0, "the per-case override resolves")
  Assert.equal(rig.screen:status().presentation.content.overrideTag, "local-probe", "the override plan publishes")
  rig.screen:dispose()
  rig.battle:dispose()
  local sad =
    openRig({ overrides = { cases = { noSuchCase = function() end } }, launchId = "launch-screen-badkey-local" })
  sad.pump(2)
  Assert.equal(sad.screen:status().mode, "failed", "an unknown override key fails explicitly")
  sad.screen:dispose()
  sad.battle:dispose()
end

-- Screen drawing restores borrowed graphics state exactly.
function T.screen_draw_restores_borrowed_state()
  local rig = openRig({})
  driveToMode(rig, "command")
  local graphics = FakeGraphics.new({})
  local function state()
    local r, g, b, a = graphics.getColor()
    return {
      color = { r, g, b, a },
      canvas = graphics.getCanvas(),
      shader = graphics.getShader(),
      blend = graphics.getBlendMode(),
      scissor = graphics.getScissor(),
      depth = graphics:pushDepth(),
    }
  end
  local before = state()
  rig.screen:draw({ graphics = graphics })
  Assert.deepEqual(state(), before, "the screen draw restores borrowed graphics state exactly")
  Assert.isTrue(#graphics.draws > 0, "the screen draw reaches the recording boundary")
  rig.screen:dispose()
  rig.battle:dispose()
end

-- Direct native-pane harness: synthetic snapshots through the real battle
-- renderer with minting asset stubs and a recording text boundary, so
-- composite anchors, cell quads, and dynamic wording pin exactly.
local RENDERER_MODULE = "game.hgss.src.battle.BattleRenderer"

---@param overrides table? snapshot fields replacing the healthy defaults
---@return table internal semantic snapshot under drawing
local function nativeView(overrides)
  local view = {
    mode = "command",
    selection = "fight",
    armed = nil,
    requestId = 7,
    message = "",
    messageId = 1,
    battlers = {
      {
        combatant = 1,
        side = 1,
        hp = 30,
        maxHp = 30,
        visible = true,
        name = "LEAD",
        level = 9,
        exp = 120,
        condition = "burn",
        shakeDx = 0,
      },
      {
        combatant = 2,
        side = 2,
        hp = 12,
        maxHp = 12,
        visible = true,
        name = "FOE",
        level = 3,
        exp = nil,
        condition = nil,
        shakeDx = 0,
      },
    },
    commands = {
      { id = "fight", enabled = true, label = "FIGHT" },
      { id = "bag", enabled = true, label = "BAG" },
      { id = "pokemon", enabled = true, label = "POKEMON" },
      { id = "run", enabled = true, label = "RUN" },
    },
    moves = {
      { slot = 0, name = "TACKLE", pp = 35, maxPp = 35, moveType = "NORMAL", enabled = true },
      { slot = 1, name = "GROWL", pp = 40, maxPp = 40, moveType = "NORMAL", enabled = true },
    },
    ownBalls = { 1, 2, 0, 0, 0, 0 },
    foeBalls = { 1, 1, 0, 0, 0, 0 },
    arrowFrame = 1,
    hudPatchSpans = battleManifest().hud.patchSpans,
    textPalettes = {
      narration = battleManifest().messages.roles.narration.palette,
      hud = battleManifest().messages.roles.hud.palette,
      menu = battleManifest().messages.roles.menu.palette,
    },
    menuText = { pp = "PP", cancel = "CANCEL", targetCancel = "CANCEL" },
    childIntent = nil,
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      view[key] = value
    end
  end
  return view
end

---@param paneId string drawn pane identity
---@param view table internal semantic snapshot under drawing
---@param layout string? interaction layout under drawing
---@param held string[]? artwork keys reporting unavailable
---@return table graphics, text, and window records behind one draw
local function drawNativePane(paneId, view, layout, held, doublesHud, graphicsOverride, observer)
  local BattleRenderer = require(RENDERER_MODULE)
  local graphics = graphicsOverride or FakeGraphics.new({})
  local text = recordingText()
  local windows = { calls = {} }
  function windows.drawWindow(box, frameKey, background)
    windows.calls[#windows.calls + 1] = { box = box, frame = frameKey, background = background }
  end
  local missing = {}
  local pictureRecords = {}
  for _, key in ipairs(held or {}) do
    missing[key] = true
  end
  local drawView = {}
  for key, value in pairs(view) do
    drawView[key] = value
  end
  drawView.effectInstances = drawView.effectInstances or {}
  -- Direct renderer snapshots carry no screen enrichment: settled
  -- pictures require the scene-published species height, so hand-built
  -- battlers without one stand on the zero baseline the renderer
  -- previously defaulted.
  for _, battler in ipairs(drawView.battlers or {}) do
    if type(battler) == "table" and battler.sourceHeight == nil then
      battler.sourceHeight = 0
    end
  end
  local manifest = battleManifest()
  drawView.slotGeometry = manifest.battlefield.slots
  drawView.hudSections = { player = manifest.hud.player, enemy = manifest.hud.enemy }
  drawView.gaugeFamilies = {
    player = manifest.hud.partyGauges[2],
    enemy = manifest.hud.partyGauges[1],
  }
  drawView.menuLayers = view.menuLayers
    or {
      command = manifest.menus.command.screens,
      moves = manifest.menus.moves.screens,
      target = manifest.menus.target.screens,
      twoOption = manifest.menus.twoOption.screens,
    }
  drawView.hudSections.player.componentBase = 128
  drawView.hudSections.enemy.componentBase = 128
  drawView.hudPatchSpans = manifest.hud.patchSpans
  drawView.textPalettes = drawView.textPalettes
    or {
      narration = manifest.messages.roles.narration.palette,
      hud = manifest.messages.roles.hud.palette,
      menu = manifest.messages.roles.menu.palette,
    }
  drawView.menuText = drawView.menuText or { pp = "PP", cancel = "CANCEL", targetCancel = "CANCEL" }
  local resources = {
    graphics = graphics,
    text = text,
    windows = windows,
    assets = {
      drawable = function(_, key)
        if missing[key] then
          return nil
        end
        local width = key == "gauges:player" and 512 or key == "gauges:enemy" and 128 or nil
        if key:match("^battle:icon:") ~= nil then
          return fakeDrawable(key, 32, 32)
        end
        return fakeDrawable(key, width, 8)
      end,
      renderPictures = function(_, _, frame)
        pictureRecords = assert(frame.primitives, "production renders its typed composition frame")
        if observer ~= nil then
          observer.compositionFrame = frame
        end
        CompositionFrameDrain.drain(graphics, frame)
        return { handle = "picture-pass" }
      end,
    },
    frameKey = "default",
    sceneImageKey = "scene:test",
    doublesHud = doublesHud or manifest.hud.doubles,
  }
  local content = {}
  for _, section in pairs(resources.doublesHud) do
    section.componentBase = 128
  end
  if paneId == "interaction" then
    content = { layout = layout or "command" }
  end
  BattleRenderer.drawPane(resources, drawView, paneId, content)
  return { graphics = graphics, text = text, windows = windows, pictures = pictureRecords }
end

-- Command facts follow the four native slots even when a launch replaces
-- their identities. A restricted surface leaves the remaining slots empty
-- instead of inventing ordinary labels for controls it does not offer.
function T.command_controls_draw_only_the_offered_surface_slots()
  local tutorial = drawNativePane(
    "interaction",
    nativeView({
      commands = {
        { id = "fight", enabled = true, label = "FIGHT" },
        { id = "bag", enabled = true, label = "BAG" },
      },
    }),
    "command"
  )
  local tutorialLabels = {}
  for _, entry in ipairs(tutorial.text.draws) do
    tutorialLabels[entry.content] = true
  end
  Assert.isTrue(tutorialLabels.FIGHT == true, "the restricted surface draws Fight from its first slot")
  Assert.isTrue(tutorialLabels.BAG == true, "the restricted surface draws Bag from its second slot")
  Assert.isNil(tutorialLabels.POKEMON, "the restricted surface leaves the third command slot empty")
  Assert.isNil(tutorialLabels.RUN, "the restricted surface leaves the fourth command slot empty")

  local safari = drawNativePane(
    "interaction",
    nativeView({
      selection = "safari-ball",
      commands = {
        { id = "safari-ball", enabled = true, label = "BALL" },
        { id = "safari-bait", enabled = true, label = "BAIT" },
        { id = "safari-mud", enabled = true, label = "MUD" },
        { id = "run", enabled = true, label = "RUN" },
      },
    }),
    "command"
  )
  local safariLabels = {}
  for _, entry in ipairs(safari.text.draws) do
    safariLabels[entry.content] = true
  end
  Assert.isTrue(safariLabels.BALL == true, "the Fight slot draws its staged ball label")
  Assert.isTrue(safariLabels.BAIT == true, "the Bag slot draws its staged bait label")
  Assert.isTrue(safariLabels.MUD == true, "the Pokemon slot draws its staged mud label")
  Assert.isTrue(safariLabels.RUN == true, "the Run slot keeps its staged run label")
  Assert.isNil(safariLabels.FIGHT, "a relabelled slot does not also draw the ordinary Fight label")
  Assert.isNil(safariLabels.BAG, "a relabelled slot does not also draw the ordinary Bag label")
  Assert.isNil(safariLabels.POKEMON, "a relabelled slot does not also draw the ordinary Pokemon label")
end

---@param pictures table[] rendered source picture records
---@param handle string staged drawable identity
---@return table[] matching source picture records
local function pictureRecordsOf(pictures, handle)
  local found = {}
  for _, record in ipairs(pictures) do
    if type(record.image) == "table" and record.image.handle == handle then
      found[#found + 1] = record
    end
  end
  return found
end

---@param graphics table recording graphics boundary under inspection
---@param handle string artwork identity under inspection
---@return table[] draws carrying that artwork identity, in draw order
local function drawsOf(graphics, handle)
  local found = {}
  for _, entry in ipairs(graphics.draws) do
    if type(entry.image) == "table" and entry.image.handle == handle then
      found[#found + 1] = entry
    end
  end
  return found
end

function T.target_renderer_uses_icon_clock_and_keeps_empty_source_buttons()
  -- Every menu palette slot carries a distinct color so the printed
  -- slots are observable.
  local colors = {}
  for index = 1, 256 do
    colors[index] = { r = index / 256, g = 0, b = 0 }
  end
  local view = nativeView({
    mode = "target",
    selection = "target:0",
    cursorVisible = false,
    textPalettes = { menu = { colors = colors } },
    menuText = {
      pp = "PP",
      cancel = "CANCEL",
      targetCancel = "BACK",
      targetGender = { female = { text = "F", color = 4 } },
    },
    targetCandidates = {
      {
        id = "target:0",
        enabled = true,
        visible = true,
        exists = true,
        name = "FOE",
        gender = "female",
        side = 2,
        sideType = 3,
        iconKey = "EEVEE/f0",
        iconFrameIndex = 2,
      },
    },
  })
  local drawn = drawNativePane("interaction", view, "target", {})
  local icon =
    assert(drawsOf(drawn.graphics, "battle:icon:EEVEE/f0:frame:2")[1], "the selected native icon frame draws")
  Assert.equal(icon.x, 180, "the source icon anchor centers the 32-pixel sprite at x 196")
  Assert.equal(icon.y, 40, "the source icon anchor centers the frame at y 56")
  Assert.isTrue(
    #drawsOf(drawn.graphics, "menu:target:target:3") > 0,
    "an empty target slot still draws its native blank button art"
  )
  local printed = {}
  for _, entry in ipairs(drawn.text.draws) do
    printed[entry.content] = entry
  end
  local name = assert(printed.FOE, "the target nickname prints")
  local marker = assert(printed.F, "the gender marker prints")
  -- msg 963 is one centered text object: the marker follows the
  -- nickname directly, in its {COLOR 4} slots 9 and 10 of bank 6.
  Assert.equal(name.x, 60 - math.floor(32 / 2), "nickname and marker center together on the anchor")
  Assert.equal(marker.x, name.x + 24, "the marker follows the nickname without a space")
  Assert.equal(marker.y, name.y, "the marker shares the nickname's line")
  Assert.equal(name.colors.foreground.r, (6 * 16 + 1 + 1) / 256, "the foe nickname prints in slot 1")
  Assert.equal(marker.colors.foreground.r, (6 * 16 + 9 + 1) / 256, "the female marker prints in slot 9")
  Assert.equal(marker.colors.shadow.r, (6 * 16 + 10 + 1) / 256, "the female marker shadow prints in slot 10")
  Assert.notNil(printed.BACK, "the target menu prints its own cancel label")
  Assert.isNil(printed.CANCEL, "the fight menu cancel label stays off the target menu")
end

-- BattleInput centers the 32-pixel mon icon on the fight text origin:
-- sixteen pixels left of the label edge and eight pixels above the y=83
-- anchor, so the top-left sits thirty-two left and twenty-four above.
function T.command_icon_centers_on_the_fight_text_origin()
  local view = nativeView({
    commandIcon = { key = "EEVEE/f0", hp = 30, maxHp = 30, animation = 1, frameIndex = 1 },
  })
  local drawn = drawNativePane("interaction", view, "command", {})
  local icon = assert(drawsOf(drawn.graphics, "battle:icon:EEVEE/f0:frame:1")[1], "the command mon icon draws")
  local fight = nil
  for _, entry in ipairs(drawn.text.draws) do
    if entry.content == "FIGHT" then
      fight = entry
      break
    end
  end
  Assert.notNil(fight, "the fight label draws beside the icon")
  Assert.equal(icon.x, fight.x - 32, "the icon centers sixteen pixels left of the fight label edge")
  Assert.equal(icon.y, 59, "the icon centers eight pixels above the fight anchor")
end

-- While the slide-in runs, the OBJ controls obey the same native windows
-- as the BG planes: the top controls wipe horizontally with W0 while the
-- strip below the W1 edge stays revealed. Clipping the overlay to the
-- full reveal height instead pops the top buttons in early, which reads
-- as flicker.
function T.slide_reveal_clips_top_controls_to_the_native_w0_region()
  -- Source slide frame zero for a near-side slot: nothing revealed
  -- horizontally yet, with the W1 edge at y 184.
  local view = nativeView({
    commandIcon = { key = "EEVEE/f0", hp = 30, maxHp = 30, animation = 1, frameIndex = 1 },
    menuRevealEdge = 184,
    menuWindows = {
      edge = 184,
      outsideTop = { x = 1, y = 0, width = 0, height = 144 },
      outsideBottom = { x = 0, y = 184, width = 256, height = 8 },
      scroll = {
        [0] = { x = 1, topY = 0, bottomY = 40 },
        [1] = { x = 1, topY = 0, bottomY = 40 },
      },
    },
  })
  local graphics = FakeGraphics.new({})
  local iconScissors = {}
  local baseDraw = graphics.draw
  function graphics.draw(image, quad, x, y, rotation, sx, sy)
    if type(image) == "table" and image.handle == "battle:icon:EEVEE/f0:frame:1" then
      iconScissors[#iconScissors + 1] = { graphics.getScissor() }
    end
    return baseDraw(image, quad, x, y, rotation, sx, sy)
  end
  local drawn = drawNativePane("interaction", view, "command", {}, nil, graphics)
  local icons = drawsOf(drawn.graphics, "battle:icon:EEVEE/f0:frame:1")
  Assert.equal(#iconScissors, #icons, "every sliding icon draw carries its window scissor")
  Assert.isTrue(#icons >= 1, "the sliding icon still draws under its window")
  for _, scissor in ipairs(iconScissors) do
    Assert.deepEqual(
      { scissor[1], scissor[2], scissor[3], scissor[4] },
      { 0, 184, 256, 8 },
      "sliding controls stay inside the revealed bottom strip until W0 opens"
    )
  end
end

-- Bar tiles patch the mapped source tile origin of their own strip:
-- 8-pixel quads across the 48-pixel bar row. Cell objects sample
-- cell-bank tiles at their own compiled offsets, so the draw position
-- tells bar tiles apart where the sampled index cannot.
local BAR_ORIGINS = {
  ["hud:enemy-left"] = { y = 20, ranges = { { 56, 104 } } },
  ["hud:enemy-right"] = { y = 49, ranges = { { 50, 98 } } },
  ["hud:player-left"] = { y = 103, ranges = { { 192, 240 } } },
  ["hud:player-right"] = { y = 132, ranges = { { 198, 246 } } },
  ["hud:enemy"] = { y = 40, ranges = { { 50, 98 } } },
  ["hud:player"] = { y = 116, ranges = { { 200, 248 } } },
}

---@param handle string staged strip identity under inspection
---@param entry table recorded draw under inspection
---@return boolean true while the draw patches its strip bar row
local function isBarTile(handle, entry)
  local quad = entry.quad --[[@as table?]]
  if type(quad) ~= "table" or quad.w ~= 8 or quad.h ~= 8 then
    return false
  end
  local origin = BAR_ORIGINS[handle]
  if origin == nil then
    return false
  end
  if entry.y ~= origin.y then
    return false
  end
  for _, range in ipairs(origin.ranges) do
    if entry.x >= range[1] and entry.x < range[2] then
      return true
    end
  end
  return false
end

---@param text table recording text boundary under inspection
---@param content string drawn wording under inspection
---@param x number drawn horizontal origin under inspection
---@param y number drawn vertical origin under inspection
---@return boolean true when the exact wording draws at the anchor
-- The RGB triple a source menu printer resolves through the fixture's
-- staged lower OBJ palette: bank and MAKE_TEXT_COLOR slots, slot 0
-- transparent.
local function menuColors(bank, foreground, shadow, background)
  local colors = battleManifest().messages.roles.menu.palette.colors
  local function at(slot)
    if slot == 0 then
      return { r = 0, g = 0, b = 0, a = 0 }
    end
    local color = colors[bank * 16 + slot + 1]
    return { r = color.r, g = color.g, b = color.b }
  end
  return { foreground = at(foreground), shadow = at(shadow), background = at(background) }
end

local function textAt(text, content, x, y)
  for _, entry in ipairs(text.draws) do
    if entry.content == content and entry.x == x and entry.y == y then
      return true
    end
  end
  return false
end

-- Health-box wording prints the battle_hp_bar.c way: the nickname through
-- the 8x2-tile font-0 window, one clipped print per source character tile
-- in HUD colors 14/2/15, the level as printer digit tiles shifted half a
-- tile down, and the player's HP as right/left-aligned printer digits.
function T.native_health_box_prints_through_its_source_character_tiles()
  local manifest = battleManifest()
  local view = nativeView({ arrowFrame = 0 })
  view.battlers[1].name = "LONGNICKNAMEBEYONDNATIVEWIDTH"
  local drawn = drawNativePane("detail", view, nil, {})
  local section = manifest.hud.player
  local cell = section.cells[section.animation.frames[1].cell + 1]
  local function tileOrigin(tile)
    for _, object in ipairs(cell.objs) do
      local columns = object.width / 8
      local offset = tile - object.tile
      if offset >= 0 and offset < columns * object.height / 8 then
        return 192 + object.x + offset % columns * 8, 116 + object.y + math.floor(offset / columns) * 8
      end
    end
    error("tile " .. tile .. " belongs to a player object")
  end
  local names = {}
  for _, entry in ipairs(drawn.text.draws) do
    if entry.content == view.battlers[1].name then
      names[#names + 1] = entry
    end
    Assert.isFalse(entry.content == "Lv9" or entry.content == "30/30", "levels and HP never print as text")
  end
  -- Each window row's eight source tiles are contiguous in the retail
  -- cell, so the row clips and prints once over its whole 64x8 run.
  Assert.equal(#names, 2, "the nickname window prints once per contiguous window row")
  Assert.deepEqual({ names[2].x, names[2].y }, { 0, -8 }, "the second row prints the name's lower glyph half")
  local palette = manifest.messages.roles.hud.palette.colors
  for _, entry in ipairs(names) do
    Assert.equal(entry.role, "hud", "the nickname uses the font-0 printer role")
    Assert.deepEqual(
      { entry.colors.foreground.r, entry.colors.shadow.r, entry.colors.background.r },
      { palette[15].r, palette[3].r, palette[16].r },
      "the nickname prints in HUD colors 14, 2, and 15"
    )
  end
  local firstX, firstY = tileOrigin(19)
  Assert.deepEqual({ names[1].x, names[1].y }, { 0, 0 }, "the first character starts at its local window origin")
  local openedAtSourceTile = false
  for _, transform in ipairs(drawn.graphics.transforms) do
    if transform[1] == "translate" and transform[2] == firstX and transform[3] == firstY then
      openedAtSourceTile = true
      break
    end
  end
  Assert.isTrue(openedAtSourceTile, "the text transform opens on its first source tile")
  local rowClipped = false
  for _, scissor in ipairs(drawn.graphics.scissorIntersections) do
    local rect = scissor.requested
    if rect[1] == firstX and rect[2] == firstY and rect[3] == 64 and rect[4] == 8 then
      rowClipped = true
      break
    end
  end
  Assert.isTrue(rowClipped, "the first window row clips to its full eight-tile run")
  local function digitAt(digit, x, y)
    for _, entry in ipairs(drawsOf(drawn.graphics, "hud:player")) do
      if entry.quad ~= nil and entry.quad.x == (section.digitBase + digit) * 8 and entry.x == x and entry.y == y then
        return true
      end
    end
    return false
  end
  local levelX, levelY = tileOrigin(85)
  Assert.isTrue(digitAt(9, levelX, levelY + 4), "the level digit's top half lands in the upper tile's lower rows")
  local levelBottomX, levelBottomY = tileOrigin(93)
  Assert.isTrue(digitAt(9, levelBottomX, levelBottomY - 4), "its bottom half lands in the lower tile's upper rows")
  local currentX, currentY = tileOrigin(105)
  Assert.isTrue(digitAt(3, currentX, currentY), "the current HP prints right-aligned in its three tiles")
  local maximumX, maximumY = tileOrigin(108)
  Assert.isTrue(digitAt(3, maximumX, maximumY), "the maximum HP prints left-aligned in its three tiles")
end

-- The HUD composites draw at their anchors with the compiled local
-- offsets: two 64x64 objects each, banded into 8-pixel quads over the
-- staged strip row. The enemy anchor stays unclamped offscreen.
function T.native_hud_composites_draw_at_anchors_with_compiled_offsets()
  local drawn = drawNativePane("detail", nativeView({ arrowFrame = 0 }), nil, {})
  -- Cell bands share their strip with the bar tiles, so the composite
  -- geometry reads the banded object draws while the tiles patch after.
  local function bands(graphics, handle)
    local found = {}
    for _, entry in ipairs(drawsOf(graphics, handle)) do
      if #found < 16 then
        found[#found + 1] = entry
      end
    end
    return found
  end
  local player = bands(drawn.graphics, "hud:player")
  Assert.equal(#player, 16, "the player composite draws eight rows for each source object")
  Assert.equal(player[1].x, 128, "the player composite starts at anchor.x-64")
  Assert.equal(player[1].y, 84, "the player composite starts at anchor.y-32")
  Assert.equal(player[1].quad.x, 0, "the player composite opens its first tile")
  Assert.equal(player[1].quad.w, 64, "the player object preserves its 64-pixel source row")
  Assert.equal(player[1].quad.imgW, 1648, "the player quads reference the staged strip width")
  Assert.equal(player[8].y, 140, "the player first object bands cover 64 pixels")
  Assert.equal(player[9].x, 192, "the player second object starts at anchor.x")
  Assert.equal(player[9].y, 84, "the player second object shares the row")
  Assert.equal(player[9].quad.x, 512, "the player second object opens tile 64")
  local enemy = bands(drawn.graphics, "hud:enemy")
  Assert.equal(#enemy, 16, "the enemy composite draws eight rows for each source object")
  Assert.equal(enemy[1].x, -6, "the enemy composite starts offscreen unclamped")
  Assert.equal(enemy[1].y, 8, "the enemy composite starts at anchor.y-28")
  Assert.equal(enemy[1].quad.x, 0, "the enemy composite opens its first tile")
  Assert.equal(enemy[9].x, 58, "the enemy second object starts at anchor.x")
  Assert.equal(enemy[9].y, 8, "the enemy second object shares the row")
  Assert.equal(enemy[9].quad.x, 512, "the enemy second object opens tile 64")
end

-- Dynamic HUD content sits in the composite geometry: names, levels, and
-- conditions on both sides, numeric health on the player side only, and
-- tile bars per side. Foe numbers and experience totals never print.
function T.native_hud_dynamic_content_uses_composite_geometry()
  local drawn = drawNativePane("detail", nativeView({ arrowFrame = 0 }), nil, {})
  for _, entry in ipairs(drawn.text.draws) do
    Assert.isFalse(entry.content == "120", "the player never prints its experience total")
    Assert.isFalse(entry.content == "burn", "the player renders native status icon tiles")
    Assert.isFalse(entry.content == "12/12" or entry.content == "12", "the foe prints no numeric health")
  end
  Assert.equal(#drawn.graphics.rectangles, 0, "health bars never use painted rectangles")
  local tiles = {}
  for _, entry in ipairs(drawn.graphics.draws) do
    if
      type(entry.image) == "table"
      and type(entry.image.handle) == "string"
      and (entry.image.handle == "hud:player" or entry.image.handle == "hud:enemy")
      and type(entry.quad) == "table"
      and entry.quad.w == 8
      and entry.quad.h == 8
      and isBarTile(entry.image.handle --[[@as string]], entry)
    then
      tiles[#tiles + 1] = entry.image.handle .. ":" .. tostring(math.floor(entry.quad.x / 8) - COMPONENT_BASE)
    end
  end
  table.sort(tiles)
  -- Full health on both sides fills every tile from the green base.
  Assert.deepEqual(tiles, {
    "hud:enemy:10",
    "hud:enemy:10",
    "hud:enemy:10",
    "hud:enemy:10",
    "hud:enemy:10",
    "hud:enemy:10",
    "hud:player:10",
    "hud:player:10",
    "hud:player:10",
    "hud:player:10",
    "hud:player:10",
    "hud:player:10",
  }, "both full sides fill their tile bars from the green base")
end

function T.native_health_box_icons_follow_side_and_encounter_visibility()
  local function sourceTiles(handle, battleKind, playerGender)
    local view = nativeView({ battleKind = battleKind })
    view.battlers[1].condition = "poison"
    view.battlers[1].gender = playerGender or "female"
    view.battlers[1].caught = true
    view.battlers[2].condition = "burn"
    view.battlers[2].gender = "male"
    view.battlers[2].caught = true
    local drawn = drawNativePane("detail", view, nil, {})
    local tiles = {}
    for _, entry in ipairs(drawsOf(drawn.graphics, handle)) do
      if type(entry.quad) == "table" and entry.quad.w == 8 and entry.quad.h == 8 then
        local tile = math.floor(entry.quad.x / 8)
        if tile >= 128 then
          tiles[tile] = true
        end
      end
    end
    return tiles, drawn
  end

  local playerTiles, wildDraw = sourceTiles("hud:player", "wild")
  for _, tile in ipairs({ 178, 179, 180, 188, 189, 200, 201 }) do
    Assert.isTrue(playerTiles[tile], "player native status/gender patch includes component tile " .. tostring(tile))
  end
  Assert.isFalse(playerTiles[187], "the caught marker is absent from the player health box")

  local genderlessTiles = sourceTiles("hud:player", "wild", "genderless")
  for _, tile in ipairs({ 192, 193, 204, 205 }) do
    Assert.isTrue(genderlessTiles[tile], "genderless player uses its native marker component tile " .. tostring(tile))
  end
  Assert.isFalse(genderlessTiles[200], "genderless player does not use the female marker")
  Assert.isFalse(genderlessTiles[202], "genderless player does not use the male marker")

  local wildFoeTiles = sourceTiles("hud:enemy", "wild")
  for _, tile in ipairs({ 181, 182, 183, 190, 191, 202, 203, 187 }) do
    Assert.isTrue(
      wildFoeTiles[tile],
      "wild foe native status/gender/caught patch includes component tile " .. tostring(tile)
    )
  end
  Assert.isFalse(
    textAt(wildDraw.text, "30/30", 144, 116),
    "player HP remains native clipped text inside its source span"
  )

  local trainerFoeTiles = sourceTiles("hud:enemy", "trainer")
  Assert.isFalse(trainerFoeTiles[187], "trainer battles suppress the native caught marker")

  local contestFoeTiles = sourceTiles("hud:enemy", "bug-contest")
  Assert.isTrue(contestFoeTiles[187], "contest battles display the native caught marker")
  for _, tile in ipairs({ 181, 182, 183, 190, 191, 202, 203 }) do
    Assert.isTrue(trainerFoeTiles[tile], "trainer enemy keeps visible status/gender tile " .. tostring(tile))
  end
end

-- Missing strips draw nothing and never substitute: the wording prints
-- into the strip's own character tiles, so it stays missing with them.
function T.native_missing_art_draws_nothing()
  local drawn = drawNativePane("detail", nativeView({ arrowFrame = 3 }), nil, { "hud:player", "hud:enemy", "arrow" })
  Assert.equal(#drawsOf(drawn.graphics, "hud:player"), 0, "the held player strip draws nothing")
  Assert.equal(#drawsOf(drawn.graphics, "hud:enemy"), 0, "the held enemy strip draws nothing")
  Assert.equal(#drawsOf(drawn.graphics, "arrow"), 0, "the held arrow draws nothing")
  for _, entry in ipairs(drawn.text.draws) do
    Assert.isFalse(entry.content == "LEAD" or entry.content == "FOE", "held strips print no health-box wording")
  end
end

function T.native_cursor_uses_corner_flips_and_animated_translation()
  local cursor = {
    cells = {},
    animations = {},
  }
  local flips = { { false, false }, { true, false }, { false, true }, { true, true } }
  for corner = 1, 4 do
    cursor.cells[corner] = {
      objs = {
        {
          x = -8,
          y = -8,
          tile = corner - 1,
          width = 16,
          height = 16,
          flipH = flips[corner][1],
          flipV = flips[corner][2],
        },
      },
    }
    cursor.animations[corner] = {
      playMode = "forward_loop",
      frames = {
        { cell = corner - 1, duration = 6, x = 0, y = 0 },
        { cell = corner - 1, duration = 6, x = (corner % 2 == 1 and -1 or 1), y = (corner <= 2 and -1 or 1) },
      },
    }
  end
  local initial = drawsOf(
    drawNativePane("interaction", nativeView({ cursor = cursor, cursorVisible = true, cursorTick = 0 }), "command", {}).graphics,
    "cursor"
  )
  local animated =
    drawNativePane("interaction", nativeView({ cursor = cursor, cursorVisible = true, cursorTick = 6 }), "command", {})
  local corners = drawsOf(animated.graphics, "cursor")
  Assert.equal(#corners, 8, "each cursor corner draws two 8-pixel rows")
  for corner, offset in ipairs({ -1, 1, -1, 1 }) do
    local drawIndex = (corner - 1) * 2 + 1
    local draw = corners[drawIndex]
    Assert.equal(draw.sx, offset < 0 and 1 or -1, "corner " .. corner .. " applies its horizontal mirror")
    Assert.equal(draw.sy, corner <= 2 and 1 or -1, "corner " .. corner .. " applies its vertical mirror")
    Assert.equal(draw.quad.x, (corner - 1) * 8, "animation selects corner cell " .. corner)
    Assert.equal(
      draw.x - initial[drawIndex].x,
      offset,
      "corner " .. corner .. " receives its horizontal animation offset"
    )
    Assert.equal(
      draw.y - initial[drawIndex].y,
      corner <= 2 and -1 or 1,
      "corner " .. corner .. " receives its vertical animation offset"
    )
  end
end

-- The learn-move give-up question answers through the same held Yes/No
-- offer as Shift and use-next: the keypad cursor must frame the focused
-- answer cell in confirm mode too, tracking d-pad toggles between them.
function T.confirm_prompt_keypad_cursor_frames_the_focused_answer()
  local cursor = {
    cells = {},
    animations = {},
  }
  local flips = { { false, false }, { true, false }, { false, true }, { true, true } }
  for corner = 1, 4 do
    cursor.cells[corner] = {
      objs = {
        {
          x = -8,
          y = -8,
          tile = corner - 1,
          width = 16,
          height = 16,
          flipH = flips[corner][1],
          flipV = flips[corner][2],
        },
      },
    }
    cursor.animations[corner] = {
      playMode = "forward_loop",
      frames = {
        { cell = corner - 1, duration = 6, x = 0, y = 0 },
        { cell = corner - 1, duration = 6, x = (corner % 2 == 1 and -1 or 1), y = (corner <= 2 and -1 or 1) },
      },
    }
  end
  local focused = {}
  for _, selection in ipairs({ "yes", "no" }) do
    local draws = drawsOf(
      drawNativePane(
        "interaction",
        nativeView({
          mode = "confirm",
          selection = selection,
          twoOption = { top = "Yes", bottom = "No" },
          cursor = cursor,
          cursorVisible = true,
          cursorTick = 0,
        }),
        "two-option",
        {}
      ).graphics,
      "cursor"
    )
    Assert.isTrue(#draws > 0, "the confirm prompt frames the focused " .. selection .. " answer")
    focused[selection] = draws[1]
  end
  Assert.isTrue(
    focused.yes.y > focused.no.y or focused.yes.y < focused.no.y,
    "toggling the answer moves the cursor frame to the other cell"
  )
end

function T.active_player_and_health_box_bob_in_opposite_phases()
  local rig = openRig({})
  driveToMode(rig, "command")
  local function activeRecord()
    local view = rig.screen:_snapshot()
    for _, battler in ipairs(view.battlers) do
      if battler.side == 1 then
        return battler
      end
    end
    error("the player command battler is displayed")
  end
  rig.screen._activeEffectTick = 0
  rig.screen._activeEffectRunning = true
  local initial = activeRecord()
  local basePictureOffset = initial.pictureYOffset or 0
  local expectedHp = { 0, 0, 1, 1, 1, 1, 0, 0, 0, 0, 0, -1, -1, -1, -1, 0, 0, 0 }
  for tick = 1, 18 do
    rig.pump(1)
    local record = activeRecord()
    Assert.equal(record.hudOffsetY, expectedHp[tick], "the active HP box follows the source bob at tick " .. tick)
    Assert.equal(
      (record.pictureYOffset or 0) - basePictureOffset,
      -expectedHp[tick],
      "the active mon bobs opposite the HP box at tick " .. tick
    )
    for _, battler in ipairs(rig.screen:_snapshot().battlers) do
      if battler.side ~= 1 then
        Assert.equal(battler.hudOffsetY or 0, 0, "inactive battlers keep a still HP box")
      end
    end
  end
  rig.screen._activeEffectTick = 3
  -- BattleHpBar_StartActiveEffect starts no bob task in safari or
  -- pal-park battles, and the player picture bob already skips both:
  -- the safari bar stands still while pal-park keeps its current box bob.
  rig.screen._kind = "safari"
  local safariRecord = activeRecord()
  Assert.equal(safariRecord.hudOffsetY or 0, 0, "safari carries no active-effect HUD bob")
  Assert.equal(safariRecord.pictureYOffset or 0, basePictureOffset, "safari skips the player picture bob")
  rig.screen._kind = "pal-park"
  local parkRecord = activeRecord()
  Assert.equal(parkRecord.hudOffsetY, 1, "pal-park keeps the health-box bob")
  Assert.equal(parkRecord.pictureYOffset or 0, basePictureOffset, "pal-park skips the player picture bob")
  rig.screen._kind = "wild"
  rig.screen._activeEffectTick = 5
  rig.screen._activeEffectRunning = true
  rig.screen:input({ { type = "confirm" } })
  driveToMode(rig, "moves")
  local movesTick = rig.screen._activeEffectTick
  Assert.isTrue(movesTick > 5, "the active bob continues when Fight opens the move menu")
  rig.screen:input({ { type = "navigate", direction = "down" } })
  rig.pump(1)
  rig.screen:input({ { type = "navigate", direction = "down" } })
  rig.pump(1)
  rig.screen:input({ { type = "confirm" } })
  driveToMode(rig, "command")
  Assert.isTrue(rig.screen._activeEffectTick > movesTick, "cancel returns to command without resetting the active bob")
  rig.screen:dispose()
  rig.battle:dispose()
end

function T.wild_intro_keeps_its_foe_slide_through_scene_enrichment()
  local rig = openRig({})
  local snapshot = nil
  for _ = 1, 60 do
    rig.pump(1)
    snapshot = rig.screen:_snapshot()
    if type(snapshot.openingPresentation) == "table" then
      break
    end
  end
  local foe = nil
  for _, battler in ipairs(assert(snapshot).battlers) do
    if battler.side == 2 then
      foe = battler
      break
    end
  end
  Assert.notNil(foe, "the composed wild opening publishes its foe")
  Assert.isTrue(foe.visible, "the foe is visible before it reaches the battlefield")
  Assert.isTrue(foe.pictureXOffset < 0, "scene enrichment preserves the offscreen intro slide")
  Assert.isTrue(foe.paletteFade.intensity > 0, "scene enrichment preserves the darkened intro palette")
  rig.screen:dispose()
  rig.battle:dispose()
end

-- Party gauges draw source cells by roster visibility: the committed
-- battle roster behind the player row, the revealed foe count behind
-- the enemy row. Unrevealed foes keep the absent cell.
function T.native_gauges_use_source_cells_by_roster_visibility()
  local drawn = drawNativePane("interaction", nativeView({ battleKind = "trainer" }), "command", {})
  local player = drawsOf(drawn.graphics, "gauges:player")
  Assert.equal(#player, 24, "the source 32px player objects use four tile rows per cell")
  Assert.equal(player[1].x, -4, "the source player object offset is preserved")
  Assert.equal(player[1].y, -3, "the source player object offset is preserved vertically")
  Assert.equal(player[1].quad.x, 128, "the healthy lead selects source cell two")
  Assert.equal(player[1].quad.w, 32, "the player row uses the native 32px source family")
  Assert.equal(player[1].quad.imgW, 512, "the player cell references its own staged source strip")
  Assert.equal(player[5].quad.x, 384, "the fainted reserve selects source cell four")
  Assert.equal(player[9].quad.x, 0, "the empty slots keep source cell one")
  Assert.equal(player[9].x, 34, "the third slot keeps its source pitch and cell offset")
  local enemy = drawsOf(drawn.graphics, "gauges:enemy")
  Assert.equal(#enemy, 12, "the enemy row bands six cells")
  Assert.equal(enemy[1].x, 238, "the source opponent object offset is preserved")
  Assert.equal(enemy[1].y, 1, "the opponent row keeps its source anchor")
  Assert.equal(enemy[1].quad.x, 32, "the revealed foe selects its source cell")
  Assert.equal(enemy[1].quad.w, 16, "the opponent row uses the native 16px source family")
  Assert.equal(enemy[1].quad.imgW, 128, "the opponent cell references its own staged source strip")
  Assert.equal(enemy[3].quad.x, 32, "the second foe selects its source cell")
  Assert.equal(enemy[5].quad.x, 0, "unrevealed foes keep the absent cell")
end

-- Party balls track the committed six-ball statuses per side (retail
-- ballStatus in battle_controller.c): healthy, statused, and fainted
-- balls each select their own source animation cell, and the trainer
-- enemy row reflects the foe party instead of the revealed count.
function T.native_gauges_show_committed_party_statuses_per_side()
  local drawn = drawNativePane(
    "interaction",
    nativeView({
      battleKind = "trainer",
      partyRoster = {},
      foeCount = 0,
      ownBalls = { 1, 3, 2, 0, 0, 0 },
      foeBalls = { 1, 1, 2, 3, 0, 0 },
    }),
    "command",
    {}
  )
  local player = drawsOf(drawn.graphics, "gauges:player")
  Assert.equal(#player, 24, "the player row still bands six 32px cells")
  Assert.equal(player[1].quad.x, 128, "the healthy lead selects the healthy cell")
  Assert.equal(player[5].quad.x, 256, "the statused reserve selects the statused cell")
  Assert.equal(player[9].quad.x, 384, "the fainted reserve selects the fainted cell")
  Assert.equal(player[13].quad.x, 0, "empty player slots keep the absent cell")
  local enemy = drawsOf(drawn.graphics, "gauges:enemy")
  Assert.equal(#enemy, 12, "the enemy row still bands six cells")
  Assert.equal(enemy[1].quad.x, 32, "the healthy foe lead selects the healthy cell")
  Assert.equal(enemy[3].quad.x, 32, "the second healthy foe selects the healthy cell")
  Assert.equal(enemy[5].quad.x, 96, "the fainted foe selects the fainted cell")
  Assert.equal(enemy[7].quad.x, 64, "the statused foe selects the statused cell")
  Assert.equal(enemy[9].quad.x, 0, "empty foe slots keep the absent cell")
end

function T.trainer_gauges_show_lead_when_committed_statuses_are_missing()
  local drawn = drawNativePane(
    "interaction",
    nativeView({
      battleKind = "trainer",
      ownBalls = { 0, 0, 0, 0, 0, 0 },
      foeBalls = { 0, 0, 0, 0, 0, 0 },
    }),
    "command",
    {}
  )
  local enemy = drawsOf(drawn.graphics, "gauges:enemy")
  Assert.equal(#enemy, 12, "the enemy row still bands six cells")
  Assert.equal(enemy[1].quad.x, 32, "a missing foe delivery still shows its lead instead of an empty row")
end

function T.opening_presentation_gates_party_gauge_rows()
  local drawn = drawNativePane(
    "interaction",
    nativeView({
      battleKind = "trainer",
      openingPresentation = {
        playerTrainerVisible = false,
        foeTrainerVisible = false,
        playerGaugeVisible = false,
        enemyGaugeVisible = false,
      },
    }),
    "command",
    {}
  )
  Assert.equal(#drawsOf(drawn.graphics, "gauges:player"), 0, "the player row waits for its source entry task")
  Assert.equal(#drawsOf(drawn.graphics, "gauges:enemy"), 0, "the enemy row waits for its source entry task")
end

function T.opening_presentation_draws_only_visible_trainer_pictures()
  local hidden = drawNativePane(
    "detail",
    nativeView({
      battleKind = "trainer",
      playerTrainer = { classKey = "PKMN_TRAINER_ETHAN" },
      foeTrainers = { { classKey = "YOUNGSTER" } },
      openingPresentation = {
        playerTrainerVisible = false,
        foeTrainerVisible = false,
        playerGaugeVisible = false,
        enemyGaugeVisible = false,
      },
    }),
    nil,
    {}
  )
  Assert.equal(
    #drawsOf(hidden.graphics, "trainer:back:PKMN_TRAINER_ETHAN"),
    0,
    "hidden player trainer art is not requested"
  )
  Assert.equal(#drawsOf(hidden.graphics, "trainer:front:YOUNGSTER"), 0, "hidden foe trainer art is not requested")

  local shown = drawNativePane(
    "detail",
    nativeView({
      battleKind = "trainer",
      playerTrainer = { classKey = "PKMN_TRAINER_ETHAN" },
      foeTrainers = { { classKey = "YOUNGSTER" } },
      openingPresentation = {
        playerTrainerVisible = true,
        foeTrainerVisible = true,
        playerGaugeVisible = false,
        enemyGaugeVisible = false,
      },
    }),
    nil,
    {}
  )
  Assert.equal(#drawsOf(shown.graphics, "trainer:back:PKMN_TRAINER_ETHAN"), 1, "visible player backpic is drawn")
  Assert.equal(#drawsOf(shown.graphics, "trainer:front:YOUNGSTER"), 1, "visible foe front pic is drawn")
end

function T.native_menu_draws_generated_layers_in_priority_order()
  local observer = {}
  local drawn = drawNativePane(
    "interaction",
    nativeView({
      menuLayers = {
        -- Authentic ROM-published command descriptors (planes 0,1,2
        -- with priorities 2,3,3): BG0 must sit above BG1.
        command = {
          { image = "screen-1", plane = 0, priority = 2 },
          { image = "screen-2", plane = 1, priority = 3 },
          { image = "screen-3", plane = 2, priority = 3 },
        },
      },
    }),
    "command",
    {},
    nil,
    nil,
    observer
  )
  local graphics = drawn.graphics
  local frame = assert(observer.compositionFrame, "interaction draws through one typed sub frame")
  Assert.equal(frame.engine, "sub", "the interaction pane composes on the sub engine")
  -- Source planes ride fixed sub-engine roles; the compositor owns
  -- priority order, so content presence (not painter order) is the
  -- contract here.
  Assert.notNil(frame.planes.menu, "plane 0 feeds the menu role")
  Assert.notNil(frame.planes.window, "plane 1 feeds the window role")
  Assert.notNil(frame.planes.transition, "plane 2 feeds the transition role")
  -- The sub-engine priority map derives from the layout's compiled
  -- screen descriptors, never a fixed map: command BG0 (priority 2)
  -- wins over BG1 (priority 3).
  Assert.deepEqual(
    frame.animation.priority,
    { menu = 2, window = 3, transition = 3, battlefield = 3 },
    "the sub engine keeps its source plane priorities"
  )
  -- The ordinary command menu blends BG1 over the planes below it
  -- with the source EVA/EVB pair.
  Assert.deepEqual(
    frame.animation.blend,
    { mode = "alpha", eva = 8, evb = 12, evy = 0 },
    "the settled menu blends BG1 over the backdrop"
  )
  Assert.deepEqual(frame.animation.firstTarget, { window = true }, "the menu blend targets BG1 first")
  local menuOrder = {}
  for _, entry in ipairs(graphics.draws) do
    local key = type(entry.image) == "table" and entry.image.handle or nil
    if type(key) == "string" and key:match("^menu:command:screen:") then
      menuOrder[#menuOrder + 1] = key
    end
  end
  -- Role grouping owns painter order while the compositor owns
  -- priority, so the presence of every layer is the contract here.
  table.sort(menuOrder)
  Assert.deepEqual(
    menuOrder,
    { "menu:command:screen:1", "menu:command:screen:2", "menu:command:screen:3" },
    "every generated layer still paints its tilemap"
  )
end

function T.native_menu_priorities_follow_each_layouts_descriptors()
  -- Every menu layout keeps its own ROM-published priorities: a fixed
  -- sub-engine map cannot stand in for the source records. Lower
  -- numeric values win, so target BG1 (priority 1) sits above BG0.
  local cases = {
    {
      layout = "moves",
      layers = {
        { image = "screen-1", plane = 0, priority = 2 },
        { image = "screen-2", plane = 2, priority = 3 },
      },
      expected = { menu = 2, window = 0, transition = 3, battlefield = 3 },
    },
    {
      layout = "target",
      layers = {
        { image = "screen-1", plane = 0, priority = 2 },
        { image = "screen-2", plane = 1, priority = 1 },
        { image = "screen-3", plane = 2, priority = 3 },
      },
      expected = { menu = 2, window = 1, transition = 3, battlefield = 3 },
    },
  }
  for _, case in ipairs(cases) do
    local observer = {}
    drawNativePane(
      "interaction",
      nativeView({ mode = case.layout, menuLayers = { [case.layout] = case.layers } }),
      case.layout,
      {},
      nil,
      nil,
      observer
    )
    local frame = assert(observer.compositionFrame, case.layout .. " draws through one typed sub frame")
    Assert.deepEqual(frame.animation.priority, case.expected, case.layout .. " keeps its source plane priorities")
  end
end

function T.main_battler_plane_clear_keeps_the_battlefield_plane()
  -- Native ClearBattlerBg zeroes only the effect layer's (BG2) character
  -- data: the battlefield layer (BG3) keeps its own VRAM and narration
  -- keeps its own plane.
  local function detailFrame(sceneAnimation, message)
    local observer = {}
    drawNativePane(
      "detail",
      nativeView({ sceneAnimation = sceneAnimation, message = message or "A wild FOE appeared!" }),
      nil,
      {},
      nil,
      nil,
      observer
    )
    local frame = assert(observer.compositionFrame, "detail draws through one typed main frame")
    Assert.equal(frame.engine, "main", "detail composes on the main engine")
    return frame
  end
  local cleared = detailFrame({ main = { planes = { bg2 = { cleared = true } }, compositor = {} } })
  Assert.notNil(cleared.planes.battlefield, "the battlefield survives the effect layer clear")
  Assert.isNil(cleared.planes.transition, "the cleared effect layer paints nothing")
  Assert.notNil(cleared.planes.window, "narration still rides its own plane past the clear")
  -- Absent narration omits the window plane instead of submitting an
  -- empty painter: a cleared battler plane with no message draws no
  -- window, and a warm nonempty-to-nil transition must clear old pixels.
  local emptyCleared = detailFrame({ main = { planes = { bg2 = { cleared = true } }, compositor = {} } }, "")
  Assert.isNil(emptyCleared.planes.window, "absent narration omits the window plane")
end

function T.scripted_background_scroll_and_grayscale_reach_the_main_frame()
  -- SetBgScroll components and the MAIN_BG fade-buffer grayscale land
  -- on the main-engine compositor and reach the typed frame: the
  -- scroll offsets the battlefield plane draw, the grayscale flag
  -- rides the resolve.
  local graphics = FakeGraphics.new({})
  local observer = {}
  drawNativePane(
    "detail",
    nativeView({
      sceneAnimation = {
        main = { planes = {}, compositor = { bgScrollDx = 5, bgScrollX = 8, paletteGrayscale = true } },
      },
    }),
    nil,
    {},
    nil,
    graphics,
    observer
  )
  local frame = assert(observer.compositionFrame, "detail draws through one typed main frame")
  Assert.isTrue(frame.animation.grayscaleBattlefield == true, "the scripted grayscale flags the battlefield plane")
  local sceneDraws = {}
  for _, entry in ipairs(graphics.draws) do
    if type(entry.image) == "table" and entry.image.handle == "scene:test" then
      sceneDraws[#sceneDraws + 1] = entry
    end
  end
  Assert.isTrue(#sceneDraws >= 1, "the battlefield plane draws its scene layer")
  for _, entry in ipairs(sceneDraws) do
    Assert.equal(entry.x, -8, "the accumulated position register scrolls the scene draw")
    Assert.equal(entry.y, 0, "no vertical scroll stays at the origin")
  end
end

-- BattleAnimSystem_InitBlend's default main-screen blend is base register
-- state: alpha 8/8, no first targets, every plane plus OBJ as a second
-- target. A later scripted compositor write overrides it per role without a
-- second side channel, and unwritten roles keep the system mask.
function T.scripted_compositor_writes_override_the_system_blend_per_role()
  local observer = {}
  drawNativePane(
    "detail",
    nativeView({
      sceneAnimation = {
        main = {
          planes = {},
          compositor = {
            blend = { mode = "alpha", eva = 15, evb = 0, evy = 0 },
            firstTarget = { world3d = true },
            secondTarget = { battlefield = true },
          },
          systemBlend = {
            blend = { mode = "alpha", eva = 8, evb = 8, evy = 0 },
            firstTarget = {},
            secondTarget = { world3d = true, window = true, transition = true, battlefield = true },
            objTargets = { second = true },
          },
        },
      },
    }),
    nil,
    {},
    nil,
    nil,
    observer
  )
  local frame = assert(observer.compositionFrame, "the blended frame composes on one typed main frame")
  Assert.equal(frame.engine, "main", "the system blend composes on the main engine")
  Assert.deepEqual(
    frame.animation.blend,
    { mode = "alpha", eva = 15, evb = 0, evy = 0 },
    "the scripted write owns the blend coefficients"
  )
  Assert.deepEqual(frame.animation.firstTarget, { world3d = true }, "the scripted first target replaces the empty base")
  Assert.deepEqual(
    frame.animation.secondTarget,
    { world3d = true, window = true, transition = true, battlefield = true },
    "unwritten second-target roles keep the system mask"
  )
  Assert.deepEqual(frame.animation.objTargets, { second = true }, "unwritten OBJ roles keep the system mask")
end

function T.menu_slide_keeps_the_backdrop_visible_outside_the_strips()
  -- Only the sliding BG0/BG1 roles hide outside the two strips: the
  -- BG2 backdrop stays visible over the full pane instead of flashing
  -- the compositor's black backdrop.
  local observer = {}
  drawNativePane(
    "interaction",
    nativeView({
      menuWindows = {
        outsideTop = { x = 0, y = 0, width = 256, height = 80 },
        outsideBottom = { x = 0, y = 112, width = 256, height = 80 },
        scroll = {
          [0] = { x = 0, topY = 0, bottomY = 0 },
          [1] = { x = 0, topY = 0, bottomY = 0 },
        },
      },
    }),
    "command",
    {},
    nil,
    nil,
    observer
  )
  local frame = assert(observer.compositionFrame, "the sliding menu draws through one typed sub frame")
  Assert.deepEqual(
    frame.animation.windows.outside,
    { mask = { menu = false, window = false } },
    "only the sliding roles hide outside the strips"
  )
end

function T.two_option_pane_keeps_each_roles_source_screen_index()
  -- Role grouping must not renumber the staged drawable identity:
  -- the transition role draws the second screen, never the first
  -- screen twice. Priorities derive from the same descriptors.
  local BattleRenderer = require(RENDERER_MODULE)
  local graphics = FakeGraphics.new({})
  local observer = {}
  local resources = {
    graphics = graphics,
    assets = {
      drawable = function(_, key)
        return fakeDrawable(key, 8, 8)
      end,
      renderPictures = function(_, _, frame)
        observer.compositionFrame = frame
        CompositionFrameDrain.drain(graphics, frame)
        return { handle = "picture-pass" }
      end,
    },
  }
  local view = {
    requestId = 3,
    armed = nil,
    menuLayers = {
      twoOption = {
        { plane = 0, priority = 2 },
        { plane = 2, priority = 3 },
      },
    },
  }
  BattleRenderer.drawTwoOptionPane(resources, view, nil)
  local seen = {}
  for _, entry in ipairs(graphics.draws) do
    local key = type(entry.image) == "table" and entry.image.handle or nil
    if type(key) == "string" and key:match("^menu:two%-option:screen:") then
      seen[key] = (seen[key] or 0) + 1
    end
  end
  Assert.deepEqual(
    seen,
    { ["menu:two-option:screen:1"] = 1, ["menu:two-option:screen:2"] = 1 },
    "each role paints its own source screen exactly once"
  )
  local frame = assert(observer.compositionFrame, "the two-option pane composes on the sub engine")
  Assert.deepEqual(
    frame.animation.priority,
    { menu = 2, window = 0, transition = 3, battlefield = 3 },
    "the two-option pane keeps its source plane priorities"
  )
end

function T.native_menu_feedback_draws_the_pressed_tilemap_only_while_held()
  for _, state in ipairs({ "selected", "pressed" }) do
    local view = nativeView({
      selection = "fight",
      armed = state == "pressed" and { id = "fight", scope = "command" } or nil,
      menuLayers = {
        command = {
          {
            image = "screen-1",
            plane = 1,
            priority = 2,
            feedback = {
              fight = {
                selected = { x = 16, y = 32, width = 224, height = 96 },
                pressed = { x = 16, y = 32, width = 224, height = 96 },
              },
            },
          },
        },
      },
    })
    local drawn = drawNativePane("interaction", view, "command", {})
    local menuDraws = {}
    for _, entry in ipairs(drawn.graphics.draws) do
      local key = type(entry.image) == "table" and entry.image.handle or nil
      if type(key) == "string" and (key:match("^menu:command:screen:") or key:match("^menu:command:feedback:")) then
        menuDraws[#menuDraws + 1] = key
      end
    end
    local expected = { "menu:command:screen:1" }
    if state == "pressed" then
      expected[2] = "menu:command:feedback:fight:pressed"
    end
    Assert.deepEqual(menuDraws, expected, "only a held command swaps in its pressed tilemap (" .. state .. ")")
  end
end

-- The live roster behind the real battle selects the same cells: the
-- two standing party members light their slots while the rest stay
-- absent, and the single revealed foe lights only its own slot.
function T.native_gauges_follow_the_live_roster()
  local rig = openRig({})
  driveToMode(rig, "command")
  Assert.equal(rig.screen:status().presentation.panes[2].id, "interaction", "the dual display owns interaction")
  local graphics = FakeGraphics.new({})
  rig.screen:draw({ graphics = graphics })
  local player = drawsOf(graphics, "gauges:player")
  Assert.equal(#player, 24, "the live player row draws six native 32px source cells")
  Assert.equal(player[1].quad.x, 128, "the live lead selects its source cell")
  Assert.equal(player[1].quad.w, 32, "the live player row uses the native family")
  Assert.equal(player[5].quad.x, 128, "the live reserve selects its source cell")
  Assert.equal(player[9].quad.x, 0, "the live empty slots keep their absent cell")
  -- The opponent row belongs to trainer battles; this wild rig hides it.
  Assert.equal(#drawsOf(graphics, "gauges:enemy"), 0, "the live wild battle draws no opponent row")
  rig.screen:dispose()
  rig.battle:dispose()
end

-- Gauge source geometry belongs to a detached screen snapshot: a renderer
-- consumer cannot mutate the generated manifest used by later snapshots.
function T.gauge_families_are_detached_per_snapshot()
  local rig = openRig({})
  local first = rig.screen:_snapshot()
  Assert.equal(first.gaugeFamilies.player.cells[2].objs[1].width, 32, "the snapshot exposes the native player family")
  Assert.equal(first.gaugeFamilies.enemy.cells[2].objs[1].width, 16, "the snapshot exposes the native opponent family")
  first.gaugeFamilies.player.cells[2].objs[1].width = 16
  local nextSnapshot = rig.screen:_snapshot()
  Assert.equal(
    nextSnapshot.gaugeFamilies.player.cells[2].objs[1].width,
    32,
    "mutating a delivered snapshot cannot change the staged source geometry"
  )
  rig.screen:dispose()
  rig.battle:dispose()
end

-- Move facts sit at their compiled anchors: names keep the two-by-two
-- anchors, types sit left on the lower row, and PP splits into current
-- and max fields. The merged single string never draws.
function T.native_move_facts_use_compiled_type_and_split_pp_anchors()
  local rig = openRig({})
  driveToMode(rig, "command")
  rig.screen:input({ { type = "confirm" } })
  rig.pump(1)
  Assert.equal(rig.screen:status().mode, "moves", "Fight opens move selection")
  local moves = assert(rig.screen:view().moves, "the move facts stay listed")
  local first = nil
  for _, move in ipairs(moves) do
    if move.slot == 0 then
      first = move
    end
  end
  first = assert(first, "the first slot stays listed")
  local graphics = FakeGraphics.new({})
  rig.screen:draw({ graphics = graphics })
  local text = rig.text
  -- Move names center on their source anchor, eight pixels above it.
  local nameX = 64 - math.floor(8 * #first.name / 2)
  Assert.isTrue(textAt(text, first.name, nameX, 37), "the first move name keeps its anchor: " .. tostring(first.name))
  local firstNameDraw = nil
  for _, entry in ipairs(text.draws) do
    if entry.content == first.name and entry.x == nameX and entry.y == 37 then
      firstNameDraw = entry
    end
  end
  Assert.equal(firstNameDraw.role, "menu", "move facts use the generated menu font role")
  Assert.deepEqual(firstNameDraw.colors, menuColors(3, 7, 8, 9), "move names use the source bank and color slots")
  Assert.isFalse(textAt(text, first.moveType, 32, 61), "the source type sprite is not replaced by a text label")
  local typeIcon = nil
  for _, entry in ipairs(graphics.draws) do
    local handle = type(entry.image) == "table" and entry.image.handle or nil
    if handle == "battle:move-type-icon:" .. tostring(first.moveType):lower() then
      typeIcon = entry
    end
  end
  Assert.notNil(typeIcon, "the source type sprite is drawn for the occupied move slot")
  Assert.equal(typeIcon.x, 16, "the type sprite origin is its source X coordinate plus the cell object offset")
  Assert.equal(typeIcon.y, 53, "the type sprite origin is its source Y coordinate plus the cell object offset")
  local typeAnchors = {
    { x = 32, y = 61 },
    { x = 160, y = 60 },
    { x = 32, y = 124 },
    { x = 160, y = 123 },
  }
  for _, move in ipairs(moves) do
    if type(move.moveType) == "string" then
      local anchor = typeAnchors[move.slot + 1]
      local key = "battle:move-type-icon:" .. move.moveType:lower()
      local matchingDraw = nil
      for _, entry in ipairs(graphics.draws) do
        local handle = type(entry.image) == "table" and entry.image.handle or nil
        if handle == key then
          local expectedX = anchor.x + entry.image.offset.x
          local expectedY = anchor.y + entry.image.offset.y
          if entry.x == expectedX and entry.y == expectedY then
            matchingDraw = entry
            break
          end
        end
      end
      Assert.notNil(matchingDraw, "every typed move slot draws its source icon at slot " .. tostring(move.slot))
    end
  end
  -- The font-0 "PP" label and the right-aligned current/max values print
  -- left-aligned eight pixels above their source anchors.
  local values = string.format("%2d/%2d", first.pp, first.maxPp)
  Assert.isTrue(textAt(text, "PP", 59, 53), "the PP label keeps its field")
  Assert.isTrue(textAt(text, values, 76, 53), "the PP values keep their field: " .. values)
  for _, entry in ipairs(text.draws) do
    if (entry.content == "PP" and entry.x == 59) or entry.content == values then
      Assert.equal(entry.role, "hud", "PP facts print with the font-0 printer")
      Assert.deepEqual(entry.colors, menuColors(4, 1, 2, 0), "full PP uses the source normal PP colors")
    end
  end
  rig.screen:dispose()
  rig.battle:dispose()
end

function T.native_narration_uses_its_source_font_role()
  local drawn = drawNativePane("detail", nativeView({ message = "SOURCE MESSAGE" }), nil, {})
  local narration = nil
  for _, entry in ipairs(drawn.text.draws) do
    if entry.content == "SOURCE MESSAGE" then
      narration = entry
      break
    end
  end
  Assert.equal(narration.role, "narration", "battle narration uses the generated narration font role")
end

-- Zero PP stays visible at its own native fields, remains disabled, and
-- does not become an activatable move.
function T.native_zero_pp_move_keeps_its_disabled_facts()
  local rig = openRig({
    leadPp = 0,
    extraLeadMove = { move = "GROWL", pp = 40, ppUps = 0 },
    launchId = "launch-zero-pp-facts",
  })
  driveToMode(rig, "command")
  rig.screen:input({ { type = "confirm" } })
  rig.pump(1)
  Assert.equal(rig.screen:status().mode, "moves", "Fight opens the move list with zero PP")
  local move = nil
  for _, candidate in ipairs(assert(rig.screen:view().moves, "the move facts stay listed")) do
    if candidate.slot == 0 then
      move = candidate
      break
    end
  end
  move = assert(move, "the zero-PP slot stays listed")
  Assert.equal(move.pp, 0, "the exhausted slot exposes zero current PP")
  Assert.isFalse(move.enabled, "the exhausted slot is disabled")
  local text = rig.text
  rig.screen:draw({ graphics = FakeGraphics.new({}) })
  Assert.isTrue(textAt(text, " 0/35", 76, 53), "the zero current PP remains in its native field")
  local zeroPp = nil
  for _, entry in ipairs(text.draws) do
    if entry.content == " 0/35" and entry.x == 76 and entry.y == 53 then
      zeroPp = entry
      break
    end
  end
  Assert.deepEqual(zeroPp.colors, menuColors(4, 7, 8, 0), "the exhausted move uses the native disabled PP palette")
  rig.screen:input({ { type = "navigate", direction = "left" } })
  Assert.equal(rig.screen:view().selection, "move:0", "the test focuses the disabled zero-PP slot")
  rig.screen:input({ { type = "confirm" } })
  rig.pump(1)
  Assert.equal(#rig.submits, 0, "confirm cannot seal the exhausted move")
  rig.screen:dispose()
  rig.battle:dispose()
end

-- A rejecting cue sink fails the screen with context instead of escaping
-- as a host error: the send-out cry never reaches an interactive
-- decision, the failure names the launch and the cue role, nothing
-- commits, and later ticks replay nothing.
function T.rejecting_cue_sink_fails_the_screen_with_context()
  local rig = openRig({ launchId = "launch-cue-failure" })
  local dispatches = 0
  rig.audio.play = function(_)
    dispatches = dispatches + 1
    error("injected cue fault", 0)
  end
  local failed = nil
  for _ = 1, 600 do
    local settled, settleErr = pcall(function()
      rig.pump(1)
    end)
    Assert.isTrue(settled, "cue audio never escapes as a host error: " .. tostring(settleErr))
    local status = rig.screen:status()
    if status.mode == "failed" then
      failed = status
      break
    end
  end
  Assert.notNil(failed, "the rejecting sink fails the screen")
  local context = tostring(failed.error)
  Assert.isTrue(context:find("launch-cue-failure", 1, true) ~= nil, "the failure names its launch: " .. context)
  Assert.isTrue(context:find("SEQ_SE_DP_PASA2", 1, true) ~= nil, "the failure names its cue role: " .. context)
  Assert.isTrue(dispatches >= 1, "the faulty cue was dispatched before failing")
  Assert.equal(#rig.submits, 0, "no decision commits behind a failed cue")
  for _ = 1, 30 do
    local settled, settleErr = pcall(function()
      rig.pump(1)
    end)
    Assert.isTrue(settled, "later ticks stay controlled: " .. tostring(settleErr))
  end
  Assert.equal(dispatches, 1, "a failed screen replays no cue")
  Assert.isTrue(rig.screen:status().mode ~= "command", "the faulty cue never reaches an interactive decision")
  rig.screen:dispose()
  rig.battle:dispose()
end

-- Terminal narration holds for an explicit acknowledgment: hundreds of
-- ticks without input keep the readable outcome and refuse leave and
-- readiness, while one real confirm after the reveal releases exactly
-- once through the normal return.
---@param launchId string owning launch identity under test driving
---@return table live rig with a weak foe for a quick terminal route
local function openWeakTerminalRig(launchId)
  local BattleRuntime = require(RUNTIME_MODULE)
  local BattleScreenState = require(STATE_MODULE)
  local Model = require(MODEL_MODULE)
  local holder = {}
  local rig = { submits = {}, measurement = dualMeasurement(), text = recordingText() }
  rig.windows = { calls = {} }
  function rig.windows.drawWindow(box, frameKey, background)
    rig.windows.calls[#rig.windows.calls + 1] = { box = box, frame = frameKey, background = background }
  end
  rig.audio = { plays = {} }
  function rig.audio.play(_, name)
    rig.audio.plays[#rig.audio.plays + 1] = name
    return true
  end
  function rig.audio.setEffectPan(_, _pan)
    return true
  end
  function rig.audio.playPanned(_, symbol, pan)
    rig.audio.plays[#rig.audio.plays + 1] = symbol
    rig.audio.pans = rig.audio.pans or {}
    rig.audio.pans[#rig.audio.pans + 1] = pan
    return true
  end
  function rig.audio.playFanfare(_, symbol)
    rig.audio.plays[#rig.audio.plays + 1] = symbol
    return true
  end
  function rig.audio.stop(_, _)
    return true
  end
  rig.assets = { hold = {}, images = {}, prepared = {}, released = {} }
  function rig.assets.prepare(demand)
    rig.assets.prepared[#rig.assets.prepared + 1] = demand
    return true
  end
  function rig.assets.drawable(key)
    if rig.assets.images[key] == nil then
      rig.assets.images[key] = fakeDrawable(key)
    end
    return rig.assets.images[key]
  end
  function rig.assets.release(key)
    rig.assets.released[key] = (rig.assets.released[key] or 0) + 1
  end
  local party = makeParty(
    { species = "EEVEE", level = 20, seed = 0x33333333 },
    { species = "EEVEE", level = 5, seed = 0x44444444, ability = "RUN_AWAY" }
  )
  local bag = HgssBagService.new({ catalog = ItemFixture.makeCatalog() })
  local launch = {
    id = launchId,
    kind = "wild",
    payload = {
      attemptId = launchId .. "-attempt",
      species = "EEVEE",
      form = 0,
      level = 4,
      personality = 1,
      ability = "RUN_AWAY",
    },
  }
  local ScenarioFactory = require(SCENARIO_FACTORY_MODULE)
  local scenario = ScenarioFactory.fromEncounter(
    { attemptId = launchId .. "-attempt", mon = foeRecord("EEVEE", 4, 0x5EED0002) },
    {
      party = party,
      bag = bag,
      player = {
        trainerId = 99,
        trainerName = "MINT",
        trainerClassKey = "PKMN_TRAINER_ETHAN",
        language = "french",
      },
    }
  )
  local screen = BattleScreenState.new({
    splRandomState = { state = 0 },
    launchId = launchId,
    manifest = battleManifest(),
    model = Model,
    submit = function(reply)
      rig.submits[#rig.submits + 1] = reply
      return holder.battle:submit(reply)
    end,
    measureDisplay = function()
      return rig.measurement
    end,
    assets = rig.assets,
    text = rig.text,
    windows = rig.windows,
    audio = rig.audio,
  })
  rig.screen = screen
  seedHeadlessPass(rig)
  rig.port = screen:presentationPort()
  completeSourceParticipantRoster(rig.port)
  holder.battle = BattleRuntime.new({
    request = launch,
    scenario = scenario,
    party = party,
    bag = bag,
    presentation = rig.port,
    seed = 0x12345678,
  })
  rig.battle = holder.battle
  rig.party = party
  function rig.pump(ticks, dt)
    for _ = 1, ticks or 1 do
      rig.battle:update()
      rig.screen:updateFixed(dt or TICK)
    end
  end
  return rig
end

function T.terminal_outcome_returns_after_its_source_waits_without_acknowledgment()
  local rig = openWeakTerminalRig("launch-terminal-hold-local")
  local reached = false
  for _ = 1, 40 do
    for _ = 1, 600 do
      rig.pump(1)
      local status = rig.screen:status()
      if status.mode == "failed" then
        error("the terminal route failed: " .. tostring(status.error), 0)
      end
      if status.mode == "outcome" then
        reached = true
        break
      end
      if status.mode == "command" and status.request ~= nil then
        break
      end
      if rig.battle:status().phase == "complete" or rig.battle:status().phase == "failed" then
        break
      end
    end
    if rig.screen:status().mode == "outcome" then
      reached = true
      break
    end
    if rig.battle:status().phase == "complete" or rig.battle:status().phase == "failed" then
      break
    end
    if rig.screen:status().mode == "command" then
      rig.screen:input({ { type = "confirm" } })
      rig.pump(1)
      if rig.screen:status().mode == "moves" then
        rig.screen:input({ { type = "confirm" } })
        rig.pump(1)
      end
    elseif rig.screen:status().mode == "child" then
      error("the weak-foe terminal route never opens a child", 0)
    end
  end
  Assert.isTrue(reached, "the winning route presents its terminal narration")
  for _ = 1, 600 do
    rig.pump(1)
  end
  Assert.equal(rig.screen:status().mode, "outcome", "the settled wild result stays observable until host teardown")
  Assert.isTrue(rig.port.leave({ kind = "wild" }), "the wild result returns after its source cues settle")
  Assert.isTrue(rig.port.ready(), "the settled outcome releases readiness")
  Assert.equal(rig.battle:status().phase, "complete", "the battle returns without an outcome acknowledgment")
  local sealed = #rig.submits
  rig.screen:input({ { type = "confirm" } })
  rig.pump(1)
  Assert.equal(#rig.submits, sealed, "a terminal edge seals no extra battle reply")
  rig.screen:dispose()
  rig.battle:dispose()
end

---@param launchId string owning launch identity under test driving
---@return table live screen-only rig holding a two-page terminal narration
local function openLongOutcomeRig(launchId)
  local BattleScreenState = require(STATE_MODULE)
  local Model = require(MODEL_MODULE)
  local rig = { submits = {}, measurement = dualMeasurement(), text = recordingText() }
  rig.windows = { calls = {} }
  function rig.windows.drawWindow(box, frameKey, background)
    rig.windows.calls[#rig.windows.calls + 1] = { box = box, frame = frameKey, background = background }
  end
  rig.audio = { plays = {} }
  function rig.audio.play(_, name)
    rig.audio.plays[#rig.audio.plays + 1] = name
    return true
  end
  function rig.audio.setEffectPan(_, _pan)
    return true
  end
  function rig.audio.playPanned(_, symbol, pan)
    rig.audio.plays[#rig.audio.plays + 1] = symbol
    rig.audio.pans = rig.audio.pans or {}
    rig.audio.pans[#rig.audio.pans + 1] = pan
    return true
  end
  function rig.audio.playFanfare(_, symbol)
    rig.audio.plays[#rig.audio.plays + 1] = symbol
    return true
  end
  function rig.audio.stop(_, _)
    return true
  end
  rig.assets = { hold = {}, images = {}, prepared = {}, released = {} }
  function rig.assets.prepare(demand)
    rig.assets.prepared[#rig.assets.prepared + 1] = demand
    return true
  end
  function rig.assets.drawable(key)
    if rig.assets.images[key] == nil then
      rig.assets.images[key] = fakeDrawable(key)
    end
    return rig.assets.images[key]
  end
  function rig.assets.release(key)
    rig.assets.released[key] = (rig.assets.released[key] or 0) + 1
  end
  local screen = BattleScreenState.new({
    splRandomState = { state = 0 },
    launchId = launchId,
    manifest = battleManifest(),
    model = Model,
    submit = function(reply)
      rig.submits[#rig.submits + 1] = reply
      return true
    end,
    measureDisplay = function()
      return rig.measurement
    end,
    assets = rig.assets,
    text = rig.text,
    windows = rig.windows,
    audio = rig.audio,
  })
  rig.screen = screen
  seedHeadlessPass(rig)
  rig.port = screen:presentationPort()
  completeSourceParticipantRoster(rig.port)
  function rig.pump(ticks, dt)
    for _ = 1, ticks or 1 do
      rig.screen:updateFixed(dt or TICK)
    end
  end
  local foeName = string.rep("FOE ", 20)
  local function ownRecord()
    return {
      combatant = 1,
      participant = 1,
      side = 1,
      controller = "player",
      active = true,
      hp = 52,
      maxHp = 52,
      species = "EEVEE",
      form = 0,
      name = "LEAD",
      level = 20,
      selector = "back",
      ballKey = "POKE_BALL",
      moves = { { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 } },
    }
  end
  local function foeEntry()
    return {
      combatant = 3,
      participant = 3,
      side = 2,
      controller = "wild",
      active = true,
      hp = 57,
      maxHp = 57,
      species = "EEVEE",
      form = 0,
      name = foeName,
      level = 20,
      selector = "front",
    }
  end
  rig.port.present({
    launchId = launchId,
    packetId = 1,
    events = {},
    before = { playerTrainer = { classKey = "PKMN_TRAINER_ETHAN" }, own = { ownRecord() }, foes = { foeEntry() } },
    after = { playerTrainer = { classKey = "PKMN_TRAINER_ETHAN" }, own = { ownRecord() }, foes = { foeEntry() } },
    request = nil,
    result = { word = "win" },
  })
  return rig
end

function T.wild_win_has_no_terminal_result_page_or_acknowledgment_gate()
  local rig = openLongOutcomeRig("launch-outcome-pages-local")
  local reached = false
  for _ = 1, 1200 do
    rig.pump(1)
    local status = rig.screen:status()
    if status.mode == "failed" then
      error("the paged outcome failed: " .. tostring(status.error), 0)
    end
    if status.mode == "outcome" then
      reached = true
      break
    end
  end
  Assert.isTrue(reached, "the long terminal narration reaches its outcome")
  for _ = 1, 300 do
    rig.pump(1)
  end
  Assert.equal(rig.screen:status().mode, "outcome", "the no-text outcome remains observable")
  Assert.isTrue(rig.port.leave({ kind = "wild" }), "the no-text wild result leaves without a page")
  Assert.isTrue(rig.port.ready(), "the no-text outcome releases readiness")
  local sealed = #rig.submits
  rig.screen:input({ { type = "confirm" } })
  rig.pump(1)
  Assert.equal(#rig.submits, sealed, "a repeated terminal edge seals nothing more")
  Assert.equal(rig.screen:status().mode, "outcome", "a repeated edge never leaves the outcome")
  rig.screen:dispose()
end

---@param launchId string owning launch identity under test driving
---@param speed string? launch narration pace under test driving, nil for the established default
---@return table screen-only rig paced by its launch option
local function openPacedScreen(launchId, speed)
  local BattleScreenState = require(STATE_MODULE)
  local Model = require(MODEL_MODULE)
  local rig = { submits = {}, measurement = dualMeasurement(), text = recordingText() }
  rig.windows = { calls = {} }
  function rig.windows.drawWindow(box, frameKey, background)
    rig.windows.calls[#rig.windows.calls + 1] = { box = box, frame = frameKey, background = background }
  end
  rig.audio = { plays = {} }
  function rig.audio.play(_, name)
    rig.audio.plays[#rig.audio.plays + 1] = name
    return true
  end
  function rig.audio.setEffectPan(_, _pan)
    return true
  end
  function rig.audio.playPanned(_, symbol, pan)
    rig.audio.plays[#rig.audio.plays + 1] = symbol
    rig.audio.pans = rig.audio.pans or {}
    rig.audio.pans[#rig.audio.pans + 1] = pan
    return true
  end
  function rig.audio.playFanfare(_, symbol)
    rig.audio.plays[#rig.audio.plays + 1] = symbol
    return true
  end
  function rig.audio.stop(_, _)
    return true
  end
  rig.assets = { hold = {}, images = {}, prepared = {}, released = {} }
  function rig.assets.prepare(demand)
    rig.assets.prepared[#rig.assets.prepared + 1] = demand
    return true
  end
  function rig.assets.drawable(key)
    if rig.assets.images[key] == nil then
      rig.assets.images[key] = fakeDrawable(key)
    end
    return rig.assets.images[key]
  end
  function rig.assets.release(key)
    rig.assets.released[key] = (rig.assets.released[key] or 0) + 1
  end
  local options = {
    launchId = launchId,
    splRandomState = { state = 0 },
    manifest = battleManifest(),
    model = Model,
    submit = function(reply)
      rig.submits[#rig.submits + 1] = reply
      return true
    end,
    measureDisplay = function()
      return rig.measurement
    end,
    assets = rig.assets,
    text = rig.text,
    windows = rig.windows,
    audio = rig.audio,
  }
  if speed ~= nil then
    options.textSpeed = speed
  end
  local screen = BattleScreenState.new(options)
  rig.screen = screen
  seedHeadlessPass(rig)
  rig.port = screen:presentationPort()
  completeSourceParticipantRoster(rig.port)
  function rig.pump(ticks, dt)
    for _ = 1, ticks or 1 do
      rig.screen:updateFixed(dt or TICK)
    end
  end
  local function ownRecord()
    return {
      combatant = 1,
      participant = 1,
      side = 1,
      controller = "player",
      active = true,
      hp = 52,
      maxHp = 52,
      species = "EEVEE",
      form = 0,
      name = "LEAD",
      level = 20,
      selector = "back",
      ballKey = "POKE_BALL",
      moves = { { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 } },
    }
  end
  local function foeRecordEntry()
    return {
      combatant = 3,
      participant = 3,
      side = 2,
      controller = "wild",
      active = true,
      hp = 57,
      maxHp = 57,
      species = "EEVEE",
      form = 0,
      name = "FOE",
      level = 20,
      selector = "front",
      ballKey = "POKE_BALL",
    }
  end
  rig.port.present({
    launchId = launchId,
    packetId = 4242,
    events = {},
    before = { playerTrainer = { classKey = "PKMN_TRAINER_ETHAN" }, own = { ownRecord() }, foes = { foeRecordEntry() } },
    after = { playerTrainer = { classKey = "PKMN_TRAINER_ETHAN" }, own = { ownRecord() }, foes = { foeRecordEntry() } },
    request = nil,
    result = nil,
  })
  return rig
end

-- Each launch keeps its own narration pace: an unhurried and a hurried
-- screen reveal different prefixes after the same ticks, acceleration
-- still takes two deliberate edges, batched ticks match single ticks,
-- an unknown pace fails, and omitting the pace keeps the middle
-- cadence.
function T.launches_keep_their_own_narration_pace_and_edges()
  local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")
  local BattleTimeline = require("game.hgss.tests.support.BattleTimelineFixture")
  local function glyphCount(shown)
    local total = 0
    for _ in Utf8Glyphs.iter(shown) do
      total = total + 1
    end
    return total
  end
  local function waitForNarration(rig)
    for _ = 1, 300 do
      local message = rig.screen:view().message
      if message ~= "" then
        return glyphCount(message)
      end
      rig.pump(1)
    end
    error("the opening reaches its first staged narration")
  end
  local slow = openPacedScreen("launch-paced-slow-local", "slow")
  local quickest = openPacedScreen("launch-paced-quickest-local", "fastest")
  local slowInitial = waitForNarration(slow)
  local quickestInitial = waitForNarration(quickest)
  slow.pump(1)
  quickest.pump(1)
  Assert.equal(glyphCount(slow.screen:view().message), slowInitial, "the unhurried launch retains its printer delay")
  Assert.equal(
    glyphCount(quickest.screen:view().message),
    quickestInitial + 2,
    "the hurried launch keeps its two-glyph source-tick budget"
  )
  local badOk, _ = pcall(openPacedScreen, "launch-paced-bad-local", "warp")
  Assert.isFalse(badOk, "an unknown launch pace fails instead of guessing")
  local plain = openPacedScreen("launch-paced-plain-local", nil)
  local middle = openPacedScreen("launch-paced-middle-local", "mid")
  waitForNarration(plain)
  waitForNarration(middle)
  plain.pump(5)
  middle.pump(5)
  Assert.equal(
    glyphCount(plain.screen:view().message),
    glyphCount(middle.screen:view().message),
    "omitting the launch pace keeps the middle cadence"
  )
  local narration = BattleTimeline.new({ sound = function(_) end, textSpeed = "slow" })
  narration:announce("ABCDEFGHIJKLMNOPQRST", true)
  narration:update(TICK, function(_)
    return true
  end)
  local consumed, finished = narration:ack()
  Assert.isTrue(consumed, "an edge during the reveal is consumed by the page")
  Assert.isFalse(finished, "finishing the reveal never acknowledges the final page on the same edge")
  Assert.equal(glyphCount(narration:message()), 20, "the edge completes the running page")
  narration:update(TICK, function(_)
    return true
  end)
  Assert.equal(glyphCount(narration:message()), 20, "later ticks never collapse an accelerated page")
  local consumedAgain, finishedFinally = narration:ack()
  Assert.isTrue(consumedAgain, "the final page consumes its own edge")
  Assert.isTrue(finishedFinally, "a second deliberate edge acknowledges the revealed final page")
  local single = BattleTimeline.new({ sound = function(_) end, textSpeed = "slow" })
  single:announce("ABCDEFGHIJKLMNOPQRST", false)
  -- Equal accepted source time either way: one whole update carries four source ticks.
  single:update(4 / 30, function(_)
    return true
  end)
  local batched = BattleTimeline.new({ sound = function(_) end, textSpeed = "slow" })
  batched:announce("ABCDEFGHIJKLMNOPQRST", false)
  for _ = 1, 4 do
    batched:update(TICK, function(_)
      return true
    end)
  end
  Assert.equal(single:message(), batched:message(), "batched ticks reveal the same glyphs as single ticks")
  slow.screen:dispose()
  quickest.screen:dispose()
  plain.screen:dispose()
end

-- An all-power-spent lead finishes its turn through Fight alone: the
-- projected struggle seals directly on both layouts through key and
-- pointer edges, the round advances, and no fifth cell is ever
-- addressed along the way.
function T.exhausted_lead_finishes_through_fight_without_a_fifth_cell()
  local layouts = {
    { name = "dual", makeMeasurement = dualMeasurement, fight = { x = 128, y = 276 } },
    { name = "compact", makeMeasurement = compactMeasurement, fight = { x = 152, y = 154 } },
  }
  for _, layout in ipairs(layouts) do
    local keyRig = openRig({
      leadPp = 0,
      launchId = "launch-exhausted-key-" .. layout.name,
      measurement = layout.makeMeasurement(),
    })
    driveToMode(keyRig, "command")
    local request = assert(keyRig.screen:status().request, "the prompt mirrors its request (" .. layout.name .. ")")
    local expected = expectedDirectFragment(struggleOptionFor(keyRig, request))
    keyRig.screen:input({ { type = "confirm" } })
    keyRig.pump(1)
    Assert.equal(
      keyRig.screen:status().mode,
      "awaiting_resolution",
      "confirming Fight seals the struggle without opening moves (" .. layout.name .. ")"
    )
    Assert.equal(#keyRig.submits, 1, "the struggle seals exactly one reply (" .. layout.name .. ")")
    local sealed = assert(keyRig.submits[1], "the struggle reply is recorded (" .. layout.name .. ")")
    Assert.deepEqual(
      sealed.choices[1],
      expected,
      "the sealed fragment keeps the projected struggle (" .. layout.name .. ")"
    )
    Assert.isNil(
      keyRig.screen:status().request,
      "the answered request is no longer mirrored as open (" .. layout.name .. ")"
    )
    keyRig.screen:dispose()
    keyRig.battle:dispose()
    local touchRig = openRig({
      leadPp = 0,
      launchId = "launch-exhausted-touch-" .. layout.name,
      measurement = layout.makeMeasurement(),
    })
    driveToMode(touchRig, "command")
    local touchRequest =
      assert(touchRig.screen:status().request, "the touch prompt mirrors its request (" .. layout.name .. ")")
    local touchExpected = expectedDirectFragment(struggleOptionFor(touchRig, touchRequest))
    touchRig.screen:input({
      { type = "pointer_down", pointerId = "touch:fight", x = layout.fight.x, y = layout.fight.y },
    })
    touchRig.screen:input({
      { type = "pointer_up", pointerId = "touch:fight", x = layout.fight.x, y = layout.fight.y },
    })
    touchRig.pump(3)
    Assert.equal(
      touchRig.screen:status().mode,
      "awaiting_resolution",
      "tapping Fight seals the struggle without opening moves (" .. layout.name .. ")"
    )
    Assert.equal(#touchRig.submits, 1, "the tapped struggle seals exactly one reply (" .. layout.name .. ")")
    local touchSealed = assert(touchRig.submits[1], "the tapped reply is recorded (" .. layout.name .. ")")
    Assert.deepEqual(
      touchSealed.choices[1],
      touchExpected,
      "the tapped fragment keeps the projected struggle (" .. layout.name .. ")"
    )
    touchRig.screen:dispose()
    touchRig.battle:dispose()
  end
end

-- Doubled native snapshots keep opaque slot identities in view order:
-- the renderer sorts within each side, so the first sorted slot of a
-- side owns that side's left row whatever the view order. Positions
-- below are deliberately non-sequential to prove no hardcoded numbering.
---@param overrides table? snapshot overrides under test
---@return table doubled detail snapshot with two live battlers per side
local function doublesDetailView(overrides)
  local view = {
    hudPatchSpans = battleManifest().hud.patchSpans,
    textPalettes = {
      narration = battleManifest().messages.roles.narration.palette,
      hud = battleManifest().messages.roles.hud.palette,
      menu = battleManifest().messages.roles.menu.palette,
    },
    menuText = { pp = "PP", cancel = "CANCEL", targetCancel = "CANCEL" },
    mode = "command",
    arrowFrame = 1,
    actor = { combatant = 5, index = 1, total = 2 },
    battlers = {
      {
        combatant = 11,
        side = 1,
        position = 12,
        activation = 101,
        active = true,
        visible = true,
        name = "ALLY-B",
        level = 9,
        hp = 35,
        maxHp = 35,
        exp = 8100,
        portraitSelector = "SHINX/f0/male/plain/back",
        shakeDx = 0,
      },
      {
        combatant = 5,
        side = 1,
        position = 5,
        activation = 100,
        active = true,
        visible = true,
        name = "ALLY-A",
        level = 8,
        hp = 40,
        maxHp = 40,
        exp = 8000,
        portraitSelector = "STARLY/f0/male/plain/back",
        shakeDx = 0,
      },
      {
        combatant = 30,
        side = 2,
        position = 30,
        activation = 103,
        active = true,
        visible = true,
        name = "FOE-B",
        level = 5,
        hp = 30,
        maxHp = 30,
        portraitSelector = "PICHU/f0/male/plain/front",
        shakeDx = 0,
      },
      {
        combatant = 8,
        side = 2,
        position = 8,
        activation = 102,
        active = true,
        visible = true,
        name = "FOE-A",
        level = 4,
        hp = 45,
        maxHp = 45,
        portraitSelector = "BIDOOF/f0/male/plain/front",
        shakeDx = 0,
      },
    },
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      view[key] = value
    end
  end
  return view
end

---@param graphics table recording graphics boundary under inspection
---@param handle string artwork identity under inspection
---@return table? first draw carrying that artwork identity, nil when never drawn
local function firstDrawOf(graphics, handle)
  local found = drawsOf(graphics, handle)
  return found[1]
end

function T.doubles_missing_source_section_fails_without_singles_substitute()
  local sections = {
    playerLeft = {
      cells = {
        {
          objs = {
            {
              tile = 3,
              width = 8,
              height = 8,
              x = -5,
              y = -7,
              flipH = false,
              flipV = false,
              palette = 0,
              affine = false,
              disabled = false,
              mosaic = false,
              objMode = "normal",
              colorMode = "16-color",
            },
          },
        },
      },
      animation = { frames = { { cell = 0 } } },
    },
    playerRight = {
      cells = {
        {
          objs = {
            {
              tile = 7,
              width = 16,
              height = 8,
              x = -9,
              y = -11,
              flipH = false,
              flipV = false,
              palette = 0,
              affine = false,
              disabled = false,
              mosaic = false,
              objMode = "normal",
              colorMode = "16-color",
            },
          },
        },
      },
      animation = { frames = { { cell = 0 } } },
    },
    enemyLeft = {
      cells = {
        {
          objs = {
            {
              tile = 11,
              width = 8,
              height = 16,
              x = -13,
              y = -17,
              flipH = false,
              flipV = false,
              palette = 0,
              affine = false,
              disabled = false,
              mosaic = false,
              objMode = "normal",
              colorMode = "16-color",
            },
          },
        },
      },
      animation = { frames = { { cell = 0 } } },
    },
  }
  local ok, drawn = pcall(drawNativePane, "detail", doublesDetailView(), nil, {}, sections)
  Assert.isFalse(ok, "a missing required enemy-right source section fails the doubled draw")
  if ok then
    Assert.equal(#drawsOf(drawn.graphics, "hud:player"), 0, "a missing source section never substitutes singles art")
    Assert.equal(#drawsOf(drawn.graphics, "hud:enemy"), 0, "a missing source section never substitutes singles art")
  end
end

-- Doubled portraits settle at the sourced centers: the source table
-- gives center-style anchors for nominal 80x80 pictures, so each
-- top-left origin sits one half picture (40 pixels) left and above
-- its center. The first sorted slot of a side owns that side's left
-- row: the enemy left row sits screen-right of the enemy right row,
-- exactly as the source table lays it out.
function T.doubled_portraits_settle_at_the_sourced_centers()
  local drawn = drawNativePane("detail", doublesDetailView(), nil, {})
  local expected = {
    ["mon:STARLY/f0/male/plain/back"] = { x = 40, y = 112 },
    ["mon:SHINX/f0/male/plain/back"] = { x = 80, y = 120 },
    ["mon:BIDOOF/f0/male/plain/front"] = { x = 216, y = 50 },
    ["mon:PICHU/f0/male/plain/front"] = { x = 176, y = 42 },
  }
  for handle, origin in pairs(expected) do
    local found = pictureRecordsOf(drawn.pictures, handle)
    Assert.equal(#found, 1, "the " .. handle .. " picture draws exactly once")
    Assert.equal(found[1].centerX, origin.x, "the " .. handle .. " picture keeps its settled column")
    Assert.equal(found[1].centerY, origin.y, "the " .. handle .. " picture keeps its settled row")
  end
  local foeLeft = assert(pictureRecordsOf(drawn.pictures, "mon:BIDOOF/f0/male/plain/front")[1])
  local foeRight = assert(pictureRecordsOf(drawn.pictures, "mon:PICHU/f0/male/plain/front")[1])
  Assert.isTrue(
    foeLeft.centerX > foeRight.centerX,
    "the first sorted foe slot sits screen-right of its partner, as the source rows lay out"
  )
end

-- Doubled health boxes use their dedicated staged families at the
-- sourced anchors: each side-ordered slot draws its own strip with the
-- unmodified object templates, and every dynamic row follows its own
-- anchor through the single-battle template offsets.
function T.doubled_health_boxes_use_each_role_source_cell_and_default_fields()
  local drawn = drawNativePane("detail", doublesDetailView(), nil, {})
  -- Bar tiles share their strip with the cell bands, so the source
  -- object geometry reads the banded draws while the tiles patch after.
  local function bands(graphics, handle)
    local found = {}
    for _, entry in ipairs(drawsOf(graphics, handle)) do
      if #found < 16 then
        found[#found + 1] = entry
      end
    end
    return found
  end
  local rows = {
    ["hud:player-left"] = { slot = 3, xOffset = -64, yOffset = -32 },
    ["hud:player-right"] = { slot = 4, xOffset = -64, yOffset = -32 },
    ["hud:enemy-left"] = { slot = 5, xOffset = -64, yOffset = -28 },
    ["hud:enemy-right"] = { slot = 6, xOffset = -64, yOffset = -28 },
  }
  for artKey, expected in pairs(rows) do
    local cellBands = bands(drawn.graphics, artKey)
    Assert.equal(#cellBands, 16, "the " .. artKey .. " draws eight rows for each source object")
    local row = battleManifest().battlefield.slots[expected.slot]
    Assert.equal(cellBands[1].quad.x, 0, "the " .. artKey .. " opens its source tile zero")
    Assert.equal(cellBands[1].x, row.hudX + expected.xOffset, "the " .. artKey .. " applies its source x offset")
    Assert.equal(cellBands[1].y, row.hudY + expected.yOffset, "the " .. artKey .. " applies its source y offset")
    Assert.equal(cellBands[1].quad.w, 64, "the " .. artKey .. " preserves the source object width")
    Assert.equal(cellBands[1].quad.imgW, 1648, "the " .. artKey .. " quads reference the staged strip width")
  end
  Assert.equal(#drawsOf(drawn.graphics, "hud:player"), 0, "no doubled ally shares the single-battle strip")
  Assert.equal(#drawsOf(drawn.graphics, "hud:enemy"), 0, "no doubled foe shares the single-battle strip")
  -- Every row prints its own nickname through its 8x2-tile window and
  -- carries no free-standing level or numeric health text.
  local printed = {}
  for _, entry in ipairs(drawn.text.draws) do
    printed[entry.content] = (printed[entry.content] or 0) + 1
    Assert.isFalse(tostring(entry.content):match("^Lv%d+$") ~= nil, "levels print as digit tiles")
  end
  for _, name in ipairs({ "ALLY-A", "ALLY-B", "FOE-A", "FOE-B" }) do
    Assert.equal(printed[name], 2, name .. " prints once per row of its own nickname window")
  end
  Assert.isNil(printed["40/40"], "default doubled HUD omits numeric player health")
  Assert.isNil(printed["8000"], "default doubled HUD omits player experience")
  local tiles = {}
  for _, entry in ipairs(drawn.graphics.draws) do
    if
      type(entry.image) == "table"
      and type(entry.image.handle) == "string"
      and entry.image.handle:sub(1, 4) == "hud:"
      and isBarTile(entry.image.handle --[[@as string]], entry)
    then
      local handle = entry.image.handle --[[@as string]]
      tiles[handle] = tiles[handle] or {}
      tiles[handle][#tiles[handle] + 1] = {
        x = entry.x,
        y = entry.y,
        tile = math.floor(entry.quad.x / 8) - COMPONENT_BASE,
      }
    end
  end
  -- Full health on every slot fills each bar from the green base at its
  -- mapped source tile origin.
  for handle, origin in pairs(BAR_ORIGINS) do
    if handle:find("%-left$") or handle:find("%-right$") then
      local sampled = assert(tiles[handle], "the " .. handle .. " bar draws its tiles")
      Assert.equal(#sampled, 6, "the " .. handle .. " bar fills every tile")
      local fills = {}
      for _, tile in ipairs(sampled) do
        Assert.equal(tile.y, origin.y, "the " .. handle .. " tiles keep their mapped source tile row")
        local insideSourceSpan = false
        for _, range in ipairs(origin.ranges) do
          insideSourceSpan = insideSourceSpan or tile.x >= range[1] and tile.x < range[2]
        end
        Assert.isTrue(insideSourceSpan, "the " .. handle .. " tiles span their mapped source tile origins")
        fills[#fills + 1] = tile.tile
      end
      table.sort(fills)
      Assert.deepEqual(fills, { 10, 10, 10, 10, 10, 10 }, "the " .. handle .. " fills from the source base")
    end
  end
end

function T.doubled_health_bars_follow_each_slot_without_numeric_or_experience_labels()
  local view = doublesDetailView()
  local health = {
    [8] = { 25, 100 },
    [30] = { 1, 100 },
    [5] = { 40, 40 },
    [11] = { 0, 100 },
  }
  for _, battler in ipairs(view.battlers) do
    local values = health[battler.combatant]
    battler.hp = values[1]
    battler.maxHp = values[2]
    if battler.combatant == 8 then
      battler.condition = "poison"
    end
  end
  local first = drawNativePane("detail", view, nil, {})
  -- Bar tiles key by their mapped source tile row; each row owns its
  -- slot quantization independent of the other slots.
  local function tilesByOrigin(drawn)
    local grouped = {}
    for _, entry in ipairs(drawn.graphics.draws) do
      if
        type(entry.image) == "table"
        and type(entry.image.handle) == "string"
        and entry.image.handle:sub(1, 4) == "hud:"
        and isBarTile(entry.image.handle --[[@as string]], entry)
      then
        local key = tostring(entry.x) .. ":" .. tostring(entry.y)
        grouped[key] = grouped[key] or {}
        grouped[key][#grouped[key] + 1] = math.floor(entry.quad.x / 8) - COMPONENT_BASE
      end
    end
    local rows = {}
    for key, sampled in pairs(grouped) do
      local x, y = key:match("^([^:]+):([^:]+)$")
      local row = tostring(y)
      rows[row] = rows[row] or { x = tonumber(x), tiles = {} }
      for _, tile in ipairs(sampled) do
        rows[row].tiles[#rows[row].tiles + 1] = tile
      end
      if tonumber(x) < rows[row].x then
        rows[row].x = tonumber(x)
      end
    end
    for _, row in pairs(rows) do
      table.sort(row.tiles)
    end
    return rows
  end
  local firstTiles = tilesByOrigin(first)
  Assert.deepEqual(
    firstTiles["20"].tiles,
    { 15, 19 },
    "the left foe slot quantizes its quarter health to yellow partial tiles"
  )
  Assert.equal(firstTiles["20"].x, 56, "the left foe tiles keep their mapped source tile origin")
  Assert.deepEqual(firstTiles["49"].tiles, { 21 }, "the right foe slot keeps its minimum visible red tile")
  Assert.equal(firstTiles["49"].x, 50, "the right foe tiles keep their mapped source tile origin")
  Assert.deepEqual(
    firstTiles["103"].tiles,
    { 10, 10, 10, 10, 10, 10 },
    "the full left ally fills its tiles from the green base"
  )
  Assert.equal(firstTiles["103"].x, 192, "the left ally tiles keep their mapped source tile origin")
  Assert.isTrue(firstTiles["132"] == nil, "the empty right ally draws no bar tiles")
  local foeStatusIcon = false
  for _, entry in ipairs(first.graphics.draws) do
    if
      type(entry.image) == "table"
      and entry.image.handle == "hud:enemy-left"
      and type(entry.quad) == "table"
      and entry.quad.x >= 128 * 8
    then
      foeStatusIcon = true
    end
  end
  Assert.isTrue(foeStatusIcon, "a supported foe condition selects native status component tiles")
  for _, entry in ipairs(first.text.draws) do
    Assert.isNil(entry.content:match("%d+/%d+"), "native doubles do not show numeric current/max HP")
    Assert.isFalse(entry.content == "8000" or entry.content == "8100", "native doubles do not show player EXP")
  end

  for _, battler in ipairs(view.battlers) do
    if battler.combatant == 5 then
      battler.hp = 1
    end
  end
  local changed = drawNativePane("detail", view, nil, {})
  local changedTiles = tilesByOrigin(changed)
  Assert.deepEqual(changedTiles["103"].tiles, { 21 }, "only the changed ally bar follows its new HP")
  for key, row in pairs(firstTiles) do
    if key ~= "103" then
      Assert.deepEqual(changedTiles[key].tiles, row.tiles, "row " .. key .. " retains its independent tiles")
      Assert.equal(changedTiles[key].x, row.x, "row " .. key .. " retains its mapped origin")
    end
  end
end

function T.doubled_player_health_box_switches_between_native_gauge_and_number_cells()
  local view = doublesDetailView()
  view.battlers[2].healthBoxMode = "numbers"
  local drawn = drawNativePane("detail", view, nil, {})
  local section = battleManifest().hud.doubles.playerLeft
  local leftGaugeTiles = {}
  local leftModeTiles = {}
  for _, entry in ipairs(drawsOf(drawn.graphics, "hud:player-left")) do
    if type(entry.quad) == "table" and entry.quad.w == 8 and entry.quad.h == 8 then
      local tile = math.floor(entry.quad.x / 8)
      if entry.y == 103 and entry.x >= 176 and entry.x < 256 and tile < section.digitBase then
        if tile < 128 then
          leftGaugeTiles[#leftGaugeTiles + 1] = tile
        else
          leftModeTiles[#leftModeTiles + 1] = tile
        end
      end
    end
  end
  Assert.deepEqual(leftGaugeTiles, {}, "number mode does not keep drawing the health gauge row")
  -- Number mode prints " 40" and "40" as printer digit tiles.
  local fours = 0
  for _, entry in ipairs(drawn.graphics.draws) do
    if entry.quad ~= nil and entry.quad.x == (section.digitBase + 4) * 8 then
      fours = fours + 1
    end
  end
  Assert.isTrue(fours >= 2, "number mode prints the current and maximum HP as printer digits")
  table.sort(leftModeTiles)
  Assert.deepEqual(leftModeTiles, { 197, 198, 199 }, "number mode patches the three native source cell components")

  local partnerTiles = {}
  for _, entry in ipairs(drawsOf(drawn.graphics, "hud:player-right")) do
    if isBarTile("hud:player-right", entry) then
      partnerTiles[#partnerTiles + 1] = math.floor(entry.quad.x / 8) - COMPONENT_BASE
    end
  end
  table.sort(partnerTiles)
  Assert.deepEqual(partnerTiles, { 10, 10, 10, 10, 10, 10 }, "the unrelated partner remains in native gauge mode")
end

function T.doubled_enemy_caught_markers_follow_wild_and_trainer_visibility()
  local function drawnFor(battleKind)
    local view = doublesDetailView({ battleKind = battleKind })
    for _, battler in ipairs(view.battlers) do
      if battler.side == 2 then
        battler.caught = true
      end
    end
    return drawNativePane("detail", view, nil, {})
  end
  local wild = drawnFor("wild")
  local trainer = drawnFor("trainer")
  local function hasCaughtMark(drawn)
    for _, art in ipairs({ "hud:enemy-left", "hud:enemy-right" }) do
      for _, entry in ipairs(drawsOf(drawn.graphics, art)) do
        if type(entry.quad) == "table" and entry.quad.x == 187 * 8 then
          return true
        end
      end
    end
    return false
  end
  Assert.isTrue(hasCaughtMark(wild), "double wild foes display the native caught marker")
  Assert.isFalse(hasCaughtMark(trainer), "double trainer foes suppress the native caught marker")
  Assert.isTrue(hasCaughtMark(drawnFor("bug-contest")), "contest foes display the native caught marker")
end

-- Multi-actor decisions name the acting battler above the interaction
-- menu, fitted to its 44-pixel label; a single-actor decision names
-- nobody there.
function T.interaction_menu_names_the_acting_battler_in_multi_actor_decisions()
  for _, total in ipairs({ 1, 2 }) do
    local view = doublesDetailView({
      actor = { combatant = 11, index = 2, total = total },
      commands = nativeView().commands,
    })
    local drawn = drawNativePane("interaction", view, "command", {})
    local named = false
    for _, entry in ipairs(drawn.text.draws) do
      if entry.content == "ALLY-" and entry.x == 128 and entry.y == 8 then
        named = true
      end
    end
    Assert.equal(named, total > 1, "the menu names the acting battler only in multi-actor decisions")
  end
end

-- A single battle keeps its established anchors while its lead hides
-- mid-switch: the visible foe never slides onto a doubles row before
-- the replacement reveals.
function T.hidden_singles_lead_keeps_singles_anchors_mid_switch()
  local hidden = nativeView({
    battlers = {
      {
        combatant = 1,
        side = 1,
        position = 1,
        activation = 11,
        active = true,
        visible = false,
        name = "LEAD",
        level = 9,
        hp = 30,
        maxHp = 30,
        exp = 120,
        condition = nil,
        portraitSelector = "EEVEE/f0/male/plain/back",
        shakeDx = 0,
      },
      {
        combatant = 2,
        side = 2,
        position = 2,
        activation = 12,
        active = true,
        visible = true,
        name = "FOE",
        level = 3,
        hp = 12,
        maxHp = 12,
        exp = nil,
        condition = nil,
        portraitSelector = "EEVEE/f0/male/plain/front",
        shakeDx = 0,
      },
    },
  })
  local drawn = drawNativePane("detail", hidden, nil, {})
  local foe = pictureRecordsOf(drawn.pictures, "mon:EEVEE/f0/male/plain/front")
  Assert.equal(#foe, 1, "the visible foe still draws exactly once")
  Assert.equal(foe[1].centerX, 192, "the foe keeps its native column mid-switch")
  Assert.equal(foe[1].centerY, 50, "the foe keeps its native row mid-switch")
  Assert.equal(#pictureRecordsOf(drawn.pictures, "mon:EEVEE/f0/male/plain/back"), 0, "the hidden lead draws nothing")
  Assert.equal(#drawsOf(drawn.graphics, "hud:enemy-left"), 0, "no doubles strip draws in a single battle")
  Assert.equal(#drawsOf(drawn.graphics, "hud:player-left"), 0, "no doubles strip draws in a single battle")
  Assert.isTrue(#drawsOf(drawn.graphics, "hud:enemy") > 0, "the singles foe strip still draws")
end

-- A doubles survivor keeps its canonical row while its partner hides
-- mid-transition: the remaining slot never reindexes onto the hidden
-- neighbor's row.
function T.doubles_survivor_keeps_its_row_while_partner_hides()
  local gapped = doublesDetailView()
  for _, battler in ipairs(gapped.battlers) do
    if battler.combatant == 8 then
      battler.visible = false
    end
  end
  local drawn = drawNativePane("detail", gapped, nil, {})
  local survivor = pictureRecordsOf(drawn.pictures, "mon:PICHU/f0/male/plain/front")
  Assert.equal(#survivor, 1, "the surviving foe still draws exactly once")
  Assert.equal(survivor[1].centerX, 176, "the survivor keeps its right column while its partner hides")
  Assert.equal(survivor[1].centerY, 42, "the survivor keeps its right row while its partner hides")
  local hidden = pictureRecordsOf(drawn.pictures, "mon:BIDOOF/f0/male/plain/front")
  Assert.equal(#hidden, 0, "the hidden partner draws nothing")
  local allyLeft = pictureRecordsOf(drawn.pictures, "mon:STARLY/f0/male/plain/back")
  Assert.equal(#allyLeft, 1, "the undisturbed ally still draws exactly once")
  Assert.equal(allyLeft[1].centerX, 40, "the undisturbed ally keeps its settled column")
  Assert.equal(allyLeft[1].centerY, 112, "the undisturbed ally keeps its settled row")
end

-- The wild foe encounter slide rides the snapshot into the renderer:
-- the scene pose must add to the travel offset, never replace it.
---@param rig table live screen rig under test driving
---@param mode string awaited controller mode under test driving
local function pumpUntil(rig, mode)
  for _ = 1, 200 do
    rig.pump(1)
    if rig.screen:status().mode == mode then
      return
    end
  end
  error("the battle screen never reached " .. mode, 0)
end

function T.wild_foe_slide_offset_survives_scene_enrichment()
  local rig = openRig({})
  pumpUntil(rig, "intro")
  local function foeOffset()
    for _, battler in ipairs(rig.screen:_snapshot().battlers) do
      if battler.side == 2 then
        return battler.pictureXOffset
      end
    end
    error("the wild foe stays installed through its slide", 0)
  end
  -- The idle animation pose rides on top of travel, so the snapshot
  -- starts offscreen and moves right instead of matching the raw
  -- timeline offset exactly.
  local start = foeOffset()
  Assert.isTrue(type(start) == "number" and start < -200, "the wild foe starts offscreen")
  rig.pump(38)
  local traveled = foeOffset()
  Assert.isTrue(type(traveled) == "number" and traveled > start + 40, "the wild foe slides right off its start")
  Assert.isTrue(type(traveled) == "number" and traveled <= 8, "the wild foe never overshoots its settled position")
  rig.screen:dispose()
  rig.battle:dispose()
end

-- The lower command menu stays hidden until command input opens: it
-- must not paint behind the intro and then flicker through its reveal.
-- Proved at the renderer level in battle_scene_composition_test, which
-- owns the interaction pane contracts with full manifest views. The
-- source slide geometry (offscreen BG wipe, bottom strip, input gate)
-- is pinned cheaply by battle_screen_timeline_test's
-- native_menu_reveal_frames_and_input_gate_follow_source_ticks, so no
-- runtime-driven duplicate lives here.

-- The first actionable command waits for every selectable move's effect,
-- including its named sound sources, through a real runtime request and
-- ordinary keyboard and pointer input. The struck move's resources stay
-- held across the delivery that spends its last PP until that occurrence
-- has played; afterwards the next command awaits only the current roots.
function T.predicted_effects_gate_the_real_command_and_survive_the_spending_delivery()
  local EffectStagingFixture = require("tests.support.EffectStagingFixture")
  local launchId = "launch-screen-predicted-command"
  local staging = EffectStagingFixture.new({ launchId = launchId })
  local textureBytes = EffectStagingFixture.rgba(2, 2)
  local function stage(key, withTexture)
    local path = "effects/" .. key .. ".lua"
    local record = EffectStagingFixture.effectRecord(key, {
      { key = key .. ":spark", kind = "texture", payload = path, contentIdentity = string.rep("ab", 20) },
    })
    record.program = {
      entry = "main",
      instructions = { { op = "play-sound", sound = "SEQ_SE_PROBE_" .. key } },
      subprograms = {},
      taskKinds = {},
    }
    staging:stageEffect(
      key,
      record,
      withTexture and { [path] = { width = 2, height = 2, rgba8888 = textureBytes } } or {}
    )
  end
  stage("TACKLE", true)
  stage("QUICK_ATTACK", false)
  staging.soundBanks.SEQ_SE_PROBE_TACKLE = 3
  staging.soundBanks.SEQ_SE_PROBE_QUICK_ATTACK = 7
  staging.bankStates[7] = "pending"
  local rig = openRig({
    launchId = launchId,
    staging = staging,
    extraLeadMove = { move = "QUICK_ATTACK", pp = 1, ppUps = 0 },
  })
  function rig.audio.isEffectWaitComplete(_, _)
    return true
  end
  local awaiting = false
  for _ = 1, 600 do
    rig.pump(1)
    Assert.isTrue(
      rig.screen:status().mode ~= "failed",
      "the opening never fails: " .. tostring(rig.screen:status().error)
    )
    if
      rig.screen._pendingRequest ~= nil
      and rig.screen._timeline:settled()
      and rig.screen._assets:state() == "ready"
    then
      awaiting = true
      break
    end
  end
  Assert.isTrue(awaiting, "the opening settles with the runtime's real action request delivered")
  local function attemptCommand()
    rig.screen:input({ { type = "confirm" } })
    rig.screen:input({ { type = "pointer_down", pointerId = "touch:early", x = 128, y = 275 } })
    rig.screen:input({ { type = "pointer_up", pointerId = "touch:early", x = 128, y = 275 } })
    rig.screen:input({ { type = "confirm" } })
    rig.pump(10)
    Assert.isTrue(rig.screen:status().mode ~= "command", "no command is exposed while a selectable effect stages")
    Assert.isTrue(rig.screen:status().mode ~= "moves", "no move list opens while a selectable effect stages")
    Assert.isNil(rig.screen:status().request, "the pending request is not yet an actionable decision")
    Assert.equal(#rig.submits, 0, "no choice seals before the predicted effects are usable")
  end
  attemptCommand()
  Assert.isNil(staging.refcounts["QUICK_ATTACK:spark"], "the unstaged texture is not yet borrowed")
  staging.staged.QUICK_ATTACK.payloads["effects/QUICK_ATTACK.lua"] = { width = 2, height = 2, rgba8888 = textureBytes }
  attemptCommand()
  Assert.equal(staging.refcounts["QUICK_ATTACK:spark"], 1, "the prediction holds the staged texture")
  Assert.equal(staging.uploads, 2, "each predicted texture uploads once")
  staging.bankStates[7] = "ready"
  driveToMode(rig, "command")
  Assert.notNil(rig.screen:status().request, "the request becomes actionable once every root is usable")

  rig.screen:input({ { type = "confirm" } })
  rig.pump(1)
  Assert.equal(
    rig.screen:status().mode,
    "moves",
    "the next valid input opens the move list without an extra acknowledgement"
  )
  rig.screen:input({ { type = "navigate", direction = "right" } })
  rig.pump(1)
  rig.screen:input({ { type = "confirm" } })
  rig.pump(1)
  Assert.equal(#rig.submits, 1, "the selected move seals once")

  local admitted, minimumHeld = false, math.huge
  for _ = 1, 900 do
    rig.pump(1)
    Assert.isTrue(
      rig.screen:status().mode ~= "failed",
      "the strike never fails: " .. tostring(rig.screen:status().error)
    )
    for _, track in pairs(rig.screen._nativeHandles) do
      if track.effectKey == "QUICK_ATTACK" and track.handle ~= nil then
        admitted = true
      end
    end
    if admitted then
      break
    end
    minimumHeld = math.min(minimumHeld, staging.refcounts["QUICK_ATTACK:spark"] or 0)
  end
  Assert.isTrue(admitted, "the spent move's occurrence admits through ordinary cue routing")
  Assert.equal(minimumHeld, 1, "the spending delivery never returns the texture before its occurrence admits")
  Assert.isNil(staging.drops["QUICK_ATTACK:spark"], "the struck texture is never freed underneath its occurrence")
  Assert.equal(staging.uploads, 2, "the occurrence borrows the held texture instead of uploading again")

  driveToMode(rig, "command")
  local voiced = false
  for _, name in ipairs(rig.audio.plays) do
    voiced = voiced or name == "SEQ_SE_PROBE_QUICK_ATTACK"
  end
  Assert.isTrue(voiced, "the occurrence plays its named sound at its source instruction")
  Assert.equal(staging.refcounts["QUICK_ATTACK:spark"], 0, "the dropped root returns once its delivery has played")
  Assert.equal(staging.drops["QUICK_ATTACK:spark"], 1, "the dropped root's texture frees exactly once")
  local releasedScratchBank = false
  for _, bankId in ipairs(staging.bankReleases) do
    releasedScratchBank = releasedScratchBank or bankId == 7
  end
  Assert.isTrue(releasedScratchBank, "the dropped root's sound bank interest returns")
  Assert.equal(staging.refcounts["TACKLE:spark"], 1, "the still-selectable root keeps its hold")
  rig.screen:dispose()
  rig.battle:dispose()
  Assert.equal(staging.refcounts["TACKLE:spark"], 0, "disposal returns the remaining hold")
end

---@param rig table live screen rig under test driving
---@return table drawn handle keys from one fresh draw
local function drawnHandles(rig)
  local graphics = FakeGraphics.new({})
  rig.screen:draw({ graphics = graphics })
  local handles = {}
  for _, entry in ipairs(graphics.draws) do
    local image = entry.image
    if type(image) == "table" and type(image.handle) == "string" then
      handles[#handles + 1] = image.handle
    end
  end
  return handles
end

---@param handles string[] drawn handle keys
---@param pattern string Lua pattern naming one expected drawable
---@return boolean drawn
local function drewMatching(handles, pattern)
  for _, handle in ipairs(handles) do
    if handle:match(pattern) ~= nil then
      return true
    end
  end
  return false
end

-- Pumps a real runtime until its first ordinary action request is pending
-- behind a settled opening.
---@param rig table live screen rig under test driving
local function pumpToPendingCommand(rig)
  for _ = 1, 600 do
    rig.pump(1)
    Assert.isTrue(
      rig.screen:status().mode ~= "failed",
      "the opening never fails: " .. tostring(rig.screen:status().error)
    )
    if rig.screen._pendingRequest ~= nil and rig.screen._timeline:settled() then
      return
    end
  end
  error("the runtime never delivered its first action request", 0)
end

-- The first actionable command waits for the art its ordinary entry
-- points paint first: the Fight list under the selected scene
-- background with each slot's move button, the Bag's opening pocket page
-- and its visible face, the icons the voluntary party list paints, and the
-- index mask a pulsing screen paints beside (that screen waits meanwhile).
-- Launch readiness and the deeper party pages stay on their own eager
-- path; each entry opens fully drawn once the command is offered.
function T.first_command_waits_for_its_entry_art_and_draws_it_when_opened()
  local manifest = battleManifest()
  -- The pulsing backdrop plane draws through the opening as well.
  manifest.menus.command.screens[1].plane = 2
  manifest.menus.command.screens[1].pulse = true
  manifest.menus.moves.screens[1].moveButtons = {
    { x = 0, y = 24 },
    { x = 128, y = 24 },
    { x = 0, y = 88 },
    { x = 128, y = 88 },
  }
  local icons = {}
  local partyLists = {}
  local partyRenderer = {}
  function partyRenderer.draw(_, native)
    partyLists[#partyLists + 1] = native
  end
  local rig = openRig({
    launchId = "launch-screen-entry-art",
    manifest = manifest,
    reserve = { species = "CHIKORITA", level = 5, seed = 0x44444444 },
    itemCatalog = ItemFixture.makeCatalog(),
    monIconProvider = icons,
    battleMenus = {
      party = { manifest = PartyPresentationFixture.manifest(), renderer = partyRenderer, icons = icons },
    },
  })
  -- The reserve's icon is painted only by the party list: the lead's
  -- rides the Fight command icon already.
  local partyIcon = "^battle:icon:" .. MonCache.iconSelector("CHIKORITA", 0, false):gsub("%p", "%%%0") .. ":frame:1$"
  local pending = {
    partyIcon,
    "^menu:moves:move%-button:0:normal:normal$",
    "^menu:moves:screen:1@",
    "^bag:screen:1$",
    "^bag:button:4:3:5$",
    "^menu:pulse%-mask$",
  }
  local withheld = {}
  for _, pattern in ipairs(pending) do
    withheld[pattern] = true
  end
  local function isWithheld(key)
    for pattern in pairs(withheld) do
      if key:match(pattern) ~= nil then
        return true
      end
    end
    return false
  end
  -- Icon pages follow the field provider: an icon resolves only once a
  -- demand named it, and the demand waits while a named page decodes.
  local demandedIcons = {}
  local prepare = rig.assets.prepare
  function rig.assets.prepare(demand)
    prepare(demand)
    local ready = true
    for _, iconKey in ipairs(demand.iconKeys) do
      demandedIcons[iconKey] = true
      ready = ready and not isWithheld("battle:icon:" .. iconKey .. ":frame:1")
    end
    return ready
  end
  local resolve = rig.assets.drawable
  function rig.assets.drawable(key)
    local iconKey = key:match("^battle:icon:(.+):frame:%d+$")
    if (iconKey ~= nil and not demandedIcons[iconKey]) or isWithheld(key) then
      return nil
    end
    return resolve(key)
  end
  pumpToPendingCommand(rig)
  local demand = rig.assets.prepared[#rig.assets.prepared]
  local partyPages = {}
  for _, key in ipairs(demand.partyPages) do
    partyPages[key] = true
  end
  Assert.isTrue(
    partyPages["party:page/summary"] and partyPages["party:page/check-moves"],
    "deep party pages keep their eager demand while the command waits"
  )
  for _, pattern in ipairs(pending) do
    rig.screen:input({ { type = "confirm" } })
    rig.screen:input({ { type = "pointer_down", pointerId = "touch:early", x = 128, y = 275 } })
    rig.screen:input({ { type = "pointer_up", pointerId = "touch:early", x = 128, y = 275 } })
    rig.pump(10)
    Assert.isTrue(rig.screen:status().mode ~= "command", "no command is offered while " .. pattern .. " decodes")
    Assert.isNil(rig.screen:status().request, "the pending request is not yet actionable: " .. pattern)
    Assert.equal(#rig.submits, 0, "no choice seals before the entry art resolves")
    Assert.isFalse(
      drewMatching(drawnHandles(rig), "^menu:command:screen:1@"),
      "the pulsing backdrop waits for its pending mask instead of faulting"
    )
    withheld[pattern] = nil
    if pattern == partyIcon then
      rig.pump(1)
      Assert.equal(rig.screen._assets:state(), "ready", "launch readiness never waits for menu or bag entry art")
    end
  end
  local backdrop = drawnHandles(rig)
  Assert.isTrue(drewMatching(backdrop, "^menu:command:screen:1@"), "the resolved mask releases the pulsing backdrop")
  Assert.isTrue(drewMatching(backdrop, "^menu:pulse%-mask$"), "the pulsing backdrop draws its tinted mask")
  driveToMode(rig, "command")

  rig.screen:input({ { type = "confirm" } })
  rig.pump(1)
  Assert.equal(rig.screen:status().mode, "moves", "the offered Fight opens its move list")
  local fight = drawnHandles(rig)
  Assert.isTrue(drewMatching(fight, "^menu:moves:screen:1@"), "Fight draws its selected-background screen")
  Assert.isTrue(
    drewMatching(fight, "^menu:moves:move%-button:0:normal:normal$"),
    "Fight draws the slot's typed move button"
  )
  rig.screen:input({ { type = "cancel" } })
  rig.pump(1)
  Assert.equal(rig.screen:status().mode, "command", "cancel returns to the command")

  rig.screen:input({ { type = "navigate", direction = "down" } })
  rig.pump(1)
  rig.screen:input({ { type = "confirm" } })
  rig.pump(1)
  Assert.equal(rig.screen:status().mode, "child", "the offered Bag opens its child")
  local bag = drawnHandles(rig)
  Assert.isTrue(drewMatching(bag, "^bag:screen:1$"), "the Bag draws its opening pocket page")
  Assert.isTrue(drewMatching(bag, "^bag:button:4:3:5$"), "the Bag draws its disabled last-used face")
  -- The first B only activates the browser's d-pad cursor (TryActivate).
  for _ = 1, 2 do
    rig.screen:input({ { type = "cancel" } })
    rig.pump(1)
  end
  driveToMode(rig, "command")

  rig.screen:input({ { type = "navigate", direction = "up" } })
  rig.pump(1)
  rig.screen:input({ { type = "navigate", direction = "right" } })
  rig.pump(1)
  rig.screen:input({ { type = "confirm" } })
  rig.pump(1)
  Assert.equal(rig.screen:status().mode, "child", "the offered party opens its list")
  drawnHandles(rig)
  Assert.isTrue(#partyLists > 0, "the party list paints on its first frame instead of waiting for its icons")
  rig.screen:dispose()
  rig.battle:dispose()
end

-- A terminal entry-art failure fails the screen closed with its cause
-- instead of holding the first command forever.
function T.first_command_entry_art_failure_fails_closed()
  local rig = openRig({ launchId = "launch-screen-entry-art-failure", itemCatalog = ItemFixture.makeCatalog() })
  local resolve = rig.assets.drawable
  function rig.assets.drawable(key)
    if key == "bag:screen:1" then
      return nil, "probe-bag-boom"
    end
    return resolve(key)
  end
  for _ = 1, 600 do
    rig.pump(1)
    if rig.screen:status().mode == "failed" then
      break
    end
  end
  local status = rig.screen:status()
  Assert.equal(status.mode, "failed", "a terminal entry-art failure fails the screen")
  Assert.isTrue(
    tostring(status.error):find("probe-bag-boom", 1, true) ~= nil,
    "the failure carries its cause: " .. tostring(status.error)
  )
  Assert.equal(#rig.submits, 0, "no choice seals over failed entry art")
  rig.screen:dispose()
  rig.battle:dispose()
end

return { tests = T }
