-- Battle visual-state owner for one screen lifetime. Holds the source
-- slot geometry, picture entry and presentation state, background scroll
-- and transient effect records behind semantic operations; pure helpers
-- expose the exact slot centers, tile-bar arithmetic and shadow geometry
-- the paired and compact renderers sample. Simulation facts, layout and
-- input stay with their existing owners: this module only tracks what is
-- currently visible and where it sits.
--
-- Native geometry and task vectors follow pret/pokeheartgold@9d8b7591:
-- overlay_07.s ov07_022377F4, battle_hp_bar.c source templates and tile
-- arithmetic, unk_0208805C.c CalculateHpBarPixelsLength/HpBar_GetColorIdx,
-- and pokepic.c draw/shadow placement.

---@class BattleScene.BackgroundLayer
---@field key string semantic effect layer identity
---@field rasterizer NitroBg3 mutable indexed BG3 layer
---@class BattleScene
---@field _entries table<string, { visible: boolean, phase: string, x?: number, targetX?: number, stepX?: number, wait?: integer, portraitSelector?: string }> source entry task by combatant and activation identity
---@field _drawTick integer host ticks accepted behind the draw-loop start ticks
---@field _opened boolean true once the first observation installed the opening positions
---@field _scroll { x: number, y: number } background viewport scroll in native pixels
---@field _effectScroll { x: number, y: number } effect-layer (BG2) viewport scroll in native pixels
---@field _scrollAccum number accepted seconds banked toward the next source tick
---@field _background table<string, unknown>? mutable launch-owned BG3 layer
---@field _backgroundRasterizer table<string, unknown>? lazily composed BG3 surface
---@field _introRasterizer table<string, unknown>? battle-start unbaked intro plane for palette fades, nil without staged base characters
---@field _backgroundLayers table<integer, BattleScene.BackgroundLayer> replacement BG3 states, newest active until removed
---@field _pictureAnimations table<string, table<string, unknown>> native Pokepic tasks by activation
---@field _pictureMotions table<string, BattleScene.PictureMotionTask> baked send-out motion cursors by activation
---@field _pictureStates table<string, { base: table<string, unknown>, current: table<string, unknown>, animation?: table<string, unknown> }> activation-scoped appearance, transform and animation snapshot
---@field _taskPicturePatches table<string, { patch: table<string, unknown>, owners: table<string, integer|table<string, unknown>> }> task-owned transient picture overlays by activation, one owner per field
---@field _taskScalarPatches table<table<string, unknown>, table<string, unknown>> task-owned transient hardware register overlays by owning task
---@field _taskScalarPatchClock integer publication order behind newest-overlay reads
---@field _taskScalarPatchOrder table<table<string, unknown>, integer> publication order by owning task
---@field _gaugeTasks table<string, table<string, unknown>> source-ticked displayed gauge tasks
---@field _wrapperDisplayPolicy table<string, boolean> active script-wrapper root display policy
---@field _healthBoxModes table<string, { sideType: integer, mode: string }> double-player native health-box mode by activation
---@field _effects table<integer, { id: integer, sourceKey: string, age: integer, picture?: table<string, unknown> }> live transient effect records
---@field _battlerSpriteSlots table<string, table<integer, integer>> battler picture copies by source occurrence and sprite slot
---@field _nextEffect integer next transient effect identity
---@field _particleSystems { id: integer, system: table<string, unknown> }[] live move particle systems in registration order
---@field _nextParticleSystem integer compatibility counter, unused: manager slots are first-free physical slots
---@field _released boolean launch-scoped release guard
local BattleScene = {}
BattleScene.__index = BattleScene
local NitroBg3 = require("libs.nds.src.nitro.NitroBg3")

-- Native shadow quad geometry in native pixels, drawn at depth -1000
-- behind every picture plane (pokepic.c shadow draw).
BattleScene.SHADOW_WIDTH = 64
BattleScene.SHADOW_HEIGHT = 16
BattleScene.SHADOW_DEPTH = -1000

-- Native bar capacities in pixels: six 8-pixel health tiles and twelve
-- 8-pixel experience tiles (battle_hp_bar.c tilesWide 6 and 12).
BattleScene.HP_TILES = 6
BattleScene.HP_PIXELS = 48
BattleScene.EXP_TILES = 12
BattleScene.EXP_PIXELS = 96

-- Source component tile bases behind dynamic bar patching: the tile
-- graphic index is the color base plus the 0..8 fill level
-- (battle_hp_bar.c tile patch path).
BattleScene.HP_GREEN_BASE = 2
BattleScene.HP_YELLOW_BASE = 11
BattleScene.HP_RED_BASE = 20
BattleScene.EXP_BASE = 29

-- The pinned send-out task (ov12_0225B494) waits 0x1c controller updates;
-- one source route advances its managed sprite by eight pixels per update.
BattleScene.ENTRY_WAIT_TICKS = 0x1c
BattleScene.ENTRY_STEP_X = 8

-- One accepted source tick in seconds, shared with the battle envelope.
BattleScene.SOURCE_FRAME = 1 / 30

---@return BattleScene empty visual state for one screen lifetime
function BattleScene.new()
  return setmetatable({
    _entries = {},
    _opened = false,
    _scroll = { x = 0, y = 0 },
    _effectScroll = { x = 0, y = 0 },
    _scrollAccum = 0,
    _background = nil,
    _backgroundRasterizer = nil,
    _introRasterizer = nil,
    _backgroundLayers = {},
    _pictureAnimations = {},
    _pictureMotions = {},
    _pictureStates = {},
    _pictureSources = {},
    _animationPlanes = {},
    _animationCompositor = {},
    _animationJournals = {},
    _scanlineRows = nil,
    _brightnessFlash = nil,
    _scanlineLayer = nil,
    _taskPicturePatches = {},
    _taskScalarPatches = {},
    _taskScalarPatchClock = 0,
    _taskScalarPatchOrder = {},
    _gaugeTasks = {},
    _wrapperDisplayPolicy = { suspendHealthbarUpdates = false, updateBattlerG3 = false },
    _healthBoxModes = {},
    _effects = {},
    _battlerSpriteSlots = {},
    _animationSprites = {},
    _animationSpriteDrawLoops = {},
    _drawTick = 0,
    _animationSpriteDrawWindows = {},
    _animationSpriteManagers = {},
    _animationSystemBlend = nil,
    _stripe = nil,
    _objWindowSilhouette = nil,
    _nextEffect = 1,
    _particleSystems = {},
    _drawParticleSystems = nil,
    _nextParticleSystem = 1,
    _released = false,
  }, BattleScene)
end

---@param row table<string, number> native slot row under reading
---@return number settled center horizontal origin
---@return number settled center vertical origin
function BattleScene.settledCenter(row)
  assert(type(row) == "table", "slot geometry reads its row")
  return assert(row.settledX, "slot rows carry their settled center"), --[[@as number]]
    assert(row.settledY, "slot rows carry their settled row") --[[@as number]]
end

local ROWS_BY_SIDE_TYPE = setmetatable({}, { __mode = "k" })
local PLAYER_DOUBLE_TYPES = { 2, 4 }
local FOE_DOUBLE_TYPES = { 3, 5 }

-- Resolves one live battler's native slot row. Records without a native
-- position keep the single-battle row of their side; doubled records
-- take their side's row by sorted slot order, so a surviving slot never
-- slides onto a hidden neighbor's row.
---@param battler table<string, unknown> displayed battler facts under reading
---@param order integer[]? canonical claimed positions of the battler side in slot order
---@param rows table<integer, table<string, number>> semantic geometry published by the producer
---@return table<string, number> native slot row
function BattleScene.slotRow(battler, order, rows)
  assert(type(battler) == "table", "slot geometry reads its battler")
  assert(type(rows) == "table", "slot geometry reads the published geometry rows")
  -- The published geometry is immutable, so its side-type index builds once.
  local bySideType = ROWS_BY_SIDE_TYPE[rows]
  if bySideType == nil then
    bySideType = {}
    for _, row in ipairs(rows) do
      bySideType[row.sideType] = row
    end
    ROWS_BY_SIDE_TYPE[rows] = bySideType
  end
  local singleType = battler.side == 1 and 0 or 1
  local doubleTypes = battler.side == 1 and PLAYER_DOUBLE_TYPES or FOE_DOUBLE_TYPES
  local position = battler.position
  if type(position) == "number" and type(order) == "table" then
    for index, slot in ipairs(order) do
      if slot == position then
        local sideType = doubleTypes[index]
        assert(sideType ~= nil, "doubled slot order covers every live battler")
        return assert(bySideType[sideType], "published geometry covers the selected double side type")
      end
    end
  end
  return assert(bySideType[singleType], "published geometry covers the selected single side type")
end

-- Resolves the compiler's source-normalized picture selector for one
-- canonical portrait asset selector. Shiny and plain images share the
-- same source geometry and animation table; front and back never do.
---@param manifest table<string, unknown> immutable battle presentation manifest
---@param selector string canonical mon portrait selector
---@return table<string, unknown>? source attributes, absent for planning manifests or malformed selectors
function BattleScene.pictureAttributes(manifest, selector)
  assert(type(manifest) == "table", "picture attributes read their presentation manifest")
  assert(type(selector) == "string", "picture attributes read their canonical portrait selector")
  -- Canonical selectors are `<speciesKey>/f<form>/<gender>/<finish>[/back]`
  -- where species keys are mod-safe (lowercase, dots, etc.): split on
  -- "/" instead of a narrower uppercase-only class so custom donor keys
  -- accepted elsewhere resolve here too.
  local species, form, gender, variant, facing = selector:match("^([^/]+)/f(%d+)/([a-z]+)/([a-z]+)/([a-z]+)$")
  if species == nil then
    species, form, gender, variant = selector:match("^([^/]+)/f(%d+)/([a-z]+)/([a-z]+)$")
    facing = "front"
  end
  if
    species == nil
    or (gender ~= "male" and gender ~= "female")
    or (variant ~= "plain" and variant ~= "shiny")
    or (facing ~= "front" and facing ~= "back")
  then
    return nil
  end
  local pictures = manifest.pictures
  if type(pictures) ~= "table" then
    return nil
  end
  local key = "pokemon/" .. species .. "/form-" .. form .. "/" .. gender .. "/" .. facing
  local selectors = pictures.selectors --[[@as table<string, table<string, unknown>>?]]
  local attributes = pictures.attributes --[[@as table<string, table<string, unknown>>?]]
  if type(selectors) ~= "table" or type(attributes) ~= "table" then
    return nil
  end
  local sourceSelector = selectors[key]
  if sourceSelector == nil then
    return nil
  end
  assert(
    sourceSelector.species == species
      and sourceSelector.form == tonumber(form)
      and sourceSelector.gender == gender
      and sourceSelector.facing == facing,
    "source picture selector identity matches the canonical portrait"
  )
  local attributeKey = assert(sourceSelector.attributes, "source picture selectors name their attributes")
  local record = attributes[
    attributeKey --[[@as string]]
  ]
  assert(type(record) == "table", "source picture selectors resolve published attributes")
  return record
end

-- Exact integer health pixels behind one checkpoint
-- (CalculateHpBarPixelsLength): integer division with the
-- minimum-visible-nonzero rule. The subpixel path (maxHp below capacity)
-- agrees exactly for settled checkpoints, since its fixed-point scale
-- cancels out of the final shift.
---@param hp unknown displayed health under reading
---@param maxHp unknown health ceiling under reading
---@return integer filled pixels in 0..48
function BattleScene.hpPixels(hp, maxHp)
  if type(hp) ~= "number" or type(maxHp) ~= "number" or maxHp <= 0 then
    return 0
  end
  local pixels = math.floor(hp * BattleScene.HP_PIXELS / maxHp)
  if pixels < 0 then
    pixels = 0
  elseif pixels > BattleScene.HP_PIXELS then
    pixels = BattleScene.HP_PIXELS
  end
  if pixels == 0 and hp > 0 then
    pixels = 1
  end
  return pixels
end

-- Exact color selection behind one pixel count (HpBar_GetColorIdx):
-- green above half capacity, yellow above one fifth, red above zero,
-- fainted at zero. Fixed-point compares keep the 9/10 boundary exact.
---@param pixels integer filled pixels under reading
---@return integer color index: 3 green, 2 yellow, 1 red, 0 fainted
function BattleScene.hpColorIdx(pixels)
  assert(type(pixels) == "number", "bar colors read their pixel count")
  local shifted = pixels * 256
  local wide = BattleScene.HP_PIXELS * 256
  if shifted > wide / 2 then
    return 3
  elseif shifted > math.floor(wide / 5) then
    return 2
  elseif shifted > 0 then
    return 1
  end
  return 0
end

---@param colorIdx integer color index from hpColorIdx under reading
---@return integer component tile base behind the bar tiles
function BattleScene.hpComponentBase(colorIdx)
  if colorIdx == 3 then
    return BattleScene.HP_GREEN_BASE
  elseif colorIdx == 2 then
    return BattleScene.HP_YELLOW_BASE
  end
  return BattleScene.HP_RED_BASE
end

-- Child table under one memo key, created on first use.
---@param parent table<unknown, unknown>
---@param key unknown
---@param weak boolean? true to weakly key the created child
---@return table<unknown, unknown>
local function memoChild(parent, key, weak)
  local child = parent[key] --[[@as table<unknown, unknown>?]]
  if child == nil then
    child = weak and setmetatable({}, { __mode = "k" }) or {}
    parent[key] = child
  end
  return child
end

-- Shared fill rows by filled pixel count: the HUD bars repaint every
-- frame from a handful of settled values, so each distinct row builds once.
local HP_FILLS_BY_PIXELS = {}
local EXP_FILLS_BY_PIXELS = {}

-- Per-tile 0..8 fill levels behind one checkpoint
-- (BattleHpBar_Util_MakeHpBarPixelBuffer with settled values): full
-- tiles drain first, the minimum-visible rule seeds the first tile.
-- The answer is shared and read-only.
---@param hp unknown displayed health under reading
---@param maxHp unknown health ceiling under reading
---@return integer[] six fill levels
function BattleScene.hpTileFills(hp, maxHp)
  local pixels = BattleScene.hpPixels(hp, maxHp)
  local cached = HP_FILLS_BY_PIXELS[pixels]
  if cached ~= nil then
    return cached
  end
  local fills = { 0, 0, 0, 0, 0, 0 }
  local rest = pixels
  for index = 1, BattleScene.HP_TILES do
    if rest >= 8 then
      fills[index] = 8
      rest = rest - 8
    elseif rest > 0 then
      fills[index] = rest
      break
    else
      break
    end
  end
  HP_FILLS_BY_PIXELS[pixels] = fills
  return fills
end

-- Exact integer experience pixels behind one checkpoint
-- (BattleHpBar_Util_GetPixelsToGain settled form): integer division
-- over the level span, clamped to the twelve-tile capacity.
---@param into unknown progress within the level under reading
---@param span unknown level span under reading
---@return integer filled pixels in 0..96
function BattleScene.expPixels(into, span)
  if type(into) ~= "number" or type(span) ~= "number" or span <= 0 then
    return 0
  end
  local pixels = math.floor(into * BattleScene.EXP_PIXELS / span)
  if pixels < 0 then
    pixels = 0
  elseif pixels > BattleScene.EXP_PIXELS then
    pixels = BattleScene.EXP_PIXELS
  end
  return pixels
end

-- Per-tile 0..8 fill levels behind one experience checkpoint, using the
-- same settled pixel-buffer rule as health over twelve tiles. The answer
-- is shared and read-only.
---@param into unknown progress within the level under reading
---@param span unknown level span under reading
---@return integer[] twelve fill levels
function BattleScene.expTileFills(into, span)
  local pixels = BattleScene.expPixels(into, span)
  local cached = EXP_FILLS_BY_PIXELS[pixels]
  if cached ~= nil then
    return cached
  end
  local fills = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }
  local rest = pixels
  for index = 1, BattleScene.EXP_TILES do
    if rest >= 8 then
      fills[index] = 8
      rest = rest - 8
    elseif rest > 0 then
      fills[index] = rest
      break
    else
      break
    end
  end
  EXP_FILLS_BY_PIXELS[pixels] = fills
  return fills
end

-- Memoized character-buffer writes per immutable patch map: weakly keyed
-- by the staged map so a released manifest drops its rows.
local HP_PATCHES = setmetatable({}, { __mode = "k" })
local EXP_PATCHES = setmetatable({}, { __mode = "k" })
local ICON_PATCHES = setmetatable({}, { __mode = "k" })

-- Produces the six source character-buffer writes for one health-box side
-- type. Span starts are character-buffer tile indices emitted by C03.
---@param patchSpans table<string, unknown> normalized HUD patch map
---@param sideType integer native health-box side type
---@param hp unknown displayed health under reading
---@param maxHp unknown health ceiling under reading
---@return table<integer, { barIndex: integer, tile: integer, sourceTile: integer, fill: integer }> shared read-only ordered character tile patches
function BattleScene.hpPatchTiles(patchSpans, sideType, hp, maxHp)
  assert(type(patchSpans) == "table", "health patches read the published patch map")
  assert(type(sideType) == "number" and sideType == math.floor(sideType), "health patches read a native side type")
  local pixels = BattleScene.hpPixels(hp, maxHp)
  local bySide = memoChild(memoChild(HP_PATCHES, patchSpans), sideType)
  local cached = bySide[pixels]
  if cached ~= nil then
    return cached
  end
  local record
  for _, candidate in
    ipairs(patchSpans.hp --[[@as table<integer, table<string, unknown>>]])
  do
    if candidate.sideType == sideType then
      record = candidate
      break
    end
  end
  local spans = assert(record, "the patch map covers the selected health-box side type").spans
  --[[@as table<integer, { tile: integer, count: integer }?>]]
  local fills = BattleScene.hpTileFills(hp, maxHp)
  local sourceBase = BattleScene.hpComponentBase(BattleScene.hpColorIdx(BattleScene.hpPixels(hp, maxHp)))
  local patches, barIndex = {}, 0
  for _, span in ipairs(spans) do
    for index = 0, span.count - 1 do
      barIndex = barIndex + 1
      patches[barIndex] = {
        barIndex = barIndex,
        tile = span.tile + index,
        sourceTile = sourceBase + fills[barIndex],
        fill = fills[barIndex],
      }
    end
  end
  assert(barIndex == BattleScene.HP_TILES, "health patch spans cover six displayed cells")
  bySide[pixels] = patches
  return patches
end

-- Resolves source current/max HP numeral destinations inside one health-box
-- cell. The three character tiles in each span are the native printer window.
---@param patchSpans table<string, unknown> normalized HUD patch map
---@param sideType integer native health-box side type
---@return { current: table<integer, { tile: integer }>, maximum: table<integer, { tile: integer }> } HP numeral tiles
function BattleScene.hpNumberPatchTiles(patchSpans, sideType)
  assert(type(patchSpans) == "table", "HP numerals read the published patch map")
  assert(type(sideType) == "number" and sideType == math.floor(sideType), "HP numerals read a native side type")
  local function resolve(field)
    local record
    for _, candidate in
      ipairs(patchSpans[field] --[[@as table<integer, table<string, unknown>>]])
    do
      if candidate.sideType == sideType then
        record = candidate
        break
      end
    end
    local span = assert(record, "the patch map covers the selected health-box side type")
    assert(type(span.tile) == "number" and type(span.count) == "number", "HP numeral spans carry tile geometry")
    assert(span.count == 3, "native HP numeral windows contain three character tiles")
    return { { tile = span.tile }, { tile = span.tile + 1 }, { tile = span.tile + 2 } }
  end
  return { current = resolve("currentHp"), maximum = resolve("maximumHp") }
end

-- Produces the twelve source character-buffer writes for the experience
-- row; source spans split after the fifth cell.
---@param patchSpans table<string, unknown> normalized HUD patch map
---@param fills integer[] twelve fill levels from the displayed task
---@return table<integer, { barIndex: integer, tile: integer, sourceTile: integer, fill: integer }> shared read-only ordered character tile patches
function BattleScene.expPatchTiles(patchSpans, fills)
  assert(type(patchSpans) == "table", "experience patches read the published patch map")
  assert(#fills == BattleScene.EXP_TILES, "experience patches cover twelve displayed cells")
  local byFills = memoChild(EXP_PATCHES, patchSpans, true)
  local cached = byFills[fills]
  if cached ~= nil then
    return cached
  end
  local patches, barIndex = {}, 0
  local spans = patchSpans.experience --[[@as table<integer, { tile: integer, count: integer }?>]]
  for _, span in ipairs(spans) do
    for index = 0, span.count - 1 do
      barIndex = barIndex + 1
      local fill = fills[barIndex]
      assert(fill >= 0 and fill <= 8 and fill == math.floor(fill), "experience tiles use native fill values")
      patches[barIndex] = {
        barIndex = barIndex,
        tile = span.tile + index,
        sourceTile = BattleScene.EXP_BASE + fill,
        fill = fill,
      }
    end
  end
  assert(barIndex == BattleScene.EXP_TILES, "experience patch spans cover twelve displayed cells")
  byFills[fills] = patches
  return patches
end

-- BattleHpBar_Draw maps BATTLE_ANIMATION_* 0..5 to components
-- 38,47,50,53,44,41 (battle_hp_bar.c): NONE 38, ASLEEP 47, POISONED 50,
-- BURNED 53, FROZEN 44, PARALYZED 41. Memory order PRZ,FRZ,SLP,PSN,BRN
-- matches the party icon order, but the battle status ids select
-- ASLEEP->SLP, POISONED->PSN, BURNED->BRN, FROZEN->FRZ, PARALYZED->PRZ.
local HUD_STATUS_COMPONENT = {
  healthy = 38,
  paralysis = 41,
  freeze = 44,
  sleep = 47,
  poison = 50,
  burn = 53,
}
-- Badly-poisoned shares the poisoned health-box icon; battle scripts emit
-- BATTLE_ANIMATION_POISONED for both POISON and BAD_POISON applications.
local HUD_STATUS_ALIASES = {
  toxic = "poison",
  ["bad-poison"] = "poison",
}
local HUD_GENDER_COMPONENT = {
  male = { 62, 63, 74, 75 },
  female = { 60, 61, 72, 73 },
  genderless = { 64, 65, 76, 77 },
}

-- Appends one visible icon field's destination/source tile pairs.
---@param patches table<integer, { tile: integer, sourceTile: integer }> pairs under building
---@param patchSpans table<string, unknown> normalized native icon destinations
---@param sideType integer native health-box side type
---@param field string icon field under writing
---@param sourceTiles integer[] source component tiles in write order
local function appendIconPatches(patches, patchSpans, sideType, field, sourceTiles)
  local spansBySide = nil
  for _, candidate in
    ipairs(patchSpans[field] --[[@as table<integer, table<string, unknown>>]])
  do
    if candidate.sideType == sideType then
      spansBySide = candidate
      break
    end
  end
  assert(spansBySide ~= nil, "icon spans cover the selected side type")
  local spans = spansBySide.spans or (spansBySide.tile and { spansBySide } or spansBySide)
  local index = 0
  for _, span in ipairs(spans) do
    for offset = 0, span.count - 1 do
      local sourceTile = sourceTiles[index + 1]
      assert(sourceTile ~= nil, "source component art covers every native write tile")
      patches[#patches + 1] = { tile = span.tile + offset, sourceTile = sourceTile }
      index = index + 1
    end
  end
  assert(index > 0, "visible icon fields have a source character span")
end

-- Resolves source HUD icon component tiles and the native character-buffer
-- destinations. Tile spans are normalized by the ROM producer from the
-- battle_hp_bar.c write tables; the component ids follow
-- battle_hp_bar.c::ov12_0226498C/ov12_022652D0/ov12_02265560.
---@param patchSpans table<string, unknown> normalized native icon destinations
---@param sideType integer native health-box side type
---@param condition string? displayed major condition key
---@param gender string? displayed gender category
---@param caught boolean? native caught marker, when exposed by the event snapshot
---@return table<integer, { tile: integer, sourceTile: integer }> shared read-only destination/source tile pairs
function BattleScene.hudIconPatchTiles(patchSpans, sideType, condition, gender, caught)
  assert(type(patchSpans) == "table", "HUD icons read the published patch map")
  assert(type(sideType) == "number" and sideType == math.floor(sideType), "HUD icons read a native side type")
  local key = condition == nil and "healthy" or (HUD_STATUS_ALIASES[condition] or condition)
  local caughtKey
  if caught == nil then
    caughtKey = "none"
  else
    caughtKey = caught
  end
  local byCaught = memoChild(memoChild(memoChild(memoChild(ICON_PATCHES, patchSpans), sideType), key), gender or "none")
  local cached = byCaught[caughtKey]
  if cached ~= nil then
    return cached
  end
  local patches = {}
  local status = HUD_STATUS_COMPONENT[key]
  assert(status ~= nil, "displayed battle conditions have a native health-box icon")
  appendIconPatches(patches, patchSpans, sideType, "status", { status, status + 1, status + 2 })
  if gender ~= nil then
    local component = HUD_GENDER_COMPONENT[gender]
    assert(component ~= nil, "displayed gender uses a native health-box icon")
    appendIconPatches(patches, patchSpans, sideType, "gender", component)
  end
  if caught ~= nil then
    assert(type(caught) == "boolean", "native caught marker is boolean")
    appendIconPatches(patches, patchSpans, sideType, "caught", { caught and 59 or 38 })
  end
  byCaught[caughtKey] = patches
  return patches
end

-- Resolves the source double-player health-box character writes.
---@param patchSpans table<string, unknown> normalized native HUD patch map
---@param sideType integer double-player native side type
---@param mode string source health-box mode
---@return table<integer, { tile: integer, sourceTile: integer }> destination/source tile pairs
function BattleScene.healthBoxModePatchTiles(patchSpans, sideType, mode)
  assert(type(patchSpans) == "table", "health-box mode reads the published patch map")
  assert(sideType == 2 or sideType == 4, "health-box mode applies to a double-player row")
  assert(mode == "gauge" or mode == "numbers", "health-box mode is source selected")
  local records = patchSpans.playerDoubleMode
  assert(type(records) == "table", "manifest publishes double-player mode writes")
  for _, record in ipairs(records) do
    if record.sideType == sideType then
      local writes = assert(record[mode], "manifest publishes writes for the selected mode")
      local patches = {}
      for index, write in ipairs(writes) do
        patches[index] = { tile = write.tile, sourceTile = write.sourceTile }
      end
      return patches
    end
  end
  error("double-player health-box mode has no row for side type " .. tostring(sideType), 0)
end

---@param layers table<integer, BattleScene.BackgroundLayer> installed effect layers
---@param key string semantic effect layer identity
---@return BattleScene.BackgroundLayer installed effect layer
local function backgroundLayer(layers, key)
  for _, layer in ipairs(layers) do
    if layer.key == key then
      return layer
    end
  end
  error("unknown effect BG layer: " .. key, 0)
end

-- Interned entry identities by combatant then activation, so per-frame
-- lookups never rebuild the key string.
local ENTRY_KEYS = {}

---@param battler table<string, unknown> displayed battler facts under reading
---@return string entry identity scoping the visual progress
local function entryKey(battler)
  local combatant = battler.combatant
  local activation = battler.activation
  if combatant == nil then
    return "nil:" .. tostring(activation)
  end
  local byActivation = ENTRY_KEYS[combatant]
  if byActivation == nil then
    byActivation = {}
    ENTRY_KEYS[combatant] = byActivation
  end
  -- A nil activation names its own interned key slot.
  local slot = activation == nil and ENTRY_KEYS or activation
  local key = byActivation[slot]
  if key == nil then
    key = tostring(combatant) .. ":" .. tostring(activation)
    byActivation[slot] = key
  end
  return key
end
BattleScene.entryKey = entryKey

local PICTURE_STATE_FIELDS = {
  portraitSelector = true,
  substitute = true,
  rotation = true,
  rotationX = true,
  rotationY = true,
  rotationZ = true,
  scaleX = true,
  scaleY = true,
  affineMode = true,
  affineWidth = true,
  affineHeight = true,
  pictureVisible = true,
  pictureXOffset = true,
  pictureXOffset2 = true,
  pictureYOffset2 = true,
  pictureWidth = true,
  pictureHeight = true,
  pictureYOffset = true,
  zOffset = true,
  shadowHeight = true,
  shadowSize = true,
  shadowAffine = true,
  shadowAdjustX = true,
  shadowAdjustY = true,
  shadowX = true,
  shadowY = true,
  shadowOffsetX = true,
  shadowOffsetY = true,
  shadowTint = true,
  vanished = true,
  dontDraw = true,
  pictureTint = true,
  polygonAlpha = true,
  paletteFade = true,
  shadowVisible = true,
  pivotX = true,
  pivotY = true,
}

local function copyPictureState(state)
  local copy = {}
  for key, value in pairs(state) do
    if (key == "pictureTint" or key == "shadowTint") and type(value) == "table" then
      copy[key] = { r = value.r, g = value.g, b = value.b, a = value.a }
    elseif key == "paletteFade" and type(value) == "table" then
      copy[key] = {
        intensity = value.intensity,
        current = value.current,
        finish = value.finish,
        delayCounter = value.delayCounter,
        delayLength = value.delayLength,
        targetColor = value.targetColor,
        active = value.active,
        applied = value.applied,
      }
    else
      copy[key] = value
    end
  end
  return copy
end

-- Tables created for published frames and views: only these are rewritten
-- in place, never a table a reader stored into a published record.
local frameTables = setmetatable({}, { __mode = "k" })

---@return table<string, unknown> fresh frame-owned table
local function frameTable()
  local created = {}
  frameTables[created] = true
  return created
end

-- Copies one picture-state field set into a reused picture record: tint
-- and palette-fade records copy into the record's own tables, every
-- other value is shared exactly like the owned state.
---@param into table<string, unknown> producer-owned picture record
---@param state table<string, unknown> owned picture state or task patch
local function writePictureState(into, state)
  for key, value in pairs(state) do
    if (key == "pictureTint" or key == "shadowTint") and type(value) == "table" then
      local tint = into[key]
      if not frameTables[tint] then
        tint = frameTable()
      end
      tint.r, tint.g, tint.b, tint.a = value.r, value.g, value.b, value.a
      into[key] = tint
    elseif key == "paletteFade" and type(value) == "table" then
      local fade = into[key]
      if not frameTables[fade] then
        fade = frameTable()
      end
      fade.intensity = value.intensity
      fade.current = value.current
      fade.finish = value.finish
      fade.delayCounter = value.delayCounter
      fade.delayLength = value.delayLength
      fade.targetColor = value.targetColor
      fade.active = value.active
      fade.applied = value.applied
      into[key] = fade
    else
      into[key] = value
    end
  end
end

local function copyPictureTask(task)
  local loops = {}
  for index, count in ipairs(task.loops) do
    loops[index] = count
  end
  return {
    animation = task.animation,
    step = task.step,
    frame = task.frame,
    delay = task.delay,
    xOffset = task.xOffset,
    active = task.active,
    loops = loops,
  }
end

local function pictureStateFrom(record)
  local state = {}
  for key in pairs(PICTURE_STATE_FIELDS) do
    if record[key] ~= nil then
      state[key] = record[key]
    end
  end
  return state
end

-- Validates one canonical picture selector.
---@param value unknown source value under validation
---@return unknown validated value
local function checkSelector(value)
  assert(type(value) == "string" and value ~= "", "picture appearance uses a canonical selector")
  return value
end

-- Validates one picture visibility attribute.
---@param value unknown source value under validation
---@return unknown validated value
local function checkBoolean(value)
  assert(type(value) == "boolean", "picture visibility attributes are boolean")
  return value
end

-- Validates one affine number.
---@param value unknown source value under validation
---@return unknown validated value
local function checkFiniteNumber(value)
  assert(type(value) == "number" and value == value, "picture affine attributes are finite numbers")
  return value
end

-- Validates one native 16-bit angle index.
---@param value unknown source value under validation
---@return unknown validated value
local function checkAngleIndex(value)
  assert(
    type(value) == "number" and value % 1 == 0 and value >= 0 and value <= 0xFFFF,
    "native picture rotation is a 16-bit angle index"
  )
  return value
end

-- Validates one signed native pixel offset.
---@param value unknown source value under validation
---@return unknown validated value
local function checkPixelOffset(value)
  assert(
    type(value) == "number" and value % 1 == 0 and value >= -0x8000 and value <= 0x7FFF,
    "picture offsets are signed native pixel values"
  )
  return value
end

-- Validates one unsigned crop byte.
---@param value unknown source value under validation
---@return unknown validated value
local function checkCropByte(value)
  assert(
    type(value) == "number" and value % 1 == 0 and value >= 0 and value <= 0xFF,
    "visible picture crop fields are unsigned bytes"
  )
  return value
end

-- Validates one Pokepic shadow size.
---@param value unknown source value under validation
---@return unknown validated value
local function checkShadowSize(value)
  assert(
    type(value) == "number" and value % 1 == 0 and value >= 0 and value <= 3,
    "Pokepic shadow size selects one native UV region"
  )
  return value
end

-- Validates one native integer depth offset.
---@param value unknown source value under validation
---@return unknown validated value
local function checkDepthOffset(value)
  assert(type(value) == "number" and value % 1 == 0, "picture depth offset uses native integer units")
  return value
end

-- Validates one five-bit polygon alpha.
---@param value unknown source value under validation
---@return unknown validated value
local function checkPolygonAlpha(value)
  assert(
    type(value) == "number" and value % 1 == 0 and value >= 0 and value <= 31,
    "picture polygon alpha is a five-bit integer"
  )
  return value
end

-- Validates one signed 16-bit 8.8 affine dimension.
---@param value unknown source value under validation
---@return unknown validated value
local function checkAffineDimension(value)
  assert(
    type(value) == "number" and value % 1 == 0 and value >= -32768 and value <= 32767,
    "picture affine dimensions are signed 16-bit 8.8 values"
  )
  return value
end

-- Builds one tint checker returning a detached channel copy.
---@param recordMessage string failure message for a non-record tint
---@param channelMessage string failure message for a bad tint channel
---@return fun(value: unknown): unknown tint checker
local function checkTint(recordMessage, channelMessage)
  local function check(value)
    assert(type(value) == "table", recordMessage)
    for _, channel in ipairs({ "r", "g", "b", "a" }) do
      assert(type(value[channel]) == "number" and value[channel] >= 0 and value[channel] <= 1, channelMessage)
    end
    return { r = value.r, g = value.g, b = value.b, a = value.a }
  end
  return check
end

-- Validates one palette fade and converts it into its stepped scene form.
---@param value unknown source value under validation
---@return unknown converted fade record
local function checkPaletteFade(value)
  assert(type(value) == "table", "palette fades carry their source task parameters")
  assert(
    type(value.start) == "number" and value.start % 1 == 0 and value.start >= 0 and value.start <= 16,
    "palette fade start is a native blend coefficient"
  )
  assert(
    type(value.finish) == "number" and value.finish % 1 == 0 and value.finish >= 0 and value.finish <= 16,
    "palette fade end is a native blend coefficient"
  )
  assert(
    type(value.framesPer) == "number" and value.framesPer % 1 == 0 and value.framesPer >= 0 and value.framesPer <= 0xFF,
    "palette fade delay is an unsigned source byte"
  )
  assert(
    type(value.targetColor) == "number"
      and value.targetColor % 1 == 0
      and value.targetColor >= 0
      and value.targetColor <= 0x7FFF,
    "palette fade target is a native RGB555 color"
  )
  return {
    intensity = value.start,
    current = value.start,
    finish = value.finish,
    delayCounter = 0,
    delayLength = value.framesPer,
    targetColor = value.targetColor,
    active = true,
    applied = false,
  }
end

---@type table<string, fun(value: unknown): unknown>
local FIELD_CHECKS = {
  portraitSelector = checkSelector,
  substitute = checkBoolean,
  shadowVisible = checkBoolean,
  affineMode = checkBoolean,
  pictureVisible = checkBoolean,
  layoutMode = checkFiniteNumber,
  shadowAffine = checkBoolean,
  shadowAdjustX = checkBoolean,
  shadowAdjustY = checkBoolean,
  vanished = checkBoolean,
  dontDraw = checkBoolean,
  rotation = checkFiniteNumber,
  scaleX = checkFiniteNumber,
  scaleY = checkFiniteNumber,
  rotationX = checkAngleIndex,
  rotationY = checkAngleIndex,
  rotationZ = checkAngleIndex,
  pictureXOffset = checkPixelOffset,
  pictureYOffset = checkPixelOffset,
  pivotX = checkPixelOffset,
  pivotY = checkPixelOffset,
  shadowHeight = checkPixelOffset,
  shadowX = checkPixelOffset,
  shadowY = checkPixelOffset,
  shadowOffsetX = checkPixelOffset,
  shadowOffsetY = checkPixelOffset,
  pictureXOffset2 = checkCropByte,
  pictureYOffset2 = checkCropByte,
  pictureWidth = checkCropByte,
  pictureHeight = checkCropByte,
  shadowSize = checkShadowSize,
  zOffset = checkDepthOffset,
  polygonAlpha = checkPolygonAlpha,
  affineWidth = checkAffineDimension,
  affineHeight = checkAffineDimension,
  pictureTint = checkTint(
    "picture tint is a normalized color record",
    "picture tint has four normalized numeric channels"
  ),
  shadowTint = checkTint("shadow palette changes use an explicit color", "shadow color has four normalized channels"),
  paletteFade = checkPaletteFade,
}

-- Validates source picture attributes and converts the palette fade
-- into its stepped scene form, shared by saved appearance patches and
-- task-owned transient overlays.
---@param patch table<string, unknown> source picture attributes under validation
---@return table<string, unknown> validated converted overlay copy
local function checkedPicturePatch(patch)
  local overlay = {}
  for field, value in pairs(patch) do
    local check = FIELD_CHECKS[field]
    assert(check ~= nil, "picture state accepts only rendered appearance attributes")
    overlay[field] = check(value)
  end
  return overlay
end

-- Applies source-authored appearance and affine facts to one activation.
-- The first application saves its presented values so a later restore
-- can return to that exact appearance without changing simulation state.
---@param battler table<string, unknown> activation receiving source presentation data
---@param patch table<string, unknown> source picture attributes to apply
---@return table<string, unknown> detached immutable presentation view
function BattleScene:applyPictureState(battler, patch)
  assert(not self._released, "released scenes apply no picture state")
  assert(type(battler) == "table" and type(battler.combatant) == "number", "picture state uses an activation identity")
  assert(type(patch) == "table", "picture state reads source attributes")
  local key = entryKey(battler)
  assert(self._entries[key] ~= nil, "picture attributes target an installed activation")
  local owned = self._pictureStates[key]
  if owned == nil then
    local base = pictureStateFrom(battler)
    local animation = self._pictureAnimations[key]
    owned = {
      base = base,
      current = copyPictureState(base),
      animation = animation ~= nil and copyPictureTask(animation) or nil,
    }
    self._pictureStates[key] = owned
  end
  local overlay = checkedPicturePatch(patch)
  local current = copyPictureState(owned.current)
  for field, value in pairs(overlay) do
    current[field] = value
  end
  owned.current = current
  return copyPictureState(current)
end

-- The affine and scale attributes move as one hardware group: a
-- write to any of them first drops the group's fields another task
-- holds, so the merged patch never mixes two tasks' scale pairs.
local AFFINE_GROUP_FIELDS = {
  affineMode = true,
  affineWidth = true,
  affineHeight = true,
  scaleX = true,
  scaleY = true,
}

-- Drops one slot once its merged patch is empty.
---@param patches table<string, unknown> task picture patch slots by activation
---@param key string activation key behind the slot
---@param slot table<string, unknown> slot under inspection
local function clearEmptySlot(patches, key, slot)
  if next(slot.patch) == nil then
    patches[key] = nil
  end
end

-- Applies one task-owned transient picture overlay for an activation.
-- Unlike saved appearance patches, the overlay never becomes the
-- activation's appearance: removal drops it exactly, which lets short
-- native picture tasks own their whole visible lifetime. Each field
-- belongs to the last task that wrote it, so concurrent tasks on one
-- battler compose instead of erasing each other; the overlay merges
-- over the saved appearance in pictureState reads, and a dropped
-- field falls back to that saved appearance.
---@param owner integer|table<string, unknown> transient effect identity or the owning imageless task behind the overlay
---@param battler table<string, unknown> activation receiving the overlay
---@param patch table<string, unknown> source picture attributes under overlay
function BattleScene:applyTaskPicturePatch(owner, battler, patch)
  assert(not self._released, "released scenes apply no picture overlay")
  assert(
    (type(owner) == "number" and owner % 1 == 0 and owner >= 1) or type(owner) == "table",
    "picture overlays name their owning task"
  )
  assert(
    type(battler) == "table" and type(battler.combatant) == "number",
    "picture overlays use an activation identity"
  )
  assert(type(patch) == "table", "picture overlays read source attributes")
  local key = entryKey(battler)
  assert(self._entries[key] ~= nil, "picture overlays target an installed activation")
  local overlay = checkedPicturePatch(patch)
  local slot = self._taskPicturePatches[key]
  if slot == nil then
    slot = { patch = {}, owners = {} }
    self._taskPicturePatches[key] = slot
  end
  for field, holder in pairs(slot.owners) do
    if holder == owner and overlay[field] == nil then
      slot.patch[field] = nil
      slot.owners[field] = nil
    end
  end
  local groupTouched = false
  for field in pairs(AFFINE_GROUP_FIELDS) do
    if overlay[field] ~= nil then
      groupTouched = true
      break
    end
  end
  if groupTouched then
    for field in pairs(AFFINE_GROUP_FIELDS) do
      local holder = slot.owners[field]
      if holder ~= nil and holder ~= owner then
        slot.patch[field] = nil
        slot.owners[field] = nil
      end
    end
  end
  for field, value in pairs(overlay) do
    slot.patch[field] = value
    slot.owners[field] = owner
  end
end

-- Removes only the fields the owning task still holds; a field a
-- newer task took over stays, and the slot deletes once no field is
-- left. Silent by design: teardown paths call this after completion,
-- cancellation, and failure alike.
---@param owner integer|table<string, unknown> transient effect identity or the owning imageless task behind the overlay
---@param battler table<string, unknown> activation behind the overlay
function BattleScene:removeTaskPicturePatch(owner, battler)
  if self._released then
    return
  end
  if type(owner) ~= "number" and type(owner) ~= "table" then
    return
  end
  if type(battler) ~= "table" or type(battler.combatant) ~= "number" then
    return
  end
  local key = entryKey(battler)
  local slot = self._taskPicturePatches[key]
  if slot ~= nil then
    for field, holder in pairs(slot.owners) do
      if holder == owner then
        slot.patch[field] = nil
        slot.owners[field] = nil
      end
    end
    clearEmptySlot(self._taskPicturePatches, key, slot)
  end
end

-- Validates one task-owned hardware register overlay: blend/palette and
-- window fields the native callbacks drive per tick stay scalar so the
-- renderer never interprets source indexes. Arrays carry only semantic
-- slot names; nested records are rejected instead of guessed.
---@param patch table<string, unknown> register overlay under validation
---@return table<string, unknown> detached validated overlay copy
local function checkedScalarPatch(patch)
  local overlay = {}
  for field, value in pairs(patch) do
    assert(type(field) == "string" and field ~= "", "scalar overlays name their register fields")
    local kind = type(value)
    if kind == "number" then
      assert(value == value, "scalar overlays carry finite register values")
      overlay[field] = value
    elseif kind == "string" or kind == "boolean" then
      overlay[field] = value
    elseif kind == "table" then
      assert(value[1] ~= nil, "scalar overlay lists carry their slot names")
      local list = {}
      for index, entry in ipairs(value) do
        assert(type(entry) == "string" or type(entry) == "number", "scalar overlay lists carry slot identities")
        list[index] = entry
      end
      overlay[field] = list
    else
      error("scalar overlays carry no nested records: " .. field, 0)
    end
  end
  assert(next(overlay) ~= nil, "scalar overlays carry at least one register field")
  return overlay
end

-- Applies one task-owned transient hardware register overlay: blend
-- coefficients, mosaic, and window/palette mode live here while a
-- source background task runs, exactly like picture overlays but
-- without activation geometry. Removal drops only the slot still owned
-- by the same task identity.
---@param owner integer|table<string, unknown> transient owning task behind the overlay
---@param patch table<string, unknown> source register values under overlay
function BattleScene:applyTaskScalarPatch(owner, patch)
  assert(not self._released, "released scenes apply no scalar overlay")
  assert(
    (type(owner) == "number" and owner % 1 == 0 and owner >= 1) or type(owner) == "table",
    "scalar overlays name their owning task"
  )
  assert(type(patch) == "table", "scalar overlays read source register values")
  self._taskScalarPatches[owner] = checkedScalarPatch(patch)
  self._taskScalarPatchClock = self._taskScalarPatchClock + 1
  self._taskScalarPatchOrder[owner] = self._taskScalarPatchClock
end

-- Removes one task-owned register overlay only while the same task
-- still owns the slot; a newer overlay or an empty slot stays
-- untouched. Silent by design, mirroring the picture overlay path.
---@param owner integer|table<string, unknown> transient owning task behind the overlay
function BattleScene:removeTaskScalarPatch(owner)
  if self._released then
    return
  end
  if type(owner) ~= "number" and type(owner) ~= "table" then
    return
  end
  self._taskScalarPatches[owner] = nil
  self._taskScalarPatchOrder[owner] = nil
end

-- Returns a detached copy of one task-owned register overlay, if one is
-- active for the owning task.
---@param owner integer|table<string, unknown> transient owning task behind the overlay
---@return table<string, unknown>? detached register overlay view
function BattleScene:taskScalarPatch(owner)
  assert(not self._released, "released scenes expose no scalar overlay")
  local patch = self._taskScalarPatches[owner]
  if patch == nil then
    return nil
  end
  return checkedScalarPatch(patch)
end

-- Reports the effective blend coefficients behind the newest active
-- scalar patch carrying both coefficient channels, or nil when no
-- blend overlay is live. Hardware holds one BLDALPHA value regardless
-- of which task wrote it last, so the newest publication wins and
-- per-owner lifecycle (apply/remove/teardown) stays untouched.
---@return table<string, unknown>? detached effective blend register view
function BattleScene:blendCoefficients()
  assert(not self._released, "released scenes expose no blend coefficients")
  local newest = nil
  local newestOrder = nil
  for owner, patch in pairs(self._taskScalarPatches) do
    if
      type(patch) == "table"
      and type(patch.blendCoefficientA) == "number"
      and type(patch.blendCoefficientB) == "number"
    then
      local order = self._taskScalarPatchOrder[owner]
      if newest == nil or (type(order) == "number" and (newestOrder == nil or order > newestOrder)) then
        newest = patch
        newestOrder = order
      end
    end
  end
  if newest == nil then
    return nil
  end
  return checkedScalarPatch(newest)
end

-- Drops every active blend-coefficient overlay while leaving unrelated
-- register overlays alone. This is the homologue of the retail blend
-- reset for this task kind: render facts fall back to base alpha until
-- the next blend publishes.
function BattleScene:resetBlendCoefficients()
  assert(not self._released, "released scenes reset no blend coefficients")
  for owner, patch in pairs(self._taskScalarPatches) do
    if
      type(patch) == "table"
      and type(patch.blendCoefficientA) == "number"
      and type(patch.blendCoefficientB) == "number"
    then
      self._taskScalarPatches[owner] = nil
      self._taskScalarPatchOrder[owner] = nil
    end
  end
end

-- Installs the native animation system's default blend, the
-- G2_SetBlendAlpha(NONE, BG0..BG3 | OBJ | BD, 8, 8) that
-- BattleAnimSystem_InitBlend writes at StartMove and ResetBlend. The
-- first-target mask stays empty so every plane keeps its own pixels;
-- the second-target mask lets the 3D layer blend its own alpha and
-- translucent OBJ fragments blend against what lies beneath. The
-- state belongs to the system, not to any task, so occurrence
-- journals never restore it away.
function BattleScene:initAnimationBlend()
  assert(not self._released, "released scenes blend nothing")
  self._animationSystemBlend = {
    blend = { mode = "alpha", eva = 8, evb = 8, evy = 0 },
    firstTarget = {},
    secondTarget = { world3d = true, window = true, transition = true, battlefield = true, backdrop = true },
    objTargets = { second = true },
  }
end

-- Restores the native default blend, BattleSystem_SetDefaultBlend's
-- G2_BlendNone at animation teardown: no color effect is active, so
-- every plane and fragment keeps its own pixels.
function BattleScene:setDefaultAnimationBlend()
  assert(not self._released, "released scenes blend nothing")
  self._animationSystemBlend = nil
end

-- Returns a detached per-activation presentation view, if one is active.
---@param battler table<string, unknown> activation whose view is read
---@return table<string, unknown>? detached presentation view
function BattleScene:pictureState(battler)
  assert(not self._released, "released scenes expose no picture state")
  assert(type(battler) == "table" and type(battler.combatant) == "number", "picture state uses an activation identity")
  local key = entryKey(battler)
  local owned = self._pictureStates[key]
  local slot = self._taskPicturePatches[key]
  if owned == nil and slot == nil then
    return nil
  end
  local merged = owned ~= nil and copyPictureState(owned.current) or {}
  if slot ~= nil then
    local overlay = copyPictureState(slot.patch)
    for field, value in pairs(overlay) do
      merged[field] = value
    end
  end
  return merged
end

-- The portrait selector the activation currently displays: the merged
-- picture state wins, then the selector the latest observed battler
-- facts carried. Copy creation and facing reloads read it so a copy
-- freezes the displayed portrait instead of the live one.
---@param battler table<string, unknown> activation whose displayed portrait is read
---@return string? displayed portrait selector, absent before a selector is known
function BattleScene:displayedPortraitSelector(battler)
  assert(not self._released, "released scenes expose no displayed portrait")
  assert(
    type(battler) == "table" and type(battler.combatant) == "number",
    "displayed portraits use an activation identity"
  )
  local state = self:pictureState(battler)
  if state ~= nil and type(state.portraitSelector) == "string" then
    return state.portraitSelector
  end
  local entry = self._entries[entryKey(battler)]
  return entry ~= nil and entry.portraitSelector or nil
end

-- The same per-activation presentation view as pictureState, written into
-- one scene-owned record per activation that the next read of that
-- activation rewrites: per-frame readers copy its fields out immediately
-- instead of allocating a detached view every frame.
---@param battler table<string, unknown> activation whose view is read
---@return table<string, unknown>? scene-owned presentation view, valid until the next read of this activation
function BattleScene:pictureStateView(battler)
  assert(not self._released, "released scenes expose no picture state")
  assert(type(battler) == "table" and type(battler.combatant) == "number", "picture state uses an activation identity")
  local key = entryKey(battler)
  local owned = self._pictureStates[key]
  local slot = self._taskPicturePatches[key]
  if owned == nil and slot == nil then
    return nil
  end
  local views = self._pictureStateViews
  if views == nil then
    views = {}
    self._pictureStateViews = views
  end
  local record = views[key]
  if record == nil then
    record = {}
    views[key] = record
  end
  for field in pairs(record) do
    if (owned == nil or owned.current[field] == nil) and (slot == nil or slot.patch[field] == nil) then
      record[field] = nil
    end
  end
  if owned ~= nil then
    writePictureState(record, owned.current)
  end
  if slot ~= nil then
    writePictureState(record, slot.patch)
  end
  return record
end

-- Restores the presentation snapshot captured by the first source patch.
---@param battler table<string, unknown> activation being restored
---@return table<string, unknown>? detached restored presentation snapshot
function BattleScene:restorePictureState(battler)
  assert(not self._released, "released scenes restore no picture state")
  assert(
    type(battler) == "table" and type(battler.combatant) == "number",
    "picture restore uses an activation identity"
  )
  local key = entryKey(battler)
  local owned = self._pictureStates[key]
  if owned == nil then
    return nil
  end
  owned.current = copyPictureState(owned.base)
  if owned.animation ~= nil then
    self._pictureAnimations[key] = copyPictureTask(owned.animation)
  else
    self._pictureAnimations[key] = nil
  end
  return copyPictureState(owned.base)
end

-- Writes one persistent native picture write for an activation: canonical
-- center, affine, visibility and palette fields survive task retirement
-- until an explicit reset. The saved values before the write are
-- journaled behind the owner so cancellation restores them, and the
-- write drops the same-named task fields below it: a saved write is the
-- newest word on its fields, exactly like a retail attribute write.
---@param owner table<string, unknown>|integer owning task behind the write
---@param activation table<string, unknown> activation receiving the write
---@param patch table<string, unknown> source picture attributes to persist
function BattleScene:writeBattlerAnimation(owner, activation, patch)
  assert(not self._released, "released scenes persist no picture writes")
  assert(
    type(activation) == "table" and type(activation.combatant) == "number",
    "picture writes use an activation identity"
  )
  assert(type(patch) == "table", "picture writes read source attributes")
  local key = entryKey(activation)
  local owned = self._pictureStates[key]
  local saved = owned ~= nil and copyPictureState(owned.current) or pictureStateFrom(activation)
  local journal = self._animationJournals[owner]
  if journal == nil then
    journal = {}
    self._animationJournals[owner] = journal
  end
  for field in pairs(patch) do
    journal[#journal + 1] = { key = key, field = field, had = saved[field] ~= nil, old = saved[field] }
  end
  local slot = self._taskPicturePatches[key]
  if slot ~= nil then
    for field in pairs(patch) do
      slot.patch[field] = nil
      slot.owners[field] = nil
    end
    clearEmptySlot(self._taskPicturePatches, key, slot)
  end
  self:applyPictureState(activation, patch)
end

-- Persists the fields one task still owns into the saved picture state
-- under a journal owner, then drops the task's patch: a completing
-- persisting task (a lunge, a slide, a reset) keeps its terminal values
-- exactly like a retail attribute write, without leaving them in the
-- transient layer a later task could drop. The stepped palette fade
-- commits in its stepped form, which the source patch checker would
-- reject, so it lands in the saved state directly behind the same
-- journal. Silent when the task holds no fields.
---@param owner integer|table<string, unknown> task behind the transient patch
---@param journalOwner table<string, unknown>|integer owner behind the saved write
---@param battler table<string, unknown> activation behind the patch
function BattleScene:commitTaskPicturePatch(owner, journalOwner, battler)
  if self._released then
    return
  end
  if type(battler) ~= "table" or type(battler.combatant) ~= "number" then
    return
  end
  local key = entryKey(battler)
  local slot = self._taskPicturePatches[key]
  if slot == nil then
    return
  end
  local subset = {}
  for field, holder in pairs(slot.owners) do
    if holder == owner then
      subset[field] = slot.patch[field]
    end
  end
  if next(subset) == nil then
    return
  end
  journalOwner = journalOwner or owner
  local fade = subset.paletteFade
  subset.paletteFade = nil
  if fade ~= nil then
    fade = copyPictureState({ paletteFade = fade }).paletteFade
    local owned = self._pictureStates[key]
    local savedFade = owned ~= nil and owned.current.paletteFade or nil
    local journal = self._animationJournals[journalOwner]
    if journal == nil then
      journal = {}
      self._animationJournals[journalOwner] = journal
    end
    journal[#journal + 1] = {
      key = key,
      field = "paletteFade",
      had = savedFade ~= nil,
      old = savedFade ~= nil and copyPictureState({ paletteFade = savedFade }).paletteFade or nil,
    }
  end
  if next(subset) ~= nil then
    self:writeBattlerAnimation(journalOwner, battler, subset)
  end
  if fade ~= nil then
    if self._pictureStates[key] == nil then
      self:applyPictureState(battler, {})
    end
    self._pictureStates[key].current.paletteFade = fade
    slot = self._taskPicturePatches[key]
    if slot ~= nil then
      slot.patch.paletteFade = nil
      slot.owners.paletteFade = nil
    end
  end
  self:removeTaskPicturePatch(owner, battler)
end

-- Restores the saved fields one owner persisted on one activation,
-- newest write first so a field written twice returns to its first
-- saved value. Silent when nothing is journaled.
---@param owner table<string, unknown>|integer owning task behind the restore
---@param activation table<string, unknown> activation behind the restore
function BattleScene:restoreBattlerAnimation(owner, activation)
  if self._released then
    return
  end
  local journal = self._animationJournals[owner]
  if journal == nil then
    return
  end
  local key = entryKey(activation)
  local remaining = {}
  for index = #journal, 1, -1 do
    local record = journal[index]
    if record.key == key then
      local owned = self._pictureStates[key]
      if owned ~= nil then
        if record.had then
          owned.current[record.field] = record.old
        else
          owned.current[record.field] = nil
        end
      end
    else
      remaining[#remaining + 1] = record
    end
  end
  if #remaining == 0 then
    self._animationJournals[owner] = nil
  else
    local ordered = {}
    for index = #remaining, 1, -1 do
      ordered[#ordered + 1] = remaining[index]
    end
    self._animationJournals[owner] = ordered
  end
end

-- Restores every saved field one journal owner persisted, newest write
-- first: occurrence cancellation returns each battler to the state its
-- own writes replaced, without touching other owners' writes.
---@param owner table<string, unknown>|integer owning task behind the restore
function BattleScene:restoreBattlerAnimations(owner)
  if self._released then
    return
  end
  local journal = self._animationJournals[owner]
  if journal == nil then
    return
  end
  for index = #journal, 1, -1 do
    local record = journal[index]
    local owned = self._pictureStates[record.key]
    if owned ~= nil then
      if record.had then
        owned.current[record.field] = record.old
      else
        owned.current[record.field] = nil
      end
    end
  end
  self._animationJournals[owner] = nil
end

-- Writes one independent animation plane binding for an engine: the main
-- engine carries world3d/BG0 while the sub engine carries menu/BG0, and
-- the other five role names are shared but independently bound.
---@param owner table<string, unknown>|integer owning task behind the write
---@param engine string "main" or "sub" engine behind the plane
---@param plane string semantic plane role behind the binding
---@param patch table<string, unknown> binding/enabled/priority/scroll/offsets/palette binding
function BattleScene:writeAnimationPlane(owner, engine, plane, patch)
  assert(not self._released, "released scenes write no animation planes")
  assert(engine == "main" or engine == "sub", "animation planes belong to one engine")
  assert(type(plane) == "string" and plane ~= "", "animation planes name their semantic role")
  assert(type(patch) == "table", "animation planes read their binding")
  local planes = self._animationPlanes[engine]
  if planes == nil then
    planes = {}
    self._animationPlanes[engine] = planes
  end
  local current = planes[plane]
  if type(current) ~= "table" then
    current = {}
    planes[plane] = current
  end
  local journal = self._animationJournals[owner]
  if journal == nil then
    journal = {}
    self._animationJournals[owner] = journal
  end
  for field, value in pairs(patch) do
    journal[#journal + 1] =
      { plane = engine .. "/" .. plane, field = field, had = current[field] ~= nil, old = current[field] }
    current[field] = value
  end
end

-- BrightnessFlash plane mask (battle_anim_system.c
-- StartBrightnessFade): BG2 | BG3 | OBJ | BD screen brightness.
local BRIGHTNESS_FLASH_PLANES = { transition = true, battlefield = true, objects = true, backdrop = true }

-- Writes animation compositor state for an engine: blend, windows,
-- brightness and mosaic fields with source widths and mode semantics.
---@param owner table<string, unknown>|integer owning task behind the write
---@param engine string "main" or "sub" engine behind the state
---@param patch table<string, unknown> blend/window/brightness/mosaic fields
function BattleScene:writeAnimationCompositor(owner, engine, patch)
  assert(not self._released, "released scenes write no compositor state")
  assert(engine == "main" or engine == "sub", "compositor state belongs to one engine")
  assert(type(patch) == "table", "compositor writes read their fields")
  local state = self._animationCompositor[engine]
  if type(state) ~= "table" then
    state = {}
    self._animationCompositor[engine] = state
  end
  local journal = self._animationJournals[owner]
  if journal == nil then
    journal = {}
    self._animationJournals[owner] = journal
  end
  for field, value in pairs(patch) do
    journal[#journal + 1] = { compositor = engine, field = field, had = state[field] ~= nil, old = state[field] }
    state[field] = value
  end
  if engine == "main" and type(patch.brightnessSteps) == "number" then
    local steps = math.floor(patch.brightnessSteps)
    if steps > 0 then
      self._brightnessFlash = {
        fresh = true,
        steps = steps,
        phase = "in",
        cur = 0,
        target = 16,
        dir = 1,
        intPart = math.floor(16 / steps),
        fracPart = 16 % steps,
        fracCount = 0,
      }
      state.brightness = { mode = "up", coefficient = 0, planes = BRIGHTNESS_FLASH_PLANES }
    else
      self._brightnessFlash = nil
      state.brightness = { mode = "none", coefficient = 0, planes = BRIGHTNESS_FLASH_PLANES }
    end
  end
end

-- Restores animation compositor fields one owner wrote while it still
-- owns them: later owner writes are never restored away. Silent when
-- nothing is journaled. Battle-background palette fades own their
-- battlefield fade exactly like picture writes own their overlays, so
-- cancellation mid-fade never strands a darkened battlefield.
---@param owner table<string, unknown>|integer owning task behind the restore
---@param engine string "main" or "sub" engine behind the state
function BattleScene:restoreAnimationCompositor(owner, engine)
  if self._released then
    return
  end
  local journal = self._animationJournals[owner]
  if journal == nil then
    return
  end
  local state = self._animationCompositor[engine]
  local remaining = {}
  for index = #journal, 1, -1 do
    local record = journal[index]
    if type(record) == "table" and record.compositor == engine then
      if state ~= nil then
        if record.had then
          state[record.field] = record.old
        else
          state[record.field] = nil
        end
      end
    else
      remaining[#remaining + 1] = record
    end
  end
  if #remaining == 0 then
    self._animationJournals[owner] = nil
  else
    local ordered = {}
    for index = #remaining, 1, -1 do
      ordered[#ordered + 1] = remaining[index]
    end
    self._animationJournals[owner] = ordered
  end
end

-- Main-compositor fields the native end-of-animation command resets:
-- the BG priorities and the BG2/BG3 scroll registers.
local BACKGROUND_RESET_FIELDS = {
  priority = true,
  bgScrollX = true,
  bgScrollY = true,
  bgScrollDx = true,
  bgScrollDy = true,
}

-- Undoes one owner's main-engine background writes the way the native
-- end-of-animation command resets them (battle_anim_system.c): the BG2
-- character data and tilemap clear, the BG priorities return to their
-- stored values, and the BG2/BG3 scroll registers return to zero. Every
-- other compositor field the owner wrote stays in place.
---@param owner table<string, unknown>|integer|string owning occurrence behind the reset
function BattleScene:restoreAnimationBackgrounds(owner)
  if self._released then
    return
  end
  local journal = self._animationJournals[owner]
  if journal == nil then
    return
  end
  local planes = self._animationPlanes.main or {}
  local compositor = self._animationCompositor.main or {}
  local remaining = {}
  for index = #journal, 1, -1 do
    local record = journal[index]
    local target = nil
    if record.plane ~= nil and record.plane:sub(1, 5) == "main/" then
      target = planes[record.plane:sub(6)]
    elseif record.compositor == "main" and BACKGROUND_RESET_FIELDS[record.field] == true then
      target = compositor
    end
    if target ~= nil then
      if record.had then
        target[record.field] = record.old
      else
        target[record.field] = nil
      end
    else
      remaining[#remaining + 1] = record
    end
  end
  if #remaining == 0 then
    self._animationJournals[owner] = nil
  else
    local ordered = {}
    for index = #remaining, 1, -1 do
      ordered[#ordered + 1] = remaining[index]
    end
    self._animationJournals[owner] = ordered
  end
end

-- Writes the full 192-row source scanline buffer in native row order for
-- the main-engine 2D layer whose offset registers the buffer drives.
-- Wave rows differ across scanlines instead of shifting one viewport.
---@param rows table<integer, table<string, integer>> per-row offsets, exactly 192 entries
---@param layer string "battlefield" (BG3) or "transition" (BG2) role behind the offset registers
function BattleScene:writeScanlineRows(rows, layer)
  assert(not self._released, "released scenes write no scanline rows")
  assert(type(rows) == "table" and #rows == 192, "scanline writes cover every visible scanline")
  assert(layer == "battlefield" or layer == "transition", "scanline writes name their main-engine BG layer")
  local store = self._scanlineStore
  if store == nil then
    store = {}
    for index = 1, 192 do
      store[index] = { x = 0, y = 0 }
    end
    self._scanlineStore = store
  end
  for index = 1, 192 do
    local row = rows[index]
    assert(type(row) == "table", "scanline rows carry their per-row offsets")
    local slot = store[index]
    slot.x = row.x or 0
    slot.y = row.y or 0
  end
  self._scanlineRows = store
  self._scanlineLayer = layer
end

-- Frees the scanline override, as the native task frees its HBlank
-- scanline effect on retirement.
function BattleScene:clearScanlineRows()
  assert(not self._released, "released scenes clear no scanline rows")
  self._scanlineRows = nil
  self._scanlineLayer = nil
end

-- Installs the active script-wrapper root display policy: the wrapper
-- applies the admitted root's immutable policy on entry and restores
-- the default on its source-defined exit or exceptional cancel. The
-- first field suspends source healthbar updates; it never hides the
-- HUD. The second field names the battler G3 refresh the source
-- performs around script-invoked roots; the animation tasks own every
-- picture write in this engine, so the frame carries it as explicit
-- wrapper state for the composition consumer.
---@param policy table<string, boolean> detached root display policy under installation
function BattleScene:setWrapperDisplayPolicy(policy)
  assert(not self._released, "released scenes install no wrapper policy")
  assert(type(policy) == "table", "wrapper policy stays a record")
  assert(
    type(policy.suspendHealthbarUpdates) == "boolean" and type(policy.updateBattlerG3) == "boolean",
    "wrapper policy carries its two named booleans"
  )
  self._wrapperDisplayPolicy = {
    suspendHealthbarUpdates = policy.suspendHealthbarUpdates,
    updateBattlerG3 = policy.updateBattlerG3,
  }
end

-- Returns a detached copy of the active script-wrapper root display
-- policy for diagnosis without mutating scene state.
---@return table<string, boolean> detached active wrapper display policy
function BattleScene:wrapperDisplayPolicy()
  assert(not self._released, "released scenes report no wrapper policy")
  return {
    suspendHealthbarUpdates = self._wrapperDisplayPolicy.suspendHealthbarUpdates == true,
    updateBattlerG3 = self._wrapperDisplayPolicy.updateBattlerG3 == true,
  }
end

-- Rewrites one published animation table in place from scene state:
-- nested tables down to six levels copy into the destination's own
-- tables (reused across frames), deeper ones are shared, and fields the
-- source no longer carries are dropped.
---@param into table<unknown, unknown> producer-owned destination
---@param source table<unknown, unknown> scene state under publication
---@param depth integer nesting depth of the source table
---@return table<unknown, unknown> the destination
local function copyFrameInto(into, source, depth)
  for field in pairs(into) do
    if source[field] == nil then
      into[field] = nil
    end
  end
  for field, entry in pairs(source) do
    if type(entry) == "table" and depth < 6 then
      local child = into[field]
      if not frameTables[child] then
        child = frameTable()
      end
      into[field] = copyFrameInto(child, entry, depth + 1)
    else
      into[field] = entry
    end
  end
  return into
end

-- Idle scanline rows: every frame without a scanline effect publishes this
-- one read-only all-zero table instead of building 192 fresh rows twice.
local IDLE_SCANLINE_ROWS = {}
for index = 1, 192 do
  IDLE_SCANLINE_ROWS[index] = { x = 0, y = 0 }
end

local EMPTY = {}
local ENGINES = { "main", "sub" }

-- Copies the active scanline offsets into one reused 192-row buffer.
---@param buffer table<integer, { x: integer, y: integer }>? reused rows, nil before the first scanline frame
---@param rows table<integer, { x: integer, y: integer }> active scene rows
---@return table<integer, { x: integer, y: integer }> written rows
local function writeScanlines(buffer, rows)
  if buffer == nil then
    buffer = {}
    for index = 1, 192 do
      buffer[index] = { x = 0, y = 0 }
    end
  end
  for index = 1, 192 do
    local row = rows[index]
    local slot = buffer[index]
    slot.x = row ~= nil and row.x or 0
    slot.y = row ~= nil and row.y or 0
  end
  return buffer
end

-- Returns the animation frame for the renderer: main and sub engine
-- planes, base and working palettes, battler pictures, OBJ instances,
-- detached pre-calc particle geometry, the source scanline buffer and the
-- wrapper display policy. The record and its nested tables belong to the
-- scene and are rewritten in place by the next call: it stays valid for
-- the current frame only, and mutating it never affects scene state.
-- Idle scanline rows are a shared read-only table.
---@return table<string, unknown> scene-owned source frame, valid until the next call
function BattleScene:animationFrame()
  assert(not self._released, "released scenes publish no animation frame")
  local frame = self._frameOut
  if frame == nil then
    frame = { pictures = {}, particles = {}, displayPolicy = {}, mosaic = {} }
    self._frameOut = frame
  end
  for _, engine in ipairs(ENGINES) do
    local slot = frame[engine]
    if slot == nil then
      slot = { planes = {}, compositor = {} }
      frame[engine] = slot
    end
    copyFrameInto(slot.planes, self._animationPlanes[engine] or EMPTY, 1)
    copyFrameInto(slot.compositor, self._animationCompositor[engine] or EMPTY, 1)
    if engine == "main" and type(self._animationSystemBlend) == "table" then
      local blend = slot.systemBlend
      if not frameTables[blend] then
        blend = frameTable()
      end
      slot.systemBlend = copyFrameInto(blend, self._animationSystemBlend, 1)
    elseif engine == "main" then
      slot.systemBlend = self._animationSystemBlend
    end
  end
  local pictures = frame.pictures
  for key, record in pairs(pictures) do
    local owned = self._pictureStates[key]
    local slot = self._taskPicturePatches[key]
    if owned == nil and slot == nil then
      pictures[key] = nil
    else
      for field in pairs(record) do
        if (owned == nil or owned.current[field] == nil) and (slot == nil or slot.patch[field] == nil) then
          record[field] = nil
        end
      end
    end
  end
  for key, owned in pairs(self._pictureStates) do
    local record = pictures[key]
    if record == nil then
      record = {}
      pictures[key] = record
    end
    writePictureState(record, owned.current)
  end
  for key, slot in pairs(self._taskPicturePatches) do
    local record = pictures[key]
    if record == nil then
      record = {}
      pictures[key] = record
    end
    writePictureState(record, slot.patch)
  end
  if type(self._scanlineRows) == "table" then
    self._scanlineOut = writeScanlines(self._scanlineOut, self._scanlineRows)
    self._scanlineBufferOut = writeScanlines(self._scanlineBufferOut, self._scanlineRows)
    frame.scanlines = self._scanlineOut
    frame.scanlineBuffer = self._scanlineBufferOut
  else
    frame.scanlines = IDLE_SCANLINE_ROWS
    frame.scanlineBuffer = IDLE_SCANLINE_ROWS
  end
  local mainCompositor = self._animationCompositor.main or EMPTY
  local subCompositor = self._animationCompositor.sub or EMPTY
  copyFrameInto(frame.mosaic, mainCompositor.mosaic or subCompositor.mosaic or EMPTY, 1)
  frame.scanlineLayer = self._scanlineLayer or "battlefield"
  frame.backgroundLayerInstalled = #self._backgroundLayers > 0
  for index in pairs(frame.particles) do
    frame.particles[index] = nil
  end
  if self._stripe ~= nil then
    local stripe = frame.stripe or {}
    stripe.raster = self._stripe.rasterizer:render()
    stripe.scrollX = self._stripe.scrollX
    stripe.scrollY = self._stripe.scrollY
    frame.stripe = stripe
  else
    frame.stripe = nil
  end
  if self._objWindowSilhouette ~= nil then
    local silhouette = frame.objWindowSilhouette or {}
    silhouette.combatant = self._objWindowSilhouette.combatant
    silhouette.activation = self._objWindowSilhouette.activation
    frame.objWindowSilhouette = silhouette
  else
    frame.objWindowSilhouette = nil
  end
  frame.displayPolicy.suspendHealthbarUpdates = self._wrapperDisplayPolicy.suspendHealthbarUpdates == true
  frame.displayPolicy.updateBattlerG3 = self._wrapperDisplayPolicy.updateBattlerG3 == true
  return frame
end

-- Observes displayed battlers without advancing or starting controller tasks.
-- Send-out policy calls startEntry at its source event boundary.
---@param battlers table<integer, table<string, unknown>> displayed battler facts under observation
function BattleScene:observe(battlers)
  assert(not self._released, "released scenes observe nothing")
  assert(type(battlers) == "table", "observation reads its displayed battlers")
  if not self._opened then
    if #battlers == 0 then
      return
    end
    for _, battler in ipairs(battlers) do
      if type(battler) == "table" and type(battler.combatant) == "number" then
        self._entries[entryKey(battler)] = {
          visible = battler.visible ~= false,
          phase = "complete",
          portraitSelector = type(battler.portraitSelector) == "string" and battler.portraitSelector or nil,
        }
      end
    end
    self._opened = true
    return
  end
  for _, battler in ipairs(battlers) do
    if type(battler) == "table" and type(battler.combatant) == "number" then
      local key = entryKey(battler)
      local visible = battler.visible ~= false
      local known = self._entries[key]
      if known == nil then
        known = { visible = visible, phase = "complete" }
        self._entries[key] = known
      elseif known.visible == true and not visible then
        known.visible = false
      end
      if type(battler.portraitSelector) == "string" then
        known.portraitSelector = battler.portraitSelector
      end
    end
  end
end

-- Installs the native Pokepic task for an appearance and returns its
-- current frame/offset. The source script is immutable C03 data; task
-- timers and loop counters belong to this activation.
---@param battler table<string, unknown> displayed battler identity
---@param animation table<string, unknown> ten source PokepicAnimScript records
---@return { frame: integer, xOffset: integer, active: boolean, step: integer, delay: integer } scene-owned pose, rewritten by the next pose read of this activation
function BattleScene:picturePose(battler, animation)
  assert(not self._released, "released scenes expose no picture pose")
  assert(type(battler) == "table" and type(battler.combatant) == "number", "picture tasks use an activation identity")
  assert(
    type(animation) == "table" and type(animation.steps) == "table" and #animation.steps == 10,
    "picture tasks use ten source steps"
  )
  local key = entryKey(battler)
  local task = self._pictureAnimations[key]
  if task == nil or task.animation ~= animation then
    local first = animation.steps[1]
    local stopped = first.next == -1
    task = {
      animation = animation,
      step = 0,
      frame = stopped and 0 or first.next,
      delay = stopped and 0 or first.duration,
      xOffset = stopped and 0 or first.xOffset,
      active = not stopped,
      loops = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    }
    self._pictureAnimations[key] = task
  end
  local poses = self._picturePoseViews
  if poses == nil then
    poses = {}
    self._picturePoseViews = poses
  end
  local pose = poses[key]
  if pose == nil then
    pose = {}
    poses[key] = pose
  end
  pose.frame = task.frame
  pose.xOffset = task.xOffset
  pose.active = task.active
  pose.step = task.step
  pose.delay = task.delay
  return pose
end

-- Restarts the native Pokepic task exactly like Pokepic_StartAnim: the
-- loop counters clear and the task replays the first authored step from
-- its full delay. Retail calls this at each send-out and encounter
-- arrival alongside the scripted motion and cry; the cell task alone
-- never self-restarts once its stop sentinel retires it.
---@param battler table<string, unknown> displayed battler identity
---@param animation table<string, unknown> ten source PokepicAnimScript records
---@return { frame: integer, xOffset: integer, active: boolean, step: integer, delay: integer } restarted pose
function BattleScene:startPictureAnimation(battler, animation)
  assert(not self._released, "released scenes start no picture task")
  assert(type(battler) == "table" and type(battler.combatant) == "number", "picture tasks use an activation identity")
  assert(
    type(animation) == "table" and type(animation.steps) == "table" and #animation.steps == 10,
    "picture tasks use ten source steps"
  )
  local key = entryKey(battler)
  local first = animation.steps[1]
  local stopped = first.next == -1
  local task = {
    animation = animation,
    step = 0,
    frame = stopped and 0 or first.next,
    delay = stopped and 0 or first.duration,
    xOffset = stopped and 0 or first.xOffset,
    active = not stopped,
    loops = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
  }
  self._pictureAnimations[key] = task
  return {
    frame = task.frame,
    xOffset = task.xOffset,
    active = task.active,
    step = task.step,
    delay = task.delay,
  }
end

-- Starts the baked send-out motion for an appearance: the program cursor
-- replays from its first sample after the header delay. Retail starts the
-- scripted Pokepic motion alongside the cell task and cry at each
-- send-out and encounter arrival; the short task always runs to its
-- terminal sample, which the pose keeps holding like the restored
-- picture origin.
---@class BattleScene.PictureMotionSample one run-length send-out motion delta
---@field durationTicks integer hold ticks for this delta
---@field dx number horizontal delta in native pixels
---@field dy number vertical delta in native pixels
---@field scaleX number horizontal affine scale factor
---@field scaleY number vertical affine scale factor
---@field rotationTurns number rotation in full turns
---@field visible boolean whether the picture renders on this delta
---@field paletteBlend? { target: { r: integer, g: integer, b: integer }, coefficient: integer } active palette blend, absent when unblended
---@class BattleScene.PictureMotionProgram baked motion program with run-length samples
---@field samples BattleScene.PictureMotionSample[] run-length motion deltas in order
---@class BattleScene.PictureMotionTask live send-out motion cursor over a baked program
---@field samples BattleScene.PictureMotionSample[] run-length motion deltas in order
---@field index integer one-based cursor into the samples
---@field remaining integer unconsumed ticks on the current sample
---@field delayLeft integer header motion delay ticks before the first sample
---@field active boolean false once the task retires on its terminal sample
---@param battler table<string, unknown> displayed battler identity
---@param program BattleScene.PictureMotionProgram baked motion program with run-length samples
---@param delay integer header motion delay ticks before the first sample
---@return table<string, unknown> initial motion pose
function BattleScene:startPictureMotion(battler, program, delay)
  assert(not self._released, "released scenes start no motion task")
  assert(type(battler) == "table" and type(battler.combatant) == "number", "motion tasks use an activation identity")
  assert(
    type(program) == "table" and type(program.samples) == "table" and #program.samples >= 1,
    "motion tasks play baked program samples"
  )
  assert(type(delay) == "number" and delay % 1 == 0 and delay >= 0, "motion tasks count a header delay")
  local key = entryKey(battler)
  self._pictureMotions[key] = {
    samples = program.samples,
    index = 1,
    remaining = assert(program.samples[1].durationTicks, "motion samples carry a positive duration"),
    delayLeft = delay,
    active = true,
  }
  return assert(self:motionPose(battler), "started motions publish their anchor")
end

-- Reads the current baked motion deltas for one activation, or nil when
-- no send-out motion ever started there. The terminal sample keeps
-- publishing after the task retires, matching the restored origin the
-- source end operation leaves behind.
---@param battler table<string, unknown> displayed battler identity
---@return table<string, unknown>? motion deltas with durationTicks, dx, dy, scaleX, scaleY, rotationTurns, visible, and paletteBlend
function BattleScene:motionPose(battler)
  assert(not self._released, "released scenes expose no motion pose")
  assert(type(battler) == "table" and type(battler.combatant) == "number", "motion tasks use an activation identity")
  local task = self._pictureMotions[entryKey(battler)]
  if task == nil then
    return nil
  end
  if task.delayLeft > 0 then
    return { durationTicks = 1, dx = 0, dy = 0, scaleX = 1, scaleY = 1, rotationTurns = 0, visible = true }
  end
  local sample = assert(task.samples[task.index], "motion cursors stay inside their samples")
  local pose = {
    durationTicks = sample.durationTicks,
    dx = sample.dx,
    dy = sample.dy,
    scaleX = sample.scaleX,
    scaleY = sample.scaleY,
    rotationTurns = sample.rotationTurns,
    visible = sample.visible,
  }
  if sample.paletteBlend ~= nil then
    pose.paletteBlend = {
      target = {
        r = sample.paletteBlend.target.r,
        g = sample.paletteBlend.target.g,
        b = sample.paletteBlend.target.b,
      },
      coefficient = sample.paletteBlend.coefficient,
    }
  end
  return pose
end

---@param task table<string, unknown> native motion task under stepping
local function stepPictureMotion(task)
  if task.active ~= true then
    return
  end
  if task.delayLeft > 0 then
    task.delayLeft = task.delayLeft - 1
    return
  end
  task.remaining = task.remaining - 1
  if task.remaining > 0 then
    return
  end
  if task.index < #task.samples then
    task.index = task.index + 1
    task.remaining = assert(task.samples[task.index].durationTicks, "motion samples carry a positive duration")
  else
    task.active = false
  end
end

---@param task table<string, unknown> native picture task under stepping
local function stepPictureTask(task)
  if task.active ~= true then
    return
  end
  local delay = task.delay --[[@as number]]
  if delay > 0 then
    task.delay = delay - 1
    return
  end
  local animation = task.animation --[[@as table<string, unknown>]]
  local steps = animation.steps --[[@as table[] ]]
  local stepIndex = task.step --[[@as number]] + 1
  while stepIndex < 10 do
    local step = steps[stepIndex + 1]
    if step.next >= -1 then
      break
    end
    local loops = task.loops --[[@as integer[] ]]
    local count = loops[stepIndex + 1] + 1
    loops[stepIndex + 1] = count
    if step.duration == 0 or count == step.duration then
      loops[stepIndex + 1] = 0
      stepIndex = stepIndex + 1
    else
      stepIndex = -2 - step.next
    end
  end
  task.step = stepIndex
  if stepIndex >= 10 or steps[stepIndex + 1].next == -1 then
    task.frame = 0
    task.active = false
    task.xOffset = 0
    task.delay = 0
    return
  end
  local step = steps[stepIndex + 1]
  task.frame = step.next
  task.delay = step.duration
  task.xOffset = step.xOffset
end

---@param fade table<string, unknown> native Pokepic palette-fade task
local function stepPaletteFade(fade)
  if fade.active ~= true then
    return
  end
  local delayCounter = fade.delayCounter --[[@as number]]
  if delayCounter > 0 then
    fade.delayCounter = delayCounter - 1
    return
  end
  local current = fade.current --[[@as number]]
  local finish = fade.finish --[[@as number]]
  fade.intensity = current
  fade.applied = true
  if current == finish then
    fade.active = false
  elseif current > finish then
    fade.current = current - 1
  else
    fade.current = current + 1
  end
  fade.delayCounter = fade.delayLength
end

-- Advances the source picture phase exactly once: Pokepic palette,
-- animation, and baked send-out motion for every activation, both saved
-- and task-owned.
-- Never runs from a draw or read; the native frame hook owns this call.
---@param sourceTick table<string, unknown>? accepted source tick under advancement
function BattleScene:stepAnimationPictures(sourceTick)
  local _ = sourceTick
  assert(not self._released, "released scenes step no picture phase")
  for _, task in pairs(self._pictureAnimations) do
    stepPictureTask(task)
  end
  for _, task in pairs(self._pictureMotions) do
    stepPictureMotion(task)
  end
  for _, state in pairs(self._pictureStates) do
    local fade = state.current.paletteFade
    if fade ~= nil then
      stepPaletteFade(fade)
    end
  end
  for _, slot in pairs(self._taskPicturePatches) do
    local fade = slot.patch.paletteFade
    if fade ~= nil then
      stepPaletteFade(fade)
    end
  end
end

-- Advances the host-owned scene state once: entry movement, effect age
-- and gauges. Picture palette/animation phases belong to the source
-- picture phase behind stepAnimationPictures and never run here.
-- One native brightness-transition step (brightness.c
-- DoBrightnessTransitionStep): the integer part advances every frame
-- and the fractional remainder carries into whole coefficients.
---@param flash table<string, unknown> brightness flash state under advancement
---@return boolean finished true when the transition reached its target
local function stepBrightnessFlash(flash)
  local dir = flash.dir --[[@as integer]]
  local target = flash.target --[[@as integer]]
  local cur = flash.cur --[[@as integer]]
  if cur ~= target and target ~= cur + dir * flash.intPart then
    cur = cur + dir * flash.intPart
    flash.fracCount = flash.fracCount + flash.fracPart
    if flash.fracCount >= flash.steps then
      cur = cur + dir
      if cur ~= target then
        flash.fracCount = flash.fracCount - flash.steps
      else
        flash.cur = cur
        return true
      end
    end
    flash.cur = cur
    return false
  end
  flash.cur = target
  return true
end

-- One native background palette-cycle step (battle_anim_system.c
-- BattleAnimTask_BgPaletteCycle): the first step loads the first
-- palette entry at once, later steps load the next entry once the
-- timer reaches the following entry's duration minus two. Entries
-- patch palette-slot window 144..159 of the installed effect layer.
---@param cycle table<string, unknown> running palette cycle behind advancement
local function stepBackgroundPaletteCycle(cycle)
  local steps = cycle.steps --[[@as table<integer, { duration: integer, colors: table<integer, { r: integer, g: integer, b: integer }> }>]]
  local index = cycle.index --[[@as integer]]
  if cycle.started ~= true then
    cycle.timer = 255
    cycle.started = true
  end
  local timer = cycle.timer --[[@as integer]]
  if timer < steps[index].duration - 2 then
    cycle.timer = timer + 1
    return
  end
  local colors = steps[index].colors
  for slot = 1, 16 do
    cycle.scene:patchBackgroundLayerPalette(cycle.key, 143 + slot, colors[slot])
  end
  cycle.timer = 0
  cycle.index = index >= #steps and 1 or index + 1
end

function BattleScene:stepHostTick()
  assert(not self._released, "released scenes step nothing")
  self._drawTick = self._drawTick + 1
  for _, entry in pairs(self._entries) do
    if entry.phase == "waiting" then
      if assert(entry.wait, "entry wait has its source counter") > 1 then
        entry.wait = entry.wait - 1
      else
        entry.wait = 0
        entry.phase = "moving"
      end
    end
    if entry.phase == "moving" then
      local x = entry.x + assert(entry.stepX, "entry task has its source movement step")
      local targetX = assert(entry.targetX, "entry task has its settled center")
      if (entry.stepX > 0 and x >= targetX) or (entry.stepX < 0 and x <= targetX) then
        entry.x = targetX
        entry.phase = "awaiting-completion"
      else
        entry.x = x
      end
    end
  end
  for _, effect in pairs(self._effects) do
    effect.age = effect.age + 1
  end
  for _, task in pairs(self._gaugeTasks) do
    -- The active wrapper suspends source healthbar updates while its
    -- root runs; the HUD stays visible, only the interpolation holds.
    -- Experience tasks keep their own source cadence beside it.
    if
      task.active and not (self._wrapperDisplayPolicy.suspendHealthbarUpdates == true and task.kind ~= "experience")
    then
      local target = task.target --[[@as number]]
      local current = task.calc --[[@as number]]
      local amount = task.amount --[[@as number]]
      if task.fixedPoint then
        local now = current / 256
        if now == target and current % 256 == 0 then
          task.active = false
        else
          local perPixel = math.floor(
            task.maximum --[[@as number]]
              * 256
              / (
                task.tiles --[[@as number]]
                * 8
              )
          )
          if
            task.delta --[[@as number]]
            < 0
          then
            current = current + perPixel
            if math.floor(current / 256) >= target then
              current = target * 256
            end
          else
            current = current - perPixel
            if current % 256 > 0 then
              now = math.floor(current / 256) + 1
            else
              now = math.floor(current / 256)
            end
            if now <= target then
              current = target * 256
            end
          end
          task.calc = current
          if current == target * 256 then
            task.active = false
          end
        end
      else
        if current == target then
          task.active = false
        elseif
          task.delta --[[@as number]]
          < 0
        then
          task.calc = math.min(target, current + amount)
          if task.calc == target then
            task.active = false
          end
        else
          task.calc = math.max(target, current - amount)
          if task.calc == target then
            task.active = false
          end
        end
      end
    end
  end
  -- Accumulated background scroll velocities and the brightness
  -- flash advance once per host tick beside the entry walks.
  local main = self._animationCompositor.main
  if type(main) == "table" then
    local dx = main.bgScrollDx
    if type(dx) == "number" and dx ~= 0 then
      main.bgScrollX = (main.bgScrollX or 0) + dx
    end
    local dy = main.bgScrollDy
    if type(dy) == "number" and dy ~= 0 then
      main.bgScrollY = (main.bgScrollY or 0) + dy
    end
  end
  local flash = self._brightnessFlash
  if flash ~= nil and type(main) == "table" then
    if flash.fresh == true then
      flash.fresh = nil
    elseif stepBrightnessFlash(flash) then
      if flash.phase == "in" then
        flash.phase = "out"
        flash.target = 0
        flash.dir = -1
        flash.fracCount = 0
        main.brightness = { mode = "up", coefficient = flash.cur, planes = BRIGHTNESS_FLASH_PLANES }
      else
        self._brightnessFlash = nil
        main.brightness = { mode = "none", coefficient = 0, planes = BRIGHTNESS_FLASH_PLANES }
      end
    else
      main.brightness = {
        mode = "up",
        coefficient = flash.cur,
        planes = BRIGHTNESS_FLASH_PLANES,
      }
    end
  end
  -- The background palette cycle advances once per host tick beside
  -- the scroll and flash host state; its first host tick after a
  -- switch load only clears the fresh mark, so the first palette
  -- lands on the tick after the load step.
  local cycle = self._backgroundPaletteCycle
  if type(cycle) == "table" then
    if cycle.fresh == true then
      cycle.fresh = nil
    else
      local installed = false
      for _, layer in ipairs(self._backgroundLayers) do
        if layer.key == cycle.key then
          installed = true
          break
        end
      end
      if installed then
        stepBackgroundPaletteCycle(cycle)
      else
        self._backgroundPaletteCycle = nil
      end
    end
  end
end

-- Advances the whole scene once: host state plus the source picture
-- phase. Non-battle-screen callers keep this single entry point; the
-- battle screen splits the two phases across its native frame hook and
-- host tick instead.
function BattleScene:stepSourceTick()
  self:stepHostTick()
  self:stepAnimationPictures()
end

---@param key string stable task identity under installation
---@param spec { maximum: number, current: number, delta: number, tiles: integer, amount: integer? } source gauge task inputs
---@param kind string? gauge family, health when absent
function BattleScene:startGaugeTask(key, spec, kind)
  assert(not self._released, "released scenes start no gauge tasks")
  assert(type(key) == "string" and key ~= "", "gauge tasks have a stable identity")
  assert(type(spec) == "table", "gauge tasks read their source parameters")
  assert(spec.maximum > 0 and spec.maximum == math.floor(spec.maximum), "gauge maximum is a positive integer")
  assert(spec.current == math.floor(spec.current), "gauge checkpoint is an integer")
  assert(spec.delta == math.floor(spec.delta), "gauge delta is an integer")
  assert(spec.tiles > 0 and spec.tiles == math.floor(spec.tiles), "gauge tile count is a positive integer")
  local current = math.max(0, math.min(spec.maximum, spec.current))
  local target = math.max(0, math.min(spec.maximum, current - spec.delta))
  local fixedPoint = spec.maximum < spec.tiles * 8
  local amount = spec.amount or 1
  assert(amount > 0 and amount == math.floor(amount), "gauge tick amount is a positive integer")
  self._gaugeTasks[key] = {
    kind = kind or "health",
    maximum = spec.maximum,
    tiles = spec.tiles,
    delta = spec.delta,
    target = target,
    calc = fixedPoint and current * 256 or current,
    fixedPoint = fixedPoint,
    amount = amount,
    active = current ~= target,
  }
end

-- The source experience task chooses its per-update amount from the
-- integer pixel distance between the current and target checkpoints.
---@param key string stable task identity under installation
---@param spec { maximum: number, current: number, delta: number } source experience task inputs
function BattleScene:startExpGaugeTask(key, spec)
  assert(type(spec) == "table", "experience tasks read their source parameters")
  assert(spec.maximum > 0 and spec.maximum == math.floor(spec.maximum), "experience span is a positive integer")
  assert(spec.current == math.floor(spec.current), "experience checkpoint is an integer")
  assert(spec.delta == math.floor(spec.delta), "experience delta is an integer")
  local current = math.max(0, math.min(spec.maximum, spec.current))
  local target = math.max(0, math.min(spec.maximum, current - spec.delta))
  local currentPixels = math.floor(current * BattleScene.EXP_PIXELS / spec.maximum)
  local targetPixels = math.floor(target * BattleScene.EXP_PIXELS / spec.maximum)
  local pixelsToGain = math.abs(currentPixels - targetPixels)
  local amount = math.abs(math.modf(spec.delta / math.max(1, pixelsToGain)))
  if amount == 0 then
    amount = 1
  end
  self:startGaugeTask(key, {
    maximum = spec.maximum,
    current = current,
    delta = spec.delta,
    tiles = BattleScene.EXP_TILES,
    amount = amount,
  }, "experience")
end

---@param key string stable task identity under reading
---@return boolean true when a gauge task is still moving
function BattleScene:gaugeTaskActive(key)
  local task = assert(self._gaugeTasks[key], "gauge task identity is installed")
  return task.active --[[@as boolean]]
end

-- Releases the task only after its owner has observed the final checkpoint.
---@param key string completed task identity
function BattleScene:completeGaugeTask(key)
  local task = assert(self._gaugeTasks[key], "gauge task identity is installed")
  assert(not task.active, "gauge tasks complete only after reaching their endpoint")
  self._gaugeTasks[key] = nil
end

---@param key string stable task identity under reading
---@return number displayed integer checkpoint
function BattleScene:gaugeTaskValue(key)
  local task = assert(self._gaugeTasks[key], "gauge task identity is installed")
  local calc = task.calc --[[@as number]]
  return task.fixedPoint and math.floor(calc / 256) or calc
end

---@param key string stable task identity under reading
---@return integer quantized source pixels
function BattleScene:gaugeTaskPixels(key)
  local task = assert(self._gaugeTasks[key], "gauge task identity is installed")
  local maximum = task.maximum --[[@as number]]
  local width = task.tiles --[[@as number]] * 8
  local calc = task.calc --[[@as number]]
  local pixels
  if task.fixedPoint then
    pixels = math.floor(math.floor(calc * width / maximum) / 256)
  else
    pixels = math.floor(calc * width / maximum)
  end
  if
    pixels == 0
    and task.target --[[@as number]]
      > 0
  then
    return 1
  end
  return math.max(0, math.min(width, pixels))
end

-- Turns the task's quantized pixel state into exact character-buffer
-- writes. The caller owns when a task is started and which displayed
-- event checkpoint it receives.
---@param patchSpans table<string, unknown> normalized HUD patch map
---@param key string stable task identity under reading
---@param sideType integer? native health-box side type; required for six-tile health rows
---@return table<integer, { barIndex: integer, tile: integer, sourceTile: integer, fill: integer }> ordered character tile patches
function BattleScene:gaugeTaskPatchTiles(patchSpans, key, sideType)
  local task = assert(self._gaugeTasks[key], "gauge task identity is installed")
  local tileCount = task.tiles --[[@as integer]]
  assert(tileCount == BattleScene.HP_TILES or tileCount == BattleScene.EXP_TILES, "gauge tasks use native bar widths")
  local pixels = self:gaugeTaskPixels(key)
  local fills, remaining = {}, pixels
  for index = 1, tileCount do
    fills[index] = math.min(8, remaining)
    remaining = remaining - fills[index]
  end
  if tileCount == BattleScene.HP_TILES then
    assert(sideType ~= nil, "health patch tasks identify their side type")
    local spanRecord
    for _, candidate in
      ipairs(patchSpans.hp --[[@as table<integer, table<string, unknown>>]])
    do
      if candidate.sideType == sideType then
        spanRecord = candidate
        break
      end
    end
    local spans = assert(spanRecord, "the patch map covers the selected health-box side type").spans
    --[[@as table<integer, { tile: integer, count: integer }?>]]
    local sourceBase = BattleScene.hpComponentBase(BattleScene.hpColorIdx(pixels))
    local patches, barIndex = {}, 0
    for _, span in ipairs(spans) do
      for index = 0, span.count - 1 do
        barIndex = barIndex + 1
        patches[barIndex] = {
          barIndex = barIndex,
          tile = span.tile + index,
          sourceTile = sourceBase + fills[barIndex],
          fill = fills[barIndex],
        }
      end
    end
    assert(barIndex == tileCount, "health patch spans cover the native gauge width")
    return patches
  end

  local patches, barIndex = {}, 0
  local spans = patchSpans.experience --[[@as table<integer, { tile: integer, count: integer }?>]]
  for _, span in ipairs(spans) do
    for index = 0, span.count - 1 do
      barIndex = barIndex + 1
      patches[barIndex] = {
        barIndex = barIndex,
        tile = span.tile + index,
        sourceTile = BattleScene.EXP_BASE + fills[barIndex],
        fill = fills[barIndex],
      }
    end
  end
  assert(barIndex == tileCount, "experience patch spans cover the native gauge width")
  return patches
end

-- Banks accepted seconds toward whole source ticks, stepping once per
-- tick so draws, polls and partial frames never advance the clock.
---@param dt number accepted seconds under banking
function BattleScene:advance(dt)
  assert(not self._released, "released scenes advance nothing")
  assert(type(dt) == "number" and dt == dt and dt >= 0, "scene updates take accepted seconds")
  self._scrollAccum = self._scrollAccum + dt
  while self._scrollAccum + 1e-12 >= BattleScene.SOURCE_FRAME do
    self._scrollAccum = self._scrollAccum - BattleScene.SOURCE_FRAME
    self:stepSourceTick()
  end
end

-- Returns the current source-controller X displacement for one battler.
-- The local controller waits 0x1c updates, steps X by eight pixels, then
-- snaps to the settled edge; the row supplies its direction and endpoint.
---@param battler table<string, unknown> displayed battler facts under reading
---@param row table<string, number> native slot row under reading
---@return number horizontal displacement in native pixels
---@return number vertical displacement in native pixels
function BattleScene:entryOffsetFor(battler, row)
  assert(type(battler) == "table", "entry reads its battler")
  assert(type(row) == "table", "entry reads its slot row")
  local known = nil
  if type(battler.combatant) == "number" then
    known = self._entries[entryKey(battler)]
  end
  if known == nil or known.phase == "complete" then
    return 0, 0
  end
  local settledX = assert(row.settledX, "slot rows carry their settled X") --[[@as number]]
  if known.x == nil then
    return 0, 0
  end
  return known.x - settledX, 0
end

-- Starts the visual part of the native send-out controller when orchestration
-- supplies its source-selected event and movement step.
---@param battler table<string, unknown> activation installed for send-out
---@param row table<string, number> source slot geometry
---@param stepX number signed source horizontal step in native pixels
function BattleScene:startEntry(battler, row, stepX)
  assert(not self._released, "released scenes start no entry task")
  assert(type(battler) == "table" and type(battler.combatant) == "number", "entry tasks use activation identity")
  assert(type(row) == "table", "entry tasks use source slot geometry")
  assert(type(stepX) == "number" and stepX % 1 == 0 and stepX ~= 0, "entry tasks use a signed integer source step")
  local key = entryKey(battler)
  local entry = assert(self._entries[key], "entry tasks target an installed activation")
  entry.visible = true
  entry.phase = "waiting"
  entry.x = assert(row.entryX, "slot geometry carries the spawn X")
  entry.targetX = assert(row.settledX, "slot geometry carries the settled X")
  entry.stepX = stepX
  entry.wait = BattleScene.ENTRY_WAIT_TICKS
end

-- Reports the visual controller phase for the orchestration completion gate.
---@param battler table<string, unknown> activation whose task is read
---@return string phase "waiting", "moving", "awaiting-completion", or "complete"
---@return integer remaining source wait ticks
function BattleScene:entryStatus(battler)
  assert(type(battler) == "table" and type(battler.combatant) == "number", "entry status uses activation identity")
  local entry = self._entries[entryKey(battler)]
  if entry == nil then
    return "complete", 0
  end
  return entry.phase, entry.wait or 0
end

-- Completes the visual controller only after orchestration observes every
-- source completion gate, including an optional follow-up task.
---@param battler table<string, unknown> activation whose task is completed
---@param readiness { battlerReady: boolean, pictureAnimationActive: boolean, followupTaskRequired: boolean, followupTaskComplete: boolean } detached controller observations
---@return boolean true when the entry task completed
function BattleScene:completeEntry(battler, readiness)
  assert(not self._released, "released scenes complete no entry task")
  assert(type(battler) == "table" and type(battler.combatant) == "number", "entry completion uses activation identity")
  assert(type(readiness) == "table", "entry completion receives source controller observations")
  assert(type(readiness.battlerReady) == "boolean", "entry completion carries battler readiness")
  assert(type(readiness.pictureAnimationActive) == "boolean", "entry completion carries picture task state")
  assert(type(readiness.followupTaskRequired) == "boolean", "entry completion carries the source follow-up flag")
  assert(type(readiness.followupTaskComplete) == "boolean", "entry completion carries follow-up task state")
  local entry = assert(self._entries[entryKey(battler)], "entry completion targets an installed activation")
  assert(entry.phase == "awaiting-completion", "entry movement reaches its source completion gate")
  if
    not readiness.battlerReady
    or readiness.pictureAnimationActive
    or (readiness.followupTaskRequired and not readiness.followupTaskComplete)
  then
    return false
  end
  entry.phase = "complete"
  entry.x = nil
  entry.targetX = nil
  entry.stepX = nil
  entry.wait = nil
  return true
end

-- Applies a source background scroll patch to the decoded layer state.
-- Values are native pixels; the layer draws shifted by their negation.
---@param x number horizontal scroll under patching
---@param y number vertical scroll under patching
function BattleScene:applyScrollPatch(x, y)
  assert(not self._released, "released scenes patch nothing")
  assert(type(x) == "number", "scroll patches carry their horizontal pixels")
  assert(type(y) == "number", "scroll patches carry their vertical pixels")
  self._scroll.x = x
  self._scroll.y = y
end

---@return { x: number, y: number } scene-owned current background scroll in native pixels, rewritten by the next call
function BattleScene:scroll()
  local out = self._scrollOut
  if out == nil then
    out = {}
    self._scrollOut = out
  end
  out.x, out.y = self._scroll.x, self._scroll.y
  return out
end

-- Applies a source effect-layer (BG2) scroll patch to the decoded layer
-- state. Values are native pixels; the effect plane draws shifted by
-- their negation, independently of the battlefield (BG3) scroll above.
---@param x number horizontal scroll under patching
---@param y number vertical scroll under patching
function BattleScene:applyEffectScrollPatch(x, y)
  assert(not self._released, "released scenes patch nothing")
  assert(type(x) == "number", "scroll patches carry their horizontal pixels")
  assert(type(y) == "number", "scroll patches carry their vertical pixels")
  self._effectScroll.x = x
  self._effectScroll.y = y
end

---@return { x: number, y: number } scene-owned current effect-layer scroll in native pixels, rewritten by the next call
function BattleScene:effectScroll()
  local out = self._effectScrollOut
  if out == nil then
    out = {}
    self._effectScrollOut = out
  end
  out.x, out.y = self._effectScroll.x, self._effectScroll.y
  return out
end

-- Installs the staged BG3 payload without retaining mutable aliases to its
-- decoded map or palette. Character bytes are immutable and remain shared.
---@param payload { characters: string, baseCharacters: string?, map: { width: integer, height: integer, entries: table[] }, palette: { colors: table[] }, colorMode: "4bpp"|"8bpp" } staged BG3 layer
function BattleScene:installBackground(payload)
  assert(not self._released, "released scenes install nothing")
  assert(type(payload) == "table", "background installation takes staged payload")
  assert(type(payload.characters) == "string", "BG3 payload carries decoded character bytes")
  assert(payload.colorMode == "4bpp" or payload.colorMode == "8bpp", "BG3 payload declares character encoding")
  assert(type(payload.map) == "table" and type(payload.map.entries) == "table", "BG3 payload carries its map")
  assert(
    type(payload.palette) == "table" and type(payload.palette.colors) == "table",
    "BG3 payload carries its palette"
  )
  local entries = {}
  for index, entry in ipairs(payload.map.entries) do
    entries[index] = {
      tile = entry.tile,
      flipH = entry.flipH,
      flipV = entry.flipV,
      palette = entry.palette,
    }
  end
  local colors = {}
  for index, color in ipairs(payload.palette.colors) do
    colors[index] = { r = color.r, g = color.g, b = color.b }
  end
  self._background = {
    characters = payload.characters,
    colorMode = payload.colorMode,
    map = { width = payload.map.width, height = payload.map.height, entries = entries },
    palette = { colors = colors },
  }
  self._backgroundRasterizer = nil
  -- The unbaked intro plane shares the installed map and palette but
  -- keeps its own base characters and rasterizer, so per-frame encounter
  -- fades never disturb the persistent (possibly scrolled) battle layer.
  -- Absent base characters stage no intro plane: callers fall back to the
  -- static intro lease exactly as before.
  if type(payload.baseCharacters) == "string" then
    self._introRasterizer = NitroBg3.new({
      characters = payload.baseCharacters,
      map = payload.map,
      palette = payload.palette,
      colorMode = payload.colorMode,
      transparentZero = false,
    })
  else
    self._introRasterizer = nil
  end
end

-- Patches one zero-based row-major SCRN entry.
---@param index integer zero-based tilemap entry
---@param entry table<string, unknown> normalized BG3 map entry
function BattleScene:patchBackgroundMap(index, entry)
  assert(not self._released, "released scenes patch nothing")
  assert(type(index) == "number" and index % 1 == 0 and index >= 0, "map patches use nonnegative source indices")
  assert(type(entry) == "table", "map patches carry normalized entries")
  local background = assert(self._background, "map patches require an installed BG3 layer")
  local map = background.map --[[@as table<string, unknown>]]
  local entries = map.entries --[[@as table[] ]]
  assert(entries[index + 1] ~= nil, "map patch index lies within the staged tilemap")
  assert(
    type(entry.tile) == "number" and entry.tile % 1 == 0 and entry.tile >= 0 and entry.tile < 1024,
    "map patches carry a 10-bit tile index"
  )
  assert(
    type(entry.palette) == "number" and entry.palette % 1 == 0 and entry.palette >= 0 and entry.palette < 16,
    "map patches carry a 4-bit palette bank"
  )
  assert(type(entry.flipH) == "boolean" and type(entry.flipV) == "boolean", "map patches carry both flip bits")
  entries[index + 1] = { tile = entry.tile, flipH = entry.flipH, flipV = entry.flipV, palette = entry.palette }
  if self._backgroundRasterizer ~= nil then
    self._backgroundRasterizer:patchMap(index, entry)
  end
end

-- Patches one zero-based RGB888 palette entry.
---@param index integer zero-based color index
---@param color table<string, unknown> RGB888 color
function BattleScene:patchBackgroundPalette(index, color)
  assert(not self._released, "released scenes patch nothing")
  assert(type(index) == "number" and index % 1 == 0 and index >= 0, "palette patches use nonnegative source indices")
  assert(type(color) == "table", "palette patches carry RGB colors")
  local background = assert(self._background, "palette patches require an installed BG3 layer")
  local palette = background.palette --[[@as table<string, unknown>]]
  local colors = palette.colors --[[@as table[] ]]
  assert(colors[index + 1] ~= nil, "palette patch index lies within the staged palette")
  for _, channel in ipairs({ color.r, color.g, color.b }) do
    assert(
      type(channel) == "number" and channel % 1 == 0 and channel >= 0 and channel <= 255,
      "RGB888 channels are bytes"
    )
  end
  colors[index + 1] = { r = color.r, g = color.g, b = color.b }
  if self._backgroundRasterizer ~= nil then
    self._backgroundRasterizer:patchPalette(index, color)
  end
end

-- Supplies a detached read snapshot to the local compositor.
---@return table<string, unknown> BG3 payload after source patches
function BattleScene:background()
  local background = assert(self._background, "BG3 access requires an installed layer")
  local entries = {}
  for index, entry in
    ipairs(background.map.entries --[[@as table[] ]])
  do
    entries[index] = { tile = entry.tile, flipH = entry.flipH, flipV = entry.flipV, palette = entry.palette }
  end
  local colors = {}
  for index, color in
    ipairs(background.palette.colors --[[@as table[] ]])
  do
    colors[index] = { r = color.r, g = color.g, b = color.b }
  end
  return {
    characters = background.characters,
    colorMode = background.colorMode,
    map = { width = background.map.width, height = background.map.height, entries = entries },
    palette = { colors = colors },
  }
end

-- Replaces the active BG3 content with one decoded effect load. Removing
-- it restores the prior BG3 payload; color index zero stays transparent to
-- lower hardware planes, never to the old content of the replaced plane.
---@param key string semantic layer identity from the staged effect
---@param payload { character: { depth: integer, tiles: string }, screen: { width: integer, height: integer, entries: table[] }, palette: { colors: table[] } } decoded BG3 slots selected by the animation instruction
function BattleScene:installBackgroundLayer(key, payload)
  assert(not self._released, "released scenes install no layers")
  assert(type(key) == "string" and key ~= "", "effect layers carry a semantic key")
  for _, layer in ipairs(self._backgroundLayers) do
    assert(layer.key ~= key, "effect layer keys are unique within the scene")
  end
  assert(payload.character.depth == 3, "battle effect backgrounds use 4bpp tiled characters")
  assert(type(payload.character.tiles) == "string", "effect BG character slots carry packed tile bytes")
  local screen = payload.screen
  assert(type(screen) == "table", "effect layers carry their staged screen")
  assert(self._background ~= nil, "effect layers require the persistent BG3 scene")
  -- Retail effect backdrops replace BG3 with their own canvas: the
  -- persistent battle plane is 512x256 for scrolling while several effect
  -- backgrounds (including FLY's sky) decode to 256x256. The replacement
  -- renders as-is over the 256x192 viewport, so no canvas equality with
  -- the persistent plane is required. NitroBg3 still enforces tile
  -- alignment and entry coverage for the staged screen itself.
  assert(type(screen.width) == "number", "effect layers carry their screen width")
  assert(type(screen.height) == "number", "effect layers carry their screen height")
  -- Retail effect palettes ride the shared MAIN_BG buffer at slot 0x90
  -- (battle_anim_system.c BattleAnimBackground_LoadGraphics:
  -- PaletteData_LoadNarc(..., PLTTBUF_MAIN_BG, 0x20, 0x90)): sixteen
  -- staged colors land at hardware indices 144..159 while the other 240
  -- keep the persistent battle palette. Screens address hardware banks
  -- directly (every shipped backdrop references bank 9, most mixed with
  -- bank 0), so a bare 16-color palette crashes the rasterizer on any
  -- bank-9 texel (FLY's sky was the first report). Merge exactly like
  -- hardware: start from the persistent 256 and overwrite the effect
  -- window with the first sixteen staged colors (native size 0x20 keeps
  -- only the first sixteen even when the NCLR carries more).
  local staged = payload.palette
  assert(
    type(staged) == "table" and type(staged.colors) == "table" and #staged.colors >= 16,
    "effect layers carry at least sixteen staged palette colors"
  )
  local persistent = self._background.palette
  local baseColors = type(persistent) == "table" and persistent.colors or nil
  local merged = {}
  for index = 1, 256 do
    local base = type(baseColors) == "table" and baseColors[index] or nil
    if type(base) == "table" then
      merged[index] = { r = base.r, g = base.g, b = base.b }
    else
      merged[index] = { r = 0, g = 0, b = 0 }
    end
  end
  for index = 1, 16 do
    local color = staged.colors[index]
    merged[144 + index] = { r = color.r, g = color.g, b = color.b }
  end
  self._backgroundLayers[#self._backgroundLayers + 1] = {
    key = key,
    rasterizer = NitroBg3.new({
      characters = payload.character.tiles,
      map = screen,
      palette = { colors = merged },
      colorMode = "4bpp",
      transparentZero = true,
    }),
  }
end

-- Removes a launch-owned effect layer without changing the persistent BG3.
---@param key string semantic layer identity from the staged effect
function BattleScene:removeBackgroundLayer(key)
  assert(not self._released, "released scenes remove no layers")
  for index, layer in ipairs(self._backgroundLayers) do
    if layer.key == key then
      table.remove(self._backgroundLayers, index)
      local cycle = self._backgroundPaletteCycle
      if type(cycle) == "table" and cycle.key == key then
        self._backgroundPaletteCycle = nil
      end
      return
    end
  end
  error("unknown effect BG layer: " .. key, 0)
end

-- Starts the native background palette cycle (flagged effect
-- backgrounds only) over one installed layer: steps carry a frame
-- duration and sixteen replacement colors for palette indices
-- 144..159, and the cycle loops until it is stopped or its layer
-- leaves the scene.
---@param key string semantic effect layer identity behind the cycle
---@param steps table<integer, { duration: integer, colors: table<integer, { r: integer, g: integer, b: integer }> }> decoded cycle steps
function BattleScene:startBackgroundPaletteCycle(key, steps)
  assert(not self._released, "released scenes cycle no palettes")
  assert(type(key) == "string" and key ~= "", "palette cycles name their effect layer")
  assert(type(steps) == "table" and #steps >= 1, "palette cycles carry at least one step")
  for _, step in ipairs(steps) do
    assert(type(step) == "table" and type(step.duration) == "number", "palette cycle steps carry durations")
    assert(type(step.colors) == "table" and #step.colors >= 16, "palette cycle steps carry sixteen colors")
  end
  self._backgroundPaletteCycle =
    { key = key, steps = steps, index = 1, timer = 0, started = false, fresh = true, scene = self }
end

-- Stops the running background palette cycle, if any.
function BattleScene:stopBackgroundPaletteCycle()
  self._backgroundPaletteCycle = nil
end

-- Applies a source-indexed patch to one installed effect layer.
---@param key string semantic layer identity from the staged effect
---@param index integer zero-based SCRN entry
---@param entry table<string, unknown> normalized map entry
function BattleScene:patchBackgroundLayerMap(key, index, entry)
  assert(not self._released, "released scenes patch no layers")
  local layer = backgroundLayer(self._backgroundLayers, key)
  layer.rasterizer:patchMap(index, entry)
end

-- Applies a source-indexed palette patch to one installed effect layer.
---@param key string semantic layer identity from the staged effect
---@param index integer zero-based palette color
---@param color table<string, unknown> RGB888 color
function BattleScene:patchBackgroundLayerPalette(key, index, color)
  assert(not self._released, "released scenes patch no layers")
  local layer = backgroundLayer(self._backgroundLayers, key)
  layer.rasterizer:patchPalette(index, color)
end

---@return table<string, unknown> active BG3 raster
function BattleScene:backgroundRaster()
  local active = self._backgroundLayers[#self._backgroundLayers]
  if active ~= nil then
    return active.rasterizer:render()
  end
  return self:baseBackgroundRaster()
end

-- Canonical restored BG3 raster behind the capture handoff: native
-- BattleSystem_ReinitMainBgLayers reloads the same battle background
-- (characters backgroundId+3) over black, never whatever effect layer
-- happens to be active. Reads the persistent base layer directly.
---@return table<string, unknown> canonical base BG3 raster
function BattleScene:baseBackgroundRaster()
  if self._backgroundRasterizer == nil then
    local background = assert(self._background, "BG3 access requires an installed layer")
    self._backgroundRasterizer = NitroBg3.new({
      characters = background.characters,
      map = background.map,
      palette = background.palette,
      colorMode = background.colorMode,
      transparentZero = false,
    })
  end
  return self._backgroundRasterizer:render()
end

-- Installs the object-window stripe backdrop behind one panel-slide run:
-- the scrolled stripe tilemap the object window reveals through the
-- affected battler's silhouette (retail BattleAnimTask_ObjWindowBgScroll
-- BG2). Unlike effect background layers it never replaces the
-- persistent battlefield; the renderer draws it on the transition plane
-- under the compositor window masks. Color index zero stays
-- transparent like any effect plane.
---@param payload { characters: string, colorMode: string, map: { width: integer, height: integer, entries: table[] }, palette: { colors: table[] } } decoded stripe slots
function BattleScene:installStripeLayer(payload)
  assert(not self._released, "released scenes install no stripes")
  assert(self._stripe == nil, "stripe layers install once per panel run")
  assert(type(payload) == "table", "stripe layers carry their decoded payload")
  assert(type(payload.characters) == "string", "stripe layers carry packed tile bytes")
  assert(payload.colorMode == "4bpp" or payload.colorMode == "8bpp", "stripe layers declare their encoding")
  assert(type(payload.map) == "table", "stripe layers carry their tilemap")
  local map = payload.map --[[@as table<string, unknown>]]
  assert(
    type(map.width) == "number" and type(map.height) == "number" and type(map.entries) == "table",
    "stripe tilemaps carry their dimensions"
  )
  local entries = map.entries --[[@as table<integer, unknown>]]
  assert(
    type(payload.palette) == "table" and type(payload.palette.colors) == "table",
    "stripe layers carry their palette"
  )
  -- The staged stripe palette carries only its own sixteen colors
  -- while the stripe tilemap references higher banks (bank 8 in every
  -- shipped graphic, matching the file's PMCP bank placement): the
  -- colors ride the highest referenced bank and lower banks stay
  -- transparent, so the isolated raster resolves exactly the texels
  -- the window reveals.
  local staged = payload.palette.colors --[[@as table<integer, unknown>]]
  local topBank = 0
  for _, entry in ipairs(entries) do
    if type(entry) == "table" and type(entry.palette) == "number" and entry.palette > topBank then
      topBank = math.floor(entry.palette)
    end
  end
  local colors = {}
  for index = 1, (topBank + 1) * 16 do
    colors[index] = { r = 0, g = 0, b = 0 }
  end
  if #staged > 16 then
    -- A full staged palette (the battlefield copy behind a
    -- background cross-fade) already carries every bank at its
    -- hardware position; copy it verbatim instead of banking it.
    for index, color in ipairs(staged) do
      local typed = color --[[@as table<string, unknown>]]
      colors[index] = { r = typed.r or 0, g = typed.g or 0, b = typed.b or 0 }
    end
  else
    for index, color in ipairs(staged) do
      if type(color) ~= "table" then
        break
      end
      local slot = topBank * 16 + index
      if slot > (topBank + 1) * 16 then
        break
      end
      local typed = color --[[@as table<string, unknown>]]
      colors[slot] = { r = typed.r or 0, g = typed.g or 0, b = typed.b or 0 }
    end
  end
  self._stripe = {
    rasterizer = NitroBg3.new({
      characters = payload.characters,
      map = { width = map.width, height = map.height, entries = entries },
      palette = { colors = colors },
      colorMode = payload.colorMode,
      transparentZero = true,
    }),
    scrollX = 0,
    scrollY = 0,
  }
end

-- Copies the persistent battlefield plane onto the transition
-- (BG2) plane behind a background blend cross-fade: retail loads
-- the current battle background into BG2 so the blend can mix it
-- against the incoming effect plane on BG3.
function BattleScene:copyBattlefieldToStripe()
  assert(not self._released, "released scenes copy no battlefield")
  local background = assert(self._background, "battlefield copies require the persistent BG3 scene")
  self:installStripeLayer({
    characters = background.characters,
    colorMode = background.colorMode,
    map = background.map,
    palette = background.palette,
  })
end

-- Moves the installed stripe backdrop by native pixels; the renderer
-- draws the transition plane shifted by this offset with wrapping.
---@param x number horizontal stripe scroll in native pixels
---@param y number vertical stripe scroll in native pixels
function BattleScene:setStripeScroll(x, y)
  assert(not self._released, "released scenes scroll no stripes")
  local stripe = assert(self._stripe, "stripe scroll requires an installed stripe layer")
  assert(type(x) == "number" and type(y) == "number", "stripe scroll carries numeric offsets")
  stripe.scrollX, stripe.scrollY = x, y
end

-- Removes the panel stripe backdrop without touching the persistent BG3.
function BattleScene:removeStripeLayer()
  assert(not self._released, "released scenes remove no stripes")
  assert(self._stripe ~= nil, "stripe removal requires an installed stripe layer")
  self._stripe = nil
end

---@return boolean true while a panel stripe layer is installed
function BattleScene:hasStripeLayer()
  return self._stripe ~= nil
end

-- Names the battler whose silhouette feeds the object-window coverage
-- while a panel run owns it; the renderer draws the live portrait
-- shape as window-mode coverage. Nil clears the request.
---@param activation table<string, unknown>? combatant and activation behind the silhouette, absent to clear
function BattleScene:setObjWindowSilhouette(activation)
  assert(not self._released, "released scenes name no silhouette")
  if activation == nil then
    self._objWindowSilhouette = nil
    return
  end
  assert(type(activation.combatant) == "number", "silhouettes retain their source combatant")
  assert(type(activation.activation) == "number", "silhouettes retain their source activation")
  self._objWindowSilhouette = { combatant = activation.combatant, activation = activation.activation }
end

---@return boolean true when a staged BG3 layer is installed
function BattleScene:hasBackground()
  return self._background ~= nil
end

---@return boolean true when the unbaked intro plane is staged for palette fades
function BattleScene:hasIntro()
  return self._introRasterizer ~= nil
end

-- Exposes the unbaked intro plane's immutable index+coverage surface
-- without composing colors: red carries the effective slot with bank
-- and flip applied, green and blue stay zero, and coverage follows the
-- intro transparency policy. Steady reads reuse the cached raster.
---@return table<string, unknown> immutable index intro surface
function BattleScene:introIndexRaster()
  local rasterizer = assert(self._introRasterizer, "intro index raster requires staged base characters")
  assert(not self._released, "released scenes compose no intro planes")
  return rasterizer:indexRaster()
end

-- Composes the unbaked intro plane through 256 staged RGB888 colors:
-- the installed palette when colors is nil, else a per-frame encounter
-- fade. Effect layers never apply here: the intro is the battle-start
-- plane, and the persistent layer keeps its own patched state.
---@param colors table<integer, { r: integer, g: integer, b: integer }>? 256 staged RGB888 colors
---@return table<string, unknown> immutable composed RGBA8 intro surface
function BattleScene:introRaster(colors)
  local rasterizer = assert(self._introRasterizer, "intro raster requires staged base characters")
  assert(not self._released, "released scenes compose no intro planes")
  if colors ~= nil then
    assert(type(colors) == "table" and #colors == 256, "intro fades carry 256 staged colors")
    rasterizer:replacePalette(colors)
  end
  return rasterizer:render()
end

-- Installs one activation's visual record explicitly: unseen hidden
-- arrivals arm their entry, everything else installs settled.
---@param battler table<string, unknown> displayed battler facts under installing
function BattleScene:install(battler)
  assert(not self._released, "released scenes install nothing")
  assert(type(battler) == "table" and type(battler.combatant) == "number", "install takes its battler")
  local key = entryKey(battler)
  if self._entries[key] == nil then
    local visible = battler.visible ~= false
    self._entries[key] = {
      visible = visible,
      phase = "complete",
      portraitSelector = type(battler.portraitSelector) == "string" and battler.portraitSelector or nil,
    }
    self._opened = true
  elseif type(battler.portraitSelector) == "string" then
    self._entries[key].portraitSelector = battler.portraitSelector
  end
end

-- Applies the controller-selected double-player health-box mode to one activation.
---@param battler table<string, unknown> active player activation
---@param sideType integer native side type 2 or 4
---@param mode string source health-box mode
function BattleScene:setHealthBoxMode(battler, sideType, mode)
  assert(not self._released, "released scenes update no health-box modes")
  assert(type(battler) == "table" and type(battler.combatant) == "number", "health-box mode names its activation")
  assert(self._entries[entryKey(battler)] ~= nil, "health-box mode updates an installed activation")
  assert(battler.side == 1, "double-player health-box mode applies to a player activation")
  assert(sideType == 2 or sideType == 4, "health-box mode names a double-player row")
  assert(mode == "gauge" or mode == "numbers", "health-box mode uses a source state")
  self._healthBoxModes[entryKey(battler)] = { sideType = sideType, mode = mode }
end

---@param battler table<string, unknown> active activation whose mode is read
---@return string current source health-box mode
function BattleScene:healthBoxMode(battler)
  assert(not self._released, "released scenes expose no health-box mode")
  assert(type(battler) == "table" and type(battler.combatant) == "number", "health-box mode reads its activation")
  local state = self._healthBoxModes[entryKey(battler)]
  return state ~= nil and state.mode or "gauge"
end

---@param battler table<string, unknown> active activation whose row is read
---@return integer? source side type when an explicit mode is installed
function BattleScene:healthBoxModeSideType(battler)
  assert(not self._released, "released scenes expose no health-box row")
  assert(type(battler) == "table" and type(battler.combatant) == "number", "health-box mode reads its activation")
  local state = self._healthBoxModes[entryKey(battler)]
  return state ~= nil and state.sideType or nil
end

-- Removes one activation's visual record; unknown identities stay silent.
---@param combatant integer combatant identity under removing
---@param activation unknown activation identity under removing
function BattleScene:remove(combatant, activation)
  assert(not self._released, "released scenes remove nothing")
  assert(type(combatant) == "number", "removal takes its combatant")
  self._entries[tostring(combatant) .. ":" .. tostring(activation)] = nil
  self._pictureAnimations[tostring(combatant) .. ":" .. tostring(activation)] = nil
  self._pictureMotions[tostring(combatant) .. ":" .. tostring(activation)] = nil
  self._pictureStates[tostring(combatant) .. ":" .. tostring(activation)] = nil
  self._healthBoxModes[tostring(combatant) .. ":" .. tostring(activation)] = nil
end

-- Allocates one launch-scoped transient effect instance behind a
-- concrete record. Effect visuals stay with their kind owner; the scene
-- only tracks the lifetime.
---@param sourceKey string semantic source route under allocating
---@return { id: integer, sourceKey: string, age: integer, picture?: table<string, unknown> } owned effect record
function BattleScene:allocEffect(sourceKey)
  assert(not self._released, "released scenes allocate nothing")
  assert(type(sourceKey) == "string" and sourceKey ~= "", "effects allocate under their source key")
  local record = { id = self._nextEffect, sourceKey = sourceKey, age = 0 }
  self._effects[record.id] = record
  self._nextEffect = self._nextEffect + 1
  return record
end

-- Assigns one staged picture to a launch-owned effect slot. The effect
-- producer owns its animation policy and chooses the staged resource;
-- this scene only carries native placement and appearance into rendering.
---@param id integer live effect identity under updating
---@param picture { assetKey: string, selector: string, centerX: number, centerY: number, zCenter: number, width: number, height: number, alpha: number, rotationX?: integer, rotationY?: integer, rotationZ?: integer, tintR?: number, tintG?: number, tintB?: number, paletteFade?: table<string, unknown>, xOffset2?: integer, yOffset2?: integer, flipH?: boolean, flipV?: boolean, oamPriority?: integer, oamMode?: string, drawPriority?: integer } staged picture state
function BattleScene:setEffectPicture(id, picture)
  assert(not self._released, "released scenes update no effects")
  assert(type(picture) == "table", "transient pictures carry staged state")
  local record = assert(self._effects[id], "transient pictures target a live effect")
  assert(type(picture.assetKey) == "string" and picture.assetKey ~= "", "transient pictures name a staged drawable")
  assert(
    type(picture.selector) == "string" and picture.selector ~= "",
    "transient pictures carry their launch selector"
  )
  for _, field in ipairs({ "centerX", "centerY", "zCenter", "width", "height", "alpha" }) do
    assert(type(picture[field]) == "number", "transient pictures carry numeric " .. field)
  end
  assert(picture.width > 0 and picture.height > 0, "transient pictures have visible dimensions")
  assert(picture.alpha >= 0 and picture.alpha <= 1, "transient picture alpha is normalized")
  -- Source cell bands crop their staged tile strip through an exact
  -- pixel origin; flips mirror the crop. Both stay absent for pictures
  -- that draw their whole staged image.
  if picture.xOffset2 ~= nil or picture.yOffset2 ~= nil then
    assert(
      type(picture.xOffset2) == "number" and picture.xOffset2 % 1 == 0 and picture.xOffset2 >= 0,
      "transient pictures crop from an integral strip origin"
    )
    assert(
      type(picture.yOffset2) == "number" and picture.yOffset2 % 1 == 0 and picture.yOffset2 >= 0,
      "transient pictures crop from an integral strip row"
    )
  end
  if picture.flipH ~= nil then
    assert(type(picture.flipH) == "boolean", "transient pictures flip horizontally by flag")
  end
  if picture.flipV ~= nil then
    assert(type(picture.flipV) == "boolean", "transient pictures flip vertically by flag")
  end
  -- A picture carrying an OAM priority rides the sprite layer; its
  -- mode selects the native blending treatment there.
  if picture.oamPriority ~= nil then
    assert(
      type(picture.oamPriority) == "number"
        and picture.oamPriority % 1 == 0
        and picture.oamPriority >= 0
        and picture.oamPriority <= 3,
      "transient pictures carry OAM priority 0..3"
    )
  end
  if picture.drawPriority ~= nil then
    assert(
      type(picture.drawPriority) == "number" and picture.drawPriority % 1 == 0 and picture.drawPriority >= 0,
      "transient pictures carry a whole-number draw priority"
    )
  end
  if picture.oamMode ~= nil then
    assert(
      picture.oamMode == "normal"
        or picture.oamMode == "translucent"
        or picture.oamMode == "semitransparent"
        or picture.oamMode == "object-window",
      "transient pictures carry a known OAM mode"
    )
  end
  local copy = {}
  for key, value in pairs(picture) do
    if type(value) == "table" then
      local nested = {}
      for nestedKey, nestedValue in pairs(value) do
        nested[nestedKey] = nestedValue
      end
      copy[key] = nested
    else
      copy[key] = value
    end
  end
  record.picture = copy
end

-- Binds the immutable CPU picture source behind an activation: the two
-- exact 80x80 index frames plus the sixteen untouched base RGB555 words
-- the native copy operations snapshot. The binding is private scene
-- state; the renderer and copy tasks read it, never the disk.
---@param activation table<string, unknown> activation behind the binding
---@param source table<string, unknown> immutable CPU source from the preparation boundary
function BattleScene:setPictureSource(activation, source)
  assert(not self._released, "released scenes bind no picture source")
  assert(
    type(activation) == "table" and type(activation.combatant) == "number",
    "picture sources bind an activation identity"
  )
  assert(type(source) == "table", "picture sources carry the immutable CPU source")
  assert(source.width == 80 and source.height == 80, "picture sources carry 80x80 index frames")
  assert(
    type(source.indexFrames) == "table" and #source.indexFrames[1] == 6400 and #source.indexFrames[2] == 6400,
    "picture sources carry both exact index frames"
  )
  assert(
    type(source.basePaletteRgb555) == "table" and #source.basePaletteRgb555 == 16,
    "picture sources carry sixteen base palette words"
  )
  self._pictureSources[entryKey(activation)] = source
end

-- Returns the bound immutable CPU picture source behind an activation,
-- if one was bound through the appearance boundary.
---@param activation table<string, unknown> activation behind the lookup
---@return table<string, unknown>? immutable CPU source, absent without a binding
function BattleScene:pictureSource(activation)
  assert(not self._released, "released scenes expose no picture source")
  if type(activation) ~= "table" or type(activation.combatant) ~= "number" then
    return nil
  end
  return self._pictureSources[entryKey(activation)]
end

-- Applies front-Spinda personalization to a private copy of one 80x80
-- index plane: for spot i, personality byte floor(pid/256^i)%256 gives
-- dx=(byte%16)-8 and dy=floor(byte/16)-8; unsigned-u8 x/y after
-- addition; destination indices 1,2,3 become 6,7,8; already replaced
-- pixels stay unchanged, including overlaps. Back planes pass through.
---@param plane string 6400-byte index plane under personalization
---@param pid integer battler personality behind the spots
---@param secondFrame boolean true for the live second frame (-14 x shift)
---@param spotRows table<integer, table<integer, integer>[]> four source row sets
---@return string personalized 6400-byte index plane copy
local function personalizeSpindaPlane(plane, pid, secondFrame, spotRows)
  local bytes = { string.byte(plane, 1, 6400) }
  local offset = secondFrame and -14 or 0
  for spot = 0, 3 do
    local personality = math.floor(pid / (256 ^ spot)) % 256
    local dx = (personality % 16) - 8 + offset
    local dy = math.floor(personality / 16) - 8
    for _, row in ipairs(spotRows[spot + 1]) do
      local y, firstX, lastX = row[1], row[2], row[3]
      for x = firstX, lastX do
        local px = (x + dx) % 256
        local py = (y + dy) % 256
        local at = py * 80 + px + 1
        local index = bytes[at] or 0
        if index >= 1 and index <= 3 then
          bytes[at] = index + 5
        end
      end
    end
  end
  local parts = {}
  for position = 1, 6400 do
    parts[position] = string.char(bytes[position] or 0)
  end
  return table.concat(parts)
end

-- Packs one personalized 80x80 index frame into the exact 3200-byte
-- static OBJ char buffer: 8x8 4bpp tiles, row-major pixels with the low
-- nibble first, emitted in the six native tile rectangles in order.
---@param frame string 6400-byte personalized index frame
---@return string 3200-byte static char buffer
local function packCopyCharBuffer(frame)
  local rectangles = { { 0, 0, 8, 8 }, { 8, 0, 2, 4 }, { 8, 4, 2, 4 }, { 0, 8, 4, 2 }, { 4, 8, 4, 2 }, { 8, 8, 2, 2 } }
  local parts = {}
  for _, rect in ipairs(rectangles) do
    local ox, oy, tilesW, tilesH = rect[1], rect[2], rect[3], rect[4]
    for tileY = 0, tilesH - 1 do
      for tileX = 0, tilesW - 1 do
        for py = 0, 7 do
          local pair = {}
          for px = 0, 7, 2 do
            local x0 = ox * 8 + tileX * 8 + px
            local y0 = oy * 8 + tileY * 8 + py
            local lo = string.byte(frame, y0 * 80 + x0 + 1) or 0
            local hi = string.byte(frame, y0 * 80 + x0 + 2) or 0
            pair[#pair + 1] = string.char((lo % 16) + (hi % 16) * 16)
          end
          parts[#parts + 1] = table.concat(pair)
        end
      end
    end
  end
  return table.concat(parts)
end

-- Materializes the native static copy behind an activation: the
-- personalized first authored frame packed into the six-block char
-- order plus a private copy of the fresh base palette. Live Pokepic
-- animation frames, flips, mosaic and fades never leak into copies;
-- later live mutations cannot change already materialized snapshots.
---@param activation table<string, unknown> activation behind the copy
---@param personalityPid integer? donor personality behind Spinda spots, defaulting to zero
---@return table<string, unknown>? char buffer and base palette snapshot, absent without a binding
function BattleScene:materializeCopyChar(activation, personalityPid)
  local source = self:pictureSource(activation)
  if source == nil then
    return nil
  end
  local frame = source.indexFrames[1]
  local personality = source.personalization
  if type(personality) == "table" and personality.kind == "spinda" then
    local pid = personalityPid or 0
    assert(type(pid) == "number" and pid % 1 == 0, "copy personalization names its donor personality")
    frame = personalizeSpindaPlane(frame, pid % 4294967296, false, personality.spotRows)
  end
  local palette = {}
  for _, word in ipairs(source.basePaletteRgb555) do
    palette[#palette + 1] = word
  end
  return { charBuffer = packCopyCharBuffer(frame), basePaletteRgb555 = palette }
end

-- Publishes a source battler picture copy into its managed sprite slot.
-- The renderer resolves the copied pixels from the selected live battler;
-- scene owns only source identity, follow mode, and slot lifetime.
-- Callers that tolerate pre-staged script slots must query
-- hasBattlerSpriteSlot first instead of suppressing creation errors:
-- a duplicate slot is an expected adoption, any other creation failure
-- must propagate instead of leaving the task to run without its sprite.
---@param ownerKey string source animation occurrence identity
---@param spriteSlot integer source managed-sprite slot
---@param battlerActivation { combatant: integer, activation: integer, portraitSelector: string? } selected source picture
---@param follow boolean whether source task follows its battler picture
function BattleScene:setBattlerSpriteSlot(ownerKey, spriteSlot, battlerActivation, follow)
  assert(not self._released, "released scenes publish no battler sprites")
  assert(type(ownerKey) == "string" and ownerKey ~= "", "battler sprites belong to a source occurrence")
  assert(type(spriteSlot) == "number" and spriteSlot % 1 == 0 and spriteSlot >= 0, "battler sprites name a source slot")
  assert(type(battlerActivation) == "table", "battler sprites copy a selected activation")
  assert(type(battlerActivation.combatant) == "number", "battler sprites retain their source combatant")
  assert(type(battlerActivation.activation) == "number", "battler sprites retain their source activation")
  assert(type(follow) == "boolean", "battler sprites retain the source follow flag")
  local slots = self._battlerSpriteSlots[ownerKey]
  if slots == nil then
    slots = {}
    self._battlerSpriteSlots[ownerKey] = slots
  end
  assert(slots[spriteSlot] == nil, "source battler sprite slots are created once before deletion")
  -- A created sprite starts from its source defaults: no draw flag,
  -- priority, or palette blend survives from an earlier sprite in the slot.
  self._animationSprites[spriteSlot] = nil
  -- Prepare every fallible snapshot before publishing: a failed copy or
  -- appearance lookup must leave no orphan effect in `_effects`.
  local snapshot = self:materializeCopyChar(battlerActivation)
  local appearance = self:pictureState(battlerActivation)
  local record = self:allocEffect("battler-sprite-slot")
  local published = false
  local ok, err = pcall(function()
    record.picture = {
      spriteSlot = spriteSlot,
      battlerActivation = {
        combatant = battlerActivation.combatant,
        activation = battlerActivation.activation,
      },
      follow = follow,
    }
    -- A bound CPU source snapshots the static first frame and fresh base
    -- palette at creation; later live mutations cannot change the copy.
    -- Unbound activations keep the established live-picture behavior.
    if snapshot ~= nil then
      record.picture.sourceChar = snapshot.charBuffer
      record.picture.sourcePalette = snapshot.basePaletteRgb555
    end
    -- The frozen portrait selector behind the immutable copy: the renderer
    -- resolves the creation-time selector's first frame instead of the
    -- live battler texture, so later frame, palette, form, or visibility
    -- mutations move only the source-defined follow transform, never the
    -- copy's pixels. The caller-supplied displayed selector wins, then
    -- the picture state's, then the latest observed battler facts'.
    local frozenSelector = nil
    if type(battlerActivation.portraitSelector) == "string" and battlerActivation.portraitSelector ~= "" then
      frozenSelector = battlerActivation.portraitSelector
    elseif type(appearance) == "table" and type(appearance.portraitSelector) == "string" then
      frozenSelector = appearance.portraitSelector
    else
      local entry = self._entries[entryKey(battlerActivation)]
      frozenSelector = entry ~= nil and entry.portraitSelector or nil
    end
    if type(frozenSelector) == "string" and frozenSelector ~= "" then
      record.picture.frozenSelector = frozenSelector
    end
    slots[spriteSlot] = record.id
    published = true
  end)
  if not ok then
    self:releaseEffect(record.id)
    if slots[spriteSlot] == record.id then
      slots[spriteSlot] = nil
    end
    error(err, 0)
  end
  assert(published, "battler sprites publish their slot")
  -- A copy of a battler vanished at creation starts hidden, exactly
  -- like the native sprite the script creates from that picture; a
  -- battler vanishing later keeps its already visible copy.
  if type(appearance) == "table" and appearance.vanished == true then
    self:setAnimationSpriteDrawFlag(spriteSlot, false)
  end
end

-- Reports whether one occurrence sprite slot already exists: script opcodes
-- stage slots before some effect tasks run, while probes and unit rigs
-- construct tasks without that setup. Tasks adopt an existing slot and
-- create only the missing ones, tracking ownership per slot so teardown
-- releases exactly what the task staged.
---@param ownerKey string source animation occurrence identity
---@param spriteSlot integer source managed-sprite slot
---@return boolean exists true while the occurrence already owns the slot
function BattleScene:hasBattlerSpriteSlot(ownerKey, spriteSlot)
  assert(not self._released, "released scenes query no battler sprites")
  assert(type(ownerKey) == "string" and ownerKey ~= "", "battler sprites belong to a source occurrence")
  assert(type(spriteSlot) == "number" and spriteSlot % 1 == 0 and spriteSlot >= 0, "battler sprites name a source slot")
  local slots = self._battlerSpriteSlots[ownerKey]
  return slots ~= nil and slots[spriteSlot] ~= nil
end

-- Deletes one source sprite slot, or every remaining slot when its
-- animation occurrence settles or is cancelled.
---@param ownerKey string source animation occurrence identity
---@param spriteSlot integer? exact slot to delete, absent for occurrence cleanup
function BattleScene:releaseBattlerSpriteSlots(ownerKey, spriteSlot)
  assert(not self._released, "released scenes release no battler sprites")
  local slots = self._battlerSpriteSlots[ownerKey]
  if slots == nil then
    return
  end
  if spriteSlot ~= nil then
    local effectId = slots[spriteSlot]
    if effectId ~= nil then
      self:releaseEffect(effectId)
      slots[spriteSlot] = nil
      self._animationSprites[spriteSlot] = nil
    end
    if next(slots) == nil then
      self._battlerSpriteSlots[ownerKey] = nil
    end
    return
  end
  for slot, effectId in pairs(slots) do
    self:releaseEffect(effectId)
    self._animationSprites[slot] = nil
  end
  self._battlerSpriteSlots[ownerKey] = nil
end

-- Writes one per-tick battler-sprite copy offset behind an effect task:
-- the renderer adds (x, y) to the copy's settled/live center, so circle
-- and linear sprite trails (PicOrbit, AttackerAfterimages) move without
-- a parallel sprite owner. Offsets clear when the slot releases.
---@param ownerKey string source animation occurrence identity behind the slot
---@param spriteSlot integer source managed-sprite slot under offsetting
---@param x integer native pixel X offset behind the copy
---@param y integer native pixel Y offset behind the copy
function BattleScene:applyBattlerSpriteOffset(ownerKey, spriteSlot, x, y)
  assert(not self._released, "released scenes offset no battler sprites")
  assert(type(ownerKey) == "string" and ownerKey ~= "", "sprite offsets belong to a source occurrence")
  assert(type(spriteSlot) == "number" and spriteSlot % 1 == 0 and spriteSlot >= 0, "sprite offsets name a source slot")
  assert(type(x) == "number" and type(y) == "number", "sprite offsets carry numeric pixels")
  local slots = self._battlerSpriteSlots[ownerKey]
  if slots == nil then
    return
  end
  local effectId = slots[spriteSlot]
  if effectId == nil then
    return
  end
  local record = self._effects[effectId]
  if record == nil or type(record.picture) ~= "table" then
    return
  end
  record.picture.spriteOffsetX = x
  record.picture.spriteOffsetY = y
end

-- Writes one per-copy OAM mode behind an effect task (PicOrbit XLU
-- afterimages): the renderer draws the copy through that OBJ mode
-- instead of the default normal path.
---@param ownerKey string source animation occurrence identity behind the slot
---@param spriteSlot integer source managed-sprite slot under mode
---@param mode string native OAM mode ("normal", "translucent", "semitransparent", "object-window")
function BattleScene:setBattlerSpriteOamMode(ownerKey, spriteSlot, mode)
  assert(not self._released, "released scenes mode no battler sprites")
  assert(type(ownerKey) == "string" and ownerKey ~= "", "sprite modes belong to a source occurrence")
  assert(type(spriteSlot) == "number" and spriteSlot % 1 == 0 and spriteSlot >= 0, "sprite modes name a source slot")
  assert(
    mode == "normal" or mode == "translucent" or mode == "semitransparent" or mode == "object-window",
    "sprite modes name a native OAM mode"
  )
  local slots = self._battlerSpriteSlots[ownerKey]
  if slots == nil then
    return
  end
  local effectId = slots[spriteSlot]
  if effectId == nil then
    return
  end
  local record = self._effects[effectId]
  if record == nil or type(record.picture) ~= "table" then
    return
  end
  record.picture.oamMode = mode
end

-- Writes one per-copy native scale behind an effect task: the
-- renderer multiplies the copy rectangle by scale/256 about its
-- center. Scales clear when the slot releases.
---@param ownerKey string source animation occurrence identity behind the slot
---@param spriteSlot integer source managed-sprite slot under scaling
---@param scaleX number native horizontal scale behind the copy (256 is natural size)
---@param scaleY number native vertical scale behind the copy (256 is natural size)
function BattleScene:setBattlerSpriteScale(ownerKey, spriteSlot, scaleX, scaleY)
  assert(not self._released, "released scenes scale no battler sprites")
  assert(type(ownerKey) == "string" and ownerKey ~= "", "sprite scales belong to a source occurrence")
  assert(type(spriteSlot) == "number" and spriteSlot % 1 == 0 and spriteSlot >= 0, "sprite scales name a source slot")
  assert(type(scaleX) == "number" and scaleX > 0, "sprite scales carry a positive horizontal scale")
  assert(type(scaleY) == "number" and scaleY > 0, "sprite scales carry a positive vertical scale")
  local slots = self._battlerSpriteSlots[ownerKey]
  if slots == nil then
    return
  end
  local effectId = slots[spriteSlot]
  if effectId == nil then
    return
  end
  local record = self._effects[effectId]
  if record == nil or type(record.picture) ~= "table" then
    return
  end
  record.picture.spriteScaleX = scaleX
  record.picture.spriteScaleY = scaleY
end

-- Records one source battler-sprite draw flag in the system-global slot
-- registry the native battlerSprites array owns: slots start drawn and
-- SetBattlerSpriteVisible/StopBattlerSpriteDraw clear or set them by
-- source slot, independent of the occurrence that staged the sprite.
---@param slot integer source battler-sprite slot under flagging
---@param draw boolean visible while true, hidden while false
function BattleScene:setAnimationSpriteDrawFlag(slot, draw)
  assert(not self._released, "released scenes flag no battler sprites")
  assert(type(slot) == "number" and slot % 1 == 0 and slot >= 0, "sprite draw flags name a source slot")
  assert(type(draw) == "boolean", "sprite draw flags carry a draw flag")
  local record = self._animationSprites[slot]
  if record == nil then
    record = { draw = true, followStopped = false }
    self._animationSprites[slot] = record
  end
  record.draw = draw
end

-- Records one stopped sprite-follow binding: the native StopFollowTask
-- frees the follow work of one battler-sprite slot while the sprite
-- itself stays alive.
---@param slot integer source battler-sprite slot whose follow stops
function BattleScene:stopAnimationSpriteFollow(slot)
  assert(not self._released, "released scenes stop no sprite follow")
  assert(type(slot) == "number" and slot % 1 == 0 and slot >= 0, "stopped follows name a source slot")
  local record = self._animationSprites[slot]
  if record == nil then
    record = { draw = true, followStopped = false }
    self._animationSprites[slot] = record
  end
  record.followStopped = true
end

-- Records one battler-sprite OAM priority on its slot
-- (ManagedSprite_SetPriority): the 0..3 layer the copy composites at
-- against the BG planes.
---@param slot integer source battler-sprite slot under priority
---@param priority integer native OAM priority 0..3
function BattleScene:setAnimationSpritePriority(slot, priority)
  assert(not self._released, "released scenes prioritize no battler sprites")
  assert(type(slot) == "number" and slot % 1 == 0 and slot >= 0, "sprite draw priorities name a source slot")
  assert(
    type(priority) == "number" and priority % 1 == 0 and priority >= 0 and priority <= 3,
    "sprite OAM priorities carry a 0..3 source value"
  )
  local record = self._animationSprites[slot]
  if record == nil then
    record = { draw = true, followStopped = false }
    self._animationSprites[slot] = record
  end
  record.priority = priority
end

-- Records one battler-sprite list draw priority on its slot
-- (ManagedSprite_SetDrawPriority): it orders the copies among themselves,
-- lower values in front, without changing their OAM priority.
---@param slot integer source battler-sprite slot under ordering
---@param drawPriority integer native sprite-list draw priority
function BattleScene:setAnimationSpriteDrawPriority(slot, drawPriority)
  assert(not self._released, "released scenes order no battler sprites")
  assert(type(slot) == "number" and slot % 1 == 0 and slot >= 0, "sprite draw priorities name a source slot")
  assert(
    type(drawPriority) == "number" and drawPriority % 1 == 0 and drawPriority >= 0,
    "sprite draw priorities carry a source value"
  )
  local record = self._animationSprites[slot]
  if record == nil then
    record = { draw = true, followStopped = false }
    self._animationSprites[slot] = record
  end
  record.drawPriority = drawPriority
end

-- Records one battler-sprite OBJ palette blend on its slot: the native
-- BattleAnimUtil_StartPaletteBlend rewrites the sprite's own OBJ palette,
-- so the blend holds until the sprite is deleted.
---@param slot integer source battler-sprite slot under blending
---@param intensity integer native blend coefficient 0..16
---@param targetColor integer RGB555 blend target
function BattleScene:setAnimationSpritePaletteBlend(slot, intensity, targetColor)
  assert(not self._released, "released scenes blend no battler sprites")
  assert(type(slot) == "number" and slot % 1 == 0 and slot >= 0, "sprite palette blends name a source slot")
  assert(type(intensity) == "number" and intensity % 1 == 0 and intensity >= 0, "sprite blends carry a coefficient")
  assert(type(targetColor) == "number" and targetColor % 1 == 0, "sprite blends carry an RGB555 target")
  local record = self._animationSprites[slot]
  if record == nil then
    record = { draw = true, followStopped = false }
    self._animationSprites[slot] = record
  end
  record.paletteFade = { applied = true, intensity = intensity, targetColor = targetColor }
end

-- Records one battler-sprite gray tone on its slot: the native
-- PaletteData_LoadNarc_CustomTint rewrites the sprite's own OBJ palette
-- to grayscale times the tone, so the tone holds until the sprite is
-- deleted or the tone is cleared with a nil write.
---@param slot integer source battler-sprite slot under toning
---@param tone integer? native gray tone coefficient 0..255, nil clears the tone
function BattleScene:setAnimationSpriteGrayTone(slot, tone)
  assert(not self._released, "released scenes tone no battler sprites")
  assert(type(slot) == "number" and slot % 1 == 0 and slot >= 0, "sprite gray tones name a source slot")
  assert(
    tone == nil or (type(tone) == "number" and tone % 1 == 0 and tone >= 0 and tone <= 0xFF),
    "sprite gray tones carry a byte coefficient"
  )
  local record = self._animationSprites[slot]
  if record == nil then
    record = { draw = true, followStopped = false }
    self._animationSprites[slot] = record
  end
  record.grayTone = tone
end

-- Sets one battler sprite's OBJ mosaic flag (ManagedSprite_SetMosaicFlag):
-- the sprite then samples through the OBJ mosaic register until deleted.
---@param slot integer source battler-sprite slot under mosaic
function BattleScene:setAnimationSpriteMosaic(slot)
  assert(not self._released, "released scenes mosaic no battler sprites")
  assert(type(slot) == "number" and slot % 1 == 0 and slot >= 0, "sprite mosaics name a source slot")
  local record = self._animationSprites[slot]
  if record == nil then
    record = { draw = true, followStopped = false }
    self._animationSprites[slot] = record
  end
  record.mosaic = true
end

-- Starts one native battler-sprite draw loop: StartBattlerSpriteDraw
-- creates a main-queue task that draws the shared battler sprite
-- manager every frame, so copies stay invisible until a loop runs.
-- The loop index is the native draw-task slot, independent of the
-- sprite slot whose draw flag the opcode rewrites.
---@param loopIndex integer source draw-task slot
---@param spriteSlot integer source battler-sprite slot the loop draws
function BattleScene:startAnimationSpriteDraw(loopIndex, spriteSlot)
  assert(not self._released, "released scenes start no sprite draw")
  assert(type(loopIndex) == "number" and loopIndex % 1 == 0 and loopIndex >= 0, "sprite draw loops name a source index")
  assert(
    type(spriteSlot) == "number" and spriteSlot % 1 == 0 and spriteSlot >= 0,
    "sprite draw loops copy a source sprite slot"
  )
  -- The native draw task joins the main queue, so its first run is the
  -- tick after this start: the loop records the current scene tick and
  -- only draws while the scene tick has moved past it.
  self._animationSpriteDrawLoops[loopIndex] = { slot = spriteSlot, startTick = self._drawTick }
end

-- Opens one manager draw window: BattleAnimFunc_AnimateSprites draws the
-- shared battler sprite manager on every frame of its timer, independent
-- of the StartBattlerSpriteDraw loops. The owning task closes the window
-- exactly once on completion, cancellation, or disposal.
---@param owner table<string, unknown>|integer owning task behind the window
function BattleScene:openAnimationSpriteDrawWindow(owner)
  assert(not self._released, "released scenes draw no sprite windows")
  self._animationSpriteDrawWindows[owner] = true
end

-- Closes one manager draw window; unknown or repeated owners stay
-- silent, and a released scene takes no further closes.
---@param owner table<string, unknown>|integer owning task behind the window
function BattleScene:closeAnimationSpriteDrawWindow(owner)
  if self._released then
    return
  end
  self._animationSpriteDrawWindows[owner] = nil
end

-- Stops one native battler-sprite draw loop: StopBattlerSpriteDraw only
-- deactivates the draw task; the sprite and its draw flag stay alive.
---@param loopIndex integer source draw-task slot
function BattleScene:stopAnimationSpriteDraw(loopIndex)
  assert(not self._released, "released scenes stop no sprite draw")
  assert(type(loopIndex) == "number" and loopIndex % 1 == 0 and loopIndex >= 0, "sprite draw stops name a source index")
  self._animationSpriteDrawLoops[loopIndex] = nil
end

-- Returns a detached copy of one active draw loop, absent when stopped.
---@param loopIndex integer source draw-task slot under reading
---@return { slot: integer }? detached loop record
function BattleScene:animationSpriteDraw(loopIndex)
  assert(not self._released, "released scenes expose no sprite draw")
  local record = self._animationSpriteDrawLoops[loopIndex]
  if record == nil then
    return nil
  end
  return { slot = record.slot }
end

-- Returns a detached copy of one slot record, absent before any native
-- draw or follow transition names the slot.
---@param slot integer source battler-sprite slot under reading
---@return { draw: boolean, followStopped: boolean, priority: integer?, drawPriority: integer?, paletteFade: table<string, unknown>?, grayTone: integer?, mosaic: boolean }? detached slot record
function BattleScene:animationSprite(slot)
  assert(not self._released, "released scenes expose no battler sprites")
  local record = self._animationSprites[slot]
  if record == nil then
    return nil
  end
  local fade = record.paletteFade
  return {
    draw = record.draw,
    followStopped = record.followStopped,
    priority = record.priority,
    drawPriority = record.drawPriority,
    paletteFade = fade ~= nil and { applied = true, intensity = fade.intensity, targetColor = fade.targetColor } or nil,
    grayTone = record.grayTone,
    mosaic = record.mosaic == true,
  }
end

-- Records one sprite-manager lifetime transition by name: the battler
-- manager and the indexed sprite managers allocate once and free once
-- per native manager call, independent of occurrence journals.
---@param name string manager identity behind the transition
---@param present boolean allocated while true, freed while false
function BattleScene:setAnimationSpriteManager(name, present)
  assert(not self._released, "released scenes track no sprite managers")
  assert(type(name) == "string" and name ~= "", "sprite managers carry their identity")
  assert(type(present) == "boolean", "sprite managers carry their presence")
  if present then
    self._animationSpriteManagers[name] = true
  else
    self._animationSpriteManagers[name] = nil
  end
end

-- Reports whether one sprite manager is currently allocated.
---@param name string manager identity under reading
---@return boolean present true while allocated
function BattleScene:animationSpriteManagerPresent(name)
  assert(not self._released, "released scenes expose no sprite managers")
  return self._animationSpriteManagers[name] == true
end

-- Publishes detached effect records in launch allocation order into
-- scene-owned records the next call rewrites. A battler
-- sprite copy also carries the native draw flag, OAM and draw priorities its
-- source slot currently holds, plus the shared manager draw loop: copies
-- stay hidden until StartBattlerSpriteDraw starts drawing and
-- SetBattlerSpriteVisible/StopBattlerSpriteDraw clear or set their flag,
-- so the renderer needs the flags, not just the slot.
---@return table<integer, { id: integer, sourceKey: string, age: integer, draw?: boolean, priority?: integer, drawPriority?: integer, picture?: table<string, unknown> }> scene-owned renderable effect snapshot, rewritten by the next call
function BattleScene:effectViews()
  local ids = self._effectIdsOut
  local views = self._effectViewsOut
  if ids == nil then
    ids = {}
    views = {}
    self._effectIdsOut = ids
    self._effectViewsOut = views
  end
  local count = 0
  for id in pairs(self._effects) do
    count = count + 1
    ids[count] = id
  end
  for index = #ids, count + 1, -1 do
    ids[index] = nil
  end
  table.sort(ids)
  -- A draw loop only paints from the tick after it started; manager
  -- windows opened by a running task paint on their opening tick.
  local anyLoopReady = false
  for _, loop in pairs(self._animationSpriteDrawLoops) do
    if self._drawTick > (loop.startTick or 0) then
      anyLoopReady = true
      break
    end
  end
  for index, id in ipairs(ids) do
    local record = self._effects[id]
    local view = views[index]
    if view == nil then
      view = {}
      views[index] = view
    end
    local picture = nil
    if record.picture ~= nil then
      picture = view.picture or {}
      for key in pairs(picture) do
        if record.picture[key] == nil then
          picture[key] = nil
        end
      end
      for key, value in pairs(record.picture) do
        if type(value) == "table" then
          local nested = picture[key]
          if type(nested) ~= "table" or nested == value then
            nested = {}
          end
          for nestedKey in pairs(nested) do
            if value[nestedKey] == nil then
              nested[nestedKey] = nil
            end
          end
          for nestedKey, nestedValue in pairs(value) do
            nested[nestedKey] = nestedValue
          end
          picture[key] = nested
        else
          picture[key] = value
        end
      end
    end
    local draw, priority, drawPriority, paletteFade, grayTone, mosaic = nil, nil, nil, nil, nil, nil
    if type(picture) == "table" and type(picture.spriteSlot) == "number" then
      local slotRecord = self._animationSprites[picture.spriteSlot]
      mosaic = slotRecord ~= nil and slotRecord.mosaic == true or nil
      if slotRecord ~= nil and slotRecord.paletteFade ~= nil then
        local fade = slotRecord.paletteFade
        paletteFade = view.paletteFade or {}
        paletteFade.applied = true
        paletteFade.intensity = fade.intensity
        paletteFade.targetColor = fade.targetColor
      end
      -- The native draw task paints the shared manager only while that
      -- manager is allocated, so copies need both the manager and an
      -- active draw loop or frame-loop window beside their own slot flag.
      draw = self._animationSpriteManagers["battler-sprite-manager"] == true
        and (anyLoopReady or next(self._animationSpriteDrawWindows) ~= nil)
        and (slotRecord == nil or slotRecord.draw ~= false)
      priority = slotRecord ~= nil and slotRecord.priority or nil
      drawPriority = slotRecord ~= nil and slotRecord.drawPriority or nil
      grayTone = slotRecord ~= nil and slotRecord.grayTone or nil
    end
    view.id = record.id
    view.sourceKey = record.sourceKey
    view.age = record.age
    view.draw = draw
    view.priority = priority
    view.drawPriority = drawPriority
    view.paletteFade = paletteFade
    view.grayTone = grayTone
    view.mosaic = mosaic
    view.picture = picture
  end
  for index = #views, #ids + 1, -1 do
    views[index] = nil
  end
  return views
end

-- Registers one live move particle system for drawing: its simulation and the
-- drawable handles of its textures by source texture id. The owning task keeps
-- stepping the simulation; the scene only carries it to the renderer.
-- Native manager slots are first-free physical slots 0..15, not an append
-- log: freeing a slot hands it back to the next loaded manager so capture
-- and calculation walk ascending physical order.
---@param system { simulation: SplParticleSimulation, textures: table<integer, unknown> } live system to draw
---@return integer id physical manager slot for release
function BattleScene:allocParticleSystem(system)
  assert(not self._released, "released scenes register no particle systems")
  assert(type(system) == "table" and type(system.simulation) == "table", "particle systems carry their simulation")
  assert(type(system.textures) == "table", "particle systems carry their texture table")
  local used = {}
  for _, entry in ipairs(self._particleSystems) do
    used[entry.id] = true
  end
  local id = nil
  for slot = 0, 15 do
    if not used[slot] then
      id = slot
      break
    end
  end
  assert(id ~= nil, "no free particle manager slot")
  self._particleSystems[#self._particleSystems + 1] = { id = id, system = system }
  return id
end

-- Publishes one native draw-phase particle frame: the pre-advance draw
-- copies the draw phase captured, in ascending physical slot order with
-- their texture handles and alpha classifications. The next capture
-- replaces the frame; drawing never advances simulation or RNG.
---@param frame { simulation: table<string, unknown>, textures: table<integer, unknown>?, textureAlphaUsage: table<integer, table<string, unknown>>? }[] published pre-advance systems
function BattleScene:publishParticleDrawFrame(frame)
  assert(not self._released, "released scenes publish no particle frames")
  assert(type(frame) == "table", "particle draw phases publish their captured frame")
  for _, system in ipairs(frame) do
    assert(type(system) == "table", "published particle systems stay records")
    assert(type(system.simulation) == "table", "published particle systems carry their simulation")
    assert(type(system.textures) == "table", "published particle systems carry their texture table")
  end
  self._drawParticleSystems = frame
end

-- The published pre-advance move particle systems for drawing: the exact
-- geometry the native draw phase submitted, stable across repeated draws
-- until the next capture. Absent before the first draw phase, when
-- drawing falls back to the live systems.
---@return table<integer, table<string, unknown>> published or live systems in ascending physical slot order
function BattleScene:drawParticleSystems()
  if self._drawParticleSystems ~= nil then
    return self._drawParticleSystems
  end
  return self:particleSystems()
end

-- Drops one registered particle system; unknown or repeated identities stay silent.
---@param id integer registration identity under release
function BattleScene:releaseParticleSystem(id)
  for index, entry in ipairs(self._particleSystems) do
    if entry.id == id then
      table.remove(self._particleSystems, index)
      return
    end
  end
end

---@param left { id: integer }
---@param right { id: integer }
---@return boolean
local function bySlotId(left, right)
  return left.id < right.id
end

-- The live move particle systems in ascending physical slot order, for
-- drawing: capture and calculation walk first-free slots ascending. The
-- list is scene-owned and rewritten by the next call.
---@return { simulation: SplParticleSimulation, textures: table<integer, unknown> }[]
function BattleScene:particleSystems()
  local ordered = self._particleOrderOut
  local systems = self._particleSystemsOut
  if ordered == nil then
    ordered = {}
    systems = {}
    self._particleOrderOut = ordered
    self._particleSystemsOut = systems
  end
  local count = #self._particleSystems
  for index, entry in ipairs(self._particleSystems) do
    ordered[index] = entry
  end
  for index = #ordered, count + 1, -1 do
    ordered[index] = nil
  end
  table.sort(ordered, bySlotId)
  for index, entry in ipairs(ordered) do
    systems[index] = entry.system
  end
  for index = #systems, count + 1, -1 do
    systems[index] = nil
  end
  return systems
end

-- Releases one transient effect instance exactly once; unknown or
-- repeated identities stay silent.
---@param id integer effect identity under releasing
function BattleScene:releaseEffect(id)
  assert(not self._released, "released scenes release nothing")
  self._effects[id] = nil
end

-- Launch-scoped idempotent release: owned entry and effect records drop
-- exactly once, borrowed layers stay usable.
function BattleScene:release()
  if self._released then
    return
  end
  self._released = true
  self._entries = {}
  self._effects = {}
  self._particleSystems = {}
  self._drawParticleSystems = nil
  self._battlerSpriteSlots = {}
  self._background = nil
  self._backgroundRasterizer = nil
  self._backgroundLayers = {}
  self._backgroundPaletteCycle = nil
  self._pictureAnimations = {}
  self._pictureStates = {}
  self._pictureSources = {}
  self._taskPicturePatches = {}
  self._taskScalarPatches = {}
  self._taskScalarPatchClock = 0
  self._taskScalarPatchOrder = {}
  self._gaugeTasks = {}
  self._healthBoxModes = {}
  self._animationPlanes = {}
  self._animationCompositor = {}
  self._animationJournals = {}
  self._animationSprites = {}
  self._animationSpriteDrawLoops = {}
  self._drawTick = 0
  self._animationSpriteDrawWindows = {}
  self._animationSpriteManagers = {}
  self._animationSystemBlend = nil
  self._stripe = nil
  self._objWindowSilhouette = nil
  self._scanlineRows = nil
  self._scanlineLayer = nil
end

return BattleScene
