-- Synthetic schema-valid battle-presentation manifest shared by asset tests.

---@return table menu descriptor with one staged screen
local function menuSection()
  return {
    image = "assets/generated/battle/menu-command-1.g4im",
    screens = {
      {
        image = "assets/generated/battle/menu-command-1.g4im",
        sourceIndices = {
          path = "assets/generated/battle/menu-command-1.source-index.rgba8",
          format = "source-index-rgba8",
          plane = "subBg",
          width = 256,
          height = 256,
        },
        width = 256,
        height = 256,
        tilemapKey = "menu/tilemap/synthetic",
        plane = 1,
        template = 1,
        priority = 2,
      },
    },
  }
end

---@param text string decoded synthetic menu label
---@return table<string, unknown> synthetic source-shaped menu message
-- A printer palette of whole sixteen-color banks with distinct colors.
local function printerPalette(banks)
  local colors = {}
  for index = 1, banks * 16 do
    colors[index] = { r = index % 256, g = (index * 7) % 256, b = (index * 13) % 256 }
  end
  return { colors = colors }
end

local function menuLabel(text)
  local tokens = {}
  for index = 1, #text do
    local character = text:sub(index, index)
    tokens[#tokens + 1] = { kind = "glyph", code = character:byte(), text = character }
  end
  tokens[#tokens + 1] = { kind = "eos" }
  return { tokens = tokens }
end

---@param parts (string|false|table)[] synthetic glyph chunks, substitution slots, and raw control tokens
---@return table source-shaped token record for message-resolver consumers
local function messageRecord(parts)
  local tokens = {}
  for _, part in ipairs(parts) do
    if part == false then
      tokens[#tokens + 1] = { kind = "substitution" }
    elseif type(part) == "table" then
      tokens[#tokens + 1] = part
    else
      for index = 1, #part do
        local character = part:sub(index, index)
        tokens[#tokens + 1] = { kind = "glyph", code = character:byte(), text = character }
      end
    end
  end
  tokens[#tokens + 1] = { kind = "eos" }
  return { tokens = tokens }
end

-- Source printer controls: {WAIT n} runs BattleSystem_TextPrinterCallback
-- n, {PAUSE n} holds the printer for n updates.
---@param callback integer source printer callback id
---@return table printer-callback control token
local function waitControl(callback)
  return { kind = "printer_callback", control = 0x0202, args = { callback } }
end

---@param updates integer printer updates under pause
---@return table pause control token
local function pauseControl(updates)
  return { kind = "pause", control = 0x0201, args = { updates } }
end

---@param marker string gender glyph after the nickname
---@param color integer source COLOR the marker prints in
---@return table source-shaped msg 962/963 target name record
local function genderMarkerRecord(marker, color)
  return {
    tokens = {
      { kind = "substitution" },
      { kind = "style", name = "COLOR", control = 0xFF00, args = { color } },
      { kind = "glyph", text = marker },
      { kind = "style", name = "COLOR", control = 0xFF00, args = { 0 } },
      { kind = "eos" },
    },
  }
end

---@return table source-shaped command prompt record with its yes/no marker
local function commandPromptRecord()
  local record = messageRecord({ "What will ", false, " do?" })
  table.insert(record.tokens, #record.tokens, { kind = "focus_indicator", control = 0x0200, args = { 0 } })
  return record
end

---@param selector string semantic trainer selector
---@param image string staged first-frame trainer image
---@param rasterOffset table<string, integer> first-frame raster origin
---@return table<string, unknown> synthetic animation with source-sequence inventory
local function trainerAnimation(selector, image, rasterOffset)
  local baseKey = "trainer:" .. selector
  local sequences = {}
  for sourceSequence = 0, 2 do
    local drawableKey = sourceSequence == 0 and baseKey
      or (baseKey .. ":sequence:" .. tostring(sourceSequence) .. ":frame:0")
    local frames = {
      {
        drawableKey = drawableKey,
        image = image,
        rasterOffset = { x = rasterOffset.x, y = rasterOffset.y },
        durationTicks = 65535,
        sourceFrame = 0,
        userAttr = sourceSequence == 1 and 0xFFF or 0,
      },
    }
    sequences[#sequences + 1] = {
      sourceSequence = sourceSequence,
      playMode = sourceSequence == 1 and "forward" or "forward_loop",
      loopStartFrameIdx = 0,
      frames = frames,
    }
  end
  return {
    sourceSequence = 0,
    playMode = "forward_loop",
    loopStartFrameIdx = 0,
    frames = sequences[1].frames,
    sequences = sequences,
  }
end

---@return table sprite descriptor with one cell and one frame
local function spriteSection(image)
  return {
    image = image,
    cells = {
      {
        objs = {
          {
            x = 0,
            y = 0,
            tile = 0,
            flipH = false,
            flipV = false,
            palette = 0,
            shape = 0,
            size = 1,
            width = 16,
            height = 16,
            affine = false,
            disabled = false,
            objMode = "normal",
            mosaic = false,
            colorMode = "16-color",
            priority = 0,
          },
        },
      },
    },
    animation = {
      playMode = "forward_loop",
      loopStartFrameIdx = 0,
      frames = { { cell = 0, duration = 4, x = 0, y = 0 } },
    },
    palette = { colors = { { r = 0, g = 0, b = 0 } } },
  }
end

local function arrowSection(image)
  local function cell(objs)
    return { objs = objs }
  end
  local function obj(tile, width, x)
    return {
      x = x,
      y = -8,
      tile = tile,
      width = width,
      height = 16,
      flipH = false,
      flipV = false,
      palette = 0,
      shape = 0,
      size = 1,
      affine = false,
      disabled = false,
      objMode = "normal",
      mosaic = false,
      colorMode = "16-color",
      priority = 0,
    }
  end
  local cells = {
    cell({}),
    cell({ obj(0, 16, -8) }),
    cell({ obj(4, 16, -8) }),
    cell({ obj(8, 16, -16), obj(12, 8, 0) }),
    cell({ obj(14, 16, -16), obj(18, 8, 0) }),
    cell({ obj(20, 16, -16), obj(24, 8, 0) }),
  }
  local durations = { 0, 4, 4, 4, 16, 6 }
  local frames = {}
  for index, duration in ipairs(durations) do
    frames[index] = { cell = index - 1, duration = duration, x = 0, y = 0 }
  end
  return {
    image = image,
    cells = cells,
    animation = { playMode = "forward_loop", loopStartFrameIdx = 0, frames = frames },
    palette = { colors = { { r = 0, g = 0, b = 0 } } },
  }
end

---@param image string staged gauge strip
---@param cellSize integer source NCER object size
---@return table source gauge family with absent, healthy, statused, and fainted cells
local function gaugeSection(image, cellSize)
  local section = spriteSection(image)
  section.cells = {}
  local tilesPerCell = (cellSize / 8) ^ 2
  for state = 0, 3 do
    section.cells[state + 1] = {
      objs = {
        {
          x = -cellSize / 2,
          y = -cellSize / 2,
          tile = state * tilesPerCell,
          flipH = false,
          flipV = false,
          palette = 0,
          shape = cellSize == 16 and 0 or 1,
          size = cellSize == 16 and 1 or 3,
          width = cellSize,
          height = cellSize,
          affine = false,
          disabled = false,
          objMode = "normal",
          mosaic = false,
          colorMode = "16-color",
          priority = 0,
        },
      },
    }
  end
  local function singleFrame(cell)
    return {
      playMode = "forward_loop",
      loopStartFrameIdx = 0,
      frames = { { cell = cell, duration = 4, x = 0, y = 0 } },
    }
  end
  section.animation = singleFrame(0)
  -- The staged families keep every per-state animation exactly like the
  -- source NANR members (battle_input.c loads all four sequences):
  -- sequence N holds its single state cell N.
  section.animations = { singleFrame(0), singleFrame(1), singleFrame(2), singleFrame(3) }
  return section
end

---@param image string staged health-box strip
---@param y integer source OBJ row origin
---@return table native two-object health-box section
local function hudSection(image, y)
  local section = spriteSection(image)
  section.cells[1].objs = {
    {
      x = -64,
      y = y,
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
      y = y,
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
  section.componentBase = 128
  section.componentCount = 78
  section.digitBase = 206
  return section
end

---@param image string staged safari bar strip
---@param y integer source OBJ row origin
---@return table native safari ball-counter section without health-box components
local function safariSection(image, y)
  local section = hudSection(image, y)
  section.componentBase = nil
  section.componentCount = nil
  section.digitBase = nil
  local colors = {}
  for slot = 0, 15 do
    colors[slot + 1] = { r = slot * 16, g = slot * 8, b = slot * 4 }
  end
  section.palette = { colors = colors }
  local words = {}
  for slot = 0, 15 do
    words[slot + 1] = slot
  end
  section.paletteSource = { firstSlot = 32, words = words }
  section.sourceIndices = {
    path = "assets/generated/battle/hud-safari-chars.source-index.rgba8",
    format = "source-index-rgba8",
    plane = "mainObj",
    width = 1024,
    height = 8,
  }
  return section
end

-- The two non-item safari projectile records beside the counter HUD:
-- bait and mud each carry flight and landed clips of staged color
-- frames drawn directly, with no palette bank or source-index maps.
---@return table safari projectile records keyed by semantic thrower key
local function safariProjectilesSection()
  local function clip(key, clipName, playMode, loopStartFrameIdx)
    local frames = {}
    for index = 1, 2 do
      local image = "assets/generated/battle/safari-projectile-"
        .. key
        .. "-"
        .. clipName
        .. "-"
        .. (index - 1)
        .. ".g4im"
      frames[index] = {
        drawableKey = "safari-projectile:" .. key .. ":" .. clipName .. ":" .. (index - 1),
        image = image,
        width = 16,
        height = 16,
        durationTicks = 4,
      }
    end
    return { playMode = playMode, loopStartFrameIdx = loopStartFrameIdx, frames = frames }
  end
  local function record(key)
    return {
      flight = clip(key, "flight", "forward_loop", 0),
      landed = clip(key, "landed", "forward", 0),
    }
  end
  return { bait = record("bait"), mud = record("mud") }
end

---@return table shared per-type terrain bake metadata without staged pixels
local function terrainSection()
  local sprite = spriteSection("assets/generated/battle/terrain-type0.g4im")
  return { cells = sprite.cells, animation = sprite.animation }
end

local makeIntroMusic

local function scriptMessageProgramContext()
  return {
    program = "battle-script",
    context = "battle-message",
    delivery = "message-scope-local",
    record = {
      input = "messageRecordReference",
      bank = "message-bank/script-controller",
      selection = "link-time-record-reference",
    },
    placeholders = {
      tagInput = "messageTagSymbol",
      parametersInput = "tagTypedParameters",
      schemaCatalog = "tagSchemas",
      contextCatalog = "tagInputs",
      placeholderCatalog = "placeholders",
      bufferCatalog = "templateInputs",
      expansionRoute = "battle/message-template",
    },
  }
end

--- The complete source-data record behind the independent staged artifacts:
--- the shared core plus the trainer, ball, and evolution source sections
--- the standalone leaf builders copy from. Never staged or validated
--- as one record; only the strict core below crosses the runtime seam.
---@return table full source-data record with core and leaf sections
local function fullManifest()
  local fallbackRoutes = {}
  for _, terrain in ipairs({ "plain", "water", "cave" }) do
    for _, timeOfDay in ipairs({ "day", "late" }) do
      for _, battleKind in ipairs({ "wild", "trainer" }) do
        fallbackRoutes[#fallbackRoutes + 1] = {
          route = "trainer/red",
          terrain = terrain,
          timeOfDay = timeOfDay,
          battleKind = battleKind,
        }
      end
    end
  end
  local evolutionTexture = "assets/generated/battle/evolution-particles-0.g4im"
  local evolutionSourceEmitter =
    require("tests.support.BattleEncounterParticlesFixture").sets("general/grass/day")[1].emitters[1]
  local evolutionEmitters = {}
  for emitterId = 0, 12 do
    local emitter = {}
    for key, value in pairs(evolutionSourceEmitter) do
      emitter[key] = value
    end
    emitter.id = emitterId
    emitter.textureImage = evolutionTexture
    evolutionEmitters[#evolutionEmitters + 1] = emitter
  end
  local old = {
    schema = "g4-battle-presentation-v26",
    version = { id = "soulsilver", language = "en" },
    scenes = {
      { key = "general/grass/day", background = "general", terrain = "grass", time = "day" },
    },
    images = {
      ["assets/generated/battle/menu-command-1.g4im"] = { width = 256, height = 256 },
      ["assets/generated/battle/menu-frontier-layout.g4im"] = { width = 256, height = 256 },
      ["assets/generated/battle/menu-vs-recorder-layout.g4im"] = { width = 256, height = 256 },
      ["assets/generated/battle/menu-bug-contest-bug-net.g4im"] = { width = 32, height = 32 },
      ["assets/generated/battle/menu-bug-contest-sport-ball.g4im"] = { width = 32, height = 32 },
      ["assets/generated/battle/evolution-cursor-idle-0.g4im"] = { width = 256, height = 48 },
      ["assets/generated/battle/evolution-cursor-select-0.g4im"] = { width = 1, height = 1 },
      ["assets/generated/battle/evolution-cursor-select-1.g4im"] = { width = 256, height = 48 },
      ["assets/generated/battle/evolution-cursor-select-2.g4im"] = { width = 1, height = 1 },
      ["assets/generated/battle/evolution-cursor-select-3.g4im"] = { width = 256, height = 48 },
      ["assets/generated/battle/lower-chars.g4im"] = { width = 3072, height = 8 },
      ["assets/generated/battle/hud-player-chars.g4im"] = { width = 1648, height = 8 },
      ["assets/generated/battle/hud-safari-chars.g4im"] = { width = 1024, height = 8 },
      ["assets/generated/battle/hud-enemy-chars.g4im"] = { width = 1648, height = 8 },
      ["assets/generated/battle/hud-doubles-player-left-chars.g4im"] = { width = 1648, height = 8 },
      ["assets/generated/battle/hud-doubles-player-right-chars.g4im"] = { width = 1648, height = 8 },
      ["assets/generated/battle/hud-doubles-enemy-left-chars.g4im"] = { width = 1648, height = 8 },
      ["assets/generated/battle/hud-doubles-enemy-right-chars.g4im"] = { width = 1648, height = 8 },
      ["assets/generated/battle/arrow-chars.g4im"] = { width = 208, height = 8 },
      ["assets/generated/battle/cursor-chars.g4im"] = { width = 128, height = 8 },
      ["assets/generated/battle/menu-pulse-mask.g4im"] = { width = 256, height = 256 },
      ["assets/generated/battle/gauges-0-chars.g4im"] = { width = 128, height = 8 },
      ["assets/generated/battle/gauges-1-chars.g4im"] = { width = 512, height = 8 },
      ["assets/generated/battle/pokepic-shadow.g4im"] = { width = 64, height = 64 },
      ["assets/generated/battle/battle-ball-POKE_BALL-0.g4im"] = { width = 16, height = 16 },
      ["assets/generated/battle/evolution-main.g4im"] = { width = 256, height = 192 },
      ["assets/generated/battle/evolution-sub.g4im"] = { width = 256, height = 192 },
      ["assets/generated/battle/evolution-menu.g4im"] = { width = 256, height = 192 },
    },
    command = menuSection(),
    moves = menuSection(),
    target = menuSection(),
    twoOption = menuSection(),
    lower = {
      image = "assets/generated/battle/lower-chars.g4im",
      pulseMask = "assets/generated/battle/menu-pulse-mask.g4im",
      palette = { colors = { { r = 1, g = 2, b = 3 } } },
      variants = {
        general = {
          base = { colors = { { r = 1, g = 2, b = 3 } } },
          touch = { colors = { { r = 4, g = 5, b = 6 } } },
        },
      },
    },
    playerHud = hudSection("assets/generated/battle/hud-player-chars.g4im", -32),
    safariHud = safariSection("assets/generated/battle/hud-safari-chars.g4im", -32),
    enemyHud = hudSection("assets/generated/battle/hud-enemy-chars.g4im", -28),
    doublesHud = {
      playerLeft = hudSection("assets/generated/battle/hud-doubles-player-left-chars.g4im", -32),
      playerRight = hudSection("assets/generated/battle/hud-doubles-player-right-chars.g4im", -32),
      enemyLeft = hudSection("assets/generated/battle/hud-doubles-enemy-left-chars.g4im", -28),
      enemyRight = hudSection("assets/generated/battle/hud-doubles-enemy-right-chars.g4im", -28),
    },
    arrow = arrowSection("assets/generated/battle/arrow-chars.g4im"),
    cursor = spriteSection("assets/generated/battle/cursor-chars.g4im"),
    partyGauges = {
      gaugeSection("assets/generated/battle/gauges-0-chars.g4im", 16),
      gaugeSection("assets/generated/battle/gauges-1-chars.g4im", 32),
    },
    terrain = {
      type0 = terrainSection(),
      type1 = terrainSection(),
    },
    textRoles = {
      narration = { font = "data/generated/field/font/font-0.lua", palette = printerPalette(1) },
      trainerNarration = { font = "data/generated/field/font/font-0.lua", palette = printerPalette(1) },
      hud = { font = "data/generated/field/font/font-0.lua", palette = printerPalette(1) },
      menu = { font = "data/generated/field/font/font-4.lua", palette = printerPalette(7) },
      bag = { font = "data/generated/field/font/font-4.lua", palette = printerPalette(12) },
      party = { font = "data/generated/field/font/font-4.lua", palette = printerPalette(16) },
      bugContest = { font = "data/generated/field/font/font-0.lua" },
      recorderFeedback = { font = "data/generated/field/font/font-0.lua" },
    },
    audioRoles = {
      wild = "SEQ_GS_VS_NORAPOKE",
      trainer = "SEQ_GS_VS_TRAINER",
      rival = "SEQ_GS_VS_RIVAL",
      select = "SEQ_SE_DP_SELECT",
      gymLeader = "SEQ_GS_VS_GYMREADER",
      rocket = "SEQ_GS_VS_ROCKET",
      suicune = "SEQ_GS_VS_SUICUNE",
      entei = "SEQ_GS_VS_ENTEI",
      raikou = "SEQ_GS_VS_RAIKOU",
      champion = "SEQ_GS_VS_CHAMP",
      kantoWild = "SEQ_GS_VS_NORAPOKE_KANTO",
      kantoTrainer = "SEQ_GS_VS_TRAINER_KANTO",
      kantoGymLeader = "SEQ_GS_VS_GYMREADER_KANTO",
      cries = "species",
      introMusic = makeIntroMusic(),
    },
    pictureAttributes = {
      ["pokemon/CHIKORITA/form-0/male/back"] = {
        height = 0,
        animation = {
          steps = {
            { next = 0, duration = 1, xOffset = -1, auxiliary = 0 },
            { next = -1, duration = 0, xOffset = 0, auxiliary = 0 },
            { next = 0, duration = 0, xOffset = 0, auxiliary = 0 },
            { next = 0, duration = 0, xOffset = 0, auxiliary = 0 },
            { next = 0, duration = 0, xOffset = 0, auxiliary = 0 },
            { next = 0, duration = 0, xOffset = 0, auxiliary = 0 },
            { next = 0, duration = 0, xOffset = 0, auxiliary = 0 },
            { next = 0, duration = 0, xOffset = 0, auxiliary = 0 },
            { next = 0, duration = 0, xOffset = 0, auxiliary = 0 },
            { next = 0, duration = 0, xOffset = 0, auxiliary = 0 },
          },
        },
      },
    },
    resources = {
      ["synthetic-transition-palette"] = {
        kind = "palette",
        contentIdentity = string.rep("a", 40),
        format = "nitro-palette-rgb888-v1",
        geometry = { colorCount = 16 },
        path = "data/generated/battle/resources/transition/synthetic/palette.lua",
      },
      ["menu/tilemap/synthetic"] = {
        kind = "map",
        contentIdentity = string.rep("b", 40),
        format = "nitro-bg-map-v1",
        geometry = { width = 256, height = 256, entryCount = 1024 },
        path = "data/generated/battle/resources/menu/tilemap/synthetic.lua",
      },
      ["menu/layout/frontier/character"] = {
        kind = "texture",
        contentIdentity = string.rep("c", 40),
        format = "nitro-char-8bpp-v1",
        geometry = { depth = 4, tileCount = 1024 },
        path = "data/generated/battle/resources/menu/layout/frontier/character.lua",
      },
      ["menu/layout/frontier/palette"] = {
        kind = "palette",
        contentIdentity = string.rep("d", 40),
        format = "nitro-palette-rgb888-v1",
        geometry = { colorCount = 256 },
        path = "data/generated/battle/resources/menu/layout/frontier/palette.lua",
      },
      ["menu/layout/frontier/tilemap"] = {
        kind = "map",
        contentIdentity = string.rep("e", 40),
        format = "nitro-bg-map-v1",
        geometry = { width = 256, height = 256, entryCount = 1024 },
        path = "data/generated/battle/resources/menu/layout/frontier/tilemap.lua",
      },
      ["menu/layout/frontier/touch-palette"] = {
        kind = "palette",
        contentIdentity = string.rep("f", 40),
        format = "nitro-palette-rgb888-v1",
        geometry = { colorCount = 256 },
        path = "data/generated/battle/resources/menu/layout/frontier/touch-palette.lua",
      },
      ["menu/layout/bug-contest/character"] = {
        kind = "texture",
        contentIdentity = string.rep("1", 40),
        format = "nitro-char-4bpp-v1",
        geometry = { depth = 3, tileCount = 256 },
        path = "data/generated/battle/resources/menu/layout/bug-contest/character.lua",
      },
      ["menu/layout/bug-contest/palette"] = {
        kind = "palette",
        contentIdentity = string.rep("2", 40),
        format = "nitro-palette-rgb888-v1",
        geometry = { colorCount = 256 },
        path = "data/generated/battle/resources/menu/layout/bug-contest/palette.lua",
      },
      ["menu/layout/bug-contest/cell"] = {
        kind = "cell",
        contentIdentity = string.rep("3", 40),
        format = "nitro-obj-cells-v1",
        geometry = {
          cellCount = 2,
          bounds = { { x = -8, y = -8, width = 16, height = 16 }, { x = 0, y = 0, width = 16, height = 16 } },
        },
        path = "data/generated/battle/resources/menu/layout/bug-contest/cell.lua",
      },
      ["menu/layout/bug-contest/animation"] = {
        kind = "animation",
        contentIdentity = string.rep("4", 40),
        format = "nitro-obj-animation-v1",
        geometry = { animationCount = 2, frameCount = 2, durationUnit = "native-frame" },
        path = "data/generated/battle/resources/menu/layout/bug-contest/animation.lua",
      },
      ["menu/layout/vs-recorder/tilemap"] = {
        kind = "map",
        contentIdentity = string.rep("f", 40),
        format = "nitro-bg-map-v1",
        geometry = { width = 256, height = 256, entryCount = 1024 },
        path = "data/generated/battle/resources/menu/layout/vs-recorder/tilemap.lua",
      },
      ["transition/particle/synthetic"] = {
        kind = "particle",
        contentIdentity = string.rep("5", 40),
        format = "spl-emitter-set-v1",
        geometry = { emitterCount = 1, textureCount = 2 },
        path = "data/generated/battle/resources/transition/particle/synthetic.lua",
      },
      ["message-bank/script-controller"] = {
        kind = "message",
        contentIdentity = string.rep("6", 40),
        format = "hgss-message-bank-tokens-v1",
        geometry = { recordCount = 1200, tokenCount = 2400 },
        path = "data/generated/battle/resources/message/script-controller.lua",
      },
      ["trainer-message-index/offsets"] = {
        kind = "message",
        contentIdentity = string.rep("7", 40),
        format = "hgss-trainer-message-offsets-v1",
        geometry = { recordCount = 2 },
        path = "data/generated/battle/resources/message/trainer-index-offsets.lua",
      },
      ["trainer-message-index/pairs"] = {
        kind = "message",
        contentIdentity = string.rep("8", 40),
        format = "hgss-trainer-message-pairs-v1",
        geometry = { recordCount = 2 },
        path = "data/generated/battle/resources/message/trainer-index-pairs.lua",
      },
    },
    coverage = {
      command = {
        kind = "menu-route",
        route = "command",
        closureIdentity = string.rep("c", 40),
        resources = {},
        operations = { "menu-route" },
        messageEntries = {},
        messageRoutes = {},
        fontRoles = { "menu" },
        assetRoles = {},
        assetBindings = {},
        requiredContext = { "main" },
      },
      ["battle/script-message"] = {
        kind = "message-route",
        route = "battle/script-message",
        closureIdentity = string.rep("d", 40),
        resources = { "message-bank/script-controller" },
        operations = { "message-route" },
        messageRoutes = { "battle/message-template" },
        programContext = scriptMessageProgramContext(),
      },
      ["battle/message-template"] = {
        kind = "message-route",
        route = "battle/message-template",
        closureIdentity = string.rep("9", 40),
        resources = { "message-bank/script-controller" },
        operations = { "message-route" },
      },
      ["battle/trainer-pair-speech"] = {
        kind = "message-route",
        route = "battle/trainer-pair-speech",
        closureIdentity = string.rep("e", 40),
        resources = { "message-bank/script-controller", "trainer-message-index/offsets", "trainer-message-index/pairs" },
        operations = { "message-route" },
      },
      ["transition/trainer/red"] = {
        kind = "transition-route",
        route = "trainer/red",
        closureIdentity = string.rep("b", 40),
        resources = { "menu/layout/bug-contest/palette" },
        operations = { "red-trainer-transition" },
      },
    },
  }
  old.images["assets/generated/battle/trainer-front-YOUNGSTER.g4im"] = { width = 80, height = 80 }
  old.images["assets/generated/battle/trainer-front-LEADER_FALKNER.g4im"] = { width = 80, height = 80 }
  old.images["assets/generated/battle/trainer-back-PKMN_TRAINER_ETHAN.g4im"] = { width = 80, height = 80 }
  old.images["assets/generated/battle/trainer-back-PKMN_TRAINER_LYRA.g4im"] = { width = 80, height = 80 }
  old.images["assets/generated/battle/bag-page-1.g4im"] = { width = 256, height = 192 }
  old.images["assets/generated/battle/bag-page-2.g4im"] = { width = 256, height = 192 }
  old.images["assets/generated/battle/bag-page-3.g4im"] = { width = 256, height = 192 }
  old.images["assets/generated/battle/bag-button-4-3-5.g4im"] = { width = 208, height = 40 }
  for _, slug in ipairs({
    "party-list",
    "mon-menu",
    "summary",
    "check-moves",
    "move-detail",
    "restore-pp",
    "learn-move",
    "forget-move",
    "learn-move-contest",
    "forget-move-contest",
  }) do
    old.images["assets/generated/battle/party-page-" .. slug .. "-1.g4im"] = { width = 256, height = 192 }
    old.images["assets/generated/battle/party-page-" .. slug .. "-2.g4im"] = { width = 256, height = 192 }
  end
  for level = 0, 8 do
    old.images["assets/generated/battle/party-exp-" .. tostring(level) .. ".g4im"] = { width = 8, height = 8 }
  end
  old.images["assets/generated/battle/battle-finger.g4im"] = { width = 16, height = 16 }
  for _, record in pairs(safariProjectilesSection()) do
    for _, clip in pairs({ flight = record.flight, landed = record.landed }) do
      for _, frame in ipairs(clip.frames) do
        old.images[frame.image] = { width = frame.width, height = frame.height }
      end
    end
  end
  for _, corner in ipairs({ "tl", "tr", "bl", "br" }) do
    old.images["assets/generated/battle/battle-cursor-" .. corner .. ".g4im"] = { width = 16, height = 16 }
  end
  local function addSubObjSourceIndices(section)
    local image = assert(old.images[section.image], "source-indexed HUD images are inventoried")
    section.sourceIndices = {
      path = section.image:gsub("%.g4im$", "-source-index.rgba8"),
      format = "source-index-rgba8",
      plane = "subObj",
      width = image.width,
      height = image.height,
    }
  end
  addSubObjSourceIndices(old.arrow)
  addSubObjSourceIndices(old.cursor)
  for _, gauge in ipairs(old.partyGauges) do
    addSubObjSourceIndices(gauge)
  end
  local mainObjPaletteWords = {}
  for index = 1, 16 do
    mainObjPaletteWords[index] = index - 1
  end
  local function addMainObjSourceIndices(section)
    local image = assert(old.images[section.image], "source-indexed HUD images are inventoried")
    section.sourceIndices = {
      path = section.image:gsub("%.g4im$", "-main-obj-source-index.rgba8"),
      format = "source-index-rgba8",
      plane = "mainObj",
      width = image.width,
      height = image.height,
    }
    section.paletteSource = { firstSlot = 0, words = mainObjPaletteWords }
  end
  addMainObjSourceIndices(old.playerHud)
  addMainObjSourceIndices(old.enemyHud)
  for _, section in pairs(old.doublesHud) do
    addMainObjSourceIndices(section)
  end
  local function addTrainerSourceData(entry, selector)
    local trainerPaletteWords = {}
    local bankCount = selector == "front:CASTLE_VALET" and 2 or 1
    for index = 1, bankCount * 16 do
      trainerPaletteWords[index] = (index - 1) % 16
    end
    entry.paletteSource = {
      words = trainerPaletteWords,
    }
    local function addFrameSourceIndices(frame)
      local image = assert(old.images[frame.image], "trainer frame images are inventoried")
      local variants = {}
      local slots = selector:match("^front:") and { 96, 112, 128, 144, 160, 176 } or { 48, 64, 80, 96, 112 }
      for _, firstSlot in ipairs(slots) do
        local slotKey = "slot:" .. tostring(firstSlot)
        variants[slotKey] = {
          path = frame.image:gsub(
            "%.g4im$",
            "-" .. selector:gsub("[^%w]+", "-") .. "-" .. slotKey:gsub(":", "-") .. ".rgba8"
          ),
          firstSlot = firstSlot,
        }
      end
      frame.sourceIndices = {
        format = "source-index-rgba8",
        plane = "mainObj",
        width = image.width,
        height = image.height,
        variants = variants,
      }
    end
    for _, frame in ipairs(entry.animation.frames) do
      addFrameSourceIndices(frame)
    end
    for _, sequence in ipairs(entry.animation.sequences) do
      for _, frame in ipairs(sequence.frames) do
        addFrameSourceIndices(frame)
      end
    end
  end
  local pictureSelectors = { exemplar = "pokemon/CHIKORITA/form-0/male/back" }
  local pictureAttribute = old.pictureAttributes["pokemon/CHIKORITA/form-0/male/back"]
  for _, species in ipairs({
    "CHIKORITA",
    "EEVEE",
    "TOTODILE",
    "PICHU",
    "NINCADA",
    "NINJASK",
    "SHEDINJA",
    "SENTRET",
    "FURRET",
  }) do
    for _, gender in ipairs({ "male", "female" }) do
      for _, facing in ipairs({ "front", "back" }) do
        local key = "pokemon/" .. species .. "/form-0/" .. gender .. "/" .. facing
        local record = {
          height = pictureAttribute.height,
          animation = pictureAttribute.animation,
        }
        if facing == "front" then
          record.shadow = { height = 0, xOffset = 0, size = 0 }
        end
        old.pictureAttributes[key] = record
        pictureSelectors[key] = {
          species = species,
          form = 0,
          gender = gender,
          facing = facing,
          attributes = key,
        }
      end
    end
  end
  local manifest = {
    schema = old.schema,
    version = old.version,
    catalogIdentity = "synthetic-catalog",
    verified = true,
    scenes = old.scenes,
    battlefield = {
      slots = {
        {
          sideType = 0,
          settledX = 64,
          settledY = 112,
          entryX = 336,
          entryY = 112,
          depth = -512,
          hudX = 192,
          hudY = 116,
          hudPriority = 23,
          hudBgPriority = 0,
        },
        {
          sideType = 1,
          settledX = 192,
          settledY = 50,
          entryX = -80,
          entryY = 50,
          depth = -640,
          hudX = 58,
          hudY = 36,
          hudPriority = 24,
          hudBgPriority = 0,
        },
        {
          sideType = 2,
          settledX = 40,
          settledY = 112,
          entryX = 316,
          entryY = 112,
          depth = -512,
          hudX = 192,
          hudY = 103,
          hudPriority = 28,
          hudBgPriority = 0,
        },
        {
          sideType = 4,
          settledX = 80,
          settledY = 120,
          entryX = 356,
          entryY = 120,
          depth = 0,
          hudX = 198,
          hudY = 132,
          hudPriority = 26,
          hudBgPriority = 0,
        },
        {
          sideType = 3,
          settledX = 216,
          settledY = 50,
          entryX = -60,
          entryY = 50,
          depth = -100,
          hudX = 64,
          hudY = 16,
          hudPriority = 25,
          hudBgPriority = 0,
        },
        {
          sideType = 5,
          settledX = 176,
          settledY = 42,
          entryX = -100,
          entryY = 42,
          depth = -640,
          hudX = 58,
          hudY = 45,
          hudPriority = 27,
          hudBgPriority = 0,
        },
      },
    },
    layouts = { scene = { canvas = { width = 512, height = 256 } } },
    safariProjectiles = safariProjectilesSection(),
    hud = {
      player = old.playerHud,
      safari = old.safariHud,
      enemy = old.enemyHud,
      doubles = old.doublesHud,
      arrow = old.arrow,
      cursor = (function()
        local cursor = old.cursor
        cursor.animations = {
          cursor.animation,
          cursor.animation,
          cursor.animation,
          cursor.animation,
        }
        return cursor
      end)(),
      partyGauges = old.partyGauges,
      terrain = old.terrain,
      patchSpans = require("romdump.src.config.BattlePresentationSources").HUD_PATCH_SPANS,
      roles = { health = "player-and-enemy" },
      selectors = { single = "player", double = "doubles" },
    },
    pictures = {
      attributes = old.pictureAttributes,
      selectors = pictureSelectors,
      motion = {
        species = {
          ["EEVEE/front"] = { program = 0, delay = 0, cryDelay = 0, totalTicks = 1 },
        },
        programs = {
          [0] = {
            samples = {
              {
                durationTicks = 1,
                dx = 0,
                dy = 0,
                scaleX = 1,
                scaleY = 1,
                rotationTurns = 0,
                visible = true,
              },
            },
          },
        },
      },
      shadow = {
        image = "assets/generated/battle/pokepic-shadow.g4im",
        width = 64,
        height = 64,
        regions = {
          { size = 0, x = 0, y = 0, width = 64, height = 16 },
          { size = 1, x = 0, y = 16, width = 64, height = 16 },
          { size = 2, x = 0, y = 32, width = 64, height = 16 },
          { size = 3, x = 0, y = 48, width = 64, height = 16 },
        },
      },
    },
    trainerPictures = {
      entries = {
        ["front:YOUNGSTER"] = {
          drawableKey = "trainer:front:YOUNGSTER",
          image = "assets/generated/battle/trainer-front-YOUNGSTER.g4im",
          width = 80,
          height = 80,
          rasterOffset = { x = -40, y = -40 },
          animation = trainerAnimation("front:YOUNGSTER", "assets/generated/battle/trainer-front-YOUNGSTER.g4im", {
            x = -40,
            y = -40,
          }),
        },
        ["front:LEADER_FALKNER"] = {
          drawableKey = "trainer:front:LEADER_FALKNER",
          image = "assets/generated/battle/trainer-front-LEADER_FALKNER.g4im",
          width = 80,
          height = 80,
          rasterOffset = { x = -40, y = -40 },
          animation = trainerAnimation(
            "front:LEADER_FALKNER",
            "assets/generated/battle/trainer-front-LEADER_FALKNER.g4im",
            {
              x = -40,
              y = -40,
            }
          ),
        },
        ["back:PKMN_TRAINER_ETHAN"] = {
          drawableKey = "trainer:back:PKMN_TRAINER_ETHAN",
          image = "assets/generated/battle/trainer-back-PKMN_TRAINER_ETHAN.g4im",
          width = 80,
          height = 80,
          rasterOffset = { x = -40, y = -40 },
          animation = trainerAnimation(
            "back:PKMN_TRAINER_ETHAN",
            "assets/generated/battle/trainer-back-PKMN_TRAINER_ETHAN.g4im",
            { x = -40, y = -40 }
          ),
          throwOffsets = {
            { x = 0, y = 128 },
            { x = -34, y = 4 },
            { x = -28, y = -11 },
            { x = 50, y = -12 },
            { x = 32767, y = 32767 },
            { x = 32767, y = 32767 },
          },
        },
        ["back:PKMN_TRAINER_LYRA"] = {
          drawableKey = "trainer:back:PKMN_TRAINER_LYRA",
          image = "assets/generated/battle/trainer-back-PKMN_TRAINER_LYRA.g4im",
          width = 80,
          height = 80,
          rasterOffset = { x = -40, y = -40 },
          animation = trainerAnimation(
            "back:PKMN_TRAINER_LYRA",
            "assets/generated/battle/trainer-back-PKMN_TRAINER_LYRA.g4im",
            { x = -40, y = -40 }
          ),
          throwOffsets = {
            { x = 0, y = 128 },
            { x = -34, y = 4 },
            { x = -28, y = -11 },
            { x = 50, y = -12 },
            { x = 32767, y = 32767 },
            { x = 32767, y = 32767 },
          },
        },
      },
    },
    battleBalls = {
      entries = {
        ["ball:POKE_BALL"] = {
          fadeColor = 0x7ADF,
          frames = {
            {
              drawableKey = "battle-ball:POKE_BALL:0",
              image = "assets/generated/battle/battle-ball-POKE_BALL-0.g4im",
              width = 16,
              height = 16,
              durationTicks = 2,
            },
          },
          -- The ball's source opening animation (NANR sequence 1): the
          -- closed cell, the open cell, then the 32x32 burst cell.
          opening = {
            playMode = "forward",
            loopStartFrameIdx = 0,
            frames = {
              {
                drawableKey = "battle-ball-open:POKE_BALL:0",
                image = "assets/generated/battle/balls/POKE_BALL-open-0.g4im",
                width = 16,
                height = 16,
                durationTicks = 10,
              },
              {
                drawableKey = "battle-ball-open:POKE_BALL:1",
                image = "assets/generated/battle/balls/POKE_BALL-open-1.g4im",
                width = 16,
                height = 16,
                durationTicks = 10,
              },
              {
                drawableKey = "battle-ball-open:POKE_BALL:2",
                image = "assets/generated/battle/balls/POKE_BALL-open-2.g4im",
                width = 32,
                height = 32,
                durationTicks = 50,
              },
            },
          },
        },
        -- Capture balls thrown from the bag stage as explicit leaf
        -- entries; fixture leaves stage no particle sets, so the
        -- particle owner keeps the contract's valid no-effect semantics
        -- for these rigs while production stages the full sets.
        ["ball:MASTER_BALL"] = {
          fadeColor = 0x7ADF,
          frames = {
            {
              drawableKey = "battle-ball:MASTER_BALL:0",
              image = "assets/generated/battle/battle-ball-MASTER_BALL-0.g4im",
              width = 16,
              height = 16,
              durationTicks = 2,
            },
          },
          opening = {
            playMode = "forward",
            loopStartFrameIdx = 0,
            frames = {
              {
                drawableKey = "battle-ball-open:MASTER_BALL:0",
                image = "assets/generated/battle/balls/MASTER_BALL-open-0.g4im",
                width = 16,
                height = 16,
                durationTicks = 10,
              },
              {
                drawableKey = "battle-ball-open:MASTER_BALL:1",
                image = "assets/generated/battle/balls/MASTER_BALL-open-1.g4im",
                width = 16,
                height = 16,
                durationTicks = 10,
              },
              {
                drawableKey = "battle-ball-open:MASTER_BALL:2",
                image = "assets/generated/battle/balls/MASTER_BALL-open-2.g4im",
                width = 32,
                height = 32,
                durationTicks = 50,
              },
            },
          },
        },
        ["ball:SPORT_BALL"] = {
          fadeColor = 0x7ADF,
          frames = {
            {
              drawableKey = "battle-ball:SPORT_BALL:0",
              image = "assets/generated/battle/battle-ball-SPORT_BALL-0.g4im",
              width = 16,
              height = 16,
              durationTicks = 2,
            },
          },
          opening = {
            playMode = "forward",
            loopStartFrameIdx = 0,
            frames = {
              {
                drawableKey = "battle-ball-open:SPORT_BALL:0",
                image = "assets/generated/battle/balls/SPORT_BALL-open-0.g4im",
                width = 16,
                height = 16,
                durationTicks = 10,
              },
              {
                drawableKey = "battle-ball-open:SPORT_BALL:1",
                image = "assets/generated/battle/balls/SPORT_BALL-open-1.g4im",
                width = 16,
                height = 16,
                durationTicks = 10,
              },
              {
                drawableKey = "battle-ball-open:SPORT_BALL:2",
                image = "assets/generated/battle/balls/SPORT_BALL-open-2.g4im",
                width = 32,
                height = 32,
                durationTicks = 50,
              },
            },
          },
        },
      },
    },
    evolutionParticles = {
      emitters = evolutionEmitters,
      textures = {
        {
          id = 0,
          format = 7,
          width = 32,
          height = 32,
          image = evolutionTexture,
          sampler = { minFilter = "nearest", magFilter = "nearest", wrapX = "clamp", wrapY = "clamp" },
          alphaUsage = { hasZero = false, hasPartial = false, hasOpaque = true },
        },
      },
    },
    evolutionGraphics = {
      main = { image = "assets/generated/battle/evolution-main.g4im", width = 256, height = 192 },
      sub = { image = "assets/generated/battle/evolution-sub.g4im", width = 256, height = 192 },
      menu = { image = "assets/generated/battle/evolution-menu.g4im", width = 256, height = 192 },
      menuTextPalette = printerPalette(1),
      cursor = {
        animations = {
          idle = {
            playMode = "forward_loop",
            loopStartFrameIdx = 0,
            frames = {
              {
                drawableKey = "battle:evolution-cursor:idle:0",
                image = "assets/generated/battle/evolution-cursor-idle-0.g4im",
                width = 256,
                height = 48,
                rasterOffset = { x = -128, y = -24 },
                durationTicks = 4,
                sourceFrame = 0,
                userAttr = 0,
              },
            },
          },
          select = {
            playMode = "forward",
            loopStartFrameIdx = 0,
            frames = {
              {
                drawableKey = "battle:evolution-cursor:select:0",
                image = "assets/generated/battle/evolution-cursor-select-0.g4im",
                width = 1,
                height = 1,
                rasterOffset = { x = 0, y = 0 },
                durationTicks = 4,
                sourceFrame = 0,
                userAttr = 0,
              },
              {
                drawableKey = "battle:evolution-cursor:select:1",
                image = "assets/generated/battle/evolution-cursor-select-1.g4im",
                width = 256,
                height = 48,
                rasterOffset = { x = -128, y = -24 },
                durationTicks = 4,
                sourceFrame = 1,
                userAttr = 0,
              },
              {
                drawableKey = "battle:evolution-cursor:select:2",
                image = "assets/generated/battle/evolution-cursor-select-2.g4im",
                width = 1,
                height = 1,
                rasterOffset = { x = 0, y = 0 },
                durationTicks = 4,
                sourceFrame = 2,
                userAttr = 0,
              },
              {
                drawableKey = "battle:evolution-cursor:select:3",
                image = "assets/generated/battle/evolution-cursor-select-3.g4im",
                width = 256,
                height = 48,
                rasterOffset = { x = -128, y = -24 },
                durationTicks = 2,
                sourceFrame = 3,
                userAttr = 0,
              },
            },
          },
        },
      },
    },
    menus = {
      images = old.images,
      layouts = {
        frontier = {
          image = "assets/generated/battle/menu-frontier-layout.g4im",
          character = "menu/layout/frontier/character",
          palette = "menu/layout/frontier/palette",
          tilemap = "menu/layout/frontier/tilemap",
          touchPalette = "menu/layout/frontier/touch-palette",
        },
        vsRecorder = {
          image = "assets/generated/battle/menu-vs-recorder-layout.g4im",
          tilemap = "menu/layout/vs-recorder/tilemap",
        },
        bugContest = {
          character = "menu/layout/bug-contest/character",
          palette = "menu/layout/bug-contest/palette",
          cell = "menu/layout/bug-contest/cell",
          animation = "menu/layout/bug-contest/animation",
          sprites = {
            sportBall = {
              x = 208,
              y = 16,
              palette = 5,
              animation = 0,
              image = "assets/generated/battle/menu-bug-contest-sport-ball.g4im",
              width = 32,
              height = 32,
              offset = { x = -16, y = -16 },
            },
            bugNet = {
              x = 88,
              y = 8,
              palette = 4,
              animation = 1,
              image = "assets/generated/battle/menu-bug-contest-bug-net.g4im",
              width = 32,
              height = 32,
              offset = { x = -16, y = -14 },
            },
          },
        },
      },
      routes = {
        command = {
          screenGroup = "command",
          textSet = "main",
          messageEntries = {},
          messageRoutes = {},
          fontRoles = { "menu" },
          assetRoles = {},
          assetBindings = {},
          requiredContext = { "main" },
          resources = {},
        },
        ["menu/yes-no"] = {
          screenGroup = "two-option",
          textSet = "yes-no",
          messageEntries = { "label/yes", "label/no" },
          messageRoutes = {},
          fontRoles = { "menu" },
          assetRoles = {},
          assetBindings = {},
          requiredContext = {},
          resources = {},
        },
        ["menu/keep-forget"] = {
          screenGroup = "two-option",
          textSet = "keep-forget",
          messageEntries = { "label/keep-move", "label/forget-move" },
          messageRoutes = {},
          fontRoles = { "menu" },
          assetRoles = {},
          assetBindings = {},
          requiredContext = {},
          resources = {},
        },
        ["menu/switch-or-flee"] = {
          screenGroup = "two-option",
          textSet = "switch-or-flee",
          messageEntries = { "label/switch", "label/use-next-mon", "label/flee" },
          messageRoutes = {},
          fontRoles = { "menu" },
          assetRoles = {},
          assetBindings = {},
          requiredContext = {},
          resources = {},
        },
        ["menu/switch-or-keep"] = {
          screenGroup = "two-option",
          textSet = "switch-or-keep",
          messageEntries = { "label/switch", "label/keep-battling-switch" },
          messageRoutes = {},
          fontRoles = { "menu" },
          assetRoles = {},
          assetBindings = {},
          requiredContext = {},
          resources = {},
        },
      },
      command = old.command,
      moves = old.moves,
      target = old.target,
      twoOption = old.twoOption,
      lower = old.lower,
      roles = { command = "command" },
      selectors = { command = "command" },
      runtimeContexts = {
        bugContest = { inputs = { "caughtPokemonSpecies" }, assetRoles = { "pokemonIcon" } },
        targetSelection = { inputs = { "selectedTarget" }, assetRoles = { "pokemonIcon" } },
        moveSelection = { inputs = { "moveIds" }, assetRoles = { "moveTypeIcon" } },
        frontierLayout = { inputs = { "frontierBattle" }, assetRoles = { "frontierMenuLayout" } },
      },
      contexts = {
        main = {
          inputs = {
            mode = { type = "enum", values = { "standard", "safari", "pal-park", "bug-contest" } },
            cancelRun = { type = "boolean" },
            frontier = { type = "boolean" },
          },
          modes = { "standard", "safari", "pal-park", "bug-contest" },
        },
        bugContest = {
          caughtPokemon = {
            optional = true,
            fields = {
              species = "species",
              form = "form",
              gender = { type = "enum", values = { "male", "female", "genderless" } },
              level = "integer",
            },
            absentSpecies = "species/none",
          },
          remainingSafariBalls = "integer",
          sprites = "bugContest",
        },
        frontier = { input = "frontierBattle", overrides = "frontier" },
        moveSelection = {
          slotCount = 4,
          slots = {
            move = "move",
            currentPP = "integer",
            maximumPP = "integer",
            derived = { moveName = "move-name", moveType = "move-type", typeIcon = "move-type-icon" },
            emptyMove = "move/none",
          },
        },
        targetSelection = {
          slotCount = 4,
          order = "targetOrder",
          hitMask = "targetHitMask",
          visibility = { candidateFlag = "hide", requiredValue = true, hitRequired = true },
          candidate = {
            battler = "battler",
            gender = "gender",
            selectedPartyMon = "party-index",
            hp = "integer",
            maximumHP = "integer",
            status = "battle-status",
            nickname = "box-mon-nickname",
            species = "species",
            form = "form",
          },
          iconAssetRoles = { "pokemonIcon", "battleCondition" },
        },
        vsRecorder = {
          inputs = { playbackStatus = { type = "enum", values = { "paused", "corrupted" } } },
          screenRole = "vsRecorder",
          stopMessage = "label/recorder-stop",
          feedbackRoute = "menu/vs-recorder-feedback",
        },
      },
      modeRules = {
        standard = {
          labels = { fight = "label/fight", bag = "label/bag", pokemon = "label/pokemon" },
          dynamicFields = {},
        },
        safari = {
          labels = { fight = "label/safari-ball", bag = "label/safari-bait", pokemon = "label/safari-mud" },
          dynamicFields = {},
        },
        ["pal-park"] = {
          labels = { fight = "label/pal-park-ball", bag = "label/safari-bait", pokemon = "label/safari-mud" },
          dynamicFields = {},
        },
        ["bug-contest"] = {
          labels = { fight = "label/fight", bag = "label/bug-contest-ball", pokemon = "label/pokemon" },
          dynamicFields = { "caughtPokemonGender", "caughtPokemonLevel", "remainingBalls" },
        },
      },
      runLabelSelector = { cancel = "label/cancel", ordinary = "label/run" },
    },
    bag = {
      pages = {
        {
          image = "assets/generated/battle/bag-page-1.g4im",
          x = 0,
          y = 0,
          width = 256,
          height = 192,
        },
        {
          image = "assets/generated/battle/bag-page-2.g4im",
          x = 256,
          y = 0,
          width = 256,
          height = 192,
        },
        {
          image = "assets/generated/battle/bag-page-3.g4im",
          x = 0,
          y = 256,
          width = 256,
          height = 192,
        },
      },
      windows = {
        message = { { bgId = 0, left = 0, top = 0, width = 1, height = 1, palette = 0, baseTile = 0 } },
        useItem = {
          { bgId = 0, left = 0, top = 0, width = 1, height = 1, palette = 0, baseTile = 0 },
          { bgId = 0, left = 0, top = 0, width = 1, height = 1, palette = 0, baseTile = 0 },
          { bgId = 0, left = 0, top = 0, width = 1, height = 1, palette = 0, baseTile = 0 },
          { bgId = 0, left = 0, top = 0, width = 1, height = 1, palette = 0, baseTile = 0 },
        },
        pocketMenu = {
          { bgId = 0, left = 0, top = 0, width = 1, height = 1, palette = 0, baseTile = 0 },
          { bgId = 0, left = 0, top = 0, width = 1, height = 1, palette = 0, baseTile = 0 },
          { bgId = 0, left = 0, top = 0, width = 1, height = 1, palette = 0, baseTile = 0 },
          { bgId = 0, left = 0, top = 0, width = 1, height = 1, palette = 0, baseTile = 0 },
          { bgId = 0, left = 0, top = 0, width = 1, height = 1, palette = 0, baseTile = 0 },
        },
        itemList = (function()
          local windows = {}
          for _ = 1, 26 do
            windows[#windows + 1] = { bgId = 0, left = 0, top = 0, width = 1, height = 1, palette = 0, baseTile = 0 }
          end
          return windows
        end)(),
      },
      hitboxes = {
        pocketMenu = {
          { top = 8, bottom = 79, left = 0, right = 127 },
          { top = 80, bottom = 151, left = 0, right = 127 },
          { top = 8, bottom = 79, left = 128, right = 255 },
          { top = 80, bottom = 151, left = 128, right = 255 },
          { top = 152, bottom = 191, left = 0, right = 207 },
          { top = 152, bottom = 191, left = 216, right = 255 },
        },
        itemList = {
          { top = 8, bottom = 55, left = 0, right = 127 },
          { top = 8, bottom = 55, left = 128, right = 255 },
          { top = 56, bottom = 103, left = 0, right = 127 },
          { top = 56, bottom = 103, left = 128, right = 255 },
          { top = 104, bottom = 151, left = 0, right = 127 },
          { top = 104, bottom = 151, left = 128, right = 255 },
          { top = 152, bottom = 191, left = 216, right = 255 },
          { top = 152, bottom = 191, left = 0, right = 39 },
          { top = 152, bottom = 191, left = 40, right = 79 },
        },
        useItem = {
          { top = 152, bottom = 191, left = 0, right = 207 },
          { top = 152, bottom = 191, left = 216, right = 255 },
        },
      },
      entryIds = {
        name = { 9 },
        quantity = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 },
      },
      icons = {
        list = {
          { x = 44, y = 45 },
          { x = 172, y = 45 },
          { x = 44, y = 93 },
          { x = 172, y = 93 },
          { x = 44, y = 141 },
          { x = 172, y = 141 },
        },
        lastUsed = { x = 24, y = 178 },
        useItem = { x = 40, y = 44 },
      },
      tutorialFinger = {
        { x = 192, y = 24 },
        { x = 64, y = 16 },
        { x = 104, y = 152 },
      },
      finger = {
        image = "assets/generated/battle/battle-finger.g4im",
        width = 16,
        height = 16,
      },
      cursor = {
        tl = {
          image = "assets/generated/battle/battle-cursor-tl.g4im",
          width = 16,
          height = 16,
          frames = {
            { duration = 6, x = 0, y = 0 },
            { duration = 6, x = -1, y = -1 },
          },
        },
        tr = {
          image = "assets/generated/battle/battle-cursor-tr.g4im",
          width = 16,
          height = 16,
          frames = {
            { duration = 6, x = 0, y = 0 },
            { duration = 6, x = -1, y = -1 },
          },
        },
        bl = {
          image = "assets/generated/battle/battle-cursor-bl.g4im",
          width = 16,
          height = 16,
          frames = {
            { duration = 6, x = 0, y = 0 },
            { duration = 6, x = -1, y = -1 },
          },
        },
        br = {
          image = "assets/generated/battle/battle-cursor-br.g4im",
          width = 16,
          height = 16,
          frames = {
            { duration = 6, x = 0, y = 0 },
            { duration = 6, x = -1, y = -1 },
          },
        },
      },
      -- The disabled last-used face the pocket menu shows without a
      -- last-used item (GetButtonPalette: frame 3 always bank 5).
      buttons = {
        { button = 4, frame = 3, bank = 5, image = "assets/generated/battle/bag-button-4-3-5.g4im" },
      },
    },
    party = (function()
      local pages = {}
      for _, slug in ipairs({
        "party-list",
        "mon-menu",
        "summary",
        "check-moves",
        "move-detail",
        "restore-pp",
        "learn-move",
        "forget-move",
        "learn-move-contest",
        "forget-move-contest",
      }) do
        pages[#pages + 1] = {
          key = "party:page/" .. slug,
          layers = {
            {
              image = "assets/generated/battle/party-page-" .. slug .. "-1.g4im",
              x = 0,
              y = 0,
              width = 256,
              height = 192,
            },
            {
              image = "assets/generated/battle/party-page-" .. slug .. "-2.g4im",
              x = 0,
              y = 0,
              width = 256,
              height = 192,
            },
          },
        }
      end
      local function windows(count)
        local rows = {}
        for _ = 1, count do
          rows[#rows + 1] = { bg = 0, left = 0, top = 0, width = 1, height = 1, palette = 0, baseTile = 0 }
        end
        return rows
      end
      local function boxes(count)
        local rows = {}
        for _ = 1, count do
          rows[#rows + 1] = {
            top = 0,
            bottom = 1,
            left = 0,
            right = 1,
          }
        end
        return rows
      end
      -- Retail battle learn/forget touchscreen hitboxes in Handle input
      -- order (battle_party_menu.c sBattlePartyLearnMoveHitboxes and
      -- sBattlePartyForgetMoveHitboxes, without the shared cancel rect):
      -- coordinate taps in screen tests must resolve through true
      -- geometry instead of the degenerate placeholders above.
      local function learnBoxes()
        return {
          { top = 48, bottom = 95, left = 0, right = 127 },
          { top = 48, bottom = 95, left = 128, right = 255 },
          { top = 96, bottom = 143, left = 0, right = 127 },
          { top = 96, bottom = 143, left = 128, right = 255 },
          { top = 144, bottom = 191, left = 64, right = 191 },
          { top = 0, bottom = 39, left = 184, right = 255 },
        }
      end
      local function forgetBoxes()
        return {
          { top = 152, bottom = 191, left = 0, right = 207 },
          { top = 0, bottom = 39, left = 184, right = 255 },
        }
      end
      local function cursors(count)
        local rows = {}
        for _ = 1, count do
          rows[#rows + 1] = {
            left = 0,
            top = 0,
            right = 1,
            bottom = 1,
            up = 0,
            down = 0,
            leftNeighbor = 0,
            rightNeighbor = 0,
          }
        end
        return rows
      end
      -- Retail battle learn/forget d-pad cursor boxes in page order
      -- (gBattlePartyPage6CursorBoxes and gBattlePartyPage7CursorBoxes):
      -- keyboard walks in screen tests must resolve through true
      -- geometry instead of the degenerate placeholders above.
      local function learnCursors()
        return {
          { left = 8, top = 56, right = 120, bottom = 88, up = 5, down = 2, leftNeighbor = 0, rightNeighbor = 1 },
          { left = 136, top = 56, right = 248, bottom = 88, up = 5, down = 3, leftNeighbor = 0, rightNeighbor = 1 },
          { left = 8, top = 104, right = 120, bottom = 136, up = 0, down = 4, leftNeighbor = 2, rightNeighbor = 3 },
          { left = 136, top = 104, right = 248, bottom = 136, up = 1, down = 6, leftNeighbor = 2, rightNeighbor = 3 },
          { left = 72, top = 152, right = 184, bottom = 184, up = 2, down = 4, leftNeighbor = 4, rightNeighbor = 6 },
          { left = 192, top = 8, right = 248, bottom = 24, up = 5, down = 129, leftNeighbor = 0, rightNeighbor = 5 },
          { left = 224, top = 160, right = 248, bottom = 184, up = 3, down = 6, leftNeighbor = 4, rightNeighbor = 6 },
        }
      end
      local function forgetCursors()
        return {
          { left = 8, top = 160, right = 200, bottom = 184, up = 1, down = 0, leftNeighbor = 0, rightNeighbor = 2 },
          { left = 192, top = 8, right = 248, bottom = 24, up = 1, down = 130, leftNeighbor = 0, rightNeighbor = 1 },
          { left = 224, top = 160, right = 248, bottom = 184, up = 1, down = 2, leftNeighbor = 0, rightNeighbor = 2 },
        }
      end
      local function spots(count)
        local rows = {}
        for _ = 1, count do
          rows[#rows + 1] = { x = 0, y = 0 }
        end
        return rows
      end
      local rects = {}
      for _ = 1, 34 do
        rects[#rects + 1] = { x = 0, y = 0, w = 1, h = 1 }
      end
      local expTiles = {}
      for level = 0, 8 do
        expTiles[#expTiles + 1] = {
          level = level,
          image = "assets/generated/battle/party-exp-" .. tostring(level) .. ".g4im",
        }
      end
      return {
        pages = pages,
        windows = {
          base = windows(2),
          partyList = windows(6),
          monMenu = windows(4),
          summary = windows(35),
          checkMoves = windows(11),
          moveDetail = windows(17),
          restorePP = windows(5),
          learnMove = windows(6),
          forgetMove = windows(12),
          contestForgetMove = windows(7),
        },
        hitboxes = {
          partyList = boxes(6),
          monMenu = boxes(3),
          summary = boxes(3),
          checkMoves = boxes(7),
          moveDetail = boxes(4),
          restorePP = boxes(4),
          learnMove = learnBoxes(),
          forgetMove = forgetBoxes(),
        },
        buttonRects = rects,
        cursorBoxes = {
          partyList = cursors(7),
          monMenu = cursors(4),
          summary = cursors(4),
          checkMoves = cursors(8),
          moveDetail = cursors(5),
          restorePP = cursors(5),
          learnMove = learnCursors(),
          forgetMove = forgetCursors(),
          learnMoveContest = learnCursors(),
          forgetMoveContest = forgetCursors(),
        },
        spritePositions = {
          listIcons = spots(6),
          listStatusIcons = spots(6),
          summaryTypes = spots(2),
          checkMovesTypes = spots(2),
          checkMovesMoves = spots(4),
          moveDetailTypes = spots(2),
          learnMoveTypes = spots(2),
          learnMoveMoves = spots(5),
          forgetMoveTypes = spots(2),
          fixed = {
            monIcon = { x = 0, y = 0 },
            statusIcon = { x = 0, y = 0 },
            monMenuIcon = { x = 0, y = 0 },
            summaryHeldItem = { x = 0, y = 0 },
            moveDetailMoveIcon = { x = 0, y = 0 },
            contestMoveIcon = { x = 0, y = 0 },
            categoryIcon = { x = 0, y = 0 },
            heldItemDelta = { x = 0, y = 0 },
            capsuleDelta = { x = 0, y = 0 },
          },
        },
        buttons = {},
        expTiles = expTiles,
      }
    end)(),
    messages = {
      roles = old.textRoles,
      banks = {
        scriptController = "message-bank/script-controller",
        frontierTrainerProfileZero = "message-bank/script-controller",
        frontierTrainerProfileFallback = "message-bank/script-controller",
        trainerPairLookup = "message-bank/script-controller",
        tutorialAuthor = "message-bank/script-controller",
      },
      dynamicRoutes = {
        captureShake = {
          bank = "message-bank/script-controller",
          input = "captureShakeCount",
          firstRecord = "battle/capture-shakes/0",
          minimum = 0,
          maximum = 4,
          recordCount = 5,
        },
        metBillPCTransfer = {
          banks = { "message-bank/script-controller" },
          inputs = { "metBill", "pcHasSpace" },
          cases = {
            { key = "battle/pc-transfer/has-space/someone", metBill = false, pcHasSpace = true },
            { key = "battle/pc-transfer/has-space/bill", metBill = true, pcHasSpace = true },
            { key = "battle/pc-transfer/box-full/someone", metBill = false, pcHasSpace = false },
            { key = "battle/pc-transfer/box-full/bill", metBill = true, pcHasSpace = false },
          },
        },
        frontierTrainerSpeech = {
          banks = { "message-bank/script-controller", "message-bank/script-controller" },
          inputs = { "trainerIndex", "outcome", "playerProfiles" },
          profilePredicate = "anyPlayerProfileVersionZero",
          recordFormula = { trainerIndexMultiplier = 3, winOffset = 1, lossOffset = 2 },
        },
        trainerPairSpeech = {
          bank = "message-bank/script-controller",
          inputs = { "trainerIndex", "trainerMessageKind" },
          selection = {
            lookup = "trainer-message-index",
            offsetsResource = "trainer-message-index/offsets",
            pairsResource = "trainer-message-index/pairs",
            offsetSelection = {
              input = "trainerIndex",
              elementStrideBytes = 2,
              valueWidthBytes = 2,
              result = "pair-record-byte-offset",
            },
            pairSelection = {
              inputs = { "trainerIndex", "trainerMessageKind" },
              recordStrideBytes = 4,
              match = "trainer-and-message-kind",
              result = "messageRecordReference",
            },
          },
        },
        tutorialAuthor = {
          bank = "message-bank/script-controller",
          input = "playerGender",
          variants = {
            malePlayer = "tutorial/author/male-player",
            femalePlayer = "tutorial/author/female-player",
          },
        },
      },
      placeholderBanks = {
        species = "message-bank/script-controller",
        move = "message-bank/script-controller",
      },
      sourceRoutes = {
        ["battle/script-message"] = {
          banks = { "message-bank/script-controller" },
          inputs = { "messageRecordReference", "messageTagSymbol", "tagTypedParameters" },
          recordSelection = "literal-at-script-callsite",
          placeholderPlan = "battleMessageTags",
          programContext = scriptMessageProgramContext(),
        },
        ["battle/message-template"] = {
          banks = { "message-bank/script-controller" },
          inputs = { "messageRecord", "battleMessageTag", "tagParameters" },
          bufferPlan = "tagSelectedBuffers",
        },
        ["battle/trainer-pair-speech"] = {
          banks = { "message-bank/script-controller" },
          inputs = { "trainerIndex", "trainerMessageKind" },
          recordSelection = "matching-trainer-and-message-kind",
          resources = { "trainer-message-index/offsets", "trainer-message-index/pairs" },
        },
      },
      placeholders = {
        species = { bank = "message-bank/script-controller", input = "speciesId" },
        move = { bank = "message-bank/script-controller", input = "moveId" },
      },
      tagSchemas = { nickname = { "nickname" }, ["nickname-move"] = { "nickname", "move" } },
      tagInputs = {
        nickname = { input = "battlerCategory", output = "battlerAndPartySlot" },
        move = { input = "moveSelector", output = "moveMessageRecord" },
      },
      templateInputs = { nickname = { input = "battlerAndPartySlot", dependency = "partyBoxMon" } },
      templateExpansion = { input = "tagSelectedBuffers" },
      entries = {
        ["battle/ability/trace"] = messageRecord({ false, " traced ", false, "’s ", false, "!" }),
        ["battle/ability/anticipation"] = messageRecord({ false, "’s ", false, " made it shudder!" }),
        ["battle/ability/forewarn"] = messageRecord({ false, "’s ", false, " alerted it to ", false, "!" }),
        ["battle/ability/frisk"] = messageRecord({ false, " frisked its foe and found one ", false, "!" }),
        ["battle/ability/drizzle"] = messageRecord({ false, "’s ", false, " made it rain!" }),
        ["battle/ability/sand-stream"] = messageRecord({ false, "’s ", false, " whipped up a sandstorm!" }),
        ["battle/ability/drought"] = messageRecord({ false, "’s ", false, " intensified the sun’s rays!" }),
        ["battle/ability/snow-warning"] = messageRecord({ false, "’s ", false, " whipped up a hailstorm!" }),
        ["battle/ability/slow-start"] = messageRecord({ false, " can’t get it going because of its ", false, "!" }),
        ["battle/ability/slow-start-ended"] = messageRecord({ false, " finally got its act together!" }),
        ["battle/ability/mold-breaker"] = messageRecord({ false, " has ", false, "!" }),
        ["battle/ability/pressure"] = messageRecord({ false, " is exerting its ", false, "!" }),
        ["battle/ability/intimidate"] = messageRecord({
          false,
          "’s ",
          false,
          " lowered ",
          false,
          "’s ",
          false,
          "!",
        }),
        ["battle/ability/download"] = messageRecord({ false, "’s ", false, " raised its ", false, "!" }),
        ["battle/ability/blocked-by-ability"] = messageRecord({
          false,
          "’s ",
          false,
          " suppressed ",
          false,
          "’s ",
          false,
          "!",
        }),
        ["battle/ability/blocked-by-mist"] = messageRecord({ false, " is protected by Mist!" }),
        ["battle/narration/wild-appeared"] = messageRecord({ "A wild ", false, " appeared!" }),
        ["battle/narration/wild-appeared-doubles"] = messageRecord({ "A wild ", false, " and\n", false, " appeared!" }),
        ["battle/narration/trainer-challenged"] = messageRecord({ false, " ", false, " wants to battle!" }),
        ["battle/narration/trainer-victory"] = messageRecord({ "Player defeated ", false, " ", false, "!" }),
        ["battle/narration/trainer-pair-victory"] = messageRecord({
          "Player beat ",
          false,
          " ",
          false,
          " and ",
          false,
          " ",
          false,
          "!",
        }),
        ["battle/narration/won-money"] = messageRecord({ false, " got $", false, " for winning!" }),
        ["battle/narration/won-money-sent-to-mom"] = messageRecord({
          false,
          " got $",
          false,
          " for winning! Sent some to Mom!",
        }),
        ["battle/trainer-speech/trainer-speech:684c5ef81ff6b4b3f804415f786cf50f7d6ccca1/1"] = messageRecord({
          "Partner reacts to defeat.",
        }),
        ["battle/trainer-speech/trainer-speech:684c5ef81ff6b4b3f804415f786cf50f7d6ccca1/20"] = messageRecord({
          "Trainer gloats.",
        }),
        ["battle/trainer-speech/trainer-speech:596c78eb41b3a00c1ffb497f476cfa0a92d5ef7e/1"] = messageRecord({
          "Trainer reacts to defeat.",
        }),
        ["battle/trainer-speech/trainer-speech:596c78eb41b3a00c1ffb497f476cfa0a92d5ef7e/15"] = messageRecord({
          "Trainer is down to one.",
        }),
        ["battle/narration/trainer-sent-out"] = messageRecord({ false, " ", false, " sent out ", false, "!" }),
        ["battle/narration/trainer-pair-challenged"] = messageRecord({
          "You are challenged by\n",
          false,
          " ",
          false,
          " and\f",
          false,
          " ",
          false,
          "!",
        }),
        ["battle/narration/trainer-pair-sent-out"] = messageRecord({
          false,
          " ",
          false,
          " sent\nout ",
          false,
          "!",
          false,
          " ",
          false,
          " sent\nout ",
          false,
          "!",
        }),
        ["battle/narration/trainer-sent-out-doubles"] = messageRecord({
          false,
          " ",
          false,
          " sent\nout ",
          false,
          " and ",
          false,
          "!",
        }),
        ["battle/narration/trainer-used-item"] = messageRecord({ false, " ", false, " used one ", false, "!" }),
        ["battle/narration/player-sent-out"] = messageRecord({ "Go! ", false, "!" }),
        ["battle/narration/player-sent-out-doubles"] = messageRecord({ "Go! ", false, " and\n", false, "!" }),
        ["battle/narration/player-sent-out/foe-weak"] = messageRecord({ "Your foe's weak! Get 'em, ", false, "!" }),
        ["battle/narration/player-sent-out/foe-hurt"] = messageRecord({
          "Just a little more! Hang in there, ",
          false,
          "!",
        }),
        ["battle/narration/player-sent-out/go-for-it"] = messageRecord({ "Go for it, ", false, "!" }),
        ["battle/narration/player-sent-out/in-charge"] = messageRecord({ "You're in charge, ", false, "!" }),
        ["battle/narration/trainer-withdrew"] = messageRecord({ false, " ", false, " withdrew ", false, "!" }),
        ["battle/narration/fainted/own"] = messageRecord({ false, " fainted!" }),
        ["battle/narration/fainted/wild"] = messageRecord({ "The wild ", false, " fainted!" }),
        ["battle/narration/fainted/foe"] = messageRecord({ "The foe’s ", false, " fainted!" }),
        ["battle/narration/missed/own"] = messageRecord({ false, "'s attack missed!" }),
        ["battle/narration/missed/wild"] = messageRecord({ "The wild ", false, "'s attack missed!" }),
        ["battle/narration/missed/foe"] = messageRecord({ "The attack of the foe's ", false, " missed!" }),
        ["battle/narration/avoided/own"] = messageRecord({ false, " avoided the attack!" }),
        ["battle/narration/avoided/wild"] = messageRecord({ "The wild ", false, " avoided the attack!" }),
        ["battle/narration/avoided/foe"] = messageRecord({ "The foe's ", false, " avoided the attack!" }),
        ["battle/narration/immune/own"] = messageRecord({ "It doesn't affect ", false, "..." }),
        ["battle/narration/immune/wild"] = messageRecord({ "It doesn't affect the wild ", false, "..." }),
        ["battle/narration/immune/foe"] = messageRecord({ "It doesn't affect the foe's ", false, "..." }),
        ["battle/narration/protected/own"] = messageRecord({ false, " protected itself!" }),
        ["battle/narration/protected/wild"] = messageRecord({ "The wild ", false, " protected itself!" }),
        ["battle/narration/protected/foe"] = messageRecord({ "The foe's ", false, " protected itself!" }),
        ["battle/narration/status/poison/wild"] = messageRecord({ "The wild ", false, " was poisoned!" }),
        ["battle/narration/status/paralysis/own"] = messageRecord({ false, " is paralyzed!" }),
        ["battle/narration/status/paralysis/wild"] = messageRecord({ "The wild ", false, " is paralyzed!" }),
        ["battle/narration/residual/poison/own"] = messageRecord({ false, " was hurt by poison!" }),
        ["battle/narration/residual/bind/own"] = messageRecord({ false, " is hurt by ", false, "!" }),
        ["battle/narration/residual/held-item/own"] = messageRecord({ false, " is hurt by its ", false, "!" }),
        ["battle/narration/residual/held-item/wild"] = messageRecord({
          "The wild ",
          false,
          " is hurt by its ",
          false,
          "!",
        }),
        ["battle/narration/residual/held-item/foe"] = messageRecord({
          "The foe’s ",
          false,
          " is hurt by its ",
          false,
          "!",
        }),
        ["battle/ability/bad-dreams/own/own"] = messageRecord({
          false,
          " is tormented by ",
          false,
          "’s ",
          false,
          "!",
        }),
        ["battle/ability/bad-dreams/own/wild"] = messageRecord({
          "The wild ",
          false,
          " is tormented by ",
          false,
          "’s ",
          false,
          "!",
        }),
        ["battle/ability/bad-dreams/own/foe"] = messageRecord({
          "The foe’s ",
          false,
          " is tormented by ",
          false,
          "’s ",
          false,
          "!",
        }),
        ["battle/ability/bad-dreams/wild/own"] = messageRecord({
          false,
          " is tormented by the wild ",
          false,
          "’s ",
          false,
          "!",
        }),
        ["battle/ability/bad-dreams/wild/wild"] = messageRecord({
          "The wild ",
          false,
          " is tormented by the wild ",
          false,
          "’s ",
          false,
          "!",
        }),
        ["battle/ability/bad-dreams/foe/own"] = messageRecord({
          false,
          " is tormented by the foe’s ",
          false,
          "’s ",
          false,
          "!",
        }),
        ["battle/ability/bad-dreams/foe/foe"] = messageRecord({
          "The foe’s ",
          false,
          " is tormented by the foe’s ",
          false,
          "’s ",
          false,
          "!",
        }),
        ["battle/narration/held-item/pumped/own"] = messageRecord({
          false,
          " used the ",
          false,
          " to get pumped!",
        }),
        ["battle/narration/held-item/pumped/wild"] = messageRecord({
          "The wild ",
          false,
          " used the ",
          false,
          " to get pumped!",
        }),
        ["battle/narration/held-item/pumped/foe"] = messageRecord({
          "The foe’s ",
          false,
          " used the ",
          false,
          " to get pumped!",
        }),
        ["battle/narration/held-item/pp-restored/own"] = messageRecord({
          false,
          " restored ",
          false,
          "’s PP using its ",
          false,
          "!",
        }),
        ["battle/narration/held-item/pp-restored/wild"] = messageRecord({
          "The wild ",
          false,
          " restored ",
          false,
          "’s PP using its ",
          false,
          "!",
        }),
        ["battle/narration/held-item/pp-restored/foe"] = messageRecord({
          "The foe’s ",
          false,
          " restored ",
          false,
          "’s PP using its ",
          false,
          "!",
        }),
        ["battle/narration/held-item/status-restored/own"] = messageRecord({
          false,
          " restored its status using its ",
          false,
          "!",
        }),
        ["battle/narration/held-item/status-restored/wild"] = messageRecord({
          "The wild ",
          false,
          " restored its status using its ",
          false,
          "!",
        }),
        ["battle/narration/held-item/status-restored/foe"] = messageRecord({
          "The foe’s ",
          false,
          " restored its status using its ",
          false,
          "!",
        }),
        ["battle/narration/held-item/charged/own"] = messageRecord({
          false,
          " became fully charged due to its ",
          false,
          "!",
        }),
        ["battle/narration/held-item/charged/wild"] = messageRecord({
          "The wild ",
          false,
          " became fully charged due to its ",
          false,
          "!",
        }),
        ["battle/narration/held-item/charged/foe"] = messageRecord({
          "The foe’s ",
          false,
          " became fully charged due to its ",
          false,
          "!",
        }),
        ["battle/narration/held-item/accuracy-boosted/own"] = messageRecord({
          false,
          " boosted the accuracy of its next move using its ",
          false,
          "!",
        }),
        ["battle/narration/held-item/accuracy-boosted/wild"] = messageRecord({
          "The wild ",
          false,
          " boosted the accuracy of its next move using its ",
          false,
          "!",
        }),
        ["battle/narration/held-item/accuracy-boosted/foe"] = messageRecord({
          "The foe’s ",
          false,
          " boosted the accuracy of its next move using its ",
          false,
          "!",
        }),
        ["battle/narration/blocked/flinch/own"] = messageRecord({ false, " flinched!" }),
        ["battle/narration/blocked/disable/own"] = messageRecord({ false, "'s ", false, " is disabled!" }),
        ["battle/narration/blocked/disable/wild"] = messageRecord({ "The wild ", false, "'s ", false, " is disabled!" }),
        ["battle/narration/blocked/disable/foe"] = messageRecord({ "The foe’s ", false, "'s ", false, " is disabled!" }),
        ["battle/narration/encored/own"] = messageRecord({ false, " received an encore!" }),
        ["battle/narration/encored/wild"] = messageRecord({ "The wild ", false, " received an encore!" }),
        ["battle/narration/encored/foe"] = messageRecord({ "The foe's ", false, " received an encore!" }),
        ["battle/narration/expire/bind/own"] = messageRecord({ false, " was freed from ", false, "!" }),
        ["battle/narration/expire/reflect/own"] = messageRecord({ "Your team's ", false, " wore off!" }),
        ["battle/narration/expire/raindance"] = messageRecord({ "The rain stopped." }),
        ["battle/narration/mimicked/own"] = messageRecord({ false, " learned ", false, "!" }),
        ["battle/narration/curse-ghost/own/wild"] = messageRecord({
          false,
          " cut its own HP and laid a curse on the wild ",
          false,
          "!",
        }),
        ["battle/narration/status-gate/asleep/own"] = messageRecord({ false, " is fast\nasleep." }),
        ["battle/narration/status-gate/woke/own"] = messageRecord({ false, " woke up!" }),
        ["battle/narration/status-gate/woke-uproar/own"] = messageRecord({ "The uproar woke up\nthe ", false, "!" }),
        ["battle/narration/status-gate/woke-uproar/wild"] = messageRecord({
          "The uproar woke up the\nwild ",
          false,
          "!",
        }),
        ["battle/narration/status-gate/woke-uproar/foe"] = messageRecord({
          "The uproar woke up the\nfoe’s ",
          false,
          "!",
        }),
        ["battle/narration/rest-sleep/own"] = messageRecord({ false, " went\nto sleep!" }),
        ["battle/narration/rest-healed/own"] = messageRecord({ false, " slept and\nbecame healthy!" }),
        ["battle/narration/regained-health/own"] = messageRecord({ false, " regained\nhealth!" }),
        ["battle/narration/yawn-drowsy/own/own"] = messageRecord({ false, " made\n", false, " drowsy!" }),
        ["battle/narration/destiny-bond/wild/own"] = messageRecord({
          "The wild ",
          false,
          " took\n",
          false,
          " down with it!",
        }),
        ["battle/narration/grudge/wild"] = messageRecord({
          "The wild ",
          false,
          "’s\n",
          false,
          " lost all its PP due to the grudge!",
        }),
        ["battle/narration/already-asleep/own"] = messageRecord({ false, " is\nalready asleep!" }),
        ["battle/narration/already-asleep/wild"] = messageRecord({ "The wild ", false, " is\nalready asleep!" }),
        ["battle/narration/status-stayed-awake/own"] = messageRecord({
          false,
          " stayed awake\nbecause of its ",
          false,
          "!",
        }),
        ["battle/narration/rest-hp-full/own"] = messageRecord({ false, "’s\nHP is full!" }),
        ["battle/narration/yawn-ineffective/own"] = messageRecord({ false, "’s ", false, "\nmade it ineffective!" }),
        ["battle/narration/status-gate/paralysis/wild"] = messageRecord({ "The wild ", false, " is paralyzed!" }),
        ["battle/narration/status-gate/woke/wild"] = messageRecord({ "The wild ", false, " woke up!" }),
        ["battle/narration/stage/down/normal/own"] = messageRecord({ false, "'s ", false, " fell!" }),
        ["battle/narration/stage/down/normal/wild"] = messageRecord({ "The wild ", false, "'s ", false, " fell!" }),
        ["battle/narration/stage/down/normal/foe"] = messageRecord({ "The foe's ", false, "'s ", false, " fell!" }),
        ["battle/narration/stage/up/normal/own"] = messageRecord({ false, "'s ", false, " rose!" }),
        ["battle/narration/stage/up/normal/wild"] = messageRecord({ "The wild ", false, "'s ", false, " rose!" }),
        ["battle/narration/stage/up/normal/foe"] = messageRecord({ "The foe's ", false, "'s ", false, " rose!" }),
        ["battle/narration/critical-hit"] = messageRecord({ "A critical hit!" }),
        ["battle/narration/super-effective"] = messageRecord({ "It’s super effective!" }),
        ["battle/narration/not-very-effective"] = messageRecord({ "It's not very effective..." }),
        ["battle/narration/cannot-escape"] = messageRecord({ "Can't escape!" }),
        ["battle/narration/defeated-last-mon"] = messageRecord({ false, " is out of usable Pokémon!" }),
        ["battle/narration/wild-lost-money"] = messageRecord({ false, " dropped $", false, " in panic!" }),
        ["battle/narration/trainer-lost-money"] = messageRecord({ false, " paid out $", false, " to the winner." }),
        ["battle/narration/ellipsis"] = messageRecord({ "... ... ... ..." }),
        ["battle/narration/player-blacked-out"] = messageRecord({ false, " blacked out!" }),
        ["battle/narration/got-away"] = messageRecord({ "Got away safely!" }),
        ["battle/narration/wild-fled"] = messageRecord({ "The wild ", false, " fled!" }),
        ["battle/narration/safari-out-of-balls"] = messageRecord({
          "Announcer: You’re out of\nSafari Balls! Game over!",
        }),
        ["battle/narration/safari-no-room"] = messageRecord({ "There is no room left in the PC!" }),
        ["battle/child/party-title"] = messageRecord({ "Choose a Pokémon." }),
        ["battle/child/target-title"] = messageRecord({ "Use on which Pokémon?" }),
        ["battle/child/move-prompt"] = messageRecord({ "Restore which move?" }),
        ["battle/child/command-prompt"] = commandPromptRecord(),
        ["battle/child/safari-command-prompt"] = messageRecord({ "What will ", false, " throw?" }),
        ["battle/child/pal-park-command-prompt"] = messageRecord({ "What will ", false, " do?" }),
        ["battle/child/learn-prompt"] = messageRecord({ "Which move should be forgotten?" }),
        ["battle/prompt/shift-offer"] = messageRecord({
          "The foe's ",
          false,
          " ",
          false,
          " is about to send in ",
          false,
          ". Will you switch your Pokémon?",
        }),
        ["battle/prompt/use-next"] = messageRecord({ "Use next Pokémon?" }),
        ["battle/prompt/tutorial-throw/male-author"] = messageRecord({
          "All right! I got its HP down!\nTime to throw a Poké Ball!",
        }),
        ["battle/prompt/tutorial-throw/female-author"] = messageRecord({
          "OK! Its HP is down!\nIt’s ready for a Poké Ball!",
        }),
        ["battle/narration/experience"] = messageRecord({ false, " gained ", false, " Exp. Points!" }),
        ["battle/narration/experience/boosted"] = messageRecord({ false, " gained a boosted ", false, " Exp. Points!" }),
        ["battle/narration/level-up"] = messageRecord({
          false,
          " grew to Lv. ",
          false,
          "!",
          waitControl(5),
          waitControl(2),
        }),
        ["battle/level-up/stat-name"] = messageRecord({ false }),
        ["battle/level-up/stat-delta"] = messageRecord({ "+", false }),
        ["battle/level-up/stat-total"] = messageRecord({ false }),
        ["battle/stat/hp"] = messageRecord({ "HP" }),
        ["battle/stat/attack"] = messageRecord({ "Attack" }),
        ["battle/stat/defense"] = messageRecord({ "Defense" }),
        ["battle/stat/speed"] = messageRecord({ "Speed" }),
        ["battle/stat/specialAttack"] = messageRecord({ "Sp. Atk" }),
        ["battle/stat/specialDefense"] = messageRecord({ "Sp. Def" }),
        ["battle/stat/accuracy"] = messageRecord({ "Accuracy" }),
        ["battle/stat/evasion"] = messageRecord({ "Evasion" }),
        ["battle/narration/stage/up/sharp/own"] = messageRecord({ false, "’s ", false, " sharply rose!" }),
        ["battle/narration/stage/down/normal/wild"] = messageRecord({ "The wild ", false, "’s ", false, " fell!" }),
        ["battle/narration/stage/down/normal/foe"] = messageRecord({ "The foe’s ", false, "’s ", false, " fell!" }),
        ["battle/narration/stage/max-up/own"] = messageRecord({ false, "’s ", false, " won’t go higher!" }),
        ["battle/narration/fled-with-item"] = messageRecord({ false, " fled using its ", false, "!" }),
        ["battle/narration/fled-run-away"] = messageRecord({ false, " fled using ", false, "!" }),
        ["battle/narration/gotcha"] = messageRecord({
          waitControl(3),
          "Gotcha! ",
          false,
          " was caught!",
          waitControl(2),
        }),
        ["battle/narration/caught-nickname-question"] = messageRecord({ "Give a nickname to the caught ", false, "?" }),
        ["battle/narration/throw-ball"] = messageRecord({ false, " used one ", false, "!" }),
        ["battle/narration/safari-watching"] = messageRecord({ false, " is watching carefully!" }),
        ["battle/narration/safari-threw-bait"] = messageRecord({
          false,
          " threw some Bait at the ",
          false,
          "!",
        }),
        ["battle/narration/safari-eating"] = messageRecord({ false, " is eating!" }),
        ["battle/narration/safari-busy-eating"] = messageRecord({ false, " is busy eating!" }),
        ["battle/narration/safari-threw-mud"] = messageRecord({ false, " threw Mud at the ", false, "!" }),
        ["battle/narration/safari-angry"] = messageRecord({ false, " is angry!" }),
        ["battle/narration/safari-beside-itself"] = messageRecord({ false, " is beside itself with anger!" }),
        ["battle/narration/ball-blocked"] = messageRecord({ "The Trainer blocked the Ball!" }),
        ["battle/narration/no-stealing"] = messageRecord({ "Don't be a thief!" }),
        ["battle/narration/item-no-effect"] = messageRecord({ "It won’t do any good to use that!" }),
        ["battle/narration/item-could-not-be-used"] = messageRecord({ "Items can’t be used here." }),
        ["battle/narration/no-running-from-trainer"] = messageRecord({
          "No! There’s no running\nfrom a Trainer battle!",
        }),
        ["battle/narration/cant-escape"] = messageRecord({ "Can’t escape!" }),
        ["battle/narration/ability-prevents-escape"] = messageRecord({ false, " prevents\nescape with ", false, "!" }),
        ["battle/narration/wild-ability-prevents-escape"] = messageRecord({
          "The wild ",
          false,
          " prevents\nescape with ",
          false,
          "!",
        }),
        ["battle/narration/pp-restored"] = messageRecord({ "PP was restored." }),
        -- Retail battle bag screen labels and failure messages (msg 0005).
        ["battle/bag/pocket/hp-pp"] = messageRecord({ "HP/PP" }),
        ["battle/bag/pocket/restore"] = messageRecord({ "RESTORE" }),
        ["battle/bag/pocket/status"] = messageRecord({ "STATUS" }),
        ["battle/bag/pocket/healers"] = messageRecord({ "HEALERS" }),
        ["battle/bag/pocket/battle-items"] = messageRecord({ "BATTLE ITEMS" }),
        ["battle/bag/pocket/balls"] = messageRecord({ "POKé BALLS" }),
        ["battle/bag/last-used"] = messageRecord({ "Item used last" }),
        ["battle/bag/use"] = messageRecord({ "USE" }),
        ["battle/bag/list-pocket/hp-pp"] = messageRecord({ "HP/PP" }),
        ["battle/bag/list-pocket/restore"] = messageRecord({ "RESTORE" }),
        ["battle/bag/list-pocket/status"] = messageRecord({ "STATUS" }),
        ["battle/bag/list-pocket/healers"] = messageRecord({ "HEALERS" }),
        ["battle/bag/list-pocket/balls"] = messageRecord({ "POKé BALLS" }),
        ["battle/bag/list-pocket/battle-items"] = messageRecord({ "BATTLE ITEMS" }),
        ["battle/bag/message/no-aim-doubles"] = messageRecord({
          "It’s no good! It’s impossible to aim\nwhen there are two Pokémon!",
        }),
        ["battle/bag/message/no-room"] = messageRecord({ "There is no room left in the PC!" }),
        ["battle/bag/message/embargo"] = messageRecord({
          false,
          "’s effect prevents\nthe item’s use on ",
          false,
          "!",
        }),
        ["battle/bag/message/no-aim-hidden"] = messageRecord({
          "It’s no good! It’s impossible to aim\nat a Pokémon that’s not in sight!",
        }),
        ["battle/bag/message/no-aim-hidden-foe"] = messageRecord({
          "It’s no good! It’s impossible to aim\nat a Pokémon that’s not in sight!",
        }),
        ["battle/bag/message/no-stealing"] = messageRecord({
          "Oak’s words echoed...\n",
          false,
          "! There’s a time and\fplace for everything! But not now.",
        }),
        -- Retail battle party prompts, buttons, and refusals (msg 0006).
        ["battle/party/prompt/choose"] = messageRecord({ "Choose a Pokémon." }),
        ["battle/party/prompt/use"] = messageRecord({ "Use on which Pokémon?" }),
        ["battle/party/button/shift"] = messageRecord({ "SHIFT" }),
        ["battle/party/button/summary"] = messageRecord({ "SUMMARY" }),
        ["battle/party/button/check-moves"] = messageRecord({ "CHECK MOVES" }),
        ["battle/party/button/forget"] = messageRecord({ "FORGET" }),
        ["battle/party/button/cancel"] = messageRecord({ "CANCEL" }),
        ["battle/party/message/hm-forget"] = messageRecord({ "HM moves can’t be\nforgotten now." }),
        ["battle/party/message/already-in-battle"] = messageRecord({ false, " is already\nin battle!" }),
        ["battle/party/message/no-energy"] = messageRecord({ false, " has no energy\nleft to battle!" }),
        ["battle/party/message/cant-switch-out"] = messageRecord({ false, " can’t be switched\nout!" }),
        ["battle/party/message/egg"] = messageRecord({ "An Egg can’t battle!" }),
        ["battle/party/message/cant-switch-foe"] = messageRecord({
          "You can’t switch ",
          false,
          "’s\nPokémon with one of yours!",
        }),
        ["battle/party/message/no-effect"] = messageRecord({ "It won’t have any effect." }),
        ["battle/party/message/already-selected"] = messageRecord({ false, " has already been\nselected." }),
        ["battle/party/message/embargo"] = messageRecord({
          false,
          "’s effect prevents\nthe item’s use on ",
          false,
          "!",
        }),
        -- Retail party summary/move words painted on the wrapper rows.
        ["battle/party/stat/hp"] = messageRecord({ "HP" }),
        ["battle/party/stat/hp-current"] = messageRecord({ false }),
        ["battle/party/stat/hp-max"] = messageRecord({ false }),
        ["battle/party/stat/hp-slash"] = messageRecord({ "/" }),
        ["battle/party/stat/attack"] = messageRecord({ "ATTACK" }),
        ["battle/party/stat/attack-value"] = messageRecord({ false }),
        ["battle/party/stat/defense"] = messageRecord({ "DEFENSE" }),
        ["battle/party/stat/defense-value"] = messageRecord({ false }),
        ["battle/party/stat/sp-attack"] = messageRecord({ "SP. ATK" }),
        ["battle/party/stat/sp-attack-value"] = messageRecord({ false }),
        ["battle/party/stat/sp-defense"] = messageRecord({ "SP. DEF" }),
        ["battle/party/stat/sp-defense-value"] = messageRecord({ false }),
        ["battle/party/stat/speed"] = messageRecord({ "SPEED" }),
        ["battle/party/stat/speed-value"] = messageRecord({ false }),
        ["battle/party/stat/level"] = messageRecord({ "Lv." }),
        ["battle/party/stat/level-value"] = messageRecord({ false }),
        ["battle/party/stat/exp"] = messageRecord({ "NEXT LV" }),
        ["battle/party/stat/exp-value"] = messageRecord({ false }),
        ["battle/party/mon-name/0"] = messageRecord({ false }),
        ["battle/party/mon-name/1"] = messageRecord({ false }),
        ["battle/party/mon-name/2"] = messageRecord({ false }),
        ["battle/party/mon-name/3"] = messageRecord({ false }),
        ["battle/party/mon-name/4"] = messageRecord({ false }),
        ["battle/party/mon-name/5"] = messageRecord({ false }),
        ["battle/party/gender/male"] = messageRecord({ "♂" }),
        ["battle/party/gender/female"] = messageRecord({ "♀" }),
        ["battle/party/ability/name"] = messageRecord({ false }),
        ["battle/party/item/name"] = messageRecord({ false }),
        ["battle/party/item/none"] = messageRecord({ "No item held" }),
        ["battle/party/move/pp"] = messageRecord({ "PP" }),
        ["battle/party/move/pp-label"] = messageRecord({ "PP" }),
        ["battle/party/move/pp-current"] = messageRecord({ false }),
        ["battle/party/move/pp-max"] = messageRecord({ false }),
        ["battle/party/move/pp-slash"] = messageRecord({ "/" }),
        ["battle/party/move/power"] = messageRecord({ "POWER" }),
        ["battle/party/move/power-value"] = messageRecord({ false }),
        ["battle/party/move/no-value"] = messageRecord({ "---" }),
        ["battle/party/move/accuracy"] = messageRecord({ "ACCURACY" }),
        ["battle/party/move/accuracy-value"] = messageRecord({ false }),
        ["battle/party/move/category"] = messageRecord({ "CATEGORY" }),
        ["battle/party/move/category-physical"] = messageRecord({ "PHYSICAL" }),
        ["battle/party/move/category-status"] = messageRecord({ "STATUS" }),
        ["battle/party/move/category-special"] = messageRecord({ "SPECIAL" }),
        ["battle/party/move-name/0"] = messageRecord({ false }),
        ["battle/party/move-name/1"] = messageRecord({ false }),
        ["battle/party/move-name/2"] = messageRecord({ false }),
        ["battle/party/move-name/3"] = messageRecord({ false }),
        ["battle/party/move-name/4"] = messageRecord({ false }),
        ["battle/narration/bag-woke-up"] = messageRecord({ false, " woke up." }),
        ["battle/narration/bag-cured-poison"] = messageRecord({ false, " was cured of its poisoning." }),
        ["battle/narration/bag-cured-paralysis"] = messageRecord({ false, " was cured of paralysis." }),
        ["battle/narration/bag-healed-burn"] = messageRecord({ false, "’s burn was healed." }),
        ["battle/narration/bag-thawed"] = messageRecord({ false, " was thawed out." }),
        ["battle/narration/bag-snapped-out"] = messageRecord({ false, " snapped out of its confusion." }),
        ["battle/narration/bag-restored-hp"] = messageRecord({ false, "’s HP was restored by ", false, " point(s)." }),
        ["battle/narration/bag-guard-spec"] = messageRecord({ "Your team became shrouded in a white mist!" }),
        ["battle/narration/bag-getting-pumped"] = messageRecord({ false, " is getting pumped!" }),
        ["battle/narration/transformed"] = messageRecord({ false, " transformed into ", false, "!" }),
        ["battle/narration/form-change"] = messageRecord({ false, " transformed!" }),
        ["battle/narration/identified"] = messageRecord({ false, " identified ", false, "!" }),
        ["battle/narration/aimed"] = messageRecord({ false, " took aim at ", false, "!" }),
        ["battle/narration/foretold/own"] = messageRecord({ false, " foresaw an attack!" }),
        ["battle/narration/foretold/wild"] = messageRecord({ "The wild ", false, " foresaw an attack!" }),
        ["battle/narration/foretold/foe"] = messageRecord({ "The foe’s ", false, " foresaw an attack!" }),
        ["battle/narration/did-not-learn"] = messageRecord({ false, " did not learn ", false, "." }),
        ["battle/narration/learn-move"] = messageRecord({
          false,
          " learned ",
          false,
          "!",
          waitControl(5),
          waitControl(2),
        }),
        ["battle/narration/wants-to-learn"] = messageRecord({ false, " wants to learn the move ", false, "." }),
        ["battle/narration/cant-learn-more"] = messageRecord({ false, " can’t learn more than four moves." }),
        ["battle/learn/prompt/forget-another"] = messageRecord({ "Make it forget another move?" }),
        ["battle/narration/which-move"] = messageRecord({ "Which move should be forgotten?" }),
        ["battle/narration/well-then"] = messageRecord({ "Well, then..." }),
        ["battle/learn/prompt/give-up"] = messageRecord({ "Should this Pokémon give up on learning this new move?" }),
        ["battle/narration/one-two-poof"] = messageRecord({
          "1, ",
          pauseControl(20),
          "2, and",
          pauseControl(20),
          "... ",
          pauseControl(20),
          "... ",
          pauseControl(20),
          waitControl(4),
          "Poof!",
        }),
        ["battle/narration/forgot-move"] = messageRecord({ false, " forgot how to use ", false, "." }),
        ["battle/narration/and-dots"] = messageRecord({ "And..." }),
        ["battle/narration/charged/own"] = messageRecord({ false, " began charging power!" }),
        ["battle/narration/charged/wild"] = messageRecord({ "The wild ", false, " began charging power!" }),
        ["battle/narration/charged/foe"] = messageRecord({ "The foe’s ", false, " began charging power!" }),
        ["battle/narration/charged/RAZOR_WIND/own"] = messageRecord({ false, " whipped up a whirlwind!" }),
        ["battle/narration/charged/RAZOR_WIND/wild"] = messageRecord({ "The wild ", false, " whipped up a whirlwind!" }),
        ["battle/narration/charged/RAZOR_WIND/foe"] = messageRecord({
          "The foe’s ",
          false,
          " whipped up a whirlwind!",
        }),
        ["battle/narration/charged/SOLAR_BEAM/own"] = messageRecord({ false, " absorbed light!" }),
        ["battle/narration/charged/SOLAR_BEAM/wild"] = messageRecord({ "The wild ", false, " absorbed light!" }),
        ["battle/narration/charged/SOLAR_BEAM/foe"] = messageRecord({ "The foe’s ", false, " absorbed light!" }),
        ["battle/narration/charged/SKULL_BASH/own"] = messageRecord({ false, " tucked in its head!" }),
        ["battle/narration/charged/SKULL_BASH/wild"] = messageRecord({ "The wild ", false, " tucked in its head!" }),
        ["battle/narration/charged/SKULL_BASH/foe"] = messageRecord({ "The foe’s ", false, " tucked in its head!" }),
        ["battle/narration/charged/SKY_ATTACK/own"] = messageRecord({ false, " became cloaked in a harsh light!" }),
        ["battle/narration/charged/SKY_ATTACK/wild"] = messageRecord({
          "The wild ",
          false,
          " became cloaked in a harsh light!",
        }),
        ["battle/narration/charged/SKY_ATTACK/foe"] = messageRecord({
          "The foe’s ",
          false,
          " became cloaked in a harsh light!",
        }),
        ["battle/narration/charged/FLY/own"] = messageRecord({ false, " flew up high!" }),
        ["battle/narration/charged/FLY/wild"] = messageRecord({ "The wild ", false, " flew up high!" }),
        ["battle/narration/charged/FLY/foe"] = messageRecord({ "The foe’s ", false, " flew up high!" }),
        ["battle/narration/charged/DIG/own"] = messageRecord({ false, " burrowed its way under the ground!" }),
        ["battle/narration/charged/DIG/wild"] = messageRecord({
          "The wild ",
          false,
          " burrowed its way under the ground!",
        }),
        ["battle/narration/charged/DIG/foe"] = messageRecord({
          "The foe’s ",
          false,
          " burrowed its way under the ground!",
        }),
        ["battle/narration/charged/DIVE/own"] = messageRecord({ false, " hid underwater!" }),
        ["battle/narration/charged/DIVE/wild"] = messageRecord({ "The wild ", false, " hid underwater!" }),
        ["battle/narration/charged/DIVE/foe"] = messageRecord({ "The foe’s ", false, " hid underwater!" }),
        ["battle/narration/charged/BOUNCE/own"] = messageRecord({ false, " sprang up!" }),
        ["battle/narration/charged/BOUNCE/wild"] = messageRecord({ "The wild ", false, " sprang up!" }),
        ["battle/narration/charged/BOUNCE/foe"] = messageRecord({ "The foe’s ", false, " sprang up!" }),
        ["battle/narration/charged/SHADOW_FORCE/own"] = messageRecord({ false, " vanished instantly!" }),
        ["battle/narration/charged/SHADOW_FORCE/wild"] = messageRecord({ "The wild ", false, " vanished instantly!" }),
        ["battle/narration/charged/SHADOW_FORCE/foe"] = messageRecord({ "The foe’s ", false, " vanished instantly!" }),
        ["battle/narration/substitute-broke/own"] = messageRecord({ false, "’s substitute faded!" }),
        ["battle/narration/substitute-broke/wild"] = messageRecord({ "The wild ", false, "’s substitute faded!" }),
        ["battle/narration/substitute-broke/foe"] = messageRecord({ "The foe’s ", false, "’s substitute faded!" }),
        ["battle/narration/sketched/own"] = messageRecord({ false, " sketched ", false, "!" }),
        ["battle/narration/sketched/wild"] = messageRecord({ "The wild ", false, " sketched ", false, "!" }),
        ["battle/narration/sketched/foe"] = messageRecord({ "The foe’s ", false, " sketched ", false, "!" }),
        ["battle/narration/bag-used-item"] = messageRecord({ "Used the ", false, "!" }),
        ["battle/narration/player-withdrew/switch-out"] = messageRecord({ false, ", switch out! Come back!" }),
        ["battle/narration/player-withdrew/come-back"] = messageRecord({ false, ", come back!" }),
        ["battle/narration/player-withdrew/ok"] = messageRecord({ false, ", OK! Come back!" }),
        ["battle/narration/player-withdrew/enough"] = messageRecord({ false, ", enough! Get back!" }),
        ["battle/narration/player-withdrew/good"] = messageRecord({ false, ", good! Come back!" }),
        ["battle/trainer-class/YOUNGSTER"] = messageRecord({ "Youngster" }),
        ["battle/trainer-class/BUG_CATCHER"] = messageRecord({ "Bug Catcher" }),
        ["battle/trainer-class/LASS"] = messageRecord({ "Lass" }),
        ["battle/trainer-class/LEADER_FALKNER"] = messageRecord({ "Leader" }),
        ["battle/trainer-class/PKMN_TRAINER_ETHAN"] = messageRecord({ "Trainer" }),
        ["battle/trainer-class/PKMN_TRAINER_LYRA"] = messageRecord({ "Trainer" }),
        ["battle/move-use/BULLET_SEED/own"] = messageRecord({ false, " used Bullet Seed!" }),
        ["battle/move-use/DISABLE/own"] = messageRecord({ false, " used Disable!" }),
        ["battle/move-use/DISABLE/wild"] = messageRecord({ "The wild ", false, " used Disable!" }),
        ["battle/move-use/DISABLE/foe"] = messageRecord({ "The foe’s ", false, " used Disable!" }),
        ["battle/move-use/ENCORE/own"] = messageRecord({ false, " used Encore!" }),
        ["battle/move-use/ENCORE/wild"] = messageRecord({ "The wild ", false, " used Encore!" }),
        ["battle/move-use/ENCORE/foe"] = messageRecord({ "The foe’s ", false, " used Encore!" }),
        ["battle/move-use/TACKLE/own"] = messageRecord({ false, " used Tackle!" }),
        ["battle/move-use/TACKLE/wild"] = messageRecord({ "The wild ", false, " used Tackle!" }),
        ["battle/move-use/TACKLE/foe"] = messageRecord({ "The foe’s ", false, " used Tackle!" }),
        ["battle/move-use/VITAL_THROW/own"] = messageRecord({ false, " used Vital Throw!" }),
        ["battle/move-use/VITAL_THROW/wild"] = messageRecord({ "The wild ", false, " used Vital Throw!" }),
        ["battle/move-use/VITAL_THROW/foe"] = messageRecord({ "The foe’s ", false, " used Vital Throw!" }),
        ["battle/move-use/MAGNITUDE/own"] = messageRecord({ false, " used Magnitude!" }),
        ["battle/move-use/SLOW/own"] = messageRecord({ false, " used Slow!" }),
        ["battle/move-use/RAZOR_WIND/own"] = messageRecord({ false, " used Razor Wind!" }),
        ["battle/move-use/TAIL_WHIP/own"] = messageRecord({ false, " used Tail Whip!" }),
        ["battle/move-use/QUICK_ATTACK/own"] = messageRecord({ false, " used Quick Attack!" }),
        ["battle/move-use/QUICK_ATTACK/wild"] = messageRecord({ "The wild ", false, " used Quick Attack!" }),
        ["battle/move-use/QUICK_ATTACK/foe"] = messageRecord({ "The foe’s ", false, " used Quick Attack!" }),
        ["battle/move-use/GROWL/own"] = messageRecord({ false, " used Growl!" }),
        ["battle/move-use/GROWL/wild"] = messageRecord({ "The wild ", false, " used Growl!" }),
        ["battle/move-use/GROWL/foe"] = messageRecord({ "The foe’s ", false, " used Growl!" }),
        ["battle/move-use/FLY/own"] = messageRecord({ false, " used\nFly!" }),
        ["battle/move-use/FLY/wild"] = messageRecord({ "The wild ", false, " used\nFly!" }),
        ["battle/move-use/FLY/foe"] = messageRecord({ "The foe’s ", false, " used\nFly!" }),
        ["battle/move-use/STRUGGLE/own"] = messageRecord({ false, " used Struggle!" }),
        ["battle/move-use/STRUGGLE/wild"] = messageRecord({ "The wild ", false, " used Struggle!" }),
        ["battle/move-use/STRUGGLE/foe"] = messageRecord({ "The foe’s ", false, " used Struggle!" }),
        ["battle/move-use/TAIL_WHIP/wild"] = messageRecord({ "The wild ", false, " used Tail Whip!" }),
        ["battle/move-use/THUNDER_WAVE/own"] = messageRecord({ false, " used Thunder Wave!" }),
        ["battle/move-use/SWORDS_DANCE/own"] = messageRecord({ false, " used Swords Dance!" }),
        ["battle/move-use/BIDE/own"] = messageRecord({ false, " used Bide!" }),
        ["battle/narration/multi-hit"] = messageRecord({ "Hit ", false, " time(s)!" }),
        ["battle/narration/recoil/own"] = messageRecord({ false, " is hit\nwith recoil!" }),
        ["battle/narration/recoil/wild"] = messageRecord({ "The wild ", false, " is hit\nwith recoil!" }),
        ["battle/narration/recoil/foe"] = messageRecord({ "The foe’s ", false, " is hit\nwith recoil!" }),
        ["battle/capture-shakes/0"] = { tokens = {} },
        ["battle/capture-shakes/1"] = { tokens = {} },
        ["battle/capture-shakes/2"] = { tokens = {} },
        ["battle/capture-shakes/3"] = { tokens = {} },
        ["battle/capture-shakes/4"] = { tokens = {} },
        ["battle/pc-transfer/has-space/someone"] = messageRecord({
          false,
          " was transferred to ",
          false,
          " in someone's PC!",
        }),
        ["battle/pc-transfer/has-space/bill"] = messageRecord({
          false,
          " was transferred to ",
          false,
          " in Bill's PC!",
        }),
        ["battle/pc-transfer/box-full/someone"] = messageRecord({
          false,
          " in someone's PC is full. ",
          false,
          " was transferred to ",
          false,
          " instead!",
        }),
        ["battle/pc-transfer/box-full/bill"] = messageRecord({
          false,
          " in Bill's PC is full. ",
          false,
          " was transferred to ",
          false,
          " instead!",
        }),
        ["label/fight"] = menuLabel("FIGHT"),
        ["label/bag"] = menuLabel("BAG"),
        ["label/pokemon"] = menuLabel("POKEMON"),
        ["label/safari-balls"] = menuLabel("SAFARI BALLS"),
        ["status/safari-balls-remaining"] = messageRecord({ "Left: ", false }),
        ["label/safari-ball"] = menuLabel("BALL"),
        ["label/safari-bait"] = menuLabel("BAIT"),
        ["label/safari-mud"] = menuLabel("MUD"),
        ["label/pal-park-ball"] = menuLabel("BALL"),
        ["label/bug-contest-ball"] = menuLabel("BALL"),
        ["label/cancel"] = menuLabel("CANCEL"),
        ["label/run"] = menuLabel("RUN"),
        ["label/pp-max"] = menuLabel("PP"),
        ["label/move-cancel"] = menuLabel("CANCEL"),
        ["label/target-cancel"] = menuLabel("CANCEL"),
        ["label/target-gender-male"] = genderMarkerRecord("♂", 3),
        ["label/target-gender-female"] = genderMarkerRecord("♀", 4),
        ["label/target-gender-unknown"] = messageRecord({ false }),
        ["label/yes"] = menuLabel("Yes"),
        ["label/no"] = menuLabel("No"),
        ["label/switch"] = menuLabel("Switch Pokémon"),
        ["label/keep-battling-switch"] = menuLabel("Keep battling"),
        ["label/use-next-mon"] = menuLabel("Use next Pokémon"),
        ["label/flee"] = menuLabel("Flee"),
        ["label/keep-move"] = menuLabel("Keep old moves!"),
        ["evolution/4"] = messageRecord({ false, " learned ", false, "!" }),
        ["evolution/915"] = messageRecord({ false, " is evolving!" }),
        ["evolution/916"] = messageRecord({ "What?" }),
        ["evolution/917"] = messageRecord({ false, " is evolving!" }),
        ["evolution/918"] = messageRecord({ "Congratulations! ", false, " evolved into ", false, "!" }),
        ["evolution/919"] = messageRecord({ false, " stopped evolving." }),
        ["evolution/1181"] = messageRecord({ "Yes" }),
        ["evolution/1182"] = messageRecord({ "No" }),
        ["evolution/1186"] = { tokens = { { kind = "substitution", control = 0x0106, args = { 0, 0 } } } },
        ["evolution/1187"] = { tokens = { { kind = "substitution", control = 0x0106, args = { 0, 0 } } } },
        ["evolution/1193"] = messageRecord({ false, " wants to learn ", false, "!" }),
        ["evolution/1194"] = messageRecord({ false, " already knows four moves." }),
        ["evolution/1195"] = messageRecord({ "Should it forget a move?" }),
        ["evolution/1197"] = messageRecord({ "Stop trying to learn ", false, "?" }),
        ["evolution/1198"] = messageRecord({ false, " did not learn ", false, "." }),
        ["evolution/1199"] = messageRecord({ "1, 2, and..." }),
        ["evolution/1200"] = messageRecord({ false, " forgot ", false, "!" }),
        ["evolution/1201"] = messageRecord({ "And..." }),
        ["evolution/1202"] = messageRecord({ false, " learned ", false, "!" }),
        ["label/forget-move"] = menuLabel("Forget a move!"),
        ["label/recorder-stop"] = { tokens = {} },
        ["template/bug-contest-level"] = messageRecord({ false }),
        ["template/bug-contest-remaining-balls"] = messageRecord({ false }),
        ["template/mon-male-level"] = { tokens = {} },
        ["template/mon-female-level"] = { tokens = {} },
        ["template/mon-neutral-level"] = { tokens = {} },
        ["prompt/give-up"] = { tokens = {} },
        ["prompt/keep-battling"] = { tokens = {} },
        ["status/recorder-0"] = { tokens = {} },
        ["status/recorder-1"] = { tokens = {} },
        ["status/recorder-2"] = { tokens = {} },
        ["status/recorder-3"] = { tokens = {} },
        ["status/recorder-4"] = { tokens = {} },
        ["status/recorder-5"] = { tokens = {} },
        ["label/bug-contest-gender-male"] = { tokens = {} },
        ["label/bug-contest-gender-female"] = { tokens = {} },
        ["tutorial/author/male-player"] = messageRecord({ "LYRA" }),
        ["tutorial/author/female-player"] = messageRecord({ "ETHAN" }),
        ["transition/trainer-name"] = { tokens = {} },
      },
      routes = {
        ["menu/bug-contest-level"] = { template = "template/bug-contest-level", inputs = { "caughtPokemonLevel" } },
        ["menu/bug-contest-remaining-balls"] = {
          template = "template/bug-contest-remaining-balls",
          inputs = { "remainingBalls" },
        },
        ["menu/give-up-move"] = { templates = { "prompt/give-up", "prompt/keep-battling" }, inputs = { "moveName" } },
        ["menu/vs-recorder-feedback"] = {
          variants = {
            "status/recorder-0",
            "status/recorder-1",
            "status/recorder-2",
            "status/recorder-3",
            "status/recorder-4",
            "status/recorder-5",
          },
          inputs = { "playbackStatus" },
          branches = {
            paused = { "status/recorder-0", "status/recorder-1" },
            corrupted = { "status/recorder-2", "status/recorder-3" },
            durationLimit = { "status/recorder-4", "status/recorder-5" },
          },
        },
        ["menu/bug-contest-caught-gender"] = {
          variants = { "label/bug-contest-gender-male", "label/bug-contest-gender-female" },
          inputs = { "caughtPokemonGender" },
        },
      },
    },
    transitions = {
      selectors = {
        ordinary = "ordinary",
        setupFallback = {
          inputs = { "battleType", "terrain", "timeOfDay" },
          terrainOffset = { cave = 4, water = 2 },
          offsetTimes = { "night", "late" },
          trainerOffset = 6,
          resolved = false,
        },
      },
      resourceSets = {},
      resources = { "menu/layout/bug-contest/palette" },
      messageRoutes = {
        trainerName = {
          message = "transition/trainer-name",
          inputs = { "trainerName" },
          resources = { "menu/layout/bug-contest/palette" },
        },
        rivalName = {
          message = "transition/trainer-name",
          inputs = { "rivalName" },
          resources = { "menu/layout/bug-contest/palette" },
        },
      },
      internalResources = {
        sprite = {
          palette = "menu/layout/bug-contest/palette",
          character = "menu/layout/bug-contest/character",
          cell = "menu/layout/bug-contest/cell",
          animation = "menu/layout/bug-contest/animation",
        },
      },
      routes = {
        ["trainer/red"] = {
          role = "red-trainer-transition",
          requiredContext = { "battleType", "trainerClass" },
          resources = { "menu/layout/bug-contest/palette" },
          assetGroups = { sprite = { palette = "menu/layout/bug-contest/palette" } },
          messages = { "transition/trainer-name" },
        },
      },
      selection = {
        trainerClassRoutes = { ["trainer/red"] = "trainer/red" },
        wildSpeciesRoutes = { ["wild/ho-oh"] = "trainer/red" },
        trainerClassMusicRoles = { ["trainer/red"] = "trainer" },
        wildSpeciesMusicRoles = { ["wild/ho-oh"] = "ho-oh" },
        trainerRules = {
          inputs = { "trainerClass", "battleType" },
          specialBattle = {
            preserveRoute = "trainer/red",
            preserveMusicRole = "trainer",
            defaultRoute = "trainer/red",
            defaultMusicRole = "trainer",
            doublesRoute = "trainer/red",
            doublesMusicRole = "trainer",
          },
          preserveRoutes = { "trainer/red" },
          unknownRoute = "setup-fallback",
          unknownMusicRole = "trainer",
          doublesRoute = "trainer/red",
          doublesMusicRole = "trainer",
          alternateTransitionRoute = "trainer/red",
          alternateMusicRole = "trainer",
        },
        wildRules = {
          inputs = { "wildSpecies", "battleType", "transitionMode" },
          specialMode = "wild-transition-special-case",
          fallbackRoute = "setup-fallback",
          fallbackMusicRole = "wild",
          doublesRoute = "trainer/red",
          doublesMusicRole = "wild",
        },
        fallbackRoutes = fallbackRoutes,
      },
    },
    audioRoles = old.audioRoles,
    resources = old.resources,
    coverage = old.coverage,
  }
  for selector, entry in pairs(manifest.trainerPictures.entries) do
    addTrainerSourceData(entry, selector)
  end
  for _, entry in pairs(manifest.battleBalls.entries) do
    entry.paletteSource = { words = mainObjPaletteWords }
    local function stageFrame(frame)
      local variants = {}
      for _, firstSlot in ipairs({ 48, 64, 80, 96 }) do
        local slotKey = "slot:" .. tostring(firstSlot)
        variants[slotKey] = {
          path = frame.image:gsub("%.g4im$", "-" .. slotKey:gsub(":", "-") .. ".rgba8"),
          firstSlot = firstSlot,
        }
      end
      frame.sourceIndices = {
        format = "source-index-rgba8",
        plane = "mainObj",
        width = frame.width,
        height = frame.height,
        variants = variants,
      }
    end
    for _, frame in ipairs(entry.frames) do
      stageFrame(frame)
    end
    for _, frame in ipairs(assert(entry.opening, "fixture balls stage their opening animation").frames) do
      stageFrame(frame)
    end
  end
  return manifest
end

makeIntroMusic = function()
  local sequenceKey = "audio/sequence/SEQ_GS_VS_NORAPOKE"
  return {
    inputs = { "encounterKind" },
    inputTypes = { encounterKind = "battle-encounter-kind" },
    routes = {
      {
        key = "battle/music/wild",
        sequenceKey = sequenceKey,
        context = { "encounterKind" },
      },
    },
    sourceRoutes = {
      {
        sequenceSymbol = "SEQ_GS_VS_NORAPOKE",
        routeKey = "battle/music/wild",
        sequenceKey = sequenceKey,
        transitionFallback = false,
      },
    },
    kantoOverrides = { "wild/ordinary" },
    kantoSelection = {
      predicate = { "kanto-flypoint-flag", "map-region-nonzero" },
      appliesAfterCategorySelection = true,
      routes = { ["wild/ordinary"] = "kanto-wild" },
    },
    selectionRules = {
      trainer = {
        predicate = "battleType-trainer",
        classSource = "selected-opponent-trainer-class",
        categorySource = "NPCTrainerGetBattleIntroAndMusicParam",
        modifiers = { "frontierBattle", "doubleBattle", "tagBattle" },
      },
      wild = {
        predicate = "not-battleType-trainer",
        speciesSource = "first-living-opponent",
        specialSetupCase = "special-wild-transition-parameter",
        modifier = "doubleBattle",
      },
    },
    transitionFallbackIndependent = true,
    selectionSound = {
      key = "battle/music/menu-selection",
      eventInput = "menuSelectionEvent",
      sequenceKey = "audio/sequence/SEQ_SE_DP_SELECT",
    },
  }
end

-- The strict shared core under test: the full source record with the
-- independently staged trainer, ball, and evolution sections plus the
-- compiled audio closures removed. Only this shape validates and stages
-- as the global manifest.
---@return table strict staged global core
local function manifest()
  local core = fullManifest()
  core.trainerPictures = nil
  core.battleBalls = nil
  core.evolutionParticles = nil
  core.evolutionGraphics = nil
  core.audioRoles.introMusic.sequenceClosures = nil
  return core
end

local function coreManifest()
  return manifest()
end

local function trainerPictureRecord(selector)
  local source = fullManifest().trainerPictures.entries[selector]
  assert(source ~= nil, "fixture covers trainer selector " .. tostring(selector))
  local prefix = "assets/generated/battle/trainer-pictures/" .. selector:gsub(":", "-")
  local seen = {}
  local function leafImage(path)
    if seen[path] == nil then
      local count = 0
      for _ in pairs(seen) do
        count = count + 1
      end
      seen[path] = prefix .. "-" .. count .. ".g4im"
    end
    return seen[path]
  end
  local function copyFrame(frame)
    local sourceIndices = frame.sourceIndices
    local variants = {}
    for selector, variant in pairs(sourceIndices.variants) do
      variants[selector] = { path = variant.path, firstSlot = variant.firstSlot }
    end
    return {
      drawableKey = frame.drawableKey,
      image = leafImage(frame.image),
      rasterOffset = { x = frame.rasterOffset.x, y = frame.rasterOffset.y },
      durationTicks = frame.durationTicks,
      sourceFrame = frame.sourceFrame,
      userAttr = frame.userAttr,
      sourceIndices = {
        format = sourceIndices.format,
        plane = sourceIndices.plane,
        width = sourceIndices.width,
        height = sourceIndices.height,
        variants = variants,
      },
    }
  end
  local function copyFrames(frames)
    local copies = {}
    for index, frame in ipairs(frames) do
      copies[index] = copyFrame(frame)
    end
    return copies
  end
  local animation = {
    sourceSequence = source.animation.sourceSequence,
    playMode = source.animation.playMode,
    loopStartFrameIdx = source.animation.loopStartFrameIdx,
    frames = copyFrames(source.animation.frames),
    sequences = {},
  }
  for index, sequence in ipairs(source.animation.sequences) do
    animation.sequences[index] = {
      sourceSequence = sequence.sourceSequence,
      playMode = sequence.playMode,
      loopStartFrameIdx = sequence.loopStartFrameIdx,
      frames = copyFrames(sequence.frames),
    }
  end
  local entry = {
    drawableKey = source.drawableKey,
    image = leafImage(source.image),
    width = source.width,
    height = source.height,
    rasterOffset = { x = source.rasterOffset.x, y = source.rasterOffset.y },
    paletteSource = { words = source.paletteSource.words },
    animation = animation,
  }
  if source.throwOffsets ~= nil then
    entry.throwOffsets = {}
    for index, offset in ipairs(source.throwOffsets) do
      entry.throwOffsets[index] = { x = offset.x, y = offset.y }
    end
  end
  return {
    schema = "g4-battle-trainer-picture-v1",
    selector = selector,
    catalogIdentity = "synthetic-catalog",
    entry = entry,
  }
end

-- One standalone ball leaf record for tests: the shared entry with its
-- staged frames rewritten under the item-owned leaf prefix. Particle
-- textures already use selector-scoped paths and are kept as staged.
local function ballRecord(selector)
  local source = fullManifest().battleBalls.entries[selector]
  assert(source ~= nil, "fixture covers ball selector " .. tostring(selector))
  local prefix = "assets/generated/battle/balls/" .. selector:sub(6)
  local function restage(frame, suffix)
    return {
      drawableKey = frame.drawableKey,
      image = prefix .. suffix .. ".g4im",
      width = frame.width,
      height = frame.height,
      durationTicks = frame.durationTicks,
      sourceIndices = {
        format = frame.sourceIndices.format,
        plane = frame.sourceIndices.plane,
        width = frame.sourceIndices.width,
        height = frame.sourceIndices.height,
        variants = frame.sourceIndices.variants,
      },
    }
  end
  local frames = {}
  for index, frame in ipairs(source.frames) do
    frames[index] = restage(frame, "-" .. (index - 1))
  end
  local openingFrames = {}
  for index, frame in ipairs(source.opening.frames) do
    openingFrames[index] = restage(frame, "-open-" .. (index - 1))
  end
  return {
    schema = "g4-battle-ball-v6",
    selector = selector,
    catalogIdentity = "synthetic-catalog",
    entry = {
      fadeColor = source.fadeColor,
      paletteSource = { words = source.paletteSource.words },
      frames = frames,
      opening = {
        playMode = source.opening.playMode,
        loopStartFrameIdx = source.opening.loopStartFrameIdx,
        frames = openingFrames,
      },
      particles = source.particles,
    },
  }
end

-- One per-launch battle view over the shared core: common sections are
-- borrowed by reference while only the named trainer and ball leaf
-- entries attach. Evolution sections stay absent until the committed
-- evolution stages its leaf.
---@param trainerSelectors string[] semantic trainer selectors behind this launch
---@param ballSelectors string[] semantic ball selectors behind this launch
---@return table per-launch battle view with exact staged leaf entries
local function launchView(trainerSelectors, ballSelectors)
  local view = manifest()
  require("libs.assets.src.battle.BattlePresentationSchema").assertManifest(view)
  view.trainerPictures = { entries = {} }
  view.battleBalls = { entries = {} }
  for _, selector in ipairs(trainerSelectors or {}) do
    view.trainerPictures.entries[selector] = assert(
      trainerPictureRecord(selector),
      "the launch view stages a known trainer leaf: " .. tostring(selector)
    ).entry
  end
  for _, selector in ipairs(ballSelectors or {}) do
    view.battleBalls.entries[selector] =
      assert(ballRecord(selector), "the launch view stages a known ball leaf: " .. tostring(selector)).entry
  end
  return view
end

-- One standalone evolution leaf record for tests: the shared particle set
-- and screen rasters, already staged under their dedicated prefix.
local function evolutionRecord()
  local full = fullManifest()
  return {
    schema = "g4-battle-evolution-v3",
    kind = "evolution",
    catalogIdentity = "synthetic-catalog",
    particles = full.evolutionParticles,
    graphics = full.evolutionGraphics,
  }
end

return {
  manifest = manifest,
  coreManifest = coreManifest,
  launchView = launchView,
  trainerPictureRecord = trainerPictureRecord,
  ballRecord = ballRecord,
  evolutionRecord = evolutionRecord,
  scriptMessageProgramContext = scriptMessageProgramContext,
  makeIntroMusic = makeIntroMusic,
}
