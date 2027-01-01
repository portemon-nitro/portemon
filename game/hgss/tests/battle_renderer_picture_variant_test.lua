-- Renderer ownership for managed battler-sprite copies and the
-- ChangeBattlerPic picture variant: a bound copy resolves the
-- creation-time portrait selector's first frame instead of the live
-- battler texture, so later frame, palette, selector, or visibility
-- mutations move only the source-defined follow transform; and the
-- attacker layout selector mirrors the picture for the opposite-facing
-- mode while the restore returns the base. All fixtures are synthetic
-- with recording doubles; the real battle renderer carries the drawing.

local Assert = require("tests.support.Assert")
local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")
local CompositionFrameDrain = require("tests.support.CompositionFrameDrain")
local FakeGraphics = require("tests.support.FakeGraphics")
local ManifestFixture = require("tests.support.BattlePresentationManifestFixture")

local T = {}

local FROZEN_SELECTOR = "LEAD/0/male/plain/back"
local OTHER_SELECTOR = "FOE/9/male/plain/front"

local function stagedDrawable(key)
  local image = { handle = key, width = 80, height = 80 }
  function image:getWidth()
    return image.width
  end
  function image:getHeight()
    return image.height
  end
  function image:getDimensions()
    return image.width, image.height
  end
  function image:setFilter() end
  return image
end

---@param handle string staged image identity behind the frozen frame
---@return table<string, unknown> indexed portrait cell behind the frame
local function portraitCell(handle)
  return stagedDrawable(handle)
end

---@param overrides table? battler fields replacing the healthy defaults
---@return table displayed battler facts for renderer draws
local function battler(overrides)
  local record = {
    combatant = 1,
    activation = 1,
    side = 1,
    hp = 30,
    maxHp = 30,
    visible = true,
    active = true,
    name = "LEAD",
    level = 9,
    portraitSelector = FROZEN_SELECTOR,
    pictureFrame = 0,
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

local function foeBattler()
  return battler({
    combatant = 2,
    activation = 2,
    side = 2,
    name = "FOE",
    portraitSelector = "FOE/0/male/plain/front",
  })
end

---@param section table<string, unknown> staged HUD section behind cell sourcing
---@param y integer cell row behind the probe vectors
---@return table<string, unknown> sourced HUD section with one looping cell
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

---@param battlers table<string, unknown>[] displayed battlers behind the draw
---@param effectInstances table<string, unknown>[] transient effect instances behind the draw
---@return table internal semantic snapshot for renderer draws
local function snapshot(battlers, effectInstances)
  local manifest = ManifestFixture.manifest()
  local doubles = {
    playerLeft = sourceCell(manifest.hud.doubles.playerLeft, -32),
    playerRight = sourceCell(manifest.hud.doubles.playerRight, -32),
    enemyLeft = sourceCell(manifest.hud.doubles.enemyLeft, -28),
    enemyRight = sourceCell(manifest.hud.doubles.enemyRight, -28),
  }
  return {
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
    battlers = battlers,
    commands = {},
    moves = {},
    ownBalls = { 0, 0, 0, 0, 0, 0 },
    foeBalls = { 1, 0, 0, 0, 0, 0 },
    arrowFrame = 0,
    effectInstances = effectInstances,
    childIntent = nil,
  }
end

---@param graphics table fake drawing API
---@param opts table? test image records behind the draw
---@return fun(self: table, drawGraphics: table, frame: table): table picture-layer handle
local function pictureRenderer(graphics, opts)
  return function(_, drawGraphics, frame)
    local primitives = assert(frame.primitives, "production renders its typed composition frame")
    graphics.pictureItems = primitives
    if opts ~= nil then
      opts.pictureItems = primitives
      opts.objects = frame.objects
      opts.mosaic = frame.mosaic
      opts.planes = frame.planes
      opts.scanlines = frame.scanlines
      opts.scanlineLayer = frame.scanlineLayer
    end
    CompositionFrameDrain.drain(drawGraphics, frame)
    for _, primitive in ipairs(primitives) do
      local handle = primitive.image or primitive.material
      local image = type(handle) == "table" and (handle.image or handle) or handle
      drawGraphics.draw(image, nil, 0, 0)
    end
    return { handle = "picture-depth-layer" }
  end
end

---@param view table internal semantic snapshot under drawing
---@param opts table? frame overrides and recorded output
---@return table graphics behind one detail draw
local function drawnDetail(view, opts)
  opts = opts or {}
  local graphics = FakeGraphics.new({})
  local frozenFrames = opts.frozenFrames
  local resources = {
    graphics = graphics,
    text = {
      drawText = function() end,
      measure = function()
        return { width = 0, height = 0 }
      end,
    },
    windows = {
      background = { 0, 0, 0, 1 },
      drawWindow = function() end,
      drawApplicationFrame = function() end,
    },
    doublesHud = {},
    assets = {
      drawable = function(_, key)
        if key == "mon:" .. FROZEN_SELECTOR and frozenFrames ~= nil then
          return { frames = frozenFrames }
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
  BattleRenderer.drawPane(resources, view, "detail", {})
  return graphics
end

---@param items table<string, unknown>[] composed frame primitives under filtering
---@return table<string, unknown>[] battler picture primitives in submission order
local function battlerPictures(items)
  local found = {}
  for _, primitive in ipairs(items or {}) do
    if primitive.kind == "picture" then
      found[#found + 1] = primitive
    end
  end
  return found
end

---@param items table<string, unknown>[] composed frame primitives under filtering
---@param handle string staged image identity under matching
---@return table<string, unknown>[] battler pictures sampling the staged image
local function picturesOf(items, handle)
  local found = {}
  for _, primitive in ipairs(battlerPictures(items)) do
    local image = primitive.image
    local staged = type(image) == "table" and (image.image or image) or image
    if type(staged) == "table" and staged.handle == handle then
      found[#found + 1] = primitive
    end
  end
  return found
end

---@param graphics table recording graphics boundary of one detail draw
---@param handle string staged image identity under matching
---@return table<string, unknown>[] OBJ fragment draws sampling the staged image
local function copyDrawsOf(graphics, handle)
  local found = {}
  for _, record in ipairs(graphics.draws or {}) do
    local image = record.image
    -- OBJ fragments draw a quad; the suite's own primitive replay draws the
    -- same staged image with plain placement and must not be counted.
    if type(image) == "table" and image.handle == handle and record.quad ~= nil then
      found[#found + 1] = record
    end
  end
  return found
end

---@param activation table<string, unknown> source activation behind the slot
---@param follow boolean source follow flag behind the slot
---@return table<string, unknown> bound battler-sprite slot instance
local function copyInstance(activation, follow)
  return {
    picture = {
      spriteSlot = 0,
      battlerActivation = { combatant = activation.combatant, activation = activation.activation },
      follow = follow,
      sourceChar = string.rep("c", 3200),
      sourcePalette = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 },
      frozenSelector = FROZEN_SELECTOR,
    },
  }
end

function T.bound_copies_resolve_the_frozen_first_frame()
  local frozenFrames = { portraitCell("frozen-frame-0"), portraitCell("frozen-frame-1") }
  local player = battler({ activation = 1 })
  local view = snapshot({ player, foeBattler() }, { copyInstance(player, true) })
  local graphics = drawnDetail(view, { frozenFrames = frozenFrames })
  Assert.equal(#picturesOf(graphics.pictureItems, "frozen-frame-0"), 1, "the live picture keeps the frozen first frame")
  Assert.equal(#copyDrawsOf(graphics, "frozen-frame-0"), 1, "the copy draws the frozen first frame as an OBJ")
end

function T.bound_copies_ignore_later_live_mutations_but_follow_the_transform()
  local frozenFrames = { portraitCell("frozen-frame-0"), portraitCell("frozen-frame-1") }
  local player = battler({ activation = 1 })
  local view = snapshot({ player, foeBattler() }, { copyInstance(player, true) })
  local before = drawnDetail(view, { frozenFrames = frozenFrames })
  local baseCopyX = assert(copyDrawsOf(before, "frozen-frame-0")[1], "the copy draws before the mutation").x
  -- The live battler changes frame, portrait, tint, and position: the
  -- copy keeps the frozen first frame while its center follows live.
  player.portraitSelector = OTHER_SELECTOR
  player.pictureFrame = 1
  player.pictureTint = { r = 0, g = 0, b = 0, a = 1 }
  player.entryDx = 12
  local graphics = drawnDetail(view, { frozenFrames = frozenFrames })
  local copies = copyDrawsOf(graphics, "frozen-frame-0")
  Assert.equal(#copies, 1, "exactly the copy keeps the frozen first frame")
  local live = picturesOf(graphics.pictureItems, "mon:" .. OTHER_SELECTOR)
  Assert.equal(#live, 1, "the live battler moves to its new portrait")
  Assert.equal(#picturesOf(graphics.pictureItems, "frozen-frame-0"), 0, "no stale live picture keeps the frozen frame")
  Assert.equal(copies[1].x, baseCopyX + 12, "the follow-mode copy moves its snapshot with the live entry shift")
end

function T.bound_copies_survive_live_visibility_changes()
  local frozenFrames = { portraitCell("frozen-frame-0"), portraitCell("frozen-frame-1") }
  local player = battler({ activation = 1 })
  local view = snapshot({ player, foeBattler() }, { copyInstance(player, true) })
  player.visible = false
  local graphics = drawnDetail(view, { frozenFrames = frozenFrames })
  Assert.equal(#picturesOf(graphics.pictureItems, "frozen-frame-0"), 0, "a hidden live battler submits no picture")
  Assert.equal(#copyDrawsOf(graphics, "frozen-frame-0"), 1, "the hidden live battler keeps its copy")
end

-- CopyBattlerToBg draws the defender's first frame into the effect layer
-- (BG2) at its settled pokepic less the shadow height, or over the live
-- picture while the copy follows; ClearBattlerBg blanks only BG2, and the
-- wobble's scanline rows drive the BG2 registers.
function T.effect_layer_copy_draws_on_bg2_until_its_clear()
  local foeHandle = "mon:FOE/0/male/plain/front"
  local foe = foeBattler()
  foe.vanished = true
  foe.sourceHeight = 10
  foe.shadowHeight = 4
  foe.entryDx = 7
  local view = snapshot({ battler({ activation = 1 }), foe }, {})
  local rows = {}
  for index = 1, 192 do
    rows[index] = { x = index == 40 and 3 or 0, y = 0 }
  end
  local function drawnWith(bg2)
    view.sceneAnimation = {
      main = { planes = { bg2 = bg2 }, compositor = {} },
      scanlines = rows,
      scanlineLayer = "transition",
    }
    local opts = {}
    local graphics = drawnDetail(view, opts)
    return opts, copyDrawsOf(graphics, foeHandle)
  end
  local shown, draws = drawnWith({ picture = { combatant = 2, activation = 2 }, follow = false, cleared = false })
  Assert.notNil(shown.planes.transition, "the bound copy paints the effect layer")
  Assert.notNil(shown.planes.battlefield, "the battlefield keeps its own layer")
  Assert.equal(#draws, 1, "the copy draws the defender's first frame once")
  Assert.equal(draws[1].x, 192 - 40, "the copy sits over the settled pokepic, not the live entry shift")
  Assert.equal(draws[1].y, 50 + 10 - 4 - 40, "the copy rises by the pokepic shadow height")
  Assert.equal(shown.scanlineLayer, "transition", "the wobble rows drive the effect layer")
  Assert.equal(shown.scanlines[40].x, 3, "the published rows reach the frame")

  local _, followed = drawnWith({ picture = { combatant = 2, activation = 2 }, follow = true, cleared = false })
  Assert.equal(followed[1].x, 192 - 40 + 7, "a following copy rides the live picture")

  local cleared, blank = drawnWith({ picture = { combatant = 2, activation = 2 }, follow = false, cleared = true })
  Assert.isNil(cleared.planes.transition, "the clear blanks the effect layer")
  Assert.notNil(cleared.planes.battlefield, "the clear never touches the battlefield layer")
  Assert.equal(#blank, 0, "the cleared copy draws nothing")

  local staged, battlefieldDraws = drawnWith({ source = "battlefield", cleared = false })
  Assert.notNil(staged.planes.transition, "a battlefield-bound BG2 paints the effect layer")
  Assert.notNil(staged.planes.battlefield, "the battlefield keeps its own layer")
  Assert.equal(staged.planes.transition.draw, staged.planes.battlefield.draw, "BG2 replays the battlefield plane")
  Assert.equal(#battlefieldDraws, 0, "a battlefield-bound BG2 draws no battler copy")
end

-- A bound BG2 layer whose source left the live sides (withdrawn or
-- fainted, still displayed) still resolves its copy, exactly like a
-- managed sprite copy; a bound layer naming a battler the scene never
-- presents, or one without a portrait selector, fails loudly instead
-- of silently painting nothing.
function T.effect_layer_copy_requires_its_bound_source()
  local function drawnWith(foe, bg2)
    local view = snapshot({ battler({ activation = 1 }), foe }, {})
    view.sceneAnimation = { main = { planes = { bg2 = bg2 }, compositor = {} } }
    return drawnDetail(view, {})
  end
  local withdrawn = foeBattler()
  withdrawn.active = false
  withdrawn.visible = false
  local graphics =
    drawnWith(withdrawn, { picture = { combatant = 2, activation = 2 }, follow = false, cleared = false })
  Assert.equal(
    #copyDrawsOf(graphics, "mon:FOE/0/male/plain/front"),
    1,
    "a withdrawn source still supplies its bound BG2 copy"
  )
  local absent = Assert.throws(function()
    drawnWith(foeBattler(), { picture = { combatant = 99, activation = 99 }, follow = false, cleared = false })
  end, "a bound BG2 layer naming an absent battler fails")
  Assert.isTrue(tostring(absent):find("99:99", 1, true) ~= nil, "the BG2 failure names the unresolved battler")
  local selectorless = foeBattler()
  selectorless.portraitSelector = nil
  local noSelector = Assert.throws(function()
    drawnWith(selectorless, { picture = { combatant = 2, activation = 2 }, follow = false, cleared = false })
  end, "a bound BG2 layer without a portrait selector fails")
  Assert.isTrue(tostring(noSelector):find("portrait", 1, true) ~= nil, "the BG2 failure names the missing selector")
end

-- An object-window silhouette naming a battler the scene never
-- presents fails loudly; a battler whose picture is legitimately not
-- submitted (hidden) keeps the silhouette legitimately absent.
function T.object_window_silhouette_requires_its_battler()
  local function drawnWith(player)
    local view = snapshot({ player, foeBattler() }, {})
    view.sceneAnimation = { objWindowSilhouette = { combatant = 1, activation = 1 } }
    local opts = {}
    drawnDetail(view, opts)
    return opts
  end
  local hidden = battler({ activation = 1 })
  hidden.visible = false
  local hiddenOpts = drawnWith(hidden)
  for _, fragment in ipairs(hiddenOpts.objects or {}) do
    Assert.isTrue(fragment.oamMode ~= "object-window", "a hidden battler submits no window coverage")
  end
  local absent = snapshot({ foeBattler() }, {})
  absent.sceneAnimation = { objWindowSilhouette = { combatant = 1, activation = 1 } }
  local err = Assert.throws(function()
    drawnDetail(absent, {})
  end, "a silhouette naming an absent battler fails")
  Assert.isTrue(tostring(err):find("1:1", 1, true) ~= nil, "the silhouette failure names the unresolved battler")
end

-- A bound BG2 layer over a substituted battler stays legitimately
-- blank: the substitute owns no portrait to copy, so no copy draws
-- and nothing fails -- unlike an unresolved bound source, which
-- errors above.
function T.effect_layer_copy_stays_blank_behind_a_substitute()
  local substituted = foeBattler()
  substituted.substitute = true
  local view = snapshot({ battler({ activation = 1 }), substituted }, {})
  view.sceneAnimation = {
    main = {
      planes = {
        bg2 = { picture = { combatant = 2, activation = 2 }, follow = false, cleared = false },
      },
      compositor = {},
    },
  }
  local graphics = drawnDetail(view, {})
  Assert.equal(#copyDrawsOf(graphics, "mon:FOE/0/male/plain/front"), 0, "a substituted source submits no BG2 copy")
end

-- Doubles with both player slots occupied by live battlers plus a
-- withdrawn bound source from the first slot: the source keeps its
-- original claimed row (its slot position resolves inside the live
-- claimed order) instead of being reallocated a third live slot,
-- and its BG2 copy still draws.
function T.doubles_withdrawn_bound_source_keeps_its_row()
  -- hudVisible stays off so the fixture need not stage doubles HUD
  -- sections; the picture rows under test are unaffected.
  local lead = battler({ combatant = 1, activation = 1, position = 0, hudVisible = false })
  local ally = battler({ combatant = 4, activation = 1, position = 1, name = "ALLY", hudVisible = false })
  local withdrawn = battler({
    combatant = 5,
    activation = 1,
    position = 0,
    active = false,
    visible = false,
    name = "OLD",
    portraitSelector = OTHER_SELECTOR,
  })
  local foe = battler({
    combatant = 2,
    activation = 2,
    side = 2,
    name = "FOE",
    portraitSelector = "FOE/0/male/plain/front",
    position = 2,
    hudVisible = false,
  })
  local view = snapshot({ lead, ally, withdrawn, foe }, {})
  view.sceneAnimation = {
    main = {
      planes = {
        bg2 = { picture = { combatant = 5, activation = 1 }, follow = false, cleared = false },
      },
      compositor = {},
    },
  }
  local graphics = drawnDetail(view, {})
  Assert.equal(
    #copyDrawsOf(graphics, "mon:" .. OTHER_SELECTOR),
    1,
    "the withdrawn doubles source still supplies its bound BG2 copy"
  )
  Assert.equal(
    #picturesOf(graphics.pictureItems, "mon:" .. FROZEN_SELECTOR),
    2,
    "both live player slots still draw their own pictures"
  )
end

function T.opposite_facing_layout_mirrors_the_attacker_picture()
  local frozenFrames = { portraitCell("frozen-frame-0"), portraitCell("frozen-frame-1") }
  local view = snapshot({ battler({ activation = 1 }), foeBattler() }, {})
  -- Submitted primitives are valid only for their own draw, so each
  -- draw's sampling window is read before the next draw.
  local function uPair(primitive)
    return { primitive.vertices[1].u, primitive.vertices[2].u }
  end
  local base = drawnDetail(view, { frozenFrames = frozenFrames })
  local basePicture = picturesOf(base.pictureItems, "frozen-frame-0")[1]
  Assert.notNil(basePicture, "the base attacker picture submits")
  local before = uPair(basePicture)
  view.battlers[1].layoutMode = 3
  local mirrored = drawnDetail(view, { frozenFrames = frozenFrames })
  local flipped = picturesOf(mirrored.pictureItems, "frozen-frame-0")[1]
  Assert.notNil(flipped, "the opposite-facing picture submits")
  local after = uPair(flipped)
  Assert.isTrue(before[1] ~= after[1] and before[2] ~= after[2], "the layout mirrors the sampled texels")
  Assert.equal(after[1], before[2], "the mirror swaps the horizontal window")
  Assert.equal(after[2], before[1], "the mirror swaps the horizontal window")
  -- The restore drops the selector back to the base picture.
  view.battlers[1].layoutMode = nil
  local restored = drawnDetail(view, { frozenFrames = frozenFrames })
  local plain = picturesOf(restored.pictureItems, "frozen-frame-0")[1]
  Assert.deepEqual(uPair(plain), before, "the restore returns the base sampling")
end

-- The substitute layout and the steady substitute flag both draw the
-- side's doll portrait in place of the mon: the player doll is the
-- back-facing member and the enemy doll the front-facing one, each
-- at the published picture height for the doll.
function T.substitute_layout_and_flag_draw_the_doll()
  local playerView = snapshot({ battler({ activation = 1 }), foeBattler() }, {})
  playerView.battlers[1].layoutMode = 2
  playerView.battlers[1].sourceHeight = 12
  local playerGraphics = drawnDetail(playerView, {})
  local playerDoll = picturesOf(playerGraphics.pictureItems, "mon:SUBSTITUTE/f0/male/plain/back")
  Assert.equal(#playerDoll, 1, "the player layout draws the back doll portrait")
  Assert.equal(playerDoll[1].centerY, 112 + 12, "the player doll sits at the slot base plus its height")
  Assert.equal(
    #picturesOf(playerGraphics.pictureItems, "mon:" .. FROZEN_SELECTOR),
    0,
    "the player layout hides the mon portrait"
  )

  local foe = foeBattler()
  foe.substitute = true
  foe.sourceHeight = 20
  local foeGraphics = drawnDetail(snapshot({ battler({ activation = 1 }), foe }, {}), {})
  local foeDoll = picturesOf(foeGraphics.pictureItems, "mon:SUBSTITUTE/f0/male/plain")
  Assert.equal(#foeDoll, 1, "a substituted foe draws the front doll portrait")
  Assert.equal(foeDoll[1].centerY, 50 + 20, "the enemy doll sits at the slot base plus its height")
  Assert.equal(
    #picturesOf(foeGraphics.pictureItems, "mon:FOE/0/male/plain/front"),
    0,
    "a substituted foe hides the mon portrait"
  )
end

function T.other_portrait_selector_reloads_the_same_facing_mon()
  -- The picture reload behind the other-mon layout writes the donor
  -- portrait selector in the attacker's own facing: the attacker
  -- picture samples that portrait unmirrored.
  local view = snapshot({ battler({ activation = 1, portraitSelector = OTHER_SELECTOR }), foeBattler() }, {})
  local graphics = drawnDetail(view, {})
  local picture = picturesOf(graphics.pictureItems, "mon:" .. OTHER_SELECTOR)[1]
  Assert.notNil(picture, "the reloaded picture submits the donor portrait")
  Assert.equal(picture.vertices[1].u, 0, "the same-facing reload keeps the base sampling")
  Assert.equal(picture.vertices[2].u, 1, "the same-facing reload keeps the base sampling")
end

-- A live (unbound) copy of an enemy rides the live picture exactly:
-- the settled center already carries the one shadow-height lift, so
-- the clone keeps no second lift of its own. Row Y 50 with source
-- height 10 and shadow height 4 puts both top edges at 16.
function T.live_copy_of_an_enemy_shares_the_live_picture_top_edge()
  local foe = foeBattler()
  foe.sourceHeight = 10
  foe.shadowHeight = 4
  local copy = {
    picture = {
      spriteSlot = 0,
      battlerActivation = { combatant = 2, activation = 2 },
      follow = false,
    },
  }
  local graphics = drawnDetail(snapshot({ battler({ activation = 1 }), foe }, { copy }), {})
  local draws = copyDrawsOf(graphics, "mon:FOE/0/male/plain/front")
  Assert.equal(#draws, 1, "the live enemy copy draws once")
  Assert.equal(draws[1].y, 50 + 10 - 4 - 40, "the live copy top edge matches the live picture top edge")
end

-- A per-copy native scale widens the drawn copy rectangle about its
-- center: the frozen portrait keeps its pixels, only the copy quad
-- grows (512/256 horizontally) and shrinks (128/256 vertically).
function T.scaled_copy_draws_at_its_native_scale()
  local foe = foeBattler()
  local copy = {
    picture = {
      spriteSlot = 0,
      battlerActivation = { combatant = 2, activation = 2 },
      follow = false,
      spriteScaleX = 512,
      spriteScaleY = 128,
    },
  }
  local opts = {}
  drawnDetail(snapshot({ battler({ activation = 1 }), foe }, { copy }), opts)
  local fragment = nil
  for _, candidate in ipairs(opts.objects or {}) do
    if candidate.art ~= nil and candidate.art.handle == "mon:FOE/0/male/plain/front" then
      fragment = candidate
    end
  end
  Assert.notNil(fragment, "the scaled copy submits an OBJ fragment")
  Assert.equal(fragment.width, 160, "the copy quad doubles at native scale 512")
  Assert.equal(fragment.height, 40, "the copy quad halves at native scale 128")
end

function T.weather_form_mosaic_is_attached_to_the_selected_picture()
  local opts = {}
  local view = snapshot({ battler({ mosaicSize = 9 }), foeBattler() }, {})
  drawnDetail(view, opts)
  local picture = picturesOf(opts.pictureItems, "mon:" .. FROZEN_SELECTOR)[1]
  Assert.notNil(picture, "the transforming battler remains a submitted Pokepic")
  Assert.equal(picture.mosaicSize, 9, "the mosaic block travels with its own Pokepic material")
  Assert.deepEqual(picture.mosaicOrigin, { 0, 0 }, "mosaic sampling begins at the selected picture frame")
  Assert.deepEqual(picture.imageSize, { 80, 80 }, "the shader receives the staged portrait dimensions")
  Assert.isNil(opts.mosaic, "the transforming sprite does not mosaic the whole battle scene")
end

function T.palette_faded_copies_keep_their_obj_layer()
  -- A copy that inherits a live palette fade keeps the native OBJ layer:
  -- the fade rides its own draw instead of falling back to the
  -- depth-tested picture path, so a nearer effect plane cannot erase it.
  local player = battler({
    activation = 1,
    paletteFade = { applied = true, targetColor = 0x7FFF, intensity = 16 },
  })
  local copy = { picture = { spriteSlot = 0, battlerActivation = { combatant = 1, activation = 1 }, follow = false } }
  local opts = {}
  local view = snapshot({ player, foeBattler() }, { copy })
  local graphics = drawnDetail(view, opts)
  Assert.equal(
    #picturesOf(opts.pictureItems, "mon:" .. FROZEN_SELECTOR),
    1,
    "the live picture keeps the depth-tested path"
  )
  local copyDraws = copyDrawsOf(graphics, "mon:" .. FROZEN_SELECTOR)
  Assert.equal(#copyDraws, 1, "the faded copy still draws as an OBJ fragment")
  local faded = false
  for _, shader in ipairs(graphics.shaders) do
    for _, send in ipairs(shader.sends) do
      if send.name == "u_fadeCoefficient" and send.value == 16 then
        faded = true
      end
    end
  end
  Assert.isTrue(faded, "the copy draw applies the source palette blend")
end

function T.script_created_sprite_rides_the_obj_layer_at_its_priority()
  -- A picture carrying an OAM priority (a script-created sprite band)
  -- submits as an OBJ fragment at that priority instead of a depth
  -- tested picture primitive, even while rotated a quarter turn.
  local effect = {
    picture = {
      assetKey = "probe/sprite",
      selector = "probe/sprite-1/cell-0/band-0/obj-1",
      centerX = 80,
      centerY = 60,
      zCenter = 0,
      width = 16,
      height = 8,
      alpha = 1,
      rotationZ = 0x4000,
      paletteOffset = 16,
      scaleX = 1,
      scaleY = 1,
      oamPriority = 3,
      oamMode = "translucent",
    },
  }
  local opts = {}
  drawnDetail(snapshot({ battler({ activation = 1 }), foeBattler() }, { effect }), opts)
  local fragment = nil
  for _, candidate in ipairs(opts.objects or {}) do
    if candidate.art ~= nil and candidate.art.handle == "probe/sprite" then
      fragment = candidate
    end
  end
  Assert.notNil(fragment, "the script-created sprite submits an OBJ fragment")
  Assert.equal(fragment.objPriority, 3, "the fragment keeps the authored OAM priority")
  Assert.equal(fragment.oamMode, "translucent", "the fragment keeps its translucent mode")
  Assert.equal(fragment.centerX, 80, "the rotated band turns about its own center")
  Assert.isTrue(fragment.rotation ~= 0, "the quarter-turn rotation reaches the fragment draw")
  for _, primitive in ipairs(opts.pictureItems or {}) do
    Assert.isTrue(primitive.kind ~= "effect", "no effect primitive reaches the 3D picture pass")
  end
end

function T.sprite_copies_order_by_native_draw_priority_on_their_oam_layer()
  -- ManagedSprite_SetDrawPriority reorders the battler sprite list, never
  -- the OAM priority: every copy keeps the template's OAM priority 1, a
  -- lower draw priority wins, and creation order breaks ties.
  local player = battler({ activation = 1 })
  local foe = foeBattler()
  local function copiesOf(firstPriority, secondPriority)
    local first = copyInstance(player, true)
    first.drawPriority = firstPriority
    local second = copyInstance(foe, true)
    second.picture.spriteSlot = 1
    second.picture.frozenSelector = "FOE/0/male/plain/front"
    second.drawPriority = secondPriority
    local opts = {}
    drawnDetail(snapshot({ player, foe }, { first, second }), opts)
    local fragments = assert(opts.objects, "the detail draw publishes its ordered OBJ fragments")
    local byCombatant = {}
    for _, fragment in ipairs(fragments) do
      local picture = fragment.picture
      if type(picture) == "table" and fragment.art ~= nil then
        local handle = fragment.art.handle
        byCombatant[handle == "mon:" .. FROZEN_SELECTOR and 1 or 2] = fragment
      end
    end
    local playerCopy = assert(byCombatant[1], "the player copy draws as an OBJ fragment")
    local foeCopy = assert(byCombatant[2], "the foe copy draws as an OBJ fragment")
    Assert.equal(playerCopy.objPriority, 1, "the copy keeps the template OAM priority")
    Assert.equal(foeCopy.objPriority, 1, "the copy keeps the template OAM priority")
    return playerCopy.submissionOrder, foeCopy.submissionOrder
  end
  local playerOrder, foeOrder = copiesOf(20, 10)
  Assert.isTrue(foeOrder < playerOrder, "the lower draw priority wins over an earlier copy")
  playerOrder, foeOrder = copiesOf(nil, nil)
  Assert.isTrue(playerOrder < foeOrder, "equal draw priorities keep creation order")
  playerOrder, foeOrder = copiesOf(1, 255)
  Assert.isTrue(playerOrder < foeOrder, "the front role draws ahead of the behind role")
end

-- A managed sprite copy whose source battler left the presented set
-- (fainted and replaced while its occurrence still settles) submits
-- no copy instead of faulting the battle: the slot stays alive for
-- its owner to release, and every live picture still draws.
function T.sprite_copy_of_a_retired_source_submits_nothing()
  local lead = battler({ combatant = 1, activation = 1, position = 0, hudVisible = false })
  local ally = battler({ combatant = 4, activation = 2, position = 1, name = "ALLY", hudVisible = false })
  local foe = battler({
    combatant = 2,
    activation = 2,
    side = 2,
    name = "FOE",
    portraitSelector = "FOE/0/male/plain/front",
    position = 2,
    hudVisible = false,
  })
  -- The replacement occupies the retired foe's slot; the retired
  -- activation (combatant 8, entry 5) is no longer presented.
  local replacement = battler({
    combatant = 9,
    activation = 6,
    side = 2,
    name = "REPLACEMENT",
    portraitSelector = "FOE/0/male/plain/front",
    position = 3,
    hudVisible = false,
  })
  local retired = copyInstance({ combatant = 8, activation = 5 }, false)
  local graphics = drawnDetail(snapshot({ lead, ally, foe, replacement }, { retired }), {})
  Assert.equal(#copyDrawsOf(graphics, "mon:" .. FROZEN_SELECTOR), 0, "the retired source copy submits nothing")
  Assert.equal(#picturesOf(graphics.pictureItems, "mon:" .. FROZEN_SELECTOR), 2, "both live player pictures still draw")
  Assert.equal(#picturesOf(graphics.pictureItems, "mon:FOE/0/male/plain/front"), 2, "both live foe pictures still draw")
end

return { tests = T }
