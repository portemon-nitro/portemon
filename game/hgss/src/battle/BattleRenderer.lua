-- Source-defined battle drawing for one paired pane. The detail pane
-- draws the persistent compiled scene, the battler pictures with their
-- transient recoil offsets, the HUD composites with dynamic name, level,
-- HP and EXP facts, the selection arrow, and the narration window with
-- the selected frame. The interaction pane draws the selected menu
-- states with their labels, party gauges, and move facts in compiled
-- order. Images resolve through the injected asset holder; missing
-- images draw nothing, never substitutes. All coordinates are native
-- logical pixels; the pane transform is owned by the caller.

---@class BattleRenderer
local BattleRenderer = {}

local BattleBagPockets = require("game.hgss.src.battle.BattleBagPockets")
local BattlePartyPages = require("game.hgss.src.battle.BattlePartyPages")
local BattleChildText = require("game.hgss.src.battle.BattleChildText")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local BattleScene = require("libs.hgss.src.presentation.BattleScene")
local SplParticleDraw = require("libs.hgss.src.presentation.SplParticleDraw")
local BattleMenuPresenter = require("game.hgss.src.battle.BattleMenuPresenter")
local BattlePicturePass = require("libs.hgss.src.presentation.BattlePicturePass")
local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")
local BattleMenuRegions = require("game.hgss.src.battle.BattleMenuRegions")
local BattleViewRoster = require("game.hgss.src.battle.BattleViewRoster")
local NamingScreenLayout = require("libs.hgss.src.ui.NamingScreenLayout")
local MonCache = require("libs.assets.src.MonCache")

-- Fixed picture sampling and alpha facts shared by every ordinary battle
-- picture: identical values reuse one immutable record so the retained
-- primitive cache compares consumed values instead of per-frame identities.
local FIXED_PICTURE_SAMPLER = { minFilter = "nearest", magFilter = "nearest", wrapX = "clamp", wrapY = "clamp" }
local FIXED_PICTURE_ALPHA_USAGE = { hasZero = true, hasOpaque = true }

-- Interim battler anchors on the native canvas: retained for layout
-- compatibility while native picture geometry lives in the visual
-- scene owner. The foe picture center is one row above this anchor;
-- the renderer never uses these values as picture origins.
BattleRenderer.PLAYER_CENTER = { x = 64, y = 112 }
BattleRenderer.ENEMY_CENTER = { x = 192, y = 56 }

-- Native HUD anchors in native logical pixels. The enemy anchor is used unclamped:
-- its composite starts offscreen like the source layout.
BattleRenderer.PLAYER_HUD = { x = 192, y = 116 }
BattleRenderer.ENEMY_HUD = { x = 58, y = 36 }

-- Gauge families are source-sized 8-pixel tile rows. HUD strips use the
-- staged drawable's actual width because appended source component tiles
-- extend past the character-cell payload.
local STRIP_HEIGHT = 8

-- 16-pixel gauge cells by roster visibility: 0 absent/unrevealed, 1
-- present/revealed, 2 fainted. The fourth authored state has no roster
-- meaning and stays unused, as does the 32-pixel family.

-- Narration window (Battle_BattleInit's 27x4-tile window at tile 2,19):
-- content origin with its size, wrapped by the selected frame border.
local NARRATION_BOX = { x = 16, y = 152, width = 216, height = 32 }

-- Command text anchors and MAKE_TEXT_COLOR slots (lower OBJ palette bank
-- 2) from BattleInput_CreateMainMenuObjects.
local COMMAND_ANCHORS = {
  fight = { x = 128, y = 83 },
  bag = { x = 40, y = 169 },
  pokemon = { x = 216, y = 168 },
  run = { x = 128, y = 176 },
}
local COMMAND_SLOTS = {
  fight = { 1, 2, 3 },
  bag = { 4, 5, 6 },
  pokemon = { 7, 8, 9 },
  run = { 10, 11, 12 },
}

-- Fight menu text anchors from BattleInput_CreateFightMenuObjects: the
-- move name centers on its anchor, the "PP" label and the current/max
-- values print left-aligned on the row beneath; the type icon sprite origin
-- is sTypeIconPositions.
local MOVE_ANCHORS = {
  { x = 64, y = 45 },
  { x = 192, y = 44 },
  { x = 64, y = 108 },
  { x = 192, y = 107 },
}
local TYPE_ANCHORS = {
  { x = 32, y = 61 },
  { x = 160, y = 60 },
  { x = 32, y = 124 },
  { x = 160, y = 123 },
}
local PP_CURRENT_ANCHORS = {
  { x = 59, y = 61 },
  { x = 187, y = 60 },
  { x = 59, y = 124 },
  { x = 187, y = 123 },
}
local PP_MAX_ANCHORS = {
  { x = 76, y = 61 },
  { x = 204, y = 60 },
  { x = 76, y = 124 },
  { x = 204, y = 123 },
}
local CANCEL_ANCHOR = { x = 128, y = 175 }
-- sTargetPokemonMenuPositions, by target control index.
local TARGET_ANCHORS = {
  { x = 60, y = 116 },
  { x = 196, y = 32 },
  { x = 196, y = 116 },
  { x = 60, y = 32 },
}
local TARGET_ICON_ANCHORS = {
  [3] = { x = 196, y = 56 },
  [5] = { x = 60, y = 56 },
}

-- Party gauge slots on the interaction pane, six per side. The 16-pixel
-- source cells center on these origins through their compiled offsets.
local GAUGE_PLAYER_X = 12
local GAUGE_PLAYER_Y = 13
local GAUGE_PLAYER_PITCH = 19
local GAUGE_ENEMY_RIGHT = 246
local GAUGE_ENEMY_Y = 9
local GAUGE_ENEMY_PITCH = 12

---@param graphics table<string, unknown> injected host graphics
---@return number, number, number, number borrowed color for restoration
local function saveColor(graphics)
  return graphics.getColor()
end

---@param graphics table<string, unknown>
---@param r number
---@param g number
---@param b number
---@param a number
local function restoreColor(graphics, r, g, b, a)
  graphics.setColor(r, g, b, a)
end

-- Layout family follows occupied native slots, never transient
-- visibility: a single battle keeps its established anchors while a
-- lead hides mid-switch, and a double battle keeps its rows while a
-- neighbor hides mid-transition. The live-count fallback keeps
-- position-less views on their established layout.
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param players table<integer, table<string, unknown>> live player-side battler facts
---@param enemies table<integer, table<string, unknown>> live enemy-side battler facts
---@return boolean true while the battle occupies doubles slots
local function doublesFormat(view, players, enemies)
  if #players > 1 or #enemies > 1 then
    return true
  end
  return #BattleViewRoster.claimedPositions(view, true) >= 2 or #BattleViewRoster.claimedPositions(view, false) >= 2
end

-- Semantic art roles associated with the four doubled source side types.
-- Coordinates, entry points, depth, and HUD anchors come from the
-- producer-published battlefield geometry.
local DOUBLES_ROWS = {
  player = {
    { sideType = 2, art = "hud:player-left" },
    { sideType = 4, art = "hud:player-right" },
  },
  enemy = {
    { sideType = 3, art = "hud:enemy-left" },
    { sideType = 5, art = "hud:enemy-right" },
  },
}

-- Resolves one live battler's stable sourced row: its index in the
-- side's claimed order, so a surviving slot never slides onto a hidden
-- neighbor's row; position-less records keep their live-order row.
---@param order integer[] canonical claimed positions in slot order
---@param battler table<string, unknown> live battler facts under drawing
---@param fallback integer live-order row behind position-less records
---@param rows table<integer, table<string, unknown>> sourced rows behind the side
---@param context string assertion context naming the sourced rows
---@return table<string, unknown> the battler's stable row
local function doublesRow(order, battler, fallback, rows, context)
  local row = rows[BattleViewRoster.claimedIndex(order, battler, fallback)]
  assert(row ~= nil, context)
  return row
end

-- Pairs every live doubles battler with its sourced row, foes before
-- allies in slot order: the insertion order the depth and HUD passes
-- keep for ties.
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param players table<integer, table<string, unknown>> live player-side battler facts in slot order
---@param enemies table<integer, table<string, unknown>> live enemy-side battler facts in slot order
---@return { battler: table<string, unknown>, role: table<string, unknown> }[] live battlers with their sourced rows
local function doublesRoles(view, players, enemies)
  local roles = {}
  local foeOrder = BattleViewRoster.claimedPositions(view, false)
  local allyOrder = BattleViewRoster.claimedPositions(view, true)
  for index, foe in ipairs(enemies) do
    local role = doublesRow(foeOrder, foe, index, DOUBLES_ROWS.enemy, "the sourced enemy rows cover every live foe")
    roles[#roles + 1] = { battler = foe, role = role }
  end
  for index, ally in ipairs(players) do
    local role =
      doublesRow(allyOrder, ally, index, DOUBLES_ROWS.player, "the sourced player rows cover every live ally")
    roles[#roles + 1] = { battler = ally, role = role }
  end
  return roles
end

---@class BattleRenderer.SlotGeometry
---@field sideType integer normalized source slot identity
---@field settledX integer
---@field settledY integer
---@field entryX integer
---@field entryY integer
---@field depth integer source Pokepic Z
---@field hudX integer
---@field hudY integer
---@field hudPriority integer native OBJ priority
---@field hudBgPriority integer native BG priority
local function sourceSlotGeometry(view, sideType)
  local rows = view.slotGeometry --[[@as table<integer, BattleRenderer.SlotGeometry>]]
  for _, row in ipairs(rows) do
    if row.sideType == sideType then
      return row
    end
  end
  error("the published battle geometry contains side type " .. tostring(sideType), 0)
end

local DOUBLES_HUD_SECTIONS = {
  ["hud:player-left"] = "playerLeft",
  ["hud:player-right"] = "playerRight",
  ["hud:enemy-left"] = "enemyLeft",
  ["hud:enemy-right"] = "enemyRight",
}
-- Loud doubles occupancy: at most two live records per side and no
-- shared visible slot. Identity rides the message so a doubled claim
-- names both combatants.
---@param players table<integer, table<string, unknown>> live player-side battler facts
---@param enemies table<integer, table<string, unknown>> live enemy-side battler facts
local function checkDoublesSlots(players, enemies)
  assert(#players <= 2, "at most two live player battlers draw (got " .. tostring(#players) .. ")")
  assert(#enemies <= 2, "at most two live enemy battlers draw (got " .. tostring(#enemies) .. ")")
  local claimed = {}
  for _, side in ipairs({ players, enemies }) do
    for _, battler in ipairs(side) do
      if type(battler.position) == "number" then
        local other = claimed[battler.position]
        assert(
          other == nil,
          "native slot "
            .. tostring(battler.position)
            .. " is visibly claimed twice (combatants "
            .. tostring(other)
            .. " and "
            .. tostring(battler.combatant)
            .. ")"
        )
        claimed[battler.position] = battler.combatant
      end
    end
  end
end

---@param assets table<string, unknown> injected asset holder
---@param record table<string, unknown> displayed battler facts under drawing
---@return table<string, unknown>? image handle for the displayed battler, nil while unavailable
local function battlerImage(assets, record)
  -- Each displayed battler draws its own exact canonical portrait:
  -- the selector rides the displayed record, so a switch rebinds the
  -- image at its reveal instead of reusing a side-role picture.
  -- A record without a canonical selector draws nothing: nil means
  -- unavailable, never a substitute picture.
  local selector = record.portraitSelector
  if type(selector) == "string" and selector ~= "" then
    local portrait = assets:drawable("mon:" .. selector)
    if portrait == nil then
      return nil
    end
    local frames = portrait.frames --[[@as table<integer, table<string, unknown>>?]]
    if type(frames) == "table" then
      local frame = record.pictureFrame
      if type(frame) ~= "number" then
        frame = 0
      end
      return assert(frames[frame + 1], "portrait animation selects a staged source frame")
    end
    return portrait
  end
  return nil
end

-- Pool leases pair the staged image with the shared sampler while owned
-- and test images draw directly. Resolves the measurable staged image
-- when it samples (pool and test leases), else its admitted effect
-- lease, else nothing. Pool borrows keep their sampler on the outer
-- handle while the inner borrow token only pins the physical entry,
-- so outer-first resolution draws pool art instead of crashing on the
-- token; raw images and recording stand-ins sample nothing and draw
-- directly.
---@param art unknown resolved drawable handle under drawing
---@return table<string, unknown>? drawable sampler, nil for raw images and recording stand-ins
local function samplerOf(art)
  if type(art) ~= "table" then
    return nil
  end
  if type(art.drawQuad) == "function" then
    return art
  end
  local inner = art.lease
  if type(inner) == "table" and type(inner.drawQuad) == "function" then
    return inner
  end
  return nil
end

-- behind a drawable handle, or nil when the handle carries no pixels:
-- headless descriptors and bare test stand-ins stay drawable-shaped so
-- recording views prove without GPU uploads, while pool leases resolve
-- to their staged image for measurement.
---@param art table<string, unknown>|userdata resolved drawable handle under drawing
---@return table<string, unknown>|userdata|nil measurable staged image behind the handle
local function stagedPixelsOf(art)
  if type(art.getWidth) == "function" then
    return art
  end
  local inner = art.image or (art.lease and art.lease.image)
  if inner ~= nil and type(inner.getWidth) == "function" then
    return inner
  end
  return nil
end

-- Draws one resolved scene layer: palette-sampling handles draw through
-- the shared sampler (an indexed borrow drawn raw would show its palette
-- indices as red), while owned, test, and descriptor handles keep the
-- direct host draw. Sampler draws carry plain placement only: no caller
-- may forward per-plane palette state as a draw argument, since pool
-- leases forward extras to the host draw where a table raises.
---@param graphics table<string, unknown> injected host graphics
---@param scene table<string, unknown> resolved scene drawable under drawing
---@param scrollX number background horizontal scroll in native pixels
---@param scrollY number background vertical scroll in native pixels
local function drawSceneLayer(graphics, scene, scrollX, scrollY)
  local sampler = samplerOf(scene)
  if sampler ~= nil then
    sampler:draw(graphics, 0 - scrollX, 0 - scrollY)
    return
  end
  local staged = stagedPixelsOf(scene)
  graphics.draw(staged == nil and scene or staged, 0 - scrollX, 0 - scrollY)
end

---@param art table<string, unknown> resolved drawable handle under drawing
---@return number? strip width in pixels, nil for pixel-less stand-ins
local function stripWidthOf(art)
  if type(art.getWidth) == "function" then
    return art:getWidth()
  end
  if type(art.width) ~= "number" then
    return nil
  end
  local inner = art.image or (art.lease and art.lease.image)
  if inner == nil or type(inner.getWidth) ~= "function" then
    return nil
  end
  return art.width
end

---@param art table<string, unknown> resolved drawable handle under drawing
---@return number? strip height in pixels, nil for pixel-less stand-ins
local function stripHeightOf(art)
  if type(art.getHeight) == "function" then
    return art:getHeight()
  end
  if type(art.height) ~= "number" then
    return nil
  end
  local inner = art.image or (art.lease and art.lease.image)
  if inner == nil or type(inner.getHeight) ~= "function" then
    return nil
  end
  return art.height
end

-- Measures one resolved bag drawable: the staged extents behind
-- getDimensions when the handle publishes them (owned images, test
-- stand-ins), else the validated strip extents (pool leases borrow
-- their image without a dimensions method). Anything unmeasurable
-- answers nil so callers keep their item-icon-sized fallback instead
-- of parking art at a guessed size.
---@param art table<string, unknown> resolved drawable handle under drawing
---@return number?, number? width and height in pixels, nil when unmeasurable
local function drawableDims(art)
  if type(art.getDimensions) == "function" then
    local width, height = art:getDimensions()
    if type(width) == "number" and type(height) == "number" then
      return width, height
    end
  end
  local width = stripWidthOf(art)
  local height = stripHeightOf(art)
  if type(width) == "number" and type(height) == "number" then
    return width, height
  end
  return nil, nil
end

-- Per-frame paint helpers and scratch records shared by the HUD printers,
-- compact scene, and sub-engine presents. Held in one table so the
-- module's main chunk stays within Lua's local-variable limit.
local Paint = {}

-- Reused source-strip viewports: one viewport per graphics namespace and
-- exact source rectangle, so repeated draws of unchanged strips reuse the
-- same viewport instead of allocating one per draw. The outer table only
-- weakly keys its graphics namespace, so a disposed scope never stays alive
-- through its cached viewports; entries stay bounded by the finite strip
-- rectangles of the running screen.
---@type table<table<string, unknown>, table<string|number, unknown>>
local quadCache = setmetatable({}, { __mode = "k" })

---@param graphics table<string, unknown> injected host graphics
---@param x number source rectangle horizontal origin
---@param y number source rectangle vertical origin
---@param width number source rectangle width
---@param height number source rectangle height
---@param textureWidth number staged strip width in pixels
---@param textureHeight number staged strip height in pixels
---@return table<string, unknown> borrowed viewport for the exact geometry
local function quadFor(graphics, x, y, width, height, textureWidth, textureHeight)
  local scoped = quadCache[graphics]
  if scoped == nil then
    scoped = {}
    quadCache[graphics] = scoped
  end
  local key
  if
    x % 1 == 0
    and y % 1 == 0
    and width % 1 == 0
    and height % 1 == 0
    and textureWidth % 1 == 0
    and textureHeight % 1 == 0
    and x >= 0
    and y >= 0
    and width >= 0
    and height >= 0
    and textureWidth >= 0
    and textureHeight >= 0
    and x < 8192
    and y < 8192
    and width < 8192
    and height < 8192
    and textureWidth < 8192
    and textureHeight < 8192
  then
    -- Exact integer geometry packs into one numeric key per texture size
    -- so steady-state lookups build no strings.
    local byTexture = scoped[textureWidth * 8192 + textureHeight]
    if byTexture == nil then
      byTexture = {}
      scoped[textureWidth * 8192 + textureHeight] = byTexture
    end
    scoped = byTexture
    key = ((x * 8192 + y) * 8192 + width) * 8192 + height
  else
    key = x .. ":" .. y .. ":" .. width .. ":" .. height .. ":" .. textureWidth .. ":" .. textureHeight
  end
  local quad = scoped[key]
  if quad == nil then
    quad = graphics.newQuad(x, y, width, height, textureWidth, textureHeight)
    scoped[key] = quad
  end
  return quad
end
BattleRenderer.quadFor = quadFor

-- Resolves the drawable sampler behind one handle: the handle itself
-- Draws one resolved handle with a caller viewport through the shared
-- sampler when it samples, directly otherwise. Extra placement
-- arguments forward to the draw call.
---@param graphics table<string, unknown> injected host graphics
---@param art table<string, unknown>|userdata resolved drawable handle under drawing
---@param quad table<string, unknown>? caller-owned viewport, nil for whole-image draws
---@param x number draw position x
---@param y number draw position y
---@param ... unknown extra placement arguments forwarded to the draw call
local function drawArtwork(graphics, art, quad, x, y, ...)
  local sampler = samplerOf(art)
  if sampler ~= nil then
    if quad ~= nil then
      sampler:drawQuad(graphics, quad, x, y, ...)
    else
      sampler:draw(graphics, x, y, ...)
    end
    return
  end
  if quad ~= nil then
    graphics.draw(art, quad, x, y, ...)
  else
    graphics.draw(art, x, y, ...)
  end
end

-- Resolves one source printer color triple through a staged text-role
-- palette: the bank is the printer's palette offset and the slots are its
-- MAKE_TEXT_COLOR entries. Slot zero is the transparent OBJ color.
---@param colors { [integer]: { r: number, g: number, b: number } } staged RGB colors
---@param bank integer sixteen-color bank under selection
---@param slot integer source slot under selection
---@return table<string, number> RGB color, transparent for slot zero
function Paint.paletteSlotColor(colors, bank, slot)
  if slot == 0 then
    return { r = 0, g = 0, b = 0, a = 0 }
  end
  local color = assert(colors[bank * 16 + slot + 1], "source text slots fall inside their palette bank")
  return { r = color.r, g = color.g, b = color.b }
end

-- Resolved printer triples per staged color array and slot selection:
-- staged palettes never mutate, so every draw of the same printer shares
-- one read-only triple. Weak keys release a retired manifest's palettes.
---@type table<table, table<integer, table<string, table<string, number>>>>
local paletteCache = setmetatable({}, { __mode = "k" })

---@param colors { [integer]: { r: number, g: number, b: number } } staged RGB colors
---@param bank integer sixteen-color bank under selection
---@param foreground integer source foreground slot
---@param shadow integer source shadow slot
---@param background integer source background slot
---@return table<string, table<string, number>> shared read-only RGB triple for the palette-driven text path
local function paletteFromColors(colors, bank, foreground, shadow, background)
  assert(type(colors) == "table", "source text palettes carry an ordered color array")
  local byColors = paletteCache[colors]
  if byColors == nil then
    byColors = {}
    paletteCache[colors] = byColors
  end
  local key = ((bank * 16 + foreground) * 16 + shadow) * 16 + background
  local palette = byColors[key]
  if palette == nil then
    palette = {
      foreground = Paint.paletteSlotColor(colors, bank, foreground),
      shadow = Paint.paletteSlotColor(colors, bank, shadow),
      background = Paint.paletteSlotColor(colors, bank, background),
    }
    byColors[key] = palette
  end
  return palette
end

---@param view table<string, unknown> internal semantic snapshot carrying the staged text palettes
---@param palette string staged printer palette ("narration", "hud", or "menu")
---@param bank integer sixteen-color bank under selection
---@param foreground integer source foreground slot
---@param shadow integer source shadow slot
---@param background integer source background slot
---@return table<string, table<string, number>> RGB triple for the palette-driven text path
local function sourcePalette(view, palette, bank, foreground, shadow, background)
  local palettes = assert(view.textPalettes, "the battle view carries its staged text palettes") --[[@as table<string, table<string, unknown>>]]
  local role = palettes[palette]
  if role == nil then
    error("the battle view carries the " .. palette .. " text palette", 0)
  end
  return paletteFromColors(
    role.colors --[[@as { [integer]: { r: number, g: number, b: number } }]],
    bank,
    foreground,
    shadow,
    background
  )
end

---@param text table<string, unknown> borrowed text services
---@param role string source font role under drawing
---@param content string text under drawing
---@param x number horizontal origin under drawing
---@param y number vertical origin under drawing
---@param palette table<string, table<string, number>>? source RGB triple for this printer
local function drawRoleText(text, role, content, x, y, palette)
  local draw = text.drawTextForRole --[[@as fun(role: string, content: string, x: number, y: number, palette: table<string, table<string, number>>?)?]]
  if draw ~= nil then
    draw(role, content, x, y, palette)
  else
    text.drawText(content, x, y)
  end
end

-- GetPPTextColor: the PP printer's foreground and shadow slots in the
-- menu palette's PP bank, with a transparent background.
---@param pp integer current move PP
---@param maxPp integer maximum move PP
---@return integer, integer foreground and shadow slots
local function ppSlots(pp, maxPp)
  if pp == 0 then
    return 7, 8
  end
  if pp == maxPp then
    return 1, 2
  end
  if maxPp <= 2 then
    if pp == 1 then
      return 5, 6
    end
  elseif maxPp <= 7 then
    if pp == 1 then
      return 5, 6
    elseif pp == 2 then
      return 3, 4
    end
  else
    if pp <= maxPp / 4 then
      return 5, 6
    end
    if pp <= maxPp / 2 then
      return 3, 4
    end
  end
  return 1, 2
end

---@param text table<string, unknown> borrowed text services
---@param role string source text role under measurement
---@param content string text under measurement
---@return number measured width
local function measureRoleText(text, role, content)
  local measure = text.measureForRole --[[@as fun(role: string, content: string): table<string, number>?]]
  if measure ~= nil then
    return measure(role, content).width
  end
  return text.measure(content).width
end

-- Draws one native bar row as tile work over the staged strip: each
-- 8-pixel tile samples the color base plus its 0..8 fill level, so the
-- selection and quantization follow the value with no painted
-- rectangles and no interim tints. Empty fills stay transparent like the
-- native patch, so only filled tiles draw. A missing strip draws
-- nothing.
---@param graphics table<string, unknown> injected host graphics
---@param assets table<string, unknown> injected asset holder
---@param artKey string staged strip identity under drawing
---@param anchor table<string, number> source HUD anchor under drawing
---@param objects table<integer, table<string, unknown>> source cell objects
---@param componentBase integer appended native component strip tile base, zero for bar tiles
---@param patches table<integer, { tile: integer, sourceTile: integer, fill?: integer }> source character-buffer patches
---@param flash integer? live full-bar flash coefficient, nil while the box rests
local function drawBarTiles(graphics, assets, artKey, anchor, objects, componentBase, patches, flash)
  local art = assets:drawable(artKey)
  if art == nil then
    return
  end
  -- Headless descriptors and other pixel-less stand-ins carry no strip
  -- pixels: patch tiles stay missing exactly like an unstaged strip
  -- while anchors and wording still resolve.
  local stripWidth = stripWidthOf(art)
  local stripHeight = stripHeightOf(art)
  if stripWidth == nil or stripHeight == nil then
    return
  end
  for _, patch in ipairs(patches) do
    if patch.fill == nil or patch.fill > 0 then
      local quad = quadFor(graphics, (componentBase + patch.sourceTile) * 8, 0, 8, 8, stripWidth, stripHeight)
      local found = false
      for _, obj in ipairs(objects) do
        if not obj.disabled then
          local columns = math.floor(obj.width / 8)
          local rows = math.floor(obj.height / 8)
          assert(columns > 0 and rows > 0, "source HUD objects contain character tiles")
          local tileOffset = patch.tile - obj.tile
          local tileCount = columns * rows
          if tileOffset >= 0 and tileOffset < tileCount then
            found = true
            Paint.drawHudTile(
              graphics,
              art,
              flash,
              quad,
              anchor.x + obj.x + (tileOffset % columns) * 8,
              anchor.y + obj.y + math.floor(tileOffset / columns) * 8
            )
          end
        end
      end
      assert(found, "dynamic HUD tile " .. tostring(patch.tile) .. " belongs to a source NCER object")
    end
  end
end

local function gaugeTaskTiles(all, sideType, kind)
  all = all --[[@as table<integer, table<string, unknown>>?]]
  local bySide = all ~= nil and all[sideType] or nil
  return bySide ~= nil and bySide[kind] or nil
end

---@param value unknown optional numeric snapshot fact
---@param default number value standing in for an absent fact
---@return number
local function numberOr(value, default)
  return type(value) == "number" and value or default
end

-- The settled visual center behind one battler picture: the frozen slot
-- row plus the scene-published species picture height. The height is a
-- required scene fact (every drawn picture carries its species
-- geometry), never a guessed zero; live vertical displacement arrives
-- through entry/shake offsets, task-owned center state and picture
-- offsets, each consumed once by its own owner.
---@param battler table<string, unknown> displayed battler facts under drawing
---@param row BattleRenderer.SlotGeometry the battler's published slot row
---@return number settled horizontal native center
---@return number settled vertical native center
local function settledPictureCenter(battler, row)
  local speciesHeight = assert(
    type(battler.sourceHeight) == "number" and battler.sourceHeight,
    "settled pictures carry their scene-published species picture height"
  )
  return row.settledX, row.settledY + speciesHeight
end

---@param tint table<string, number>? optional picture tint
---@return number red multiplier
---@return number green multiplier
---@return number blue multiplier
---@return number alpha multiplier
local function tintOf(tint)
  if tint == nil then
    return 1, 1, 1, 1
  end
  return tint.r or 1, tint.g or 1, tint.b or 1, tint.a or 1
end

-- Battler picture fields that default to zero, keyed by picture field
-- with the snapshot fact behind each.
local PICTURE_OFFSETS = {
  zOffset = "zOffset",
  xOffset = "pictureXOffset",
  yOffset = "pictureYOffset",
  xOffset2 = "pictureXOffset2",
  yOffset2 = "pictureYOffset2",
  shadowHeight = "shadowHeight",
  pivotX = "pivotX",
  pivotY = "pivotY",
}

-- Per-frame picture composition helpers and scratch records. Held in one
-- table so the module's main chunk stays within Lua's local-variable
-- limit. Main-frame records are rewritten per present and valid only
-- until the next one; the picture pass consumes them synchronously and
-- compares values, never identities.
local Compose = {}
Compose.EMPTY = {}
Compose.NO_BACKDROP = { 0, 0, 0 }
Compose.PICTURE_FLAGS = { cullMode = "none", fogEnabled = false, translucentDepthWrite = false, depthEqual = false }
Compose.PARTICLE_KEYS = { "encounterParticleSystems", "ballParticleSystems", "moveParticleSystems" }
Compose.clearTable = require("table.clear")
Compose.mainScratch = {}
Compose.mainDepth = 0
Compose.fadeTarget = { 0, 0, 0 }

---@generic T
---@param list T[] array under reuse
---@return T[] list emptied
function Compose.clearArray(list)
  for index = #list, 1, -1 do
    list[index] = nil
  end
  return list
end

-- Takes the next record of a { used = n } pool, emptied.
---@param pool { used: integer, [integer]: table<string, unknown> } record pool
---@return table<string, unknown> empty record valid for this frame
function Compose.acquire(pool)
  local used = pool.used + 1
  pool.used = used
  local record = pool[used]
  if record == nil then
    record = {}
    pool[used] = record
  else
    Compose.clearTable(record)
  end
  return record
end

---@return table<string, unknown> fresh main-frame scratch
function Compose.newMainScratch()
  return {
    pictures = { used = 0 },
    sourceEntries = { used = 0 },
    primitivePool = { used = 0 },
    particlePool = { used = 0 },
    copyFragments = { used = 0 },
    depthRecordPool = {},
    depthRecords = {},
    submissions = {},
    copies = {},
    sources = {},
    wanted = {},
    liveKeys = {},
    hiddenPlayers = {},
    hiddenEnemies = {},
    sourcePlayers = {},
    sourceEnemies = {},
    primitives = {},
    frameObjects = {},
    framePlanes = {},
    frame = {},
  }
end

-- Resets the main-frame scratch at the present boundary.
---@param scratch table<string, unknown> main-frame scratch
function Compose.resetMainScratch(scratch)
  scratch.pictures.used = 0
  scratch.sourceEntries.used = 0
  scratch.primitivePool.used = 0
  scratch.particlePool.used = 0
  scratch.copyFragments.used = 0
end

---@param activation table<string, unknown> record naming a combatant and activation
---@return string activation identity key
function Compose.activationKey(activation)
  return tostring(activation.combatant) .. ":" .. tostring(activation.activation)
end

-- Native depth order: row depth, insertion order breaking ties.
function Compose.depthBefore(left, right)
  if left.row.depth ~= right.row.depth then
    return left.row.depth < right.row.depth
  end
  return left.insertion < right.insertion
end

-- CreateBattlerSprite's template draw priority.
Compose.COPY_DRAW_PRIORITY = 100

-- Battler sprite list order: ascending draw priority, creation order
-- breaking ties.
function Compose.copyDrawsBefore(left, right)
  if left.drawPriority ~= right.drawPriority then
    return left.drawPriority < right.drawPriority
  end
  return left.creationOrder < right.creationOrder
end

function Compose.addDepthRecord(records, pool, battler, row)
  local index = #records + 1
  local record = pool[index]
  if record == nil then
    record = {}
    pool[index] = record
  end
  record.battler, record.row, record.insertion = battler, row, index
  records[index] = record
end

-- The GPU picture pass consumes staged image handles: leases and
-- wrappers resolve to their staged image while headless descriptors and
-- other pixel-less stand-ins never reach the isolated depth target.
---@param handle unknown resolved drawable handle, nil when unstaged
---@return unknown? image staged image, nil when the handle stages none
---@return unknown? palette exact palette of an indexed image
---@return string? imageKind staged image format
function Compose.pictureImageParts(handle)
  if handle == nil then
    return nil
  end
  if type(handle) ~= "table" then
    -- Host images draw directly.
    return handle, nil, "rgba8"
  end
  local lease = handle.lease or handle
  local staged = handle.image or lease.image or handle
  if type(staged.getDimensions) ~= "function" then
    return nil
  end
  return staged, handle.palette or lease.palette, handle.kind or lease.kind or "rgba8"
end

---@param handle unknown resolved drawable handle, nil when unstaged
---@return { image: unknown, palette: unknown?, imageKind: string }? staged image handle for the picture pass
local function pictureImage(handle)
  local image, palette, imageKind = Compose.pictureImageParts(handle)
  if image == nil then
    return nil
  end
  return { image = image, palette = palette, imageKind = imageKind }
end

-- Live battlers with their published slot rows in native depth order:
-- singles take the fixed source side types, doubles their claimed
-- sourced rows. Insertion order (foe first) breaks depth ties.
---@param scratch table<string, unknown> main-frame scratch owning the records
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param players table<integer, table<string, unknown>> live player-side battler facts in slot order
---@param enemies table<integer, table<string, unknown>> live enemy-side battler facts in slot order
---@param singles boolean true while the battle keeps its single layout
---@return { battler: table<string, unknown>, row: BattleRenderer.SlotGeometry, insertion: integer }[] depth-ordered records
local function pictureRecords(scratch, view, players, enemies, singles)
  local records = Compose.clearArray(scratch.depthRecords)
  local pool = scratch.depthRecordPool
  if singles then
    -- Every sourced battler joins, not just the live lead: withdrawn
    -- or hidden slot occupants keep their side row for sprite-copy
    -- resolution while the visibility guard below still suppresses
    -- their own pictures.
    for _, enemy in ipairs(enemies) do
      Compose.addDepthRecord(records, pool, enemy, sourceSlotGeometry(view, 1))
    end
    for _, player in ipairs(players) do
      Compose.addDepthRecord(records, pool, player, sourceSlotGeometry(view, 0))
    end
  else
    for _, entry in ipairs(doublesRoles(view, players, enemies)) do
      Compose.addDepthRecord(records, pool, entry.battler, sourceSlotGeometry(view, entry.role.sideType))
    end
  end
  table.sort(records, Compose.depthBefore)
  return records
end

-- The native shadow plane under one battler: absent without a shadow
-- size, while hidden, or while the battler draws its own visible plane.
-- Adjusted shadows follow the picture center; fixed shadows keep their
-- source position.
---@param assets table<string, unknown> injected asset holder
---@param battler table<string, unknown> displayed battler facts under drawing
---@param row BattleRenderer.SlotGeometry the battler's published slot row
---@param scratch table<string, unknown> main-frame scratch owning the record
---@return table<string, unknown>? shadow picture for the picture pass
local function shadowPicture(assets, battler, row, scratch)
  local shadowSize = numberOr(battler.shadowSize, 0)
  if shadowSize == 0 or battler.shadowVisible == false or battler.pictureVisible == true then
    return nil
  end
  local image, palette, imageKind = Compose.pictureImageParts(assets:drawable("shadow"))
  if image == nil then
    return nil
  end
  local pictureCenterX = row.settledX
    + numberOr(battler.entryDx, 0)
    + numberOr(battler.shakeDx, 0)
    + numberOr(battler.motionDx, 0)
  local _, settledCenterY = settledPictureCenter(battler, row)
  local pictureCenterY = settledCenterY + numberOr(battler.entryDy, 0) + numberOr(battler.motionDy, 0)
  local shadowX = battler.shadowAdjustX == false
      and assert(type(battler.shadowX) == "number" and battler.shadowX, "fixed shadows carry their source X")
    or pictureCenterX + numberOr(battler.pictureXOffset, 0) + numberOr(battler.shadowOffsetX, 0)
  local shadowY = battler.shadowAdjustY == false
      and assert(type(battler.shadowY) == "number" and battler.shadowY, "fixed shadows carry their source Y")
    or pictureCenterY + numberOr(battler.pictureYOffset, 0) + numberOr(battler.shadowOffsetY, 0)
  local tintR, tintG, tintB = tintOf(battler.shadowTint --[[@as table<string, number>?]])
  local picture = Compose.acquire(scratch.pictures)
  picture.kind = "shadow"
  picture.image = image
  picture.palette = palette
  picture.imageKind = imageKind
  picture.centerX = shadowX
  picture.centerY = shadowY
  picture.zCenter = BattleScene.SHADOW_DEPTH
  picture.width = BattleScene.SHADOW_WIDTH
  picture.height = BattleScene.SHADOW_HEIGHT
  picture.textureRegion = assets:shadowRegion(shadowSize)
  picture.shadowSize = shadowSize
  picture.shadowAffine = battler.shadowAffine ~= false
  picture.affineWidth = numberOr(battler.affineWidth, 0x100)
  picture.affineHeight = numberOr(battler.affineHeight, 0x100)
  picture.tintR = tintR
  picture.tintG = tintG
  picture.tintB = tintB
  picture.alpha = numberOr(battler.polygonAlpha, 31) / 31
  picture.paletteFade = battler.motionBlend or battler.paletteFade
  return picture
end

-- One battler's own picture plane at its slot row with its transient
-- entry, shake, height, scale, and affine facts. A substituted battler
-- draws its side's doll portrait at the published doll height; a form
-- change behind a substitute keeps the mon picture until the wrapper
-- settles.
---@param assets table<string, unknown> injected asset holder
---@param battler table<string, unknown> displayed battler facts under drawing
---@param row BattleRenderer.SlotGeometry the battler's published slot row
---@param scratch table<string, unknown> main-frame scratch owning the record
---@return table<string, unknown>? battler picture, nil while unstaged
local function battlerPicture(assets, battler, row, scratch)
  local doll = (battler.layoutMode == 2 or battler.substitute == true) and battler.formChangePicture ~= true
  local imageRecord = doll
      and {
        portraitSelector = MonCache.substituteDollSelector(battler.side == 1),
        pictureFrame = 0,
      }
    or battler
  local cell = battlerImage(assets, imageRecord)
  if cell == nil then
    return nil
  end
  local image, imagePalette, imageKind = Compose.pictureImageParts(cell)
  if image == nil then
    return nil
  end
  -- Pooled portrait cells draw a window of their shared atlas page:
  -- the frame origin and size ride the picture so the isolated pass
  -- crops the page to the staged cell. Owned crops, test images, and
  -- headless descriptors carry no frame and keep their full-image
  -- windows exactly.
  local frameX, frameY, frameW, frameH, palette = 0, 0, nil, nil, nil
  if type(cell) == "table" then
    if type(cell.frameX) == "number" then
      frameX = cell.frameX
    end
    if type(cell.frameY) == "number" then
      frameY = cell.frameY
    end
    if type(cell.frameW) == "number" then
      frameW = cell.frameW
    end
    if type(cell.frameH) == "number" then
      frameH = cell.frameH
    end
    -- Indexed page borrows resolve through their palette image in the
    -- isolated pass; owned crops and test images carry no palette and
    -- sample straight.
    local lease = cell.lease
    if type(lease) == "table" and lease.palette ~= nil then
      palette = lease.palette
    end
  end
  local scaleX = numberOr(battler.scaleX, 1)
  local scaleY = numberOr(battler.scaleY, 1)
  if battler.affineMode == true then
    scaleX = scaleX
      * assert(type(battler.affineWidth) == "number" and battler.affineWidth, "affine pictures carry native width")
      / 0x100
    scaleY = scaleY
      * assert(type(battler.affineHeight) == "number" and battler.affineHeight, "affine pictures carry native height")
      / 0x100
  end
  local pictureVisible = battler.pictureVisible == true
  local tintR, tintG, tintB, tintA = tintOf(battler.pictureTint --[[@as table<string, number>?]])
  -- Native ChangeBattlerPic selects the attacker picture variant:
  -- mode 2 loads the substitute doll portrait above, mode 3 loads the
  -- opposite-facing mon as a horizontal mirror, and any other mode
  -- reloads the same-facing mon. The restore opcode drops the
  -- selector back to the base picture.
  local flipH = battler.flipH == true
  if battler.layoutMode == 3 then
    flipH = not flipH
  end
  local settledX, settledY = settledPictureCenter(battler, row)
  local picture = Compose.acquire(scratch.pictures)
  picture.combatant = battler.combatant
  picture.activation = battler.activation
  picture.image = image
  picture.imageKind = imageKind
  -- The 2D object-window silhouette redraws this same portrait
  -- through the shared sampler: pooled portrait cells are indexed
  -- atlas windows, so the raw page image alone draws opaque and
  -- would mask the stripe as a rectangle instead of the mon shape.
  picture.sampler = cell
  picture.centerX = settledX
    + numberOr(battler.entryDx, 0)
    + numberOr(battler.shakeDx, 0)
    + numberOr(battler.motionDx, 0)
  picture.centerY = settledY + numberOr(battler.entryDy, 0) + numberOr(battler.motionDy, 0)
  picture.zCenter = row.depth
  picture.frameX = frameX
  picture.frameY = frameY
  picture.frameW = frameW
  picture.frameH = frameH
  picture.palette = palette or imagePalette
  picture.pictureVisible = pictureVisible
  picture.width = math.floor(pictureVisible and numberOr(battler.pictureWidth, 80) or 80 * scaleX)
  picture.height = math.floor(pictureVisible and numberOr(battler.pictureHeight, 80) or 80 * scaleY)
  picture.rotationX = battler.rotationX
  picture.rotationY = battler.rotationY
  picture.rotationZ = battler.rotationZ
  picture.rotation = battler.rotation
  picture.tintR = tintR
  picture.tintG = tintG
  picture.tintB = tintB
  picture.alpha = numberOr(battler.polygonAlpha, 31) / 31 * tintA
  picture.paletteFade = battler.motionBlend or battler.paletteFade
  picture.flipH = flipH or nil
  picture.mosaicSize = battler.mosaicSize
  for field, fact in pairs(PICTURE_OFFSETS) do
    picture[field] = numberOr(battler[fact], 0)
  end
  return picture
end

-- One transient effect picture. Source cell bands crop their staged tile
-- strip through an exact pixel origin; whole-image pictures omit the
-- origin and flips.
---@param assets table<string, unknown> injected asset holder
---@param source table<string, unknown> transient effect picture facts
---@param scratch table<string, unknown> main-frame scratch owning the record
---@return table<string, unknown> effect picture for the picture pass
local function effectPicture(assets, source, scratch)
  local assetKey = assert(source.assetKey, "transient pictures carry their staged drawable key")
  local drawable = assets:drawable(assetKey)
  local image, palette, imageKind = Compose.pictureImageParts(drawable)
  assert(image ~= nil, "transient effect drawables are staged before submission")
  local picture = Compose.acquire(scratch.pictures)
  picture.kind = "effect"
  picture.image = image
  picture.palette = palette
  picture.imageKind = imageKind
  picture.sampler = drawable
  picture.centerX = assert(source.centerX, "transient pictures carry native X")
  picture.centerY = assert(source.centerY, "transient pictures carry native Y")
  picture.zCenter = assert(source.zCenter, "transient pictures carry native depth")
  picture.width = assert(source.width, "transient pictures carry native width")
  picture.height = assert(source.height, "transient pictures carry native height")
  picture.alpha = assert(source.alpha, "transient pictures carry polygon alpha")
  picture.rotationX = source.rotationX
  picture.rotationY = source.rotationY
  picture.rotationZ = source.rotationZ
  picture.tintR = source.tintR or 1
  picture.tintG = source.tintG or 1
  picture.tintB = source.tintB or 1
  picture.paletteFade = source.paletteFade
  picture.paletteOffset = source.paletteOffset
  picture.pictureVisible = source.xOffset2 ~= nil or source.yOffset2 ~= nil
  picture.xOffset2 = source.xOffset2
  picture.yOffset2 = source.yOffset2
  picture.scaleX = source.scaleX
  picture.scaleY = source.scaleY
  picture.flipH = source.flipH
  picture.flipV = source.flipV
  picture.oamPriority = source.oamPriority
  picture.oamMode = source.oamMode
  picture.drawPriority = source.drawPriority
  return picture
end

-- One managed battler-sprite copy: the scene-owned immutable snapshot
-- when the slot carries one, the legacy live clone otherwise. A bound
-- copy resolves the creation-time portrait selector's first frame with
-- its base palette instead of the live battler texture, so later frame,
-- palette, form, or visibility mutations move only the source-defined
-- follow transform, never the copy's pixels. Only that transform stays
-- live; size, orientation, tint, fade, and visibility freeze at creation.
-- An unresolvable frozen portrait fails instead of drawing nothing.
---@param assets table<string, unknown> injected asset holder
---@param picture table<string, unknown> slot picture with its follow flag and frozen source
---@param source { battler: table<string, unknown>, row: table<string, unknown>, picture: table<string, unknown> } live source picture behind the slot
---@param scratch table<string, unknown> main-frame scratch owning the records
---@return table<string, unknown> copy picture for the picture pass
local function battlerCopyPicture(assets, picture, source, scratch)
  local frozenSelector = picture.frozenSelector
  local copy = nil
  if type(frozenSelector) ~= "string" or frozenSelector == "" then
    copy = Compose.acquire(scratch.pictures)
    for field, value in pairs(source.picture) do
      copy[field] = value
    end
    copy.centerY = copy.centerY - numberOr(source.battler.shadowHeight, 0)
    -- The center already carries the one shadow-height lift, so the
    -- clone keeps no shadow height of its own for the picture pass to
    -- subtract a second time.
    copy.shadowHeight = 0
    if picture.follow ~= true then
      local _, followSettledY = settledPictureCenter(source.battler, source.row)
      copy.centerX = source.row.settledX
      copy.centerY = followSettledY - numberOr(source.battler.shadowHeight, 0)
    end
  else
    local probe = Compose.acquire(scratch.pictures)
    probe.portraitSelector = frozenSelector
    probe.pictureFrame = 0
    probe.position = source.battler.position
    probe.side = source.battler.side
    probe.sourceHeight = source.battler.sourceHeight
    local frozen = battlerPicture(assets, probe, source.row, scratch)
    if frozen == nil then
      error("battler sprite copy names frozen portrait " .. frozenSelector .. " the assets never staged", 0)
    end
    frozen.centerY = frozen.centerY - numberOr(source.battler.shadowHeight, 0)
    if picture.follow ~= true then
      local _, followSettledY = settledPictureCenter(source.battler, source.row)
      frozen.centerX = source.row.settledX
      frozen.centerY = followSettledY - numberOr(source.battler.shadowHeight, 0)
    else
      frozen.centerX = source.picture.centerX
      frozen.centerY = source.picture.centerY - numberOr(source.battler.shadowHeight, 0)
    end
    copy = frozen
  end
  -- Per-tick sprite trails (PicOrbit, AttackerAfterimages) ride the copy
  -- center without a parallel sprite owner.
  if type(picture.spriteOffsetX) == "number" then
    copy.centerX = copy.centerX + picture.spriteOffsetX
  end
  if type(picture.spriteOffsetY) == "number" then
    copy.centerY = copy.centerY + picture.spriteOffsetY
  end
  if type(picture.oamMode) == "string" then
    copy.oamMode = picture.oamMode
  end
  -- A per-copy native scale grows or shrinks the drawn rectangle
  -- about the copy center; the picture pass reads width and height,
  -- never the strip-crop scale fields, for these pictures.
  if type(picture.spriteScaleX) == "number" then
    copy.width = copy.width * picture.spriteScaleX / 256
  end
  if type(picture.spriteScaleY) == "number" then
    copy.height = copy.height * picture.spriteScaleY / 256
  end
  return copy
end

-- Collects every depth-ordered battler shadow, picture and transient
-- effect picture as native submissions for the shared 3D target.
-- Vanished and undrawn battlers submit nothing. Every returned record
-- belongs to the main-frame scratch.
---@param assets table<string, unknown> injected asset holder
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param players table<integer, table<string, unknown>> live player-side battler facts in slot order
---@param enemies table<integer, table<string, unknown>> live enemy-side battler facts in slot order
---@param singles boolean true while the battle keeps its single layout
---@param scratch table<string, unknown> main-frame scratch owning the records
---@return table<integer, table<string, unknown>> picture submissions in native order
---@return table<integer, table<string, unknown>> animation sprite copies in creation order
---@return table<string, table<string, unknown>> live source pictures keyed by combatant and activation
local function collectPictureSubmissions(assets, view, players, enemies, singles, scratch)
  local pictures = Compose.clearArray(scratch.submissions)
  local copies = Compose.clearArray(scratch.copies)
  local battlerPictures = scratch.sources
  Compose.clearTable(battlerPictures)
  local activationKey = Compose.activationKey
  -- Managed copies outlive their source's live visibility: a withdrawn
  -- or hidden battler still owns its slot row for copy resolution, so
  -- hidden slot occupants referenced by copy slots join the source map.
  -- Their own pictures stay suppressed by the visibility guard below;
  -- only their copies submit. The layout decision already reached this
  -- boundary on the live sides, so extending the lists changes no row.
  local wanted = scratch.wanted
  Compose.clearTable(wanted)
  local effects = assert(view.effectInstances, "battle snapshots carry transient effect instances")
  for _, effect in ipairs(effects) do
    local slotPicture = type(effect.picture) == "table" and effect.picture or nil
    local sourceActivation = type(slotPicture) == "table" and slotPicture.battlerActivation or nil
    if type(sourceActivation) == "table" then
      wanted[activationKey(sourceActivation)] = true
    end
  end
  -- The effect BG layer (BG2) copy and the object-window silhouette
  -- resolve their sources through the same map: a bound source that
  -- left the live sides still joins it, so a required copy never
  -- depends on the source's own live visibility.
  local sceneAnimation = type(view.sceneAnimation) == "table" and view.sceneAnimation or nil
  local bg2Main = sceneAnimation ~= nil and sceneAnimation.main or nil
  local bg2Planes = type(bg2Main) == "table" and bg2Main.planes or nil
  local bg2 = type(bg2Planes) == "table" and bg2Planes.bg2 or nil
  local bg2Picture = type(bg2) == "table" and bg2.cleared ~= true and bg2.picture or nil
  if
    type(bg2Picture) == "table"
    and type(bg2Picture.combatant) == "number"
    and type(bg2Picture.activation) == "number"
  then
    wanted[activationKey(bg2Picture)] = true
  end
  local silhouette = sceneAnimation ~= nil and sceneAnimation.objWindowSilhouette or nil
  if
    type(silhouette) == "table"
    and type(silhouette.combatant) == "number"
    and type(silhouette.activation) == "number"
  then
    wanted[activationKey(silhouette)] = true
  end
  local sourcePlayers = Compose.clearArray(scratch.sourcePlayers)
  local sourceEnemies = Compose.clearArray(scratch.sourceEnemies)
  for _, battler in ipairs(players) do
    sourcePlayers[#sourcePlayers + 1] = battler
  end
  for _, battler in ipairs(enemies) do
    sourceEnemies[#sourceEnemies + 1] = battler
  end
  if next(wanted) ~= nil then
    local liveKeys = scratch.liveKeys
    Compose.clearTable(liveKeys)
    for _, battler in ipairs(players) do
      liveKeys[activationKey(battler)] = true
    end
    for _, battler in ipairs(enemies) do
      liveKeys[activationKey(battler)] = true
    end
    local hiddenPlayers = Compose.clearArray(scratch.hiddenPlayers)
    local hiddenEnemies = Compose.clearArray(scratch.hiddenEnemies)
    if type(view.battlers) == "table" then
      for _, battler in ipairs(view.battlers) do
        if
          type(battler) == "table"
          and type(battler.combatant) == "number"
          and type(battler.activation) == "number"
          and wanted[activationKey(battler)] == true
          and liveKeys[activationKey(battler)] ~= true
        then
          if battler.side == 1 then
            hiddenPlayers[#hiddenPlayers + 1] = battler
          else
            hiddenEnemies[#hiddenEnemies + 1] = battler
          end
        end
      end
    end
    for _, battler in ipairs(hiddenPlayers) do
      sourcePlayers[#sourcePlayers + 1] = battler
    end
    for _, battler in ipairs(hiddenEnemies) do
      sourceEnemies[#sourceEnemies + 1] = battler
    end
  end
  for _, record in ipairs(pictureRecords(scratch, view, sourcePlayers, sourceEnemies, singles)) do
    local battler = record.battler
    local picture = battlerPicture(assets, battler, record.row, scratch)
    if type(battler.combatant) == "number" and type(battler.activation) == "number" and picture ~= nil then
      local entry = Compose.acquire(scratch.sourceEntries)
      entry.battler, entry.row, entry.picture = battler, record.row, picture
      battlerPictures[activationKey(battler)] = entry
    end
    if battler.visible ~= false and battler.vanished ~= true and battler.dontDraw ~= true then
      local shadow = shadowPicture(assets, battler, record.row, scratch)
      if shadow ~= nil then
        pictures[#pictures + 1] = shadow
      end
      if picture ~= nil then
        pictures[#pictures + 1] = picture
      end
    end
  end
  for _, effect in ipairs(effects) do
    local picture = effect.picture --[[@as table<string, unknown>?]]
    -- A source slot whose draw flag a scripted SetBattlerSpriteVisible or
    -- StopBattlerSpriteDraw cleared keeps its copy alive but hidden.
    if picture ~= nil and effect.draw ~= false then
      local sourceActivation = picture.battlerActivation
      if type(sourceActivation) == "table" then
        local source = battlerPictures[activationKey(sourceActivation)]
        -- A copy outlives its source's live visibility by design, and
        -- a source that has since left the presented set altogether
        -- (fainted and replaced while its occurrence still settles)
        -- submits no copy, exactly like a draw-flag-cleared slot:
        -- the slot stays alive for its owner to release, but there
        -- is no presented picture left to copy from.
        if source ~= nil then
          local copy = battlerCopyPicture(assets, picture, source, scratch)
          if type(effect.priority) == "number" then
            copy.priority = effect.priority
          end
          copy.drawPriority = numberOr(effect.drawPriority, Compose.COPY_DRAW_PRIORITY)
          copy.creationOrder = #copies + 1
          -- A slot palette blend rewrites the copy's own OBJ palette.
          if type(effect.paletteFade) == "table" then
            copy.paletteFade = effect.paletteFade
          end
          if type(effect.grayTone) == "number" then
            copy.grayTone = effect.grayTone
          end
          copy.mosaic = effect.mosaic == true
          copies[#copies + 1] = copy
        end
      elseif type(picture.oamPriority) == "number" then
        -- A script-created sprite rides the OBJ layer like a battler
        -- copy: its OAM priority decides which side of the battler
        -- pictures it composites against.
        local copy = effectPicture(assets, picture, scratch)
        copy.priority = picture.oamPriority
        copy.drawPriority = numberOr(picture.drawPriority, Compose.COPY_DRAW_PRIORITY)
        copy.creationOrder = #copies + 1
        copy.oamMode = picture.oamMode
        copies[#copies + 1] = copy
      else
        pictures[#pictures + 1] = effectPicture(assets, picture, scratch)
      end
    end
  end
  return pictures, copies, battlerPictures
end

---@param value number? normalized channel
---@return integer five-bit channel
function Compose.five(value)
  local channel = math.floor((value or 1) * 31 + 0.5)
  if channel < 0 then
    return 0
  elseif channel > 31 then
    return 31
  end
  return channel
end

-- Native clip-space extent behind one submitted picture: the shared 3D
-- target consumes homogeneous clip vertices with identity matrices, so
-- the submitted screen rectangle maps exactly once here.
---@param picture table<string, unknown> collected picture submission
---@param ordinal integer native submission ordinal behind the primitive
---@param scratch table<string, unknown> main-frame scratch owning the record
---@return table<string, unknown> ordered native polygon
local function pictureToPrimitive(picture, ordinal, scratch)
  local staged = picture.image
  if type(staged) ~= "userdata" and (type(staged) ~= "table" or type(staged.getDimensions) ~= "function") then
    error("picture submission " .. tostring(picture.kind) .. " carries no measurable image", 0)
  end
  local imageWidth, imageHeight = staged:getDimensions()
  local pool = scratch.primitivePool
  local used = pool.used + 1
  pool.used = used
  local primitive = pool[used]
  if primitive == nil then
    primitive = { vertices = {}, color5 = {}, mosaicOrigin = {}, imageSize = {} }
    pool[used] = primitive
  end
  BattlePicturePass.clipVerticesInto(picture, primitive.vertices)
  local color5 = primitive.color5
  color5.r, color5.g, color5.b = Compose.five(picture.tintR), Compose.five(picture.tintG), Compose.five(picture.tintB)
  local origin = primitive.mosaicOrigin
  origin[1], origin[2] = picture.frameX or 0, picture.frameY or 0
  local size = primitive.imageSize
  size[1], size[2] = imageWidth, imageHeight
  primitive.kind = picture.kind or "picture"
  primitive.alpha5 = Compose.five(picture.alpha)
  primitive.polygonId = 5
  primitive.image = picture.image
  primitive.palette = picture.palette
  primitive.imageKind = picture.imageKind
  primitive.paletteFade = picture.paletteFade
  primitive.mosaicSize = picture.mosaicSize
  primitive.sampler = FIXED_PICTURE_SAMPLER
  -- Every staged picture texture carries transparent texels (portrait
  -- corners, shadow ellipses, effect cutouts): alpha-zero texels must
  -- discard in the cutout pass instead of writing depth on the
  -- opaque path and occluding the pictures behind their corners.
  primitive.alphaUsage = FIXED_PICTURE_ALPHA_USAGE
  primitive.submissionOrdinal = ordinal
  primitive.flags = Compose.PICTURE_FLAGS
  primitive.centerX = picture.centerX
  primitive.centerY = picture.centerY
  primitive.width = picture.width
  primitive.height = picture.height
  primitive.zCenter = picture.kind == "shadow" and BattleScene.SHADOW_DEPTH or picture.zCenter
  primitive.pictureVisible = picture.pictureVisible
  primitive.xOffset = picture.xOffset
  primitive.yOffset = picture.yOffset
  primitive.xOffset2 = picture.xOffset2
  primitive.yOffset2 = picture.yOffset2
  primitive.scaleX = picture.scaleX
  primitive.scaleY = picture.scaleY
  primitive.paletteOffset = picture.paletteOffset
  primitive.shadowHeight = picture.shadowHeight
  primitive.frameX = picture.frameX
  primitive.frameY = picture.frameY
  primitive.frameW = picture.frameW
  primitive.frameH = picture.frameH
  primitive.flipH = picture.flipH
  primitive.flipV = picture.flipV
  primitive.rotation = picture.rotation
  primitive.rotationX = picture.rotationX
  primitive.rotationY = picture.rotationY
  primitive.rotationZ = picture.rotationZ
  primitive.pivotX = picture.pivotX
  primitive.pivotY = picture.pivotY
  return primitive
end

-- Appends native particle polygons in manager allocation-slot order
-- (ParticleSystem_DrawAll draws slots ascending): the persistent
-- encounter and ball managers allocate before per-move systems, so they
-- submit first and transient move polygons draw on top when translucent
-- systems overlap. The capture already ran at the native graphics phase;
-- drawing never advances simulation or RNG.
-- Collection rides the shared SplParticleDraw producer so the battle
-- compositor and the evolution pane classify identical primitives.
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param out table<integer, table<string, unknown>> caller-owned ordered primitive array
---@param pool { used: integer, [integer]: table<string, unknown> }? caller-owned primitive record pool
local function collectParticlePrimitives(view, out, pool)
  for _, key in ipairs(Compose.PARTICLE_KEYS) do
    local systems = view[key] --[[@as table<integer, table<string, unknown>>?]]
    if systems ~= nil then
      SplParticleDraw.collectSystemsPrimitives(systems, out, pool)
    end
  end
end

-- Default engine plane priorities behind the typed frame.
local ENGINE_PRIORITY = {
  main = { world3d = 1, window = 0, transition = 1, battlefield = 3 },
  sub = { menu = 1, window = 0, transition = 1, battlefield = 3 },
}
local ENGINE_WORLD_ROLE = { main = "world3d", sub = "menu" }
local NATIVE_LAYOUT = { scale = 1, offsetX = 0, offsetY = 0 }

---@param value unknown optional numeric coefficient
---@return integer clamped 0..16 hardware coefficient
local function clampCoefficient(value)
  if type(value) ~= "number" then
    return 0
  end
  if value < 0 then
    return 0
  elseif value > 16 then
    return 16
  end
  return math.floor(value)
end

-- Copies string-keyed blend target flags as booleans onto a target map.
---@param target table<string, boolean> owned target map under writing
---@param source unknown scripted or system target record
function Compose.overlayTargets(target, source)
  if type(source) == "table" then
    for role, value in pairs(source) do
      if type(role) == "string" then
        target[role] = value == true
      end
    end
  end
end

-- One owned nested table of an animation record, emptied for rewriting.
---@param out table<string, unknown> animation record owning the tables
---@param field string private field naming the owned table
---@return table<string, unknown> emptied owned table
function Compose.ownedTable(out, field)
  local owned = out[field]
  if owned == nil then
    owned = {}
    out[field] = owned
  else
    Compose.clearTable(owned)
  end
  return owned
end

---@param out table<string, unknown> animation record owning the blend
---@param mode string blend mode name
---@param eva integer blend coefficient A
---@param evb integer blend coefficient B
---@param evy integer blend coefficient Y
---@return table<string, unknown> owned blend record
function Compose.blendRecord(out, mode, eva, evb, evy)
  local blend = out._blend
  if blend == nil then
    blend = {}
    out._blend = blend
  end
  blend.mode, blend.eva, blend.evb, blend.evy = mode, eva, evb, evy
  return blend
end

Compose.VISIBLE_ROLES = { "window", "transition", "battlefield", "objects" }

---@param value unknown scripted fade channel
---@return integer clamped 0..31 channel
function Compose.fadeChannel(value)
  if type(value) ~= "number" or value ~= value then
    return 0
  end
  local floored = math.floor(value)
  if floored < 0 then
    return 0
  elseif floored > 31 then
    return 31
  end
  return floored
end

-- Normalizes one scripted palette fade into an owned record.
---@param out table<string, unknown> animation record owning the fade
---@param field string private field naming the owned record
---@param source table<string, unknown> scripted fade with color and amount
---@return table<string, unknown> owned fade record
function Compose.fadeRecord(out, field, source)
  local color = type(source.color) == "table" and source.color --[[@as table<string, unknown>]] or Compose.EMPTY
  local record = out[field]
  if record == nil then
    record = {}
    out[field] = record
  end
  record.colorR = Compose.fadeChannel(color.r)
  record.colorG = Compose.fadeChannel(color.g)
  record.colorB = Compose.fadeChannel(color.b)
  record.amount = clampCoefficient(source.amount)
  return record
end

-- Normalizes one engine compositor state behind the typed frame.
-- priorityOverride carries the selected menu layout's compiled
-- per-plane priorities keyed by sub-engine role; the ROM records own
-- menu order, so a fixed sub-engine map is never equivalent. The record
-- and its owned nested tables are rewritten in place per present; an
-- absent record starts fresh.
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param engine string "main" or "sub" engine behind the frame
---@param priorityOverride table<string, integer>? layout priorities by role behind the frame
---@param out table<string, unknown>? animation record from the previous present of this frame slot
---@return table<string, unknown> normalized compositor animation state
local function compositionAnimation(view, engine, priorityOverride, out)
  out = out or {}
  local worldRole = assert(ENGINE_WORLD_ROLE[engine], "composition engines are main or sub")
  local defaults = ENGINE_PRIORITY[engine]
  local sceneAnimation = view.sceneAnimation --[[@as table<string, unknown>?]]
  local perEngine = type(sceneAnimation) == "table" and sceneAnimation[engine] or nil
  local compositor = type(perEngine) == "table" and type(perEngine.compositor) == "table" and perEngine.compositor
    or Compose.EMPTY
  local systemBlend = type(perEngine) == "table" and perEngine.systemBlend or nil
  local visible = Compose.ownedTable(out, "_visible")
  local visibleSource = type(compositor.visible) == "table" and compositor.visible or nil
  local worldValue = visibleSource ~= nil and visibleSource[worldRole] or nil
  visible[worldRole] = worldValue == nil and true or worldValue
  for _, role in ipairs(Compose.VISIBLE_ROLES) do
    local value = visibleSource ~= nil and visibleSource[role] or nil
    visible[role] = value == nil and true or value
  end
  local priority = Compose.ownedTable(out, "_priority")
  local prioritySource = type(compositor.priority) == "table" and compositor.priority or nil
  for role, default in pairs(defaults) do
    local value = prioritySource ~= nil and prioritySource[role] or nil
    priority[role] = value == nil and default or value
  end
  if type(priorityOverride) == "table" then
    for role, value in pairs(priorityOverride) do
      if priority[role] ~= nil and type(value) == "number" then
        priority[role] = value
      end
    end
  end
  -- Blend target masks arrive as absolute register state, so scripted
  -- keys survive even when the fallback names no role. The animation
  -- system's default blend is the base register state; every later
  -- scripted write overrides it per role.
  local firstTarget = Compose.ownedTable(out, "_firstTarget")
  local secondTarget = Compose.ownedTable(out, "_secondTarget")
  local objTargets = Compose.ownedTable(out, "_objTargets")
  if systemBlend ~= nil then
    Compose.overlayTargets(firstTarget, systemBlend.firstTarget)
    Compose.overlayTargets(secondTarget, systemBlend.secondTarget)
    Compose.overlayTargets(objTargets, systemBlend.objTargets)
  end
  Compose.overlayTargets(firstTarget, compositor.firstTarget)
  Compose.overlayTargets(secondTarget, compositor.secondTarget)
  Compose.overlayTargets(objTargets, compositor.objTargets)
  local scriptedTargets = next(firstTarget) ~= nil or next(secondTarget) ~= nil
  local blend = Compose.blendRecord(out, "none", 0, 0, 0)
  if systemBlend ~= nil and type(systemBlend.blend) == "table" then
    Compose.blendRecord(
      out,
      systemBlend.blend.mode or "none",
      clampCoefficient(systemBlend.blend.eva),
      clampCoefficient(systemBlend.blend.evb),
      clampCoefficient(systemBlend.blend.evy)
    )
  end
  local captureBlendActive = false
  if engine == "main" then
    -- Capture owns the blend register only while its translucent actor
    -- is live: a generic scalar patch must never expand the capture
    -- masks or suppress an explicit compositor write. Both branches
    -- share the ball actor as the single source of truth.
    local captureBallActive = false
    local opening = view.openingPresentation
    if type(opening) == "table" then
      local fadeBall = opening.ballThrow
      if type(fadeBall) == "table" and fadeBall.visible == true and fadeBall.oamMode == "translucent" then
        local fadeA = fadeBall.fadeAlpha
        local fadeB = fadeBall.fadeBeta
        if type(fadeA) == "number" and fadeA >= 0 and fadeA <= 16 and type(fadeB) == "number" then
          captureBallActive = true
        end
      end
    end
    local spriteBlend = view.spriteBlend --[[@as table<string, unknown>?]]
    if type(spriteBlend) == "table" and type(spriteBlend.blendCoefficientA) == "number" then
      Compose.blendRecord(
        out,
        "alpha",
        clampCoefficient(spriteBlend.blendCoefficientA),
        clampCoefficient(spriteBlend.blendCoefficientB),
        0
      )
      if captureBallActive then
        -- Native ball first-target NONE and second-target
        -- BG0..BG3/OBJ/BD: replace any inherited ordinary masks with
        -- the complete capture register instead of overlaying them, so
        -- a stale ordinary first-target or conflicting OBJ target can
        -- never leak into a capture frame. Mark every native second
        -- plane eligible so the ball stays translucent over
        -- world3d/window/transition as well as the battlefield.
        Compose.clearTable(firstTarget)
        Compose.clearTable(secondTarget)
        secondTarget.world3d = true
        secondTarget.window = true
        secondTarget.transition = true
        secondTarget.battlefield = true
        Compose.clearTable(objTargets)
        objTargets.second = true
        captureBlendActive = true
      else
        -- Ordinary move-animation scalar patch: publish its coefficients
        -- with the established generic masks. An explicit compositor
        -- blend below still wins, preserving the generic arbitration.
        firstTarget[worldRole] = true
        secondTarget.battlefield = true
      end
    end
  else
    -- Ordinary sub-engine menus blend BG1 over the planes below it
    -- with the source EVA/EVB pair; planes above the blend cover the
    -- result like any opaque plane. A scripted sub-screen write names
    -- its own absolute BG0/BG1 masks instead of this default.
    if not scriptedTargets then
      Compose.blendRecord(out, "alpha", 8, 12, 0)
      firstTarget.window = true
      secondTarget.menu = true
      secondTarget.transition = true
      secondTarget.battlefield = true
    end
  end
  -- A scripted compositor blend never replaces the live capture-ball
  -- coefficients while the translucent actor owns the register.
  if type(compositor.blend) == "table" and captureBlendActive ~= true then
    local source = compositor.blend --[[@as table<string, unknown>]]
    Compose.blendRecord(
      out,
      source.mode or "none",
      clampCoefficient(source.eva),
      clampCoefficient(source.evb),
      clampCoefficient(source.evy)
    )
  end
  local brightness = out._brightness
  if brightness == nil then
    brightness = {}
    out._brightness = brightness
  end
  brightness.mode, brightness.coefficient, brightness.planes = "none", 0, nil
  if type(compositor.brightness) == "table" then
    local source = compositor.brightness --[[@as table<string, unknown>]]
    brightness.mode = source.mode or "none"
    brightness.coefficient = clampCoefficient(source.coefficient)
    brightness.planes = source.planes
  end
  -- Scripted MAIN_BG palette fades darken the battlefield plane toward
  -- their target color by the stepped amount (retail
  -- BattleAnimFunc_FadeBgPalette over the battle BG mask for the
  -- battlefield target, over the effect bank for the effect target);
  -- battler pictures and HUD keep their own colors. While an effect
  -- layer replaces the battlefield, only the effect fade reaches the
  -- shader: the battlefield fade tints banks the effect screen does
  -- not draw from, so it stays invisible until the layer comes down.
  local battlefieldFade = nil
  if engine == "main" then
    local fadeSource = nil
    if sceneAnimation ~= nil and sceneAnimation.backgroundLayerInstalled == true then
      fadeSource = compositor.effectBackgroundFade
    else
      fadeSource = compositor.battlefieldFade
    end
    if type(fadeSource) == "table" then
      battlefieldFade = Compose.fadeRecord(out, "_battlefieldFade", fadeSource)
    end
  end
  -- Capture-only MAIN_BG/MAIN_OBJ fade for the post-catch handoff:
  -- darkens the message window and OBJ planes with the same source
  -- coefficient as the BG3 fade above. Ordinary move effects never set
  -- this channel, so their window/OBJ coverage stays unchanged.
  local captureFade = nil
  if engine == "main" and type(compositor.captureFade) == "table" then
    captureFade = Compose.fadeRecord(out, "_captureFade", compositor.captureFade)
  end
  out.visible = visible
  out.priority = priority
  out.firstTarget = firstTarget
  out.secondTarget = secondTarget
  out.backdrop = compositor.backdrop or Compose.NO_BACKDROP
  out.windows = type(compositor.windows) == "table" and compositor.windows or Compose.EMPTY
  out.blend = blend
  out.brightness = brightness
  -- Scripted MAIN_BG palette grayscale grays the battlefield plane
  -- through the composite resolve; the fade-buffer copy needs no
  -- stored content because every plane re-renders from source.
  out.grayscaleBattlefield = engine == "main" and compositor.paletteGrayscale == true
  out.battlefieldFade = battlefieldFade
  out.captureFade = captureFade
  out.objTargets = objTargets
  return out
end

-- Normalizes the published OBJ mosaic register behind the typed frame:
-- the battle animation system writes only the OBJ half of REG_MOSAIC, a
-- register value v selects a (v + 1)-pixel block, and flagged sprites
-- sample through it. The picture pass expresses square blocks only.
---@param view table<string, unknown> internal semantic snapshot under drawing
---@return table<string, unknown>? mosaic frame state, nil without an OBJ mosaic write
local function frameMosaic(view)
  local sceneAnimation = view.sceneAnimation --[[@as table<string, unknown>?]]
  local mosaic = type(sceneAnimation) == "table" and sceneAnimation.mosaic or nil
  if type(mosaic) ~= "table" or (mosaic.objHorizontal == nil and mosaic.objVertical == nil) then
    return nil
  end
  local horizontal, vertical = mosaic.objHorizontal, mosaic.objVertical
  assert(
    type(horizontal) == "number"
      and horizontal % 1 == 0
      and horizontal >= 0
      and horizontal <= 15
      and type(vertical) == "number"
      and vertical % 1 == 0
      and vertical >= 0
      and vertical <= 15,
    "OBJ mosaic registers carry 4-bit sizes"
  )
  if horizontal ~= vertical then
    error("unsupported OBJ mosaic: " .. horizontal .. "x" .. vertical .. " blocks are not square", 0)
  end
  return { objSize = horizontal + 1 }
end

-- Selects the published scanline rows behind the typed frame.
---@param view table<string, unknown> internal semantic snapshot under drawing
---@return table<integer, table<string, integer>>? 192 scanline rows, nil while idle
local function frameScanlines(view)
  local sceneAnimation = view.sceneAnimation --[[@as table<string, unknown>?]]
  local rows = type(sceneAnimation) == "table" and sceneAnimation.scanlines or nil
  if rows == nil then
    return nil
  end
  assert(type(rows) == "table" and #rows == 192, "scene scanlines cover all 192 visible rows")
  local shifted = false
  for index = 1, 192 do
    local entry = rows[index]
    assert(
      type(entry) == "table" and type(entry.x) == "number" and type(entry.y) == "number",
      "scene scanline rows carry numeric offsets"
    )
    shifted = shifted or entry.x ~= 0 or entry.y ~= 0
  end
  return shifted and rows or nil
end

-- The displayed battler record behind one activation identity, nil
-- when the snapshot never presents it. Bound-layer and silhouette
-- resolution use it to tell a legitimately invisible battler (hidden,
-- vanished, undrawn, or substituted) from an unresolved reference.
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param combatant integer battler combatant identity under resolution
---@param activation integer battler activation identity under resolution
---@return table<string, unknown>? displayed battler record, nil when absent
local function displayedBattler(view, combatant, activation)
  if type(view.battlers) ~= "table" then
    return nil
  end
  for _, battler in
    ipairs(view.battlers --[[@as table<integer, table<string, unknown>>]])
  do
    if battler.combatant == combatant and battler.activation == activation then
      return battler
    end
  end
  return nil
end

-- Builds the object-window coverage fragment for a panel run: the
-- affected battler's live portrait shape feeds window coverage only
-- (never visible color), so the stripe transition shows exactly
-- through the mon silhouette. The fragment reuses the submitted live
-- picture geometry; stationary panel targets carry no entry offsets.
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param submissions table<integer, table<string, unknown>> collected picture submissions under matching
---@return table<string, unknown>? window-mode OBJ fragment, nil without a silhouette request
local function silhouetteFragment(view, submissions)
  local sceneAnimation = view.sceneAnimation --[[@as table<string, unknown>?]]
  local silhouette = type(sceneAnimation) == "table" and sceneAnimation.objWindowSilhouette or nil
  if type(silhouette) ~= "table" then
    return nil
  end
  local combatant = silhouette.combatant
  local activation = silhouette.activation
  assert(
    type(combatant) == "number" and type(activation) == "number",
    "object-window silhouettes name their battler activation"
  )
  local picture = nil
  for _, submission in ipairs(submissions) do
    if submission.combatant == combatant and submission.activation == activation and submission.kind ~= "shadow" then
      picture = submission
      break
    end
  end
  if picture == nil then
    local record = displayedBattler(view, combatant --[[@as integer]], activation --[[@as integer]])
    if
      record ~= nil
      and (record.visible == false or record.vanished == true or record.dontDraw == true or record.substitute == true)
    then
      -- Legitimately invisible: no live picture exists to silhouette.
      return nil
    end
    error(
      "object-window silhouette names battler "
        .. tostring(combatant)
        .. ":"
        .. tostring(activation)
        .. " whose picture the scene does not present",
      0
    )
  end
  if picture.image == nil then
    error(
      "object-window silhouette battler "
        .. tostring(combatant)
        .. ":"
        .. tostring(activation)
        .. " carries no picture image",
      0
    )
  end
  local fragment = Compose.silhouetteFragment
  if fragment == nil then
    fragment = { objPriority = 0, submissionOrder = 1, oamMode = "object-window" }
    local function drawSilhouetteFragment(graphics)
      Compose.drawSilhouette(graphics, fragment.picture)
    end
    fragment.draw = drawSilhouetteFragment
    Compose.silhouetteFragment = fragment
  end
  fragment.picture = picture
  fragment.contentKey = nil
  return fragment
end

-- Silhouette coverage samples through the portrait sampler so indexed
-- atlas pages resolve their transparent texels exactly like the 3D
-- picture pass; raw page draws stay opaque.
---@param graphics table<string, unknown> injected host graphics
---@param captured table<string, unknown> matched live picture submission
function Compose.drawSilhouette(graphics, captured)
  local art = captured.sampler or captured.image
  local image = captured.image
  local width = captured.width or 80
  local height = captured.height or 80
  local x = (captured.centerX or 128) - width / 2
  local y = (captured.centerY or 96) - height / 2
  local frameW, frameH = captured.frameW, captured.frameH
  if type(frameW) == "number" and type(frameH) == "number" then
    local pageWidth = image.width or width
    local pageHeight = image.height or height
    if type(image.getDimensions) == "function" then
      pageWidth, pageHeight = image:getDimensions()
    end
    local quad = quadFor(graphics, captured.frameX or 0, captured.frameY or 0, frameW, frameH, pageWidth, pageHeight)
    if captured.flipH == true then
      drawArtwork(graphics, art, quad, x + width, y, 0, -1, 1)
    else
      drawArtwork(graphics, art, quad, x, y)
    end
  else
    if captured.flipH == true then
      drawArtwork(graphics, art, nil, x + width, y, 0, -1, 1)
    else
      drawArtwork(graphics, art, nil, x, y)
    end
  end
end

-- Repo-relative shader source read through the archive-or-checkout
-- boundary every battle shader uses.
---@param path string repo-relative shader source path
---@return string shader source
local function readShaderSource(path)
  if love and love.filesystem then
    local ok, source = pcall(love.filesystem.read, path)
    if ok and type(source) == "string" and source ~= "" then
      return source
    end
  end
  local handle = io.open(path, "rb")
  if handle ~= nil then
    local source = handle:read("*a")
    handle:close()
    if type(source) == "string" and source ~= "" then
      return source
    end
  end
  error("cannot read battle shader source: " .. path, 0)
end

-- One shader serves every palette-faded copy on a graphics namespace.
-- The source blend rides the shared sampling-and-fade snippets so an
-- indexed portrait resolves through its exact palette before the 5-bit
-- mix, exactly like the picture pass.
local COPY_FADE_SHADER_PATH = "libs/hgss/src/presentation/shaders/battle_copy_palette_fade.glsl"
local copyFadeShaders = setmetatable({}, { __mode = "k" })

---@param graphics table<string, unknown> injected host graphics
---@return table<string, unknown> compiled copy palette-fade shader
local function copyFadeShader(graphics)
  local shader = copyFadeShaders[graphics]
  if shader == nil then
    shader = graphics.newShader(ImageAssetPool.withSharedSnippets(readShaderSource(COPY_FADE_SHADER_PATH)))
    copyFadeShaders[graphics] = shader
  end
  return shader
end

-- Draws one OBJ image under the source palette blend toward a target
-- color with the native integer coefficient. An indexed image resolves
-- through its exact palette first; a nil palette samples straight texels.
-- A coverage source keeps its own alpha over the opaque palette colors.
---@param graphics table<string, unknown> injected host graphics
---@param target number[] blend target as normalized RGB
---@param coefficient integer source blend coefficient 0..16
---@param palette table<string, unknown>|userdata|nil exact palette of an indexed image
---@param paletteOffset integer palette override offset in colors
---@param coverageSource boolean true when the image alpha is coverage over the palette
---@param grayTone integer gray tone coefficient, 0 keeps the staged colors
---@param image table<string, unknown>|userdata staged pixels under drawing
---@param ... unknown placement arguments forwarded to the draw call
local function drawPaletteFaded(
  graphics,
  target,
  coefficient,
  palette,
  paletteOffset,
  coverageSource,
  grayTone,
  image,
  ...
)
  local previous = graphics.getShader()
  local shader = copyFadeShader(graphics)
  graphics.setShader(shader)
  shader:send("u_fadeTarget", target)
  shader:send("u_fadeCoefficient", coefficient)
  shader:send("u_grayTone", grayTone)
  shader:send("u_coverageSource", coverageSource)
  if palette ~= nil then
    shader:send("u_usePalette", true)
    shader:send("u_paletteCount", palette:getWidth())
    shader:send("u_palette", palette)
    shader:send("u_paletteOffset", paletteOffset)
  else
    shader:send("u_usePalette", false)
  end
  local ok, err = pcall(graphics.draw, image, ...)
  graphics.setShader(previous)
  if not ok then
    error(err, 0)
  end
end

-- Draws one staged drawable under the source OBJ palette blend toward a
-- target color. Pool leases draw their staged pixels (indexed cells
-- through their exact palette) under the blend; plain uploaded images
-- draw directly.
---@param graphics table<string, unknown> injected host graphics
---@param image table<string, unknown>|userdata staged drawable under drawing
---@param target number[] blend target as normalized RGB
---@param coefficient integer source blend coefficient 0..16
---@param ... unknown placement arguments, quad first when present, forwarded to the draw call
function Paint.drawFaded(graphics, image, target, coefficient, ...)
  local drawable = image
  local palette = nil
  local coverageSource = false
  local sampler = samplerOf(image)
  if sampler ~= nil then
    -- Headless descriptors stay drawable-shaped for recording; they carry
    -- no staged pixels to unwrap. A live borrow keeps the shared exact
    -- nearest rule the sampler would have applied.
    local pixels = stagedPixelsOf(image)
    if pixels ~= nil and type(pixels.setFilter) == "function" then
      pixels:setFilter("nearest", "nearest")
    end
    drawable = pixels or image
    if sampler.kind == "r8" then
      palette = assert(sampler.palette, "indexed cells carry their exact palette") --[[@as table<string, unknown>]]
      if type(palette.setFilter) == "function" then
        palette:setFilter("nearest", "nearest")
      end
      coverageSource = sampler.coverage == true
    end
  end
  drawPaletteFaded(graphics, target, coefficient, palette, 0, coverageSource, 0, drawable, ...)
end

-- Task_ExpBarFullFlash blends the whole health-box palette toward
-- RGB(5,29,28) by the timeline's live coefficient.
Paint.HUD_FLASH_TARGET = { 5 / 31, 29 / 31, 28 / 31 }

-- Draws one health-box tile, through the full-bar flash blend while the
-- box carries a live coefficient.
---@param graphics table<string, unknown> injected host graphics
---@param art table<string, unknown>|userdata staged health-box strip
---@param flash integer? live flash coefficient, nil while the box rests
---@param quad unknown strip viewport under drawing
---@param ... unknown placement arguments forwarded to the draw call
function Paint.drawHudTile(graphics, art, flash, quad, ...)
  if flash == nil then
    drawArtwork(graphics, art, quad, ...)
  else
    Paint.drawFaded(graphics, art, Paint.HUD_FLASH_TARGET, flash, quad, ...)
  end
end

-- BlendColor over one printer triple: the health-box printers share the
-- box palette bank, so the full-bar flash blends their ink too.
---@param palette table<string, table<string, number>> printer RGB triple, channels 0..255
---@param flash integer? live flash coefficient, nil while the box rests
---@return table<string, table<string, number>> blended printer triple
function Paint.flashedPalette(palette, flash)
  if flash == nil then
    return palette
  end
  local function channel(value, target)
    local source5 = math.floor(value / 255 * 31 + 0.5)
    local blended = source5 + math.floor((target * 31 - source5) * flash / 16)
    blended = math.max(0, math.min(31, blended))
    return blended * 8 + math.floor(blended / 4)
  end
  local target = Paint.HUD_FLASH_TARGET
  local out = {}
  for role, color in pairs(palette) do
    if color.a == 0 then
      out[role] = color
    else
      out[role] = {
        r = channel(color.r, target[1]),
        g = channel(color.g, target[2]),
        b = channel(color.b, target[3]),
      }
    end
  end
  return out
end

-- Draws one copy under the source palette blend toward an RGB555 target
-- with the native integer coefficients.
---@param graphics table<string, unknown> injected host graphics
---@param picture table<string, unknown> resolved copy picture record
---@param quad unknown caller-owned source viewport
---@param x number draw position x
---@param y number draw position y
---@param scaleX number horizontal placement scale
---@param scaleY number vertical placement scale
---@param rotation number? placement rotation in radians
---@param originX number? placement origin offset X in pixels
---@param originY number? placement origin offset Y in pixels
local function drawFadedCopy(graphics, picture, quad, x, y, scaleX, scaleY, rotation, originX, originY)
  -- A gray tone without a palette fade still rides this shader path:
  -- the fade coefficient rests at zero and the tone does the work.
  local fade = picture.paletteFade --[[@as table<string, unknown>?]]
  local color = fade ~= nil and fade.targetColor or 0
  local intensity = fade ~= nil and fade.intensity or 0
  if fade ~= nil then
    assert(type(color) == "number" and color % 1 == 0, "palette fade carries RGB555 target color")
    assert(type(intensity) == "number" and intensity % 1 == 0, "palette fade carries integer intensity")
  end
  local palette = nil
  if picture.imageKind == "r8" then
    palette = assert(picture.palette, "indexed copy fades require their exact palette")
  end
  local paletteOffset = picture.paletteOffset --[[@as integer?]] or 0
  local target = Compose.fadeTarget
  target[1], target[2], target[3] =
    (color % 32) / 31, (math.floor(color / 32) % 32) / 31, (math.floor(color / 1024) % 32) / 31
  drawPaletteFaded(
    graphics,
    target,
    intensity,
    palette,
    paletteOffset,
    false,
    picture.grayTone or 0,
    picture.image,
    quad,
    x,
    y,
    rotation or 0,
    scaleX,
    scaleY,
    originX or 0,
    originY or 0
  )
end

-- One animation sprite copy as a native OBJ fragment. CreateBattlerSprite
-- builds a managed sprite (2D main VRAM, bgPriority 1) drawn by
-- SpriteSystem_DrawSprites after PokepicManager_DrawAll, so a copy
-- composites against the planes by OBJ priority instead of sharing the
-- picture depth buffer. The quad reuses the picture pass's own screen
-- geometry, so a copy can never drift from the picture it duplicates.
-- A copy that carries a 3D rotation has no OBJ expression here and stays
-- submitted as a picture; a palette fade rides the OBJ draw so the copy
-- keeps its native layer.
---@param picture table<string, unknown> resolved copy picture record
---@param scratch table<string, unknown> main-frame scratch owning the fragment record
---@return table<string, unknown>? OBJ fragment drawing the copy
local function copyFragment(picture, scratch)
  -- Script-created sprites may carry a Z rotation: their bands draw
  -- rotated about the band center on the OBJ layer. Every other
  -- rotation keeps the 3D submission, exactly as battler copies do.
  local scriptSprite = type(picture.oamPriority) == "number"
  if
    numberOr(picture.rotation, 0) ~= 0
    or numberOr(picture.rotationX, 0) ~= 0
    or numberOr(picture.rotationY, 0) ~= 0
    or (numberOr(picture.rotationZ, 0) ~= 0 and not scriptSprite)
  then
    return nil
  end
  local fade = picture.paletteFade
  local minX, minY, maxX, maxY, u0, v0, u1, v1 = BattlePicturePass.screenBounds(picture)
  local width, height = maxX - minX, maxY - minY
  if width <= 0 or height <= 0 then
    return nil
  end
  local image = picture.image
  if type(image) ~= "table" and type(image) ~= "userdata" then
    return nil
  end
  local pageWidth, pageHeight = 1, 1
  if type(image.getDimensions) == "function" then
    pageWidth, pageHeight = image:getDimensions()
  end
  local uWidth, vHeight = u1 - u0, v1 - v0
  if pageWidth <= 0 or pageHeight <= 0 or uWidth <= 0 or vHeight <= 0 then
    return nil
  end
  -- Only a drawable sampler resolves palette indices; a plain staged image
  -- samples directly. The 3D path always samples picture.image, so the
  -- fragment must fall back to it instead of drawing a non-drawable wrapper.
  local art = image
  if samplerOf(picture.sampler) ~= nil then
    art = picture.sampler
  end
  -- OAM priority: the creation template's bgPriority 1 until a callback's
  -- ManagedSprite_SetPriority rewrites it. The separate sprite-list draw
  -- priority only orders copies among themselves (copyDrawsBefore).
  local priority = numberOr(picture.priority, 1)
  assert(priority % 1 == 0 and priority >= 0 and priority <= 3, "battler sprite copies carry OAM priority 0..3")
  local oamMode = "normal"
  if picture.oamMode == "translucent" or picture.oamMode == "semitransparent" or picture.oamMode == "object-window" then
    oamMode = picture.oamMode
  end
  local pool = scratch.copyFragments
  local used = pool.used + 1
  pool.used = used
  local fragment = pool[used]
  if fragment == nil then
    local created = {}
    local function drawCopyFragment(graphics)
      Compose.drawCopyFragment(graphics, created)
    end
    created.draw = drawCopyFragment
    fragment = created
    pool[used] = fragment
  end
  fragment.objPriority = priority
  fragment.submissionOrder = 0
  fragment.oamMode = oamMode
  fragment.mosaicEnabled = picture.mosaic == true
  fragment.picture = picture
  fragment.art = art
  fragment.faded = type(fade) == "table" and fade.applied == true
  fragment.grayTone = type(picture.grayTone) == "number" and picture.grayTone or nil
  fragment.minX, fragment.minY, fragment.width, fragment.height = minX, minY, width, height
  fragment.u0, fragment.v0, fragment.uWidth, fragment.vHeight = u0, v0, uWidth, vHeight
  fragment.pageWidth, fragment.pageHeight = pageWidth, pageHeight
  fragment.flipH, fragment.flipV = picture.flipH == true, picture.flipV == true
  fragment.paletteOffset = scriptSprite and numberOr(picture.paletteOffset, 0) or 0
  fragment.rotation = 0
  fragment.centerX, fragment.centerY = nil, nil
  if scriptSprite then
    -- A negative authored scale mirrors the band geometry, which the
    -- axis-aligned bounds cannot see: fold it into the draw flips.
    local scaleX = picture.scaleX
    local scaleY = picture.scaleY
    if type(scaleX) == "number" and scaleX < 0 then
      fragment.flipH = not fragment.flipH
    end
    if type(scaleY) == "number" and scaleY < 0 then
      fragment.flipV = not fragment.flipV
    end
    if numberOr(picture.rotationZ, 0) ~= 0 then
      local corners = BattlePicturePass.screenVertices(picture)
      local topLeft, topRight, bottomLeft = corners[1], corners[2], corners[4]
      local centerX = (corners[1][1] + corners[2][1] + corners[3][1] + corners[4][1]) / 4
      local centerY = (corners[1][2] + corners[2][2] + corners[3][2] + corners[4][2]) / 4
      fragment.centerX, fragment.centerY = centerX, centerY
      fragment.width = math.sqrt((topRight[1] - topLeft[1]) ^ 2 + (topRight[2] - topLeft[2]) ^ 2)
      fragment.height = math.sqrt((bottomLeft[1] - topLeft[1]) ^ 2 + (bottomLeft[2] - topLeft[2]) ^ 2)
      fragment.minX, fragment.minY = centerX - fragment.width / 2, centerY - fragment.height / 2
      fragment.rotation = math.atan2(topRight[2] - topLeft[2], topRight[1] - topLeft[1])
      -- A negative authored scale already flipped the edge direction;
      -- the authored rotation is the edge angle less that half turn,
      -- with the sampling mirror carried by the draw flips above.
      if type(scaleX) == "number" and scaleX < 0 then
        fragment.rotation = fragment.rotation - math.pi
      end
    end
  end
  fragment.red = numberOr(picture.tintR, 1)
  fragment.green = numberOr(picture.tintG, 1)
  fragment.blue = numberOr(picture.tintB, 1)
  fragment.alpha = numberOr(picture.alpha, 1)
  return fragment
end

-- Draws one copy fragment from its recorded geometry.
---@param graphics table<string, unknown> injected host graphics
---@param fragment table<string, unknown> copy fragment record
function Compose.drawCopyFragment(graphics, fragment)
  local pageWidth, pageHeight = fragment.pageWidth, fragment.pageHeight
  local quad = quadFor(
    graphics,
    fragment.u0 * pageWidth,
    fragment.v0 * pageHeight,
    fragment.uWidth * pageWidth,
    fragment.vHeight * pageHeight,
    pageWidth,
    pageHeight
  )
  graphics.setColor(fragment.red, fragment.green, fragment.blue, fragment.alpha)
  local scaleX = fragment.flipH and -1 or 1
  local scaleY = fragment.flipV and -1 or 1
  if fragment.centerX ~= nil then
    if fragment.faded or fragment.grayTone ~= nil or (fragment.paletteOffset or 0) ~= 0 then
      drawFadedCopy(
        graphics,
        fragment.picture,
        quad,
        fragment.centerX,
        fragment.centerY,
        scaleX,
        scaleY,
        fragment.rotation,
        fragment.width / 2,
        fragment.height / 2
      )
    else
      drawArtwork(
        graphics,
        fragment.art,
        quad,
        fragment.centerX,
        fragment.centerY,
        fragment.rotation,
        scaleX,
        scaleY,
        fragment.width / 2,
        fragment.height / 2
      )
    end
    graphics.setColor(1, 1, 1, 1)
    return
  end
  local x = fragment.flipH and (fragment.minX + fragment.width) or fragment.minX
  local y = fragment.flipV and (fragment.minY + fragment.height) or fragment.minY
  if fragment.faded or fragment.grayTone ~= nil or (fragment.paletteOffset or 0) ~= 0 then
    drawFadedCopy(graphics, fragment.picture, quad, x, y, scaleX, scaleY)
  else
    drawArtwork(graphics, fragment.art, quad, x, y, 0, scaleX, scaleY)
  end
  graphics.setColor(1, 1, 1, 1)
end

---@param view table<string, unknown> internal semantic snapshot
---@return number horizontal background scroll in native pixels
---@return number vertical background scroll in native pixels
local function bgScrollOf(view)
  local scroll = view.bgScroll --[[@as table<string, unknown>?]]
  local scrollX, scrollY = 0, 0
  if type(scroll) == "table" then
    scrollX, scrollY = numberOr(scroll.x, 0), numberOr(scroll.y, 0)
  end
  -- Scripted SetBgScroll writes land on the main-engine compositor:
  -- the scene accumulates the delta registers into the position
  -- registers once per tick, so the position registers alone ride the
  -- base scroll here.
  local sceneAnimation = view.sceneAnimation --[[@as table<string, unknown>?]]
  local main = type(sceneAnimation) == "table" and sceneAnimation.main or nil
  local compositor = type(main) == "table" and main.compositor or nil
  if type(compositor) == "table" then
    scrollX = scrollX + numberOr(compositor.bgScrollX, 0)
    scrollY = scrollY + numberOr(compositor.bgScrollY, 0)
  end
  return scrollX, scrollY
end
-- Content keys name the complete pixel inputs behind one plane or OBJ
-- fragment as an opaque string: equal keys mean the painter would emit
-- identical pixels. View scalars serialize by value; staged art uses
-- its resolution key strings; immutable staged tables held under the
-- presentation lifetime use their identity. Keyless callbacks stay
-- volatile and always repaint. Text and window services are borrowed
-- production collaborators assumed stable for the presentation
-- lifetime; holder replacement disposes the pass that retains them.
---@param parts table<integer, string> key segments
---@return string opaque content key
local function paintKey(parts)
  return table.concat(parts, "|")
end

---@param value unknown scalar paint input under keying
---@return string stable scalar segment
local function keyScalar(value)
  if type(value) == "number" or type(value) == "string" or type(value) == "boolean" then
    return tostring(value)
  end
  return ""
end

-- Selects the battlefield scene branch behind the main plane: the
-- visible terrain slides use the unbaked intro scene, the retired BG3
-- raster covers ordinary battles, and the static scene image is the
-- fallback. Mirrors the painter's branch so keys and pixels agree.
---@param view table<string, unknown> internal semantic snapshot
---@return string scene branch behind the battlefield plane
local function battlefieldSceneKind(view)
  local opening = view.openingPresentation --[[@as table<string, unknown>?]]
  if type(opening) == "table" and type(opening.terrainSlides) == "table" then
    for _, slide in
      ipairs(opening.terrainSlides --[[@as table[] ]])
    do
      if type(slide) == "table" and slide.visible == true then
        return "intro"
      end
    end
  end
  if type(view.backgroundRaster) == "table" then
    return "raster"
  end
  return "image"
end

-- Whether any trainer picture is currently visible behind the battlefield:
-- slide cues or the static back/front visibility gates.
---@param view table<string, unknown> internal semantic snapshot
---@return boolean
local function battlefieldHasTrainers(view)
  local opening = view.openingPresentation --[[@as table<string, unknown>?]]
  if type(opening) ~= "table" then
    return false
  end
  local slides = opening.trainerSlides
  if type(slides) == "table" then
    for _, slide in
      ipairs(slides --[[@as table[] ]])
    do
      if type(slide) == "table" and slide.visible == true then
        return true
      end
    end
    return false
  end
  return opening.playerTrainerVisible == true or opening.foeTrainerVisible == true
end

-- Names the proven battlefield plane inputs: the scene branch with its
-- resolved art handle identity and effective scroll. Terrain and trainer
-- pictures stay volatile: while any slide or trainer is visible the
-- plane keeps no key and repaints. The scroll applies everywhere except
-- the unscrolled intro scene, exactly like the painter, and the resolved
-- scene handle is shared with the painter so pending-to-ready art and
-- palette replacement invalidate together with the pixels.
---@param view table<string, unknown> internal semantic snapshot
---@param kind string scene branch behind the plane
---@param scene table<string, unknown>|nil resolved scene drawable shared with the painter
---@param scrollX number effective horizontal scroll shared with the painter
---@param scrollY number effective vertical scroll shared with the painter
---@return string? opaque battlefield content key, nil while trainers or terrain paint
local function battlefieldContentKey(view, kind, scene, scrollX, scrollY)
  if kind == "intro" or battlefieldHasTrainers(view) then
    return nil
  end
  return paintKey({ "battlefield", kind, tostring(scene), keyScalar(scrollX), keyScalar(scrollY) })
end

-- Whether a thrown-ball actor is present behind the detail OBJ stage.
---@param view table<string, unknown> internal semantic snapshot
---@return boolean
local function detailBallPresent(view)
  local opening = view.openingPresentation --[[@as table<string, unknown>?]]
  if type(opening) ~= "table" then
    return false
  end
  if type(opening.ballThrowOld) == "table" or type(opening.ballThrow) == "table" then
    return true
  end
  return type(opening.recallBalls) == "table" and next(opening.recallBalls --[[@as table]]) ~= nil
end

-- Whether the detail window plane carries any content: narration text or
-- the level-up stat box. Genuinely absent content omits the plane instead
-- of submitting an always-running empty closure.
---@param view table<string, unknown> internal semantic snapshot
---@return boolean
local function detailWindowPresent(view)
  if type(view.message) == "string" and view.message ~= "" then
    return true
  end
  return view.levelUpStats ~= nil
end

-- Names the silhouette coverage inputs behind a panel run: the
-- silhouette target with the matched picture geometry.
---@param view table<string, unknown> internal semantic snapshot
---@param submissions table<integer, table<string, unknown>> collected picture submissions
---@return string? opaque silhouette key, nil without a silhouette target
local function silhouetteContentKey(view, submissions)
  local sceneAnimation = view.sceneAnimation --[[@as table<string, unknown>?]]
  local silhouette = type(sceneAnimation) == "table" and sceneAnimation.objWindowSilhouette or nil
  if type(silhouette) ~= "table" then
    return nil
  end
  if type(silhouette.combatant) ~= "number" or type(silhouette.activation) ~= "number" then
    return nil
  end
  for _, submission in ipairs(submissions) do
    if
      submission.combatant == silhouette.combatant
      and submission.activation == silhouette.activation
      and submission.kind ~= "shadow"
    then
      if submission.image == nil then
        return nil
      end
      return paintKey({
        "silhouette",
        keyScalar(silhouette.combatant),
        keyScalar(silhouette.activation),
        tostring(submission.image),
        keyScalar(submission.centerX),
        keyScalar(submission.centerY),
        keyScalar(submission.width),
        keyScalar(submission.height),
        keyScalar(submission.frameX),
        keyScalar(submission.frameY),
        keyScalar(submission.frameW),
        keyScalar(submission.frameH),
        keyScalar(submission.flipH),
      })
    end
  end
  return nil
end

-- Gauge families are immutable borrowed manifest records for the retained
-- pass lifetime: their identity (not a per-frame structural serialization)
-- plus the committed ball states and the shared resolved strip art name
-- the retained inputs. Ball states and visibility ride as scalars; the
-- painter consumes the same pre-resolved art handles.

-- Names the complete gauge OBJ inputs: the row visibility, the staged
-- family cells, the committed ball states and the resolved art
-- presence. The arts resolve once here and ride the painter, so keys
-- and pixels share one resolution.
---@param view table<string, unknown> internal semantic snapshot
---@param arts table<string, unknown> pre-resolved gauge strip art per side
---@return string opaque gauge content key
local function gaugeContentKey(view, arts)
  local opening = view.openingPresentation --[[@as table<string, unknown>?]]
  local families = view.gaugeFamilies --[[@as table<string, unknown>?]]
  local ownBalls = {}
  if type(view.ownBalls) == "table" then
    for index = 1, 6 do
      ownBalls[#ownBalls + 1] = keyScalar(view.ownBalls[index])
    end
  end
  local foeBalls = {}
  if type(view.foeBalls) == "table" then
    for index = 1, 6 do
      foeBalls[#foeBalls + 1] = keyScalar(view.foeBalls[index])
    end
  end
  return paintKey({
    "gauges",
    keyScalar(opening == nil or opening.playerGaugeVisible == true),
    keyScalar(opening ~= nil and opening.enemyGaugeVisible == true),
    keyScalar(view.battleKind),
    tostring(type(families) == "table" and families.player or nil),
    tostring(type(families) == "table" and families.enemy or nil),
    table.concat(ownBalls, ","),
    table.concat(foeBalls, ","),
    tostring(arts.playerArt),
    tostring(arts.enemyArt),
  })
end

-- Names the stripe transition plane behind a panel run: the
-- rasterized tilemap identity with its scroll.
---@param stripe table<string, unknown>? stripe snapshot under drawing
---@return string? opaque stripe key, nil while no stripe paints
local function stripeContentKey(stripe)
  if type(stripe) ~= "table" or stripe.raster == nil then
    return nil
  end
  local raster = stripe.raster --[[@as table<string, unknown>]]
  return paintKey({
    "stripe",
    tostring(raster),
    keyScalar(raster.width),
    keyScalar(raster.height),
    keyScalar(stripe.scrollX),
    keyScalar(stripe.scrollY),
  })
end

-- The effect BG layer (BG2) content a scripted CopyBattlerToBg bound:
-- the copied battler's first picture frame with its base palette, placed
-- over the battler's settled pokepic less its shadow height, or over the
-- live picture while the copy follows it. A ClearBattlerBg zeroes only
-- this layer's character data, so a cleared or unbound layer paints
-- nothing here and the battlefield layer keeps its own VRAM.
---@param assets table<string, unknown> injected asset holder
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param sources table<string, table<string, unknown>> live source pictures keyed by combatant and activation
---@param scratch table<string, unknown> main-frame scratch owning the records
---@param framePlanes table<string, table<string, unknown>?> presented planes behind a battlefield-bound BG2
---@return table<string, unknown>? transition plane record, nil while BG2 holds no copy
local function effectLayerPicture(assets, view, sources, scratch, framePlanes)
  local sceneAnimation = view.sceneAnimation --[[@as table<string, unknown>?]]
  local main = type(sceneAnimation) == "table" and sceneAnimation.main or nil
  local planes = type(main) == "table" and main.planes or nil
  local bg2 = type(planes) == "table" and planes.bg2 or nil
  if type(bg2) ~= "table" or bg2.cleared == true then
    return nil
  end
  if bg2.source == "battlefield" then
    -- A LoadBattleBgToLayerDefault binding replays the battle
    -- background plane itself behind the object window.
    return type(framePlanes) == "table" and framePlanes.battlefield or nil
  end
  if type(bg2.picture) ~= "table" then
    return nil
  end
  local bound = bg2.picture --[[@as table<string, unknown>]]
  assert(
    type(bound.combatant) == "number" and type(bound.activation) == "number",
    "effect layer copies name their battler activation"
  )
  local boundKey = tostring(bound.combatant) .. ":" .. tostring(bound.activation)
  local source = sources[boundKey]
  local sourceRecord = source ~= nil and source.battler or nil
  if sourceRecord ~= nil and sourceRecord.substitute == true and sourceRecord.formChangePicture ~= true then
    -- A substitute battler owns no mon portrait to copy: the bound
    -- layer legitimately stays blank until the real picture returns.
    return nil
  end
  if source == nil then
    local record = displayedBattler(view, bound.combatant --[[@as integer]], bound.activation --[[@as integer]])
    if record ~= nil and record.substitute == true and record.formChangePicture ~= true then
      return nil
    end
    if record ~= nil and type(record.portraitSelector) ~= "string" then
      error("effect layer copy battler " .. boundKey .. " carries no portrait selector", 0)
    end
    error("effect layer copy names battler " .. boundKey .. " whose picture the scene does not present", 0)
  end
  if type(source.battler.portraitSelector) ~= "string" then
    error("effect layer copy battler " .. boundKey .. " carries no portrait selector", 0)
  end
  local slot = Compose.acquire(scratch.pictures)
  slot.frozenSelector = source.battler.portraitSelector
  slot.follow = bg2.follow == true
  local copy = battlerCopyPicture(assets, slot, source, scratch)
  -- The effect plane scrolls as a whole (BgSetPosTextAndCommit on
  -- MAIN_2): shift the bound copy by the published BG2 scroll,
  -- independently of the battlefield (BG3) scroll.
  local effectScroll = view.effectScroll --[[@as table<string, unknown>?]]
  if type(effectScroll) == "table" then
    copy.centerX = numberOr(copy.centerX, 0) - numberOr(effectScroll.x, 0)
    copy.centerY = numberOr(copy.centerY, 0) - numberOr(effectScroll.y, 0)
  end
  local fragment = copy ~= nil and copyFragment(copy, scratch) or nil
  if fragment == nil then
    error("effect layer copy battler " .. boundKey .. " cannot build its copy fragment", 0)
  end
  local plane = scratch.effectLayerPlane
  if plane == nil then
    plane = {}
    scratch.effectLayerPlane = plane
  end
  plane.draw = fragment.draw
  return plane
end

-- Presents one main-engine frame through the screen compositor.
---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param layout table<string, unknown> world fit behind the present
---@param planes table<string, table<string, unknown>?> 2D content per role
---@param objects table<integer, table<string, unknown>> ordered OBJ fragments
local function presentMainFrame(resources, view, layout, planes, objects)
  local graphics = assert(resources.graphics, "the battle render borrows its host graphics")
  local assets = assert(resources.assets, "the battle render borrows its asset holder")
  -- Plane callbacks never present main frames today, but a nested present
  -- takes its own depth so it cannot rewrite the outer frame's records.
  Compose.mainDepth = Compose.mainDepth + 1
  local scratch = Compose.mainScratch[Compose.mainDepth]
  if scratch == nil then
    scratch = Compose.newMainScratch()
    Compose.mainScratch[Compose.mainDepth] = scratch
  end
  Compose.resetMainScratch(scratch)
  local primitives = Compose.clearArray(scratch.primitives)
  collectParticlePrimitives(view, primitives, scratch.particlePool)
  local players, enemies = BattleViewRoster.liveSides(view)
  local singles = not doublesFormat(view, players, enemies)
  local submissions, copies, sources = collectPictureSubmissions(assets, view, players, enemies, singles, scratch)
  for _, picture in ipairs(submissions) do
    primitives[#primitives + 1] = pictureToPrimitive(picture, #primitives + 1, scratch)
  end
  local frameObjects = Compose.clearArray(scratch.frameObjects)
  for _, fragment in ipairs(objects) do
    frameObjects[#frameObjects + 1] = fragment
  end
  -- Native submission order: the battler sprite list draws ascending
  -- draw priority (creation order breaking ties), after the caller's own
  -- OBJ fragments at the same OAM priority.
  table.sort(copies, Compose.copyDrawsBefore)
  for index, copy in ipairs(copies) do
    local fragment = copyFragment(copy, scratch)
    if fragment ~= nil then
      fragment.submissionOrder = index
      frameObjects[#frameObjects + 1] = fragment
    else
      primitives[#primitives + 1] = pictureToPrimitive(copy, #primitives + 1, scratch)
    end
  end
  local silhouette = silhouetteFragment(view, submissions)
  if silhouette ~= nil then
    local silhouetteKey = silhouetteContentKey(view, submissions)
    if silhouetteKey ~= nil then
      silhouette.contentKey = silhouetteKey
    end
    frameObjects[#frameObjects + 1] = silhouette
  end
  local framePlanes = planes
  local effectLayer = effectLayerPicture(assets, view, sources, scratch, planes)
  if effectLayer ~= nil then
    framePlanes = scratch.framePlanes
    Compose.clearTable(framePlanes)
    for role, entry in pairs(planes) do
      framePlanes[role] = entry
    end
    framePlanes.transition = effectLayer
  end
  local sceneAnimation = view.sceneAnimation --[[@as table<string, unknown>?]]
  local frame = scratch.frame
  frame.sourceTick = type(view.requestId) == "number" and view.requestId or 0
  frame.engine = "main"
  frame.animation = compositionAnimation(view, "main", nil, frame.animation)
  frame.primitives = primitives
  frame.planes = framePlanes
  frame.objects = frameObjects
  frame.layout = layout
  frame.scanlines = frameScanlines(view)
  frame.scanlineLayer = type(sceneAnimation) == "table" and sceneAnimation.scanlineLayer or nil
  frame.mosaic = frameMosaic(view)
  local r, g, b, a = saveColor(graphics)
  graphics.setColor(1, 1, 1, 1)
  local layer = assets:renderPictures(graphics, frame)
  Compose.mainDepth = Compose.mainDepth - 1
  graphics.draw(layer, 0, 0)
  restoreColor(graphics, r, g, b, a)
end

-- Maps the native menu slide snapshot onto sub-engine window state.
-- Only the sliding BG0/BG1 roles hide outside the two strips: the
-- BG2 backdrop stays visible over the full pane like the source
-- window composition, instead of flashing the black backdrop.
---@param menuWindows table<string, unknown> native slide regions and per-plane offsets
---@return table<string, unknown> sub-engine window records
local function slideWindowState(menuWindows)
  local top = assert(menuWindows.outsideTop, "menu window snapshot carries the upper outside region") --[[@as table<string, number>]]
  local bottom = assert(menuWindows.outsideBottom, "menu window snapshot carries the lower outside region") --[[@as table<string, number>]]
  return {
    win0 = { x = top.x, y = top.y, width = top.width, height = top.height },
    win1 = { x = bottom.x, y = bottom.y, width = bottom.width, height = bottom.height },
    outside = { mask = { menu = false, window = false } },
  }
end

-- Wraps one sub-engine plane draw with the slide scroll.
---@param graphics table<string, unknown> injected host graphics
---@param menuWindows table<string, unknown> native slide regions and per-plane offsets
---@param plane integer source lower BG plane behind the scroll
---@param draw fun(graphics: table<string, unknown>) plane content behind the scroll
local function drawSlidePlane(graphics, menuWindows, plane, draw)
  local top = assert(menuWindows.outsideTop, "menu window snapshot carries the upper outside region")
  local bottom = assert(menuWindows.outsideBottom, "menu window snapshot carries the lower outside region")
  local scroll = assert(menuWindows.scroll, "menu window snapshot carries per-plane BG offsets")
  local offset = assert(scroll[plane], "menu window snapshot carries each composited plane offset")
  local function drawRegion(region, yOffset)
    if region.width == 0 or region.height == 0 then
      return
    end
    LogicalSurface.clip(graphics, region, function()
      graphics.push("all")
      graphics.translate(-offset.x, -yOffset)
      local ok, err = pcall(draw, graphics)
      graphics.pop()
      if not ok then
        error(err, 0)
      end
    end)
  end
  drawRegion(top, offset.topY)
  drawRegion(bottom, offset.bottomY)
end

-- Sub-engine frame scratch, one record set per nesting depth: the
-- picture pass consumes a frame synchronously and compares values, never
-- identities, so each depth rewrites its records per present. A failed
-- present is terminal for the screen, so the depth needs no unwinding.
Paint.SUB_PLANE_ROLES = { "menu", "window", "transition", "battlefield" }
Paint.BARE_ROLES = { "menu", "window", "transition", "battlefield", "objects" }
Paint.EMPTY_SUB_OPTIONS = {}
Paint.EMPTY_SUB_PRIMITIVES = {}
Paint.EMPTY_SUB_OBJECTS = {}
Paint.subFrameScratch = {}
Paint.subFrameDepth = 0
Paint.dockScratch = {}

-- Shared read-only visibility map showing only one bare role.
---@type table<string, table<string, boolean>>
Paint.bareVisibility = {}

---@param bareRole string sub-engine role left visible
---@return table<string, boolean> shared read-only visibility map
function Paint.bareRoleVisibility(bareRole)
  local visible = Paint.bareVisibility[bareRole]
  if visible == nil then
    visible = {}
    for _, role in ipairs(Paint.BARE_ROLES) do
      visible[role] = role == bareRole
    end
    Paint.bareVisibility[bareRole] = visible
  end
  return visible
end

-- Presents one sub-engine frame through the screen compositor.
---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> semantic snapshot behind the content
---@param planeDraws table<string, { draw: fun(graphics: table<string, unknown>), contentKey: string? }> content per sub-engine role
---@param opts table<string, unknown>? presentation options
local function presentSubFrame(resources, view, planeDraws, opts)
  local graphics = assert(resources.graphics, "the battle render borrows its host graphics")
  local assets = assert(resources.assets, "the battle render borrows its asset holder")
  opts = opts or Paint.EMPTY_SUB_OPTIONS
  -- Plane callbacks may present nested sub frames (modal panes), so each
  -- nesting depth owns its scratch plane and frame records.
  Paint.subFrameDepth = Paint.subFrameDepth + 1
  local scratch = Paint.subFrameScratch[Paint.subFrameDepth]
  if scratch == nil then
    scratch = { planes = {}, entries = {}, slides = {}, frame = {} }
    Paint.subFrameScratch[Paint.subFrameDepth] = scratch
  end
  local animation =
    compositionAnimation(view, "sub", opts.priority --[[@as table<string, integer>?]], scratch.frame.animation)
  local slideWindows = opts.slideWindows --[[@as table<string, unknown>?]]
  if opts.bareRole ~= nil then
    animation.visible = Paint.bareRoleVisibility(opts.bareRole)
  end
  local planes = scratch.planes
  for _, role in ipairs(Paint.SUB_PLANE_ROLES) do
    planes[role] = nil
    local record = planeDraws[role]
    if record ~= nil then
      assert(type(record) == "table", "sub-engine planes carry their content records")
      local draw = assert(record.draw, "sub-engine plane records carry their paint")
      if slideWindows ~= nil and (role == "menu" or role == "window") then
        local plane = role == "menu" and 0 or 1
        local content = draw
        local function drawSlideContent(slideGraphics)
          drawSlidePlane(slideGraphics, slideWindows, plane, content)
        end
        draw = drawSlideContent
      end
      -- Slide-wrapped content keeps only keys that already name the
      -- slide offsets; producers never pass an unadjusted key through.
      local entry = scratch.entries[role]
      if entry == nil then
        entry = {}
        scratch.entries[role] = entry
      end
      entry.draw, entry.contentKey = draw, record.contentKey
      planes[role] = entry
    end
  end
  if slideWindows ~= nil then
    animation.windows = slideWindowState(slideWindows)
  end
  local frame = scratch.frame
  frame.sourceTick = type(view.requestId) == "number" and view.requestId or 0
  frame.engine = "sub"
  frame.animation = animation
  frame.primitives = Paint.EMPTY_SUB_PRIMITIVES
  frame.planes = planes
  frame.objects = opts.objects or Paint.EMPTY_SUB_OBJECTS
  frame.layout = opts.layout or NATIVE_LAYOUT
  local r, g, b, a = saveColor(graphics)
  graphics.setColor(1, 1, 1, 1)
  local layer = assets:renderPictures(graphics, frame)
  Paint.subFrameDepth = Paint.subFrameDepth - 1
  local clip = opts.clip --[[@as table<string, unknown>?]]
  if clip ~= nil then
    LogicalSurface.pushClip(graphics, clip.x, clip.y, clip.width, clip.height)
    graphics.draw(layer, 0, 0)
    graphics.pop()
  else
    graphics.draw(layer, 0, 0)
  end
  restoreColor(graphics, r, g, b, a)
end

-- Draws one compiled sprite object from its staged tile strip: tiles lay
-- out row-major from the object base tile, so each 8-pixel band is one
-- quad over the single strip row.
---@param graphics table<string, unknown> injected host graphics
---@param image table<string, unknown> staged strip handle under drawing
---@param stripWidth integer staged strip width in pixels
---@param baseX number anchor horizontal origin under drawing
---@param baseY number anchor vertical origin under drawing
---@param obj table<string, unknown> compiled object carrying tile, width, height, x, y
---@param flash integer? live health-box flash coefficient, nil for a resting draw
local function drawSpriteObject(graphics, image, stripWidth, baseX, baseY, obj, flash)
  local tile = obj.tile --[[@as integer]]
  local width = obj.width --[[@as integer]]
  local height = obj.height --[[@as integer]]
  local tilesPerRow = math.floor(width / 8)
  local rows = math.floor(height / 8)
  local flipX = obj.flipH == true
  local flipY = obj.flipV == true
  local x = baseX + obj.x --[[@as number]] + (flipX and width or 0)
  local scaleX = flipX and -1 or 1
  local scaleY = flipY and -1 or 1
  for row = 0, rows - 1 do
    local quad = quadFor(graphics, (tile + row * tilesPerRow) * 8, 0, width, STRIP_HEIGHT, stripWidth, STRIP_HEIGHT)
    local y = baseY + obj.y --[[@as number]] + (flipY and (rows - row) or row) * 8
    -- Leases draw through the shared sampler so indexed pixels resolve
    -- exactly and records carry staged identity; owned, test, and
    -- descriptor handles draw directly, which records them in headless
    -- composition.
    local lease = samplerOf(image)
    if flash ~= nil then
      Paint.drawHudTile(graphics, image, flash, quad, x, y, 0, scaleX, scaleY)
    elseif lease ~= nil then
      lease:drawQuad(graphics, quad, x, y, 0, scaleX, scaleY)
    else
      graphics.draw(image, quad, x, y, 0, scaleX, scaleY)
    end
  end
end

-- Draws the staged lesson finger centered on its sprite position. A
-- missing staged finger draws nothing under the existing pending path,
-- never a substitute.
---@param graphics table<string, unknown> injected host graphics
---@param assets table<string, unknown> injected asset holder
---@param x integer finger sprite center
---@param y integer finger sprite center
local function drawTutorialFinger(graphics, assets, x, y)
  local fingerArt = assets:drawable("battle:finger")
  if fingerArt == nil then
    return
  end
  local width, height = drawableDims(fingerArt)
  if type(width) ~= "number" or type(height) ~= "number" then
    width, height = 32, 32
  end
  drawArtwork(graphics, fingerArt, nil, x - math.floor(width / 2), y - math.floor(height / 2))
end

---@param graphics table<string, unknown> injected host graphics
---@param assets table<string, unknown> generated battle assets
---@param view table<string, unknown> battle snapshot under drawing
---@param layout string active menu layout
---@param regions table<integer, table<string, unknown>> menu hit regions
local function drawKeypadCursor(graphics, assets, view, layout, regions)
  if view.cursorVisible ~= true or type(view.selection) ~= "string" then
    return
  end
  -- The Shift, use-next, learn-confirm, and capture-nickname prompts track
  -- Yes/No while the source two-option planes name their confirm/back
  -- cells: resolve the answer onto its cell.
  local wanted = view.selection
  if
    (
      view.mode == "shift"
      or view.mode == "use-next"
      or view.mode == "confirm"
      or (view.mode == "outcome" and view.completionQuestion == true)
    ) and type(wanted) == "string"
  then
    wanted = wanted == "yes" and "confirm" or wanted == "no" and "back" or wanted
  end
  local selected = nil
  if layout == "command" and type(view.commands) == "table" then
    for index, command in ipairs(view.commands) do
      if command.id == view.selection then
        selected = regions[index]
        break
      end
    end
  else
    for _, region in ipairs(regions) do
      if region.id == wanted then
        selected = region
        break
      end
    end
  end
  if selected == nil then
    return
  end
  local image = assets:drawable("cursor")
  if image == nil then
    return
  end
  local section = assert(view.cursor, "battle view carries the source keypad cursor cell and animations")
  local stripWidth = stripWidthOf(image)
  if stripWidth == nil then
    return
  end
  local bounds = {}
  local targetGroup = view.targetGroup --[[@as table<string, unknown>?]]
  if layout == "target" and view.selection ~= "cancel" and type(targetGroup) == "table" then
    local sourceRegions = assert(BattleMenuRegions.forLayout("target"), "target cursors use source controls")
    local groups = targetGroup.groups --[[@as table<string, table[]>?]]
    if type(groups) == "table" then
      for _, group in ipairs({ groups.own, groups.foes }) do
        if type(group) == "table" and #group > 1 then
          local left, top = math.huge, math.huge
          local right, bottom = -math.huge, -math.huge
          for _, id in ipairs(group) do
            for _, region in ipairs(sourceRegions) do
              if region.id == id then
                left = math.min(left, region.x)
                top = math.min(top, region.y)
                right = math.max(right, region.x + region.w)
                bottom = math.max(bottom, region.y + region.h)
                break
              end
            end
          end
          if left < right and top < bottom then
            bounds[#bounds + 1] = { left = left + 8, right = right - 8, top = top + 8, bottom = bottom - 8 }
          end
        end
      end
    end
  end
  if #bounds == 0 then
    bounds[1] = {
      left = selected.x + 8,
      right = selected.x + selected.w - 8,
      top = selected.y + 8,
      bottom = selected.y + selected.h - 8,
    }
  end
  local tick = view.cursorTick --[[@as integer?]] or 0
  for _, box in ipairs(bounds) do
    for corner = 1, 4 do
      local animation = assert(section.animations[corner], "the cursor stages four corner animations")
      local totalDuration = 0
      for _, candidate in ipairs(animation.frames) do
        totalDuration = totalDuration + candidate.duration
      end
      local frameTick = totalDuration > 0 and tick % totalDuration or 0
      local elapsed = 0
      local frame = nil
      for _, candidate in ipairs(animation.frames) do
        if candidate.duration > 0 and frameTick < elapsed + candidate.duration then
          frame = candidate
          break
        end
        elapsed = elapsed + candidate.duration
      end
      frame = frame or assert(animation.frames[1], "each cursor corner animation has an initial frame")
      local cell = assert(section.cells[frame.cell + 1], "cursor animation selects a staged cell")
      local x = corner % 2 == 1 and box.left or box.right
      local y = corner <= 2 and box.top or box.bottom
      for _, object in ipairs(cell.objs) do
        drawSpriteObject(graphics, image, stripWidth --[[@as integer]], x + frame.x, y + frame.y, object)
      end
    end
  end
end

-- Draws one authored HUD composite at its anchor with the compiled local
-- offsets. A missing strip draws nothing, never a substitute.
---@param graphics table<string, unknown> injected host graphics
---@param assets table<string, unknown> injected asset holder
---@param artKey string staged strip identity under drawing
---@param anchor table<string, number> composite anchor under drawing
---@param objects table<integer, table<string, unknown>> staged source cell objects
---@param flash integer? live full-bar flash coefficient, nil while the box rests
local function drawHudComposite(graphics, assets, artKey, anchor, objects, flash)
  local art = assets:drawable(artKey)
  if art == nil then
    return
  end
  -- Headless descriptors and other pixel-less stand-ins carry no strip
  -- pixels: the composite stays missing exactly like an unstaged strip
  -- while anchors and wording still resolve.
  local stripWidth = stripWidthOf(art)
  if stripWidth == nil then
    return
  end
  for _, obj in ipairs(objects) do
    drawSpriteObject(
      graphics,
      art --[[@as table<string, unknown>]],
      stripWidth --[[@as integer]],
      anchor.x,
      anchor.y,
      obj,
      flash
    )
  end
end

---@param section table<string, unknown> staged HUD sprite section
---@return table<string, unknown> opening cell selected by the source animation
local function openingHudCell(section)
  local animation = assert(section.animation, "a staged HUD section carries its source animation")
  local firstFrame = assert(animation.frames[1], "a staged HUD animation carries its opening frame")
  return assert(section.cells[firstFrame.cell + 1], "a staged HUD animation selects a source cell")
end

---@param anchor table<string, number> source HUD anchor under drawing
---@param objects table<integer, table<string, unknown>> source cell objects under reading
---@param tile integer normalized source character tile
---@return number, number tile screen origin
local function hudTileOrigin(anchor, objects, tile)
  for _, obj in ipairs(objects) do
    if not obj.disabled then
      local columns = math.floor(obj.width / 8)
      local rows = math.floor(obj.height / 8)
      local offset = tile - obj.tile
      if offset >= 0 and offset < columns * rows then
        return anchor.x + obj.x + (offset % columns) * 8, anchor.y + obj.y + math.floor(offset / columns) * 8
      end
    end
  end
  error("native HUD number tile belongs to a source cell object", 0)
end

-- Groups one printer-window row into runs of horizontally contiguous
-- source tiles. A run clips once and prints its text once: the disjoint
-- per-tile clips of a run cover exactly the run's own rectangle. Runs land
-- in the caller-owned flat scratch array as (column, x, y, count)
-- quadruples, valid until the next call that reuses it.
---@param runs number[] caller-owned scratch array, overwritten
---@param anchor table<string, number> composite anchor under drawing
---@param objects table<integer, table<string, unknown>> source cell objects
---@param window table<integer, { tile: integer, count: integer }> printer window spans
---@param row integer window row (0 or 1)
---@param columns integer window width in tiles
---@return integer number of runs written
local function windowRowRuns(runs, anchor, objects, window, row, columns)
  local leading = window[row + 1]
  local count = 0
  local base = 0
  for column = 0, columns - 1 do
    local tile = column < leading.count and leading.tile + column or window[row + 3].tile + column - leading.count
    local sourceX, sourceY = hudTileOrigin(anchor, objects, tile)
    if count > 0 and sourceY == runs[base + 3] and sourceX == runs[base + 2] + runs[base + 4] * 8 then
      runs[base + 4] = runs[base + 4] + 1
    else
      count = count + 1
      base = (count - 1) * 4
      runs[base + 1], runs[base + 2], runs[base + 3], runs[base + 4] = column, sourceX, sourceY, 1
    end
  end
  return count
end

-- Scratch run storage for the printer windows: printers draw on the
-- render thread one window row at a time, never reentrantly.
Paint.printerRuns = {}

---@param patchSpans table<string, unknown> published source HUD patch spans
---@param category string patch category under lookup
---@param sideType integer native health-box side type
---@return table<integer, { tile: integer, count: integer }> ordered character spans for the side type
local function sideSpans(patchSpans, category, sideType)
  for _, record in
    ipairs(patchSpans[category] --[[@as table<integer, table<string, unknown>>]])
  do
    if record.sideType == sideType then
      return record.spans or { record }
    end
  end
  error("the HUD patch map covers " .. category .. " for side type " .. tostring(sideType), 0)
end

-- Projects one source printer position through the compact cell
-- transform; the paired layout draws at source scale.
---@param compactTransform table<string, number>? transformed source cell placement in compact layout
---@param x number source x
---@param y number source y
---@return number, number, number projected x, y, and scale
function Paint.projectPrinter(compactTransform, x, y)
  if compactTransform == nil then
    return x, y, 1
  end
  local scale = assert(compactTransform.scale, "compact printer layout carries its source scale")
  return compactTransform.x + x * scale, compactTransform.y + y * scale, scale
end

-- Draws one 8x8 health-box strip tile at its source position, through
-- the full-bar flash blend while the box carries a live coefficient.
function Paint.drawStripTile(graphics, art, stripWidth, stripHeight, compactTransform, index, x, y, flash)
  local drawX, drawY, scale = Paint.projectPrinter(compactTransform, x, y)
  Paint.drawHudTile(
    graphics,
    art,
    flash,
    quadFor(graphics, index * 8, 0, 8, 8, stripWidth, stripHeight),
    drawX,
    drawY,
    0,
    scale,
    scale
  )
end

-- Printer cells: a decimal digit selects its tile, anything else the
-- printer's fill tile.
---@param digitBase integer first printer digit tile
---@param character string? printed character
---@return integer strip tile index
function Paint.printerTile(digitBase, character)
  local digit = character ~= nil and tonumber(character) or nil
  if digit == nil then
    return digitBase + 10
  end
  return digitBase + math.floor(digit)
end

-- Prints one safari ball-counter window: each window renders whole, then
-- lands tile by tile with its background slot opaque, exactly like the
-- retail window-buffer copies.
function Paint.drawSafariWindow(
  graphics,
  text,
  patchSpans,
  anchor,
  objects,
  compactTransform,
  palette,
  category,
  content
)
  local window = sideSpans(patchSpans, category, 6)
  local background = palette.background --[[@as table<string, number>]]
  for row = 0, 1 do
    local runCount = windowRowRuns(Paint.printerRuns, anchor, objects, window, row, 13)
    for index = 0, runCount - 1 do
      local base = index * 4
      local column, runCountTiles = Paint.printerRuns[base + 1], Paint.printerRuns[base + 4]
      local x, y, scale =
        Paint.projectPrinter(compactTransform, Paint.printerRuns[base + 2], Paint.printerRuns[base + 3])
      local width = 8 * runCountTiles * scale
      LogicalSurface.pushClip(graphics, x, y, width, 8 * scale)
      local r, g, b, a = graphics.getColor()
      graphics.setColor(background.r / 255, background.g / 255, background.b / 255, 1)
      graphics.rectangle("fill", x, y, width, 8 * scale)
      graphics.setColor(r, g, b, a)
      graphics.push("all")
      graphics.translate(x, y)
      graphics.scale(scale, scale)
      drawRoleText(text, "hud", content, -column * 8, -row * 8, palette)
      graphics.pop()
      graphics.pop()
    end
  end
end

-- Prints the health-box character writes the way battle_hp_bar.c does:
-- the nickname through an 8x2-tile font-0 window filled with HUD color
-- 15 and printed in colors 14/2/15, the level's printer digits shifted
-- half a tile down across two tile rows, and, on boxes showing numbers,
-- the right-aligned current and left-aligned maximum HP digits. Every
-- write lands on its source character tile wherever the cell places it.
---@param graphics table<string, unknown> injected host graphics
---@param text table<string, unknown> borrowed text services
---@param assets table<string, unknown> injected asset holder
---@param view table<string, unknown> internal semantic snapshot carrying the HUD patch spans and palettes
---@param artKey string staged strip identity under drawing
---@param section table<string, unknown> staged HUD section publishing its printer digits
---@param anchor table<string, number> composite anchor under drawing
---@param objects table<integer, table<string, unknown>> source cell objects
---@param battler table<string, unknown> displayed battler facts under drawing
---@param sideType integer native health-box side type
---@param hpNumbers boolean true when the box prints its HP digits
---@param compactTransform table<string, number>? transformed source cell placement in compact layout
local function drawHudPrinters(
  graphics,
  text,
  assets,
  view,
  artKey,
  section,
  anchor,
  objects,
  battler,
  sideType,
  hpNumbers,
  compactTransform
)
  local art = assets:drawable(artKey)
  local stripWidth = art ~= nil and stripWidthOf(art) or nil
  local stripHeight = art ~= nil and stripHeightOf(art) or nil
  if art == nil or stripWidth == nil or stripHeight == nil then
    return
  end
  local patchSpans = assert(view.hudPatchSpans, "battle manifest carries source HUD patch spans")
  -- The safari ball-counter bar prints its two localized windows
  -- through the same thirteen-by-two tile route. The ink rides the
  -- bar's own palette bank (foreground 14, shadow 2, background 15).
  if view.battleKind == "safari" and battler.side == 1 then
    assert(type(view.safariBalls) == "number", "safari HUD prints its presented counter")
    local label = assert(view.safariLabelText, "safari HUD prints its localized ball label")
    local remaining = assert(view.safariRemainingText, "safari HUD prints its localized remaining count")
    local palette = paletteFromColors(
      assert(section.palette and section.palette.colors, "safari HUD carries its printer palette"),
      0,
      14,
      2,
      15
    ) --[[@as table<string, table<string, number>>]]
    Paint.drawSafariWindow(graphics, text, patchSpans, anchor, objects, compactTransform, palette, "safariLabel", label)
    Paint.drawSafariWindow(
      graphics,
      text,
      patchSpans,
      anchor,
      objects,
      compactTransform,
      palette,
      "safariRemaining",
      remaining
    )
    return
  end
  local digitBase = assert(section.digitBase, "health-box strips publish their printer digits") --[[@as integer]]

  local window = sideSpans(patchSpans, "nickname", sideType)
  local flash = battler.hudFlash --[[@as integer?]]
  local palette = Paint.flashedPalette(sourcePalette(view, "hud", 0, 14, 2, 15), flash)
  local name = battler.name
  assert(name ~= nil, "health boxes print their battler's name")
  if type(name) ~= "string" then
    name = tostring(name)
  end
  for row = 0, 1 do
    local runCount = windowRowRuns(Paint.printerRuns, anchor, objects, window, row, 8)
    for index = 0, runCount - 1 do
      local base = index * 4
      local column, runX, runY, tiles =
        Paint.printerRuns[base + 1],
        Paint.printerRuns[base + 2],
        Paint.printerRuns[base + 3],
        Paint.printerRuns[base + 4]
      local x, y, scale = Paint.projectPrinter(compactTransform, runX, runY)
      LogicalSurface.pushClip(graphics, x, y, 8 * tiles * scale, 8 * scale)
      for tile = 0, tiles - 1 do
        Paint.drawStripTile(
          graphics,
          art,
          stripWidth,
          stripHeight,
          compactTransform,
          digitBase + 10,
          runX + tile * 8,
          runY,
          flash
        )
      end
      graphics.push("all")
      graphics.translate(x, y)
      graphics.scale(scale, scale)
      drawRoleText(text, "hud", name, -column * 8, -row * 8, palette)
      graphics.pop()
      graphics.pop()
    end
  end

  if type(battler.level) == "number" then
    local level = sideSpans(patchSpans, "level", sideType)
    local digits = tostring(battler.level)
    for index = 0, 2 do
      local source = Paint.printerTile(digitBase, digits:sub(index + 1, index + 1))
      local sourceTopX, sourceTopY = hudTileOrigin(anchor, objects, level[1].tile + index)
      local topX, topY, scale = Paint.projectPrinter(compactTransform, sourceTopX, sourceTopY + 4)
      LogicalSurface.pushClip(graphics, topX, topY, 8 * scale, 4 * scale)
      Paint.drawStripTile(
        graphics,
        art,
        stripWidth,
        stripHeight,
        compactTransform,
        source,
        sourceTopX,
        sourceTopY + 4,
        flash
      )
      graphics.pop()
      local sourceBottomX, sourceBottomY = hudTileOrigin(anchor, objects, level[2].tile + index)
      local bottomX, bottomY, bottomScale = Paint.projectPrinter(compactTransform, sourceBottomX, sourceBottomY)
      LogicalSurface.pushClip(graphics, bottomX, bottomY, 8 * bottomScale, 4 * bottomScale)
      Paint.drawStripTile(
        graphics,
        art,
        stripWidth,
        stripHeight,
        compactTransform,
        source,
        sourceBottomX,
        sourceBottomY - 4,
        flash
      )
      graphics.pop()
    end
  end

  if hpNumbers then
    local current = string.format("%3d", assert(battler.hp, "player health boxes carry displayed HP"))
    local maximum = tostring(assert(battler.maxHp, "player health boxes carry maximum HP"))
    local currentTile = sideSpans(patchSpans, "currentHp", sideType)[1].tile
    local maximumTile = sideSpans(patchSpans, "maximumHp", sideType)[1].tile
    for index = 0, 2 do
      local currentX, currentY = hudTileOrigin(anchor, objects, currentTile + index)
      local maximumX, maximumY = hudTileOrigin(anchor, objects, maximumTile + index)
      Paint.drawStripTile(
        graphics,
        art,
        stripWidth,
        stripHeight,
        compactTransform,
        Paint.printerTile(digitBase, current:sub(index + 1, index + 1)),
        currentX,
        currentY,
        flash
      )
      Paint.drawStripTile(
        graphics,
        art,
        stripWidth,
        stripHeight,
        compactTransform,
        Paint.printerTile(digitBase, maximum:sub(index + 1, index + 1)),
        maximumX,
        maximumY,
        flash
      )
    end
  end
end

-- OAM priority is back-to-front in a painter, with the source object index
-- retaining the native tie order. Copy the records so staged cell arrays stay immutable.
---@param objects table<integer, table<string, unknown>> source cell objects
---@return table<integer, table<string, unknown>> objects ordered back to front
local function objectsByPriority(objects)
  local ordered = {}
  for index, object in ipairs(objects) do
    ordered[#ordered + 1] = { index = index, object = object }
  end
  table.sort(ordered, function(left, right)
    local leftObject = left.object --[[@as table<string, unknown>]]
    local rightObject = right.object --[[@as table<string, unknown>]]
    local leftPriority = assert(leftObject.priority, "staged cell objects carry native priority") --[[@as integer]]
    local rightPriority = assert(rightObject.priority, "staged cell objects carry native priority") --[[@as integer]]
    if leftPriority ~= rightPriority then
      return leftPriority > rightPriority
    end
    local leftIndex = left.index --[[@as integer]]
    local rightIndex = right.index --[[@as integer]]
    return leftIndex < rightIndex
  end)
  local result = {}
  for _, entry in ipairs(ordered) do
    result[#result + 1] = entry.object --[[@as table<string, unknown>]]
  end
  return result
end

-- Draws the opening cell of a staged native doubles HUD at its template
-- anchor. The source compiler normalizes cell-bank tile bases into staged
-- strip indices while preserving the existing cell shape.
---@param graphics table<string, unknown> injected host graphics
---@param assets table<string, unknown> injected asset holder
---@param sections table<string, unknown> staged role sections
---@param artKey string semantic doubles HUD image key
---@param anchor table<string, number> native sprite template anchor
---@param flash integer? live full-bar flash coefficient, nil while the box rests
---@return table<string, unknown>? selected source cell, absent without its staged drawable
---@return table<string, unknown> source section owning the selected cell
local function drawDoublesHudCell(graphics, assets, sections, artKey, anchor, flash)
  local sectionKey = assert(DOUBLES_HUD_SECTIONS[artKey], "doubles HUD rows name a source section")
  local section = assert(sections[sectionKey], "the doubled battle manifest carries " .. sectionKey)
  local cell = openingHudCell(section)
  local art = assets:drawable(artKey)
  if art == nil then
    return nil, section
  end
  -- Headless descriptors and other pixel-less stand-ins carry no strip
  -- pixels: the HUD cell stays missing exactly like an unstaged strip
  -- while field bounds and wording still resolve.
  if stripWidthOf(art) == nil then
    return nil, section
  end
  for index, obj in ipairs(objectsByPriority(cell.objs)) do
    local context = sectionKey .. " source object " .. tostring(index)
    assert(not obj.affine, context .. " uses unsupported affine drawing")
    assert(not obj.flipH and not obj.flipV, context .. " uses unsupported object flipping")
    assert(obj.palette == 0, context .. " selects the staged role palette")
    assert(not obj.mosaic and obj.objMode == "normal", context .. " uses unsupported object display flags")
    assert(obj.colorMode == "16-color", context .. " uses unsupported color depth")
    if not obj.disabled then
      drawSpriteObject(
        graphics,
        art,
        assert(stripWidthOf(art), "doubled HUD strips carry their native width") --[[@as integer]],
        anchor.x,
        anchor.y,
        obj,
        flash
      )
    end
  end
  return cell, section
end

---@param graphics table<string, unknown> injected host graphics
---@param text table<string, unknown> borrowed text services
---@param assets table<string, unknown> injected asset holder
---@param sections table<string, unknown> staged role sections
---@param view table<string, unknown> internal semantic snapshot carrying claimed slots
---@param players table<integer, table<string, unknown>> live player-side battler facts in slot order
---@param enemies table<integer, table<string, unknown>> live enemy-side battler facts in slot order
local function drawDoublesDetail(graphics, text, assets, sections, view, players, enemies)
  -- Every live slot paints its HUD at its canonical sourced row; picture
  -- planes were already submitted by depth before this OBJ pass.
  checkDoublesSlots(players, enemies)
  -- Build one ordered native HUD pass. Its template draw priority is
  -- distinct from the battler's Pokepic depth and the BG priority.
  local hudRecords = {}
  for _, entry in ipairs(doublesRoles(view, players, enemies)) do
    hudRecords[#hudRecords + 1] = {
      battler = entry.battler,
      row = sourceSlotGeometry(view, entry.role.sideType),
      art = entry.role.art,
      insertion = #hudRecords + 1,
    }
  end
  table.sort(hudRecords, function(left, right)
    local leftRow = left.row --[[@as BattleRenderer.SlotGeometry]]
    local rightRow = right.row --[[@as BattleRenderer.SlotGeometry]]
    local leftPriority = assert(leftRow.hudPriority, "published slot geometry carries HUD OBJ priority") --[[@as integer]]
    local rightPriority = assert(rightRow.hudPriority, "published slot geometry carries HUD OBJ priority") --[[@as integer]]
    if leftPriority ~= rightPriority then
      return leftPriority > rightPriority
    end
    local leftInsertion = left.insertion --[[@as integer]]
    local rightInsertion = right.insertion --[[@as integer]]
    return leftInsertion < rightInsertion
  end)
  for _, record in ipairs(hudRecords) do
    local row = record.row --[[@as BattleRenderer.SlotGeometry]]
    local art = record.art --[[@as string]]
    local battler = record.battler --[[@as table<string, unknown>]]
    if battler.hudVisible ~= false then
      local anchor = {
        x = row.hudX + numberOr(battler.hudOffsetX, 0),
        y = row.hudY + numberOr(battler.hudOffsetY, 0),
      }
      local flash = battler.hudFlash --[[@as integer?]]
      local cell, section = drawDoublesHudCell(graphics, assets, sections, art, anchor, flash)
      local componentBase = assert(section.componentBase, "doubled HUD strips publish their native component tile base")
      if cell ~= nil then
        local patchSpans = assert(view.hudPatchSpans, "battle manifest carries source HUD patch spans")
        local playerMode = battler.side == 1 and (battler.healthBoxMode or "gauge") or nil
        if playerMode ~= nil then
          drawBarTiles(
            graphics,
            assets,
            art,
            anchor,
            cell.objs,
            componentBase,
            BattleScene.healthBoxModePatchTiles(patchSpans, row.sideType, playerMode),
            flash
          )
        end
        if playerMode ~= "numbers" then
          local patches = gaugeTaskTiles(view.gaugePatchTiles, row.sideType, "health")
            or BattleScene.hpPatchTiles(patchSpans, row.sideType, battler.hp, battler.maxHp)
          -- Bar patches name component-relative source tiles like the
          -- icons below, so they ride the same staged component base.
          drawBarTiles(graphics, assets, art, anchor, cell.objs, componentBase, patches, flash)
        end
        local caught = nil
        if (view.battleKind == "wild" or view.battleKind == "bug-contest") and battler.side == 2 then
          caught = battler.caught
        end
        local iconPatches =
          BattleScene.hudIconPatchTiles(patchSpans, row.sideType, battler.condition, battler.gender, caught)
        drawBarTiles(graphics, assets, art, anchor, cell.objs, componentBase, iconPatches, flash)
        drawHudPrinters(
          graphics,
          text,
          assets,
          view,
          art,
          section,
          anchor,
          cell.objs,
          battler,
          row.sideType,
          playerMode == "numbers"
        )
      end
    end
  end
end

-- Resolves the battlefield scene layer: the snapshot's raster background
-- when the asset holder renders one, else the selected scene image. A
-- reported background failure draws no substitute scene.
---@param resources table<string, unknown> borrowed application collaborators
---@param assets table<string, unknown> injected asset holder
---@param view table<string, unknown> internal semantic snapshot
---@return table<string, unknown>? scene drawable, nil while unavailable
local function sceneLayer(resources, assets, view)
  local scene = nil
  local backgroundFailure = nil
  -- The nickname specimen scene plays over the restored BG3: the staged
  -- background raster stays visible through the hold and restored fade
  -- (native ReinitMainBgLayers reloads the same battle background).
  if battlefieldSceneKind(view) == "intro" then
    scene = view.introScene --[[@as table<string, unknown>?]]
    assert(scene ~= nil, "visible terrain slides use the unbaked intro scene")
  elseif type(view.backgroundRaster) == "table" and type(assets.background) == "function" then
    scene, backgroundFailure = assets:background(view.backgroundRaster --[[@as table<string, unknown>]])
  end
  if scene == nil and backgroundFailure == nil then
    scene = assets:drawable(resources.sceneImageKey --[[@as string]])
  end
  return scene
end

---@param graphics table<string, unknown> host graphics
---@param view table<string, unknown> internal semantic snapshot
local function drawTerrainSlides(graphics, view)
  local opening = view.openingPresentation --[[@as table<string, unknown>?]]
  local slides = type(opening) == "table" and opening.terrainSlides or nil
  if type(slides) ~= "table" then
    return
  end
  local sprites = view.terrainSprites --[[@as table<string, table<string, unknown>>?]]
  for _, slide in ipairs(slides) do
    if type(slide) == "table" and slide.visible == true then
      local role = assert(slide.role, "terrain slides name their side") --[[@as string]]
      local sprite = assert(sprites and sprites[role], "visible terrain slides resolve staged sprite art")
      local drawable = assert(sprite.drawable, "terrain sprite art is acquired before rendering")
      local origin = assert(sprite.origin, "terrain sprite records carry their cell origin")
      drawArtwork(
        graphics,
        drawable,
        nil,
        assert(type(slide.x) == "number" and slide.x) + origin.x,
        assert(type(slide.y) == "number" and slide.y) + origin.y
      )
    end
  end
end

-- Draws one single-battle health box: the staged cell composite, the
-- native bar tile rows and icons, and the printed name, level, and HP
-- character writes. The foe box hides its private health facts and
-- carries no experience row; the player box prints its HP digits and
-- draws its experience tile row.
---@param graphics table<string, unknown> injected host graphics
---@param text table<string, unknown> borrowed text services
---@param assets table<string, unknown> injected asset holder
---@param view table<string, unknown> internal semantic snapshot
---@param battler table<string, unknown> displayed battler facts under drawing
---@param artKey string staged strip identity under drawing
---@param anchor table<string, number> composite anchor under drawing
---@param section table<string, unknown> staged source HUD section under drawing
---@param playerBox boolean true for the player box with numerals and experience
---@param sideType integer source HUD side type
local function drawSingleHud(graphics, text, assets, view, battler, artKey, anchor, section, playerBox, sideType)
  local patchSpans = assert(view.hudPatchSpans, "battle manifest carries source HUD patch spans")
  local gaugePatchTiles = view.gaugePatchTiles --[[@as table<string, unknown>?]]
  local cell = openingHudCell(section)
  local objects = cell.objs --[[@as table<integer, table<string, unknown>>]]
  local flash = battler.hudFlash --[[@as integer?]]
  drawHudComposite(graphics, assets, artKey, anchor, objects, flash)
  -- The safari player cell is the ball-counter bar alone: no gauge,
  -- icons, experience row, or name and HP printers ever overlay it.
  if playerBox and view.battleKind == "safari" then
    drawHudPrinters(graphics, text, assets, view, artKey, section, anchor, objects, battler, sideType, playerBox)
    return
  end
  local componentBase = assert(section.componentBase, "single HUD strips publish their native component tile base")
  local healthPatches = gaugeTaskTiles(gaugePatchTiles, sideType, "health")
    or BattleScene.hpPatchTiles(patchSpans, sideType, battler.hp, battler.maxHp)
  -- Bar patches name component-relative source tiles like the icon
  -- patches below, so they ride the same staged component base.
  drawBarTiles(graphics, assets, artKey, anchor, objects, componentBase, healthPatches, flash)
  local caught = nil
  if not playerBox and (view.battleKind == "wild" or view.battleKind == "bug-contest") then
    caught = battler.caught
  end
  drawBarTiles(
    graphics,
    assets,
    artKey,
    anchor,
    objects,
    componentBase,
    BattleScene.hudIconPatchTiles(patchSpans, sideType, battler.condition, battler.gender, caught),
    flash
  )
  if playerBox then
    local into = battler.expInto
    local span = battler.expSpan
    if type(battler.level) == "number" and battler.level >= 100 then
      into, span = 0, 0
    end
    drawBarTiles(
      graphics,
      assets,
      artKey,
      anchor,
      objects,
      componentBase,
      gaugeTaskTiles(gaugePatchTiles, sideType, "experience")
        or BattleScene.expPatchTiles(patchSpans, BattleScene.expTileFills(into, span)),
      flash
    )
  end
  drawHudPrinters(graphics, text, assets, view, artKey, section, anchor, objects, battler, sideType, playerBox)
end

-- Single-battle health boxes in draw order: the foe box first, then the
-- player box with its numerals and experience row.
-- Dynamic HUD/menu/overlay content stays volatile by project scope decision:
-- the interaction overlay consumes live icon frames, PP/maxPP, target
-- candidates/groups, two-option wording, control art, palettes and feedback
-- offsets that a parallel key cannot prove equal. The battlefield, window,
-- gauge, stripe and silhouette planes keep their narrow proven keys; the
-- HUD boxes, menu planes and interaction overlay repaint every frame
-- instead of risking stale pixels. See F01/F03.

-- Names the narration/level-up window plane: message text, scroll, frame
-- selection and palette plus level-up rows. Uses the same palette
-- resolution as the painter so replacement invalidates with the pixels.
-- Message and row text ride length-prefixed (not delimiter-joined) so a
-- message containing the key separator can never collide with another key.
---@param resources table<string, unknown> borrowed collaborators
---@param view table<string, unknown> internal semantic snapshot
---@return string opaque window content key
local function detailWindowContentKey(resources, view)
  local message = view.message --[[@as string?]]
  if type(message) ~= "string" then
    message = ""
  end
  local scrollY = numberOr(view.messageScrollY, 0)
  local textScrollY = numberOr(view.messageTextScrollY, 0)
  local frameKey = resources.frameKey
  local palette = sourcePalette(view, "narration", 0, 1, 2, 15)
  local foreground = palette.foreground --[[@as table<string, number>]]
  local shadow = palette.shadow --[[@as table<string, number>]]
  local background = palette.background --[[@as table<string, number>]]
  local statsParts = { "no-stats" }
  local stats = view.levelUpStats --[[@as table<string, unknown>?]]
  if type(stats) == "table" and type(stats.rows) == "table" then
    statsParts = {}
    for _, row in
      ipairs(stats.rows --[[@as table[] ]])
    do
      if type(row) == "table" then
        local labelText = type(row.label) == "string" and row.label or keyScalar(row.label)
        local valueText = type(row.value) == "string" and row.value or keyScalar(row.value)
        statsParts[#statsParts + 1] = #labelText .. ":" .. labelText .. "=" .. #valueText .. ":" .. valueText .. ";"
      end
    end
  end
  return paintKey({
    "window",
    #message .. ":" .. message,
    keyScalar(scrollY),
    keyScalar(textScrollY),
    tostring(frameKey),
    keyScalar(foreground.r) .. "," .. keyScalar(foreground.g) .. "," .. keyScalar(foreground.b),
    keyScalar(shadow.r) .. "," .. keyScalar(shadow.g) .. "," .. keyScalar(shadow.b),
    keyScalar(background.r) .. "," .. keyScalar(background.g) .. "," .. keyScalar(background.b),
    table.concat(statsParts),
  })
end

-- (HUD/menu/overlay serializers removed: see the scope note above. The
-- previous hudBoxSignature/detailHudContentKey/menuPlaneContentKey and
-- interactionOverlayContentKey duplicated painter dependencies, re-resolved
-- assets per frame, and still omitted live icon/PP/target/palette inputs.)

-- Singles HUD roster: foe then player. The painter owns the order; the
-- volatile HUD fragment repaints it every frame without a parallel key.
local SINGLE_HUDS = {
  { sideType = 1, art = "hud:enemy", section = "enemy", playerBox = false },
  { sideType = 0, art = "hud:player", section = "player", playerBox = true },
}

local function drawSinglesDetail(graphics, text, assets, view, players, enemies)
  local sections = view.hudSections --[[@as table<string, table<string, unknown>>]]
  local battlers = { [0] = players[1], [1] = enemies[1] }
  for _, hud in ipairs(SINGLE_HUDS) do
    local battler = battlers[hud.sideType]
    if battler ~= nil then
      assert(sections ~= nil, "the battle view carries staged single HUD cells")
      local row = sourceSlotGeometry(view, hud.sideType)
      local anchor = {
        x = row.hudX + numberOr(battler.hudOffsetX, 0),
        y = row.hudY + numberOr(battler.hudOffsetY, 0),
      }
      if battler.hudVisible ~= false then
        local art = hud.art
        if hud.playerBox and view.battleKind == "safari" then
          art = "hud:safari"
        end
        drawSingleHud(
          graphics,
          text,
          assets,
          view,
          battler,
          art,
          anchor,
          sections[hud.section],
          hud.playerBox,
          row.sideType
        )
      end
    end
  end
end

-- Battle_BattleInit fills the message window with color 15 and prints
-- with the font's default slots: foreground 1, shadow 2, background 15.
---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot
local function drawNarration(resources, view)
  if type(view.message) ~= "string" or view.message == "" then
    return
  end
  local graphics = resources.graphics --[[@as table<string, unknown>]]
  local text = resources.text --[[@as table<string, unknown>]]
  local windows = resources.windows --[[@as table<string, unknown>]]
  local palette = sourcePalette(view, "narration", 0, 1, 2, 15)
  local fill = palette.background
  local messageBox = {
    x = NARRATION_BOX.x,
    y = NARRATION_BOX.y + numberOr(view.messageScrollY, 0),
    width = NARRATION_BOX.width,
    height = NARRATION_BOX.height,
  }
  windows.drawWindow(messageBox, resources.frameKey, { fill.r / 255, fill.g / 255, fill.b / 255, 1 })
  -- A \f scroll (render_text.c ScrollWindow) raises the printed lines
  -- inside the fixed window.
  local textY = messageBox.y - numberOr(view.messageTextScrollY, 0)
  LogicalSurface.clip(graphics, messageBox, function()
    local row = 0
    for line in
      (view.message --[[@as string]]):gmatch("[^\n]+")
    do
      drawRoleText(text, "narration", line, messageBox.x, textY + row * 16, palette)
      row = row + 1
    end
  end)
end

---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot
local function drawLevelUpStats(resources, view)
  local stats = view.levelUpStats --[[@as table<string, unknown>?]]
  if stats == nil then
    return
  end
  local graphics = resources.graphics --[[@as table<string, unknown>]]
  local text = resources.text --[[@as table<string, unknown>]]
  local windows = resources.windows --[[@as table<string, unknown>]]
  local box = { x = 136, y = 56, width = 112, height = 96 }
  local palette = sourcePalette(view, "narration", 0, 1, 2, 15)
  windows.drawWindow(box, resources.frameKey, { 1, 1, 1, 1 })
  LogicalSurface.clip(graphics, box, function()
    local rows = stats.rows --[[@as table[] ]]
    for index, row in ipairs(rows) do
      local y = box.y + (index - 1) * 16
      drawRoleText(text, "narration", row.label --[[@as string]], box.x, y, palette)
      local value = row.value --[[@as string]]
      drawRoleText(text, "narration", value, box.x + 80, y, palette)
    end
  end)
end

-- Opening trainer portraits are separate source assets from the player
-- and foe Pokepics. Their side-specific cue gates also keep the player
-- backpic available for wild encounter intros.
---@param graphics table<string, unknown> borrowed host graphics
---@param assets table<string, unknown> borrowed battle asset holder
---@param view table<string, unknown> internal semantic snapshot
local function drawTrainerPictures(graphics, assets, view)
  local opening = view.openingPresentation --[[@as table<string, unknown>?]]
  if opening == nil then
    return
  end
  assert(type(opening) == "table", "opening visibility arrives as a record")
  assert(type(opening.playerTrainerVisible) == "boolean", "opening visibility names the player trainer backpic")
  assert(type(opening.foeTrainerVisible) == "boolean", "opening visibility names the foe trainer front pic")
  local slides = opening.trainerSlides
  if slides ~= nil then
    assert(type(slides) == "table", "trainer slide cues arrive as an array")
    for _, slide in ipairs(slides) do
      assert(type(slide) == "table", "trainer slide cues arrive as records")
      assert(slide.role == "player" or slide.role == "foe", "trainer slide cues name their side")
      local selector = assert(slide.selector, "trainer slide cues name their semantic picture") --[[@as string]]
      local x = assert(slide.x, "trainer slide cues carry their source-pixel x") --[[@as number]]
      local y = assert(slide.y, "trainer slide cues carry their source-pixel y") --[[@as number]]
      local frame = assert(slide.frame, "trainer slide cues carry their animation frame") --[[@as integer]]
      assert(type(frame) == "number" and frame % 1 == 0 and frame >= 0, "trainer frames are zero-based integers")
      assert(
        slide.phase == "intro-delay"
          or slide.phase == "intro-slide"
          or slide.phase == "intro-settle"
          or slide.phase == "exit-slide"
          or slide.phase == "interject-slide",
        "trainer slide cues name their source phase"
      )
      assert(type(slide.visible) == "boolean", "trainer slide cues state their visibility")
      assert(
        selector:match("^front:[%w_]+$") ~= nil or selector:match("^back:[%w_]+$") ~= nil,
        "trainer slide selectors name a semantic front/back picture"
      )
      if slide.visible then
        local key = assert(
          (type(slide.paletteDrawableKey) == "string" and slide.paletteDrawableKey)
            or (type(slide.drawableKey) == "string" and slide.drawableKey),
          "trainer slides resolve their selected source frame"
        )
        local image, failure = assets:drawable(key)
        -- A recreated mid-battle trainer sprite only moves once its frames
        -- resolved, so a missing frame there is a broken contract.
        assert(
          image ~= nil or slide.drawRequired ~= true,
          "slid trainer frame " .. key .. " is drawable: " .. tostring(failure)
        )
        if image ~= nil then
          drawArtwork(graphics, image, nil, x, y)
        end
      end
    end
  else
    if opening.playerTrainerVisible == true then
      local player = view.playerTrainer --[[@as table<string, unknown>?]]
      local classKey = type(player) == "table" and player.classKey or nil
      if type(classKey) == "string" and classKey ~= "" then
        local image = assets:drawable("trainer:back:" .. classKey)
        if image ~= nil then
          drawArtwork(graphics, image, nil, 8, 56)
        end
      end
    end
    if opening.foeTrainerVisible == true then
      local trainers = view.foeTrainers --[[@as table<integer, table<string, unknown>>?]]
      if type(trainers) == "table" then
        local count = #trainers
        for index, trainer in ipairs(trainers) do
          local classKey = trainer.classKey
          if type(classKey) == "string" and classKey ~= "" then
            local image = assets:drawable("trainer:front:" .. classKey)
            if image ~= nil then
              drawArtwork(graphics, image, nil, 168 - (count - index) * 40, 8)
            end
          end
        end
      end
    end
  end
end

-- The pixel extent of one staged image handle: uploaded palette rasters
-- and test doubles expose it through different accessors.
---@param image table<string, unknown>|userdata staged image handle under drawing
---@return number width, number height
local function imageCellExtent(image)
  local source = image --[[@as table<string, unknown>]]
  local dimensions = source.getDimensions --[[@as (fun(self: table<string, unknown>): number, number)?]]
  if type(dimensions) == "function" then
    return dimensions(source)
  end
  local getWidth = source.getWidth --[[@as (fun(self: table<string, unknown>): number)?]]
  local getHeight = source.getHeight --[[@as (fun(self: table<string, unknown>): number)?]]
  if type(getWidth) == "function" and type(getHeight) == "function" then
    return getWidth(source), getHeight(source)
  end
  local width = source.width
  local height = source.height
  assert(type(width) == "number" and type(height) == "number", "a drawn ball cell exposes its pixel extent")
  return width, height
end

-- Draws the ball cell through the source send-out flash when the cue
-- carries one: BallThrow_RunThrowArc's palette blend toward white on the
-- ball's MAIN_OBJ palette. Pool leases draw their staged pixels (indexed
-- cells through their exact palette) under the shared OBJ palette blend;
-- plain uploaded images draw directly.
---@param graphics table<string, unknown> injected host graphics
---@param image table<string, unknown>|userdata staged ball drawable
---@param flash integer|nil source blend coefficient 0..16
---@param flashColor number[]|nil source RGB blend target as a normalized array, default white
---@param ... unknown placement arguments forwarded to the draw call
local function drawBallCell(graphics, image, flash, flashColor, ...)
  if flash == nil or flash == 0 then
    drawArtwork(graphics, image, nil, ...)
    return
  end
  assert(
    type(flash) == "number" and flash % 1 == 0 and flash >= 0 and flash <= 16,
    "ball flash is a source blend 0..16"
  )
  local target = { 1, 1, 1 }
  if type(flashColor) == "table" then
    assert(
      type(flashColor[1]) == "number" and type(flashColor[2]) == "number" and type(flashColor[3]) == "number",
      "ball flash colors carry RGB array"
    )
    target = { flashColor[1], flashColor[2], flashColor[3] }
  end
  Paint.drawFaded(graphics, image, target, flash, ...)
end

-- Draws the thrown Poke Ball sprite over the battlefield. Ball cells are
-- 16x16 with their origin at the center, so the staged frame draws
-- centered on the sprite position and spins about it; the opening
-- animation's burst cell is 32x32 and centers on its own extent. A cue
-- carrying the source palette flash draws through the shared blend.
---@param graphics table<string, unknown> borrowed host graphics
---@param assets table<string, unknown> borrowed battle asset holder
---@param ball table<string, unknown> one ball actor record under drawing
local function drawOneBall(graphics, assets, ball)
  assert(type(ball) == "table", "ball throw cues arrive as records")
  local selector = assert(ball.selector, "ball throw cues name their semantic ball") --[[@as string]]
  local ballKey = selector:match("^ball:([%w_]+)$")
  local projectileKey = ballKey == nil and selector:match("^safari%-projectile:(%a+)$") or nil
  assert(
    ballKey ~= nil or projectileKey == "bait" or projectileKey == "mud",
    "ball throw selectors name a semantic ball key"
  )
  local x = assert(ball.x, "ball throw cues carry their source-pixel x") --[[@as number]]
  local y = assert(ball.y, "ball throw cues carry their source-pixel y") --[[@as number]]
  local drawableKey = assert(ball.drawableKey, "ball throw cues select their staged source cell") --[[@as string]]
  local rotation = assert(ball.rotation, "ball throw cues carry their 16-bit rotation") --[[@as integer]]
  assert(type(rotation) == "number" and rotation >= 0 and rotation < 0x10000, "ball rotation is a 16-bit angle")
  assert(type(ball.visible) == "boolean", "ball throw cues state their visibility")
  if ball.visible then
    local key = type(ball.paletteDrawableKey) == "string" and ball.paletteDrawableKey or drawableKey
    local image = assets:drawable(key)
    if image ~= nil then
      -- Ball cells anchor at their own center: the throw cells are 16x16
      -- and the opening animation's burst cell is 32x32. The
      -- successful-catch fade keeps opaque texels and lets the shared
      -- compositor blend the translucent OBJ with the published EVA/EVB
      -- pair; no host alpha approximation runs here.
      local width, height = imageCellExtent(image)
      local fadeAlpha = ball.fadeAlpha --[[@as integer?]]
      if type(fadeAlpha) == "number" then
        assert(fadeAlpha % 1 == 0 and fadeAlpha >= 0 and fadeAlpha <= 16, "ball fade carries native 16..0")
      end
      drawBallCell(
        graphics,
        image,
        ball.paletteFlash --[[@as integer?]],
        ball.paletteFlashColor, --[[@as table<string, number>?]]
        x,
        y,
        rotation / 0x10000 * 2 * math.pi,
        1,
        1,
        math.floor(width / 2),
        math.floor(height / 2)
      )
    end
  end
end

---@param graphics table<string, unknown> borrowed host graphics
---@param assets table<string, unknown> borrowed battle asset holder
---@param view table<string, unknown> internal semantic snapshot
local function drawThrownBall(graphics, assets, view)
  local opening = view.openingPresentation --[[@as table<string, unknown>?]]
  if opening == nil then
    return
  end
  -- The breakout overlap runs two independent ball actors for two
  -- frames: the resting cleanup and the fresh send-out. Both ride the
  -- same OBJ pass in submission order; invisible actors submit nothing.
  local oldBall = opening.ballThrowOld
  if type(oldBall) == "table" then
    drawOneBall(graphics, assets, oldBall)
  end
  local ball = opening.ballThrow
  if type(ball) == "table" then
    drawOneBall(graphics, assets, ball)
  end
  -- Concurrent mode-5 recalls each open their own ball actor, submitted
  -- in battler order.
  local recallBalls = opening.recallBalls --[[@as table<integer, table<string, unknown>>?]]
  if recallBalls ~= nil then
    local recalled = {} ---@type integer[]
    for combatant in pairs(recallBalls) do
      recalled[#recalled + 1] = combatant
    end
    table.sort(recalled)
    for _, combatant in ipairs(recalled) do
      drawOneBall(graphics, assets, recallBalls[combatant])
    end
  end
end

-- Draws one panel stripe layer on the transition plane with wrapping:
-- the scrolled tilemap tiles across the pane so the object window can
-- reveal it through the silhouette while the battlefield stays put.
---@param graphics table<string, unknown> injected host graphics
---@param assets table<string, unknown> injected asset holder
---@param stripe { raster: table<string, unknown>, scrollX: number?, scrollY: number? } stripe snapshot under drawing
local function drawStripes(graphics, assets, stripe)
  if type(assets.stripeBackground) ~= "function" then
    return
  end
  local image = assets:stripeBackground(stripe.raster)
  if image == nil then
    return
  end
  local periodX, periodY = 256, 256
  if type(stripe.raster) == "table" then
    if type(stripe.raster.width) == "number" and stripe.raster.width > 0 then
      periodX = stripe.raster.width
    end
    if type(stripe.raster.height) == "number" and stripe.raster.height > 0 then
      periodY = stripe.raster.height
    end
  end
  local scrollX = numberOr(stripe.scrollX, 0)
  local scrollY = numberOr(stripe.scrollY, 0)
  local baseX = -(scrollX % periodX)
  local baseY = -(scrollY % periodY)
  local function paint(x, y)
    if type(image.drawQuad) == "function" then
      local width = image.width or periodX
      local height = image.height or periodY
      local quad = graphics.newQuad(0, 0, width, height, width, height)
      image:drawQuad(graphics, quad, x, y)
    else
      graphics.draw(image, x, y)
    end
  end
  for _, dx in ipairs({ 0, periodX }) do
    for _, dy in ipairs({ 0, periodY }) do
      paint(baseX + dx, baseY + dy)
    end
  end
end

-- Shared battlefield selection: the scene branch already proves terrain
-- visibility (kind == "intro"), so callers never maintain a parallel
-- terrain predicate. Returns kind, resolved scene, effective scroll and
-- retention key sharing the painter's inputs.
---@param resources table<string, unknown> borrowed application collaborators
---@param assets table<string, unknown> borrowed asset holder
---@param view table<string, unknown> internal semantic snapshot
---@return string kind
---@return table<string, unknown>|nil scene
---@return number scrollX
---@return number scrollY
---@return string? contentKey
local function preparedBattlefield(resources, assets, view)
  local kind = battlefieldSceneKind(view)
  local scene = sceneLayer(resources, assets, view)
  local scrollX, scrollY = 0, 0
  if scene ~= view.introScene then
    scrollX, scrollY = bgScrollOf(view)
  end
  return kind, scene, scrollX, scrollY, battlefieldContentKey(view, kind, scene, scrollX, scrollY)
end

local function drawDetail(resources, view)
  local graphics = assert(resources.graphics, "the battle render borrows its host graphics")
  local text = assert(resources.text, "the battle render borrows its text services")
  assert(resources.windows, "the battle render borrows its window services")
  local assets = assert(resources.assets, "the battle render borrows its asset holder")
  local doublesHud = resources.doublesHud --[[@as table<string, unknown>?]]
  -- The battlefield draws under the neutral image tint however hostile
  -- the incoming graphics state is; the borrowed color returns on every
  -- path below.
  local r, g, b, a = saveColor(graphics)
  graphics.setColor(1, 1, 1, 1)
  -- Detail composes one main-engine typed frame: the scene plane,
  -- thrown ball and HUD/narration enter their semantic roles while
  -- pictures and particles ride the shared 3D target once. The
  -- stationary battlefield resolves its admitted background art and
  -- effective scroll once, sharing that same resolved input between
  -- the painter and the retention key so pending-to-ready art and
  -- palette replacement invalidate together with the pixels. Trainer
  -- and terrain slides stay volatile. Genuinely absent ball and window
  -- content omits its fragment/plane instead of submitting an
  -- always-running empty closure, so retained stages are not forced
  -- volatile by empty painters.
  local players, enemies = BattleViewRoster.liveSides(view)
  local singles = not doublesFormat(view, players, enemies)
  local _, battlefieldScene, battlefieldScrollX, battlefieldScrollY, battlefieldKey =
    preparedBattlefield(resources, assets, view)
  local function drawDetailBattlefield()
    if battlefieldScene ~= nil then
      drawSceneLayer(graphics, battlefieldScene, battlefieldScrollX, battlefieldScrollY)
    end
    drawTerrainSlides(graphics, view)
    drawTrainerPictures(graphics, assets, view)
  end
  local function drawDetailWindow()
    drawNarration(resources, view)
    drawLevelUpStats(resources, view)
  end
  local planes = {}
  if battlefieldKey ~= nil then
    planes.battlefield = {
      draw = drawDetailBattlefield,
      contentKey = battlefieldKey,
    }
  else
    planes.battlefield = {
      draw = drawDetailBattlefield,
    }
  end
  if detailWindowPresent(view) then
    planes.window = {
      draw = drawDetailWindow,
      contentKey = detailWindowContentKey(resources, view),
    }
  end
  local stripe = view.sceneAnimation ~= nil and view.sceneAnimation.stripe or nil
  if type(stripe) == "table" and stripe.raster ~= nil then
    local stripeSnapshot = stripe
    local function drawStripeTransition()
      drawStripes(graphics, assets, stripeSnapshot)
    end
    local stripeKey = stripeContentKey(stripeSnapshot)
    if stripeKey ~= nil then
      planes.transition = { draw = drawStripeTransition, contentKey = stripeKey }
    else
      planes.transition = { draw = drawStripeTransition }
    end
  end
  local function drawDetailBall()
    drawThrownBall(graphics, assets, view)
  end
  local function drawDetailObjects()
    if singles then
      drawSinglesDetail(graphics, text, assets, view, players, enemies)
    else
      drawDoublesDetail(
        graphics,
        text,
        assets,
        assert(doublesHud, "the doubled battle render borrows its verified HUD sections"),
        view,
        players,
        enemies
      )
    end
  end
  -- The thrown ball rides its own OBJ fragment so the capture fade can
  -- run it as translucent with the published EVA/EVB pair while HUD
  -- fragments stay normal. An absent ball omits its fragment entirely
  -- instead of holding the whole OBJ stage volatile with empty pixels.
  local ballThrow = type(view.openingPresentation) == "table" and view.openingPresentation.ballThrow or nil
  local ballMode = type(ballThrow) == "table" and type(ballThrow.oamMode) == "string" and ballThrow.oamMode or "normal"
  if ballMode ~= "normal" and ballMode ~= "translucent" and ballMode ~= "semitransparent" then
    ballMode = "normal"
  end
  -- While the level-up stat window is open, the source drops every HP
  -- box to OAM priority 1 so the window plane covers them.
  local objects = {}
  if detailBallPresent(view) then
    objects[#objects + 1] = {
      objPriority = 0,
      submissionOrder = 1,
      oamMode = ballMode,
      draw = drawDetailBall,
    }
  end
  -- The detail HUD stays volatile: its painter consumes live HP/EXP/mode
  -- patches, text spans, palettes, strip art and doubles ordering that a
  -- parallel key cannot prove equal. The battlefield, window and gauge
  -- fragments keep their narrow proven keys.
  objects[#objects + 1] = {
    objPriority = view.levelUpStats ~= nil and 1 or 0,
    submissionOrder = 2,
    oamMode = "normal",
    draw = drawDetailObjects,
  }
  restoreColor(graphics, r, g, b, a)
  presentMainFrame(resources, view, NATIVE_LAYOUT, planes, objects)
end

---@param view table<string, unknown> internal semantic snapshot under drawing
---@param id string target control identity under drawing
---@return table<string, unknown>? visible target candidate
local function targetCandidate(view, id)
  local candidates = view.targetCandidates --[[@as table<integer, table<string, unknown>>?]]
  if type(candidates) == "table" then
    for _, candidate in ipairs(candidates) do
      if
        type(candidate) == "table"
        and candidate.id == id
        and candidate.visible == true
        and candidate.exists == true
      then
        return candidate
      end
    end
  end
  return nil
end

---@param text table<string, unknown> borrowed text services
---@param content string label wording under truncation
---@param maxWidth number region width under truncation
---@param role string? source text role under truncation
---@return string label fitting its region
local function fitLabel(text, content, maxWidth, role)
  local label = tostring(content)
  if (type(text.measureForRole) == "function" or type(text.measure) == "function") and maxWidth > 0 then
    while #label > 1 and measureRoleText(text, role or "menu", label) > maxWidth do
      label = label:sub(1, #label - 1)
    end
  end
  return label
end

---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot
---@param layout string active menu layout under drawing
---@param regions table<string, unknown>[] hit regions under drawing
local function drawControls(resources, view, layout, regions)
  local graphics = assert(resources.graphics, "the battle render borrows its host graphics")
  local text = assert(resources.text, "the battle render borrows its text services")
  local assets = assert(resources.assets, "the battle render borrows its asset holder")
  local r, g, b, a = saveColor(graphics)
  local armed = view.armed --[[@as table<string, unknown>?]]
  local feedback = view.buttonFeedback --[[@as table<string, unknown>?]]
  local movesBySlot = {}
  if type(view.moves) == "table" then
    for _, move in ipairs(view.moves) do
      if type(move) == "table" and type(move.slot) == "number" then
        movesBySlot[
          move.slot --[[@as integer]]
        ] = move
      end
    end
  end
  -- Surface facts follow native slot order even when their identities
  -- replace the ordinary command in that slot.
  local commandsBySlot = {}
  if type(view.commands) == "table" then
    for index, command in ipairs(view.commands) do
      if type(command) == "table" and type(command.id) == "string" then
        commandsBySlot[index] = command
      end
    end
  end
  local menuText = assert(view.menuText, "the battle view carries its staged source menu labels") --[[@as { pp: string, cancel: string, targetCancel: string?, targetGender: table<string, { text: string, color: integer }>? }]]
  -- BattleInput_CreateTextObject centers each label on its anchor when
  -- asked and lifts the 16-pixel text object eight pixels above it; a
  -- pressed button raises its label two more pixels.
  local function label(role, content, anchor, centered, offsetY, palette)
    local x = anchor.x
    if centered then
      x = x - math.floor(measureRoleText(text, role, content) / 2)
    end
    drawRoleText(text, role, content, x, anchor.y - 8 + offsetY, palette)
  end
  -- A grouped target press lowers every button of its group together.
  local function touches(press, controlId)
    if press == nil or press.scope ~= layout then
      return false
    end
    local group = press.group --[[@as string[]?]]
    if group == nil then
      return press.id == controlId
    end
    for _, member in ipairs(group) do
      if member == controlId then
        return true
      end
    end
    return false
  end
  local drawRegions = layout == "target" and BattleMenuRegions.forLayout("target") or regions
  for index, region in ipairs(drawRegions) do
    local box = region --[[@as table<string, unknown>]]
    local id = box.id --[[@as string]]
    local command = commandsBySlot[index]
    local controlId = layout == "command" and command ~= nil and command.id or id
    local offsetY = touches(armed, controlId) and -2 or 0
    if touches(feedback, controlId) then
      offsetY = (feedback --[[@as table<string, unknown>]]).offsetY --[[@as number]]
    end
    local art = assets:drawable("menu:" .. layout .. ":" .. id)
    local slot = id:match("^move:(%d+)$")
    if (layout == "command" and command == nil) or (slot ~= nil and movesBySlot[tonumber(slot)] == nil) then
      -- Missing command and move slots stay visibly empty: no art, no label.
    else
      if art ~= nil then
        drawArtwork(graphics, art, nil, box.x --[[@as number]], box.y --[[@as number]])
      end
      if layout == "command" and COMMAND_ANCHORS[id] ~= nil then
        local entry = assert(command, "offered command controls carry their source facts")
        local slots = COMMAND_SLOTS[id]
        if id == "fight" and type(view.commandIcon) == "table" then
          local iconFacts = view.commandIcon --[[@as table<string, unknown>]]
          local icon = assets:drawable(
            "battle:icon:" .. tostring(iconFacts.key) .. ":frame:" .. tostring(iconFacts.frameIndex or 1)
          )
          if icon ~= nil then
            local labelWidth =
              measureRoleText(text, "menu", assert(entry.label, "command controls carry their source label"))
            local labelLeft = COMMAND_ANCHORS.fight.x - math.floor(labelWidth / 2)
            local dimensions = icon.getDimensions --[[@as fun(self: table<string, unknown>): number, number]]
            local width, height = dimensions(icon)
            -- BattleInput centers the 32-pixel sprite on the fight text
            -- origin: the label's left edge minus sixteen pixels horizontally,
            -- and the text-object Y minus the subscreen offset, which is
            -- eight pixels above the anchor. The top-left is sixteen pixels
            -- above and beside that center, so twenty-four below the anchor.
            local iconX = iconFacts.rightOfLabel == true and labelLeft + labelWidth or labelLeft - 32
            drawArtwork(graphics, icon, nil, iconX, COMMAND_ANCHORS.fight.y - 24 + offsetY)
            assert(width == 32 and height == 32, "battle command icons use the native 32-pixel extent")
          end
        end
        label(
          "menu",
          assert(entry.label, "command controls carry their source label") --[[@as string]],
          COMMAND_ANCHORS[id],
          true,
          offsetY,
          sourcePalette(view, "menu", 2, slots[1], slots[2], slots[3])
        )
      elseif slot ~= nil then
        local slotIndex = tonumber(slot) --[[@as integer]]
        local move = movesBySlot[slotIndex]
        local typeAnchor = TYPE_ANCHORS[slotIndex + 1]
        if move ~= nil and move.name ~= nil then
          label(
            "menu",
            move.name --[[@as string]],
            MOVE_ANCHORS[slotIndex + 1],
            true,
            offsetY,
            sourcePalette(view, "menu", 3, 7, 8, 9)
          )
          local foreground, shadow = ppSlots(move.pp --[[@as integer]], move.maxPp --[[@as integer]])
          local ppPalette = sourcePalette(view, "menu", 4, foreground, shadow, 0)
          label("hud", menuText.pp, PP_CURRENT_ANCHORS[slotIndex + 1], false, offsetY, ppPalette)
          label(
            "hud",
            string.format("%2d/%2d", move.pp, move.maxPp),
            PP_MAX_ANCHORS[slotIndex + 1],
            false,
            offsetY,
            ppPalette
          )
          if type(move.moveType) == "string" and typeAnchor ~= nil then
            local icon = assets:drawable("battle:move-type-icon:" .. move.moveType:lower())
            if icon ~= nil then
              -- The staged offset is the source cell object's position
              -- relative to the sprite origin, which is the anchor.
              local offset = icon.offset --[[@as table<string, number>?]]
              drawArtwork(
                graphics,
                icon,
                nil,
                typeAnchor.x + (offset and offset.x or 0),
                typeAnchor.y + (offset and offset.y or 0) + offsetY
              )
            end
          end
        end
      elseif id == "cancel" then
        -- The fight menu prints msg 929 and the target menu msg 930.
        local cancel = menuText.cancel
        if layout == "target" then
          cancel = assert(menuText.targetCancel, "the target menu stages its own cancel label")
        end
        label("menu", cancel, CANCEL_ANCHOR, true, offsetY, sourcePalette(view, "menu", 2, 10, 11, 12))
      elseif
        layout == "two-option"
        and (view.mode == "shift" or view.mode == "use-next" or view.mode == "confirm" or (view.mode == "outcome" and view.completionQuestion == true))
        and (id == "confirm" or id == "back")
        and type(view.twoOption) == "table"
      then
        -- The held Shift and use-next offers and the learn asking
        -- questions name their Yes/No answers through the source
        -- two-option planes: confirm takes Yes, back takes No.
        local options = view.twoOption --[[@as table<string, unknown>]]
        local content = id == "confirm" and options.top or options.bottom
        if type(content) == "string" then
          local palette = id == "confirm" and sourcePalette(view, "menu", 2, 1, 2, 3)
            or sourcePalette(view, "menu", 2, 10, 11, 12)
          label(
            "menu",
            content,
            { x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2) + 3 },
            true,
            offsetY,
            palette
          )
        end
      elseif id:match("^target:") ~= nil then
        local targetIndex = tonumber(id:match("^target:(%d+)$")) --[[@as integer]]
        local candidate = targetCandidate(view, id)
        if candidate ~= nil then
          local opponent = candidate.side == 2
          local name = candidate.name
          assert(type(name) == "string", "visible targets carry their public nickname")
          local background = opponent and 3 or 6
          local namePalette = sourcePalette(view, "menu", 6, opponent and 1 or 4, opponent and 2 or 5, background)
          -- msg 962/963 print the marker straight after the nickname in
          -- its own {COLOR n} slots (fg 2n+1, shadow 2n+2), one centered
          -- text object.
          local markers = menuText.targetGender
          local marker = markers ~= nil and markers[
            candidate.gender --[[@as string]]
          ] or nil
          local anchor = TARGET_ANCHORS[targetIndex + 1]
          if marker == nil then
            label("menu", name, anchor, true, offsetY, namePalette)
          else
            local nameWidth = measureRoleText(text, "menu", name)
            local left = anchor.x - math.floor((nameWidth + measureRoleText(text, "menu", marker.text)) / 2)
            local y = anchor.y - 8 + offsetY
            drawRoleText(text, "menu", name, left, y, namePalette)
            drawRoleText(
              text,
              "menu",
              marker.text,
              left + nameWidth,
              y,
              sourcePalette(view, "menu", 6, marker.color * 2 + 1, marker.color * 2 + 2, background)
            )
          end
          local iconAnchor = TARGET_ICON_ANCHORS[
            candidate.sideType --[[@as integer?]]
          ]
          if type(candidate.iconKey) == "string" and iconAnchor ~= nil then
            local icon = assets:drawable(
              "battle:icon:" .. candidate.iconKey .. ":frame:" .. tostring(candidate.iconFrameIndex or 1)
            )
            if icon ~= nil then
              local dimensions = icon.getDimensions --[[@as fun(self: table<string, unknown>): number, number]]
              local width, height = dimensions(icon)
              drawArtwork(
                graphics,
                icon,
                nil,
                iconAnchor.x - math.floor(width / 2),
                iconAnchor.y - math.floor(height / 2) + offsetY
              )
            end
          end
        end
      end
    end
  end
  local opening = view.openingPresentation --[[@as table<string, unknown>?]]
  local brightness = opening and opening.trainerFlashCoefficient or nil
  if type(brightness) == "number" and brightness > 0 then
    graphics.setColor(1, 1, 1, brightness / 16)
    graphics.rectangle("fill", 0, 0, 256, 192)
    graphics.setColor(1, 1, 1, 1)
  end
  restoreColor(graphics, r, g, b, a)
end

-- Draws one party gauge cell from its source family and NCER cell.
-- Retail ball gauge animation selection (battle_input.c
-- BattleInput_GetBallGaugeAnimSeq): status 0 absent, 1 healthy,
-- 2 fainted, 3 statused map to animation sequences 0, 1, 3, 2.
---@param status integer committed ball status under drawing
---@return integer animation sequence behind the status
local function gaugeAnimation(status)
  if status == 1 then
    return 1
  elseif status == 2 then
    return 3
  elseif status == 3 then
    return 2
  end
  return 0
end

-- Draws one party gauge cell from its source state animation: each
-- staged sequence holds its single state cell, exactly like the source
-- NANR members the producer stages whole.
---@param graphics table<string, unknown> injected host graphics
---@param image table<string, unknown> staged gauge strip handle under drawing
---@param family table<string, unknown> source family carrying cell geometry
---@param slotX number slot horizontal origin under drawing
---@param slotY number slot vertical origin under drawing
---@param status integer committed ball status under drawing: 0 absent, 1 healthy, 2 fainted, 3 statused
local function drawGaugeCell(graphics, image, family, slotX, slotY, status)
  local animations = assert(family.animations, "a staged party gauge carries its source state animations")
  local animation = assert(animations[gaugeAnimation(status) + 1], "a staged party gauge animates every roster state") --[[@as table<string, unknown>]]
  local frames = assert(animation.frames, "a staged party gauge animation carries its source frames") --[[@as table[] ]]
  local frame = assert(frames[1], "a staged party gauge state holds its single source cell")
  local cells = assert(family.cells, "a staged party gauge carries source NCER cells") --[[@as table[] ]]
  local cell = assert(cells[frame.cell + 1], "a staged party gauge has a source cell for each roster state")
  -- Headless descriptors and other pixel-less stand-ins carry no strip
  -- pixels: gauge cells stay missing exactly like an unstaged strip.
  local stripWidth = stripWidthOf(image)
  if stripWidth == nil then
    return
  end
  for _, object in ipairs(cell.objs) do
    drawSpriteObject(graphics, image, stripWidth --[[@as integer]], slotX, slotY, object)
  end
end

-- Resolves the gauge strip art behind both rows once: the player row
-- paints while its opening gate stays open, the foe row only in
-- trainer battles with its own gate open. Keys and painters share
-- this single resolution.
---@param assets table<string, unknown> injected asset holder
---@param view table<string, unknown> internal semantic snapshot
---@return table<string, unknown> resolved strip art per side, nil while a row stays hidden
local function gaugeArtsFor(assets, view)
  local opening = view.openingPresentation --[[@as table<string, unknown>?]]
  if opening ~= nil then
    assert(type(opening) == "table", "opening presentation visibility arrives as a record")
    assert(type(opening.playerGaugeVisible) == "boolean", "opening visibility names the player gauge row")
    assert(type(opening.enemyGaugeVisible) == "boolean", "opening visibility names the enemy gauge row")
    assert(type(opening.playerTrainerVisible) == "boolean", "opening visibility names the player trainer sprite")
    assert(type(opening.foeTrainerVisible) == "boolean", "opening visibility names the foe trainer sprite")
  end
  local playerGaugeVisible = opening == nil or opening.playerGaugeVisible == true
  local playerArt = playerGaugeVisible and assets:drawable("gauges:player") or nil
  local enemyArt = nil
  if view.battleKind ~= "wild" and (opening == nil or opening.enemyGaugeVisible == true) then
    enemyArt = assets:drawable("gauges:enemy")
  end
  return { playerArt = playerArt, enemyArt = enemyArt }
end

-- Paints the party rows from the committed six-ball statuses through
-- pre-resolved strip art: the own party behind the player row, the
-- foe party behind the trainer-battle enemy row. Absent balls keep
-- the absent cell, so no unrevealed foe species ever shows. A missing
-- strip draws nothing, never a substitute.
---@param graphics table<string, unknown> injected host graphics
---@param playerArt table<string, unknown>? staged player gauge strip, nil while hidden
---@param enemyArt table<string, unknown>? staged enemy gauge strip, nil while hidden
---@param view table<string, unknown> internal semantic snapshot
local function paintGauges(graphics, playerArt, enemyArt, view)
  local families = assert(view.gaugeFamilies, "the battle view carries source gauge families")
  local ownBalls = {} ---@type table<integer, integer>
  if type(view.ownBalls) == "table" then
    ownBalls = view.ownBalls --[[@as table<integer, integer>]]
  end
  if playerArt ~= nil then
    local playerFamily = assert(families.player, "the battle view carries the player gauge family")
    -- BattleInput_EnableBallGauge enables one gauge sprite in a
    -- bug-contest battle (maxGauge 1) and six otherwise; the hidden
    -- contest slots never paint their absent cells.
    local playerSlots = view.battleKind == "bug-contest" and 1 or 6
    for index = 0, playerSlots - 1 do
      local status = ownBalls[index + 1]
      if type(status) ~= "number" or status % 1 ~= 0 or status < 0 or status > 3 then
        status = 0
      end
      drawGaugeCell(
        graphics,
        playerArt --[[@as table<string, unknown>]],
        playerFamily,
        GAUGE_PLAYER_X + GAUGE_PLAYER_PITCH * index,
        GAUGE_PLAYER_Y,
        status --[[@as integer]]
      )
    end
  end
  -- BattleInput_EnableBallGauge shows the opponent row only in trainer
  -- battles; a wild encounter draws the player row alone.
  if enemyArt == nil then
    return
  end
  local enemyFamily = assert(families.enemy, "the battle view carries the opponent gauge family")
  local foeBalls = {} ---@type table<integer, integer>
  if type(view.foeBalls) == "table" then
    foeBalls = view.foeBalls --[[@as table<integer, integer>]]
  end
  -- A trainer always fields a lead: an all-absent delivery carries no
  -- committed statuses (an older or synthetic view), so show the lead
  -- exactly like the pre-status foe count did instead of an empty row.
  local missingLead = true
  for check = 1, 6 do
    local present = foeBalls[check]
    if type(present) == "number" and present % 1 == 0 and present >= 1 and present <= 3 then
      missingLead = false
      break
    end
  end
  if missingLead then
    foeBalls = { 1, 0, 0, 0, 0, 0 }
  end
  for index = 0, 5 do
    local status = foeBalls[index + 1]
    if type(status) ~= "number" or status % 1 ~= 0 or status < 0 or status > 3 then
      status = 0
    end
    drawGaugeCell(
      graphics,
      enemyArt --[[@as table<string, unknown>]],
      enemyFamily,
      GAUGE_ENEMY_RIGHT - GAUGE_ENEMY_PITCH * index,
      GAUGE_ENEMY_Y,
      status --[[@as integer]]
    )
  end
end

-- Draws the party rows from the committed six-ball statuses: the own
-- party behind the player row, the foe party behind the trainer-battle
-- enemy row. Absent balls keep the absent cell, so no unrevealed foe
-- species ever shows. A missing strip draws nothing, never a substitute.
-- Battle child modal geometry inside one 256x192 interaction surface.
-- The paired pointer mapper publishes hit regions from these same
-- numbers, so a painted row and its tap target always agree.
local CHILD_TITLE = { x = 8, y = 8, maxWidth = 240 }
local CHILD_ROW_Y0 = 32
local CHILD_ROW_H = 20
local CHILD_LABEL_X = 12
local CHILD_BACK_LABEL = { x = 12, y = 156 }
local CHILD_NOTICE = { x = 12, y = 172, maxWidth = 232 }
-- Tabular row columns: the entry name width, the level or quantity
-- column, and the health or legality column with its width. Bag rows
-- trade the level column for a wider item name.
local CHILD_COLUMNS = { nameWidth = 68, subX = 116, detailX = 156, detailWidth = 80 }
local CHILD_BAG_COLUMNS = { nameWidth = 100, subX = 146, detailX = 180, detailWidth = 56 }

-- Tabular rows share one column each for the focused number, the entry
-- name, its level or quantity, and its health or legality facts, so
-- every visible fact has its own draw.
---@param text table<string, unknown> borrowed text services
---@param child table<string, unknown> detached child view under drawing
---@param box table<string, unknown> projected party, target, or bag row under drawing
---@param index integer one-based row number
---@param y number row top under drawing
local function drawTabularRow(text, child, box, index, y)
  local columns = child.kind == "bag" and CHILD_BAG_COLUMNS or CHILD_COLUMNS
  local head = ((child.focusId == box.id) and "> " or "  ") .. tostring(index) .. "."
  text.drawText(head, CHILD_LABEL_X, y + 4)
  local name = tostring(box.label or "")
  if box.enabled ~= true and box.empty ~= true then
    name = name .. " [X]"
  end
  text.drawText(fitLabel(text, name, columns.nameWidth), 44, y + 4)
  if type(box.sub) == "string" and box.sub ~= "" then
    text.drawText(box.sub, columns.subX, y + 4)
  end
  if type(box.detail) == "string" and box.detail ~= "" then
    text.drawText(fitLabel(text, box.detail, columns.detailWidth), columns.detailX, y + 4)
  end
end

-- The modal footer: Back on cancellable children, the forced-choice
-- notice on party and target children, and the notice or guidance
-- caption. Bag paging and cancel ride the
-- retail hitboxes painted with their rows, never separate steppers. The
-- bag message page paints its refusal through the narration role
-- (battle_bag_menu.c ShowMessage prints font 1 with fg 1/bg 15/shadow 2
-- into the palette-15 message window) at the established notice origin.
---@param text table<string, unknown> borrowed text services
---@param view table<string, unknown> internal semantic snapshot carrying the staged text palettes
---@param child table<string, unknown> detached child view under drawing
local function drawChildFooter(text, view, child)
  -- Wrapper children own no modal footer: the native roster and the
  -- retail wrapper pages carry their own chrome.
  if child.kind == "party" or child.kind == "target" or child.kind == "learn" then
    return
  end
  if child.kind == "bag" then
    -- Retail bag pages carry no modal footer: the pocket titles and
    -- page counter ride their item-list windows, and the refusal
    -- rides the palette-15 message window (16,152). Other bag pages
    -- paint no notice; the page art owns the titles.
    if child.bagPage == "message" then
      local notice = child.notice
      if type(notice) ~= "string" or notice == "" then
        return
      end
      local ink = sourcePalette(view, "narration", 0, 1, 2, 15)
      -- Retail wraps the refusal across its 27x4-tile window
      -- (PrintMessage with AB speedup), never truncates the player
      -- name away: paint the staged notice whole at the window
      -- origin so the rebuke keeps its placeholder.
      drawRoleText(text, "narration", tostring(notice), 16, 152, ink)
    end
    return
  end
  if child.cancellable == true then
    text.drawText("BACK", CHILD_BACK_LABEL.x, CHILD_BACK_LABEL.y)
  end
  local notice = child.notice
  if type(notice) ~= "string" or notice == "" then
    notice = BattleChildText.subtitle(child)
  end
  text.drawText(fitLabel(text, notice, CHILD_NOTICE.maxWidth), CHILD_NOTICE.x, CHILD_NOTICE.y)
end

-- Draws the open battle bag over its staged retail page so paint and
-- taps agree with the decomp geometry: the SetPageBgOffset slice for the
-- visible browser page composites first, disabled button faces repaint
-- over empty controls (DrawPageButtons frame 3) and the staged press
-- dip repaints the pressed button (UpdateButtonAnim frames 1-2) ahead
-- of the row text. Item icons ride their center-anchored spots, then
-- each projected row paints its label through its retail font and
-- window colors, and the lesson finger and the d-pad cursor corners
-- ride above them all while active like the retail OBJ sprites above
-- the BG text (battle_bag_menu.c UpdateTutorialFinger).
-- List names ride font 4 MAKE_TEXT_COLOR(3,2,1) centered on their button with quantities in
-- font 0 MAKE_TEXT_COLOR(1,2,0) at the template slot right of the icon
-- (PrintItemListEntry y=7/y=4); pocket-menu and USE rows center font 4
-- (3,2,1) in their buttons (PrintPocketMenuPage y=7/23, PrintCenteredText
-- y=5 for USE); the use-item info row has no button and paints its name
-- (font 0, x=0 y=0), quantity (font 0, y=0), and description (font 0,
-- x=4 y=0) through the use-item windows instead of a hit region.
-- Empty cells paint nothing like the cleared retail windows, and illegal
-- stock paints its plain label: retail shows every stocked cell
-- identically and refuses on USE through the message page, never with
-- an inline mark. Focus shows through the staged BattleCursor corners
-- around the focused box (only while the cursor is active: set by keys,
-- cleared by touch), never through a text marker. A missing staged
-- page, icon, finger, cursor, or face draws the remaining layers under
-- the existing pending path, never substitutes.
---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot carrying the staged text palettes
---@param child table<string, unknown> detached bag child view under drawing
local function drawBagChild(resources, view, child)
  local graphics = assert(resources.graphics, "the battle bag borrows its host graphics")
  local assets = assert(resources.assets, "the battle bag borrows its asset holder")
  local text = assert(resources.text, "the battle bag borrows its text services")
  local bagPage = type(child.bagPage) == "string" and child.bagPage or "item_list"
  local screenIndex = 2
  if bagPage == "pocket_menu" then
    screenIndex = 1
  elseif bagPage == "use_item" or bagPage == "message" then
    screenIndex = 3
  end
  local art = assets:drawable("bag:screen:" .. screenIndex)
  if art ~= nil then
    drawArtwork(graphics, art, nil, 0, 0)
  end
  local native = child.native --[[@as table<string, unknown>?]]
  local pocket = type(native) == "table"
      and (tonumber(native.pocketIndex) or BattleBagPockets.pocketIndex(
        type(native.pocket) == "string" and native.pocket or nil
      ))
    or nil
  local anim = type(native) == "table" and native.anim or nil --[[@as table<string, unknown>?]]
  local animButtonNumber = type(anim) == "table" and tonumber(anim.button) or nil
  local animButton = animButtonNumber ~= nil and animButtonNumber % 1 == 0 and math.floor(animButtonNumber) or nil
  local animFrame = type(anim) == "table" and tonumber(anim.frame) or nil
  -- The press dip shifts the pressed control's text and icon together
  -- (ScrollButtonWindows + OffsetButtonSprite): frame 1 lifts 4 pixels,
  -- frame 2 settles 2 back; frame 0 rests unshifted.
  local animOffset = 0
  if animButton ~= nil and (animFrame == 1 or animFrame == 2) then
    animOffset = animFrame == 1 and -4 or -2
  else
    animButton = nil
  end
  -- Button faces paint page-relative (BUTTON_RECTS ride the 512x512
  -- screen map; subtract the visible page origin).
  local origin = BattleBagPockets.PAGE_ORIGINS[bagPage] or { x = 0, y = 0 }
  local function drawButtonFace(button, frame, bank)
    local rect = BattleBagPockets.BUTTON_RECTS[button + 1]
    if rect == nil then
      return
    end
    local face = assets:drawable("bag:button:" .. button .. ":" .. frame .. ":" .. bank)
    if face ~= nil then
      drawArtwork(graphics, face, nil, rect.x * 8 - origin.x, rect.y * 8 - origin.y)
    end
  end
  -- Disabled faces (DrawPageButtons frame 3 through palette bank 5):
  -- the pocket shortcut with no last-used item, empty item cells,
  -- and steppers on a single page.
  if bagPage == "pocket_menu" then
    local lastUsed = type(native) == "table" and native.lastUsed or nil
    if type(lastUsed) ~= "table" or type(lastUsed.item) ~= "string" then
      drawButtonFace(4, 3, 5)
    end
  elseif bagPage == "item_list" then
    local cells = type(native) == "table" and native.visibleSlots or nil
    for cell = 0, 5 do
      local entry = type(cells) == "table" and cells[cell + 1] or nil
      if type(entry) ~= "table" or entry.empty == true then
        drawButtonFace(6 + cell, 3, 5)
      end
    end
    local page = type(native) == "table" and native.page or nil
    local count = type(page) == "table" and tonumber(page.count) or 1
    if (count or 1) <= 1 then
      drawButtonFace(12, 3, 5)
      drawButtonFace(13, 3, 5)
    end
  end
  -- Pressed face (UpdateButtonAnim frames 1-2) over the staged page.
  -- Item cells and USE ride their pocket bank; every other button
  -- rides its fixed bank (buttonBank mirrors GetButtonPalette).
  if animButton ~= nil and animFrame ~= nil then
    local pressBank = nil
    if (animButton >= 6 and animButton <= 11) or animButton == 15 then
      if pocket ~= nil then
        pressBank = pocket + 8
      end
    else
      pressBank = BattleBagPockets.buttonBank(math.floor(animButton), 0)
    end
    if pressBank ~= nil then
      drawButtonFace(animButton, animFrame, pressBank)
    end
  end
  -- The pressed button's item icon dips with its face: the last-used
  -- icon, the pressed list cell, or the use-item icon.
  local pressedSpot = nil
  if animButton == 4 then
    pressedSpot = BattleBagPockets.ICON_SPOTS.lastUsed
  elseif animButton ~= nil and animButton >= 6 and animButton <= 11 then
    pressedSpot = BattleBagPockets.ICON_SPOTS.list[animButton - 6 + 1]
  elseif animButton == 15 then
    pressedSpot = BattleBagPockets.ICON_SPOTS.useItem
  end
  -- Item icons ride the shared field atlas through the transcribed
  -- center-anchored spots, ahead of the row text like the retail sprites
  -- above the BG. A missing staged icon draws nothing under the existing
  -- pending path, never a substitute.
  for _, icon in ipairs(BattleBagPockets.iconDraws(native)) do
    local iconArt = assets:drawable("battle:item-icon:" .. icon.key)
    if iconArt ~= nil then
      local width, height = drawableDims(iconArt)
      if type(width) ~= "number" or type(height) ~= "number" then
        width, height = 32, 32
      end
      local dy = 0
      if pressedSpot ~= nil and icon.x == pressedSpot.x and icon.y == pressedSpot.y then
        dy = animOffset
      end
      drawArtwork(graphics, iconArt, nil, icon.x - math.floor(width / 2), icon.y + dy - math.floor(height / 2))
    end
  end
  -- The lesson finger and the d-pad cursor corners paint after the row
  -- text at the end of this function: both are OBJ sprites above the BG
  -- text planes (battle_bag_menu.c UpdateTutorialFinger, staged like the
  -- item spots), so painting them here would leave the row labels
  -- covering the indicator they are supposed to highlight.
  -- Window template palettes behind each page (battle_menu_data.s):
  -- pocket-menu windows all ride palette 0; item-list name windows
  -- ride palette 0 while quantity windows 1/3/5/7/9/11 plus the
  -- bottom-bar windows 24/25 ride palette 4; use-item windows 0-2
  -- ride palette 4 while the USE window 3 rides palette 0.
  -- Message text rides the font palette through the narration role
  -- instead, so it keeps the established default treatment here.
  local bank = 0
  if bagPage == "use_item" or bagPage == "message" then
    bank = 4
  end
  -- Palettes resolve on first paint: synthetic views without staged
  -- rows (the encounter fade census draws an empty bag) carry no text
  -- palettes, and an empty bag paints no text to need them with.
  local namePalette = nil ---@type table<string, table<string, number>>?
  local listQtyPalette = nil ---@type table<string, table<string, number>>?
  local usePalette = nil ---@type table<string, table<string, number>>?
  local function bagNamePalette()
    if namePalette == nil then
      namePalette = sourcePalette(view, "bag", bank, 3, 2, 1)
    end
    return namePalette
  end
  local function bagListQtyPalette()
    if listQtyPalette == nil then
      listQtyPalette = sourcePalette(view, "bag", 4, 1, 2, 0)
    end
    return listQtyPalette
  end
  local function bagUsePalette()
    if usePalette == nil then
      usePalette = sourcePalette(view, "bag", 0, 3, 2, 1)
    end
    return usePalette
  end
  local regions = {}
  for _, region in ipairs(BattleBagPockets.hitRegions(bagPage)) do
    regions[region.id] = region
  end
  local rows = child.rows --[[@as table<integer, table<string, unknown>>?]]
  -- The pressed row's text dips with its face (ScrollButtonWindows):
  -- rows behind other buttons paint unshifted.
  local pressedRowIds = nil
  if animButton ~= nil then
    pressedRowIds = {}
    local controls = BattleBagPockets.BUTTON_FOR[bagPage]
    if type(controls) == "table" then
      for id, button in pairs(controls) do
        if button == animButton then
          pressedRowIds[id] = true
        end
      end
    end
  end
  if type(rows) == "table" then
    for _, row in ipairs(rows) do
      if type(row) == "table" and type(row.id) == "string" then
        local region = regions[row.id]
        local rowDy = (pressedRowIds ~= nil and pressedRowIds[row.id] == true) and animOffset or 0
        -- The use-item info row rides windows, not a button: paint its
        -- staged name, quantity, and description at their retail
        -- window slots (PrintUseItemPage) instead of a hit region.
        if (bagPage == "use_item" or bagPage == "message") and row.id == "bag:0" and row.empty ~= true then
          -- Retail use-item info windows (sBattleBagUseItemWindows):
          -- name window 0 at (56,32), quantity window 1 at (160,32),
          -- description window 2 at (16,72) with text at x+4.
          local infoPalette = sourcePalette(view, "bag", 4, 1, 2, 0)
          local itemName = tostring(row.label or "")
          if itemName ~= "" then
            drawRoleText(text, "hud", fitLabel(text, itemName, 96, "hud"), 56, 32 + rowDy, infoPalette)
          end
          if type(row.sub) == "string" and row.sub ~= "" then
            drawRoleText(text, "hud", fitLabel(text, row.sub, 32, "hud"), 160, 32 + rowDy, infoPalette)
          end
          if type(row.detail) == "string" and row.detail ~= "" then
            -- The description printer flows embedded source line breaks
            -- (GetItemDescIntoString CHAR_LF) to the next 16-pixel row
            -- inside the 6-tile window; each line fits the 220px text
            -- width in font 0 (x+4 inside the 28-tile window).
            local line = 0
            for content in (row.detail .. "\n"):gmatch("(.-)\n") do
              if content ~= "" then
                drawRoleText(text, "hud", fitLabel(text, content, 220, "hud"), 20, 72 + line * 16 + rowDy, infoPalette)
              end
              line = line + 1
            end
          end
        elseif region ~= nil and row.empty ~= true then
          local name = tostring(row.label or "")
          if bagPage == "item_list" and type(row.sub) == "string" and row.sub ~= "" then
            local nameText = fitLabel(text, name, 112)
            local nameWidth = measureRoleText(text, "menu", nameText)
            drawRoleText(
              text,
              "menu",
              nameText,
              region.x + 64 - math.floor(nameWidth / 2),
              region.y + 7 + rowDy,
              bagNamePalette()
            )
            drawRoleText(
              text,
              "hud",
              fitLabel(text, row.sub, 32),
              region.x + 64,
              region.y + 28 + rowDy,
              bagListQtyPalette()
            )
          else
            -- Pocket-menu names and the USE row center in their
            -- buttons (PrintCenteredText): measure the marked label
            -- and center it horizontally, seated at the retail
            -- window-relative row (y=7 for single-line buttons).
            -- The cancel Back button carries no retail text (it is a
            -- graphic X in the page art): its accessibility label
            -- paints nothing here while its hit region still cancels.
            -- Only the HP/PP and STATUS pockets carry a two-line
            -- retail subtitle (PrintPocketMenuPage y=7/y=23); every
            -- other pocket-menu row (balls, battle items, last-used)
            -- paints its single centered line like the USE button.
            if row.id == "back" then
              -- Graphic-only cancel: no retail text to paint.
            elseif row.id == "last_used" then
              -- Retail last-used shortcut (PrintPocketMenuPage window
              -- 4 at (40,160) 160 wide): left-aligned at x=40 y=165,
              -- never centered like the pocket buttons.
              local labelText = fitLabel(text, name, 160)
              drawRoleText(text, "menu", labelText, 40, 160 + 5 + rowDy, bagNamePalette())
            elseif row.id == "use" then
              -- Retail USE button (PrintCenteredText over window 3 at
              -- (64,160) 80 wide, palette 0): centered at y=165.
              local labelText = fitLabel(text, name, 80)
              local labelWidth = measureRoleText(text, "menu", labelText)
              drawRoleText(
                text,
                "menu",
                labelText,
                64 + math.floor((80 - labelWidth) / 2),
                160 + 5 + rowDy,
                bagUsePalette()
              )
            elseif
              (row.id == "bagpocket:0" or row.id == "bagpocket:1")
              and type(row.sub) == "string"
              and row.sub ~= ""
            then
              -- Two-line pocket names (PrintPocketMenuPage windows 0-1
              -- at (16,32) and (16,104), 96 wide): centered at y+7/+23.
              local windowX = 16
              local windowY = row.id == "bagpocket:0" and 32 or 104
              local titleText = fitLabel(text, name, 96)
              local titleWidth = measureRoleText(text, "menu", titleText)
              drawRoleText(
                text,
                "menu",
                titleText,
                windowX + math.floor((96 - titleWidth) / 2),
                windowY + 7 + rowDy,
                bagNamePalette()
              )
              local subText = fitLabel(text, row.sub, 96)
              local subWidth = measureRoleText(text, "menu", subText)
              drawRoleText(
                text,
                "menu",
                subText,
                windowX + math.floor((96 - subWidth) / 2),
                windowY + 23 + rowDy,
                bagNamePalette()
              )
            elseif row.id == "bagpocket:2" or row.id == "bagpocket:3" then
              -- Single-line pockets (windows 2-3 at (144,40) and
              -- (144,112), 96 wide): centered at y+7.
              local windowX = 144
              local windowY = row.id == "bagpocket:2" and 40 or 112
              local labelText = fitLabel(text, name, 96)
              local labelWidth = measureRoleText(text, "menu", labelText)
              drawRoleText(
                text,
                "menu",
                labelText,
                windowX + math.floor((96 - labelWidth) / 2),
                windowY + 7 + rowDy,
                bagNamePalette()
              )
            else
              local labelText = fitLabel(text, name, 96)
              local labelWidth = measureRoleText(text, "menu", labelText)
              drawRoleText(
                text,
                "menu",
                labelText,
                region.x + math.floor((region.w - labelWidth) / 2),
                region.y + 7 + rowDy,
                bagNamePalette()
              )
            end
          end
        end
      end
    end
  end
  -- Retail item-list bottom bar (PrintPocketName + PrintPageNumber):
  -- the pocket title rides window 24 (two lines at y=4/y=20, single
  -- at y=12) and the page counter rides window 25 (slash centered at
  -- y=4 with current before and last after), both in font 0
  -- MAKE_TEXT_COLOR(1,2,0) apart from the cells.
  if bagPage == "item_list" then
    local lines = child.pocketLines --[[@as table<integer, string>?]]
    -- The bottom bar rides the staged list header: synthetic child
    -- views without a projected pocket title paint no bar, so footer
    -- censuses keep proving only battlefield health beside occupancy.
    if type(lines) == "table" and #lines > 0 then
      if #lines >= 2 then
        for index = 1, 2 do
          local lineText = fitLabel(text, tostring(lines[index] or ""), 80)
          local lineWidth = measureRoleText(text, "hud", lineText)
          drawRoleText(
            text,
            "hud",
            lineText,
            88 + math.floor((80 - lineWidth) / 2),
            152 + (index == 1 and 4 or 20),
            bagListQtyPalette()
          )
        end
      else
        local lineText = fitLabel(text, tostring(lines[1] or ""), 80)
        local lineWidth = measureRoleText(text, "hud", lineText)
        drawRoleText(text, "hud", lineText, 88 + math.floor((80 - lineWidth) / 2), 152 + 12, bagListQtyPalette())
      end
      local page = child.page --[[@as table<string, unknown>?]]
      if type(page) == "table" then
        -- Retail page counter (PrintPageNumber window 25 at
        -- (176,160) 32 wide): the slash centers at y+4 with the
        -- current page right-aligned before it and the last page
        -- left-aligned after it, never one combined string.
        -- The slash glyph rides msg 0005/00028; the staged page
        -- numbers ride its 00030/00029 templates around it.
        local slashText = fitLabel(text, "/", 32)
        local slashWidth = measureRoleText(text, "hud", slashText)
        local slashX = 176 + math.floor((32 - slashWidth) / 2)
        local currentText = fitLabel(text, tostring(page.current or 1), 32)
        local lastText = fitLabel(text, tostring(page.count or 1), 32)
        local currentWidth = measureRoleText(text, "hud", currentText)
        drawRoleText(text, "hud", slashText, slashX, 160 + 4, bagListQtyPalette())
        drawRoleText(text, "hud", currentText, slashX - currentWidth, 160 + 4, bagListQtyPalette())
        drawRoleText(text, "hud", lastText, slashX + slashWidth, 160 + 4, bagListQtyPalette())
      end
    end
  end
  -- The lesson finger centers on its per-page spot while the tutorial
  -- auto-plays (battle_bag_menu.c UpdateTutorialFinger, staged like the
  -- item spots). Both the finger and the d-pad cursor corners are OBJ
  -- sprites above the BG text planes, so they paint after every row
  -- label and the bottom bar instead of under them.
  local finger = BattleBagPockets.fingerDraw(native)
  if finger ~= nil then
    drawTutorialFinger(graphics, assets, finger.x, finger.y)
  end
  -- D-pad cursor corners frame the focused box while the cursor is
  -- active (BattleDpadCursor_SetRect over the page cursor boxes; set by
  -- keys, cleared by touch). Sprites center on the corners like the
  -- item spots. A missing staged corner draws nothing under the
  -- existing pending path, never a substitute or a text marker.
  local bagTick = view.bagCursorTick --[[@as integer?]] or 0
  for _, corner in ipairs(BattleBagPockets.cursorDraws(native, bagPage, child.focusId, bagTick, view.bagCursorFrames)) do
    local cornerArt = assets:drawable(corner.key)
    if cornerArt ~= nil then
      local width, height = drawableDims(cornerArt)
      if type(width) ~= "number" or type(height) ~= "number" then
        width, height = 32, 32
      end
      drawArtwork(graphics, cornerArt, nil, corner.x - math.floor(width / 2), corner.y - math.floor(height / 2))
    end
  end
end

-- Retail ink behind battle wrapper pages (battle_party_menu.c Print*
-- family): window text prints through its own template palette bank in
-- the staged party palette (9 for mon-menu, move, and button windows,
-- 13 for labels, values, and bars), the page button through the font-4
-- menu slots (7,8,9).

---@param sprite table<string, unknown> projected wrapper sprite under drawing
---@return string? semantic drawable key behind the sprite, nil without an established provider
local function partyPageSpriteKey(sprite)
  local kind = sprite.kind --[[@as string]]
  local key = sprite.key --[[@as string?]]
  if type(key) ~= "string" or key == "" then
    if kind ~= "icon" then
      return nil
    end
  end
  if kind == "icon" then
    return "battle:icon:" .. tostring(sprite.key) .. ":frame:1"
  end
  if kind == "mon-type" or kind == "move-type" then
    return "battle:move-type-icon:" .. tostring(key):lower()
  end
  if kind == "category" then
    return "battle:move-category-icon:" .. tostring(key):lower()
  end
  if kind == "status" then
    return "battle:status-icon:" .. tostring(key):lower()
  end
  if kind == "held-item" then
    local marker = sprite.marker == "mail" and "mail" or "item"
    return "battle:party-held-marker:" .. marker
  end
  if kind == "capsule" then
    return "battle:party-held-marker:capsule"
  end
  return nil
end

-- Resolves one wrapper sprite draw position: the staged anchor names
-- the sprite origin, so drawables carrying their staged cell offset
-- paint at anchor plus offset while bare drawables center on the anchor
-- through their measured extent (unmeasurable stand-ins keep the
-- compact 16-pixel default so headless recording stays drawable-shaped).
---@param art table<string, unknown> resolved drawable under drawing
---@param sprite table<string, unknown> projected wrapper sprite under drawing
---@return number draw x
---@return number draw y
local function partyPageSpritePos(art, sprite)
  local x = tonumber(sprite.x) or 0
  local y = tonumber(sprite.y) or 0
  local offset = art.offset --[[@as table<string, number>?]]
  if type(offset) == "table" then
    return x + (tonumber(offset.x) or 0), y + (tonumber(offset.y) or 0)
  end
  local width, height = drawableDims(art)
  if type(width) ~= "number" or type(height) ~= "number" then
    width, height = 16, 16
  end
  return x - math.floor(width / 2), y - math.floor(height / 2)
end

-- Code window indices behind wrapper page text (battle_party_menu.c
-- Print* call sites with windowSet 0): shared windows ride their
-- fixed indices while per-set windows read the first set.
local SUMMARY_BUTTON = { [0] = 12, [1] = 13, [2] = 11, [3] = 6 }
local MOVES_BUTTON = { [0] = 14, [1] = 15, [2] = 16, [3] = 17, [4] = 12, [5] = 13, [6] = 9, [7] = 6 }

-- Press-dip frame behind the staged phase (UpdateButtonAnim PRESS,
-- HOLD, RELEASE paints PRESSED, SELECTED, NORMAL).
local PRESS_FRAME = { [1] = 1, [2] = 2, [3] = 0 }

---@param child table<string, unknown> detached wrapper child view under lookup
---@param index integer code window index under lookup
---@return table<string, integer>? pixel origin, extent, and palette bank, nil without a staged template
local function pageWindowBox(child, index)
  local boxes = child.windowBoxes --[[@as table<integer, table<string, number>>?]]
  local box = type(boxes) == "table" and boxes[index + 1] or nil
  if type(box) ~= "table" then
    return nil
  end
  -- The template palette selects the SUB_BG bank the window prints
  -- through (battle_party_menu.c WindowTemplate palette: 9 for the
  -- mon-menu, move, and button windows, 13 for labels, values, and
  -- bars). The staged party palette mirrors the hardware banks, so the
  -- bank rides the pixel box into every ink lookup below. A box without
  -- its template palette draws nothing, like a missing window.
  if type(box.palette) ~= "number" then
    return nil
  end
  return {
    x = box.left * 8,
    y = box.top * 8,
    w = box.width * 8,
    h = box.height * 8,
    bank = math.floor(box.palette),
  }
end

-- Prints one wrapper window string through its template palette bank:
-- single-line text prints at its origin, centered, or right-aligned,
-- while embedded line breaks (ability/move descriptions carry the ROM
-- 0xE000 breaks as "\n") flow to the next 16-pixel row like the
-- retail text printer (render_text.c CHAR_LF advances currentY past the
-- row). Alignment measures each row on its own so centered wrapped
-- text stays centered.
---@param text table<string, unknown> borrowed text services
---@param view table<string, unknown> internal semantic snapshot carrying the staged text palettes
---@param role string source font role behind measurement (font 0 reads hud, font 4 reads menu)
---@param content string text under drawing
---@param box table<string, integer> window pixel origin, extent, and palette bank under drawing
---@param spec table<string, unknown> in-window origin, alignment, and palette slots
local function pageText(text, view, role, content, box, spec)
  if content == "" then
    return
  end
  local bank = box.bank --[[@as integer]]
  local palette =
    sourcePalette(view, "party", bank, spec.fg --[[@as integer]], spec.sh --[[@as integer]], spec.bg --[[@as integer]])
  local baseY = box.y + (tonumber(spec.y) or 0)
  local row = 0
  for line in (content .. "\n"):gmatch("(.-)\n") do
    if line ~= "" then
      local x = box.x + (tonumber(spec.x) or 0)
      if spec.align == "center" then
        x = box.x + math.floor((box.w - measureRoleText(text, role, line)) / 2)
      elseif spec.align == "right" then
        x = box.x + box.w - measureRoleText(text, role, line) + (tonumber(spec.dx) or 0)
      end
      drawRoleText(text, role, line, x, baseY + row * 16, palette)
    end
    row = row + 1
  end
end

-- Draws one wrapper text role through its transcribed window: single
-- text prints at its origin, centered, or right-aligned; the HP/PP
-- splits print their positioned parts; the gender symbol rides the
-- mon-name window right edge in its gender ink; the HP bar fills its
-- window in the HP color pair. Missing windows or text draw nothing.
---@param text table<string, unknown> borrowed text services
---@param graphics table<string, unknown> borrowed host graphics
---@param view table<string, unknown> internal semantic snapshot carrying the staged text palettes
---@param entry table<string, unknown> projected window content under drawing
---@param box table<string, integer> window pixel origin and extent under drawing
---@param spec table<string, unknown> transcribed text layout behind the role
local function drawWrapperRole(text, graphics, view, entry, box, spec)
  local role = spec.font == "menu" and "menu" or "hud"
  if spec.bar == true then
    local current = tonumber(entry.current) or 0
    local max = tonumber(entry.max) or 0
    if current <= 0 or max <= 0 then
      return
    end
    local pixels = BattleScene.hpPixels(current, max)
    local colorIdx = BattleScene.hpColorIdx(pixels)
    if pixels <= 0 or colorIdx == 0 then
      return
    end
    local dark, light = 1, 2
    if colorIdx == 2 then
      dark, light = 3, 4
    elseif colorIdx == 1 then
      dark, light = 5, 6
    end
    -- The retail HP bar fills through its own window palette
    -- (FillWindowPixelRect on the palette-9 HP bar window), so the
    -- fill resolves through the box bank like the tile fill.
    local bank = box.bank --[[@as integer]]
    local darkInk = sourcePalette(view, "party", bank, dark, dark, dark).foreground
    local lightInk = sourcePalette(view, "party", bank, light, light, light).foreground
    graphics.setColor(lightInk.r / 255, lightInk.g / 255, lightInk.b / 255, 1)
    graphics.rectangle("fill", box.x, box.y + 1, pixels, 1)
    graphics.setColor(darkInk.r / 255, darkInk.g / 255, darkInk.b / 255, 1)
    graphics.rectangle("fill", box.x, box.y + 2, pixels, 2)
    graphics.setColor(lightInk.r / 255, lightInk.g / 255, lightInk.b / 255, 1)
    graphics.rectangle("fill", box.x, box.y + 4, pixels, 1)
    graphics.setColor(1, 1, 1, 1)
    return
  end
  local bank = box.bank --[[@as integer]]
  local palette =
    sourcePalette(view, "party", bank, spec.fg --[[@as integer]], spec.sh --[[@as integer]], spec.bg --[[@as integer]])
  if spec.parts == "hp" then
    -- HP prints in three centered parts (PrintHPStat): the current
    -- value right-aligned to the slash middle, the slash centered, and
    -- the maximum left of it.
    local slash = tostring(entry.slash or "/")
    local slashWidth = measureRoleText(text, role, slash)
    local middle = math.floor((box.w - slashWidth) / 2)
    local current = tostring(entry.current or "")
    if current ~= "" then
      drawRoleText(text, role, current, box.x + middle - measureRoleText(text, role, current), box.y, palette)
    end
    drawRoleText(text, role, slash, box.x + middle, box.y, palette)
    local max = tostring(entry.max or "")
    if max ~= "" then
      drawRoleText(text, role, max, box.x + middle + slashWidth, box.y, palette)
    end
    return
  end
  if spec.parts == "move-pp" then
    -- Move PP prints in positioned parts (PrintMoveListPP): the PP
    -- label, the current value right-aligned, the slash, and the
    -- maximum, instead of one stacked string.
    local label = tostring(entry.label or "")
    if label ~= "" then
      drawRoleText(text, role, label, box.x + 40, box.y + 24, palette)
    end
    local slash = tostring(entry.slash or "/")
    local slashWidth = measureRoleText(text, role, slash)
    local current = tostring(entry.current or "")
    if current ~= "" then
      drawRoleText(text, role, current, box.x + 80 - measureRoleText(text, role, current), box.y + 24, palette)
    end
    drawRoleText(text, role, slash, box.x + 80, box.y + 24, palette)
    local max = tostring(entry.max or "")
    if max ~= "" then
      drawRoleText(text, role, max, box.x + 80 + slashWidth, box.y + 24, palette)
    end
    return
  end
  if spec.parts == "pp" then
    local slash = tostring(entry.slash or "/")
    local slashWidth = measureRoleText(text, role, slash)
    local middle = math.floor((box.w - slashWidth) / 2)
    local current = tostring(entry.current or "")
    if current ~= "" then
      drawRoleText(text, role, current, box.x + middle - measureRoleText(text, role, current), box.y, palette)
    end
    drawRoleText(text, role, slash, box.x + middle, box.y, palette)
    local max = tostring(entry.max or "")
    if max ~= "" then
      drawRoleText(text, role, max, box.x + middle + slashWidth, box.y, palette)
    end
    return
  end
  local content = tostring(entry.text or "")
  if content == "" then
    return
  end
  pageText(text, view, role, content, box, spec)
end

-- Retail gender inks behind the wrapper mon-name printers: the
-- summary/check-moves/move-detail name printer (PrintMonName font 0)
-- inks male (7,8,0) and female (3,4,0), while the centered mon-menu
-- name printer (PrintMonNameCentered) inks male (10,11,0) and female
-- (12,13,0). The projected entry carries the explicit flag so paint
-- never sniffs the symbol text.
---@param entry table<string, unknown> projected gender window under inking
---@param page string wrapper page under inking
---@return integer foreground slot
---@return integer shadow slot
---@return integer background slot
local function genderInk(entry, page)
  local female = entry.female == true
  if page == "mon_menu" then
    if female then
      return 12, 13, 0
    end
    return 10, 11, 0
  end
  if female then
    return 3, 4, 0
  end
  return 7, 8, 0
end

-- Draws the mon-menu name block like PrintMonNameCentered: the name
-- centered with its gender symbol offset past it by the retail gap,
-- the symbol in its gender ink. Eggs and genderless mons center the
-- bare name.
---@param text table<string, unknown> borrowed text services
---@param view table<string, unknown> internal semantic snapshot carrying the staged text palettes
---@param child table<string, unknown> detached wrapper child view under drawing
---@param box table<string, integer> window pixel origin and extent under drawing
---@param nameEntry table<string, unknown> projected mon-name window under drawing
---@param genderEntry table<string, unknown>? projected mon-gender window under drawing
local function drawMonMenuName(text, view, child, box, nameEntry, genderEntry)
  local _ = child
  local name = tostring(nameEntry.text or "")
  local symbol = ""
  if type(genderEntry) == "table" then
    symbol = tostring(genderEntry.text or "")
  end
  local gap = symbol ~= "" and 8 or 0
  local nameWidth = measureRoleText(text, "menu", name)
  local symbolWidth = 0
  if symbol ~= "" then
    symbolWidth = measureRoleText(text, "hud", symbol)
  end
  local x = box.x + math.floor((box.w - nameWidth - symbolWidth - gap) / 2)
  -- The mon-menu windows print through the palette-9 bank, so both the
  -- centered name and the gender symbol resolve through the box bank.
  local bank = box.bank --[[@as integer]]
  if name ~= "" then
    local palette = sourcePalette(view, "party", bank, 7, 8, 9)
    drawRoleText(text, "menu", name, x, box.y + 7, palette)
  end
  if symbol ~= "" then
    local fg, sh, bg = genderInk(genderEntry or {}, "mon_menu")
    local palette = sourcePalette(view, "party", bank, fg, sh, bg)
    drawRoleText(text, "hud", symbol, x + nameWidth + gap, box.y + 8, palette)
  end
end

-- Draws the experience-bar fill like DrawExpBar: the staged per-level
-- tile behind the filled pixels, over the 8-tile track. Missing staged
-- tiles draw nothing, leaving the empty track the page raster carries.
---@param assets table<string, unknown> borrowed asset holder under drawing
---@param graphics table<string, unknown> borrowed host graphics under drawing
---@param entry table<string, unknown> projected experience-bar window under drawing
local function drawExpBarTiles(assets, graphics, entry)
  local current = tonumber(entry.current) or 0
  local max = tonumber(entry.max) or 0
  local pixels = 0
  if max > 0 and current > 0 then
    pixels = math.floor(current * 64 / max)
    if pixels < 0 then
      pixels = 0
    elseif pixels > 64 then
      pixels = 64
    end
    if pixels == 0 then
      pixels = 1
    end
  end
  for column = 0, 7 do
    local level = pixels - column * 8
    if level < 0 then
      level = 0
    elseif level > 8 then
      level = 8
    end
    local art = assets:drawable("party:exp:" .. tostring(level))
    if art ~= nil then
      drawArtwork(graphics, art, nil, 80 + column * 8, 64)
    end
  end
end

-- Draws the wrapper page text through the transcribed text layout:
-- every role prints through its window template with its retail font,
-- origin, alignment, and ink; the gender symbol takes its gender ink
-- on the mon-name window.
---@param wrapperAssets table<string, unknown> borrowed asset holder under drawing
---@param text table<string, unknown> borrowed text services
---@param graphics table<string, unknown> borrowed host graphics
---@param view table<string, unknown> internal semantic snapshot carrying the staged text palettes
---@param child table<string, unknown> detached wrapper child view under drawing
local function drawWrapperText(wrapperAssets, text, graphics, view, child)
  local page = child.partyPage --[[@as string]]
  local layout = BattlePartyPages.textLayout(page)
  local windows = child.pageWindows --[[@as table<integer, table<string, unknown>>?]]
  local byRole = {} ---@type table<string, table<string, unknown>>
  if type(windows) == "table" then
    for _, window in ipairs(windows) do
      if type(window) == "table" and type(window.role) == "string" then
        byRole[window.role] = window
      end
    end
  end
  if page == "mon_menu" then
    local nameEntry = byRole["mon-name"]
    if nameEntry ~= nil then
      local box = pageWindowBox(child, 0)
      if box ~= nil then
        drawMonMenuName(text, view, child, box, nameEntry, byRole["mon-gender"])
      end
    end
  end
  for role, spec in pairs(layout) do
    local entry = byRole[role]
    -- The mon-menu name block paints above as one centered unit, so
    -- the generic loop skips both halves of it.
    if entry ~= nil and not (page == "mon_menu" and (role == "mon-name" or role == "mon-gender")) then
      local box = pageWindowBox(child, spec.window --[[@as integer]])
      if box ~= nil then
        if role == "mon-gender" then
          local symbol = tostring(entry.text or "")
          if symbol ~= "" then
            local fg, sh, bg = genderInk(entry, page)
            pageText(text, view, "hud", symbol, box, { align = "right", y = 0, fg = fg, sh = sh, bg = bg })
          end
        else
          drawWrapperRole(text, graphics, view, entry, box, spec)
        end
      end
    end
  end
  -- The experience bar paints its staged tiles instead of window
  -- text, and the refusal message prints over the mon menu through
  -- the message window.
  local expEntry = byRole["exp-bar"]
  if expEntry ~= nil then
    drawExpBarTiles(wrapperAssets, graphics, expEntry)
  end
  local messageEntry = byRole["message"]
  if messageEntry ~= nil then
    local message = tostring(messageEntry.text or "")
    if message ~= "" then
      local palette = sourcePalette(view, "narration", 0, 1, 2, 15)
      local row = 0
      for line in message:gmatch("[^\n]+") do
        drawRoleText(text, "narration", line, 16, 152 + row * 16, palette)
        row = row + 1
      end
    end
  end
end

-- Draws one wrapper button face at its retail tile rectangle through the
-- staged party button art, nil art drawing nothing.
---@param assets table<string, unknown> borrowed asset holder under drawing
---@param graphics table<string, unknown> borrowed host graphics under drawing
---@param child table<string, unknown> detached wrapper child view under drawing
---@param button integer retail button identity under drawing
---@param frame integer retail face frame under drawing
local function drawWrapperFace(assets, graphics, child, button, frame)
  local rects = child.pageButtonRects --[[@as table<integer, table<string, number>>?]]
  local rect = type(rects) == "table" and rects[button] or nil
  if rect == nil then
    return
  end
  local face = assets:drawable("party:button:" .. tostring(button) .. ":" .. tostring(frame))
  if face ~= nil then
    drawArtwork(graphics, face, nil, rect.x * 8, rect.y * 8)
  end
end

-- Retail mon-menu input behind its pressed face (HandleMonMenuInput
-- through StartButtonAnim): SHIFT, SUMMARY, CHECK MOVES, cancel.
local MONMENU_BUTTON = { [0] = 7, [1] = 8, [2] = 10, [3] = 6 }

-- Repaints disabled and pressed wrapper button faces (DrawPageButtons
-- and UpdateButtonAnim): mon-menu eggs disable SUMMARY/CHECK MOVES,
-- prev/next disable to their face behind a single mon, empty move
-- slots disable, the staged press dips through PRESSED/SELECTED/NORMAL,
-- and the move-detail tab keeps its SELECTED face.
---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot carrying the staged text palettes
---@param child table<string, unknown> detached wrapper child view under drawing
local function drawWrapperFaces(resources, view, child)
  local assets = assert(resources.assets, "the battle wrapper borrows its asset holder")
  local graphics = assert(resources.graphics, "the battle wrapper borrows its host graphics")
  local _ = view
  local page = child.partyPage --[[@as string]]
  local press = child.pagePress --[[@as table<string, unknown>?]]
  local pressButton = nil
  local pressFrame = nil
  if type(press) == "table" then
    local button = nil
    if page == "mon_menu" then
      button = MONMENU_BUTTON[tonumber(press.button) or -1]
    elseif page == "summary" then
      button = SUMMARY_BUTTON[tonumber(press.button) or -1]
    elseif page == "moves" then
      button = MOVES_BUTTON[tonumber(press.button) or -1]
    elseif page == "move_detail" and tonumber(press.button) == 4 then
      button = 6
    elseif page == "learn_move" then
      button = ({ [0] = 23, [1] = 24, [2] = 25, [3] = 26, [4] = 27, [6] = 6 })[tonumber(press.button) or -1]
    elseif page == "forget_move" then
      button = ({ [0] = 28, [2] = 6 })[tonumber(press.button) or -1]
    end
    local frame = PRESS_FRAME[tonumber(press.phase) or 0]
    if button ~= nil and frame ~= nil then
      pressButton = button
      pressFrame = frame
    end
  end
  if page == "mon_menu" then
    if child.pageIsEgg == true then
      drawWrapperFace(assets, graphics, child, 8, 3)
      drawWrapperFace(assets, graphics, child, 10, 3)
    end
  elseif page == "summary" then
    if child.pageMultiMon ~= true then
      drawWrapperFace(assets, graphics, child, 12, 3)
      drawWrapperFace(assets, graphics, child, 13, 3)
    end
  elseif page == "moves" then
    if child.pageMultiMon ~= true then
      drawWrapperFace(assets, graphics, child, 12, 3)
      drawWrapperFace(assets, graphics, child, 13, 3)
    end
    local windows = child.pageWindows --[[@as table<integer, table<string, unknown>>?]]
    if type(windows) == "table" then
      local known = {}
      for _, window in ipairs(windows) do
        local slot = type(window) == "table"
          and type(window.role) == "string"
          and tonumber(window.role:match("^move%-name:(%d+)$") or "")
        if slot ~= nil and tostring(window.text or "") ~= "" then
          known[slot] = true
        end
      end
      for moveSlot = 0, 3 do
        if known[moveSlot] ~= true and (pressButton ~= 14 + moveSlot) then
          drawWrapperFace(assets, graphics, child, 14 + moveSlot, 3)
        end
      end
    end
  elseif page == "move_detail" then
    local selected = math.floor(tonumber(child.pageMove) or 0)
    if pressButton ~= 30 + selected then
      drawWrapperFace(assets, graphics, child, 30 + selected, 2)
    end
  end
  if pressButton ~= nil and pressFrame ~= nil then
    drawWrapperFace(assets, graphics, child, pressButton, pressFrame)
  end
end

-- Draws the d-pad cursor corners around the focused wrapper box while
-- the cursor is active (BattleDpadCursor_SetRect over the page cursor
-- boxes; set by keys, cleared by touch), like the bag cursor corners.
-- A missing staged corner draws nothing instead of a text marker.
---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot carrying the staged text palettes
---@param child table<string, unknown> detached wrapper child view under drawing
local function drawWrapperCursor(resources, view, child)
  if child.cursorActive ~= true then
    return
  end
  local boxes = child.pageCursorBoxes --[[@as table<integer, table<string, unknown>>?]]
  local cursor = tonumber(child.pageCursor) or 0
  local box = type(boxes) == "table" and boxes[cursor + 1] or nil
  if type(box) ~= "table" then
    return
  end
  -- The wrapper corners shimmer through the staged per-frame translate
  -- pulse like the bag corners (BattleCursor_Update ticks every corner
  -- each task); a focus move or page turn restarts at zero offset.
  local frames = view.wrapperCursorFrames --[[@as table<string, table<string, unknown>>?]]
  if type(frames) ~= "table" then
    frames = view.bagCursorFrames --[[@as table<string, table<string, unknown>>?]]
  end
  local tick = tonumber(view.wrapperCursorTick) or 0
  local function frameOffset(corner)
    local staged = type(frames) == "table" and frames[corner] or nil
    local list = type(staged) == "table" and staged.frames or nil
    if type(list) ~= "table" then
      return 0, 0
    end
    local total = 0
    for _, frame in ipairs(list) do
      total = total + (tonumber(frame.duration) or 0)
    end
    if total <= 0 then
      return 0, 0
    end
    local at = tick % total
    local elapsed = 0
    for _, frame in ipairs(list) do
      local duration = tonumber(frame.duration) or 0
      if duration > 0 and at < elapsed + duration then
        return tonumber(frame.x) or 0, tonumber(frame.y) or 0
      end
      elapsed = elapsed + duration
    end
    return 0, 0
  end
  local assets = assert(resources.assets, "the battle wrapper borrows its asset holder")
  local graphics = assert(resources.graphics, "the battle wrapper borrows its host graphics")
  local corners = {
    { key = "battle:cursor-tl", corner = "tl", x = box.left, y = box.top },
    { key = "battle:cursor-tr", corner = "tr", x = box.right, y = box.top },
    { key = "battle:cursor-bl", corner = "bl", x = box.left, y = box.bottom },
    { key = "battle:cursor-br", corner = "br", x = box.right, y = box.bottom },
  }
  for _, corner in ipairs(corners) do
    local art = assets:drawable(corner.key)
    if art ~= nil then
      local width, height = drawableDims(art)
      if type(width) ~= "number" or type(height) ~= "number" then
        width, height = 16, 16
      end
      local dx, dy = frameOffset(corner.corner)
      drawArtwork(graphics, art, nil, corner.x + dx - math.floor(width / 2), corner.y + dy - math.floor(height / 2))
    end
  end
end

-- Draws one battle summary, move-list, or move-detail wrapper page over
-- the paired modal: the staged ROM page background composites at the
-- pane origin, every projected window prints its text through the
-- staged party palette, and every projected sprite draws at its retail
-- anchor through its established provider. A missing background draws
-- nothing new (the modal chrome underneath stays), and any sprite
-- without a resolved drawable is skipped.
---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot carrying the staged text palettes
---@param child table<string, unknown> detached wrapper child view under drawing
local function drawPartyPageChild(resources, view, child)
  local assets = assert(resources.assets, "the battle wrapper borrows its asset holder")
  local graphics = assert(resources.graphics, "the battle wrapper borrows its host graphics")
  local text = assert(resources.text, "the battle wrapper borrows its text services")
  local page = child.partyPage --[[@as string]]
  local artKey = BattlePartyPages.pageArtKey(page) or ("party:page/" .. page)
  local pageArt = assets:drawable(artKey)
  if pageArt == nil then
    return
  end
  drawArtwork(graphics, pageArt, nil, 0, 0)
  drawWrapperFaces(resources, view, child)
  drawWrapperText(assets, text, graphics, view, child)
  drawWrapperCursor(resources, view, child)
  local sprites = child.pageSprites --[[@as table<integer, table<string, unknown>>?]]
  if type(sprites) ~= "table" then
    return
  end
  for _, sprite in ipairs(sprites) do
    if type(sprite) == "table" and type(sprite.kind) == "string" then
      local key = partyPageSpriteKey(sprite)
      if key ~= nil then
        local art = assets:drawable(key)
        if art ~= nil then
          local drawX, drawY = partyPageSpritePos(art, sprite)
          drawArtwork(graphics, art, nil, drawX, drawY)
        end
      end
    end
  end
end

-- Draws the open child as a battle-local modal over the lower pane: the
-- title, every projected row with its focus and disabled marks, and the
-- permitted Back and pocket controls. Upper-battlefield drawing is
-- untouched.
---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot carrying the staged text palettes
---@param child table<string, unknown> detached child view under drawing
local function drawChild(resources, view, child)
  local text = assert(resources.text, "the battle render borrows its text services")
  local windows = assert(resources.windows, "the battle render borrows its window services")
  windows.drawWindow({ x = 0, y = 0, width = 256, height = 192 }, resources.frameKey, { 0, 0, 0 })
  -- Retail bag pages carry no modal chrome: the page art, its button
  -- faces, and its windows own every title. Other children keep the
  -- shared title, occupancy, and footer.
  if child.kind == "bag" then
    -- Retail never blacks out an empty pocket: the item-list page
    -- composites with cleared cells, disabled faces, its pocket
    -- title, and its 1/1 counter even when no cell stages stock.
    drawBagChild(resources, view, child)
    drawChildFooter(text, view, child)
    return
  end
  -- Party, target, and learn pages paint through their retail page
  -- painters alone: the barrier projects no invented rows, so without
  -- native paint the modal stays blank like the pending picker
  -- instead of inventing a modal list.
  if child.kind == "party" or child.kind == "target" or child.kind == "learn" then
    if type(child.partyPage) == "string" then
      local wrapper = child.partyPage --[[@as string]]
      if
        wrapper == "mon_menu"
        or wrapper == "summary"
        or wrapper == "moves"
        or wrapper == "move_detail"
        or wrapper == "learn_move"
        or wrapper == "forget_move"
      then
        drawPartyPageChild(resources, view, child)
        return
      end
    end
    return
  end
  text.drawText(fitLabel(text, BattleChildText.title(child), CHILD_TITLE.maxWidth), CHILD_TITLE.x, CHILD_TITLE.y)
  local rows = child.rows --[[@as table<integer, table<string, unknown>>?]]
  if type(rows) == "table" then
    for index, row in ipairs(rows) do
      if index > 6 then
        break
      end
      drawTabularRow(text, child, row, index, CHILD_ROW_Y0 + (index - 1) * CHILD_ROW_H)
    end
  end
  drawChildFooter(text, view, child)
end

-- Draws the capture-nickname naming lane as a text keyboard over the
-- interaction pane: the staged name, the page/back/OK controls, every
-- glyph cell from the native snapshot, and a cursor marker. The battle
-- cache stages no naming chrome, so the lane paints through the shared
-- text services at the canonical layout cells the input mapper owns;
-- pointer taps and paint agree on one geometry without new assets.
---@param resources table<string, unknown> borrowed application collaborators
---@param child table<string, unknown> detached naming child view under drawing
function BattleRenderer.drawNamingLane(resources, child)
  local text = assert(resources.text, "the battle naming lane borrows its text services")
  local windows = assert(resources.windows, "the battle naming lane borrows its window services")
  windows.drawWindow({ x = 0, y = 0, width = 256, height = 192 }, resources.frameKey, { 0, 0, 0 })
  local native = type(child.native) == "table" and child.native or {}
  local staged = type(child.text) == "string" and child.text or ""
  local layout = NamingScreenLayout.compute({ x = 0, y = 0, width = 256, height = 192 })
  text.drawText("Give a nickname?", 8, 8)
  text.drawText(staged .. "_", layout.nameSlots.x, layout.nameSlots.y)
  local labels = { upper = "Upper", lower = "Lower", symbols = "Symbl", back = "Back", ok = "OK" }
  for _, id in ipairs({ "upper", "lower", "symbols", "back", "ok" }) do
    local region = layout.controls[id]
    if region ~= nil then
      text.drawText(labels[id], region.x, region.y)
    end
  end
  local grid = type(native.grid) == "table" and native.grid or {}
  for row = 2, 6 do
    local gridRow = grid[row]
    if type(gridRow) == "table" then
      for column = 1, 13 do
        local cell = gridRow[column]
        if
          type(cell) == "table"
          and cell.kind == "glyph"
          and type(cell.glyph) == "string"
          and cell.glyph ~= ""
          and cell.glyph ~= " "
        then
          local pos = layout.cells[row][column]
          text.drawText(cell.glyph, pos.x, pos.y)
        end
      end
    end
  end
  local cursor = type(native.cursor) == "table" and native.cursor or nil
  if type(cursor) == "table" and type(cursor.row) == "number" and type(cursor.column) == "number" then
    local crow, ccol = cursor.row, cursor.column
    if layout.cells[crow] ~= nil and layout.cells[crow][ccol] ~= nil then
      local pos = layout.cells[crow][ccol]
      text.drawText("*", pos.x, math.max(0, pos.y - 10))
    end
  end
  text.drawText("A: pick  B: back  START: OK", 8, 178)
end

-- Battle borrows the field session's native application renderer for
-- party children. Their controller status and generated geometry travel
-- together from the same child composition. The battle bag never paints
-- here: its native status carries no field-bag layout, and the authentic
-- battle-bag page painter owns its staged pages and shared item icons.
---@param resources table<string, unknown>
---@param child table<string, unknown>
---@param _ LayoutGeometry.Placement resolved placement of the 256x192 pane the child covers (unused: the party renderer carries its own layout)
---@return boolean handled
function BattleRenderer.drawNativeChild(resources, child, _)
  local menus = resources.battleMenus
  local native = child.native
  if type(menus) ~= "table" or type(native) ~= "table" or native.open == false then
    return false
  end
  if child.kind == "party" or child.kind == "target" then
    -- Battle mon-menu, summary, move-list, and move-detail wrapper
    -- pages own the modal: the native roster stays hidden so the
    -- wrapper rows paint.
    local wrapper = type(child.partyPage) == "string" and child.partyPage or nil
    if wrapper == nil and type(native.page) == "string" then
      wrapper = native.page
    end
    if wrapper == "mon_menu" or wrapper == "summary" or wrapper == "moves" or wrapper == "move_detail" then
      return false
    end
    local party = menus.party --[[@as table<string, unknown>?]]
    if type(party) ~= "table" or type(party.renderer) ~= "table" then
      return false
    end
    -- Opening the picker grows the battle icon demand by its roster; the
    -- picker stays blank until those pages are adopted, like the field party.
    local assets = assert(resources.assets, "the native party borrows the battle asset holder")
    if assets:state() ~= "ready" then
      return true
    end
    local layout = assert(native.layout, "the battle party shares its native generated layout")
    party.renderer:draw(native, layout, assert(party.icons, "the native party borrows field mon icons"))
    return true
  end
  return false
end

-- Menu layer sections by drawable menu layout.
local MENU_SECTIONS = { command = "command", moves = "moves", target = "target", ["two-option"] = "twoOption" }

-- Derives the sub-engine priority map from the selected menu layout's
-- compiled screen descriptors: lower numeric values win, exactly the
-- ROM-published per-plane priorities. Roles with no staged plane keep
-- the engine default so inactive planes never disturb selection.
---@param layers table<integer, table<string, unknown>> compiled screen records carrying plane and priority
---@return table<string, integer> priority by sub-engine role
local function subPriorities(layers)
  local overrides = {}
  for _, layer in ipairs(layers) do
    if type(layer) == "table" and type(layer.plane) == "number" and type(layer.priority) == "number" then
      overrides[BattleMenuPresenter.roleForPlane(layer.plane)] = layer.priority
    end
  end
  return overrides
end

---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot
---@param content table<string, unknown> canonical plan content carrying the layout
---@param placement LayoutGeometry.Placement resolved placement of the interaction pane
local function drawInteraction(resources, view, content, placement)
  if
    view.mode == "outcome"
    and type(view.childView) == "table"
    and view.childView.kind == "naming"
    and view.completionQuestion ~= true
  then
    BattleRenderer.drawNamingLane(resources, view.childView --[[@as table<string, unknown>]])
    return
  end
  if view.mode == "child" and type(view.childView) == "table" then
    local child = view.childView --[[@as table<string, unknown>]]
    if BattleRenderer.drawNativeChild(resources, child, placement) then
      return
    end
    drawChild(resources, view, child)
    return
  end
  local graphics = assert(resources.graphics, "the battle render borrows its host graphics")
  local assets = assert(resources.assets, "the battle render borrows its asset holder")
  local text = assert(resources.text, "the battle render borrows its text services")
  local layout = content.layout --[[@as string]]
  if MENU_SECTIONS[layout] == nil then
    layout = "command"
  end
  local menuLayers = assert(view.menuLayers, "the battle view carries generated menu screen layers")
  local layers = assert(menuLayers[MENU_SECTIONS[layout]], "the battle view carries layers for its selected menu") --[[@as table[] ]]
  local regions = assert(BattleMenuRegions.forLayout(layout), "the active battle menu has native source regions")
  local menuWindows = type(view.menuWindows) == "table" and view.menuWindows or nil
  -- The held Shift and use-next offers arm their cells under their own
  -- input scope while the shared source two-option planes name the
  -- confirm/back cells, so both the pressed feedback and the source plane
  -- blend resolve against the drawn layout.
  local menuView = view
  if view.mode == "shift" or view.mode == "use-next" or view.mode == "confirm" then
    menuView = {}
    for key, value in pairs(view) do
      menuView[key] = value
    end
    local armed = view.armed --[[@as table<string, unknown>?]]
    if type(armed) == "table" and type(armed.id) == "string" then
      menuView.armed = { scope = "two-option", id = armed.id, pointerId = armed.pointerId }
    end
  end
  -- The menu tilemaps stay up behind the encounter fade (their sampled
  -- palettes carry the flash), but the controls belong to command input:
  -- intro, narration, resolution, and outcome panes show gauges alone,
  -- so the reveal never replays over already-visible controls. The held
  -- offers and the capture-nickname question own their two-option
  -- controls the same way.
  local inputMode = view.mode == "command"
    or view.mode == "moves"
    or view.mode == "target"
    or view.mode == "shift"
    or view.mode == "use-next"
    or view.mode == "confirm"
    or (view.mode == "outcome" and view.completionQuestion == true)
  -- Retail hides every plane but SUB_2 while no menu is open
  -- (BattleInput_ShowOnlySubBgLayer2): the plain backdrop without
  -- the button tilemaps.
  local grouped = {}
  for index, layer in ipairs(layers) do
    if inputMode or layer.plane == 2 then
      local role = BattleMenuPresenter.roleForPlane(layer.plane)
      if grouped[role] == nil then
        grouped[role] = {}
      end
      grouped[role][#grouped[role] + 1] = { index = index, layer = layer }
    end
  end
  local planeDraws = {}
  for role, entries in pairs(grouped) do
    local roleEntries = entries
    local function drawInteractionPlane(planeGraphics)
      for _, entry in ipairs(roleEntries) do
        BattleMenuPresenter.drawPlane(planeGraphics, assets, layout, menuView, entry)
      end
    end
    -- Menu planes stay volatile: the painter resolves screen art, pulse
    -- masks, move-button variants and feedback art per entry, and a
    -- parallel key cannot prove that resolution equal. The overlay below
    -- stays volatile for the same reason (live icons, PP, targets).
    planeDraws[role] = {
      draw = drawInteractionPlane,
    }
  end
  local objects = {}
  if inputMode then
    local function drawOverlay()
      -- Multi-actor turns name the acting battler above the menu so staged
      -- choices are never mistaken for the previous entry's selection.
      local acting = BattleViewRoster.actingName(view)
      if acting ~= nil then
        drawRoleText(text, "menu", fitLabel(text, acting, 44, "menu"), 128, 8)
      end
      drawControls(resources, menuView, layout, regions)
      -- The contest command surface carries its frozen held facts at
      -- the source anchors (BattleInput_CreateMainMenuObject for the
      -- bug-contest type): the retained icon sprite centered at
      -- (120, 8), gender and level text at y 16, and the
      -- remaining-balls text at (224, 16). The texts print in source
      -- font 0 at palette bank 3 (male 12/13, female 14/15, level and
      -- balls 9/8, background 0), exactly like the source
      -- BattleInput_CreateTextObject calls. Without a held catch only
      -- the ball counter paints.
      if view.battleKind == "bug-contest" and layout == "command" then
        local held = view.contestHeld --[[@as table<string, unknown>?]]
        if type(held) == "table" then
          local icon = assets:drawable("battle:icon:" .. tostring(held.iconKey) .. ":frame:1")
          if icon ~= nil then
            -- BattleInput_SetBugContestPokemonIcon centers the
            -- 32-pixel icon sprite on (120, 8): the cell pivot sits
            -- sixteen pixels inside its top-left.
            drawArtwork(graphics, icon, nil, 104, -8)
          end
          if type(view.contestGenderText) == "string" and view.contestGenderText ~= "" then
            local genderPalette = held.gender == "female" and sourcePalette(view, "menu", 3, 14, 15, 0)
              or sourcePalette(view, "menu", 3, 12, 13, 0)
            drawRoleText(text, "hud", view.contestGenderText, 136, 16, genderPalette)
          end
          if type(view.contestLevelText) == "string" and view.contestLevelText ~= "" then
            drawRoleText(text, "hud", view.contestLevelText, 144, 16, sourcePalette(view, "menu", 3, 9, 8, 0))
          end
        end
        if type(view.contestRemainingText) == "string" and view.contestRemainingText ~= "" then
          drawRoleText(text, "hud", view.contestRemainingText, 224, 16, sourcePalette(view, "menu", 3, 9, 8, 0))
        end
        -- The bug net and sport ball ride the same source surface
        -- (BattleInput_CreateBugContestGraphics): each staged frame
        -- paints at its sprite anchor plus the cell offset, ball
        -- first like the source creation order.
        local contestSprites = view.contestSprites --[[@as table<string, unknown>?]]
        if type(contestSprites) == "table" then
          for _, role in ipairs({ "sportBall", "bugNet" }) do
            local sprite = contestSprites[role] --[[@as table<string, unknown>?]]
            if type(sprite) == "table" then
              local art = assets:drawable("battle:bug-contest-sprite:" .. role)
              if art ~= nil then
                local spriteX = sprite.x --[[@as number]]
                local spriteY = sprite.y --[[@as number]]
                local offsetX = sprite.offsetX --[[@as number]]
                local offsetY = sprite.offsetY --[[@as number]]
                drawArtwork(graphics, art, nil, spriteX + offsetX, spriteY + offsetY)
              end
            end
          end
        end
      end
      drawKeypadCursor(graphics, assets, menuView, layout, regions)
      -- The lesson finger bobs over the control it will touch
      -- (battle_input.c BattleInput_CatchingTutorialCB_*).
      local finger = view.tutorialFinger
      if type(finger) == "table" then
        drawTutorialFinger(graphics, assets, finger.x, finger.y + finger.dy)
      end
    end
    local top = type(menuWindows) == "table" and menuWindows.outsideTop or nil
    local bottom = type(menuWindows) == "table" and menuWindows.outsideBottom or nil
    local overlay = drawOverlay
    if type(top) == "table" and type(bottom) == "table" then
      local function drawClippedOverlay()
        if top.width ~= 0 and top.height ~= 0 then
          LogicalSurface.clip(graphics, top, drawOverlay)
        end
        if bottom.width ~= 0 and bottom.height ~= 0 then
          LogicalSurface.clip(graphics, bottom, drawOverlay)
        end
      end
      overlay = drawClippedOverlay
    else
      local revealEdge = view.menuRevealEdge
      if type(revealEdge) == "number" then
        local function drawRevealOverlay()
          LogicalSurface.clip(graphics, { x = 0, y = 0, width = 256, height = revealEdge }, drawOverlay)
        end
        overlay = drawRevealOverlay
      end
    end
    -- The interaction overlay stays volatile (no content key): it paints
    -- live command/target icons (animated frames, pending-to-ready art),
    -- current/max PP, target candidates/groups, two-option wording,
    -- control art, palettes and feedback offsets. Retaining it behind an
    -- incomplete key froze or hid icons; repainting every frame is the
    -- correct scope until a single prepared painter input proves equality.
    objects[#objects + 1] = {
      objPriority = 0,
      submissionOrder = 1,
      oamMode = "normal",
      draw = overlay,
    }
  end
  -- The gauges share one art resolution between their key and
  -- their painter, so retained stages never outlive their strips.
  local gaugeArts = gaugeArtsFor(assets, view)
  local function drawInteractionGauges()
    paintGauges(graphics, gaugeArts.playerArt, gaugeArts.enemyArt, view)
  end
  objects[#objects + 1] = {
    objPriority = 0,
    submissionOrder = 2,
    oamMode = "normal",
    draw = drawInteractionGauges,
    contentKey = gaugeContentKey(view, gaugeArts),
  }
  presentSubFrame(
    resources,
    view,
    planeDraws,
    { objects = objects, slideWindows = menuWindows, priority = subPriorities(layers) }
  )
end

-- Per-frame compact scene scratch: one compact scene paints per frame on
-- the render thread, so its layout, plane records, and battlefield paint
-- state are rewritten in place instead of allocated per frame.
Paint.DEFAULT_COMPACT_SCENE = { x = 0, y = 0, width = 256, height = 136 }
Paint.EMPTY_COMPACT_UI = {}
Paint.compactLayout = { scale = 1, offsetX = 0, offsetY = 0, worldRect = Paint.DEFAULT_COMPACT_SCENE }
Paint.compactBattlefield = { graphics = nil, assets = nil, view = nil, scene = nil, scrollX = 0, scrollY = 0 }

function Paint.drawCompactBattlefield()
  local state = Paint.compactBattlefield
  if state.scene ~= nil then
    drawSceneLayer(state.graphics, state.scene, state.scrollX, state.scrollY)
  end
  drawTerrainSlides(state.graphics, state.view)
  drawTrainerPictures(state.graphics, state.assets, state.view)
end

Paint.compactBattlefieldPlane = { draw = Paint.drawCompactBattlefield, contentKey = nil }
Paint.compactWindowPlane = { draw = nil }
Paint.compactPlanes = {}
Paint.compactObjects = {}

-- Draws one compact scene through the same composition frame as detail:
-- the entire native battlefield shares one uniform fit inside the
-- scene rectangle while compact HUD and narration callbacks arrive at
-- their planned target coordinates.
---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot
---@param content table<string, unknown> canonical plan content carrying the scene rectangle
---@param compactUI table<string, unknown>? compact interface callbacks behind the frame
local function drawCompactScene(resources, view, content, compactUI)
  local scene = type(content.scene) == "table" and content.scene or Paint.DEFAULT_COMPACT_SCENE
  local transform = content.worldTransform
  local layout = Paint.compactLayout
  layout.worldRect = scene
  if type(transform) == "table" then
    layout.scale, layout.offsetX, layout.offsetY = transform.scale, transform.offsetX, transform.offsetY
  else
    local scale = math.min(scene.width / 256, scene.height / 192)
    layout.scale = scale
    layout.offsetX = scene.x + (scene.width - 256 * scale) / 2
    layout.offsetY = scene.y + (scene.height - 192 * scale) / 2
  end
  local ui = compactUI or Paint.EMPTY_COMPACT_UI
  local compactGraphics = assert(resources.graphics, "the compact scene borrows its host graphics")
  local compactAssets = assert(resources.assets, "the compact scene borrows its asset holder")
  local _, compactScene, compactScrollX, compactScrollY, compactKey =
    preparedBattlefield(resources, compactAssets, view)
  local battlefieldState = Paint.compactBattlefield
  battlefieldState.graphics, battlefieldState.assets, battlefieldState.view = compactGraphics, compactAssets, view
  battlefieldState.scene, battlefieldState.scrollX, battlefieldState.scrollY =
    compactScene, compactScrollX, compactScrollY
  local planes = Paint.compactPlanes
  local battlefieldPlane = Paint.compactBattlefieldPlane
  battlefieldPlane.contentKey = compactKey
  planes.battlefield = battlefieldPlane
  planes.window = nil
  if type(ui.window) == "function" then
    -- External compact window callbacks stay volatile: the renderer
    -- cannot name their paint inputs.
    local windowPlane = Paint.compactWindowPlane
    windowPlane.draw = ui.window
    planes.window = windowPlane
  end
  -- The thrown ball rides the shared present like the detail objects:
  -- captures, send-outs, and break-outs own the field in compact mode
  -- too, and dropping the fragment hides the ball behind its own
  -- sounds and messages. The world fit applies to source geometry, so
  -- the native sprite coordinates land on the fitted battlers.
  local objects = Paint.compactObjects
  objects[1] = nil
  local opening = type(view.openingPresentation) == "table" and view.openingPresentation or nil
  if detailBallPresent(view) then
    local graphics = assert(resources.graphics, "the compact scene borrows its host graphics")
    local assets = assert(resources.assets, "the compact scene borrows its asset holder")
    local function drawCompactBall()
      drawThrownBall(graphics, assets, view)
    end
    local ballThrow = type(opening) == "table" and opening.ballThrow or nil --[[@as table<string, unknown>?]]
    local ballMode = type(ballThrow) == "table" and type(ballThrow.oamMode) == "string" and ballThrow.oamMode
      or "normal"
    if ballMode ~= "normal" and ballMode ~= "translucent" and ballMode ~= "semitransparent" then
      ballMode = "normal"
    end
    objects[#objects + 1] = {
      objPriority = view.levelUpStats ~= nil and 1 or 0,
      submissionOrder = 1,
      oamMode = ballMode,
      draw = drawCompactBall,
    }
  end
  -- Compact HUD rides at its planned target coordinates after the
  -- shared present: the world fit applies only to source geometry,
  -- never to HUD placement. During live effects the HUD still enters
  -- through the compositor via the typed frame; static command views
  -- carry no active blend or window state, so direct target drawing
  -- preserves placement without clipping into the world padding.
  presentMainFrame(resources, view, layout, planes, objects)
  if type(ui.hud) == "function" then
    local hudDraw = ui.hud --[[@as fun()]]
    -- Capture-only MAIN_OBJ fade also darkens the compact HUD, which
    -- paints after the compositor instead of through the OBJ plane.
    -- Ordinary move effects never set this channel.
    local captureAmount = 0
    local animation = view.sceneAnimation --[[@as table<string, unknown>?]]
    local main = type(animation) == "table" and animation.main or nil
    local compositor = type(main) == "table" and main.compositor or nil
    local capture = type(compositor) == "table" and compositor.captureFade or nil
    if type(capture) == "table" and type(capture.amount) == "number" then
      captureAmount = capture.amount
    end
    if captureAmount > 0 then
      local graphics = assert(resources.graphics, "the compact HUD borrows its host graphics")
      local dim = 1 - math.min(math.max(captureAmount, 0), 16) / 16
      local r, g, b, a = saveColor(graphics)
      graphics.setColor(dim, dim, dim, 1)
      local ok, err = pcall(hudDraw)
      restoreColor(graphics, r, g, b, a)
      if not ok then
        error(err, 0)
      end
    else
      hudDraw()
    end
  end
end

-- Presents one compact dock through the sub engine with its own menu
-- state, then only inside the dock rectangle.
---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> semantic snapshot behind the content
---@param dock table<string, unknown> dock content and placement behind the present
function BattleRenderer.drawCompactDock(resources, view, dock)
  assert(type(dock) == "table", "compact docks carry their content")
  local draw = assert(dock.draw, "compact docks draw their content")
  local rect = assert(dock.rect, "compact docks carry their dock rectangle")
  -- Docks nest inside plane callbacks like the sub frames they present,
  -- so their request records follow the same per-depth scratch.
  local depth = Paint.subFrameDepth + 1
  local request = Paint.dockScratch[depth]
  if request == nil then
    request = { menu = { draw = draw }, planes = nil, options = { clip = rect, bareRole = "menu" } }
    request.planes = { menu = request.menu }
    Paint.dockScratch[depth] = request
  end
  request.menu.draw = draw
  request.options.clip = rect
  presentSubFrame(resources, view, request.planes, request.options)
end

-- Presents the source two-option planes through the sub engine with
-- the armed child control selecting its source option.
---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> semantic snapshot carrying the menu layers and armed control
---@param overlay (fun(pressed: string?))? label content behind the planes
---@return string? pressed source option identity, nil while no child control is armed
function BattleRenderer.drawTwoOptionPane(resources, view, overlay)
  local menuLayers = assert(view.menuLayers, "the battle view carries generated menu screen layers")
  local layers = assert(menuLayers.twoOption, "the battle view carries source two-option layers") --[[@as table[] ]]
  local pressed = (function()
    local armed = view.armed --[[@as table<string, unknown>?]]
    if type(armed) == "table" and armed.scope == "child" then
      return BattleMenuPresenter.CHILD_TWO_OPTION[armed.id]
    end
    return nil
  end)()
  local subView = {}
  for key, value in pairs(view) do
    subView[key] = value
  end
  subView.selection = pressed
  subView.armed = pressed ~= nil and { scope = "two-option", id = pressed } or nil
  local planeDraws = {}
  for index, layer in ipairs(layers) do
    local role = BattleMenuPresenter.roleForPlane(layer.plane)
    if planeDraws[role] == nil then
      planeDraws[role] = {}
    end
    -- Screen positions are the staged drawable identity, so the role
    -- grouping keeps the original screen index instead of renumbering.
    planeDraws[role][#planeDraws[role] + 1] = { index = index, layer = layer }
  end
  local draws = {}
  for role, roleLayers in pairs(planeDraws) do
    local entries = roleLayers
    local function drawTwoOptionRole(graphics)
      for _, entry in ipairs(entries) do
        BattleMenuPresenter.drawPlane(
          graphics,
          assert(resources.assets, "the battle render borrows its asset holder"),
          "two-option",
          subView,
          entry
        )
      end
      if role == "menu" and overlay ~= nil then
        overlay(pressed)
      end
    end
    -- Two-option roles resolve art through the asset holder; keep
    -- volatile (external label overlays already were).
    draws[role] = { draw = drawTwoOptionRole }
  end
  presentSubFrame(resources, subView, draws, { priority = subPriorities(layers) })
  return pressed
end

---@param assets table<string, unknown> battle image owner
---@param selector unknown canonical portrait selector
---@param frame integer source Pokepic animation frame
---@return table<string, unknown>? staged portrait image
local function evolutionPortrait(assets, selector, frame)
  if type(selector) ~= "string" or selector == "" then
    return nil
  end
  local portrait = assets:drawable("mon:" .. selector)
  if portrait == nil then
    return nil
  end
  local frames = portrait.frames --[[@as table<integer, table<string, unknown>>?]]
  if type(frames) == "table" then
    return assert(frames[frame + 1], "evolution portraits stage every source animation frame")
  end
  return portrait
end

-- Draws one evolution Pokepic frame centered on the source picture
-- center: a page-atlas frame centers on its own frame rectangle, never on
-- the whole page.
---@param graphics table<string, unknown> host graphics
---@param image table<string, unknown> portrait frame from evolutionPortrait
---@param picture { image: table<string, unknown> } staged pixels behind the frame
---@param x number center x
---@param y number center y
---@param scale number uniform scale
local function drawEvolutionPortrait(graphics, image, picture, x, y, scale)
  local width, height
  if image.quad ~= nil then
    width = assert(image.frameW, "portrait page frames carry their width") --[[@as number]]
    height = assert(image.frameH, "portrait page frames carry their height") --[[@as number]]
  else
    width, height = picture.image:getDimensions()
  end
  drawArtwork(graphics, image, image.quad, x, y, 0, scale, scale, width / 2, height / 2)
end

---@param resources table<string, unknown> battle renderer resources
---@param state table<string, unknown> evolution child state
---@param pane "main"|"sub" Summary pane to render
local function drawEvolutionSummary(resources, state, pane)
  local status = assert(state.summaryStatus, "evolution Summary carries its native status")
  if status.preparationState ~= "ready" then
    local graphics = assert(resources.graphics, "the battle render borrows its host graphics")
    graphics.push("all")
    graphics.setColor(0, 0, 0, 1)
    graphics.rectangle("fill", 0, 0, 256, 192)
    graphics.pop()
    return
  end
  local renderer = assert(resources.summaryRenderer, "evolution Summary borrows the field renderer")
  local bundle = assert(status.resources, "ready evolution Summary carries its resource bundle")
  renderer:drawPane(status, pane, bundle)
end

---@param color string source palette fade color
---@return number, number, number RGB target color
local function evolutionFadeColor(color)
  if color == "white" then
    return 1, 1, 1
  end
  assert(color == "black", "EvolutionScene palette fades target black or white")
  return 0, 0, 0
end

-- Returns the staged narration palette with the retail PaletteBlink
-- substitution applied: while the blink beat sits at 24..31, MAIN_BG
-- palette 11 slots 11-14 show slot 15, so staged entries 12-15 take
-- entry 16. The message fg/shadow resolve from entries 2-3, so today's
-- text triple is unchanged; any future content on the blinked slots
-- shimmers exactly like the source instead of staying frozen.
---@param colors table[] staged sixteen-color narration palette
---@return table[] palette with the blink substitution applied
local function blinkRemappedPaletteColors(colors)
  assert(#colors == 16, "narration palettes carry sixteen staged colors")
  local remapped = {}
  for index, color in ipairs(colors) do
    remapped[index] = color
  end
  local substitute = assert(colors[16], "narration palettes carry their slot-15 color")
  remapped[12] = substitute
  remapped[13] = substitute
  remapped[14] = substitute
  remapped[15] = substitute
  return remapped
end

-- Draws live SPL particle systems over the evolution pane through the
-- shared collector and the shared exact GxRasterizer target behind the
-- asset holder, so the evolution pane classifies identical primitives to
-- the battle compositor instead of a parallel path.
---@param graphics table<string, unknown> injected host graphics
---@param assets table<string, unknown> battle asset holder owning the exact particle rasterizer
---@param systems table<integer, { simulation: SplParticleSimulation, textures: table<integer, table<string, unknown>>, textureAlphaUsage: table<integer, table<string, unknown>>? }>|nil live systems in creation order
local function drawParticleSystems(graphics, assets, systems)
  if systems == nil then
    return
  end
  SplParticleDraw.drawSystems(graphics, assets, systems, 128, 96)
end

-- Draws one evolution Pokepic under the active picture fade: a live
-- Pokepic palette fade toward white or black lerps every sampled texel
-- through the shared palette-fade shader (the retail
-- Pokepic_StartPaletteFade blend), exactly like the battle copy path,
-- instead of tinting the draw color, which leaves the sprite in full
-- color. Without a fade the portrait draws through the exact sampler.
---@param graphics table<string, unknown> host graphics
---@param assets table<string, unknown> battle image owner
---@param selector string canonical portrait selector
---@param frame integer source Pokepic animation frame
---@param x number center x
---@param y number center y
---@param scale number uniform scale
---@param fade table<string, unknown>? active picture palette fade with `color` and `coefficient`
local function drawFadedEvolutionPortrait(graphics, assets, selector, frame, x, y, scale, fade)
  local image = evolutionPortrait(assets, selector, frame)
  if image == nil then
    return
  end
  local picture = pictureImage(image)
  if picture == nil then
    return
  end
  if type(fade) ~= "table" then
    drawEvolutionPortrait(graphics, image, picture, x, y, scale)
    return
  end
  local coefficient = assert(fade.coefficient, "Pokepic fades carry a blend coefficient")
  if type(coefficient) ~= "number" or coefficient <= 0 then
    drawEvolutionPortrait(graphics, image, picture, x, y, scale)
    return
  end
  local red, green, blue = evolutionFadeColor(assert(fade.color, "Pokepic fades carry a blend color"))
  local palette = nil
  if picture.imageKind == "r8" then
    palette = assert(picture.palette, "indexed portrait fades resolve through their exact palette")
  end
  local width, height
  if image.quad ~= nil then
    width = assert(image.frameW, "portrait page frames carry their width") --[[@as number]]
    height = assert(image.frameH, "portrait page frames carry their height") --[[@as number]]
  else
    width, height = picture.image:getDimensions()
  end
  if image.quad ~= nil then
    drawPaletteFaded(
      graphics,
      { red, green, blue },
      coefficient,
      palette,
      0,
      false,
      0,
      picture.image,
      image.quad,
      x,
      y,
      0,
      scale,
      scale,
      width / 2,
      height / 2
    )
  else
    drawPaletteFaded(
      graphics,
      { red, green, blue },
      coefficient,
      palette,
      0,
      false,
      0,
      picture.image,
      x,
      y,
      0,
      scale,
      scale,
      width / 2,
      height / 2
    )
  end
end

---@param resources table<string, unknown> borrowed application collaborators
---@param evolution table<string, unknown> child-owned evolution snapshot
---@param textPalette table<string, unknown>? staged narration text palette record carrying its colors
local function drawEvolutionMain(resources, evolution, textPalette)
  local graphics = assert(resources.graphics, "the evolution render borrows its host graphics")
  local assets = assert(resources.assets, "the evolution render borrows its battle asset holder")
  local state = assert(evolution.presentation, "evolution views carry their child state") --[[@as table<string, unknown>]]
  if state.phase == "summary" then
    drawEvolutionSummary(resources, state, "main")
    return
  end
  local presentation = assert(state.presentation, "evolution views carry source picture state") --[[@as table<string, unknown>]]
  local window = assert(presentation.window, "evolution views carry their moving window") --[[@as table<string, number>]]
  local top = assert(window.top, "evolution window carries its top edge")
  local bottom = assert(window.bottom, "evolution window carries its bottom edge")
  local center = assert(presentation.pictureCenter, "evolution views carry their Pokepic center") --[[@as table<string, number>]]
  local selectors = state.pokepicSelectors --[[@as table<string, string>?]]
  local oldScale = assert(presentation.oldPictureScale, "evolution views carry the old Pokepic scale") / 256
  local newScale = assert(presentation.newPictureScale, "evolution views carry the new Pokepic scale") / 256
  local pictureFade = presentation.picturePaletteFade --[[@as table<string, unknown>?]]
  graphics.push("all")
  graphics.setBlendMode("alpha", "alphamultiply")
  graphics.setColor(0, 0, 0, 1)
  graphics.rectangle("fill", 0, 0, 256, 192)
  graphics.setColor(1, 1, 1, 1)
  local background = assets:drawable("battle:evolution:main")
  if background ~= nil and bottom > top then
    -- The compiled main raster is EvolutionScene's BG3 dome: the retail
    -- window keeps BG3 (and BG0 below) inside-only, so the dome is
    -- clipped to the same moving slit as the particles instead of
    -- glowing past the slit edges at the top and bottom of the screen.
    LogicalSurface.clip(graphics, { x = 0, y = top, width = 256, height = bottom - top }, function()
      drawArtwork(graphics, background, nil, 0, 0)
    end)
  end
  -- Retail Pokepics are OBJs: the outside window mask keeps BG1 and OBJ
  -- visible, so the portraits draw full-screen while the BG3 dome and
  -- the BG0 3D particles stay clipped to the narrowing window.
  if selectors ~= nil then
    local function drawPicture(selector, scale, frame, xOffset)
      if scale <= 0 then
        return
      end
      drawFadedEvolutionPortrait(graphics, assets, selector, frame, center.x + xOffset, center.y, scale, pictureFade)
    end
    drawPicture(selectors.old, oldScale, presentation.oldPictureFrame or 0, presentation.oldPictureXOffset or 0)
    drawPicture(selectors.new, newScale, presentation.newPictureFrame or 0, presentation.newPictureXOffset or 0)
  end
  if bottom > top then
    LogicalSurface.clip(graphics, { x = 0, y = top, width = 256, height = bottom - top }, function()
      drawParticleSystems(
        graphics,
        assets,
        presentation.particleSystems --[[@as table<integer, table<string, unknown>>?]]
      )
    end)
  end
  local windows = assert(resources.windows, "the evolution render borrows its window services")
  local messageBox = { x = 16, y = 152, width = 216, height = 32 }
  windows.drawWindow(messageBox, resources.frameKey, { 1, 1, 1, 1 })
  local message = presentation.message
  if type(message) == "string" and message ~= "" then
    local graphicsText = assert(resources.text, "evolution messages use the battle text services")
    local colors = assert(textPalette, "evolution messages use the staged narration text palette").colors --[[@as table[] ]]
    -- The sub-screen menu keeps its own SUB_BG palette; only the
    -- main-pane message rides the blinked MAIN_BG font palette.
    if presentation.blinkSubstituting == true then
      colors = blinkRemappedPaletteColors(colors)
    end
    local palette = paletteFromColors(colors, 0, 1, 2, 15)
    LogicalSurface.clip(graphics, messageBox, function()
      local row = 0
      for line in
        (message --[[@as string]]):gmatch("[^\n]+")
      do
        drawRoleText(graphicsText, "narration", line, messageBox.x, messageBox.y + row * 16, palette)
        row = row + 1
      end
    end)
  end
  graphics.pop()
end

---@param resources table<string, unknown> borrowed application collaborators
---@param evolution table<string, unknown> child-owned evolution snapshot
local function drawEvolutionSub(resources, evolution)
  local graphics = assert(resources.graphics, "the evolution render borrows its host graphics")
  local assets = assert(resources.assets, "the evolution render borrows its battle asset holder")
  if evolution.phase == "summary" then
    drawEvolutionSummary(resources, evolution, "sub")
    return
  end
  graphics.push("all")
  graphics.setBlendMode("alpha", "alphamultiply")
  graphics.setColor(0, 0, 0, 1)
  graphics.rectangle("fill", 0, 0, 256, 192)
  local background = assets:drawable("battle:evolution:sub")
  if background ~= nil then
    drawArtwork(graphics, background, nil, 0, 0)
  end
  local learnMenu = evolution.learnMenu --[[@as table<string, unknown>?]]
  if learnMenu ~= nil then
    local menu = assets:drawable("battle:evolution:menu")
    if menu ~= nil then
      drawArtwork(graphics, menu, nil, 0, 0)
    end
    local text = assert(resources.text, "evolution menu labels use the staged battle font")
    local labels = { learnMenu.topText, learnMenu.bottomText }
    local paletteColors =
      assert(evolution.menuTextPalette, "evolution menu labels use EvolutionScene's graphic_font member 9 palette") --[[@as table[] ]]
    local palette = paletteFromColors(paletteColors, 0, 1, 2, 0)
    for index, label in ipairs(labels) do
      if type(label) == "string" then
        drawRoleText(text, "menu", label, 24, index == 1 and 64 or 112, palette)
      end
    end
    local cursor = learnMenu.cursor --[[@as table<string, unknown>?]]
    if cursor ~= nil then
      local sourceFrame = assert(cursor.sourceFrame, "evolution menu cursor frames retain their source index")
      local role = assert(cursor.role, "evolution menu cursor frames name their source animation")
      local drawable = assets:drawable("battle:evolution-cursor:" .. tostring(role) .. ":" .. tostring(sourceFrame))
      if drawable ~= nil then
        local offset = assert(cursor.rasterOffset, "evolution cursor frames retain their source raster origin")
        local position = assert(cursor.position, "evolution cursor retains its source menu position")
        drawArtwork(graphics, drawable, nil, position.x + offset.x, position.y + offset.y)
      end
    end
  end
  graphics.pop()
end

---@param graphics table<string, unknown> borrowed host graphics
local function drawEvolutionWaiting(graphics)
  graphics.push("all")
  graphics.setBlendMode("alpha", "alphamultiply")
  graphics.setColor(0, 0, 0, 1)
  graphics.rectangle("fill", 0, 0, 256, 192)
  graphics.pop()
end

---@param resources table<string, unknown> borrowed application collaborators
---@param child table<string, unknown> evolution child render view
---@param pane string destination source screen
local function drawEvolutionFade(resources, child, pane)
  local _ = pane
  -- The presenter projects both palette fades onto the inner scene
  -- state, never the outer child record: reading the outer level draws
  -- no fade while the entry, transformation, and finish beats run.
  local stateView = assert(child.presentation, "evolution fades read their child presentation") --[[@as table<string, unknown>]]
  local scene = assert(stateView.presentation, "evolution fades read their inner scene state") --[[@as table<string, unknown>]]
  local fade = scene.scenePaletteFade --[[@as table<string, unknown>?]]
  if fade == nil then
    return
  end
  local alpha = assert(fade.coefficient, "scene fades carry a blend coefficient") / 16
  if alpha <= 0 then
    return
  end
  local red, green, blue = evolutionFadeColor(assert(fade.color, "scene fades carry a blend color"))
  local graphics = assert(resources.graphics, "evolution scene fades borrow host graphics")
  graphics.push("all")
  graphics.setBlendMode("alpha", "alphamultiply")
  graphics.setColor(red, green, blue, alpha)
  graphics.rectangle("fill", 0, 0, 256, 192)
  graphics.pop()
end

-- Draws the evolution scene on one source screen from an
-- EvolutionScenePresenter view: "main" is the top screen, "sub" the
-- bottom. Waits with a black screen until the view's assets are ready.
---@param resources table<string, unknown> borrowed application collaborators
---@param evolutionView table<string, unknown> presenter view carrying its child presentation
---@param screen "main"|"sub" destination source screen
---@param textPalette table<string, unknown>? staged narration text palette record behind the scene message
function BattleRenderer.drawEvolutionScreen(resources, evolutionView, screen, textPalette)
  assert(screen == "main" or screen == "sub", "evolution scenes draw on the main or sub screen")
  local presentation = assert(evolutionView.presentation, "evolution views carry their child presentation") --[[@as table<string, unknown>]]
  if presentation.assetsReady ~= true then
    drawEvolutionWaiting(assert(resources.graphics, "the evolution render borrows its host graphics"))
    return
  end
  if screen == "main" then
    drawEvolutionMain(resources, evolutionView, textPalette)
  else
    drawEvolutionSub(resources, presentation)
  end
  drawEvolutionFade(resources, evolutionView, screen)
end

-- Draws one pane in its logical space: "detail" for the battlefield,
-- "interaction" for the lower menu, or "compact" for the single-pane
-- scene viewport. Unknown pane identities draw nothing.
---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot
---@param paneId string resolved pane identity
---@param content table<string, unknown> canonical plan content carrying the layout
---@param placement LayoutGeometry.Placement resolved placement the pane draws under
---@param compactUI table<string, unknown>? compact interface callbacks behind the compact frame
function BattleRenderer.drawPane(resources, view, paneId, content, placement, compactUI)
  assert(type(resources) == "table", "pane drawing borrows its resources")
  assert(type(view) == "table", "pane drawing reads its snapshot")
  -- Postbattle evolution completions project their view through the
  -- outcome mode, not a battle-action child: the completion lane owns no
  -- subflow, so the controller never enters the child mode while the
  -- scene runs. Gate the evolution pane on the view kind instead of the
  -- controller mode; every other child still requires the child mode.
  local stagedChild = view.childView
  local child = nil
  if type(stagedChild) == "table" and stagedChild.kind == "evolution" and type(stagedChild.presentation) == "table" then
    child = stagedChild
  elseif view.mode == "child" then
    child = stagedChild
  end
  -- The capture nickname lane draws the real naming screen in the
  -- interaction pane (the lower-screen keyboard with its entry and mon
  -- subject) while the detail pane keeps the centered specimen over the
  -- restored background. Headless and pre-chrome paths keep their legacy
  -- minimal view when the renderer or snapshot is absent.
  local naming = view.namingScreen --[[@as table<string, unknown>?]]
  local namingRenderer = resources.namingRenderer --[[@as table<string, unknown>?]]
  if
    type(naming) == "table"
    and type(naming.snapshot) == "table"
    and type(naming.layout) == "table"
    and type(namingRenderer) == "table"
    and type(namingRenderer.draw) == "function"
  then
    if paneId == "interaction" then
      local ok, err = pcall(namingRenderer.draw, namingRenderer, naming.snapshot, naming.layout)
      if not ok then
        error("capture naming draw failed: " .. tostring(err), 0)
      end
      return
    end
  end
  if type(child) == "table" and child.kind == "evolution" and type(child.presentation) == "table" then
    local palettes = view.textPalettes --[[@as table<string, table<string, unknown>>?]]
    if paneId == "detail" or paneId == "interaction" then
      BattleRenderer.drawEvolutionScreen(
        resources,
        child,
        paneId == "detail" and "main" or "sub",
        palettes ~= nil and palettes.narration or nil
      )
    elseif paneId == "compact" then
      -- Single-pane hosts have no sub screen: the compact pane carries
      -- the main evolution scene alone.
      BattleRenderer.drawEvolutionScreen(resources, child, "main", palettes ~= nil and palettes.narration or nil)
    end
  elseif paneId == "compact" then
    drawCompactScene(resources, view, content or {}, compactUI)
  elseif paneId == "detail" then
    drawDetail(resources, view)
  elseif paneId == "interaction" then
    drawInteraction(resources, view, content or {}, placement)
  end
end

-- Compact battle reuses the native HUD cell at a fitted scale, so its
-- printer writes use the same staged digit tiles and font role through
-- the cell's source coordinates. The compact printers address source
-- tiles from the cell origin.
Paint.ORIGIN_ANCHOR = { x = 0, y = 0 }

---@param graphics table<string, unknown>
---@param text table<string, unknown>
---@param assets table<string, unknown>
---@param view table<string, unknown>
---@param artKey string
---@param section table<string, unknown>
---@param objects table<integer, table<string, unknown>>
---@param battler table<string, unknown>
---@param sideType integer
---@param hpNumbers boolean
---@param transform { x: number, y: number, scale: number }
function BattleRenderer.drawCompactHudPrinters(
  graphics,
  text,
  assets,
  view,
  artKey,
  section,
  objects,
  battler,
  sideType,
  hpNumbers,
  transform
)
  drawHudPrinters(
    graphics,
    text,
    assets,
    view,
    artKey,
    section,
    Paint.ORIGIN_ANCHOR,
    objects,
    battler,
    sideType,
    hpNumbers,
    transform
  )
end

return BattleRenderer
